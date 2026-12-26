/// Phase 1 upstream sync unit & widget tests:
/// - CS content descriptor (0x54) skipping leading 0x0e extension entry
/// - Reservation Fault 830 recovery, unique manual eventId, unknown conditionId
///   protection, eventId=65536 exclusion, time-overlap reservation matching
/// - Debug log latest-only selection & new-category auto-on migration
/// - iOS Tailscale visibility & launch helper
/// - TV first-run software hwdec default while preserving existing HW installs
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/debug_log.dart';
import 'package:tmhb/app/firetv_helper.dart';
import 'package:tmhb/app/log_share.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/epg_screen.dart';
import 'package:tmhb/ui/player_cache_policy.dart';
import 'package:tmhb/ui/settings_screen.dart';

const _reg = RegisteredNasne(
  host: '192.0.2.10',
  udn: 'uuid:phase1-test',
  friendlyName: 'nasne-1',
  macAddr: '00:11:22:33:44:55',
);

Channel _ch({int bt = 2, int sid = 1024}) => Channel(
  broadcastingType: bt,
  networkId: 0x7fe8,
  transportStreamId: 0x7fe8,
  serviceId: sid,
  serviceType: 1,
  channelNumber: 1,
  serviceName: 'テスト局',
);

RecordSchedule _sched({
  required String id,
  required DateTime start,
  int durationSeconds = 1800,
  String conditionId = '1',
  String desiredMatchingId = '0x7fe8,0x7fe8,0x0400,0x0000',
  int bt = 2,
  int sid = 1024,
}) => RecordSchedule(
  id: id,
  start: start,
  durationSeconds: durationSeconds,
  conditionId: conditionId,
  channel: ScheduleChannel(
    broadcastingType: bt,
    channelType: 1,
    serviceId: sid,
  ),
  desiredQualityMode: 100,
  desiredMatchingId: desiredMatchingId,
  reservationCreatorId: '2000',
  priorityFlag: 0,
  recordDestinationId: 'HDD',
);

