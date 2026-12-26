library;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/epg_screen.dart';

const _reg = RegisteredNasne(
  host: '192.0.2.1',
  udn: 'uuid:test-desktop-scroll',
  friendlyName: 'nasne',
  macAddr: '00:11:22:33:44:55',
);

EpgGuide _buildGuide() {
  final now = DateTime.now().toUtc();
  final base = DateTime.utc(now.year, now.month, now.day, 0, 0);
  return EpgGuide(
    broadcastingType: 2,
    services: [
      for (var i = 0; i < 10; i++)
        EpgServiceGuide(
          channel: Channel(
            broadcastingType: 2,
            networkId: 0x1111,
            transportStreamId: 0x2222 + i,
            serviceId: 0x3300 + i,
            serviceType: 1,
            channelNumber: i + 1,
            serviceName: '局${i + 1}',
          ),
          events: [
            for (var h = 0; h < 24; h += 2)
              EpgEvent(
                eventId: h + 1,
                start: base.add(Duration(hours: h)),
                duration: const Duration(hours: 2),
                title: '番組 ${i + 1}-$h',
              ),
          ],
        ),
    ],
  );
}

Future<void> _pumpEpg(
  WidgetTester tester, {
  required AppUiStyle style,
}) async {
  tester.view.physicalSize = const Size(800, 720);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final guide = _buildGuide();
  final kv = InMemoryKeyValueStore();
  await kv.write(
    AppUiStyleNotifier.storageKey,
    style == AppUiStyle.torne ? 'true' : 'false',
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        registrationStoreProvider.overrideWithValue(
          InMemoryRegistrationStore(const [_reg]),
        ),
        epgGuideProvider.overrideWith((ref, r) async => guide),
        schedulesProvider.overrideWith((ref, r) async => const []),
        channelLogosProvider.overrideWith(
          (ref, r) async => const <int, List<int>>{},
        ),
      ],
      child: const MaterialApp(home: EpgScreen()),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
  await tester.pumpAndSettle();
}

ScrollableState _findVerticalScrollable(WidgetTester tester) {
  final grid = find.byWidgetPredicate(
    (w) =>
        w is SingleChildScrollView &&
        w.scrollDirection == Axis.vertical &&
        w.physics is! NeverScrollableScrollPhysics,
  );
  expect(grid, findsOneWidget);
  return tester.state<ScrollableState>(
    find.descendant(
      of: grid,
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    ),
  );
}

ScrollableState _findHorizontalScrollable(WidgetTester tester) {
  final hView = find.byWidgetPredicate(
    (w) =>
        w is SingleChildScrollView &&
        w.scrollDirection == Axis.horizontal &&
        w.physics is! NeverScrollableScrollPhysics,
  );
  expect(hView, findsOneWidget);
  return tester.state<ScrollableState>(
    find.descendant(
      of: hView,
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      ),
    ),
  );
}

void main() {
  for (final style in AppUiStyle.values) {
    final styleLabel = style == AppUiStyle.torne ? 'torne' : 'classic';

    testWidgets(
      '[$styleLabel] macOS trackpad 2-finger pan scrolls both axes',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await _pumpEpg(tester, style: style);
        final vScroll = _findVerticalScrollable(tester);
        final hScroll = _findHorizontalScrollable(tester);
        vScroll.position.jumpTo(100);
        hScroll.position.jumpTo(0);
        await tester.pump();

        final center = tester.getCenter(find.byType(EpgScreen));
        final vBefore = vScroll.position.pixels;
        final hBefore = hScroll.position.pixels;

        final pan = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await pan.addPointer(location: center);
        await tester.pump();
        tester.binding.handlePointerEvent(
          PointerPanZoomStartEvent(
            pointer: 101,
            position: center,
            timeStamp: const Duration(milliseconds: 10),
          ),
        );
        await tester.pump();
        for (var i = 1; i <= 4; i++) {
          tester.binding.handlePointerEvent(
            PointerPanZoomUpdateEvent(
              pointer: 101,
              position: center,
              pan: Offset(-45.0 * i, -50.0 * i),
              panDelta: const Offset(-45.0, -50.0),
              scale: 1.0,
              timeStamp: Duration(milliseconds: 10 + i * 16),
            ),
          );
          await tester.pump();
        }
        tester.binding.handlePointerEvent(
          PointerPanZoomEndEvent(
            pointer: 101,
            position: center,
            timeStamp: const Duration(milliseconds: 90),
          ),
        );
        await tester.pumpAndSettle();

        expect(vScroll.position.pixels, greaterThan(vBefore + 80));
        expect(hScroll.position.pixels, greaterThan(hBefore + 60));
      },
    );

    testWidgets(
      '[$styleLabel] trackpad pinch (scale != 1.0) zooms without scrolling',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await _pumpEpg(tester, style: style);
        final vScroll = _findVerticalScrollable(tester);
        vScroll.position.jumpTo(100);
        await tester.pump();
        final vBefore = vScroll.position.pixels;

        final center = tester.getCenter(find.byType(EpgScreen));
        tester.binding.handlePointerEvent(
          PointerPanZoomStartEvent(
            pointer: 102,
            position: center,
            timeStamp: const Duration(milliseconds: 10),
          ),
        );
        await tester.pump();
        tester.binding.handlePointerEvent(
          PointerPanZoomUpdateEvent(
            pointer: 102,
            position: center,
            pan: Offset.zero,
            panDelta: Offset.zero,
            scale: 1.35,
            timeStamp: const Duration(milliseconds: 30),
          ),
        );
        await tester.pump();
        tester.binding.handlePointerEvent(
          PointerPanZoomEndEvent(
            pointer: 102,
            position: center,
            timeStamp: const Duration(milliseconds: 50),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('135%'), findsOneWidget);
        // Zoom-anchored scroll moves proportionally to zoom (not raw pan delta).
        expect(vScroll.position.pixels, greaterThanOrEqualTo(vBefore));
      },
    );

    testWidgets(
      '[$styleLabel] 2D PointerScrollEvent scrolls both axes simultaneously',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        await _pumpEpg(tester, style: style);
        final vScroll = _findVerticalScrollable(tester);
        final hScroll = _findHorizontalScrollable(tester);
        vScroll.position.jumpTo(100);
        hScroll.position.jumpTo(0);
        await tester.pump();

        final center = tester.getCenter(find.byType(EpgScreen));
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(120, 120),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(vScroll.position.pixels, greaterThan(150));
        expect(hScroll.position.pixels, greaterThan(50));
      },
    );
  }

  testWidgets(
    '[classic] discrete horizontal wheel tick advances to next channel instead of snapping back',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await _pumpEpg(tester, style: AppUiStyle.classic);
      final hScroll = _findHorizontalScrollable(tester);
      hScroll.position.jumpTo(0);
      await tester.pump();

      final center = tester.getCenter(find.byType(EpgScreen));
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(40, 0),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(hScroll.position.pixels, greaterThan(100));
    },
  );
}
