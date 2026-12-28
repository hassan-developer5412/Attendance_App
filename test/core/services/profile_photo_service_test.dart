import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:attendance_app/core/constants/app_constants.dart';
import 'package:attendance_app/core/database/migrations/schema_migration_v16.dart';
import 'package:attendance_app/core/models/institute_models.dart';
import 'package:attendance_app/core/models/user.dart';
import 'package:attendance_app/core/services/profile_photo_service.dart';
import 'package:attendance_app/core/widgets/profile_avatar.dart';

Uint8List _makeSamplePng({int width = 800, int height = 600}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(91, 55, 22));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('ProfilePhotoService', () {
    test('builds deterministic user and student storage paths', () {
      expect(
        ProfilePhotoService.userPhotoPath(
          instituteId: 'inst-1',
          userId: 'user-abc',
        ),
        'inst-1/users/user-abc.jpg',
      );
      expect(
        ProfilePhotoService.studentPhotoPath(
          instituteId: 'inst-1',
          studentId: 'stu-xyz',
        ),
        'inst-1/students/stu-xyz.jpg',
      );
    });

    test('compressToPortraitJpeg resizes and center-crops to 400x500 JPEG', () {
      final raw = _makeSamplePng(width: 800, height: 600);
      final jpeg = ProfilePhotoService.compressToPortraitJpeg(raw);
      final decoded = img.decodeJpg(jpeg);

      expect(decoded, isNotNull);
      expect(decoded!.width, ProfilePhotoService.targetWidth);
      expect(decoded.height, ProfilePhotoService.targetHeight);
      expect(jpeg.lengthInBytes, lessThan(80 * 1024));
    });

    test('uploadUserPhoto caches bytes and avoids repeat downloads', () async {
      String? uploadedPath;
      Uint8List? uploadedBytes;
      String? dbTable;
      String? dbId;
      String? dbPhotoPath;
      int downloadCalls = 0;

      final service = ProfilePhotoService(
        enableDiskCache: false,
        uploader: (path, bytes, contentType) async {
          uploadedPath = path;
          uploadedBytes = bytes;
          expect(contentType, 'image/jpeg');
        },
        downloader: (path) async {
          downloadCalls++;
          return uploadedBytes;
        },
        dbUpdater: ({required table, required id, required photoPath}) async {
          dbTable = table;
          dbId = id;
          dbPhotoPath = photoPath;
        },
      );

      final result = await service.uploadUserPhoto(
        userId: 'user-123',
        instituteId: 'inst-42',
        rawBytes: _makeSamplePng(width: 600, height: 800),
      );

      expect(result.success, isTrue);
      expect(result.warning, isNull);
      expect(uploadedPath, 'inst-42/users/user-123.jpg');
      expect(dbTable, 'users');
      expect(dbId, 'user-123');
      expect(dbPhotoPath, 'inst-42/users/user-123.jpg');

      final cached = await service.getPhotoBytes(result.photoPath);
      expect(cached, isNotNull);
      expect(cached, equals(uploadedBytes));
      expect(downloadCalls, 0);
    });

    test('uploadUserPhoto returns non-fatal warning on storage error', () async {
      bool dbCalled = false;
      final service = ProfilePhotoService(
        enableDiskCache: false,
        uploader: (path, bytes, contentType) async {
          throw Exception('Network unavailable');
        },
        dbUpdater: ({required table, required id, required photoPath}) async {
          dbCalled = true;
        },
      );

      final result = await service.uploadUserPhoto(
        userId: 'user-123',
        instituteId: 'inst-42',
        rawBytes: _makeSamplePng(),
      );

      expect(result.success, isFalse);
      expect(result.warning, isNotNull);
      expect(dbCalled, isFalse);
    });

    test('removeStudentPhoto clears db and evicts cache', () async {
      String? removedPath;
      String? dbTable;
      String? dbId;
      String? dbPhotoPath = 'initial';

      final service = ProfilePhotoService(
        enableDiskCache: false,
        uploader: (path, bytes, contentType) async {},
        remover: (path) async {
          removedPath = path;
        },
        downloader: (path) async => null,
        dbUpdater: ({required table, required id, required photoPath}) async {
          dbTable = table;
          dbId = id;
          dbPhotoPath = photoPath;
        },
      );

      final upload = await service.uploadStudentPhoto(
        studentId: 'stu-9',
        instituteId: 'inst-42',
        rawBytes: _makeSamplePng(),
      );
      expect(upload.success, isTrue);

      final remove = await service.removeStudentPhoto(
        studentId: 'stu-9',
        photoPath: upload.photoPath,
      );
      expect(remove.success, isTrue);
      expect(removedPath, 'inst-42/students/stu-9.jpg');
      expect(dbTable, 'students');
      expect(dbId, 'stu-9');
      expect(dbPhotoPath, isNull);
      expect(service.getCachedBytesSync(upload.photoPath), isNull);
    });

    test('getPhotoBytes returns null cleanly when offline or missing', () async {
      final service = ProfilePhotoService(
        enableDiskCache: false,
        downloader: (path) async => throw Exception('offline'),
      );

      expect(await service.getPhotoBytes(null), isNull);
      expect(await service.getPhotoBytes(''), isNull);
      expect(await service.getPhotoBytes('inst-1/users/u1.jpg'), isNull);
    });
  });

  group('Model photo_path serialization', () {
    test('User preserves and clears photoPath across map/json/copyWith', () {
      final user = User(
        id: 'u1',
        username: 'hassan',
        displayName: 'Hassan',
        email: 'hassan@example.com',
        role: UserRole.admin,
        photoPath: 'inst/users/u1.jpg',
      );

      expect(user.toMap()['photo_path'], 'inst/users/u1.jpg');
      expect(user.toSupabaseJson()['photo_path'], 'inst/users/u1.jpg');
      expect(User.fromMap(user.toMap()).photoPath, 'inst/users/u1.jpg');
      expect(user.copyWith(photoPath: null).photoPath, isNull);
    });

    test('Student preserves and clears photoPath across map/json/copyWith', () {
      final student = Student(
        id: 's1',
        name: 'Ali',
        rollNumber: 'CIT-01',
        classId: 'c1',
        photoPath: 'inst/students/s1.jpg',
      );

      expect(student.toMap()['photo_path'], 'inst/students/s1.jpg');
      expect(student.toSupabaseJson()['photo_path'], 'inst/students/s1.jpg');
      expect(Student.fromMap(student.toMap()).photoPath, 'inst/students/s1.jpg');
      expect(student.copyWith(photoPath: null).photoPath, isNull);
    });
  });

  group('SchemaMigrationV16', () {
    test('adds nullable photo_path column to users and students idempotently',
        () async {
      final db = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await db.execute('CREATE TABLE users (id TEXT PRIMARY KEY)');
      await db.execute('CREATE TABLE students (id TEXT PRIMARY KEY)');

      await SchemaMigrationV16.execute(db);
      await SchemaMigrationV16.execute(db); // idempotent re-run

      final userCols = await db.rawQuery("PRAGMA table_info('users')");
      final studentCols = await db.rawQuery("PRAGMA table_info('students')");

      expect(userCols.any((c) => c['name'] == 'photo_path'), isTrue);
      expect(studentCols.any((c) => c['name'] == 'photo_path'), isTrue);
      await db.close();
    });
  });

  group('ProfileAvatar widget', () {
    testWidgets('falls back to initials when photoPath is null', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(
              displayName: 'Hassan',
              photoPath: null,
            ),
          ),
        ),
      );

      expect(find.text('H'), findsOneWidget);
      final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
      expect(avatar.backgroundImage, isNull);
    });

    testWidgets('falls back to initials when download fails offline',
        (tester) async {
      final service = ProfilePhotoService(
        enableDiskCache: false,
        downloader: (path) async => throw Exception('offline'),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(
              displayName: 'Hassan',
              photoPath: 'inst/users/u1.jpg',
              photoService: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('H'), findsOneWidget);
      final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
      expect(avatar.backgroundImage, isNull);
    });

    testWidgets('displays MemoryImage when photo bytes are cached',
        (tester) async {
      final sampleJpeg = ProfilePhotoService.compressToPortraitJpeg(
        _makeSamplePng(width: 200, height: 250),
      );
      final service = ProfilePhotoService(
        enableDiskCache: false,
        uploader: (path, bytes, contentType) async {},
        dbUpdater: ({required table, required id, required photoPath}) async {},
      );
      await service.uploadUserPhoto(
        userId: 'u1',
        instituteId: 'inst',
        rawBytes: sampleJpeg,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileAvatar(
              displayName: 'Hassan',
              photoPath: 'inst/users/u1.jpg',
              photoService: service,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
      expect(avatar.backgroundImage, isA<MemoryImage>());
      expect(find.text('H'), findsNothing);
    });
  });
}
