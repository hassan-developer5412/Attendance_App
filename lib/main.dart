import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:attendance_app/core/config/supabase_config.dart';
import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/database_helper.dart';
import 'package:attendance_app/core/database/database_platform.dart';
import 'package:attendance_app/core/services/sync_service.dart';
import 'package:attendance_app/core/services/user_provisioning_service.dart';
import 'package:attendance_app/core/state/auth_store.dart';
import 'package:attendance_app/core/state/attendance_store.dart';
import 'package:attendance_app/core/state/institute_store.dart';
import 'package:attendance_app/core/state/lab_inventory_store.dart';
import 'package:attendance_app/core/state/leave_store.dart';
import 'package:attendance_app/core/state/notice_store.dart';
import 'package:attendance_app/core/state/rbac_store.dart'; // ADD THIS
import 'package:attendance_app/core/state/scheduled_test_store.dart';
import 'package:attendance_app/core/state/syllabus_store.dart';
import 'package:attendance_app/core/state/timetable_store.dart';
import 'package:attendance_app/core/state/user_store.dart';
import 'package:attendance_app/core/theme/app_theme.dart';
import 'package:attendance_app/core/theme/theme_notifier.dart';
import 'package:attendance_app/core/widgets/skeleton_loader.dart';
import 'package:attendance_app/features/auth/presentation/login_screen.dart';
import 'package:attendance_app/features/auth/presentation/password_change_screen.dart';
import 'package:attendance_app/features/dashboard/presentation/dashboard_shell.dart';
import 'package:attendance_app/features/home/presentation/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Supabase when configured. Any failure (bad URL, no network,
  // missing key) is swallowed so the app keeps running fully offline with
  // SQLite as the single source of truth.
  try {
    if (SupabaseConfig.isConfigured) {
      await Supabase.initialize(
        url: SupabaseConfig.supabaseUrl,
        publishableKey: SupabaseConfig.supabaseAnonKey,
      );
      SupabaseConfig.isInitialized = true;
    }
  } catch (e, s) {
    SupabaseConfig.isInitialized = false;
    debugPrint('Supabase initialization failed; continuing offline: $e');
    debugPrintStack(stackTrace: s);
  }

  runApp(const AttendanceBootstrap());
}

/// Initializes platform services before constructing the main application.
///
/// Initialization errors are rendered as an actual screen instead of leaving
/// the browser/desktop window blank.
class AttendanceBootstrap extends StatefulWidget {
  const AttendanceBootstrap({super.key});

  @override
  State<AttendanceBootstrap> createState() => _AttendanceBootstrapState();
}

class _AttendanceBootstrapState extends State<AttendanceBootstrap> {
  Object? _startupError;
  bool _authReady = false;
  bool _isHydrating = false;

