/// Phase 2 upstream sync tests:
/// - Device-native recurring reservations (d / w15 / w16 / w1..w7, JST boundary)
/// - Per-device recording destination (HDD / USBHDD) memory & corrupt tolerance
/// - おまかせ録画 rule matching, cross-device deduplication & idle nasne spillover
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/auto_record_checker.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/recurring_schedule.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/auto_record_policy.dart';
import 'package:tmhb/ui/schedule_destination.dart';
import 'package:tmhb/ui/schedules_screen.dart';

const _reg1 = RegisteredNasne(
  host: '192.0.2.11',
  udn: 'uuid:nasne-one',
  friendlyName: 'nasne-1',
  macAddr: '00:11:22:33:44:01',
);

const _reg2 = RegisteredNasne(
  host: '192.0.2.12',
  udn: 'uuid:nasne-two',
  friendlyName: 'nasne-2',
  macAddr: '00:11:22:33:44:02',
);

Channel _ch({int sid = 1024, String name = 'テスト局'}) => Channel(
  broadcastingType: 2,
  networkId: 0x7fe8,
  transportStreamId: 0x7fe8,
  serviceId: sid,
  serviceType: 1,
  channelNumber: 1,
  serviceName: name,
);

class _FakeScheduleService implements ScheduleService {
  _FakeScheduleService({List<RecordSchedule>? initial})
    : existing = [...?initial];

  final List<RecordSchedule> existing;
  final List<NewRecordSchedule> created = [];

  @override
  Future<List<RecordSchedule>> listSchedules({
    int startingIndex = 0,
    int requestedCount = 50,
  }) async => List.of(existing);

  @override
  Future<List<RecordSchedule>> checkConflicts(
    NewRecordSchedule candidate,
  ) async {
    final cEnd = candidate.start.add(
      Duration(seconds: candidate.durationSeconds),
    );
    return [
      for (final s in existing)
        if (s.start.isBefore(cEnd) && candidate.start.isBefore(s.end)) s,
    ];
  }

  @override
  Future<String> createSchedule(NewRecordSchedule schedule) async {
    created.add(schedule);
    final id = 'created-${created.length}';
    existing.add(
      RecordSchedule(
        id: id,
        start: schedule.start,
        durationSeconds: schedule.durationSeconds,
        conditionId: schedule.conditionId.isEmpty ? '1' : schedule.conditionId,
        channel: schedule.channel,
        desiredQualityMode: schedule.desiredQualityMode,
        desiredMatchingId: schedule.desiredMatchingId,
        reservationCreatorId: schedule.reservationCreatorId,
        priorityFlag: schedule.priorityFlag,
        recordDestinationId: schedule.recordDestinationId,
      ),
    );
    return id;
  }

  @override
  Future<void> deleteSchedule(String id) async {
    existing.removeWhere((s) => s.id == id);
  }

  @override
  Future<void> updateSchedule(ScheduleUpdate update) async {}
}

