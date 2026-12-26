import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/app/ui_control_mode.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/epg_header_layout.dart';
import 'package:tmhb/ui/jikkyo_settings_screen.dart';
import 'package:tmhb/ui/settings_screen.dart';

class _MemKv implements KeyValueStore {
  final Map<String, String> data = {};

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    data.remove(key);
  }
}

class _MemRegs implements RegistrationStore {
  _MemRegs(this._items);
  final List<RegisteredNasne> _items;

  @override
  Future<List<RegisteredNasne>> loadAll() async => List.of(_items);

  @override
  Future<void> save(RegisteredNasne registration) async {
    _items.removeWhere((r) => r.host == registration.host);
    _items.add(registration);
  }

  @override
  Future<void> remove(String host) async {
    _items.removeWhere((r) => r.host == host);
  }
}

void main() {
  group('Landscape EPG header compression & chrome hider', () {
    test('uses compact layout only for short landscape phone viewports', () {
      expect(EpgHeaderLayout.forSize(const Size(390, 844)).compact, isFalse);
      expect(EpgHeaderLayout.forSize(const Size(844, 390)).compact, isTrue);
      expect(
        EpgHeaderLayout.forSize(const Size(844, 390)).daySelectorHeight,
        28,
      );
      expect(
        EpgHeaderLayout.forSize(const Size(844, 390)).channelHeaderHeight,
        44,
      );
      // Fire TV (960x540) and landscape tablets stay normal.
      expect(EpgHeaderLayout.forSize(const Size(960, 540)).compact, isFalse);
      expect(EpgHeaderLayout.forSize(const Size(1024, 600)).compact, isFalse);
    });

    test('EpgChromeHider hides on downward scroll and reveals on upward or top', () {
      final hider = EpgChromeHider();
      // Never hides when not compact.
      expect(hider.update(compact: false, offset: 200, delta: 80), isFalse);
      expect(hider.hidden, isFalse);

      // Small downward delta below threshold does not hide yet.
      expect(hider.update(compact: true, offset: 30, delta: 30), isFalse);
      expect(hider.hidden, isFalse);

      // Crossing hideThreshold hides chrome.
      expect(hider.update(compact: true, offset: 60, delta: 30), isTrue);
      expect(hider.hidden, isTrue);

      // Small upward scroll below showThreshold stays hidden.
      expect(hider.update(compact: true, offset: 45, delta: -15), isFalse);
      expect(hider.hidden, isTrue);

      // Crossing showThreshold reveals chrome.
      expect(hider.update(compact: true, offset: 30, delta: -15), isTrue);
      expect(hider.hidden, isFalse);

      // Reaching top always restores chrome.
      hider.update(compact: true, offset: 100, delta: 60);
      expect(hider.hidden, isTrue);
      expect(hider.update(compact: true, offset: 0, delta: -5), isTrue);
      expect(hider.hidden, isFalse);
    });
  });

  group('KAI Jikkyo detailed display settings', () {
    test('parseJikkyoMailCommand distinguishes explicit poster color', () {
      final plain = parseJikkyoMailCommand('ue big');
      expect(plain.hasPosterColor, isFalse);
      expect(plain.colorValue, 0xFFFFFFFF);
      expect(plain.position, JikkyoCommentPosition.ue);
      expect(plain.size, JikkyoCommentSize.big);

      final colored = parseJikkyoMailCommand('red small');
      expect(colored.hasPosterColor, isTrue);
      expect(colored.colorValue, 0xFFFF0000);

      final hex = parseJikkyoMailCommand('#12ab34');
      expect(hex.hasPosterColor, isTrue);
      expect(hex.colorValue, 0xFF12AB34);
    });

    test('JikkyoSettings computes effective color/size/position/stroke and resets display only', () {
      const plainComment = JikkyoComment(
        timestampMs: 1000,
        text: 'hello',
      );
      const posterComment = JikkyoComment(
        timestampMs: 1000,
        text: 'big red ue',
        colorValue: 0xFFFF0000,
        hasPosterColor: true,
        size: JikkyoCommentSize.big,
        position: JikkyoCommentPosition.ue,
      );

      final custom = JikkyoSettings.defaults
          .copyWith(
            opacityPercent: 65,
            fontSizePercent: 125,
            speedPercent: 200,
            baseColorValue: 0xFFFFFF00,
            outlineColorValue: 0xFF0000FF,
            outlineWidthTenths: 35,
            maxConcurrentComments: 80,
            maxPerSecond: 12,
            usePosterSize: false,
            usePosterPosition: false,
            liveDelaySeconds: 10,
            hideFixedComments: true,
          )
          .withAddedNgWord('spam')
          .withChannelOverride('ch:1', 'jk1', label: 'NHK');

      expect(custom.scrollDurationSeconds, closeTo(2.5, 1e-6));
      expect(custom.effectiveColorValue(plainComment), 0xFFFFFF00);
      expect(custom.effectiveColorValue(posterComment), 0xFFFF0000);
      expect(
        custom.copyWith(forceWhiteText: true).effectiveColorValue(posterComment),
        0xFFFFFF00,
      );
      expect(custom.effectiveSize(posterComment), JikkyoCommentSize.medium);
      expect(custom.effectivePosition(posterComment), JikkyoCommentPosition.naka);
      expect(custom.outlineStrokeWidth(30.0), closeTo(3.5, 1e-6));
      expect(custom.matchesFilter(posterComment), isTrue);

      final roundTripped = JikkyoSettings.fromJsonString(custom.toJsonString());
      expect(roundTripped, custom);

      final displayReset = custom.resetDisplay();
      expect(displayReset.fontSizePercent, 100);
      expect(displayReset.speedPercent, 100);
      expect(displayReset.baseColorValue, 0xFFFFFFFF);
      expect(displayReset.outlineColorValue, 0xFF000000);
      expect(displayReset.outlineWidthTenths, jikkyoOutlineWidthAuto);
      expect(displayReset.maxPerSecond, 0);
      expect(displayReset.usePosterSize, isTrue);
      expect(displayReset.usePosterPosition, isTrue);
      // Preserved non-display settings:
      expect(displayReset.liveDelaySeconds, 10);
      expect(displayReset.hideFixedComments, isTrue);
      expect(displayReset.ngWords, ['spam']);
      expect(displayReset.channelOverrides, {'ch:1': 'jk1'});
    });

    test('JikkyoPerSecondLimiter enforces rolling 1-second admission cap', () {
      final limiter = JikkyoPerSecondLimiter();
      final capped = JikkyoSettings.defaults.copyWith(maxPerSecond: 2);
      expect(limiter.admit(capped, 1000), isTrue);
      expect(limiter.admit(capped, 1200), isTrue);
      expect(limiter.admit(capped, 1500), isFalse);
      // After 1000ms passes from the first admission, a new comment is admitted.
      expect(limiter.admit(capped, 2000), isTrue);
    });

    testWidgets('JikkyoSettingsScreen renders KAI controls and supports TV slider left/right without trapping up/down', (tester) async {
      final kv = _MemKv();
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(kv),
            uiControlModeProvider.overrideWithValue(UiControlMode.tv),
          ],
          child: const MaterialApp(home: JikkyoSettingsScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('不透明度'), findsOneWidget);
      expect(find.text('サイズ微調整'), findsOneWidget);
      expect(find.text('速度微調整'), findsOneWidget);

      // Focus the opacity slider wrapper and nudge right via D-pad.
      final opacityRow = find.ancestor(
        of: find.text('不透明度'),
        matching: find.byType(Row),
      );
      final sliderFocus = find.descendant(
        of: opacityRow,
        matching: find.byType(Focus),
      );
      final focusWidget = tester.widget<Focus>(sliderFocus.first);
      expect(focusWidget.canRequestFocus, isTrue);
      final sliderChild = find.descendant(
        of: sliderFocus.first,
        matching: find.byType(DecoratedBox),
      );
      Focus.of(tester.element(sliderChild.first)).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final saved = JikkyoSettings.fromJsonString(
        (await kv.read('firetv_jikkyo_settings'))!,
      );
      expect(saved.opacityPercent, 85);

      await tester.scrollUntilVisible(
        find.text('表示設定のみ初期化'),
        250.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.text('表示設定のみ初期化'), findsOneWidget);
    });
  });

  group('nasne custom display name & registered device filter', () {
    const regA = RegisteredNasne(
      host: '192.168.1.10',
      udn: 'uuid:nasne-a',
      friendlyName: 'nasne-A',
      macAddr: 'AA:BB:CC:DD:EE:01',
    );
    const regB = RegisteredNasne(
      host: '192.168.1.20',
      udn: 'uuid:nasne-b',
      friendlyName: 'nasne-B',
      macAddr: 'AA:BB:CC:DD:EE:02',
    );

    test('normalizes, parses, resolves, and filters display names safely', () {
      expect(normalizeNasneDisplayName('  リビング  '), 'リビング');
      expect(
        normalizeNasneDisplayName('a' * 100).length,
        nasneDisplayNameMaxLength,
      );
      expect(parseNasneDisplayNames('{corrupt json'), isEmpty);

      final names = {nasneDisplayNameKey(regA): 'リビング'};
      expect(resolveNasneDisplayName(regA, names), 'リビング');
      expect(resolveNasneDisplayName(regB, names), 'nasne-B');

      expect(filterRegistrations([regA, regB], names, ''), [regA, regB]);
      expect(filterRegistrations([regA, regB], names, 'リビング'), [regA]);
      expect(filterRegistrations([regA, regB], names, '1.20'), [regB]);
      expect(filterRegistrations([regA, regB], names, 'nasne-a'), [regA]);
    });

    test('nasneDisplayNamesProvider persists and clears custom names', () async {
      final kv = _MemKv();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(container.dispose);

      await container
          .read(nasneDisplayNamesProvider.notifier)
          .setName(regA, '書斎nasne');
      expect(
        resolveNasneDisplayName(regA, container.read(nasneDisplayNamesProvider)),
        '書斎nasne',
      );
      expect(kv.data['nasne_display_names'], contains('書斎nasne'));

      await container.read(nasneDisplayNamesProvider.notifier).setName(regA, '');
      expect(
        resolveNasneDisplayName(regA, container.read(nasneDisplayNamesProvider)),
        'nasne-A',
      );
    });

    testWidgets('SettingsScreen displays custom display name and filters multiple nasnes', (tester) async {
      final kv = _MemKv()
        ..data['nasne_display_names'] = encodeNasneDisplayNames({
          nasneDisplayNameKey(regA): 'リビング録画機',
        });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            keyValueStoreProvider.overrideWithValue(kv),
            registrationStoreProvider.overrideWithValue(_MemRegs([regA, regB])),
            debugLogSharerProvider.overrideWithValue(null),
            debugLogFolderOpenerProvider.overrideWithValue(null),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('登録済み nasne を絞り込む'), findsOneWidget);
      expect(find.text('リビング録画機'), findsOneWidget);
      expect(find.text('nasne-B'), findsOneWidget);

      await tester.tap(find.text('リビング録画機'));
      await tester.pumpAndSettle();
      expect(find.text('表示名を変更'), findsOneWidget);
    });
  });
}