  AuthStore? _authStore;
  InstituteStore? _instituteStore;
  LabInventoryStore? _labInventoryStore;
  NoticeStore? _noticeStore;
  TimetableStore? _timetableStore;
  SyllabusStore? _syllabusStore;
  ScheduledTestStore? _scheduledTestStore;
  AttendanceStore? _attendanceStore;
  LeaveStore? _leaveStore;
  RBACStore? _rbacStore;
  UserStore? _userStore;
  ThemeNotifier? _themeNotifier;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeApp());
  }

  Future<void> _initializeApp() async {
    try {
      await configureDatabase();

      // Initialize the database (creates tables on first launch).
      await DatabaseHelper.instance.database;

      // Phase 1: brief local auth read to determine session validity & role
      // before displaying any role-specific skeleton or LoginScreen.
      final rbacStore = RBACStore();
      final authStore = AuthStore();
      authStore.attachRbacStore(rbacStore);
      await authStore.init();

      final instituteStore = InstituteStore();
      final labInventoryStore = LabInventoryStore();
      final noticeStore = NoticeStore();
      final timetableStore = TimetableStore();
      final syllabusStore = SyllabusStore();
      final scheduledTestStore = ScheduledTestStore();
      final attendanceStore = AttendanceStore();
      final leaveStore = LeaveStore();
      final userStore = UserStore();
      final themeNotifier = ThemeNotifier();

      UserProvisioningService.refreshStoresAfterProvisioning = () async {
        await Future.wait([
          userStore.loadUsers(),
          instituteStore.init(),
          rbacStore.refresh(),
        ]);
      };

      // When Supabase pulls remote changes into SQLite (via pullAll), reload
      // ONLY the stores whose backing tables actually changed, silently so
      // active views never flash loading spinners or rebuild unnecessarily.
      SyncService.instance.onPullCompleted = (Set<String> changedTables) async {
        final tasks = <Future<void>>[];

        const instituteTables = <String>{
          'departments',
          'academic_sessions',
          'classes',
          'teachers',
          'students',
          'parents',
          'subjects',
        };
        const syllabusTables = <String>{
          'subject_chapters',
          'subject_topics',
          'scheduled_tests',
          'scheduled_test_topics',
        };
        const scheduledTestTables = <String>{
          'scheduled_tests',
          'scheduled_test_topics',
          'test_results',
          'student_test_topic_assessments',
        };
        const userTables = <String>{'users', 'profiles'};
        const rbacTables = <String>{
          'roles',
          'permissions',
          'role_permissions',
          'user_roles',
          'user_departments',
          'users',
        };
        const attendanceTables = <String>{
          'attendance_sessions',
          'attendance_records',
        };

        if (changedTables.contains('users')) {
          tasks.add(authStore.refreshCurrentUserPhotoPath());
        }
        if (changedTables.any(instituteTables.contains)) {
          tasks.add(instituteStore.init(silent: true));
        }
        if (changedTables.contains('lab_inventory')) {
          tasks.add(labInventoryStore.init(silent: true));
        }
        if (changedTables.contains('notices')) {
          tasks.add(noticeStore.init(silent: true));
        }
        if (changedTables.contains('timetable_slots')) {
          tasks.add(timetableStore.init(silent: true));
        }
        if (changedTables.any(syllabusTables.contains)) {
          tasks.add(syllabusStore.init(silent: true));
        }
        if (changedTables.any(scheduledTestTables.contains)) {
          tasks.add(scheduledTestStore.init(silent: true));
        }
        if (changedTables.contains('leave_requests')) {
          tasks.add(leaveStore.loadAll(silent: true));
        }
        if (changedTables.any(userTables.contains)) {
          tasks.add(userStore.loadUsers(silent: true));
        }
        if (changedTables.any(rbacTables.contains)) {
          tasks.add(rbacStore.refresh());
        }
        if (changedTables.any(attendanceTables.contains)) {
          tasks.add(attendanceStore.reload(silent: true));
        }

        if (tasks.isNotEmpty) {
          await Future.wait(tasks);
        }
      };

      if (!mounted) return;
      final hasActiveSession = authStore.isLoggedIn;
      setState(() {
        _authStore = authStore;
        _instituteStore = instituteStore;
        _labInventoryStore = labInventoryStore;
        _noticeStore = noticeStore;
        _timetableStore = timetableStore;
        _syllabusStore = syllabusStore;
        _scheduledTestStore = scheduledTestStore;
        _attendanceStore = attendanceStore;
        _leaveStore = leaveStore;
        _rbacStore = rbacStore;
        _userStore = userStore;
        _themeNotifier = themeNotifier;
        _authReady = true;
        // Only show a role-matched skeleton when restoring an active session.
        _isHydrating = hasActiveSession;
      });

      // Phase 2: hydrate local stores from SQLite and kick off background sync.
      try {
        await Future.wait([
          instituteStore.init(),
          labInventoryStore.init(),
          noticeStore.init(),
          timetableStore.init(),
          syllabusStore.init(),
          scheduledTestStore.init(),
          leaveStore.loadAll(),
        ]);

        // Kick off background Supabase sync (no-op unless Supabase is configured
        // and initialized). Failures never block app startup.
        try {
          if (SupabaseConfig.isReady) {
            unawaited(SyncService.instance.start());
          }
        } catch (e, s) {
          debugPrint('Failed to start background sync: $e');
          debugPrintStack(stackTrace: s);
        }
      } finally {
        if (mounted && _isHydrating) {
          setState(() {
            _isHydrating = false;
          });
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _startupError = e;
      });
    }
  }

  void _retry() {
    setState(() {
      _startupError = null;
      _authReady = false;
      _isHydrating = false;
    });
    unawaited(_initializeApp());
  }

  @override
  Widget build(BuildContext context) {
    if (_startupError != null) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.system,
        home: _StartupErrorScreen(
          error: _startupError!,
          onRetry: _retry,
        ),
      );
    }

    if (!_authReady) {
      // Brief initial storage read before session validity & role are known:
      // render a neutral theme-matched surface to avoid flashing the wrong
      // role's skeleton or LoginScreen.
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: ThemeMode.system,
        home: const Scaffold(
          body: SizedBox.shrink(),
        ),
      );
    }

    return AttendanceApp(
      authStore: _authStore!,
      instituteStore: _instituteStore!,
      labInventoryStore: _labInventoryStore!,
      noticeStore: _noticeStore!,
      timetableStore: _timetableStore!,
      syllabusStore: _syllabusStore!,
      scheduledTestStore: _scheduledTestStore!,
      attendanceStore: _attendanceStore!,
      leaveStore: _leaveStore!,
      rbacStore: _rbacStore!,
      userStore: _userStore!,
      themeNotifier: _themeNotifier!,
      isHydrating: _isHydrating,
    );
  }
}

