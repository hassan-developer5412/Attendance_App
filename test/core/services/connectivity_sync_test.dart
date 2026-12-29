import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:attendance_app/core/services/connectivity_service.dart';
import 'package:attendance_app/core/services/sync_service.dart';

void main() {
  group('ConnectivityService', () {
    late StreamController<List<ConnectivityResult>> controller;

    setUp(() {
      controller = StreamController<List<ConnectivityResult>>.broadcast();
    });

    tearDown(() async {
      await controller.close();
    });

    test('flips offline immediately when interface disconnects', () async {
      var probeCalls = 0;
      final service = ConnectivityService.forTesting(
        checkConnectivity: () async => <ConnectivityResult>[
          ConnectivityResult.wifi,
        ],
        onConnectivityChanged: controller.stream,
        reachabilityProbe: () async {
          probeCalls++;
          return true;
        },
        debounceDuration: const Duration(milliseconds: 50),
      );
      addTearDown(service.dispose);

      await service.start();
      expect(service.isOnline, isTrue);
      expect(probeCalls, 1);

      controller.add(<ConnectivityResult>[ConnectivityResult.none]);
      await Future<void>.delayed(Duration.zero);

      expect(service.hasNetworkInterface, isFalse);
      expect(service.isOnline, isFalse);
      expect(probeCalls, 1);
    });

    test('detects captive portal / dead router when probe fails', () async {
      final service = ConnectivityService.forTesting(
        checkConnectivity: () async => <ConnectivityResult>[
          ConnectivityResult.wifi,
        ],
        onConnectivityChanged: controller.stream,
        reachabilityProbe: () async => false,
        debounceDuration: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);

      await service.start();
      expect(service.hasNetworkInterface, isTrue);
      expect(service.isOnline, isFalse);
    });

    test('debounces rapid interface-connected events into one probe', () async {
      var probeCalls = 0;
      final service = ConnectivityService.forTesting(
        checkConnectivity: () async => <ConnectivityResult>[
          ConnectivityResult.none,
        ],
        onConnectivityChanged: controller.stream,
        reachabilityProbe: () async {
          probeCalls++;
          return true;
        },
        debounceDuration: const Duration(milliseconds: 60),
      );
      addTearDown(service.dispose);

      await service.start();
      expect(service.isOnline, isFalse);
      expect(probeCalls, 0);

      controller.add(<ConnectivityResult>[ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      controller.add(<ConnectivityResult>[ConnectivityResult.mobile]);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      controller.add(<ConnectivityResult>[ConnectivityResult.wifi]);

      // Wait for debounce to fire.
      await Future<void>.delayed(const Duration(milliseconds: 120));

      expect(probeCalls, 1);
      expect(service.isOnline, isTrue);
    });
  });

  group('SyncService connectivity integration', () {
    late StreamController<List<ConnectivityResult>> controller;
    late ConnectivityService connectivity;
    var probeResult = true;

    setUp(() {
      probeResult = true;
      controller = StreamController<List<ConnectivityResult>>.broadcast();
      connectivity = ConnectivityService.forTesting(
        checkConnectivity: () async => <ConnectivityResult>[
          ConnectivityResult.wifi,
        ],
        onConnectivityChanged: controller.stream,
        reachabilityProbe: () async => probeResult,
        debounceDuration: Duration.zero,
      );
    });

    tearDown(() async {
      SyncService.instance.stop();
      SyncService.instance.resetStatusForTesting();
      connectivity.dispose();
      await controller.close();
    });

    test('offline flips isOnline=false, sets SyncState.offline, and pauses timer',
        () async {
      var reconnectFlushes = 0;
      SyncService.instance.setConnectivityServiceForTesting(
        connectivity,
        onReconnect: () async {
          reconnectFlushes++;
        },
      );

      await SyncService.instance.start();
      expect(SyncService.instance.isOnline, isTrue);
      expect(SyncService.instance.syncState, SyncState.idle);
      expect(SyncService.instance.isTimerActive, isTrue);

      // Simulate instant interface disconnect.
      controller.add(<ConnectivityResult>[ConnectivityResult.none]);
      await Future<void>.delayed(Duration.zero);

      expect(SyncService.instance.isOnline, isFalse);
      expect(SyncService.instance.syncState, SyncState.offline);
      expect(SyncService.instance.isTimerActive, isFalse);
      expect(reconnectFlushes, 0);

      // Simulate connectivity returning.
      probeResult = true;
      controller.add(<ConnectivityResult>[ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(SyncService.instance.isOnline, isTrue);
      expect(SyncService.instance.syncState, SyncState.idle);
      expect(SyncService.instance.isTimerActive, isTrue);
      expect(reconnectFlushes, 1);
    });

    test('start() while offline defers timer until connectivity returns',
        () async {
      probeResult = false;
      var reconnectFlushes = 0;
      SyncService.instance.setConnectivityServiceForTesting(
        connectivity,
        onReconnect: () async {
          reconnectFlushes++;
        },
      );

      await SyncService.instance.start();
      expect(SyncService.instance.isOnline, isFalse);
      expect(SyncService.instance.syncState, SyncState.offline);
      expect(SyncService.instance.isTimerActive, isFalse);

      probeResult = true;
      controller.add(<ConnectivityResult>[ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(SyncService.instance.isOnline, isTrue);
      expect(SyncService.instance.syncState, SyncState.idle);
      expect(SyncService.instance.isTimerActive, isTrue);
      expect(reconnectFlushes, 1);
    });
  });
}
