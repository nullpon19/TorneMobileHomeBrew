import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

void main() {
  const target = NasneMonitorTarget(
    host: '192.0.2.10',
    friendlyName: 'TestNasne',
    macAddr: '00:11:22:33:44:55',
    enabled: true,
  );

  group('NasneMonitorConfig & DiskStore', () {
    test('round-trips config and state atomically on disk', () async {
      final dir = await Directory.systemTemp.createTemp('nasne_mon_test_');
      addTearDown(() => dir.delete(recursive: true));
      final store = NasneMonitorDiskStore(dir);

      const cfg = NasneMonitorConfig(
        enabled: true,
        intervalMinutes: 10,
        networkCondition: NasneMonitorNetworkCondition.always,
        monitorNetwork: true,
        failureThreshold: 3,
        notifyOnRecovery: false,
        monitorSignal: true,
        signalBroadcastingType: 3,
        signalPhysicalValue: '15',
        signalPhysicalLabel: 'BS TP 15',
        signalMinLevel: 28,
        showOngoingStatusNotification: false,
        targets: [target],
      );
      await store.writeConfig(cfg);
      final readCfg = await store.readConfig();
      expect(readCfg.enabled, isTrue);
      expect(readCfg.intervalMinutes, 10);
      expect(readCfg.networkCondition, NasneMonitorNetworkCondition.always);
      expect(readCfg.failureThreshold, 3);
      expect(readCfg.notifyOnRecovery, isFalse);
      expect(readCfg.monitorSignal, isTrue);
      expect(readCfg.signalBroadcastingType, 3);
      expect(readCfg.signalPhysicalValue, '15');
      expect(readCfg.signalMinLevel, 28);
      expect(readCfg.showOngoingStatusNotification, isFalse);
      expect(readCfg.targets.single.macAddr, '00:11:22:33:44:55');
    });
  });

  group('NasneHealthChecker', () {
    test('fires offline notification on threshold and recovery notification when back online', () async {
      var reachable = false;
      final client = MockClient((req) async {
        if (!reachable) {
          throw const SocketException('unreachable');
        }
        return http.Response(
          jsonEncode({
            'errorcode': 0,
            'BCASCardInsertStatus': {'status': 1},
            'tvTimerInfoStatus': {'nowId': ''},
          }),
          200,
        );
      });

      final checker = NasneHealthChecker(
        transportFactory: (host, {tokenProvider}) => WebApiTransport(
          host,
          client: client,
          tokenProvider: tokenProvider,
        ),
        delay: (_) async {},
        signalSettleDelay: Duration.zero,
      );

      const config = NasneMonitorConfig(
        enabled: true,
        monitorNetwork: true,
        failureThreshold: 2,
        notifyOnRecovery: true,
        monitorSignal: false,
        targets: [target],
      );

      // Failure 1 -> below threshold, no notification yet.
      final r1 = await checker.checkAll(
        config: config,
        previousState: const NasneMonitorState(),
      );
      expect(r1.notifications, isEmpty);
      expect(r1.state.hostStatus(target.host)!.consecutiveFailures, 1);

      // Failure 2 -> reaches threshold 2 -> offline notification!
      final r2 = await checker.checkAll(
        config: config,
        previousState: r1.state,
      );
      expect(r2.notifications.length, 1);
      expect(r2.notifications.single.kind, 'offline');
      expect(
        r2.state.hostStatus(target.host)!.networkStatus,
        NasneNetworkHealth.offline,
      );

      // Back online -> recovery notification!
      reachable = true;
      final r3 = await checker.checkAll(
        config: config,
        previousState: r2.state,
      );
      expect(r3.notifications.length, 1);
      expect(r3.notifications.single.kind, 'online');
      expect(
        r3.state.hostStatus(target.host)!.networkStatus,
        NasneNetworkHealth.online,
      );
    });

    test('skips spot signal check when recording, viewing, or upcoming schedule <= 3 min', () async {
      var startCalled = false;
      var nowId = 'rec-active';
      var clients = 0;
      var nextId = '';
      final now = DateTime(2026, 12, 5, 12, 0, 0);

      final client = MockClient((req) async {
        if (req.url.path == '/status/boxStatusListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'BCASCardInsertStatus': {'status': 1},
              'tvTimerInfoStatus': {'nowId': nowId, 'nextId': nextId},
            }),
            200,
          );
        }
        if (req.url.path == '/status/dtcpipClientListGet') {
          return http.Response(
            jsonEncode({'errorcode': 0, 'number': clients}),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          startCalled = true;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":0}', 200);
      });

      final checker = NasneHealthChecker(
        transportFactory: (host, {tokenProvider}) => WebApiTransport(
          host,
          client: client,
          tokenProvider: tokenProvider,
        ),
        now: () => now,
        loadNextScheduleStart: (_) async => now.add(const Duration(minutes: 2)),
        delay: (_) async {},
        signalSettleDelay: Duration.zero,
      );

      const config = NasneMonitorConfig(
        enabled: true,
        monitorNetwork: true,
        monitorSignal: true,
        signalBroadcastingType: 2,
        signalPhysicalValue: '48',
        signalPhysicalLabel: 'UHF 48',
        signalMinLevel: 38,
        targets: [target],
      );

      // 1) Active recording
      final r1 = await checker.checkAll(
        config: config,
        previousState: const NasneMonitorState(),
      );
      expect(startCalled, isFalse);
      expect(
        r1.state.hostStatus(target.host)!.lastSkipReason,
        contains('録画中'),
      );

      // 2) Active viewer
      nowId = '';
      clients = 1;
      final r2 = await checker.checkAll(
        config: config,
        previousState: r1.state,
      );
      expect(startCalled, isFalse);
      expect(
        r2.state.hostStatus(target.host)!.lastSkipReason,
        contains('他端末視聴中'),
      );

      // 3) Upcoming schedule within 3 min
      clients = 0;
      nextId = 'next-1';
      final r3 = await checker.checkAll(
        config: config,
        previousState: r2.state,
      );
      expect(startCalled, isFalse);
      expect(
        r3.state.hostStatus(target.host)!.lastSkipReason,
        contains('録画予約開始直前'),
      );
    });

    test('measures spot signal when idle, notifies poor & recovery, and always calls Stop', () async {
      var stopCalls = 0;
      var level = 22;
      var ber = 0.02;

      final client = MockClient((req) async {
        if (req.url.path == '/status/boxStatusListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'BCASCardInsertStatus': {'status': 1},
              'tvTimerInfoStatus': {'nowId': ''},
            }),
            200,
          );
        }
        if (req.url.path == '/status/dtcpipClientListGet') {
          return http.Response(jsonEncode({'errorcode': 0, 'number': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': level,
              'BER': ber,
              'strength': -8000,
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCalls++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":0}', 200);
      });

      final checker = NasneHealthChecker(
        transportFactory: (host, {tokenProvider}) => WebApiTransport(
          host,
          client: client,
          tokenProvider: tokenProvider,
        ),
        delay: (_) async {},
        signalSettleDelay: Duration.zero,
      );

      const config = NasneMonitorConfig(
        enabled: true,
        monitorNetwork: true,
        notifyOnRecovery: true,
        monitorSignal: true,
        signalBroadcastingType: 2,
        signalPhysicalValue: '48',
        signalPhysicalLabel: 'UHF 48',
        signalMinLevel: 38,
        targets: [target],
      );

      final r1 = await checker.checkAll(
        config: config,
        previousState: const NasneMonitorState(),
      );
      expect(stopCalls, 1);
      expect(r1.notifications.single.kind, 'signal_poor');
      expect(
        r1.state.hostStatus(target.host)!.signalStatus,
        NasneSignalHealth.poor,
      );

      level = 60;
      ber = 0.0;
      final r2 = await checker.checkAll(
        config: config,
        previousState: r1.state,
      );
      expect(stopCalls, 2);
      expect(r2.notifications.single.kind, 'signal_good');
      expect(
        r2.state.hostStatus(target.host)!.signalStatus,
        NasneSignalHealth.good,
      );
    });
  });
}
