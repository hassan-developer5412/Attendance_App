import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:attendance_app/core/config/supabase_config.dart';

/// Web-safe internet connectivity tracker combining two signals:
///
/// 1. **Instant interface status** via `connectivity_plus` — immediately flips
///    offline when Wi-Fi / mobile data disconnects.
/// 2. **Debounced Supabase reachability ping** — lightweight HTTP `HEAD` check
///    against Supabase REST to catch dead routers / captive portals where a
///    network interface is connected without actual internet access.
///
/// Intentionally avoids `dart:io` and raw sockets for full Flutter Web safety.
class ConnectivityService with ChangeNotifier {
  ConnectivityService._({
    Connectivity? connectivity,
    Future<List<ConnectivityResult>> Function()? checkConnectivity,
    Stream<List<ConnectivityResult>>? onConnectivityChanged,
    Future<bool> Function()? reachabilityProbe,
    http.Client? httpClient,
    this.debounceDuration = const Duration(milliseconds: 500),
    this.probeTimeout = const Duration(seconds: 5),
    bool initialOnline = true,
  }) : _connectivity = connectivity ?? Connectivity(),
       _checkConnectivityFn = checkConnectivity,
       _onConnectivityChangedStream = onConnectivityChanged,
       _reachabilityProbeFn = reachabilityProbe,
       _httpClient = httpClient,
       _ownsHttpClient = httpClient == null,
       _isOnline = initialOnline,
       _hasInterface = initialOnline;

  /// Creates an isolated instance for unit tests with injectable signals.
  @visibleForTesting
  ConnectivityService.forTesting({
    Future<List<ConnectivityResult>> Function()? checkConnectivity,
    Stream<List<ConnectivityResult>>? onConnectivityChanged,
    Future<bool> Function()? reachabilityProbe,
    http.Client? httpClient,
    Duration debounceDuration = const Duration(milliseconds: 100),
    Duration probeTimeout = const Duration(seconds: 2),
    bool initialOnline = true,
  }) : this._(
         checkConnectivity: checkConnectivity,
         onConnectivityChanged: onConnectivityChanged,
         reachabilityProbe: reachabilityProbe,
         httpClient: httpClient,
         debounceDuration: debounceDuration,
         probeTimeout: probeTimeout,
         initialOnline: initialOnline,
       );

  static final ConnectivityService instance = ConnectivityService._();

  final Connectivity _connectivity;
  final Future<List<ConnectivityResult>> Function()? _checkConnectivityFn;
  final Stream<List<ConnectivityResult>>? _onConnectivityChangedStream;
  final Future<bool> Function()? _reachabilityProbeFn;
  http.Client? _httpClient;
  final bool _ownsHttpClient;

  /// Delay before firing the Supabase reachability HTTP ping after an
  /// interface-connected event, preventing probe storms during handoffs.
  final Duration debounceDuration;

  /// Timeout applied to each lightweight HTTP reachability ping.
  final Duration probeTimeout;

  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _debounceTimer;
  int _probeSeq = 0;
  bool _started = false;

  bool _hasInterface;
  bool _isOnline;

  /// `true` when at least one non-`none` network interface is active.
  bool get hasNetworkInterface => _hasInterface;

  /// `true` when a network interface is active AND the last Supabase
  /// reachability probe succeeded.
  bool get isOnline => _isOnline;

  /// Whether [start] has been called and not yet [stop]ped.
  bool get isStarted => _started;

  /// Returns `true` when [results] contains at least one active transport.
  static bool hasInterface(List<ConnectivityResult> results) =>
      results.isNotEmpty && results.any((r) => r != ConnectivityResult.none);

  /// Begins listening to interface changes and runs an initial check.
  /// Idempotent.
  Future<void> start() async {
    if (_started) return;
    _started = true;

    final stream =
        _onConnectivityChangedStream ?? _connectivity.onConnectivityChanged;
    _subscription = stream.listen(
      _handleInterfaceChange,
      onError: (Object error) {
        debugPrint('[ConnectivityService] stream error: $error');
      },
    );

    try {
      final results = await (_checkConnectivityFn?.call() ??
          _connectivity.checkConnectivity());
      await _handleInterfaceChangeAsync(results, immediateProbe: true);
    } catch (error) {
      debugPrint('[ConnectivityService] initial check failed: $error');
      await _runImmediateProbe();
    }
  }