void main() {
  group('Device-native recurring reservations', () {
    test('encodes JST weekday across UTC midnight boundary', () {
      // 2026-12-20 15:30 UTC == 2026-12-21 00:30 JST (Monday = 1)
      final jstMondayMidnight = DateTime.utc(2026, 12, 20, 15, 30);
      expect(
        recurrenceConditionId(ScheduleRecurrence.once, jstMondayMidnight),
        '',
      );
      expect(
        recurrenceConditionId(ScheduleRecurrence.daily, jstMondayMidnight),
        'd',
      );
      expect(
        recurrenceConditionId(ScheduleRecurrence.weekdays, jstMondayMidnight),
        'w15',
      );
      expect(
        recurrenceConditionId(
          ScheduleRecurrence.mondayToSaturday,
          jstMondayMidnight,
        ),
        'w16',
      );
      expect(
        recurrenceConditionId(ScheduleRecurrence.weekly, jstMondayMidnight),
        'w1',
      );
    });

    test('decodes recurrence and unknown condition labels safely', () {
      expect(recurrenceConditionLabel(''), '');
      expect(recurrenceConditionLabel('1'), '');
      expect(recurrenceConditionLabel('d'), '毎日');
      expect(recurrenceConditionLabel('w15'), '月〜金');
      expect(recurrenceConditionLabel('w16'), '月〜土');
      expect(recurrenceConditionLabel('w7'), '毎週');
      expect(recurrenceConditionLabel('weird'), '条件不明');
      expect(isRecurrenceConditionId('w3'), isTrue);
      expect(isRecurrenceConditionId('1'), isFalse);
      expect(isRecurrenceConditionId('weird'), isFalse);
    });

    testWidgets('ScheduleDetailView shows recurrence note and disables timeChange', (
      tester,
    ) async {
      final recurring = RecordSchedule(
        id: '10',
        start: DateTime.utc(2026, 12, 21, 12, 0),
        durationSeconds: 1800,
        conditionId: 'w1',
        channel: const ScheduleChannel(
          broadcastingType: 2,
          channelType: 2,
          serviceId: 1024,
        ),
        desiredQualityMode: 100,
        desiredMatchingId: '0x7fe8,0x7fe8,0x0400,0x0010',
        reservationCreatorId: '2000',
        priorityFlag: 0,
        recordDestinationId: 'HDD',
        title: '毎週ニュース',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            channelsProvider.overrideWith((ref, r) async => [_ch()]),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ScheduleDetailView(
                reg: _reg1,
                schedule: recurring,
              ),
            ),
          ),
        ),
      );
      expect(find.text('繰り返し'), findsOneWidget);
      expect(find.text('毎週'), findsOneWidget);
      expect(find.textContaining('nasne 本体が管理'), findsOneWidget);
      final timeBtn = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('時刻を変更'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(timeBtn.onPressed, isNull);
    });
  });

  group('Per-device recording destination memory', () {
    test('remembers destination per device and ignores corrupt JSON', () async {
      expect(parseRecordDestinationMemory('{bad json'), isEmpty);
      expect(
        parseRecordDestinationMemory('{"uuid:nasne-one":"INVALID"}'),
        isEmpty,
      );

      final kv = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(container.dispose);

      expect(
        initialRecordDestination(
          container.read(recordDestinationMemoryProvider),
          _reg1,
        ),
        recordDestinationInternal,
      );

      await container
          .read(recordDestinationMemoryProvider.notifier)
          .remember(_reg1, recordDestinationExternal);
      expect(
        initialRecordDestination(
          container.read(recordDestinationMemoryProvider),
          _reg1,
        ),
        recordDestinationExternal,
      );
      expect(
        initialRecordDestination(
          container.read(recordDestinationMemoryProvider),
          _reg2,
        ),
        recordDestinationInternal,
      );

      // Restores cleanly in a new container.
      final c2 = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(c2.dispose);
      c2.read(recordDestinationMemoryProvider);
      await Future<void>.delayed(Duration.zero);
      expect(
        initialRecordDestination(
          c2.read(recordDestinationMemoryProvider),
          _reg1,
        ),
        recordDestinationExternal,
      );
    });
  });

  group('おまかせ録画 (auto record) policy & cross-device allocation', () {
    test('matches keyword, exclusions, weekday, and midnight-wrapping window', () {
      final ch = _ch();
      final lateRule = AutoRecordRule(
        id: 'r1',
        keyword: 'アニメ',
        excludeKeywords: const ['再放送'],
        genreLevel1: 7,
        weekdays: const {1}, // Monday JST
        startMinutes: 23 * 60, // 23:00 JST
        endMinutes: 1 * 60, // 01:00 JST
      );
      // 2026-12-20 15:30 UTC == 2026-12-21 00:30 JST (Monday)
      final matching = EpgEvent(
        eventId: 1,
        start: DateTime.utc(2026, 12, 20, 15, 30),
        duration: const Duration(minutes: 30),
        title: '新作アニメ第1話',
        genreLevel1: 7,
      );
      final excluded = EpgEvent(
        eventId: 2,
        start: DateTime.utc(2026, 12, 20, 15, 30),
        duration: const Duration(minutes: 30),
        title: '新作アニメ第1話 再放送',
        genreLevel1: 7,
      );
      final outsideWindow = EpgEvent(
        eventId: 3,
        start: DateTime.utc(2026, 12, 21, 3, 0), // 12:00 JST Monday
        duration: const Duration(minutes: 30),
        title: '昼アニメ',
        genreLevel1: 7,
      );
      expect(autoRecordRuleMatches(lateRule, ch, matching), isTrue);
      expect(autoRecordRuleMatches(lateRule, ch, excluded), isFalse);
      expect(autoRecordRuleMatches(lateRule, ch, outsideWindow), isFalse);
    });

    test('deduplicates across nasnes and spills overlapping slot to idle nasne', () async {
      final now = DateTime.utc(2026, 12, 20, 10, 0);
      final slot = DateTime.utc(2026, 12, 20, 12, 0);
      final ch1 = _ch(sid: 1024, name: '局1');
      final ch2 = _ch(sid: 1032, name: '局2');
      final eventA = EpgEvent(
        eventId: 10,
        start: slot,
        duration: const Duration(minutes: 30),
        title: '特番ニュースA',
      );
      final eventB = EpgEvent(
        eventId: 11,
        start: slot, // overlaps eventA
        duration: const Duration(minutes: 30),
        title: '特番ニュースB',
      );
      final eventC = EpgEvent(
        eventId: 12,
        start: slot, // overlaps both A and B -> no 3rd nasne
        duration: const Duration(minutes: 30),
        title: '特番ニュースC',
      );
      final guide = EpgGuide(
        broadcastingType: 2,
        services: [
          EpgServiceGuide(channel: ch1, events: [eventA, eventC]),
          EpgServiceGuide(channel: ch2, events: [eventB]),
        ],
      );
      final svc1 = _FakeScheduleService();
      final svc2 = _FakeScheduleService();

      final result = await runAutoRecordCheck(
        rules: const [AutoRecordRule(id: 'r1', keyword: '特番ニュース')],
        consumedOnce: const {},
        targets: [
          AutoRecordTarget(reg: _reg1, guides: [guide], schedules: svc1),
          AutoRecordTarget(reg: _reg2, guides: [guide], schedules: svc2),
        ],
        now: now,
      );

      // A goes to nasne-1, B spills to idle nasne-2, C is overlap-skipped.
      expect(result.createdCount, 2);
      expect(svc1.created.length, 1);
      expect(svc2.created.length, 1);
      expect(result.skippedConflicts, 1);
      expect(result.hasFailures, isFalse);

      // Re-running with the same guides suppresses duplicates across both nasnes.
      final rerun = await runAutoRecordCheck(
        rules: const [AutoRecordRule(id: 'r1', keyword: '特番ニュース')],
        consumedOnce: result.consumedOnce,
        targets: [
          AutoRecordTarget(reg: _reg1, guides: [guide], schedules: svc1),
          AutoRecordTarget(reg: _reg2, guides: [guide], schedules: svc2),
        ],
        now: now,
      );
      expect(rerun.createdCount, 0);
      expect(rerun.skippedDuplicates, 2);
      expect(rerun.skippedConflicts, 1);
    });

    test('preserves corrupt rules store without overwriting', () async {
      final kv = InMemoryKeyValueStore();
      await kv.write('auto_record_rules', 'not-valid-json');
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(container.dispose);

      container.read(autoRecordRulesProvider);
      await Future<void>.delayed(Duration.zero);
      final state = container.read(autoRecordRulesProvider);
      expect(state.corrupt, isTrue);
      expect(state.rules, isEmpty);
      expect(await kv.read('auto_record_rules'), 'not-valid-json');
    });
  });
}