class _StartupErrorScreen extends StatelessWidget {
  const _StartupErrorScreen({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline, size: 48),
                    const SizedBox(height: 16),
                    const Text(
                      'The app could not finish starting',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'The application is running, but its database or startup services reported an error.',
                    ),
                    const SizedBox(height: 16),
                    SelectableText(
                      error.toString(),
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Root widget for the school / institute attendance system.
class AttendanceApp extends StatelessWidget {
  const AttendanceApp({
    super.key,
    required this.authStore,
    required this.instituteStore,
    required this.labInventoryStore,
    required this.noticeStore,
    required this.timetableStore,
    required this.syllabusStore,
    required this.scheduledTestStore,
    required this.attendanceStore,
    required this.leaveStore,
    required this.rbacStore,
    required this.userStore,
    required this.themeNotifier,
    this.isHydrating = false,
  });

  final AuthStore authStore;
  final InstituteStore instituteStore;
  final LabInventoryStore labInventoryStore;
  final NoticeStore noticeStore;
  final TimetableStore timetableStore;
  final SyllabusStore syllabusStore;
  final ScheduledTestStore scheduledTestStore;
  final AttendanceStore attendanceStore;
  final LeaveStore leaveStore;
  final RBACStore rbacStore;
  final UserStore userStore;
  final ThemeNotifier themeNotifier;
  final bool isHydrating;

  bool _isPortalOnlyUser(AuthStore auth, RBACStore rbac) {
    final holdsStudentOrParent =
        auth.currentUserRole == UserRole.student ||
        rbac.currentUserRoles.any(
          (r) => r.code == 'student' || r.code == 'parent',
        );
    final hasStaffPermissions = rbac.hasAnyPermission(
      DashboardShell.staffDashboardPermissions,
    );
    return holdsStudentOrParent && !hasStaffPermissions;
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: authStore),
        ChangeNotifierProvider.value(value: instituteStore),
        ChangeNotifierProvider.value(value: labInventoryStore),
        ChangeNotifierProvider.value(value: noticeStore),
        ChangeNotifierProvider.value(value: timetableStore),
        ChangeNotifierProvider.value(value: syllabusStore),
        ChangeNotifierProvider.value(value: scheduledTestStore),
        ChangeNotifierProvider.value(value: attendanceStore),
        ChangeNotifierProvider.value(value: leaveStore),
        ChangeNotifierProvider.value(value: userStore),
        ChangeNotifierProvider.value(value: rbacStore),
        ChangeNotifierProvider.value(value: themeNotifier),
      ],
      child: Consumer3<ThemeNotifier, AuthStore, RBACStore>(
        builder: (_, theme, auth, rbac, _) {
          final hydrating = isHydrating || auth.isHydrating;
          final Widget resolvedHome;
          if (!auth.isLoggedIn) {
            resolvedHome = const LoginScreen(key: ValueKey('login_screen'));
          } else if (hydrating) {
            resolvedHome = _isPortalOnlyUser(auth, rbac)
                ? const PortalSkeletonView(key: ValueKey('portal_skeleton'))
                : const DashboardSkeletonView(
                    key: ValueKey('dashboard_skeleton'),
                  );
          } else if (auth.requirePasswordChange) {
            resolvedHome = const PasswordChangeScreen(
              key: ValueKey('password_change_screen'),
            );
          } else {
            resolvedHome = const HomeScreen(key: ValueKey('home_screen'));
          }

          return MaterialApp(
            title: AppConstants.appName,
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: theme.themeMode,
            home: AnimatedSwitcher(
              duration: kSkeletonFadeDuration,
              child: resolvedHome,
            ),
          );
        },
      ),
    );
  }
}
