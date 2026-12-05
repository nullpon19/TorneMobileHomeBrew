import 'dart:async';
import 'dart:convert';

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
  const tokenProvider = TokenProvider('334455');
  Future<void> noDelay(Duration _) async {}

  group('Physical RF conversions & BER scientific formatting', () {
    test('matches real-device nasne strength readings (DTTB, BS, CS)', () {
      // Measured 2026-12-05 on 192.168.10.171:
      expect(strengthToDbm(-8456), closeTo(-84.56, 0.001));
      expect(strengthToDbuv(-8456), closeTo(24.19, 0.01));

      expect(strengthToDbm(-4524), closeTo(-45.24, 0.001));
      expect(strengthToDbuv(-4524), closeTo(63.51, 0.01));

      expect(strengthToDbm(-5435), closeTo(-54.35, 0.001));
      expect(strengthToDbuv(-5435), closeTo(54.40, 0.01));
    });

    test('formats BER in engineering scientific notation and evaluates bands', () {
      expect(formatBerScientific(0.0), '0.00E+0');
      expect(formatBerScientific(0.02205882), '2.21E-2');
      expect(formatBerScientific(1.5e-4), '1.50E-4');

      expect(evaluateBerQuality(0.0), BerQuality.good);
      expect(evaluateBerQuality(2.0e-4), BerQuality.good);
      expect(evaluateBerQuality(5.0e-4), BerQuality.caution);
      expect(evaluateBerQuality(1.0e-3), BerQuality.poor);
    });

    test('two-axis diagnostic separates low power from poor quality with good power', () {
      const lowPower = AntennaMeasurement(
        broadcastingType: 2,
        physicalChannelLabel: 'UHF 48',
        antennaLevel: 11,
        maxAntennaLevel: 80,
        ber: 0.022,
        strength: -8456,
      );
      expect(lowPower.powerQuality, SignalPowerQuality.low);
      expect(buildProReceptionDiagnosticNote(lowPower), contains('電力低下'));

      const poorQualityGoodPower = AntennaMeasurement(
        broadcastingType: 2,
        physicalChannelLabel: 'UHF 27',
        antennaLevel: 35,
        maxAntennaLevel: 80,
        ber: 0.002,
        strength: -4800, // ~60.8 dBμV optimal power, poor quality/BER
      );
      expect(poorQualityGoodPower.powerQuality, SignalPowerQuality.optimal);
      expect(
        buildProReceptionDiagnosticNote(poorQualityGoodPower),
        contains('電力は適正範囲'),
      );

      const overInput = AntennaMeasurement(
        broadcastingType: 3,
        physicalChannelLabel: 'BS TP 15',
        antennaLevel: 55,
        maxAntennaLevel: 60,
        ber: 0.0,
        strength: -2400, // ~84.8 dBμV > 81
      );
      expect(overInput.powerQuality, SignalPowerQuality.high);
      expect(buildProReceptionDiagnosticNote(overInput), contains('過入力'));
    });
  });

  group('AntennaSignalMonitor Pro features', () {
    test('extendAutoStop, resetStatistics, bsPowerSupply, and schedule guard work cleanly', () async {
      var stopCalls = 0;
      var level = 55;
      var fakeNow = DateTime(2026, 12, 5, 12, 0, 0);
      DateTime? nextSchedule = fakeNow.add(const Duration(minutes: 2));

      final client = MockClient((req) async {
        if (req.url.path == '/status/boxStatusListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'BCASCardInsertStatus': {'status': 1},
              'tvTimerInfoStatus': {'nowId': '', 'nextId': 'rec1'},
            }),
            200,
          );
        }
        if (req.url.path == '/status/dtcpipClientListGet') {
          return http.Response(jsonEncode({'errorcode': 0, 'number': 0}), 200);
        }
        if (req.url.path == '/status/bsPowerSupplyGet') {
          return http.Response(jsonEncode({'errorcode': 0, 'enable': 1}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStart') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': level,
              'BER': 0.0,
              'strength': -4524,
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

      final gotTwo = Completer<AntennaMonitorState>();
      final monitor = AntennaSignalMonitor(
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        isReceptionCheckOnly: true,
        delay: (_) async => Future<void>.delayed(const Duration(milliseconds: 1)),
        now: () => fakeNow,
        tunerReleaseDelay: Duration.zero,
        settleDelay: Duration.zero,
        pollInterval: const Duration(milliseconds: 4),
        loadNextScheduleStart: () async => nextSchedule,
        onStateChanged: (s) {
          if (s.totalSampleCount >= 2 && !gotTwo.isCompleted) {
            gotTwo.complete(s);
          }
        },
      );

      await monitor.startForPhysicalTarget(
        broadcastingType: 3,
        physicalValue: '15',
      );
      final snap = await gotTwo.future.timeout(const Duration(seconds: 3));
      expect(snap.bsPowerSupplyEnabled, isTrue);
      expect(snap.nextScheduleWarning, contains('録画予約'));
      expect(snap.latestMeasurement?.peakDbuv, closeTo(63.51, 0.01));

      monitor.extendAutoStop(const Duration(minutes: 5));
      expect(monitor.autoStopDuration, const Duration(minutes: 10));

      level = 60;
      monitor.resetStatistics();
      expect(monitor.state.samples, isEmpty);
      expect(monitor.state.totalSampleCount, 0);

      await monitor.dispose();
      expect(stopCalls, 1);
    });
  });

  group('AntennaBandScanner', () {
    test('scans channels sequentially, calculates tilt, and always calls Stop', () async {
      var startCount = 0;
      var stopCount = 0;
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
          startCount++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          final ch = req.url.queryParameters['freqChannelNo'];
          final isLow = ch == '13';
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': isLow ? 62 : 42,
              'BER': isLow ? 0.0 : 0.002,
              'strength': isLow ? -4500 : -5600,
            }),
            200,
          );
        }
        if (req.url.path == '/status/channelPhysicalInfoGetStop') {
          stopCount++;
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        return http.Response('{"errorcode":0}', 200);
      });

      final scanner = AntennaBandScanner(
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        delay: noDelay,
        settleDelay: Duration.zero,
        interChannelDelay: Duration.zero,
      );

      final channels = const [
        PhysicalAntennaChannel(
          broadcastingType: 2,
          physicalValue: '13',
          physicalLabel: 'UHF 13',
          serviceNames: ['局Low'],
        ),
        PhysicalAntennaChannel(
          broadcastingType: 2,
          physicalValue: '52',
          physicalLabel: 'UHF 52',
          serviceNames: ['局High'],
        ),
      ];

      final res = await scanner.scan(channels: channels, broadcastingType: 2);
      expect(res.blockedDiagnosis, isNull);
      expect(res.items.length, 2);
      expect(startCount, 2);
      expect(stopCount, 2);
      expect(res.tiltSummary, isNotNull);
      expect(res.tiltSummary!.tiltDbuv, closeTo(-11.0, 0.05));
      expect(res.tiltSummary!.diagnosticNote, contains('高域減衰チルト'));
    });

    test('blocks scan when recording is active', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/status/boxStatusListGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'BCASCardInsertStatus': {'status': 1},
              'tvTimerInfoStatus': {'nowId': 'rec-1'},
            }),
            200,
          );
        }
        return http.Response('{"errorcode":0}', 200);
      });
      final scanner = AntennaBandScanner(
        plain: WebApiTransport('192.0.2.10', client: client),
        authed: WebApiTransport(
          '192.0.2.10',
          client: client,
          tokenProvider: tokenProvider,
        ),
        delay: noDelay,
      );
      final res = await scanner.scan(channels: const [], broadcastingType: 2);
      expect(res.blockedDiagnosis, isNotNull);
      expect(res.blockedDiagnosis!.cause, LiveFailureCause.tunerBusy);
    });
  });

  group('AntennaSignalPalette light/dark contrast', () {
    test('light mode uses darker high-contrast hues instead of amberAccent', () {
      final light = AntennaSignalPalette.of(false);
      final dark = AntennaSignalPalette.of(true);
      expect(light.warning, isNot(equals(Colors.amberAccent)));
      expect(light.warning.computeLuminance(), lessThan(0.25));
      expect(light.poor.computeLuminance(), lessThan(0.25));
      expect(dark.warning, equals(Colors.amberAccent));
    });
  });

  group('Fire TV 960x540 Pro mode two-column layout', () {
    testWidgets('Pro mode with two-column panel fits inside 960x540 without clipping', (
      tester,
    ) async {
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
                  'channelNumber': 11,
                  'serviceName': 'CH1',
                  'freqChannelNo': '48',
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
        if (req.url.path == '/status/channelPhysicalInfoGetStart' ||
            req.url.path == '/status/channelPhysicalInfoGetStop') {
          return http.Response(jsonEncode({'errorcode': 0}), 200);
        }
        if (req.url.path == '/status/channelPhysicalInfoGet') {
          return http.Response(
            jsonEncode({
              'errorcode': 0,
              'antennaLevel': 58,
              'BER': 0.0,
              'strength': -4524,
            }),
            200,
          );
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
      await store.write('antenna_pro_mode', 'true');
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            httpClientProvider.overrideWithValue(client),
            aribSoundPlayerProvider.overrideWithValue(_SilentTestTonePlayer()),
            registrationsProvider.overrideWith(
              () => _TestRegsNotifier(const [reg]),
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

      expect(find.byKey(const ValueKey('antenna_pro_diagnostic_note')), findsOneWidget);
      expect(find.byKey(const ValueKey('live_failure_diagnosis_box')), findsOneWidget);
      final diagRect = tester.getRect(
        find.byKey(const ValueKey('live_failure_diagnosis_box')),
      );
      final proNoteRect = tester.getRect(
        find.byKey(const ValueKey('antenna_pro_diagnostic_note')),
      );
      final footerRect = tester.getRect(
        find.byKey(const ValueKey('antenna_monitor_footer_note')),
      );
      expect(diagRect.bottom, lessThanOrEqualTo(540.0));
      expect(proNoteRect.bottom, lessThanOrEqualTo(540.0));
      expect(footerRect.bottom, lessThanOrEqualTo(540.0));

      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump(const Duration(milliseconds: 400));
    });
  });
}

class _TestRegsNotifier extends RegistrationsNotifier {
  _TestRegsNotifier(this._items);
  final List<RegisteredNasne> _items;
  @override
  Future<List<RegisteredNasne>> build() async => _items;
}

class _SilentTestTonePlayer extends AribSoundPlayer {
  _SilentTestTonePlayer()
      : super(isAndroidOverride: false, isNativeWavSupportedOverride: false);
  @override
  Future<bool> setAntennaTone(double frequencyHz) async => true;
  @override
  Future<void> stopAntennaTone() async {}
}
