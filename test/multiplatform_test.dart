import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/arib_sound.dart';
import 'package:tmhb/app/background_session_notifier.dart';
import 'package:tmhb/app/desktop_window.dart';
import 'package:tmhb/app/external_browser.dart';
import 'package:tmhb/app/firetv_helper.dart';
import 'package:tmhb/app/log_export.dart';
import 'package:tmhb/app/pip_controller.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/app/ui_control_mode.dart';
import 'package:tmhb/core/arib_chime_wav.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/channel_badge.dart';
import 'package:tmhb/ui/epg_screen.dart';
import 'package:tmhb/ui/epg_title_badges.dart';
import 'package:tmhb/ui/live_channel_switch_policy.dart';
import 'package:tmhb/ui/live_mini_epg_strip.dart';
import 'package:tmhb/ui/live_screen.dart';
import 'package:tmhb/ui/multi_nasne_policy.dart';
import 'package:tmhb/ui/player_cache_policy.dart';
import 'package:tmhb/ui/player_error_policy.dart';
import 'package:tmhb/ui/player_multiplatform_controls.dart';
import 'package:tmhb/ui/player_screen.dart';
import 'package:tmhb/ui/settings_screen.dart';
import 'package:tmhb/ui/title_list_filter.dart';
import 'package:tmhb/ui/widgets.dart';

class _FakeFireTvSoundHelper extends FireTvHelper {
  _FakeFireTvSoundHelper() : super(isAndroidOverride: true, isTvOverride: true);

  final List<({int soundId, bool urgent})> calls = [];