Uint8List _buildEitSection({
  required int onid,
  required int tsid,
  required int sid,
  required int eventId,
  required List<int> descriptors,
}) {
  final body = <int>[
    0x50, // table_id (basic schedule)
    0, 0, // section_length placeholder
    (sid >> 8) & 0xff, sid & 0xff,
    0xc1, // version=0, current_next=1
    0x00, // section_number
    0x00, // last_section_number
    (tsid >> 8) & 0xff, tsid & 0xff,
    (onid >> 8) & 0xff, onid & 0xff,
    0x00, // segment_last_section_number
    0x50, // last_table_id
    // Event header (12 bytes):
    (eventId >> 8) & 0xff, eventId & 0xff,
    0xeb, 0x00, // MJD
    0x12, 0x00, 0x00, // start 12:00:00 JST
    0x00, 0x30, 0x00, // duration 00:30:00
    (descriptors.length >> 8) & 0x0f, descriptors.length & 0xff,
    ...descriptors,
  ];
  final sectionLength = body.length - 3 + 4; // including CRC32
  body[1] = 0x80 | ((sectionLength >> 8) & 0x0f);
  body[2] = sectionLength & 0xff;
  final crc = crc32Mpeg(body);
  body.addAll([
    (crc >> 24) & 0xff,
    (crc >> 16) & 0xff,
    (crc >> 8) & 0xff,
    crc & 0xff,
  ]);
  return Uint8List.fromList(body);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CS genre descriptor (0x54) extension skipping', () {
    test('skips leading 0x0e extension entry and selects standard genre', () {
      final ch = _ch(bt: 4, sid: 0x0123);
      // 0x54 content_descriptor with [0xe0, 0x01] (extension) then [0x61, 0x00] (movie)
      final section = _buildEitSection(
        onid: ch.networkId,
        tsid: ch.transportStreamId,
        sid: ch.serviceId,
        eventId: 0x0042,
        descriptors: [0x54, 4, 0xe0, 0x01, 0x61, 0x00],
      );
      final guide = parseEpgGuide(section, [ch], broadcastingType: 4);
      final event = guide.services.single.events.single;
      expect(event.genreLevel1, 0x6);
      expect(event.genreLevel2, 0x1);
    });

    test('falls back to first entry when all entries are 0x0e', () {
      final ch = _ch(bt: 4, sid: 0x0124);
      final section = _buildEitSection(
        onid: ch.networkId,
        tsid: ch.transportStreamId,
        sid: ch.serviceId,
        eventId: 0x0043,
        descriptors: [0x54, 2, 0xe1, 0x02],
      );
      final guide = parseEpgGuide(section, [ch], broadcastingType: 4);
      final event = guide.services.single.events.single;
      expect(event.genreLevel1, 0xe);
      expect(event.genreLevel2, 0x1);
    });
  });

  group('Reservation safety & Fault 830 helpers', () {
    test('classifies oneOff, recurrence, and unknown conditionId', () {
      expect(conditionIdKindOf(''), ConditionIdKind.oneOff);
      expect(conditionIdKindOf('1'), ConditionIdKind.oneOff);
      expect(conditionIdKindOf('d'), ConditionIdKind.recurrence);
      expect(conditionIdKindOf('w15'), ConditionIdKind.recurrence);
      expect(conditionIdKindOf('w16'), ConditionIdKind.recurrence);
      expect(conditionIdKindOf('w1'), ConditionIdKind.recurrence);
      expect(conditionIdKindOf('w7'), ConditionIdKind.recurrence);
      expect(conditionIdKindOf('w8'), ConditionIdKind.unknown);
      expect(conditionIdKindOf('custom99'), ConditionIdKind.unknown);
      expect(isUnknownConditionId('custom99'), isTrue);
      expect(isUnknownConditionId('1'), isFalse);
    });

    test('uniqueManualEventId assigns unused non-zero 16-bit id', () {
      final start = DateTime.utc(2026, 12, 20, 10, 0);
      final candidate = NewRecordSchedule(
        start: start,
        durationSeconds: 1800,
        channel: const ScheduleChannel(
          broadcastingType: 2,
          channelType: 1,
          serviceId: 1024,
        ),
        networkId: 0x7fe8,
        eventId: 0,
      );
      final first = uniqueManualEventId(candidate, const []);
      expect(first, inInclusiveRange(1, 0xFFFF));

      final colliding = _sched(
        id: '10',
        start: start,
        desiredMatchingId:
            '0x7fe8,0x7fe8,0x0400,0x${first.toRadixString(16).padLeft(4, '0')}',
      );
      final second = uniqueManualEventId(candidate, [colliding]);
      expect(second, isNot(first));
      expect(second, inInclusiveRange(1, 0xFFFF));
    });

    test('expiredBlockingScheduleIds protects recurring and unknown entries', () {
      final now = DateTime.utc(2026, 12, 20, 12, 0);
      final endedManual = _sched(
        id: '1',
        start: now.subtract(const Duration(hours: 2)),
        conditionId: '1',
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x0000',
      );
      final endedRecurring = _sched(
        id: '2',
        start: now.subtract(const Duration(hours: 2)),
        conditionId: 'w7',
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x0000',
      );
      final endedUnknown = _sched(
        id: '3',
        start: now.subtract(const Duration(hours: 2)),
        conditionId: 'mystery',
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x0000',
      );
      final futureManual = _sched(
        id: '4',
        start: now.add(const Duration(hours: 1)),
        conditionId: '1',
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x0000',
      );
      final candidate = NewRecordSchedule(
        start: now.add(const Duration(hours: 2)),
        durationSeconds: 1800,
        channel: const ScheduleChannel(
          broadcastingType: 2,
          channelType: 1,
          serviceId: 1024,
        ),
        networkId: 0x7fe8,
        eventId: 0x1234,
      );
      final blockers = expiredBlockingScheduleIds(
        [endedManual, endedRecurring, endedUnknown, futureManual],
        candidate,
        now,
      );
      expect(blockers, ['1']);
    });

    test('findMatchingSchedule excludes eventId=65536 and requires time overlap', () {
      final ch = _ch();
      final start = DateTime.utc(2026, 12, 20, 12, 0);
      final event = EpgEvent(
        eventId: 0x00aa,
        start: start,
        duration: const Duration(minutes: 30),
        title: '対象番組',
      );
      // 65536 (0x10000) must never match even when start time is identical.
      final notFound = _sched(
        id: '99',
        start: start,
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x10000',
      );
      expect(findMatchingSchedule([notFound], ch, event), isNull);

      // Same eventId at non-overlapping time must not match.
      final collidingOtherTime = _sched(
        id: '100',
        start: start.add(const Duration(hours: 2)),
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x00aa',
      );
      expect(findMatchingSchedule([collidingOtherTime], ch, event), isNull);

      // Manual reservation with assigned non-zero eventId matches by time range.
      final manualAssigned = _sched(
        id: '101',
        start: start,
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x9999',
      );
      expect(findMatchingSchedule([manualAssigned], ch, event)?.id, '101');
    });
  });

  group('Debug log migration & latest-only share', () {
    test('defaults newly added categories on while keeping explicit offs off', () {
      // Legacy user had only ake+playback enabled (no knownRaw saved).
      final migrated = DebugSettings.decodeCategories('ake,playback');
      expect(migrated, contains(DiagCategory.ake));
      expect(migrated, contains(DiagCategory.playback));
      expect(migrated, isNot(contains(DiagCategory.ui)));
      // Newly added categories default on.
      expect(migrated, contains(DiagCategory.reservation));
      expect(migrated, contains(DiagCategory.tailscale));

      // Once knownRaw includes reservation, explicitly turning it off sticks.
      final explicitOff = DebugSettings.decodeCategories(
        'ake,tailscale',
        knownRaw: DebugSettings.encodeKnownCategories(),
      );
      expect(explicitOff, isNot(contains(DiagCategory.reservation)));
      expect(explicitOff, contains(DiagCategory.tailscale));
    });

    test('latestDebugLogFile prefers newest tmhb-debug log over playback_events', () {
      final files = [
        File('/tmp/playback_events.log'),
        File('/tmp/tmhb-debug-20261219-100000-000.log'),
        File('/tmp/tmhb-debug-20261220-120000-000.log'),
      ];
      expect(
        latestDebugLogFile(files)?.path,
        '/tmp/tmhb-debug-20261220-120000-000.log',
      );
      expect(
        latestDebugLogFile([File('/tmp/playback_events.log')])?.path,
        '/tmp/playback_events.log',
      );
      expect(latestDebugLogFile(const []), isNull);
    });

    testWidgets('DebugLogShareChoiceDialog renders two 64dp options', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showDialog<bool>(
                  context: context,
                  builder: (_) => const DebugLogShareChoiceDialog(),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('最新のログだけ共有'), findsOneWidget);
      expect(find.text('すべてのログを共有'), findsOneWidget);
      await tester.tap(find.text('最新のログだけ共有'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });

  group('iOS Tailscale visibility & helper', () {
    test('tailscaleLaunchTileVisible always shows on iOS, gates on Android', () {
      expect(
        tailscaleLaunchTileVisible(
          isAndroid: false,
          isIOS: true,
          tailscaleInstalled: false,
        ),
        isTrue,
      );
      expect(
        tailscaleLaunchTileVisible(
          isAndroid: true,
          isIOS: false,
          tailscaleInstalled: false,
        ),
        isFalse,
      );
      expect(
        tailscaleLaunchTileVisible(
          isAndroid: true,
          isIOS: false,
          tailscaleInstalled: true,
        ),
        isTrue,
      );
      expect(
        tailscaleLaunchTileVisible(
          isAndroid: false,
          isIOS: false,
          tailscaleInstalled: true,
        ),
        isFalse,
      );
    });

    test('FireTvHelper uses external_browser channel for iOS Tailscale', () async {
      const channel = MethodChannel('com.markun.tmhb/ext_browser_test');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final helper = FireTvHelper(
        externalBrowserChannel: channel,
        isAndroidOverride: false,
        isIOSOverride: true,
      );
      expect(await helper.isTailscaleInstalled(), isTrue);
      expect(await helper.launchTailscale(), isTrue);
      expect(calls.map((c) => c.method).toList(), ['canOpenUrl', 'openUrl']);
      expect(calls.first.arguments, FireTvHelper.iosTailscaleLaunchUrl);
    });
  });

  group('TV first-run software hwdec default with existing HW preservation', () {
    test('fresh TV install defaults to software and persists it', () async {
      final kv = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          registrationStoreProvider.overrideWithValue(
            InMemoryRegistrationStore(const []),
          ),
          isAndroidTvProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);

      container.read(videoHwdecModeProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(videoHwdecModeProvider), VideoHwdecMode.software);
      expect(await kv.read('firetv_video_hwdec_mode'), 'software');
    });

    test('existing TV install with registered nasne preserves auto (HW)', () async {
      final kv = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          registrationStoreProvider.overrideWithValue(
            InMemoryRegistrationStore(const [_reg]),
          ),
          isAndroidTvProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);

      container.read(videoHwdecModeProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(videoHwdecModeProvider), VideoHwdecMode.auto);
      expect(await kv.read('firetv_video_hwdec_mode'), 'auto');
    });

    test('non-TV install stays auto', () async {
      final kv = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          registrationStoreProvider.overrideWithValue(
            InMemoryRegistrationStore(const []),
          ),
          isAndroidTvProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      container.read(videoHwdecModeProvider);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(videoHwdecModeProvider), VideoHwdecMode.auto);
    });
  });
}
