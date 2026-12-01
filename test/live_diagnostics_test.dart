import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tmhb/core/core.dart';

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

  group('PlayerScreen live diagnostics & TV chase suggestion contracts', () {
    test('uses Icons.history, neutral reconnect pill, live progress, and TV focus', () {
      final src = File('lib/ui/player_screen.dart').readAsStringSync();
      expect(src, isNot(contains('Icons.timelapse')));
      expect(src, isNot(contains('回線再接続中')));
      expect(src, isNot(contains("'回線が不安定です'")));
      expect(src, contains('Icons.history'));
      expect(src, contains("'映像を再接続中…'"));
      expect(src, contains("'受信・回線が不安定です'"));
      expect(src, contains('_playingNow && !_buffering && aheadSec >= 1'));
      expect(src, contains('live_failure_diagnosis_progress'));
      expect(src, contains('_cancelActiveLiveDiagnosis()'));
      expect(src, contains('_focusChaseSuggestionBannerIfVisible()'));
      expect(src, contains('_dismissChaseSuggestionBanner(fromBackKey: true)'));
      expect(src, contains('live_failure_diagnosis_box'));
      expect(src, contains('error_recheck_reception_button'));
      expect(src, contains('suspendable.suspendUpstream()'));
      expect(src, contains('左右キーで選択・決定 / 戻るで閉じる'));
    });
  });
}
