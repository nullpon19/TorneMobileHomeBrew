/// Tests for the Home 3D Easter egg assistant ("ナスカ"):
/// - 5 rapid Home taps toggle & persist across restarts (all platforms)
/// - Slow taps (> 2.5s) do not trigger activation
/// - TV mode stays focus-excluded and keeps focus on Home NavigationRail on reselect
/// - Non-TV Office balloon auto-types & locks "お前を消す方法",
///   Options shows only "さようなら", Search/さようなら triggers exit -> hidden
/// - Scroll near bottom lifts the character smoothly
/// - Nasuka3dPainter & "ナス" comment generator cover all states without error
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/firetv_helper.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/app/ui_control_mode.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/app_shell.dart';
import 'package:tmhb/ui/home_assistant_3d.dart';
import 'package:tmhb/ui/home_assistant_overlay.dart';
import 'package:tmhb/ui/nasuka_pip_frame.dart';
import 'package:tmhb/ui/player_screen.dart';

const RegisteredNasne _testReg = RegisteredNasne(
  host: '192.0.2.10',
  udn: 'uuid:nasuka-test',
  friendlyName: 'テストnasne',
  macAddr: '00:11:22:33:44:55',
);

List<Override> _homeOverrides(
  KeyValueStore kv, {
  UiControlMode uiMode = UiControlMode.touch,
  bool tvMode = false,
}) => [
  registrationStoreProvider.overrideWithValue(
    InMemoryRegistrationStore(const [_testReg]),
  ),
  keyValueStoreProvider.overrideWithValue(kv),
  selectedHostProvider.overrideWith(() => _FixedHostNotifier(_testReg.host)),
  fireTvHelperProvider.overrideWithValue(
    FireTvHelper(isAndroidOverride: false, isTvOverride: tvMode),
  ),
  defaultTargetUiControlModeProvider.overrideWithValue(uiMode),
  deviceInfoProvider(_testReg).overrideWith(
    (ref) async => const DeviceInfo(
      name: 'テストnasne',
      softwareVersion: '0260',
    ),
  ),
  hddDetailsProvider(_testReg).overrideWith((ref) async => const []),
  liveStatusProvider(_testReg).overrideWith(
    (ref) async => const LiveStatus(sections: {}, raw: {}),
  ),
  recNgProvider(_testReg).overrideWith((ref) async => const []),
  networkInfoProvider(_testReg).overrideWith(
    (ref) async => const NetworkInfo(
      macAddr: '00:11:22:33:44:55',
      ipv4Addr: '192.0.2.10',
    ),
  ),
  bcasInfoProvider(_testReg).overrideWith(
    (ref) async => const BcasInfo(status: 'OK'),
  ),
];

