import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/arib_sound.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/antenna_monitor_screen.dart';
import 'package:tmhb/ui/antenna_signal_graph.dart';

void main() {
  final dttbChannel = LiveChannel(
    id: '0/video/LiveTuner/DTTB/ch?nid=7ed0&tsid=7ed0&svid=4800',
    bandId: '0/video/LiveTuner/DTTB',
    networkId: 0x7ed0,
    transportStreamId: 0x7ed0,
    serviceId: 0x4800,
    channelName: 'CH1',
    programTitle: 'テスト番組',
  );

  final bsChannel = LiveChannel(
    id: '0/video/LiveTuner/BS/ch?nid=4&tsid=40f1&svid=65',
    bandId: '0/video/LiveTuner/BS',
    networkId: 4,
    transportStreamId: 0x40f1,
    serviceId: 101,
    channelName: 'BS1',
    programTitle: 'BSテスト番組',
  );

  final tokenProvider = TokenProvider(
    TokenProvider.derivePin('00:11:22:33:44:55'),
  );

  Future<void> noDelay(Duration _) async {}

  LiveStartDiagnosticsService buildService(
    MockClient client, {
    bool withAuth = true,
    int sampleCount = 1,
  }) {
    return LiveStartDiagnosticsService(
      plain: WebApiTransport('192.0.2.10', client: client),
      authed: WebApiTransport(
        '192.0.2.10',
        client: client,
        tokenProvider: withAuth ? tokenProvider : null,
      ),
      delay: noDelay,
      tunerReleaseDelay: Duration.zero,
      antennaSettleDelay: Duration.zero,
      sampleCount: sampleCount,
      sampleInterval: Duration.zero,
    );
  }

  group('isTailscaleIpv4Address', () {
    test('matches 100.64.0.0/10 and rejects LAN / outside ranges', () {
      expect(isTailscaleIpv4Address('100.64.0.1'), isTrue);
      expect(isTailscaleIpv4Address('100.100.10.20'), isTrue);
      expect(isTailscaleIpv4Address('100.127.255.254'), isTrue);
      expect(isTailscaleIpv4Address('100.63.255.255'), isFalse);
      expect(isTailscaleIpv4Address('100.128.0.1'), isFalse);
      expect(isTailscaleIpv4Address('192.0.2.10'), isFalse);
      expect(isTailscaleIpv4Address('example.local'), isFalse);
    });
  });

  group('buildNetworkUnreachableDiagnosis Tailscale wording guard', () {
    test('omits Tailscale wording completely when not relevant', () {
      final d = buildNetworkUnreachableDiagnosis(
        tailscaleRelevant: false,
        vpnActive: false,
      );
      expect(d.cause, LiveFailureCause.networkUnreachable);
      expect(d.tailscaleHintIncluded, isFalse);
      expect(d.headline, isNot(contains('Tailscale')));
      expect(d.guidance, isNot(contains('Tailscale')));
    });

    test('mentions Tailscale when relevant and VPN inactive', () {
      final d = buildNetworkUnreachableDiagnosis(
        tailscaleRelevant: true,
        vpnActive: false,
      );
      expect(d.tailscaleHintIncluded, isTrue);
      expect(d.guidance, contains('Tailscale'));
    });

    test('mentions Tailscale VPN when relevant and VPN active', () {
      final d = buildNetworkUnreachableDiagnosis(
        tailscaleRelevant: true,
        vpnActive: true,
      );
      expect(d.tailscaleHintIncluded, isTrue);
      expect(d.guidance, contains('Tailscale'));
    });
  });

  group('LiveStartDiagnosticsService', () {
    test('reports networkUnreachable when boxStatusListGet fails', () async {
      final client = MockClient((req) async {
        throw http.ClientException('connection refused');
      });
      final service = buildService(client);
      final res = await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: false,
        vpnActive: false,
      );
      expect(res.cause, LiveFailureCause.networkUnreachable);
      expect(res.guidance, isNot(contains('Tailscale')));
    });

    test('reports bcasError and skips antenna probe when B-CAS status != 1', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add(req.url.path);
        if (req.url.path == '/status/boxStatusListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'BCASCardInsertStatus': {'status': 0},
              'tvTimerInfoStatus': {'nowId': ''},
            }),
            200,
          );
        }
        return http.Response('{"errorcode":0}', 200);
      });
      final service = buildService(client);
      final res = await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: true,
        vpnActive: true,
      );
      expect(res.cause, LiveFailureCause.bcasError);
      expect(res.guidance, isNot(contains('Tailscale')));
      expect(calls, ['/status/boxStatusListGet']);
    });

    test('reports tunerBusy and skips antenna probe when recording is active', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add(req.url.path);
        if (req.url.path == '/status/boxStatusListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'BCASCardInsertStatus': {'status': 1},
              'tvTimerInfoStatus': {'nowId': 'rec123'},
            }),
            200,
          );
        }
        return http.Response('{"errorcode":0}', 200);
      });
      final service = buildService(client);
      final res = await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: true,
        vpnActive: true,
      );
      expect(res.cause, LiveFailureCause.tunerBusy);
      expect(calls, ['/status/boxStatusListGet']);
    });

    test('reports tunerBusy and skips antenna probe when another client streams', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add(req.url.path);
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
          return http.Response(
            jsonEncode({'errorcode': 0, 'number': 1}),
            200,
          );
        }
        return http.Response('{"errorcode":0}', 200);
      });
      final service = buildService(client);
      final res = await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: false,
        vpnActive: false,
      );
      expect(res.cause, LiveFailureCause.tunerBusy);
      expect(calls, [
        '/status/boxStatusListGet',
        '/status/dtcpipClientListGet',
      ]);
    });

    test('measures DTTB poor antenna BER and guarantees Stop call', () async {
      final calls = <String>[];
      final client = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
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
        if (req.url.path == '/status/channelListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'channel': [
                {
                  'networkId': 0x7ed0,
                  'transportStreamId': 0x7ed0,
                  'serviceId': 0x4800,
                  'serviceType': 1,
                  'channelNumber': 11,
                  'serviceName': 'CH1',
                  'freqChannelNo': '48',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          expect(req.headers['X-DTVToken'], isNotEmpty);
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          expect(req.url.queryParameters['freqChannelNo'], '48');
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': 32,
              'BER': 2.205882e-02,
              'strength': -7533,
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          expect(req.headers['X-DTVToken'], isNotEmpty);
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":100}', 200);
      });
      final service = buildService(client);
      final res = await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: true,
        vpnActive: true,
      );
      expect(res.cause, LiveFailureCause.antennaSignalPoor);
      expect(res.measurement, isNotNull);
      expect(res.measurement!.isPoorSignal, isTrue);
      expect(
        res.measurement!.formattedSummary,
        'UHF 48・受信レベル 32/80・エラー率(BER) 2.21%',
      );
      expect(res.guidance, isNot(contains('Tailscale')));
      expect(calls, [
        'GET /status/boxStatusListGet',
        'GET /status/dtcpipClientListGet',
        'GET /status/channelListGet',
        'POST /status/channelPhysicalInfoGetStart',
        'GET /status/channelPhysicalInfoGet',
        'POST /status/channelPhysicalInfoGetStop',
      ]);
    });

    test('measures BS healthy antenna via tp param', () async {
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
        if (req.url.path == '/status/channelListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'channel': [
                {
                  'networkId': 4,
                  'transportStreamId': 0x40f1,
                  'serviceId': 101,
                  'serviceType': 1,
                  'channelNumber': 101,
                  'serviceName': 'BS1',
                  'tp': '15',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart' ||
            req.url.path == '/status/channelPhysicalInfoGetStop') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          expect(req.url.queryParameters['tp'], '15');
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': 50,
              'BER': 0.0,
            }),
            200,
          );
        }
        return http.Response('{"errorcode":100}', 200);
      });
      final service = buildService(client);
      final res = await service.diagnose(
        channel: bsChannel,
        tailscaleRelevant: false,
        vpnActive: false,
      );
      expect(res.cause, LiveFailureCause.antennaSignalHealthyNoVideo);
      expect(res.measurement!.isPoorSignal, isFalse);
      expect(
        res.measurement!.formattedSummary,
        'BS TP 15・受信レベル 50/60・エラー率(BER) 0.00%',
      );
    });

    test('always invokes Stop and falls back to streamNoData if Get fails', () async {
      var stopCalled = false;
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
        if (req.url.path == '/status/channelListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'channel': [
                {
                  'networkId': 0x7ed0,
                  'transportStreamId': 0x7ed0,
                  'serviceId': 0x4800,
                  'serviceType': 1,
                  'channelNumber': 11,
                  'serviceName': 'CH1',
                  'freqChannelNo': '48',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          return http.Response('{"errorcode":100}', 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCalled = true;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":100}', 200);
      });
      final service = buildService(client);
      final res = await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: false,
        vpnActive: false,
      );
      expect(stopCalled, isTrue);
      expect(res.cause, LiveFailureCause.streamNoData);
      expect(res.measurement, isNull);
    });

    test('multi-sample probing catches 61<->24 wind swings and reports live progress', () async {
      final readings = [
        (level: 61, ber: 0.0),
        (level: 28, ber: 0.0150),
        (level: 60, ber: 0.0),
        (level: 24, ber: 0.0221),
        (level: 61, ber: 0.0),
        (level: 30, ber: 0.0110),
      ];
      var sampleIdx = 0;
      var stopCalls = 0;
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
        if (req.url.path == '/status/channelListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'channel': [
                {
                  'networkId': 0x7ed0,
                  'transportStreamId': 0x7ed0,
                  'serviceId': 0x4800,
                  'serviceType': 1,
                  'channelNumber': 11,
                  'serviceName': 'CH1',
                  'freqChannelNo': '35',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          final r = readings[sampleIdx++];
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': r.level,
              'BER': r.ber,
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCalls++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":100}', 200);
      });
      final progressStatuses = <String>[];
      final service = buildService(client, sampleCount: 6);
      final res = await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: false,
        vpnActive: false,
        onAntennaProgress: (p) => progressStatuses.add(p.formattedStatus),
      );
      expect(stopCalls, 1);
      expect(progressStatuses.length, 6);
      expect(progressStatuses.first, contains('(1/6)'));
      expect(progressStatuses[1], contains('（28〜61）'));
      expect(res.cause, LiveFailureCause.antennaSignalPoor);
      expect(res.headline, contains('激しく変動'));
      expect(res.measurement!.isUnstableFluctuation, isTrue);
      expect(res.measurement!.minLevel, 24);
      expect(res.measurement!.maxLevel, 61);
      expect(
        res.measurement!.formattedSummary,
        'UHF 35・受信レベル 24〜61/80（変動大）・最大エラー率(BER) 2.21%',
      );
    });

    test('cancelling mid-probe stops early and still invokes Stop', () async {
      var getCalls = 0;
      var stopCalls = 0;
      var cancelled = false;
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
        if (req.url.path == '/status/channelListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'channel': [
                {
                  'networkId': 0x7ed0,
                  'transportStreamId': 0x7ed0,
                  'serviceId': 0x4800,
                  'serviceType': 1,
                  'channelNumber': 11,
                  'serviceName': 'CH1',
                  'freqChannelNo': '35',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          getCalls++;
          return http.Response(
            jsonEncode({'errorcode': 0, 'antennaLevel': 61, 'BER': 0.0}),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCalls++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":100}', 200);
      });
      final service = buildService(client, sampleCount: 6);
      await service.diagnose(
        channel: dttbChannel,
        tailscaleRelevant: false,
        vpnActive: false,
        onAntennaProgress: (p) {
          if (p.sampleIndex >= 2) cancelled = true;
        },
        isCancelled: () => cancelled,
      );
      expect(getCalls, 2);
      expect(stopCalls, 1);
    });
  });

  group('groupPhysicalAntennaChannels', () {
    test('deduplicates subchannels, drops 1seg when TV exists, and sorts numerically', () {
      const channels = [
        Channel(
          broadcastingType: 2,
          networkId: 1,
          transportStreamId: 1,
          serviceId: 101,
          serviceType: 1,
          channelNumber: 11,
          serviceName: '放送局B 1',
          freqChannelNo: '48',
        ),
        Channel(
          broadcastingType: 2,
          networkId: 2,
          transportStreamId: 2,
          serviceId: 201,
          serviceType: 1,
          channelNumber: 41,
          serviceName: '放送局A 1',
          freqChannelNo: '35',
        ),
        Channel(
          broadcastingType: 2,
          networkId: 2,
          transportStreamId: 2,
          serviceId: 202,
          serviceType: 1,
          channelNumber: 42,
          serviceName: '放送局A 2',
          freqChannelNo: '35',
        ),
        Channel(
          broadcastingType: 2,
          networkId: 2,
          transportStreamId: 2,
          serviceId: 299,
          serviceType: 192,
          channelNumber: 491,
          serviceName: 'ワンセグ',
          freqChannelNo: '35',
        ),
      ];
      final grouped = groupPhysicalAntennaChannels(channels);
      expect(grouped.length, 2);
      expect(grouped.first.physicalValue, '35');
      expect(grouped.first.physicalLabel, 'UHF 35');
      expect(grouped.first.serviceNames, ['放送局A 1', '放送局A 2']);
      expect(grouped.first.displayTitle, 'UHF 35  放送局A 1 ほか1局');
      expect(grouped[1].physicalValue, '48');
    });
  });

  group('AntennaSignalMonitor', () {
    test('streams continuous samples, detects fluctuation, and guarantees Stop on dispose', () async {
      final readings = [61, 26, 60, 22];
      var idx = 0;
      var stopCalls = 0;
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
          final level = readings[idx < readings.length ? idx++ : readings.length - 1];
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': level,
              'BER': level < 30 ? 0.021 : 0.0,
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCalls++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":100}', 200);
      });

      final gotFour = Completer<AntennaMonitorState>();
      final monitor = AntennaSignalMonitor(
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        isReceptionCheckOnly: true,
        delay: (_) async => Future<void>.delayed(const Duration(milliseconds: 1)),
        tunerReleaseDelay: Duration.zero,
        settleDelay: Duration.zero,
        pollInterval: const Duration(milliseconds: 5),
        onStateChanged: (s) {
          if (s.samples.length >= 4 && !gotFour.isCompleted) {
            gotFour.complete(s);
          }
        },
      );

      await monitor.startForPhysicalTarget(
        broadcastingType: 2,
        physicalValue: '35',
      );
      final snap = await gotFour.future.timeout(const Duration(seconds: 3));
      expect(snap.phase, AntennaMonitorPhase.monitoring);
      expect(snap.sessionMinLevel, 22);
      expect(snap.sessionMaxLevel, 61);
      expect(snap.latestMeasurement!.isUnstableFluctuation, isTrue);
      expect(snap.diagnosis!.headline, contains('激しく変動'));

      await monitor.dispose();
      expect(stopCalls, 1);
    });

    test('blocks without calling Start when recording is active', () async {
      var startCalled = false;
      final client = MockClient((req) async {
        if (req.url.path == '/status/boxStatusListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'BCASCardInsertStatus': {'status': 1},
              'tvTimerInfoStatus': {'nowId': 'rec-active'},
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          startCalled = true;
        }
        return http.Response('{"errorcode":0}', 200);
      });
      final monitor = AntennaSignalMonitor(
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        delay: noDelay,
        tunerReleaseDelay: Duration.zero,
        settleDelay: Duration.zero,
      );
      await monitor.startForPhysicalTarget(
        broadcastingType: 2,
        physicalValue: '35',
      );
      expect(startCalled, isFalse);
      expect(monitor.state.phase, AntennaMonitorPhase.blocked);
      expect(monitor.state.diagnosis!.cause, LiveFailureCause.tunerBusy);
      await monitor.dispose();
    });

    test('auto-stops and calls Stop when autoStopDuration elapses', () async {
      var stopCalls = 0;
      var fakeNow = DateTime(2026, 12, 1, 18, 0, 0);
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
          fakeNow = fakeNow.add(const Duration(minutes: 6));
          return http.Response(
            jsonEncode({'errorcode': 0, 'antennaLevel': 58, 'BER': 0.0}),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCalls++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":0}', 200);
      });
      final stopped = Completer<AntennaMonitorState>();
      final monitor = AntennaSignalMonitor(
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        delay: (_) async => Future<void>.delayed(const Duration(milliseconds: 1)),
        now: () => fakeNow,
        tunerReleaseDelay: Duration.zero,
        settleDelay: Duration.zero,
        pollInterval: const Duration(milliseconds: 5),
        autoStopDuration: const Duration(minutes: 5),
        onStateChanged: (s) {
          if (s.phase == AntennaMonitorPhase.stopped && !stopped.isCompleted) {
            stopped.complete(s);
          }
        },
      );
      await monitor.startForPhysicalTarget(
        broadcastingType: 2,
        physicalValue: '35',
      );
      final finalState = await stopped.future.timeout(const Duration(seconds: 3));
      expect(finalState.stopReason, contains('自動停止'));
      expect(stopCalls, 1);
      await monitor.dispose();
    });
  });

  group('AntennaSignalPanel & AntennaMonitorScreen widgets', () {
    testWidgets('AntennaSignalPanel renders live chart, bar meter, and stats', (
      tester,
    ) async {
      final now = DateTime(2026, 12, 1, 18, 0, 0);
      final state = AntennaMonitorState(
        phase: AntennaMonitorPhase.monitoring,
        broadcastingType: 2,
        physicalChannelLabel: 'UHF 35',
        maxAntennaLevel: 80,
        samples: [
          AntennaSignalSample(at: now, antennaLevel: 61, maxAntennaLevel: 80, ber: 0.0),
          AntennaSignalSample(
            at: now.add(const Duration(seconds: 1)),
            antennaLevel: 24,
            maxAntennaLevel: 80,
            ber: 0.022,
          ),
        ],
        sessionMinLevel: 24,
        sessionMaxLevel: 61,
        sessionWorstBer: 0.022,
        totalSampleCount: 2,
        diagnosis: buildAntennaMeasurementDiagnosis(
          const AntennaMeasurement(
            broadcastingType: 2,
            physicalChannelLabel: 'UHF 35',
            antennaLevel: 24,
            maxAntennaLevel: 80,
            ber: 0.022,
            minAntennaLevel: 24,
            maxMeasuredAntennaLevel: 61,
            maxBer: 0.022,
            sampleCount: 2,
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AntennaSignalPanel(state: state, forceDark: true),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('antenna_signal_panel')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('antenna_signal_scrolling_chart')),
        findsOneWidget,
      );
      expect(find.text('24'), findsWidgets);
      expect(find.textContaining('変動大'), findsOneWidget);
      expect(find.textContaining('視聴できません'), findsOneWidget);
    });

    testWidgets('AntennaMonitorScreen loads channels and cleanly stops on exit', (
      tester,
    ) async {
      var stopCalls = 0;
      final client = MockClient((req) async {
        if (req.url.path == '/status/channelListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'channel': [
                {
                  'networkId': 0x7ed0,
                  'transportStreamId': 0x7ed0,
                  'serviceId': 0x4800,
                  'serviceType': 1,
                  'channelNumber': 41,
                  'serviceName': 'CH1',
                  'freqChannelNo': '35',
                },
              ],
            }),
            200,
          );
        }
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
            jsonEncode({'errorcode': 0, 'antennaLevel': 61, 'BER': 0.0}),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCalls++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":0}', 200);
      });
      const reg = RegisteredNasne(
        host: '192.0.2.10',
        udn: 'uuid:test',
        friendlyName: 'TestNasne',
        macAddr: '00:11:22:33:44:55',
      );
      final store = InMemoryKeyValueStore();
      final fakeSound = _FakeAntennaTonePlayer();
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            httpClientProvider.overrideWithValue(client),
            aribSoundPlayerProvider.overrideWithValue(fakeSound),
            registrationsProvider.overrideWith(
              () => _FixedRegistrationsNotifier(const [reg]),
            ),
          ],
          child: const MaterialApp(
            home: AntennaMonitorScreen(initialHost: '192.0.2.10'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('アンテナ受信レベル確認'), findsOneWidget);
      expect(find.textContaining('UHF 35'), findsWidgets);

      // Beep starts ON by default and starts pitch-mapped continuous tone.
      expect(find.text('ビープ音 ON'), findsOneWidget);
      expect(fakeSound.playedFreqs, isNotEmpty);
      expect(
        fakeSound.playedFreqs.last,
        closeTo(antennaToneFrequencyHz(level: 61, maxLevel: 80), 0.1),
      );

      // Toggling OFF silences the tone.
      final stopsBeforeToggle = fakeSound.stopCount;
      await tester.tap(find.byKey(const ValueKey('antenna_beep_toggle_button')));
      await tester.pump();
      expect(find.text('ビープ音 OFF'), findsOneWidget);
      expect(fakeSound.stopCount, greaterThan(stopsBeforeToggle));

      // Verify entire diagnosis box and footer note still fit inside 960x540
      // Fire TV viewport with zero vertical clipping.
      final diagRect = tester.getRect(
        find.byKey(const ValueKey('live_failure_diagnosis_box')),
      );
      final footerRect = tester.getRect(
        find.byKey(const ValueKey('antenna_monitor_footer_note')),
      );
      expect(diagRect.bottom, lessThanOrEqualTo(540.0));
      expect(footerRect.bottom, lessThanOrEqualTo(540.0));

      // Unmount screen and ensure both stopAntennaTone & channelPhysicalInfoGetStop fired.
      final stopsBeforeExit = fakeSound.stopCount;
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump(const Duration(milliseconds: 400));
      expect(stopCalls, greaterThanOrEqualTo(1));
      expect(fakeSound.stopCount, greaterThan(stopsBeforeExit));
    });

    test('antennaToneFrequencyHz maps level monotonically from 260 Hz to 1320 Hz', () {
      expect(antennaToneFrequencyHz(level: 0, maxLevel: 80), closeTo(260.0, 0.1));
      expect(antennaToneFrequencyHz(level: 80, maxLevel: 80), closeTo(1320.0, 0.1));
      expect(antennaToneFrequencyHz(level: -10, maxLevel: 80), closeTo(260.0, 0.1));
      expect(antennaToneFrequencyHz(level: 99, maxLevel: 80), closeTo(1320.0, 0.1));
      expect(
        antennaToneFrequencyHz(level: 60, maxLevel: 80),
        greaterThan(antennaToneFrequencyHz(level: 30, maxLevel: 80)),
      );
    });
  });

  group('PlayerScreen live diagnostics & TV chase suggestion contracts', () {
    test('uses Icons.history, neutral reconnect pill, live graph, freeze fix, and Live wording', () {
      final src = File('lib/ui/player_screen.dart').readAsStringSync();
      expect(src, isNot(contains('Icons.timelapse')));
      expect(src, isNot(contains('回線再接続中')));
      expect(src, isNot(contains("'回線が不安定です'")));
      expect(src, contains('Icons.history'));
      expect(src, contains("'映像を再接続中…'"));
      expect(src, contains("'受信・回線が不安定です'"));
      expect(src, contains("'視聴を開始できませんでした。'"));
      expect(src, contains("'視聴を続けられませんでした。'"));
      expect(src, contains("'視聴が中断されました'"));
      expect(src, contains('AntennaSignalPanel('));
      expect(src, contains('live_silent_freeze'));
      expect(src, contains('interrupt_check_reception_button'));
      expect(src, contains('WidgetsBindingObserver'));
      expect(src, contains('didChangeAppLifecycleState'));
      expect(src, contains('_playingNow && !_buffering && aheadSec >= 1'));
      expect(src, contains('_cancelActiveLiveDiagnosis()'));
      expect(src, contains('_focusChaseSuggestionBannerIfVisible()'));
      expect(src, contains('_dismissChaseSuggestionBanner(fromBackKey: true)'));
      expect(src, contains('error_recheck_reception_button'));
      expect(src, contains('suspendable.suspendUpstream()'));
      expect(src, contains('左右キーで選択・決定 / 戻るで閉じる'));
    });
  });
}

class _FixedRegistrationsNotifier extends RegistrationsNotifier {
  _FixedRegistrationsNotifier(this._items);
  final List<RegisteredNasne> _items;

  @override
  Future<List<RegisteredNasne>> build() async => _items;
}

class _FakeAntennaTonePlayer extends AribSoundPlayer {
  _FakeAntennaTonePlayer()
      : super(isAndroidOverride: false, isNativeWavSupportedOverride: false);

  final List<double> playedFreqs = [];
  int stopCount = 0;

  @override
  Future<bool> setAntennaTone(double frequencyHz) async {
    playedFreqs.add(frequencyHz);
    return true;
  }

  @override
  Future<void> stopAntennaTone() async {
    stopCount++;
  }
}