  @override
  Future<bool> playAribBuiltinSound(int soundId, {bool urgent = false}) async {
    calls.add((soundId: soundId, urgent: urgent));
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UiControlMode resolution', () {
    test('auto mode resolves Android TV vs phone vs iOS vs desktop', () {
      expect(
        resolveUiControlMode(
          preference: UiControlModePreference.auto,
          isAndroid: true,
          isAndroidTv: true,
          isIOS: false,
          isDesktop: false,
        ),
        UiControlMode.tv,
      );
      expect(
        resolveUiControlMode(
          preference: UiControlModePreference.auto,
          isAndroid: true,
          isAndroidTv: false,
          isIOS: false,
          isDesktop: false,
        ),
        UiControlMode.touch,
      );
      expect(
        resolveUiControlMode(
          preference: UiControlModePreference.auto,
          isAndroid: false,
          isAndroidTv: false,
          isIOS: true,
          isDesktop: false,
        ),
        UiControlMode.touch,
      );
      expect(
        resolveUiControlMode(
          preference: UiControlModePreference.auto,
          isAndroid: false,
          isAndroidTv: false,
          isIOS: false,
          isDesktop: true,
        ),
        UiControlMode.desktop,
      );
    });

    test('manual preference overrides platform default', () {
      expect(
        resolveUiControlMode(
          preference: UiControlModePreference.desktop,
          isAndroid: false,
          isAndroidTv: false,
          isIOS: true,
          isDesktop: false,
        ),
        UiControlMode.desktop,
      );
      expect(
        resolveUiControlMode(
          preference: UiControlModePreference.touch,
          isAndroid: true,
          isAndroidTv: true,
          isIOS: false,
          isDesktop: false,
        ),
        UiControlMode.touch,
      );
    });
  });

  group('ARIB chime WAV synthesis & native channels', () {
    test('synthesizeAribBuiltinSoundWav generates valid non-silent PCM WAV', () {
      for (final testCase in const [
        (id: 4, urgent: true, minBytes: 400000),
        (id: 0, urgent: false, minBytes: 150000),
        (id: 13, urgent: false, minBytes: 60000),
        (id: 99, urgent: false, minBytes: 10000),
      ]) {
        final wav = synthesizeAribBuiltinSoundWav(
          testCase.id,
          urgent: testCase.urgent,
        );
        expect(wav.length, greaterThan(testCase.minBytes));
        expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
        expect(String.fromCharCodes(wav.sublist(12, 16)), 'fmt ');
        expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
        final bd = ByteData.sublistView(wav);
        expect(bd.getUint16(20, Endian.little), 1); // PCM
        expect(bd.getUint16(22, Endian.little), 1); // Mono
        expect(bd.getUint32(24, Endian.little), 44100);
        expect(bd.getUint16(34, Endian.little), 16);
        final payload = wav.sublist(44);
        expect(payload.any((b) => b != 0), isTrue);
      }
    });

    test('AribSoundPlayer routes Android vs iOS/macOS/Windows channels', () async {
      final androidHelper = _FakeFireTvSoundHelper();
      final androidPlayer = AribSoundPlayer(fireTvHelper: androidHelper);
      expect(await androidPlayer.playAribBuiltinSound(4, urgent: true), isTrue);
      expect(androidHelper.calls, [(soundId: 4, urgent: true)]);

      const channel = MethodChannel('test/arib_sound');
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recordedCalls.add(call);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final desktopPlayer = AribSoundPlayer(
        fireTvHelper: FireTvHelper(isAndroidOverride: false),
        channel: channel,
        isAndroidOverride: false,
        isNativeWavSupportedOverride: true,
      );
      expect(await desktopPlayer.playAribBuiltinSound(0), isTrue);
      expect(recordedCalls, hasLength(1));
      expect(recordedCalls.single.method, 'playWav');
      final args = Map<Object?, Object?>.from(
        recordedCalls.single.arguments as Map,
      );
      expect(args['wav'], isA<Uint8List>());
    });

    test('DesktopWindowController toggles fullscreen via MethodChannel', () async {
      const channel = MethodChannel('test/window_control');
      var fullscreen = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'isFullscreen':
                return fullscreen;
              case 'toggleFullscreen':
                fullscreen = !fullscreen;
                return fullscreen;
              case 'setFullscreen':
                final args = Map<Object?, Object?>.from(call.arguments as Map);
                fullscreen = args['fullscreen'] == true;
                return fullscreen;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final desktop = DesktopWindowController(
        channel: channel,
        isDesktopOverride: true,
      );
      expect(await desktop.isFullscreen(), isFalse);
      expect(await desktop.toggleFullscreen(), isTrue);
      expect(await desktop.setFullscreen(false), isFalse);

      final mobile = DesktopWindowController(
        channel: channel,
        isDesktopOverride: false,
      );
      expect(await mobile.toggleFullscreen(), isFalse);
    });
  });

  group('Providers persistence', () {
    test('playerVolumeProvider & playerMutedProvider persist and restore', () async {
      final kv = InMemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(container.dispose);

      expect(container.read(playerVolumeProvider), 100.0);
      expect(container.read(playerMutedProvider), isFalse);

      await container.read(playerVolumeProvider.notifier).set(42.5);
      await container.read(playerMutedProvider.notifier).set(true);
      expect(await kv.read('player_volume'), '42.5');
      expect(await kv.read('player_muted'), 'true');

      final restored = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(restored.dispose);
      restored.read(playerVolumeProvider);
      restored.read(playerMutedProvider);
      await Future<void>.delayed(Duration.zero);
      expect(restored.read(playerVolumeProvider), 42.5);
      expect(restored.read(playerMutedProvider), isTrue);
    });
  });

  group('Touch & PC input/settings UI', () {
    testWidgets(
      'FireTvTextInputField uses dialog on TV and inline TextField on touch/desktop',
      (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              defaultTargetUiControlModeProvider.overrideWithValue(
                UiControlMode.tv,
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: FireTvTextInputField(
                  controller: controller,
                  labelText: 'テスト入力',
                ),
              ),
            ),
          ),
        );
        expect(find.byType(TextField), findsNothing);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              defaultTargetUiControlModeProvider.overrideWithValue(
                UiControlMode.desktop,
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: FireTvTextInputField(
                  controller: controller,
                  labelText: 'テスト入力',
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(TextField), findsOneWidget);
        await tester.enterText(find.byType(TextField), '192.168.1.50');
        expect(controller.text, '192.168.1.50');
      },
    );

    testWidgets('SettingsScreen persists UI control mode preference', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final kv = InMemoryKeyValueStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [keyValueStoreProvider.overrideWithValue(kv)],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.textContaining('操作モード'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('PC'));
      await tester.pumpAndSettle();
      expect(await kv.read('ui_control_mode_preference'), 'desktop');

      await tester.tap(find.text('タッチ'));
      await tester.pumpAndSettle();
      expect(await kv.read('ui_control_mode_preference'), 'touch');
    });
  });

  group('Multiplatform player controls & scrubbing math', () {
    test('scrubFractionToDuration clamps and maps fraction linearly', () {
      expect(
        scrubFractionToDuration(0.5, const Duration(minutes: 30)),
        const Duration(minutes: 15),
      );
      expect(
        scrubFractionToDuration(-0.2, const Duration(minutes: 30)),
        Duration.zero,
      );
      expect(
        scrubFractionToDuration(1.5, const Duration(minutes: 30)),
        const Duration(minutes: 30),
      );
    });

    test('resolveLiveTimeshiftTargetSeconds maps timeline and fallback', () {
      final start = DateTime.utc(2026, 11, 25, 12, 0);
      final end = DateTime.utc(2026, 11, 25, 13, 0);
      final target = resolveLiveTimeshiftTargetSeconds(
        fraction: 0.45,
        liveEdgeFraction: 0.5,
        playableStartFraction: 0.4,
        usesProgramTimeline: true,
        programStart: start,
        programEnd: end,
        cacheStartSeconds: 100.0,
        cacheEndSeconds: 460.0,
      );
      expect(target, closeTo(280.0, 0.5));

      final fallback = resolveLiveTimeshiftTargetSeconds(
        fraction: 0.5,
        liveEdgeFraction: 1.0,
        playableStartFraction: 0.0,
        usesProgramTimeline: false,
        cacheStartSeconds: 200.0,
        cacheEndSeconds: 300.0,
      );
      expect(fallback, closeTo(250.0, 0.5));
    });

    test('resolveTouchHorizontalSwipeDirection resolves edge swipes', () {
      expect(
        resolveTouchHorizontalSwipeDirection(
          dragDeltaX: 60.0,
          startX: 30.0,
          viewportWidth: 800.0,
        ),
        ChannelSwitchDirection.previous,
      );
      expect(
        resolveTouchHorizontalSwipeDirection(
          dragDeltaX: -60.0,
          startX: 760.0,
          viewportWidth: 800.0,
        ),
        ChannelSwitchDirection.next,
      );
      expect(
        resolveTouchHorizontalSwipeDirection(
          dragDeltaX: 10.0,
          startX: 30.0,
          viewportWidth: 800.0,
        ),
        isNull,
      );
    });

    testWidgets(
      'PlayerCenterTransportOverlay & PlayerVolumeControl invoke callbacks',
      (tester) async {
        var rewound = 0;
        var toggled = 0;
        var forwarded = 0;
        var muted = false;
        double latestVol = 80.0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: Colors.black,
              body: Column(
                children: [
                  Expanded(
                    child: PlayerCenterTransportOverlay(
                      visible: true,
                      isPlaying: true,
                      canSeekBackward: true,
                      canSeekForward: true,
                      onRewind: () => rewound++,
                      onTogglePlayPause: () => toggled++,
                      onForward: () => forwarded++,
                    ),
                  ),
                  PlayerVolumeControl(
                    volume: latestVol,
                    muted: muted,
                    onToggleMute: () => muted = !muted,
                    onVolumeChanged: (v) => latestVol = v,
                  ),
                ],
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('player_center_rewind')));
        await tester.tap(
          find.byKey(const ValueKey('player_center_play_pause')),
        );
        await tester.tap(find.byKey(const ValueKey('player_center_forward')));
        await tester.tap(find.byKey(const ValueKey('player_mute_button')));
        await tester.pump();

        expect(rewound, 1);
        expect(toggled, 1);
        expect(forwarded, 1);
        expect(muted, isTrue);
      },
    );

    testWidgets(
      'LiveChannelSwitchPreviewCard supports peeking edge tap vs full tap',
      (tester) async {
        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        const entry = LiveChannelSwitchEntry(
          channel: LiveChannel(
            id: '0/video/LiveTuner/DTTB/ch?nid=1&tsid=1&svid=101',
            bandId: 'DTTB',
            networkId: 1,
            transportStreamId: 1,
            serviceId: 101,
            channelName: 'NHK総合',
            programTitle: 'ニュース',
          ),
          primaryReg: reg,
        );
        var peekTapped = 0;
        var fullTapped = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  LiveChannelSwitchPreviewCard(
                    direction: ChannelSwitchDirection.next,
                    visible: false,
                    peeking: true,
                    entry: entry,
                    onPeekTap: () => peekTapped++,
                    onTap: () => fullTapped++,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final slide = tester.widget<AnimatedSlide>(find.byType(AnimatedSlide));
        expect(slide.offset, const Offset(0.84, 0));

        final cardFinder = find.byKey(
          const ValueKey('live_channel_preview_next'),
        );
        final cardRect = tester.getRect(cardFinder);
        // AnimatedSlide shifts the peeking card to the right edge of the 800px
        // test viewport; tap the visible left edge inside [0, 800].
        await tester.tapAt(
          Offset(
            (cardRect.left + 12).clamp(0.0, 795.0),
            cardRect.center.dy,
          ),
        );
        await tester.pump();
        expect(peekTapped, 1, reason: 'cardRect=$cardRect');
        expect(fullTapped, 0);
      },
    );

    testWidgets('DesktopChannelEdgeZones triggers click callbacks', (
      tester,
    ) async {
      ChannelSwitchDirection? clicked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                DesktopChannelEdgeZones(
                  enabled: true,
                  hasPrevious: true,
                  hasNext: true,
                  onHoverDirection: (_) {},
                  onClickDirection: (dir) => clicked = dir,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('desktop_edge_previous')));
      expect(clicked, ChannelSwitchDirection.previous);
      await tester.tap(find.byKey(const ValueKey('desktop_edge_next')));
      expect(clicked, ChannelSwitchDirection.next);
    });

    testWidgets('LiveProgramProgressBar scrubs interactively when enabled', (
      tester,
    ) async {
      double? scrubbedEnd;
      const state = LiveTimeshiftBarState(
        liveEdgeFraction: 0.8,
        playableStartFraction: 0.2,
        playbackFraction: 0.8,
        rewindableSeconds: 180,
        lagSeconds: 0,
        isTimeshifting: true,
        usesProgramTimeline: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Center(
              child: SizedBox(
                width: 400,
                child: LiveProgramProgressBar(
                  state: state,
                  interactive: true,
                  onScrubFractionEnd: (f) => scrubbedEnd = f,
                ),
              ),
            ),
          ),
        ),
      );

      final barRect = tester.getRect(find.byType(LiveProgramProgressBar));
      await tester.tapAt(Offset(barRect.left + 200, barRect.center.dy));
      await tester.pump();
      expect(scrubbedEnd, isNotNull);
      expect(scrubbedEnd!, closeTo(0.5, 0.05));
    });
  });

  group('Device-specific wording & hover behavior', () {
    test('sanitizeNonTvInputHint removes remote-only phrasing', () {
      expect(
        sanitizeNonTvInputHint('決定キーで入力（内容を貼り付け）'),
        '内容を貼り付け',
      );
      expect(sanitizeNonTvInputHint('決定キーで入力'), '入力');
      expect(sanitizeNonTvInputHint('例: 192.168.1.10'), '例: 192.168.1.10');
      expect(sanitizeNonTvInputHint(null), isNull);
    });

    testWidgets(
      'LiveChannelSwitchPreviewCard renders mode-specific hints and hover callbacks',
      (tester) async {
        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        const entry = LiveChannelSwitchEntry(
          channel: LiveChannel(
            id: '0/video/LiveTuner/DTTB/ch?nid=1&tsid=1&svid=101',
            bandId: 'DTTB',
            networkId: 1,
            transportStreamId: 1,
            serviceId: 101,
            channelName: 'NHK総合',
            programTitle: 'ニュース',
          ),
          primaryReg: reg,
        );

        var entered = 0;
        var exited = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  LiveChannelSwitchPreviewCard(
                    direction: ChannelSwitchDirection.next,
                    visible: true,
                    uiMode: UiControlMode.desktop,
                    entry: entry,
                    onHoverEnter: () => entered++,
                    onHoverExit: () => exited++,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('クリックで切替'), findsOneWidget);

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);
        await tester.pump();
        final cardCenter = tester.getCenter(
          find.byKey(const ValueKey('live_channel_preview_next')),
        );
        await gesture.moveTo(cardCenter);
        await tester.pump();
        expect(entered, 1);
        await gesture.moveTo(const Offset(10, 10));
        await tester.pump();
        expect(exited, 1);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  LiveChannelSwitchPreviewCard(
                    direction: ChannelSwitchDirection.next,
                    visible: true,
                    uiMode: UiControlMode.touch,
                    entry: entry,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('タップまたはもう一度スワイプで切替'), findsOneWidget);
      },
    );

    testWidgets(
      'ProgramDetailOverlayPanel renders mode-specific scroll/close hint',
      (tester) async {
        final scrollCtrl = ScrollController();
        final focusNode = FocusNode();
        addTearDown(() {
          scrollCtrl.dispose();
          focusNode.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProgramDetailOverlayPanel(
                title: '番組タイトル',
                body: '本文テスト',
                scrollController: scrollCtrl,
                focusNode: focusNode,
                uiMode: UiControlMode.desktop,
                onClose: () {},
                onScrollDelta: (_) {},
              ),
            ),
          ),
        );
        expect(find.text('ホイールでスクロール ／ Escで閉じる'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ProgramDetailOverlayPanel(
                title: '番組タイトル',
                body: '本文テスト',
                scrollController: scrollCtrl,
                focusNode: focusNode,
                uiMode: UiControlMode.touch,
                onClose: () {},
                onScrollDelta: (_) {},
              ),
            ),
          ),
        );
        expect(find.text('スワイプでスクロール'), findsOneWidget);
      },
    );

    testWidgets('EpgScreen hides remote-only top-jump hint in non-TV mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const reg = RegisteredNasne(
        host: '192.0.2.1',
        udn: 'uuid:test',
        friendlyName: 'nasne',
        macAddr: '00:11:22:33:44:55',
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            defaultTargetUiControlModeProvider.overrideWithValue(
              UiControlMode.desktop,
            ),
            registrationStoreProvider.overrideWithValue(
              InMemoryRegistrationStore(const [reg]),
            ),
            epgGuideProvider.overrideWith(
              (ref, r) async =>
                  const EpgGuide(broadcastingType: 2, services: []),
            ),
            channelLogosProvider.overrideWith(
              (ref, r) async => const <int, List<int>>{},
            ),
          ],
          child: const MaterialApp(home: EpgScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('番組表'), findsOneWidget);
      expect(find.text('戻る / メニューで上部へ'), findsNothing);
    });
  });

  group('Touch responsive & recorded metadata fixes', () {
    test('computeTouchLandscapeHorizontalInset respects 16:9 and safe padding', () {
      // Wide notched 21:9-ish phone (915x412, safe left 48, right 48):
      // 16:9 width for h=412 is ~732.4 -> letterbox side ~91.3 > 48
      final inset21by9 = computeTouchLandscapeHorizontalInset(
        viewportSize: const Size(915, 412),
        safePadding: const EdgeInsets.only(left: 48, right: 48),
      );
      expect(inset21by9, closeTo((915 - 412 * 16 / 9) / 2, 0.2));

      // Standard notched phone (852x393, safe left 59, right 0):
      // letterbox side ~76.7 > safe 59 -> symmetric 76.7 on both sides
      final insetNotch = computeTouchLandscapeHorizontalInset(
        viewportSize: const Size(852, 393),
        safePadding: const EdgeInsets.only(left: 59),
      );
      expect(insetNotch, closeTo((852 - 393 * 16 / 9) / 2, 0.2));

      // 16:9-exact panel with safe inset (e.g., 800x450, safe right 44):
      final insetSafeOnly = computeTouchLandscapeHorizontalInset(
        viewportSize: const Size(800, 450),
        safePadding: const EdgeInsets.only(right: 44),
      );
      expect(insetSafeOnly, 44.0);
    });

    test('resolveTouchChannelSwipeAction handles 2-step swipe transitions', () {
      expect(
        resolveTouchChannelSwipeAction(
          swipeDirection: ChannelSwitchDirection.next,
          currentPreviewDirection: null,
        ),
        TouchChannelSwipeAction.showPreview,
      );
      expect(
        resolveTouchChannelSwipeAction(
          swipeDirection: ChannelSwitchDirection.next,
          currentPreviewDirection: ChannelSwitchDirection.next,
        ),
        TouchChannelSwipeAction.switchChannel,
      );
      expect(
        resolveTouchChannelSwipeAction(
          swipeDirection: ChannelSwitchDirection.previous,
          currentPreviewDirection: ChannelSwitchDirection.next,
        ),
        TouchChannelSwipeAction.dismissPreview,
      );
      // Center-origin horizontal swipes are ignored (narrow edge-only zones).
      expect(
        resolveTouchHorizontalSwipeDirection(
          dragDeltaX: -55,
          startX: 400,
          viewportWidth: 800,
        ),
        isNull,
      );
      expect(
        resolveTouchHorizontalSwipeDirection(
          dragDeltaX: 55,
          startX: 195,
          viewportWidth: 390,
        ),
        isNull,
      );
      expect(
        resolveTouchHorizontalSwipeDirection(
          dragDeltaX: 55,
          startX: 30,
          viewportWidth: 390,
        ),
        ChannelSwitchDirection.previous,
      );
      expect(
        resolveTouchHorizontalSwipeDirection(
          dragDeltaX: -55,
          startX: 360,
          viewportWidth: 390,
        ),
        ChannelSwitchDirection.next,
      );

      expect(isTouchSwipeUpToOpenMiniEpg(dragDeltaY: -50), isTrue);
      expect(
        isTouchSwipeUpToOpenMiniEpg(dragDeltaY: -22, primaryVelocity: -400),
        isTrue,
      );
      expect(isTouchSwipeUpToOpenMiniEpg(dragDeltaY: -15), isFalse);
      expect(isTouchSwipeUpToOpenMiniEpg(dragDeltaY: 45), isFalse);
    });

    test('resolveRecordedChannelNumberLabel and logo resolve by id and name', () {
      const channels = [
        Channel(
          networkId: 32736,
          transportStreamId: 32736,
          serviceId: 1024,
          serviceType: 1,
          broadcastingType: 2,
          channelNumber: 11,
          serviceName: 'ＮＨＫ総合１・東京',
        ),
        Channel(
          networkId: 4,
          transportStreamId: 16625,
          serviceId: 101,
          serviceType: 1,
          broadcastingType: 3,
          channelNumber: 101,
          serviceName: 'ＮＨＫ　ＢＳ',
        ),
      ];
      final fakeLogo = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      ]);
      final logos = <int, List<int>>{1024: fakeLogo, 101: fakeLogo};

      expect(
        resolveRecordedChannelNumberLabel(
          serviceId: 1024,
          channelName: 'NHK総合1',
          channels: channels,
        ),
        '011',
      );
      expect(
        resolveRecordedChannelNumberLabel(
          serviceId: null,
          channelName: 'ＮＨＫ ＢＳ',
          channels: channels,
        ),
        '101',
      );
      expect(
        resolveRecordedChannelLogoBytes(
          serviceId: null,
          channelName: 'ＮＨＫ総合１・東京',
          channels: channels,
          logos: logos,
        ),
        isNotNull,
      );
    });

    testWidgets(
      'Compact-width LiveOsdProgramSection and RecordedOsdProgramSection wrap without overflow',
      (tester) async {
        final liveInfo = LiveOsdProgramInfo(
          currentTitle: 'とても長い番組タイトルが狭いスマホ画面でも省略されすぎずに複数行で読めるテスト',
          currentStart: DateTime.utc(2026, 11, 25, 23, 15),
          currentEnd: DateTime.utc(2026, 11, 26, 0, 55),
          remainingMinutes: 37,
          progress: 0.6,
          nextTitle: '次の番組タイトル',
          nextStart: DateTime.utc(2026, 11, 26, 0, 55),
          nextEnd: DateTime.utc(2026, 11, 26, 1, 0),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: Colors.black,
              body: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LiveOsdProgramSection(
                      info: liveInfo,
                      compactWidth: true,
                    ),
                    const SizedBox(height: 12),
                    const RecordedOsdProgramSection(
                      programTitle: '録画番組のとても長いタイトルが2行で表示されるかテスト',
                      broadcastTimeRange: '11/26(木) 08:15–09:55',
                      compactWidth: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('08:15–09:55（残り 37分）'), findsOneWidget);
        expect(find.text('11/26(木) 08:15–09:55'), findsOneWidget);
      },
    );

    testWidgets('PlayerOsdClockOverlay places custom top below back button', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                PlayerOsdClockOverlay(
                  now: DateTime.utc(2026, 11, 26, 0, 36),
                  top: 76,
                  left: 18,
                  fontSize: 40,
                ),
              ],
            ),
          ),
        ),
      );
      final pos = tester.widget<Positioned>(find.byType(Positioned));
      expect(pos.top, 76);
      expect(pos.left, 18);
      final text = tester.widget<Text>(find.text('09:36'));
      expect(text.style?.fontSize, 40);
    });

    test('resolveEffectiveThemeMode follows OS only on non-TV devices', () {
      expect(
        resolveEffectiveThemeMode(
          preference: AppThemePreference.system,
          isTv: false,
        ),
        ThemeMode.system,
      );
      expect(
        resolveEffectiveThemeMode(
          preference: AppThemePreference.system,
          isTv: true,
        ),
        ThemeMode.light,
      );
      expect(
        resolveEffectiveThemeMode(
          preference: AppThemePreference.dark,
          isTv: true,
        ),
        ThemeMode.dark,
      );
      expect(
        resolveEffectiveThemeMode(
          preference: AppThemePreference.light,
          isTv: false,
        ),
        ThemeMode.light,
      );
    });

    test(
      'appThemePreferenceProvider migrates legacy key and syncs nightModeProvider',
      () async {
        final kv = InMemoryKeyValueStore();
        await kv.write('firetv_night_mode', 'true');
        final container = ProviderContainer(
          overrides: [keyValueStoreProvider.overrideWithValue(kv)],
        );
        addTearDown(container.dispose);

        container.read(appThemePreferenceProvider);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(appThemePreferenceProvider), AppThemePreference.dark);
        expect(container.read(nightModeProvider), isTrue);

        await container
            .read(appThemePreferenceProvider.notifier)
            .set(AppThemePreference.system);
        expect(container.read(appThemePreferenceProvider), AppThemePreference.system);
        expect(container.read(nightModeProvider), isFalse);
        expect(await kv.read('app_theme_mode'), 'system');
        expect(await kv.read('firetv_night_mode'), isNull);
      },
    );

    testWidgets(
      'SettingsScreen shows auto/light/dark theme for non-TV and ダークモード switch for TV',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final kv = InMemoryKeyValueStore();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              keyValueStoreProvider.overrideWithValue(kv),
              defaultTargetUiControlModeProvider.overrideWithValue(
                UiControlMode.touch,
              ),
            ],
            child: const MaterialApp(home: SettingsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('外観テーマ'), findsOneWidget);
        expect(find.text('ダークモード'), findsNothing);
        expect(find.text('ダーク'), findsOneWidget);
        await tester.tap(find.text('ダーク'));
        await tester.pumpAndSettle();
        expect(await kv.read('app_theme_mode'), 'dark');

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              keyValueStoreProvider.overrideWithValue(kv),
              defaultTargetUiControlModeProvider.overrideWithValue(
                UiControlMode.tv,
              ),
            ],
            child: const MaterialApp(home: SettingsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ダークモード'), findsOneWidget);
        expect(find.text('外観テーマ'), findsNothing);
      },
    );

    test('PlayerSessionFullscreenHandoff preserves and resets state cleanly', () {
      PlayerSessionFullscreenHandoff.reset();
      addTearDown(PlayerSessionFullscreenHandoff.reset);

      PlayerSessionFullscreenHandoff.touchFullscreenOverride = true;
      PlayerSessionFullscreenHandoff.touchLandscapeLocked = true;
      PlayerSessionFullscreenHandoff.desktopFullscreen = true;

      expect(PlayerSessionFullscreenHandoff.touchFullscreenOverride, isTrue);
      expect(PlayerSessionFullscreenHandoff.touchLandscapeLocked, isTrue);
      expect(PlayerSessionFullscreenHandoff.desktopFullscreen, isTrue);

      PlayerSessionFullscreenHandoff.reset();
      expect(PlayerSessionFullscreenHandoff.touchFullscreenOverride, isNull);
      expect(PlayerSessionFullscreenHandoff.touchLandscapeLocked, isFalse);
      expect(PlayerSessionFullscreenHandoff.desktopFullscreen, isFalse);
    });

    testWidgets(
      'TouchPortraitBottomOverlayBar fits narrow and tablet widths and triggers callbacks',
      (tester) async {
        for (final width in [390.0, 664.0]) {
          var interacted = 0;
          var toggledMute = 0;
          double? changedVol;
          var toggledPip = 0;
          var enteredFs = 0;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                backgroundColor: Colors.black,
                body: Center(
                  child: SizedBox(
                    width: width,
                    height: width * 9 / 16,
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: TouchPortraitBottomOverlayBar(
                            key: const ValueKey(
                              'touch_portrait_bottom_overlay_bar',
                            ),
                            volume: 65,
                            muted: false,
                            sliderWidth: width < 400 ? 84.0 : 108.0,
                            showPip: true,
                            onInteract: () => interacted++,
                            onToggleMute: () => toggledMute++,
                            onVolumeChanged: (v) => changedVol = v,
                            onTogglePip: () => toggledPip++,
                            onEnterFullscreen: () => enteredFs++,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const ValueKey('player_mute_button')));
          await tester.tap(find.byKey(const ValueKey('player_pip_icon_button')));
          await tester.tap(
            find.byKey(const ValueKey('touch_portrait_fullscreen_overlay_button')),
          );
          await tester.pump();

          final slider = tester.widget<Slider>(
            find.byKey(const ValueKey('player_volume_slider')),
          );
          slider.onChanged?.call(42.0);

          expect(toggledMute, 1);
          expect(toggledPip, 1);
          expect(enteredFs, 1);
          expect(changedVol, 42.0);
          expect(interacted, 2);
        }
      },
    );

    test(
      'Touch split panel moves volume, PinP, fullscreen into video overlay and drops transport row',
      () {
        final src = File('lib/ui/player_screen.dart').readAsStringSync();
        final splitLayoutStart = src.indexOf('Widget _buildTouchSplitLayout(');
        final splitPanelStart = src.indexOf('Widget _buildTouchSplitPanel(');
        final splitPanelEnd = src.indexOf(
          'Widget _buildChaseSuggestionCard(',
          splitPanelStart,
        );
        expect(splitLayoutStart, greaterThan(0));
        expect(splitPanelStart, greaterThan(splitLayoutStart));
        expect(splitPanelEnd, greaterThan(splitPanelStart));

        final splitLayoutSrc = src.substring(splitLayoutStart, splitPanelStart);
        final splitPanelSrc = src.substring(splitPanelStart, splitPanelEnd);

        expect(splitLayoutSrc, contains('TouchPortraitBottomOverlayBar'));
        expect(splitPanelSrc, isNot(contains('PlayerVolumeControl')));
        expect(splitPanelSrc, isNot(contains('player_fullscreen_button')));
        expect(splitPanelSrc, isNot(contains('player_pip_icon_button')));
        expect(splitPanelSrc, contains('includeTransportButtons: false'));
      },
    );

    test(
      'PipController forwards iOS enterPip handle args, playback state, and native callbacks',
      () async {
        const methodChannel = MethodChannel('com.markun.tmhb/pip_ios_test');
        final calls = <MethodCall>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(methodChannel, (call) async {
          calls.add(call);
          if (call.method == 'enterPip' || call.method == 'updatePlaybackState') {
            return true;
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(methodChannel, null));

        final pip = PipController(
          channel: methodChannel,
          hasPlatformImplementationOverride: true,
        );

        final entered = await pip.enterPip(
          aspectWidth: 16,
          aspectHeight: 9,
          mpvHandle: 0x123456,
          isPlaying: true,
          isLive: true,
        );
        expect(entered, isTrue);
        expect(calls.last.arguments, {
          'aspectWidth': 16,
          'aspectHeight': 9,
          'mpvHandle': 0x123456,
          'isPlaying': true,
          'isLive': true,
        });

        await pip.updatePlaybackState(isPlaying: false, isLive: true);
        expect(calls.last.method, 'updatePlaybackState');
        expect(calls.last.arguments, {'isPlaying': false, 'isLive': true});

        bool? playingFromNative;
        int? skipDelta;
        var closedInBg = 0;
        pip.setNativeCommandHandler(
          onSetPlaying: (p) => playingFromNative = p,
          onSkipByInterval: (d) => skipDelta = d,
          onClosedInBackground: () => closedInBg++,
        );

        final codec = const StandardMethodCodec();
        Future<void> simulateNative(String method, [Object? args]) async {
          final completer = Completer<void>();
          messenger.handlePlatformMessage(
            methodChannel.name,
            codec.encodeMethodCall(MethodCall(method, args)),
            (_) => completer.complete(),
          );
          await completer.future;
        }

        await simulateNative('onPipSetPlaying', {'playing': false});
        await simulateNative('onPipSkipByInterval', {'deltaSeconds': 15});
        await simulateNative('onPipClosedInBackground');

        expect(playingFromNative, isFalse);
        expect(skipDelta, 15);
        expect(closedInBg, 1);

        pip.setNativeCommandHandler();
      },
    );

    test(
      'resolveInitialVideoControllerHwdec selects auto-copy on iOS except software mode',
      () {
        expect(
          resolveInitialVideoControllerHwdec(
            isIos: true,
            hwdecMode: VideoHwdecMode.auto,
          ),
          'auto-copy',
        );
        expect(
          resolveInitialVideoControllerHwdec(
            isIos: true,
            hwdecMode: VideoHwdecMode.mpeg2Software,
          ),
          'auto-copy',
        );
        expect(
          resolveInitialVideoControllerHwdec(
            isIos: true,
            hwdecMode: VideoHwdecMode.software,
          ),
          'no',
        );
        expect(
          resolveInitialVideoControllerHwdec(
            isIos: false,
            hwdecMode: VideoHwdecMode.auto,
          ),
          isNull,
        );
      },
    );

    test(
      'Player screen keeps split panel visible during iOS PiP and reattaches with auto-copy',
      () {
        final src = File('lib/ui/player_screen.dart').readAsStringSync();
        expect(src, contains('bool iosPipActive = false'));
        expect(
          src,
          contains('iosPipActive:\n                    Platform.isIOS'),
        );
        final reattachStart = src.indexOf('Future<void> _reattachIosVideoOutput()');
        final toggleStart = src.indexOf('Future<void> _togglePip(');
        expect(reattachStart, greaterThan(0));
        expect(toggleStart, greaterThan(reattachStart));
        final reattachSrc = src.substring(reattachStart, toggleStart);
        expect(reattachSrc, contains("'auto-copy'"));
        expect(reattachSrc, isNot(contains("'hwdec', 'auto'")));
      },
    );

    test(
      'AppDelegate iOS PiP fixes timeRange, controlTimebase, displayLayer thread safety, and opaque bgr0 alpha',
      () {
        final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
        expect(swift, contains('0xFF00_0000'));
        expect(swift, contains('kCVImageBufferColorPrimaries_ITU_R_709_2'));
        expect(swift, contains('kCVImageBufferTransferFunction_ITU_R_709_2'));
        expect(swift, contains('kCVPixelBufferMetalCompatibilityKey'));
        expect(swift, contains('sampleBufferDisplayLayer.controlTimebase = tb'));
        expect(swift, contains('private var displayLayer: AVSampleBufferDisplayLayer?'));
        expect(swift, contains('CMTimeRange(start: .zero, duration: .positiveInfinity)'));
        expect(swift, isNot(contains('.negativeInfinity')));
        expect(swift, contains('mpv_set_property_string'));
        expect(swift, contains('lastStartFailedBecauseContextBusy'));
        expect(swift, contains('name: "vid", value: "auto"'));

        final playerSrc = File('lib/ui/player_screen.dart').readAsStringSync();
        final recoverStart = playerSrc.indexOf(
          'Future<void> _recoverIosVideoOutputAfterPipFailure()',
        );
        expect(recoverStart, greaterThan(0));
        final toggleStart = playerSrc.indexOf('Future<void> _togglePip(');
        expect(toggleStart, greaterThan(recoverStart));
        final pipSrc = playerSrc.substring(recoverStart, toggleStart + 1000);
        final disposeIdx = pipSrc.indexOf("'VideoOutputManager.Dispose'");
        expect(disposeIdx, greaterThan(0));
        expect(
          pipSrc.indexOf("setProperty('vid', 'no')"),
          lessThan(disposeIdx),
        );
        expect(
          pipSrc.indexOf('_iosVideoOutputDetached = true'),
          lessThan(disposeIdx),
        );
        expect(pipSrc, contains('WidgetsBinding.instance.endOfFrame'));
        expect(pipSrc, contains('wasLastStartContextBusy'));
        expect(pipSrc, contains('_pipController.enterPip('));
      },
    );

    testWidgets(
      'TouchPortraitTopRightOverlayBar shows clear ON/OFF state and hides missing tracks',
      (tester) async {
        var subTaps = 0;
        var audioTaps = 0;
        var jikkyoTaps = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: Colors.black,
              body: TouchPortraitTopRightOverlayBar(
                showSubtitles: true,
                subtitlesOn: true,
                onToggleSubtitles: () => subTaps++,
                showAudio: false,
                subAudioSelected: false,
                audioTooltip: '主音声',
                onCycleAudio: () => audioTaps++,
                jikkyoOn: false,
                onToggleJikkyo: () => jikkyoTaps++,
              ),
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('touch_overlay_subtitle_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('touch_overlay_audio_button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('touch_overlay_jikkyo_button')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('touch_overlay_subtitle_button')),
        );
        await tester.tap(
          find.byKey(const ValueKey('touch_overlay_jikkyo_button')),
        );
        expect(subTaps, 1);
        expect(audioTaps, 0);
        expect(jikkyoTaps, 1);

        final subWidget = tester.widget<VideoOverlayIconButton>(
          find.byKey(const ValueKey('touch_overlay_subtitle_button')),
        );
        final jikkyoWidget = tester.widget<VideoOverlayIconButton>(
          find.byKey(const ValueKey('touch_overlay_jikkyo_button')),
        );
        expect(subWidget.active, isTrue);
        expect(jikkyoWidget.active, isFalse);
      },
    );

    test(
      'TitleListFilter supports scope selection, detail snippets, and keyword highlight spans',
      () {
        const titles = [
          RecordedTitle(
            id: 't1',
            title: 'ニュース番組',
            description: 'スタジオから天気予報を詳しく伝えます',
            longDescription: '出演: 佐藤アナウンサー',
          ),
          RecordedTitle(
            id: 't2',
            title: '佐藤さんの散歩旅',
            description: '街歩きバラエティ',
          ),
        ];

        final both = applyTitleListView(
          titles,
          filter: const TitleListFilter(query: '佐藤'),
          sort: TitleSortOrder.titleAsc,
        );
        expect(both.map((e) => e.id).toList(), ['t1', 't2']);

        final titleOnly = applyTitleListView(
          titles,
          filter: const TitleListFilter(
            query: '佐藤',
            searchTitle: true,
            searchDescription: false,
          ),
          sort: TitleSortOrder.titleAsc,
        );
        expect(titleOnly.map((e) => e.id).toList(), ['t2']);

        final descOnly = applyTitleListView(
          titles,
          filter: const TitleListFilter(
            query: '佐藤',
            searchTitle: false,
            searchDescription: true,
          ),
          sort: TitleSortOrder.titleAsc,
        );
        expect(descOnly.map((e) => e.id).toList(), ['t1']);

        expect(
          extractTitleDetailSearchSnippet(titles.first, '佐藤'),
          contains('佐藤アナウンサー'),
        );

        final spans = buildHighlightedTextSpans(
          '今夜のニュース特集',
          'ニュース',
          highlightBg: Colors.yellow,
          highlightFg: Colors.black,
        );
        expect(spans.length, 3);
        expect((spans[1] as TextSpan).text, 'ニュース');
        expect((spans[1] as TextSpan).style?.backgroundColor, Colors.yellow);
      },
    );

    test(
      'computeBroadcastProgressFraction & resolveLiveSwitchEntryProgram populate card progress',
      () {
        final start = DateTime.utc(2026, 12, 2, 9, 0);
        final end = DateTime.utc(2026, 12, 2, 10, 0);
        final mid = DateTime.utc(2026, 12, 2, 9, 15);
        expect(
          computeBroadcastProgressFraction(start: start, end: end, now: mid),
          closeTo(0.25, 1e-6),
        );

        final resolved = resolveLiveSwitchEntryProgram(
          entry: LiveChannelSwitchEntry(
            channel: const LiveChannel(
              id: 'ch1',
              bandId: '0',
              programTitle: '初期番組',
            ),
            primaryReg: const RegisteredNasne(
              host: '192.0.2.1',
              udn: 'uuid:test',
              friendlyName: 'nasne',
              macAddr: '00:11:22:33:44:55',
            ),
          ),
          guideEvents: [
            EpgEvent(
              eventId: 100,
              start: start,
              duration: const Duration(hours: 1),
              title: '夜の報道番組',
            ),
          ],
          now: mid,
        );
        expect(resolved.programTitle, '夜の報道番組');
        expect(resolved.progressFraction, closeTo(0.25, 1e-6));
      },
    );

    test(
      'resolveLiveNextProgram returns the upcoming broadcast after current event',
      () {
        final now = DateTime.utc(2026, 12, 2, 9, 20);
        final events = [
          EpgEvent(
            eventId: 1,
            start: DateTime.utc(2026, 12, 2, 9, 0),
            duration: const Duration(minutes: 30),
            title: '今の番組',
          ),
          EpgEvent(
            eventId: 2,
            start: DateTime.utc(2026, 12, 2, 9, 30),
            duration: const Duration(minutes: 45),
            title: '次の特集番組',
          ),
        ];

        final next = resolveLiveNextProgram(guideEvents: events, now: now);
        expect(next, isNotNull);
        expect(next!.programTitle, '次の特集番組');
        expect(next.broadcastTimeRange, isNotNull);
        expect(next.progressFraction, 0.0);

        expect(resolveLiveNextProgram(guideEvents: const [], now: now), isNull);
      },
    );

    testWidgets(
      'LiveMiniEpgStrip renders multi-band Now/Next cards, loading badge, and callbacks',
      (tester) async {
        tester.view.physicalSize = const Size(960, 540);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        const chTer = LiveChannel(
          id: 'ch_ter',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 1,
          transportStreamId: 1,
          serviceId: 1024,
          channelName: 'ＮＨＫ総合',
          channelNr: 11,
          programTitle: '現在の地デジ番組',
        );
        const chBs = LiveChannel(
          id: 'ch_bs',
          bandId: '0/video/LiveTuner/BS',
          networkId: 4,
          transportStreamId: 16625,
          serviceId: 101,
          channelName: 'ＮＨＫ　ＢＳ',
          channelNr: 101,
          programTitle: '現在のＢＳ番組',
        );
        final now = DateTime.utc(2026, 12, 2, 9, 15);
        final snap = LiveMiniEpgSnapshot(
          entries: const [
            LiveChannelSwitchEntry(channel: chTer, primaryReg: reg),
            LiveChannelSwitchEntry(channel: chBs, primaryReg: reg),
          ],
          guideEventsByServiceKey: {
            liveServiceKey(chTer): [
              EpgEvent(
                eventId: 1,
                start: DateTime.utc(2026, 12, 2, 9, 0),
                duration: const Duration(hours: 1),
                title: '現在の地デジ番組',
              ),
              EpgEvent(
                eventId: 2,
                start: DateTime.utc(2026, 12, 2, 10, 0),
                duration: const Duration(hours: 1),
                title: '次の地デジ番組',
              ),
            ],
            liveServiceKey(chBs): [
              EpgEvent(
                eventId: 3,
                start: DateTime.utc(2026, 12, 2, 9, 0),
                duration: const Duration(minutes: 45),
                title: '現在のＢＳ番組',
              ),
              EpgEvent(
                eventId: 4,
                start: DateTime.utc(2026, 12, 2, 9, 45),
                duration: const Duration(minutes: 30),
                title: '次のＢＳ番組',
              ),
            ],
          },
          loadingOtherBands: true,
        );

        var slot = LiveMiniEpgSlot.now;
        int? tappedFocus;
        LiveChannelSwitchEntry? selectedChannel;
        LiveChannelSwitchEntry? selectedNextEntry;
        EpgEvent? selectedNextEvent;
        var closed = 0;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) => MaterialApp(
              home: Scaffold(
                backgroundColor: Colors.black,
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: LiveMiniEpgStrip(
                    snapshot: snap,
                    currentServiceKey: liveServiceKey(chTer),
                    focusedIndex: 0,
                    slot: slot,
                    now: now,
                    isTvMode: false,
                    onSelectSlot: (next) => setState(() => slot = next),
                    onFocusIndexChanged: (idx) => tappedFocus = idx,
                    onSelectChannel: (entry) => selectedChannel = entry,
                    onSelectNextProgram: (entry, ev) {
                      selectedNextEntry = entry;
                      selectedNextEvent = ev;
                    },
                    onClose: () => closed++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const ValueKey('live_mini_epg_strip')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('live_mini_epg_loading_badge')),
          findsOneWidget,
        );
        expect(find.text('現在の地デジ番組'), findsOneWidget);
        expect(find.text('現在のＢＳ番組'), findsOneWidget);

        await tester.tap(
          find.byKey(ValueKey('live_mini_epg_card_${liveServiceKey(chBs)}')),
        );
        await tester.pump();
        expect(tappedFocus, 1);
        expect(selectedChannel?.channel.serviceId, 101);

        selectedChannel = null;
        await tester.tap(find.byKey(const ValueKey('live_mini_epg_slot_next')));
        await tester.pump();
        expect(slot, LiveMiniEpgSlot.next);
        expect(find.text('次の地デジ番組'), findsOneWidget);
        expect(find.text('次のＢＳ番組'), findsOneWidget);

        await tester.tap(
          find.byKey(ValueKey('live_mini_epg_card_${liveServiceKey(chBs)}')),
        );
        await tester.pump();
        expect(selectedChannel, isNull);
        expect(selectedNextEntry?.channel.serviceId, 101);
        expect(selectedNextEvent?.title, '次のＢＳ番組');

        await tester.tap(find.byKey(const ValueKey('live_mini_epg_close_button')));
        expect(closed, 1);
      },
    );

    testWidgets(
      'TouchPortraitBottomOverlayBar shows mini-EPG icon button when enabled',
      (tester) async {
        var toggledMiniEpg = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: Colors.black,
              body: Align(
                alignment: Alignment.bottomCenter,
                child: TouchPortraitBottomOverlayBar(
                  volume: 50,
                  muted: false,
                  sliderWidth: 84,
                  showMiniEpg: true,
                  miniEpgActive: false,
                  onToggleMiniEpg: () => toggledMiniEpg++,
                  showPip: false,
                  onInteract: () {},
                  onToggleMute: () {},
                  onVolumeChanged: (_) {},
                  onTogglePip: () {},
                  onEnterFullscreen: () {},
                ),
              ),
            ),
          ),
        );

        final btnFinder = find.byKey(const ValueKey('player_mini_epg_button'));
        expect(btnFinder, findsOneWidget);
        await tester.tap(btnFinder);
        expect(toggledMiniEpg, 1);
      },
    );

    test(
      'PlayerScreen and LiveScreen wire Down key, G shortcut, overlay icons, and multi-band loader',
      () {
        final playerSrc = File('lib/ui/player_screen.dart').readAsStringSync();
        expect(playerSrc, contains('key == LogicalKeyboardKey.keyG && _canOpenMiniEpg'));
        expect(playerSrc, contains('key == LogicalKeyboardKey.arrowDown &&\n        widget.live &&\n        _canOpenMiniEpg'));
        expect(playerSrc, contains('if (_miniEpgOpen) {'));
        expect(playerSrc, contains('_moveMiniEpgFocus(-1)'));
        expect(playerSrc, contains('_moveMiniEpgFocus(1)'));
        expect(playerSrc, contains('player_mini_epg_button'));

        final liveSrc = File('lib/ui/live_screen.dart').readAsStringSync();
        expect(liveSrc, contains('_assembleAllBandsMiniEpgSnapshot'));
        expect(liveSrc, contains('_loadAllBandsMiniEpgSnapshot'));
        expect(liveSrc, contains('initialAllBandsMiniEpg:'));
        expect(liveSrc, contains('loadAllBandsMiniEpg:'));

        final hoverStart = playerSrc.indexOf('void _onDesktopHover()');
        final hoverSnippet = playerSrc.substring(hoverStart, hoverStart + 180);
        expect(hoverSnippet, contains('_miniEpgOpen'));

        final cardStart = playerSrc.indexOf('class LiveChannelSwitchPreviewCard');
        final cardEnd = playerSrc.indexOf('class ', cardStart + 40);
        final cardSrc = playerSrc.substring(cardStart, cardEnd);
        expect(cardSrc, isNot(contains('lineColor')));
      },
    );

    testWidgets(
      'LiveMiniEpgStrip supports touch vertical swipe, wheel Now/Next toggle, and horizontal scroll',
      (tester) async {
        tester.view.physicalSize = const Size(400, 300);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        final entries = [
          for (var i = 0; i < 6; i++)
            LiveChannelSwitchEntry(
              channel: LiveChannel(
                id: 'ch_$i',
                bandId: '0/video/LiveTuner/DTTB',
                networkId: 1,
                transportStreamId: 1,
                serviceId: 100 + i,
                channelName: 'チャンネル$i',
                programTitle: '番組$i',
              ),
              primaryReg: reg,
            ),
        ];
        final snap = LiveMiniEpgSnapshot(entries: entries);
        var slot = LiveMiniEpgSlot.now;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setState) => MaterialApp(
              home: Scaffold(
                backgroundColor: Colors.black,
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: LiveMiniEpgStrip(
                    snapshot: snap,
                    currentServiceKey: liveServiceKey(entries.first.channel),
                    focusedIndex: 0,
                    slot: slot,
                    now: DateTime.utc(2026, 12, 2, 9, 0),
                    isTvMode: false,
                    onSelectSlot: (next) => setState(() => slot = next),
                    onFocusIndexChanged: (_) {},
                    onSelectChannel: (_) {},
                    onClose: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final stripFinder = find.byKey(const ValueKey('live_mini_epg_strip'));
        final center = tester.getCenter(stripFinder);

        // Swipe up -> 次, swipe down -> 今.
        await tester.drag(stripFinder, const Offset(0, -60));
        await tester.pump();
        expect(slot, LiveMiniEpgSlot.next);

        await tester.drag(stripFinder, const Offset(0, 60));
        await tester.pump();
        expect(slot, LiveMiniEpgSlot.now);

        // Desktop vertical scroll (+dy switches to 次; after cooldown -dy returns to 今).
        await tester.sendEventToBinding(
          PointerScrollEvent(
            timeStamp: const Duration(milliseconds: 100),
            position: center,
            scrollDelta: const Offset(0, 40),
          ),
        );
        await tester.pump();
        expect(slot, LiveMiniEpgSlot.next);

        await tester.sendEventToBinding(
          PointerScrollEvent(
            timeStamp: const Duration(milliseconds: 400),
            position: center,
            scrollDelta: const Offset(0, -40),
          ),
        );
        await tester.pump();
        expect(slot, LiveMiniEpgSlot.now);

        // Horizontal scroll advances ListView offset.
        final listViewFinder = find.byType(ListView);
        final scrollableState = tester.state<ScrollableState>(
          find.descendant(
            of: listViewFinder,
            matching: find.byType(Scrollable),
          ),
        );
        expect(scrollableState.position.pixels, 0.0);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            timeStamp: const Duration(milliseconds: 700),
            position: center,
            scrollDelta: const Offset(80, 0),
          ),
        );
        await tester.pump();
        expect(scrollableState.position.pixels, greaterThan(0.0));
      },
    );

    test('Channel sorting helpers order terrestrial/BS channels by 3-digit channelNumber', () {
      const ch081 = Channel(
        broadcastingType: 2,
        networkId: 10,
        transportStreamId: 10,
        serviceId: 800,
        serviceType: 1,
        channelNumber: 81,
        serviceName: 'CH081',
      );
      const ch011 = Channel(
        broadcastingType: 2,
        networkId: 10,
        transportStreamId: 11,
        serviceId: 100,
        serviceType: 1,
        channelNumber: 11,
        serviceName: 'CH011',
      );
      const ch041 = Channel(
        broadcastingType: 2,
        networkId: 10,
        transportStreamId: 12,
        serviceId: 400,
        serviceType: 1,
        channelNumber: 41,
        serviceName: 'CH041',
      );
      const ch051 = Channel(
        broadcastingType: 2,
        networkId: 10,
        transportStreamId: 13,
        serviceId: 500,
        serviceType: 1,
        channelNumber: 51,
        serviceName: 'CH051',
      );
      final sorted = sortChannelsByNumber([ch081, ch041, ch051, ch011]);
      expect(
        sorted.map((c) => c.channelNumber).toList(),
        [11, 41, 51, 81],
      );

      final liveUnsorted = [
        LiveChannel(
          id: 'ch-81',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 10,
          transportStreamId: 10,
          serviceId: 800,
          channelName: 'CH081',
          programTitle: 'P81',
        ),
        LiveChannel(
          id: 'ch-11',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 10,
          transportStreamId: 11,
          serviceId: 100,
          channelName: 'CH011',
          programTitle: 'P11',
        ),
        LiveChannel(
          id: 'ch-51',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 10,
          transportStreamId: 13,
          serviceId: 500,
          channelName: 'CH051',
          programTitle: 'P51',
        ),
      ];
      final sortedLive = sortLiveChannelsByNumber(liveUnsorted, sorted);
      expect(sortedLive.map((c) => c.channelName).toList(), [
        'CH011',
        'CH051',
        'CH081',
      ]);
    });

    testWidgets(
      'LiveMiniEpgStrip animates vertical programme rollover on time boundary',
      (tester) async {
        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        const ch = LiveChannel(
          id: '0/video/LiveTuner/DTTB/ch?nid=1&tsid=1&svid=101',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 1,
          transportStreamId: 1,
          serviceId: 101,
          channelName: 'NHK総合1',
          programTitle: '前のニュース',
        );
        final snap = LiveMiniEpgSnapshot(
          entries: const [
            LiveChannelSwitchEntry(
              channel: ch,
              primaryReg: reg,
              candidates: [OwnedLiveChannel(reg: reg, channel: ch)],
            ),
          ],
          guideEventsByServiceKey: {
            liveServiceKey(ch): [
              EpgEvent(
                eventId: 1,
                start: DateTime(2026, 12, 2, 22, 0),
                duration: const Duration(minutes: 30),
                title: '前のニュース',
              ),
              EpgEvent(
                eventId: 2,
                start: DateTime(2026, 12, 2, 22, 30),
                duration: const Duration(minutes: 30),
                title: '切り替わり後ドラマ',
              ),
            ],
          },
          channelNumbers: {liveServiceKey(ch): '011'},
        );

        Widget buildStrip(DateTime now) {
          return MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: LiveMiniEpgStrip(
                  snapshot: snap,
                  currentServiceKey: liveServiceKey(ch),
                  focusedIndex: 0,
                  slot: LiveMiniEpgSlot.now,
                  now: now,
                  isTvMode: false,
                  onSelectSlot: (_) {},
                  onFocusIndexChanged: (_) {},
                  onSelectChannel: (_) {},
                  onClose: () {},
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildStrip(DateTime(2026, 12, 2, 22, 29, 59)));
        expect(find.text('前のニュース'), findsOneWidget);
        expect(find.text('切り替わり後ドラマ'), findsNothing);

        await tester.pumpWidget(buildStrip(DateTime(2026, 12, 2, 22, 30, 1)));
        await tester.pump(const Duration(milliseconds: 80));
        // Mid-transition inside AnimatedSwitcher shows incoming & outgoing slides.
        expect(find.byType(SlideTransition), findsWidgets);
        await tester.pumpAndSettle();
        expect(find.text('切り替わり後ドラマ'), findsOneWidget);
      },
    );

    testWidgets(
      'LiveChannelSwitchPreviewCard renders more compactly on narrow touch screens',
      (tester) async {
        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        const ch = LiveChannel(
          id: 'ch-next',
          bandId: '0/video/LiveTuner/DTTB',
          channelName: 'ABS秋田放送1',
          programTitle: 'テスト番組タイトル',
        );
        const entry = LiveChannelSwitchEntry(
          channel: ch,
          primaryReg: reg,
          candidates: [OwnedLiveChannel(reg: reg, channel: ch)],
        );

        Widget buildCard(Size size, UiControlMode mode) {
          return MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: size.width,
                height: size.height,
                child: Stack(
                  children: [
                    LiveChannelSwitchPreviewCard(
                      direction: ChannelSwitchDirection.next,
                      visible: true,
                      uiMode: mode,
                      entry: entry,
                      channelNumber: '041',
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(
          buildCard(const Size(360, 210), UiControlMode.touch),
        );
        await tester.pumpAndSettle();
        final phoneCardSize = tester.getSize(
          find.byKey(const ValueKey('live_channel_preview_next')),
        );
        expect(phoneCardSize.width, lessThanOrEqualTo(210.5));

        await tester.pumpWidget(
          buildCard(const Size(1280, 720), UiControlMode.desktop),
        );
        await tester.pumpAndSettle();
        final desktopCardSize = tester.getSize(
          find.byKey(const ValueKey('live_channel_preview_next')),
        );
        expect(desktopCardSize.width, greaterThanOrEqualTo(260.0));
      },
    );

    testWidgets(
      'asyncSection preserves existing data when reload fails with transient error',
      (tester) async {
        var shouldFail = false;
        final testProvider = FutureProvider<String>(
          (ref) async {
            if (shouldFail) {
              throw NasneError.unreachable(
                'http://192.0.2.1',
                cause: 'timeout',
              );
            }
            return 'cached channel list';
          },
          retry: (_, _) => null,
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    final asyncVal = ref.watch(testProvider);
                    return asyncSection<String>(
                      asyncVal,
                      (data) => Text(data),
                      onRetry: () {},
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('cached channel list'), findsOneWidget);

        shouldFail = true;
        final container = ProviderScope.containerOf(
          tester.element(find.byType(Scaffold)),
        );
        container.invalidate(testProvider);
        try {
          await container.read(testProvider.future);
        } catch (_) {}
        await tester.pump();
        expect(find.text('cached channel list'), findsOneWidget);
        expect(find.text('再試行'), findsNothing);
      },
    );

    testWidgets(
      'LiveMiniEpgStrip next slot opens detail callback instead of channel switch and paints green remaining color',
      (tester) async {
        tester.view.physicalSize = const Size(800, 480);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        final now = DateTime.utc(2026, 12, 2, 13, 15); // 22:15 JST
        final ch0 = LiveChannel(
          id: 'ch_0',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 1,
          transportStreamId: 1,
          serviceId: 101,
          channelName: 'NHK総合1',
          programTitle: '今の番組0',
          programStart: now.subtract(const Duration(minutes: 15)),
          programEnd: now.add(const Duration(minutes: 45)),
        );
        final ch1 = LiveChannel(
          id: 'ch_1',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 1,
          transportStreamId: 2,
          serviceId: 102,
          channelName: '日本テレビ1',
          programTitle: '今の番組1',
          programStart: now.subtract(const Duration(minutes: 15)),
          programEnd: now.add(const Duration(minutes: 45)),
        );
        final nextEvent1 = EpgEvent(
          eventId: 5002,
          start: now.add(const Duration(minutes: 45)),
          duration: const Duration(minutes: 30),
          title: '次の予約対象番組',
        );
        final snap = LiveMiniEpgSnapshot(
          entries: [
            LiveChannelSwitchEntry(channel: ch0, primaryReg: reg),
            LiveChannelSwitchEntry(channel: ch1, primaryReg: reg),
          ],
          guideEventsByServiceKey: {
            liveServiceKey(ch1): [nextEvent1],
          },
          channelNumbers: {
            liveServiceKey(ch0): '011',
            liveServiceKey(ch1): '041',
          },
        );
        LiveChannelSwitchEntry? switched;
        LiveChannelSwitchEntry? detailTarget;
        EpgEvent? detailEvent;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: LiveMiniEpgStrip(
                  snapshot: snap,
                  currentServiceKey: liveServiceKey(ch0),
                  focusedIndex: 0,
                  slot: LiveMiniEpgSlot.next,
                  now: now,
                  isTvMode: false,
                  onSelectSlot: (_) {},
                  onFocusIndexChanged: (_) {},
                  onSelectChannel: (e) => switched = e,
                  onSelectNextProgram: (entry, nextEvent) {
                    detailTarget = entry;
                    detailEvent = nextEvent;
                  },
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('次の予約対象番組'), findsOneWidget);
        final greenBoxes = find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == const Color(0xFF557A2D),
        );
        expect(greenBoxes, findsOneWidget);

        await tester.tap(find.text('次の予約対象番組'));
        await tester.pumpAndSettle();
        expect(switched, isNull);
        expect(detailTarget?.channel.id, 'ch_1');
        expect(detailEvent?.eventId, 5002);
      },
    );

    testWidgets(
      'LiveChannelDetailView shows full scrollable programme description without ellipsis',
      (tester) async {
        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        final now = DateTime.now();
        final ch = LiveChannel(
          id: 'ch_1',
          bandId: '0/video/LiveTuner/DTTB',
          networkId: 1,
          transportStreamId: 1,
          serviceId: 101,
          channelName: 'NHK総合1',
          programTitle: '特集番組テスト',
          programStart: now.subtract(const Duration(minutes: 10)),
          programEnd: now.add(const Duration(minutes: 50)),
        );
        const longTail = '【末尾確認マーカー】最後まで省略されずに表示される。';
        final longBody =
            '1行目の詳細テキスト。\n2行目の詳細テキスト。\n3行目の詳細テキスト。\n4行目の詳細テキスト。\n$longTail';
        final guideEvent = EpgEvent(
          eventId: 901,
          start: now.subtract(const Duration(minutes: 10)),
          duration: const Duration(hours: 1),
          title: '特集番組テスト',
          description: longBody,
        );
        const serviceChannel = Channel(
          broadcastingType: terrestrialBroadcastingType,
          networkId: 1,
          transportStreamId: 1,
          serviceId: 101,
          serviceType: 1,
          channelNumber: 11,
          serviceName: 'NHK総合1',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              epgGuideProvider(reg).overrideWith(
                (ref) async => EpgGuide(
                  broadcastingType: terrestrialBroadcastingType,
                  fetchedAt: now,
                  services: [
                    EpgServiceGuide(
                      channel: serviceChannel,
                      events: [guideEvent],
                    ),
                  ],
                ),
              ),
              channelsProvider(reg).overrideWith((ref) async => [serviceChannel]),
              channelLogosProvider(
                reg,
              ).overrideWith((ref) async => const <int, List<int>>{}),
              schedulesProvider(reg).overrideWith((ref) async => const []),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: LiveChannelDetailView(reg: reg, channel: ch),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final textFinder = find.byWidgetPredicate(
          (w) => w is Text && (w.data?.contains(longTail) ?? false),
        );
        expect(textFinder, findsOneWidget);
        final textWidget = tester.widget<Text>(textFinder);
        expect(textWidget.maxLines, isNull);
      },
    );

    testWidgets(
      'formatLiveSwitchingTimeRange and LiveSwitchingChannelOverlay render torne-style switching info',
      (tester) async {
        final start = DateTime.utc(2026, 12, 2, 8, 48); // 17:48 JST
        final end = DateTime.utc(2026, 12, 2, 9, 30); // 18:30 JST
        expect(
          formatLiveSwitchingTimeRange(start: start, end: end),
          '17:48-18:30 (00時間42分)',
        );
        expect(
          formatLiveSwitchingTimeRange(fallbackTimeRange: '23:45–00:15'),
          '23:45-00:15 (00時間30分)',
        );

        final overlay = LiveSwitchingChannelOverlay(
          key: const ValueKey('live_switching_channel_overlay'),
          meta: LiveSwitchingChannelMeta(
            channelName: 'ＡＫＴ秋田テレビ１',
            channelNumber: '081',
            channelLogoBytes: Uint8List.fromList([1, 2, 3, 4]),
            programTitle: 'Live News あきた[字]',
            timeRangeWithDuration: formatLiveSwitchingTimeRange(
              start: start,
              end: end,
            ),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(backgroundColor: Colors.black, body: overlay),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('live_switching_channel_overlay')),
          findsOneWidget,
        );
        expect(find.byType(ChannelLogoPlate), findsOneWidget);
        expect(find.text('081'), findsOneWidget);
        expect(find.text('ＡＫＴ秋田テレビ１'), findsOneWidget);
        expect(find.text('Live News あきた'), findsOneWidget);
        expect(find.text('17:48-18:30 (00時間42分)'), findsOneWidget);
      },
    );

    test(
      'RefreshIndicator, compact 2-row buttons, and windows_only workflow dispatch are wired',
      () {
        for (final path in const [
          'lib/ui/live_screen.dart',
          'lib/ui/schedules_screen.dart',
          'lib/ui/titles_screen.dart',
          'lib/ui/epg_screen.dart',
        ]) {
          final src = File(path).readAsStringSync();
          expect(src, contains('RefreshIndicator('));
          expect(src, contains('AlwaysScrollableScrollPhysics'));
        }

        final playerSrc = File('lib/ui/player_screen.dart').readAsStringSync();
        expect(playerSrc, contains('_buildCompactTwoColumnButtonGrid'));
        expect(playerSrc, contains('touch_split_compact_button_grid'));
        expect(playerSrc, contains('LiveSwitchingChannelOverlay'));

        final workflowSrc = File(
          '.github/workflows/multiplatform-build.yml',
        ).readAsStringSync();
        expect(workflowSrc, contains('windows_only'));
        expect(
          workflowSrc,
          contains(
            "if: (github.event_name != 'workflow_dispatch' || inputs.targets != 'windows_only') && !contains(github.event.head_commit.message, '[windows-only]')",
          ),
        );
      },
    );

    testWidgets(
      'LiveMiniEpgStrip dynamically switches header band badge when scrolling to BS/CS and keeps strip open on next tap',
      (tester) async {
        tester.view.physicalSize = const Size(360, 320);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const reg = RegisteredNasne(
          host: '192.0.2.1',
          udn: 'uuid:test',
          friendlyName: 'nasne',
          macAddr: '00:11:22:33:44:55',
        );
        final entries = <LiveChannelSwitchEntry>[
          for (var i = 0; i < 2; i++)
            LiveChannelSwitchEntry(
              channel: LiveChannel(
                id: 'ter_$i',
                bandId: '0/video/LiveTuner/DTTB',
                networkId: 1,
                transportStreamId: i + 1,
                serviceId: 101 + i,
                channelName: '地デジ$i',
                programTitle: '地デジ番組$i',
              ),
              primaryReg: reg,
            ),
          for (var i = 0; i < 4; i++)
            LiveChannelSwitchEntry(
              channel: LiveChannel(
                id: 'bs_$i',
                bandId: '0/video/LiveTuner/BS',
                networkId: 4,
                transportStreamId: i + 1,
                serviceId: 201 + i,
                channelName: 'BS局$i',
                programTitle: 'BS番組$i',
              ),
              primaryReg: reg,
            ),
          LiveChannelSwitchEntry(
            channel: LiveChannel(
              id: 'cs_0',
              bandId: '0/video/LiveTuner/CS',
              networkId: 6,
              transportStreamId: 1,
              serviceId: 301,
              channelName: 'CS局0',
              programTitle: 'CS番組0',
            ),
            primaryReg: reg,
          ),
        ];

        expect(
          resolveVisibleMiniEpgBandLabel(
            entries: entries,
            focusedIndex: 0,
            scrollOffset: 0,
            viewportDimension: 340,
            maxScrollExtent: 900,
            itemExtent: 172,
            cardWidth: 164,
            currentLabel: '',
          ),
          '地デジ',
        );
        expect(
          resolveVisibleMiniEpgBandLabel(
            entries: entries,
            focusedIndex: 0,
            scrollOffset: 360,
            viewportDimension: 340,
            maxScrollExtent: 900,
            itemExtent: 172,
            cardWidth: 164,
            currentLabel: '地デジ',
          ),
          'BS',
        );
        expect(
          resolveVisibleMiniEpgBandLabel(
            entries: entries,
            focusedIndex: 0,
            scrollOffset: 900,
            viewportDimension: 340,
            maxScrollExtent: 900,
            itemExtent: 172,
            cardWidth: 164,
            currentLabel: 'BS',
          ),
          'CS',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: LiveMiniEpgStrip(
                  snapshot: LiveMiniEpgSnapshot(entries: entries),
                  currentServiceKey: liveServiceKey(entries.first.channel),
                  focusedIndex: 0,
                  slot: LiveMiniEpgSlot.now,
                  now: DateTime.utc(2026, 12, 2, 13, 0),
                  isTvMode: false,
                  onSelectSlot: (_) {},
                  onFocusIndexChanged: (_) {},
                  onSelectChannel: (_) {},
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('live_mini_epg_band_badge')))
              .data,
          '地デジ',
        );

        final scrollable = find.descendant(
          of: find.byKey(const ValueKey('live_mini_epg_strip')),
          matching: find.byType(Scrollable),
        );
        await tester.drag(scrollable, const Offset(-450, 0));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('live_mini_epg_band_badge')))
              .data,
          'BS',
        );

        final playerSrc = File('lib/ui/player_screen.dart').readAsStringSync();
        final nextFnStart = playerSrc.indexOf('void _selectMiniEpgNextProgram(');
        final nextFnSnippet = playerSrc.substring(nextFnStart, nextFnStart + 320);
        expect(nextFnSnippet, isNot(contains('_closeMiniEpg(')));
      },
    );

    testWidgets(
      'Paused center indicator, auto-PiP & background idle auto-release policies, settings UI, and iOS close release wiring',
      (tester) async {
        expect(
          shouldShowPausedCenterIndicator(
            initialPlaybackStarted: true,
            playingNow: false,
            userPaused: true,
            pausedByBackground: false,
            osdOpen: false,
            detailOpen: false,
            interrupted: false,
            hasError: false,
            switchingChannel: false,
            preBuffering: false,
            osdBufferToppingUp: false,
            inPipMode: false,
            miniEpgOpen: false,
          ),
          isTrue,
        );
        expect(
          shouldShowPausedCenterIndicator(
            initialPlaybackStarted: true,
            playingNow: false,
            userPaused: false,
            pausedByBackground: true,
            osdOpen: false,
            detailOpen: false,
            interrupted: false,
            hasError: false,
            switchingChannel: false,
            preBuffering: false,
            osdBufferToppingUp: false,
            inPipMode: false,
            miniEpgOpen: false,
          ),
          isTrue,
        );
        expect(
          shouldShowPausedCenterIndicator(
            initialPlaybackStarted: true,
            playingNow: false,
            userPaused: true,
            pausedByBackground: true,
            osdOpen: true,
            detailOpen: false,
            interrupted: false,
            hasError: false,
            switchingChannel: false,
            preBuffering: false,
            osdBufferToppingUp: false,
            inPipMode: false,
            miniEpgOpen: false,
          ),
          isFalse,
        );

        final base = DateTime(2026, 12, 3, 1, 0, 0);
        expect(
          shouldAutoReleaseForBackgroundElapsed(
            backgroundPausedAt: base,
            now: base.add(const Duration(minutes: 2, seconds: 59)),
            releaseMinutes: 3,
          ),
          isFalse,
        );
        expect(
          shouldAutoReleaseForBackgroundElapsed(
            backgroundPausedAt: base,
            now: base.add(const Duration(minutes: 3)),
            releaseMinutes: 3,
          ),
          isTrue,
        );
        expect(
          shouldAutoReleaseForBackgroundElapsed(
            backgroundPausedAt: base,
            now: base.add(const Duration(hours: 2)),
            releaseMinutes: 0,
          ),
          isFalse,
        );
        expect(formatBackgroundIdleReleaseLabel(3), '3分で解放');
        expect(formatBackgroundIdleReleaseLabel(0), '自動解放なし');

        var resumed = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PlayerPausedCenterIndicator(
                onResume: () => resumed++,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('一時停止中'), findsOneWidget);
        expect(find.text('タップで再開'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('player_paused_center_indicator')),
        );
        expect(resumed, 1);

        final store = InMemoryKeyValueStore();
        final container = ProviderContainer(
          overrides: [keyValueStoreProvider.overrideWithValue(store)],
        );
        addTearDown(container.dispose);
        expect(container.read(autoPipOnBackgroundProvider), isTrue);
        expect(container.read(backgroundIdleReleaseMinutesProvider), 3);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: SettingsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final autoPipSwitch = find.byKey(
          const ValueKey('settings_auto_pip_switch'),
        );
        await tester.scrollUntilVisible(autoPipSwitch, 300);
        await tester.tap(autoPipSwitch);
        await tester.pumpAndSettle();
        expect(container.read(autoPipOnBackgroundProvider), isFalse);

        final releaseTile = find.byKey(
          const ValueKey('settings_bg_idle_release_tile'),
        );
        await tester.scrollUntilVisible(releaseTile, 200);
        await tester.tap(releaseTile);
        await tester.pumpAndSettle();
        await tester.tap(find.text('5分で解放').last);
        await tester.pumpAndSettle();
        expect(container.read(backgroundIdleReleaseMinutesProvider), 5);

        final playerSrc = File('lib/ui/player_screen.dart').readAsStringSync();
        expect(
          playerSrc,
          contains('_releaseSessionForBackgroundIdle(fromPipClose: true)'),
        );
        final swiftSrc = File('ios/Runner/AppDelegate.swift').readAsStringSync();
        expect(swiftSrc, contains('class LocalNotificationHub'));
        expect(swiftSrc, contains('TMHB_BG_SESSION'));
        expect(swiftSrc, contains('STOP_SESSION'));
      },
    );

    test(
      'iOS PiP background release, notification countdowns, and compact interruption banner are wired',
      () {
        final swiftSrc = File('ios/Runner/AppDelegate.swift').readAsStringSync();
        expect(
          swiftSrc,
          contains('beginBackgroundTask(withName: "IosPipCloseRelease")'),
        );
        expect(swiftSrc, contains('belowSubview: rootView'));
        expect(swiftSrc, contains('inlineVideoFrame'));
        expect(swiftSrc, contains('tmhb_bg_session_step_'));
        expect(swiftSrc, contains('interruptionLevel = .passive'));
        expect(swiftSrc, isNot(contains('standbyFrameTimer')));
        expect(swiftSrc, isNot(contains('rootView.insertSubview(videoView, at: 0)')));

        final playerSrc = File('lib/ui/player_screen.dart').readAsStringSync();
        final suspendStart = playerSrc.indexOf(
          'Future<void> _suspendUpstreamOnStartError()',
        );
        expect(suspendStart, isNonNegative);
        final suspendSlice = playerSrc.substring(
          suspendStart,
          suspendStart + 900,
        );
        final upstreamIdx = suspendSlice.indexOf('suspendUpstream()');
        final stopIdx = suspendSlice.indexOf('.stop()');
        expect(upstreamIdx, isNonNegative);
        expect(stopIdx, greaterThan(upstreamIdx));

        final bannerStart = playerSrc.indexOf(
          'Widget _buildInterruptionBanner()',
        );
        expect(bannerStart, isNonNegative);
        final bannerSlice = playerSrc.substring(bannerStart);
        expect(bannerSlice, contains('LayoutBuilder'));
        expect(bannerSlice, contains('if (!releasedIdle &&'));

        expect(playerSrc, contains('buildBackgroundCountdownNotificationPayload'));
        expect(playerSrc, isNot(contains('_onIosAutoPipWillStart')));
      },
    );

    test(
      'PipController awaits async native onPipClosedInBackground callback',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const channel = MethodChannel('com.markun.tmhb/pip');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        final controller = PipController(
          channel: channel,
          isSupportedOverride: true,
          hasPlatformImplementationOverride: true,
        );

        var closedInBgCompleted = false;
        controller.setNativeCommandHandler(
          onClosedInBackground: () async {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            closedInBgCompleted = true;
          },
        );
        addTearDown(() => controller.setNativeCommandHandler());

        const codec = StandardMethodCodec();
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(const MethodCall('onPipClosedInBackground')),
          (_) {},
        );
        expect(closedInBgCompleted, isTrue);
      },
    );

    test(
      'buildBackgroundCountdownNotificationPayload computes release time and 1-min steps',
      () {
        final pausedAt = DateTime(2026, 12, 3, 11, 22);
        final payload = buildBackgroundCountdownNotificationPayload(
          baseTitle: 'TV 視聴を一時停止中（nasne 接続維持）',
          summary: 'NHKEテレ1：趣味どきっ！',
          pausedAt: pausedAt,
          releaseMinutes: 3,
        );
        expect(payload.initialBody, contains('11:25 に自動解放'));
        expect(payload.initialBody, contains('あと 3 分'));
        expect(payload.countdownUpdates, hasLength(2));
        expect(payload.countdownUpdates[0]['delaySeconds'], 60);
        expect(payload.countdownUpdates[0]['title'], contains('あと 2 分'));
        expect(payload.countdownUpdates[1]['delaySeconds'], 120);
        expect(payload.countdownUpdates[1]['title'], contains('あと 1 分'));
        expect(payload.releasedTitle, 'nasne との接続を自動解放しました');

        final noRelease = buildBackgroundCountdownNotificationPayload(
          baseTitle: 'TV 視聴を一時停止中（nasne 接続維持）',
          summary: 'NHKEテレ1：趣味どきっ！',
          pausedAt: pausedAt,
          releaseMinutes: 0,
        );
        expect(noRelease.countdownUpdates, isEmpty);
        expect(noRelease.initialBody, contains('通知から終了で nasne 解放'));
      },
    );

    testWidgets(
      'EpgEventDetailDialog offers direct 予約を削除 alongside 予約を編集',
      (tester) async {
        var deleteTapped = false;
        var editTapped = false;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: EpgEventDetailDialog(
                event: EpgEvent(
                  eventId: 10,
                  start: DateTime(2026, 12, 3, 21, 0),
                  duration: const Duration(minutes: 30),
                  title: 'テスト番組',
                ),
                channelName: 'NHK総合1',
                onDeleteReservation: () => deleteTapped = true,
                onEditSchedule: () => editTapped = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('予約を削除'), findsOneWidget);
        expect(find.text('予約を編集'), findsOneWidget);

        await tester.tap(find.text('予約を削除'));
        expect(deleteTapped, isTrue);
        await tester.tap(find.text('予約を編集'));
        expect(editTapped, isTrue);
      },
    );

    test('playerErrorIsFatal treats Could not open codec as non-fatal once playing', () {
      expect(
        playerErrorIsFatal(
          'Could not open codec.',
          live: true,
          alreadyPlaying: false,
        ),
        isTrue,
      );
      expect(
        playerErrorIsFatal(
          'Could not open codec.',
          live: true,
          alreadyPlaying: true,
        ),
        isFalse,
      );
      expect(
        playerErrorIsFatal(
          'Could not open codec.',
          live: false,
          alreadyPlaying: true,
        ),
        isFalse,
      );
    });

    test('nasneHomeUrl and ExternalBrowserOpener route to desktop or mobile browser', () async {
      expect(
        nasneHomeUrl('192.168.1.50'),
        'http://192.168.1.50:64210/nasne_home/index.html',
      );
      final winCmd = browserCommandFor(
        isWindows: true,
        isMacOS: false,
        isLinux: false,
        url: 'http://192.168.1.50:64210/nasne_home/index.html',
      );
      expect(winCmd?.executable, 'cmd');
      expect(winCmd?.arguments, ['/c', 'start', '', 'http://192.168.1.50:64210/nasne_home/index.html']);

      String? openedMobileUrl;
      final opener = ExternalBrowserOpener(
        isWindows: false,
        isMacOS: false,
        isLinux: false,
        isAndroid: true,
        isIOS: false,
        platformOpen: (url) async {
          openedMobileUrl = url;
          return true;
        },
      );
      expect(await opener.open(nasneHomeUrl('192.168.1.50')), isTrue);
      expect(openedMobileUrl, 'http://192.168.1.50:64210/nasne_home/index.html');
    });

    test('DebugLogDownloadsExporter handles noLogs, unsupported, and exported states', () async {
      final tmp = Directory.systemTemp.createTempSync('tmhb_log_export_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final emptyExporter = DebugLogDownloadsExporter(
        storeDirectory: tmp,
        supported: true,
      );
      final emptyRes = await emptyExporter.export();
      expect(emptyRes.outcome, DebugLogExportOutcome.noLogs);

      final logDir = Directory('${tmp.path}/debug_logs')..createSync();
      File('${logDir.path}/tmhb.log').writeAsStringSync('line1\n');

      final unsupportedExporter = DebugLogDownloadsExporter(
        storeDirectory: tmp,
        supported: false,
      );
      expect(
        (await unsupportedExporter.export()).outcome,
        DebugLogExportOutcome.unsupported,
      );

      List<LogExportFile>? exportedFiles;
      final exporter = DebugLogDownloadsExporter(
        storeDirectory: tmp,
        supported: true,
        now: () => DateTime(2026, 12, 3, 11, 50, 5, 42),
        platformExport: (files) async {
          exportedFiles = files;
          return 'Download/tmhb-log';
        },
      );
      final okRes = await exporter.export();
      expect(okRes.outcome, DebugLogExportOutcome.exported);
      expect(okRes.fileCount, 1);
      expect(okRes.directoryPath, 'Download/tmhb-log');
      expect(exportedFiles!.single.name, '20261203-115005-042_tmhb.log');
    });
  });
}
