import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/nasne_speed_test_screen.dart';

Uint8List _buildDummyBsVersionTable() {
  // 12-byte header + 1 record (8B triple/flags + 68B basic block = 76B).
  final out = Uint8List(epgVersionTableHeaderSize + 76);
  out[epgVersionTableCountOffset] = 0;
  out[epgVersionTableCountOffset + 1] = 1;
  const off = epgVersionTableHeaderSize;
  // networkId = 4, tsid = 0x40f1, serviceId = 101, flags = 0x8000 (basic)
  out[off] = 0;
  out[off + 1] = 4;
  out[off + 2] = 0x40;
  out[off + 3] = 0xf1;
  out[off + 4] = 0;
  out[off + 5] = 101;
  out[off + 6] = 0x80;
  out[off + 7] = 0x00;
  return out;
}

void main() {
  const tokenProvider = TokenProvider('112233');

  group('RTT summary & speed verdicts', () {
    test('computes min, avg, max, and jitter accurately', () {
      final summary = summarizeRttSamples([10.0, 20.0, 14.0, 26.0]);
      expect(summary.minMs, 10.0);
      expect(summary.maxMs, 26.0);
      expect(summary.avgMs, 17.5);
      // |20-10| + |14-20| + |26-14| = 10 + 6 + 12 = 28 -> 28/3 = 9.333...
      expect(summary.jitterMs, closeTo(9.333, 0.01));
    });

    test('evaluates streaming quality verdicts by Mbps thresholds', () {
      expect(evaluateSpeedTestVerdict(30.0), SpeedTestVerdict.drAll);
      expect(evaluateSpeedTestVerdict(18.0), SpeedTestVerdict.drTerrestrial);
      expect(evaluateSpeedTestVerdict(8.0), SpeedTestVerdict.tripleOrMobileHigh);
      expect(evaluateSpeedTestVerdict(3.5), SpeedTestVerdict.mobileRecommended);
      expect(evaluateSpeedTestVerdict(1.2), SpeedTestVerdict.insufficient);
    });
  });

  group('NasneSpeedTestRunner', () {
    test('measures RTT and falls back cleanly to EPG transfer when no credentials', () async {
      final payload = Uint8List(512 * 1024);
      final client = MockClient((req) async {
        if (req.url.path == '/status/currDateGet') {
          return http.Response(
            jsonEncode({'errorcode': 0, 'time': '2026-12-05T12:00:00+09:00'}),
            200,
          );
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
        if (req.url.path == '/status/EPGVersionInfoGet') {
          return http.Response.bytes(_buildDummyBsVersionTable(), 200);
        }
        if (req.url.path == '/chEpg/EPGGet') {
          expect(req.headers['X-DTVToken'], isNotEmpty);
          return http.Response.bytes(payload, 200);
        }
        return http.Response('{"errorcode":100}', 404);
      });

      final runner = NasneSpeedTestRunner(
        host: '192.0.2.10',
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        httpClient: client,
        hasCredentials: () async => false,
        playbackEngine: const UnsupportedPlaybackEngine(),
        rttSampleCount: 4,
      );

      final res = await runner.run(mode: SpeedTestMode.standard);
      expect(res.phase, SpeedTestPhase.completed);
      expect(res.transferredBytes, payload.length);
      expect(res.downloadMbps, greaterThan(0));
      expect(res.fallbackReason, isNotNull);
    });

    test('supports cancellation cleanly', () async {
      late NasneSpeedTestRunner runner;
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (calls == 2) runner.cancel();
        return http.Response(jsonEncode({'errorcode': 0}), 200);
      });
      runner = NasneSpeedTestRunner(
        host: '192.0.2.10',
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        httpClient: client,
        rttSampleCount: 8,
      );
      final res = await runner.run(mode: SpeedTestMode.lightweight);
      expect(res.phase, SpeedTestPhase.cancelled);
    });
  });

  group('NasneSpeedTestScreen responsive layout', () {
    testWidgets('portrait 360px phone layout wraps verdict badge without overflow', (
      tester,
    ) async {
      final payload = Uint8List(256 * 1024);
      final client = MockClient((req) async {
        if (req.url.path == '/status/currDateGet') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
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
        if (req.url.path == '/status/EPGVersionInfoGet') {
          return http.Response.bytes(_buildDummyBsVersionTable(), 200);
        }
        if (req.url.path == '/chEpg/EPGGet') {
          return http.Response.bytes(payload, 200);
        }
        return http.Response('{"errorcode":0}', 200);
      });
      const reg = RegisteredNasne(
        host: '192.0.2.10',
        udn: 'uuid:test',
        friendlyName: 'TestNasne',
        macAddr: '00:11:22:33:44:55',
      );
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            httpClientProvider.overrideWithValue(client),
            registrationsProvider.overrideWith(
              () => _SpeedTestRegsNotifier(const [reg]),
            ),
          ],
          child: const MaterialApp(
            home: NasneSpeedTestScreen(initialHost: '192.0.2.10'),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('speed_mode_lightweight')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('speed_test_start_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('speed_test_result_card')), findsOneWidget);
      final badgeRect = tester.getRect(
        find.byKey(const ValueKey('speed_test_verdict_badge')),
      );
      expect(badgeRect.right, lessThanOrEqualTo(360.0));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('speed_test_footer_note')),
        200,
      );
      expect(find.byKey(const ValueKey('speed_test_footer_note')), findsOneWidget);
    });
  });
}

class _SpeedTestRegsNotifier extends RegistrationsNotifier {
  _SpeedTestRegsNotifier(this._items);
  final List<RegisteredNasne> _items;
  @override
  Future<List<RegisteredNasne>> build() async => _items;
}
