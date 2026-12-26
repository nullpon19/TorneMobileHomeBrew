/// Tests for the 4-icon launcher switcher (Katte-ban gray default,
/// hidden on Fire TV / Android TV and desktop) and upstream credit.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/app_icon.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/app_icon_screen.dart';
import 'package:tmhb/ui/settings_screen.dart';

class _FakeAppIconSwitcher implements AppIconSwitcher {
  _FakeAppIconSwitcher({
    required this.isSupported,
    this.accept = true,
    this.supportsStartupReconcile = false,
    this.platformState,
  });

  @override
  final bool isSupported;

  @override
  final bool supportsStartupReconcile;

  final bool accept;
  AppIconPlatformState? platformState;
  final List<AppIconChoice> applied = <AppIconChoice>[];

  @override
  Future<bool> apply(AppIconChoice choice) async {
    applied.add(choice);
    final ok = isSupported && accept;
    if (ok) {
      platformState = AppIconPlatformState([choice]);
    }
    return ok;
  }

  @override
  Future<AppIconPlatformState?> currentState() async => platformState;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppIconChoice', () {
    test('defaults to katte and maps all four ids', () {
      expect(AppIconChoice.fromId(null), AppIconChoice.katte);
      expect(AppIconChoice.fromId(''), AppIconChoice.katte);
      expect(AppIconChoice.fromId('unknown'), AppIconChoice.katte);
      expect(AppIconChoice.fromId('katte'), AppIconChoice.katte);
      expect(AppIconChoice.fromId('new'), AppIconChoice.newIcon);
      expect(AppIconChoice.fromId('illustration'), AppIconChoice.illustration);
      expect(AppIconChoice.fromId('legacy'), AppIconChoice.legacy);
    });
  });

  group('MethodChannelAppIconSwitcher', () {
    test('isSupported is true only for Android non-TV and iOS', () {
      expect(
        MethodChannelAppIconSwitcher(
          isAndroid: true,
          isAndroidTv: false,
          isIOS: false,
        ).isSupported,
        isTrue,
      );
      expect(
        MethodChannelAppIconSwitcher(
          isAndroid: false,
          isAndroidTv: false,
          isIOS: true,
        ).isSupported,
        isTrue,
      );
      // Fire TV / Android TV must report unsupported so the setting stays hidden.
      expect(
        MethodChannelAppIconSwitcher(
          isAndroid: true,
          isAndroidTv: true,
          isIOS: false,
        ).isSupported,
        isFalse,
      );
      // Desktop (macOS / Windows / Linux) must report unsupported.
      expect(
        MethodChannelAppIconSwitcher(
          isAndroid: false,
          isAndroidTv: false,
          isIOS: false,
        ).isSupported,
        isFalse,
      );
    });

    test('invokes setIcon on supported platform and skips on unsupported', () async {
      const channel = MethodChannel('com.markun.tmhb/app_icon_test');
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

      final tvSwitcher = MethodChannelAppIconSwitcher(
        channel: channel,
        isAndroid: true,
        isAndroidTv: true,
        isIOS: false,
      );
      expect(await tvSwitcher.apply(AppIconChoice.newIcon), isFalse);
      expect(calls, isEmpty);

      final phoneSwitcher = MethodChannelAppIconSwitcher(
        channel: channel,
        isAndroid: true,
        isAndroidTv: false,
        isIOS: false,
      );
      expect(await phoneSwitcher.apply(AppIconChoice.newIcon), isTrue);
      expect(calls.single.method, 'setIcon');
      expect(calls.single.arguments, 'new');
    });
  });

  group('AppIconChoiceNotifier & UI', () {
    test('defaults to katte, restores stored value, and persists changes', () async {
      final kv = InMemoryKeyValueStore();
      await kv.write(AppIconChoiceNotifier.storageKey, 'illustration');
      final switcher = _FakeAppIconSwitcher(isSupported: true);
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          appIconSwitcherProvider.overrideWithValue(switcher),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(appIconChoiceProvider), AppIconChoice.katte);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(appIconChoiceProvider), AppIconChoice.illustration);

      final applied = await container
          .read(appIconChoiceProvider.notifier)
          .set(AppIconChoice.newIcon);
      expect(applied, isTrue);
      expect(container.read(appIconChoiceProvider), AppIconChoice.newIcon);
      expect(await kv.read(AppIconChoiceNotifier.storageKey), 'new');
      expect(switcher.applied, [AppIconChoice.newIcon]);
    });

    testWidgets('hides AppIconSetting on unsupported platforms (TV / desktop)', (
      tester,
    ) async {
      final kv = InMemoryKeyValueStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(kv),
            appIconSwitcherProvider.overrideWithValue(
              _FakeAppIconSwitcher(isSupported: false),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.textContaining('torne mobile HB 勝手版'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('アプリアイコン'), findsNothing);
      expect(
        find.textContaining('フォーク元: torne mobile HomeBrew (mar1mo-41414)'),
        findsOneWidget,
      );
      expect(find.textContaining('nullpon19'), findsNothing);
    });

    testWidgets('shows AppIconSetting on mobile and lets user pick all 4 icons', (
      tester,
    ) async {
      final kv = InMemoryKeyValueStore();
      final switcher = _FakeAppIconSwitcher(isSupported: true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(kv),
            appIconSwitcherProvider.overrideWithValue(switcher),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('アプリアイコン'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('現在: ナスカ (勝手版・グレー)'), findsOneWidget);

      await tester.tap(find.text('アプリアイコン'));
      await tester.pumpAndSettle();

      expect(find.text('ナスカ (勝手版・グレー)'), findsOneWidget);
      expect(find.text('ナスカ (3D)'), findsOneWidget);
      expect(find.text('ナスカ (イラスト)'), findsOneWidget);
      expect(find.text('旧アイコン'), findsOneWidget);

      await tester.tap(find.text('ナスカ (3D)'));
      await tester.pumpAndSettle();

      expect(switcher.applied, [AppIconChoice.newIcon]);
      expect(await kv.read(AppIconChoiceNotifier.storageKey), 'new');
    });

    testWidgets('shows SnackBar when supported platform rejects icon switch', (
      tester,
    ) async {
      final kv = InMemoryKeyValueStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(kv),
            appIconSwitcherProvider.overrideWithValue(
              _FakeAppIconSwitcher(isSupported: true, accept: false),
            ),
          ],
          child: const MaterialApp(home: AppIconScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('旧アイコン'));
      await tester.pumpAndSettle();

      expect(find.text('アイコンを変更できませんでした'), findsOneWidget);
      // Selection and stored value must stay at the previous icon (plan 181).
      expect(await kv.read(AppIconChoiceNotifier.storageKey), isNull);
    });

    test('rolls back choice on platform rejection and repairs Android startup mismatch', () async {
      final kv = InMemoryKeyValueStore();
      await kv.write(AppIconChoiceNotifier.storageKey, 'new');
      final switcher = _FakeAppIconSwitcher(
        isSupported: true,
        accept: true,
        supportsStartupReconcile: true,
        platformState: const AppIconPlatformState([
          AppIconChoice.katte,
          AppIconChoice.newIcon,
        ]),
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          appIconSwitcherProvider.overrideWithValue(switcher),
        ],
      );
      addTearDown(container.dispose);

      container.read(appIconChoiceProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(switcher.applied, [AppIconChoice.newIcon]);
      expect(container.read(appIconChoiceProvider), AppIconChoice.newIcon);

      // Rejected switch keeps previous choice in state and storage.
      final rejectSwitcher = _FakeAppIconSwitcher(
        isSupported: true,
        accept: false,
      );
      final kv2 = InMemoryKeyValueStore();
      await kv2.write(AppIconChoiceNotifier.storageKey, 'illustration');
      final c2 = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv2),
          appIconSwitcherProvider.overrideWithValue(rejectSwitcher),
        ],
      );
      addTearDown(c2.dispose);
      c2.read(appIconChoiceProvider);
      await Future<void>.delayed(Duration.zero);
      expect(c2.read(appIconChoiceProvider), AppIconChoice.illustration);
      final ok = await c2
          .read(appIconChoiceProvider.notifier)
          .set(AppIconChoice.legacy);
      expect(ok, isFalse);
      expect(c2.read(appIconChoiceProvider), AppIconChoice.illustration);
      expect(await kv2.read(AppIconChoiceNotifier.storageKey), 'illustration');
    });
  });
}