void main() {
  group('HomeAssistantNotifier persistence & rapid-tap toggle', () {
    test('defaults to hidden and restores enabled state from storage', () async {
      final kv = InMemoryKeyValueStore();
      final emptyContainer = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(emptyContainer.dispose);
      expect(
        emptyContainer.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        emptyContainer.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );

      await kv.write(HomeAssistantNotifier.storageKey, 'true');
      final restoredContainer = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(restoredContainer.dispose);
      expect(
        restoredContainer.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        restoredContainer.read(homeAssistantProvider).stage,
        HomeAssistantStage.entering,
      );
      expect(restoredContainer.read(homeAssistantProvider).enabled, isTrue);
    });

    testWidgets('5 rapid taps on Home toggles Nasuka and slow taps do not', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final kv = InMemoryKeyValueStore();
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: _homeOverrides(kv, uiMode: UiControlMode.touch),
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(home: AppShell());
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final homeTabFinder = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('ホーム'),
      );

      // 4 taps + > 2.5s pause resets window and stays hidden.
      for (var i = 0; i < 4; i++) {
        await tester.tap(homeTabFinder);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.tap(homeTabFinder);
      await tester.pump();
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );

      // 4 more rapid taps within 2.5s reaches 5 total -> activates Nasuka.
      for (var i = 0; i < 4; i++) {
        await tester.tap(homeTabFinder);
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.entering,
      );
      expect(await kv.read(HomeAssistantNotifier.storageKey), 'true');
      expect(find.byKey(const ValueKey('nasukaCharacterTapTarget')), findsOneWidget);

      // Advance through entry animation to idle (0.5s steps because ticker clamps dt <= 1s).
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.idle,
      );

      // 5 more rapid taps dismisses Nasuka with exit animation -> hidden.
      for (var i = 0; i < 5; i++) {
        await tester.tap(homeTabFinder);
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.exiting,
      );
      expect(await kv.read(HomeAssistantNotifier.storageKey), 'false');

      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );
    });
  });

  group('TV mode focus isolation', () {
    testWidgets('TV mode allows 5-tap toggle while keeping rail focus and excluding character focus', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final kv = InMemoryKeyValueStore();
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: _homeOverrides(
            kv,
            uiMode: UiControlMode.tv,
            tvMode: true,
          ),
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(home: AppShell());
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final homeRailFinder = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('ホーム'),
      );

      // 5 rapid taps on Home in NavigationRail keeps focus on rail & spawns Nasuka.
      for (var i = 0; i < 5; i++) {
        await tester.tap(homeRailFinder);
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.entering,
      );
      // In TV mode, tap target is NOT interactive and focus stays in NavigationRail.
      expect(find.byKey(const ValueKey('nasukaCharacterTapTarget')), findsNothing);
      final focusCtx = FocusManager.instance.primaryFocus?.context;
      expect(focusCtx, isNotNull);
      expect(
        find.ancestor(
          of: find.byWidget(focusCtx!.widget),
          matching: find.byType(NavigationRail),
        ),
        findsOneWidget,
      );

      // Advance past entry + entry speech hide timer cleanly.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 600));
      }
    });

    testWidgets(
      'TV mode 5-tap dismissal auto-plays Office balloon -> お前を消す方法 -> Search -> exiting -> hidden without stealing focus',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final kv = InMemoryKeyValueStore();
        late ProviderContainer container;
        await tester.pumpWidget(
          ProviderScope(
            overrides: _homeOverrides(
              kv,
              uiMode: UiControlMode.tv,
              tvMode: true,
            ),
            child: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return const MaterialApp(home: AppShell());
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final homeRailFinder = find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('ホーム'),
        );

        void expectFocusOnRail() {
          final focusCtx = FocusManager.instance.primaryFocus?.context;
          expect(focusCtx, isNotNull);
          expect(
            find.ancestor(
              of: find.byWidget(focusCtx!.widget),
              matching: find.byType(NavigationRail),
            ),
            findsOneWidget,
          );
        }

        // Spawn Nasuka and advance to idle.
        for (var i = 0; i < 5; i++) {
          await tester.tap(homeRailFinder);
          await tester.pump(const Duration(milliseconds: 80));
        }
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
        expect(
          container.read(homeAssistantProvider).stage,
          HomeAssistantStage.idle,
        );

        // 5 rapid taps in TV mode starts dismissingAuto choreography.
        for (var i = 0; i < 5; i++) {
          await tester.tap(homeRailFinder);
          await tester.pump(const Duration(milliseconds: 80));
        }
        expect(
          container.read(homeAssistantProvider).stage,
          HomeAssistantStage.dismissingAuto,
        );
        expect(await kv.read(HomeAssistantNotifier.storageKey), 'false');
        expect(find.text('何について調べますか？'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expectFocusOnRail();

        // Advance through auto-delay (350ms) + 7 chars * 130ms (~1260ms).
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }
        final inputText = tester.widget<Text>(
          find.byKey(const ValueKey('nasukaAutoDismissInputText')),
        );
        expect(inputText.data, startsWith(nasukaDismissQuery));
        expectFocusOnRail();

        // Advance past auto search press (~1940ms total, before ~2360ms submit).
        await tester.pump(const Duration(milliseconds: 550));
        final searchContainer = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(const ValueKey('nasukaOfficeSearchButton')),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          (searchContainer.decoration! as BoxDecoration).color,
          const Color(0xFFDDDCD0),
        );

        // Advance past submit -> transitions to exiting with bubble ring & sad eyes.
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.text('何について調べますか？'), findsNothing);
        expect(
          container.read(homeAssistantProvider).stage,
          HomeAssistantStage.exiting,
        );
        expectFocusOnRail();

        // Finish exit animation -> hidden.
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
        expect(
          container.read(homeAssistantProvider).stage,
          HomeAssistantStage.hidden,
        );
        expectFocusOnRail();
      },
    );
  });

  group('Non-TV Office balloon & dismissal', () {
    testWidgets('tap opens Office balloon, locks text to お前を消す方法, Options->さようなら & Search dismiss', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final kv = InMemoryKeyValueStore()..write(HomeAssistantNotifier.storageKey, 'true');
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: _homeOverrides(kv, uiMode: UiControlMode.touch),
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(home: AppShell());
            },
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.idle,
      );

      // Short tap triggers immediate playful speech & action (does not open Office dialog).
      await tester.tap(find.byKey(const ValueKey('nasukaCharacterTapTarget')));
      await tester.pump();
      expect(find.text('何について調べますか？'), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));

      // Long press opens the classic Office "お前を消す方法" dialog.
      await tester.longPress(
        find.byKey(const ValueKey('nasukaCharacterTapTarget')),
      );
      await tester.pump();

      expect(find.text('何について調べますか？'), findsOneWidget);
      // Let typewriter finish "お前を消す方法" (7 chars * 75ms).
      await tester.pump(const Duration(milliseconds: 700));
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('nasukaOfficeInput')),
      );
      expect(field.controller?.text, nasukaDismissQuery);

      // Attempt to overwrite input -> locked formatter keeps "お前を消す方法".
      await tester.enterText(
        find.byKey(const ValueKey('nasukaOfficeInput')),
        '別の検索ワード',
      );
      await tester.pump();
      expect(field.controller?.text, nasukaDismissQuery);

      // Options button shows only "さようなら".
      await tester.tap(find.byKey(const ValueKey('nasukaOfficeOptionsButton')));
      await tester.pump();
      expect(find.text('さようなら'), findsOneWidget);

      // Tapping "さようなら" triggers wistful exit -> hidden & persisted false.
      await tester.tap(find.byKey(const ValueKey('nasukaOfficeSayonaraItem')));
      await tester.pump();
      expect(find.text('何について調べますか？'), findsNothing);
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.exiting,
      );
      expect(await kv.read(HomeAssistantNotifier.storageKey), 'false');

      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );

      // Re-activate via notifier and test Search(S) button dismissal path.
      await container.read(homeAssistantProvider.notifier).activate();
      await tester.pump();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.longPress(
        find.byKey(const ValueKey('nasukaCharacterTapTarget')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));

      await tester.tap(find.byKey(const ValueKey('nasukaOfficeSearchButton')));
      await tester.pump();
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.exiting,
      );
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(
        container.read(homeAssistantProvider).stage,
        HomeAssistantStage.hidden,
      );
    });
  });

  group('Bottom avoidance, 3D painter, and ナス comments', () {
    testWidgets('shifts upward when avoidBottomListenable switches to true', (
      tester,
    ) async {
      final avoidBottom = ValueNotifier<bool>(false);
      addTearDown(avoidBottom.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            homeAssistantProvider.overrideWith(
              () => _FixedAssistantNotifier(
                const HomeAssistantState(
                  enabled: true,
                  stage: HomeAssistantStage.idle,
                  triggerSeq: 1,
                ),
              ),
            ),
            defaultTargetUiControlModeProvider.overrideWithValue(
              UiControlMode.touch,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  HomeAssistantOverlay(
                    reg: _testReg,
                    avoidBottomListenable: avoidBottom,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      AnimatedPositioned posWidget() => tester.widget<AnimatedPositioned>(
        find.byKey(const ValueKey('nasukaOverlayPosition')),
      );
      expect(posWidget().bottom, 12);

      avoidBottom.value = true;
      await tester.pump();
      expect(posWidget().bottom, 124);
    });

    test('Nasuka3dPainter paints all lifecycle stages & actions without error', () {
      final poses = <Nasuka3dPose>[
        const Nasuka3dPose(
          stage: HomeAssistantStage.entering,
          stageProgress: 0.25,
          idleTime: 0.5,
          action: NasukaAction.float,
          actionProgress: 0.0,
        ),
        const Nasuka3dPose(
          stage: HomeAssistantStage.entering,
          stageProgress: 0.55,
          idleTime: 1.0,
          action: NasukaAction.float,
          actionProgress: 0.0,
        ),
        for (final action in NasukaAction.values)
          Nasuka3dPose(
            stage: HomeAssistantStage.idle,
            stageProgress: 0.0,
            idleTime: 2.3,
            action: action,
            actionProgress: 0.5,
            speaking: true,
          ),
        const Nasuka3dPose(
          stage: HomeAssistantStage.dismissingAuto,
          stageProgress: 0.0,
          idleTime: 2.5,
          action: NasukaAction.float,
          actionProgress: 0.0,
          sad: false,
        ),
        const Nasuka3dPose(
          stage: HomeAssistantStage.dismissingAuto,
          stageProgress: 0.0,
          idleTime: 2.8,
          action: NasukaAction.float,
          actionProgress: 0.0,
          sad: true,
        ),
        const Nasuka3dPose(
          stage: HomeAssistantStage.exiting,
          stageProgress: 0.45,
          idleTime: 3.1,
          action: NasukaAction.float,
          actionProgress: 0.0,
          sad: true,
        ),
        const Nasuka3dPose(
          stage: HomeAssistantStage.exiting,
          stageProgress: 0.85,
          idleTime: 4.0,
          action: NasukaAction.float,
          actionProgress: 0.0,
          sad: true,
        ),
      ];

      for (final pose in poses) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        Nasuka3dPainter(pose: pose).paint(canvas, const Size(128, 112));
        recorder.endRecording().dispose();
      }
    });

    test('buildNasukaComment includes live/HDD/RecNg lines in ナス tone', () {
      const hddEntry = HddEntry(
        id: 0,
        internal: true,
        mounted: true,
        registered: true,
      );
      const lowHdd = [
        HddDetail(
          hddEntry,
          HddInfo(
            id: 0,
            internal: true,
            format: 'xfs',
            name: 'hdd0',
            usedBytes: 900,
            freeBytes: 100,
            totalBytes: 1000,
          ),
        ),
      ];
      final lowComment = buildNasukaComment(
        now: DateTime(2026, 11, 27, 9),
        hdds: lowHdd,
        seed: 0,
      );
      expect(lowComment, contains('ナス'));
      expect(lowComment, isNot(contains('ゲス')));
      expect(lowComment, contains('ピンチ'));

      final ngComment = buildNasukaComment(
        now: DateTime(2026, 11, 27, 9),
        recNg: [
          RecNgItem(
            id: 'ng1',
            title: '失敗番組',
            startTime: DateTime.utc(2026, 11, 27),
            raw: const {},
          ),
        ],
        reg: _testReg,
        seed: 0,
      );
      expect(ngComment, contains('録画失敗が 1 件'));
      expect(ngComment, contains('ナス'));
      expect(ngComment, isNot(contains('ゲス')));

      final samples = <String>{
        for (var i = 0; i < 60; i++)
          buildNasukaComment(now: DateTime(2026, 11, 27, 19), seed: i),
      };
      expect(samples.length, greaterThanOrEqualTo(30));
      for (final s in samples) {
        expect(s, contains('ナス'));
        expect(s, isNot(contains('ゲス')));
      }
    });

    test('buildNasukaLoadingComment produces ナス lines for buffering & chase', () {
      final chaseSamples = <String>{
        for (var i = 0; i < 30; i++)
          buildNasukaLoadingComment(
            isBuffering: true,
            isChasePlayback: true,
            seed: i,
          ),
      };
      expect(chaseSamples.length, greaterThanOrEqualTo(15));
      expect(chaseSamples.any((s) => s.contains('録画タイムシフト')), isTrue);
      for (final s in chaseSamples) {
        expect(s, contains('ナス'));
        expect(s, isNot(contains('ゲス')));
      }
    });

    testWidgets('NasukaLoadingCompanion reveals after delay and disposes cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: NasukaLoadingCompanion(
                isBuffering: true,
                isChasePlayback: true,
                delay: Duration(seconds: 2),
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('ナス'), findsNothing);

      await tester.pump(const Duration(milliseconds: 1900));
      expect(find.textContaining('ナス'), findsNothing);

      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('ナス'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    test('resolveSeekProgressBarColor uses chase badge color in chase mode', () {
      expect(
        resolveSeekProgressBarColor(isChasePlayback: true),
        chasePlaybackAccentColor,
      );
      expect(
        resolveSeekProgressBarColor(isChasePlayback: false),
        Colors.lightBlueAccent,
      );
    });

    test('Nasuka3dPainter paints all 30 actions (props & costumes) without error', () {
      expect(NasukaAction.values.length, greaterThanOrEqualTo(30));
      for (final action in NasukaAction.values) {
        for (final p in const [0.0, 0.35, 0.65, 0.92]) {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          Nasuka3dPainter(
            pose: Nasuka3dPose(
              stage: HomeAssistantStage.idle,
              stageProgress: 1.0,
              idleTime: 2.0,
              action: action,
              actionProgress: p,
              speaking: true,
            ),
          ).paint(canvas, const Size(128, 112));
          recorder.endRecording().dispose();
        }
      }
    });

    test('buildNasukaEntryGreeting, EPG cross-recommendation & blue highlight spans work', () {
      final now = DateTime(2026, 12, 26, 19, 0);
      final greetings = <String>{
        for (var i = 0; i < 40; i++)
          buildNasukaEntryGreeting(now: now, seed: i),
      };
      expect(greetings.length, greaterThanOrEqualTo(12));
      for (final g in greetings) {
        expect(g, contains('ナス'));
        expect(g, isNot(contains('ゲス')));
      }

      // Cross-recommendation combining a recorded anime title & cached EPG guide
      final recTitles = [
        const RecordedTitle(
          id: 't1',
          title: 'わくわくアニメ第1話',
          genre: 'アニメ',
          newFlag: true,
        ),
      ];
      final guide = EpgGuide(
        broadcastingType: 2,
        services: [
          EpgServiceGuide(
            channel: const Channel(
              broadcastingType: 2,
              networkId: 32736,
              transportStreamId: 32736,
              serviceId: 1024,
              serviceType: 1,
              serviceName: 'テスト局',
              channelNumber: 11,
            ),
            events: [
              EpgEvent(
                eventId: 100,
                start: now.add(const Duration(hours: 2)),
                duration: const Duration(minutes: 30),
                title: 'おすすめ新作アニメSP',
                genreLevel1: 0x7,
              ),
            ],
          ),
        ],
      );
      final crossLines = <String>{
        for (var i = 0; i < 120; i++)
          buildNasukaComment(
            now: now,
            titles: recTitles,
            epgGuides: [guide],
            seed: i,
          ),
      };
      expect(
        crossLines.any(
          (l) => l.contains('わくわくアニメ第1話') && l.contains('おすすめ新作アニメSP'),
        ),
        isTrue,
      );
      expect(crossLines.length, greaterThanOrEqualTo(60));

      // Blue highlight spans including mid-typewriter partial quote
      const sample = '予約の「テスト番組」もおすすめナス！';
      const base = TextStyle(color: Color(0xFF111111), fontSize: 12.5);
      final fullSpans = buildNasukaSpeechSpans(
        sample,
        visibleChars: sample.runes.length,
        baseStyle: base,
      );
      expect(
        fullSpans.any(
          (s) =>
              s is TextSpan &&
              s.text == '「テスト番組」' &&
              s.style?.color == nasukaProgramHighlightColor,
        ),
        isTrue,
      );
      final partialSpans = buildNasukaSpeechSpans(
        sample,
        visibleChars: 6, // '予約の「テス'
        baseStyle: base,
      );
      expect(
        partialSpans.any(
          (s) =>
              s is TextSpan &&
              s.text == '「テス' &&
              s.style?.color == nasukaProgramHighlightColor,
        ),
        isTrue,
      );

      // Speech-to-costume linkage
      final rng = math.Random(1);
      expect(pickNasukaActionForSpeech('真実はいつもひとつナス！', rng), NasukaAction.detective);
      expect(pickNasukaActionForSpeech('四次元ポケットで未来へ行くナス！', rng), NasukaAction.robotCat);
      expect(pickNasukaActionForSpeech('コック帽でグルメ番組ナス！', rng), NasukaAction.chefHat);
      expect(pickNasukaActionForSpeech('真っ赤なマントで守るナス！', rng), NasukaAction.heroCape);
      expect(pickNasukaActionForSpeech('黄金の王冠ナス！', rng), NasukaAction.royalCrown);
      expect(pickNasukaActionForSpeech('手裏剣シュパッとニンジャナス！', rng), NasukaAction.ninja);
    });

    test('buildNasukaComment generates cute schedule & recorded-title quips', () {
      final now = DateTime(2026, 12, 1, 18, 0);
      final schedules = [
        RecordSchedule(
          id: 's1',
          start: now.add(const Duration(minutes: 45)),
          durationSeconds: 1800,
          conditionId: '1',
          channel: const ScheduleChannel(
            broadcastingType: 2,
            channelType: 0,
            serviceId: 1024,
          ),
          desiredQualityMode: 0,
          desiredMatchingId: '0',
          reservationCreatorId: 'user',
          priorityFlag: 0,
          recordDestinationId: '0',
          title: '[新]わくわくアニメ特番',
        ),
      ];
      final titles = [
        RecordedTitle(
          id: 't1',
          title: 'グルメ旅スペシャル',
          newFlag: true,
          protectFlag: true,
          resumePointSeconds: 300,
        ),
      ];
      final lines = <String>{
        for (var i = 0; i < 80; i++)
          buildNasukaComment(
            now: now,
            schedules: schedules,
            titles: titles,
            seed: i,
          ),
      };
      expect(lines.any((l) => l.contains('わくわくアニメ特番')), isTrue);
      expect(lines.any((l) => l.contains('グルメ旅スペシャル')), isTrue);
      expect(lines.any((l) => l.contains('録画予約が 1 件')), isTrue);
      expect(lines.any((l) => l.contains('未視聴が 1 本')), isTrue);
      for (final l in lines) {
        expect(l, contains('ナス'));
        expect(l, isNot(contains('ゲス')));
      }
    });

    testWidgets('NasukaPipFrame selects both variants and renders cleanly', (
      tester,
    ) async {
      final variants = <String>{
        for (var i = 0; i < 30; i++)
          '${NasukaPipFrameVariant.fromSeed(i).backgroundAsset}|'
              '${NasukaPipFrameVariant.fromSeed(i).trioAsset}|'
              '${NasukaPipFrameVariant.fromSeed(i).startWithWink}',
      };
      expect(variants.length, greaterThanOrEqualTo(4));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 180,
              child: NasukaPipFrame(
                seed: 42,
                videoChild: ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(NasukaPipFrame), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    test('resolveNasukaRemoteShortcut & buildNasukaShowcaseComment cover all remote keys and costumes', () {
      KeyDownEvent down(LogicalKeyboardKey key) => KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyA,
        logicalKey: key,
        timeStamp: Duration.zero,
      );
      KeyRepeatEvent repeat(LogicalKeyboardKey key) => KeyRepeatEvent(
        physicalKey: PhysicalKeyboardKey.keyA,
        logicalKey: key,
        timeStamp: Duration.zero,
      );

      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.mediaPlayPause),
          isEditingText: false,
        ),
        NasukaRemoteShortcutAction.speakNext,
      );
      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.mediaPlay),
          isEditingText: false,
        ),
        NasukaRemoteShortcutAction.speakNext,
      );
      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.colorF3Blue),
          isEditingText: false,
        ),
        NasukaRemoteShortcutAction.speakNext,
      );
      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.keyN),
          isEditingText: false,
        ),
        NasukaRemoteShortcutAction.speakNext,
      );
      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.keyN),
          isEditingText: true,
        ),
        isNull,
      );
      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.mediaFastForward),
          isEditingText: false,
        ),
        NasukaRemoteShortcutAction.cycleShowcase,
      );
      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.colorF2Yellow),
          isEditingText: false,
        ),
        NasukaRemoteShortcutAction.cycleShowcase,
      );
      expect(
        resolveNasukaRemoteShortcut(
          down(LogicalKeyboardKey.mediaRewind),
          isEditingText: false,
        ),
        NasukaRemoteShortcutAction.replayLast,
      );
      expect(
        resolveNasukaRemoteShortcut(
          repeat(LogicalKeyboardKey.mediaPlayPause),
          isEditingText: false,
        ),
        isNull,
      );

      expect(nasukaShowcaseActions.length, 15);
      for (final action in nasukaShowcaseActions) {
        for (var s = 0; s < 4; s++) {
          final line = buildNasukaShowcaseComment(action, seed: s);
          expect(line, contains('ナス'));
          expect(line, isNot(contains('ゲス')));
        }
      }
    });

    testWidgets(
      'TV remote mediaPlayPause/FastForward/Rewind trigger Nasuka on Home without stealing focus and stay silent off-Home',
      (tester) async {
        final focusNode = FocusNode(debugLabel: 'tv_home_button');
        addTearDown(focusNode.dispose);
        final avoidBottom = ValueNotifier<bool>(false);
        addTearDown(avoidBottom.dispose);

        final container = ProviderContainer(
          overrides: [
            uiControlModeProvider.overrideWithValue(UiControlMode.tv),
            homeAssistantProvider.overrideWith(
              () => _FixedAssistantNotifier(
                const HomeAssistantState(
                  enabled: true,
                  stage: HomeAssistantStage.idle,
                  triggerSeq: 1,
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: Stack(
                  children: [
                    Center(
                      child: ElevatedButton(
                        focusNode: focusNode,
                        onPressed: () {},
                        child: const Text('ホーム操作ボタン'),
                      ),
                    ),
                    HomeAssistantOverlay(
                      reg: _testReg,
                      avoidBottomListenable: avoidBottom,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        focusNode.requestFocus();
        await tester.pump();
        expect(focusNode.hasFocus, isTrue);

        String currentBubbleText() {
          final rich = tester.widget<RichText>(
            find.descendant(
              of: find.byType(HomeAssistantOverlay),
              matching: find.byType(RichText),
            ),
          );
          return rich.text.toPlainText();
        }

        // 1) Play/Pause -> speaks immediately without moving TV focus.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 3500));
        expect(focusNode.hasFocus, isTrue);
        final firstLine = currentBubbleText();
        expect(firstLine, contains('ナス'));

        // 2) Fast-Forward -> cycles costume/prop showcase & speaks a showcase line.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaFastForward);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaFastForward);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 3500));
        expect(focusNode.hasFocus, isTrue);
        final showcaseLine = currentBubbleText();
        expect(showcaseLine, contains('ナス'));
        expect(showcaseLine, isNot(equals(firstLine)));

        // 3) Rewind -> replays the last spoken line cleanly from the start.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaRewind);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaRewind);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 3500));
        expect(focusNode.hasFocus, isTrue);
        expect(currentBubbleText(), equals(showcaseLine));

        // 4) When switched away from Home tab, Play/Pause must NOT trigger Nasuka.
        container.read(tabIndexProvider.notifier).select(AppTabs.epg);
        await tester.pump();
        await tester.pump(const Duration(seconds: 9));
        expect(
          find.descendant(
            of: find.byType(HomeAssistantOverlay),
            matching: find.byType(RichText),
          ),
          findsNothing,
        );
        await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(
          find.descendant(
            of: find.byType(HomeAssistantOverlay),
            matching: find.byType(RichText),
          ),
          findsNothing,
        );

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}

class _FixedHostNotifier extends SelectedHostNotifier {
  _FixedHostNotifier(this._host);
  final String _host;

  @override
  String? build() => _host;
}

class _FixedAssistantNotifier extends HomeAssistantNotifier {
  _FixedAssistantNotifier(this._fixed);
  final HomeAssistantState _fixed;

  @override
  HomeAssistantState build() => _fixed;
}
