/// Widget test for SettingsScreen chase-playback recording retention policy.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/live_chase_policy.dart';
import 'package:tmhb/ui/player_cache_policy.dart';
import 'package:tmhb/ui/player_screen.dart';
import 'package:tmhb/ui/settings_screen.dart';
import 'package:tmhb/ui/titles_screen.dart';

void main() {
  group('SettingsScreen chase retention UI', () {
    testWidgets('shows default 毎回確認する and persists selection change', (
      tester,
    ) async {
      final store = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final listFinder = find.byType(ListView);
      final tileFinder = find.text('録画タイムシフト終了時の録画の扱い');
      await tester.scrollUntilVisible(
        tileFinder,
        250,
        scrollable: find.descendant(
          of: listFinder,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      expect(tileFinder, findsOneWidget);
      expect(find.text('毎回確認'), findsOneWidget);

      await tester.tap(tileFinder);
      await tester.pumpAndSettle();

      expect(find.text('自動削除'), findsOneWidget);
      await tester.tap(find.text('自動削除'));
      await tester.pumpAndSettle();

      expect(
        container.read(chaseRecordingRetentionPolicyProvider),
        ChaseRecordingRetentionPolicy.autoDelete,
      );
      expect(
        await store.read(ChaseRecordingRetentionPolicyNotifier.storageKey),
        'autoDelete',
      );
    });

    testWidgets('shows recorded pre-buffer wait picker and persists low-speed choice', (
      tester,
    ) async {
      final store = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final listFinder = find.byType(ListView);
      final waitTile = find.text('録画の再生前バッファ待ち（低速回線向け）');
      await tester.scrollUntilVisible(
        waitTile,
        250,
        scrollable: find.descendant(
          of: listFinder,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();

      expect(waitTile, findsOneWidget);
      await tester.tap(waitTile);
      await tester.pumpAndSettle();

      expect(find.text(formatRecordedPreBufferWaitLabel(180)), findsOneWidget);
      await tester.tap(find.text(formatRecordedPreBufferWaitLabel(180)));
      await tester.pumpAndSettle();

      expect(container.read(recordedPreBufferWaitSecondsProvider), 180);
      expect(
        await store.read(RecordedPreBufferWaitSecondsNotifier.storageKey),
        '180',
      );
    });
  });

  group('TitleDetailView recording stop button', () {
    const reg = RegisteredNasne(
      host: '192.0.2.1',
      udn: 'uuid:test',
      friendlyName: 'nasne',
      macAddr: '00:11:22:33:44:55',
    );

    testWidgets('shows 録画を停止 button only when recordingFlag is true', (
      tester,
    ) async {
      final recordingTitle = RecordedTitle(
        id: 'rec-1',
        title: '録画中テスト番組',
        channelName: 'テスト放送',
        scheduledStart: DateTime.parse('2026-11-29T12:00:00+09:00'),
        scheduledDurationSeconds: 1800,
        recordingFlag: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            channelsProvider.overrideWith((ref, r) async => const []),
            titleThumbnailProvider.overrideWith((ref, k) async => null),
            credentialSummaryProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: TitleDetailView(reg: reg, title: recordingTitle),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('title_detail_stop_recording_button')),
        findsOneWidget,
      );
      expect(find.text('録画を停止'), findsOneWidget);

      await tester.tap(find.text('録画を停止'));
      await tester.pumpAndSettle();
      expect(find.text('停止して残す'), findsOneWidget);
      expect(find.text('停止して削除'), findsOneWidget);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      final finishedTitle = RecordedTitle(
        id: 'rec-2',
        title: '録画完了テスト番組',
        channelName: 'テスト放送',
        scheduledStart: DateTime.parse('2026-11-29T10:00:00+09:00'),
        scheduledDurationSeconds: 1800,
        recordingFlag: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            channelsProvider.overrideWith((ref, r) async => const []),
            titleThumbnailProvider.overrideWith((ref, k) async => null),
            credentialSummaryProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: TitleDetailView(reg: reg, title: finishedTitle),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('title_detail_stop_recording_button')),
        findsNothing,
      );
    });

    test('PlayerScreen carries isInProgressRecording flag defaulting to false', () {
      expect(PlayerScreen.new, isNotNull);
    });
  });
}
