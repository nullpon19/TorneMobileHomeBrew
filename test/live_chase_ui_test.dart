/// Widget test for SettingsScreen chase-playback recording retention policy.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/live_chase_policy.dart';
import 'package:tmhb/ui/settings_screen.dart';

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
  });
}