  /// Cancels subscriptions and any pending debounce timer.
  void stop() {
    _started = false;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _probeSeq++; // Invalidate any in-flight probe result.
    _subscription?.cancel();
    _subscription = null;
  }

  /// Forces an immediate interface + reachability check and returns the result.
  Future<bool> checkNow() async {
    List<ConnectivityResult> results;
    try {
      results = await (_checkConnectivityFn?.call() ??
          _connectivity.checkConnectivity());
    } catch (error) {
      debugPrint('[ConnectivityService] checkNow interface error: $error');
      results = const <ConnectivityResult>[];
    }

    final connected = hasInterface(results);
    _hasInterface = connected;
    if (!connected) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      _probeSeq++;
      _setOnline(false);
      return false;
    }

    final seq = ++_probeSeq;
    final reachable = await _probeSupabaseReachability();
    if (seq == _probeSeq && _hasInterface) {
      _setOnline(reachable);
    }
    return _isOnline;
  }

  Future<void> _handleInterfaceChangeAsync(
    List<ConnectivityResult> results, {
    bool immediateProbe = false,
  }) async {
    final connected = hasInterface(results);
    _hasInterface = connected;

    if (!connected) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      _probeSeq++;
      _setOnline(false);
      return;
    }

    if (immediateProbe) {
      await _runImmediateProbe();
    } else {
      _scheduleProbe();
    }
  }

  Future<void> _runImmediateProbe() async {
    _debounceTimer?.cancel();
    final seq = ++_probeSeq;
    final reachable = await _probeSupabaseReachability();
    if (seq != _probeSeq || !_hasInterface) return;
    _setOnline(reachable);
  }

  void _handleInterfaceChange(
    List<ConnectivityResult> results, {
    bool immediateProbe = false,
  }) {
    unawaited(
      _handleInterfaceChangeAsync(results, immediateProbe: immediateProbe),
    );
  }

  void _scheduleProbe({bool immediate = false}) {
    _debounceTimer?.cancel();
    final seq = ++_probeSeq;

    Future<void> runProbe() async {
      final reachable = await _probeSupabaseReachability();
      if (seq != _probeSeq || !_hasInterface) return;
      _setOnline(reachable);
    }

    if (immediate || debounceDuration <= Duration.zero) {
      unawaited(runProbe());
    } else {
      _debounceTimer = Timer(debounceDuration, () {
        unawaited(runProbe());
      });
    }
  }

  /// Lightweight HTTP `HEAD` check against the Supabase REST endpoint.
  ///
  /// Any HTTP response (including 401/404) confirms internet + server
  /// reachability. Network errors, DNS failures, and timeouts return `false`.
  Future<bool> _probeSupabaseReachability() async {
    final customProbe = _reachabilityProbeFn;
    if (customProbe != null) {
      try {
        return await customProbe().timeout(probeTimeout);
      } catch (_) {
        return false;
      }
    }

    if (!SupabaseConfig.isConfigured) {
      return false;
    }

    final rawUrl = SupabaseConfig.supabaseUrl.trim().replaceAll(
      RegExp(r'/+$'),
      '',
    );
    final uri = Uri.tryParse('$rawUrl/rest/v1/');
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return false;
    }

    final client = _httpClient ??= http.Client();
    try {
      await client
          .head(
            uri,
            headers: <String, String>{
              'apikey': SupabaseConfig.supabaseAnonKey,
            },
          )
          .timeout(probeTimeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _setOnline(bool value) {
    if (_isOnline == value) return;
    _isOnline = value;
    notifyListeners();
  }

  @visibleForTesting
  void setOnlineForTesting(bool value) {
    _hasInterface = value;
    _setOnline(value);
  }

  @override
  void dispose() {
    stop();
    if (_ownsHttpClient) {
      _httpClient?.close();
      _httpClient = null;
    }
    super.dispose();
  }
}
