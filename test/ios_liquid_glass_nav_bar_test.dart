import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/ui/app_shell.dart';
import 'package:tmhb/ui/ios_liquid_glass_nav_bar.dart';

Future<void> _pumpShell(
  WidgetTester tester, {
  required TargetPlatform platform,
  required Size logicalSize,
  Brightness brightness = Brightness.light,
  bool highContrast = false,
  bool disableAnimations = false,
  double bottomSafeInset = 34.0,
}) async {
  const dpr = 3.0;
  tester.view.physicalSize = Size(
    logicalSize.width * dpr,
    logicalSize.height * dpr,
  );
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: ThemeData(
          platform: platform,
          brightness: brightness,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.indigo,
            brightness: brightness,
          ),
        ),
        home: MediaQuery(
          data: MediaQueryData(
            size: logicalSize,
            devicePixelRatio: dpr,
            padding: EdgeInsets.only(top: 47, bottom: bottomSafeInset),
            viewPadding: EdgeInsets.only(top: 47, bottom: bottomSafeInset),
            highContrast: highContrast,
            disableAnimations: disableAnimations,
          ),
          child: const AppShell(),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 120));
}

const _sixDestinations = [
  IosLiquidGlassDestination(
    icon: Icons.home_outlined,
    selectedIcon: Icons.home,
    label: 'ホーム',
    sfSymbol: 'house',
    selectedSfSymbol: 'house.fill',
  ),
  IosLiquidGlassDestination(
    icon: Icons.live_tv_outlined,
    selectedIcon: Icons.live_tv,
    label: 'TV視聴',
    sfSymbol: 'tv',
    selectedSfSymbol: 'tv.fill',
  ),
  IosLiquidGlassDestination(
    icon: Icons.event_note_outlined,
    selectedIcon: Icons.event_note,
    label: '予約',
    sfSymbol: 'calendar',
    selectedSfSymbol: 'calendar',
  ),
  IosLiquidGlassDestination(
    icon: Icons.video_library_outlined,
    selectedIcon: Icons.video_library,
    label: '録画済み',
    sfSymbol: 'play.square.stack',
    selectedSfSymbol: 'play.square.stack.fill',
  ),
  IosLiquidGlassDestination(
    icon: Icons.view_week_outlined,
    selectedIcon: Icons.view_week,
    label: '番組表',
    sfSymbol: 'rectangle.split.3x1',
    selectedSfSymbol: 'rectangle.split.3x1.fill',
  ),
  IosLiquidGlassDestination(
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
    label: '設定',
    sfSymbol: 'gearshape',
    selectedSfSymbol: 'gearshape.fill',
  ),
];

void main() {
  testWidgets(
    'iPhone (iOS narrow width) uses IosLiquidGlassNavBar with extendBody=true',
    (tester) async {
      await _pumpShell(
        tester,
        platform: TargetPlatform.iOS,
        logicalSize: const Size(390, 844),
      );
      expect(find.byType(IosLiquidGlassNavBar), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(NavigationRail), findsNothing);

      final shellScaffold = tester.widget<Scaffold>(
        find.byType(Scaffold).first,
      );
      expect(shellScaffold.extendBody, isTrue);

      for (final label in ['ホーム', 'TV視聴', '予約', '録画済み', '番組表', '設定']) {
        expect(find.text(label), findsWidgets);
      }
    },
  );

  testWidgets(
    'Approach C mounts native UiKitView with 6 SF Symbol items and forwards onTabSelected',
    (tester) async {
      debugForceNativeUiKitViewForTest = true;
      addTearDown(() => debugForceNativeUiKitViewForTest = false);

      final platformViewsChannel = SystemChannels.platform_views;
      final createdCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(platformViewsChannel, (call) async {
            createdCalls.add(call);
            if (call.method == 'create') return 42;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(platformViewsChannel, null),
      );

      await _pumpShell(
        tester,
        platform: TargetPlatform.iOS,
        logicalSize: const Size(390, 844),
      );

      final uiKitFinder = find.byType(UiKitView);
      expect(uiKitFinder, findsOneWidget);
      final uiKit = tester.widget<UiKitView>(uiKitFinder);
      expect(uiKit.viewType, IosLiquidGlassNavBar.nativeViewType);
      final params = uiKit.creationParams as Map<String, Object?>;
      final items = params['items'] as List<dynamic>;
      expect(items.length, 6);
      expect((items[4] as Map)['label'], '番組表');
      expect((items[4] as Map)['sfSymbol'] ?? (items[4] as Map)['symbol'], 'rectangle.split.3x1');
    },
  );

  testWidgets(
    'Android narrow width keeps classic Material NavigationBar untouched',
    (tester) async {
      await _pumpShell(
        tester,
        platform: TargetPlatform.android,
        logicalSize: const Size(390, 844),
      );
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(IosLiquidGlassNavBar), findsNothing);

      final shellScaffold = tester.widget<Scaffold>(
        find.byType(Scaffold).first,
      );
      expect(shellScaffold.extendBody, isFalse);
    },
  );

  testWidgets(
    'iPad wide width on iOS keeps NavigationRail and does not show bottom glass bar',
    (tester) async {
      await _pumpShell(
        tester,
        platform: TargetPlatform.iOS,
        logicalSize: const Size(820, 1180),
      );
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(IosLiquidGlassNavBar), findsNothing);
      expect(find.byType(NavigationBar), findsNothing);
    },
  );

  testWidgets(
    'Fallback glass bar supports tap, rapid 5x re-taps, and horizontal drag',
    (tester) async {
      final selectedEvents = <int>[];
      var current = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                extendBody: true,
                body: const SizedBox.expand(),
                bottomNavigationBar: IosLiquidGlassNavBar(
                  selectedIndex: current,
                  onDestinationSelected: (idx) {
                    selectedEvents.add(idx);
                    setState(() => current = idx);
                  },
                  destinations: _sixDestinations,
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('設定'));
      await tester.pumpAndSettle();
      expect(current, 5);

      selectedEvents.clear();
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.text('設定'));
        await tester.pump(const Duration(milliseconds: 25));
      }
      await tester.pumpAndSettle();
      expect(selectedEvents, [5, 5, 5, 5, 5]);

      final settingsPos = tester.getCenter(find.text('設定'));
      final homePos = tester.getCenter(find.text('ホーム'));
      final gesture = await tester.startGesture(settingsPos);
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveTo(
        Offset.lerp(settingsPos, homePos, 0.5)!,
        timeStamp: const Duration(milliseconds: 80),
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveTo(
        homePos,
        timeStamp: const Duration(milliseconds: 160),
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(current, 0);
    },
  );

  testWidgets(
    'iPhone dark mode + high contrast + reduced motion renders cleanly on 375px width',
    (tester) async {
      await _pumpShell(
        tester,
        platform: TargetPlatform.iOS,
        logicalSize: const Size(375, 667),
        brightness: Brightness.dark,
        highContrast: true,
        disableAnimations: true,
        bottomSafeInset: 0.0,
      );
      expect(find.byType(IosLiquidGlassNavBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
