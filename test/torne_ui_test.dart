/// Regression tests for Classic vs hidden torne UI mode, mode-scoped
/// typography, Classic recorded row redesign, and v1.5.0-mod.22 real-device
/// fixes (anamorphic thumbnails, Fire TV remote long-press & KeyRepeat guard,
/// Galaxy Sort/Filter tabs, full-width dropdowns, no batch-delete in single
/// drawer, and 2D viewport virtualization for 60-channel CS EPG).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/bs_epg_providers.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/app/state.dart';
import 'package:tmhb/app/ui_control_mode.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/main.dart';
import 'package:tmhb/ui/app_typography.dart';
import 'package:tmhb/ui/channel_badge.dart';
import 'package:tmhb/ui/epg_screen.dart';
import 'package:tmhb/ui/epg_search_screen.dart';
import 'package:tmhb/ui/multi_nasne_policy.dart';
import 'package:tmhb/ui/settings_screen.dart';
import 'package:tmhb/ui/titles_screen.dart';
import 'package:tmhb/ui/titles_torne_cards.dart';
import 'package:tmhb/ui/torne_widgets.dart';
import 'package:tmhb/ui/widgets.dart';

const _testReg = RegisteredNasne(
  host: '192.0.2.77',
  udn: 'uuid:torne-ui-test',
  friendlyName: 'nasne-test',
  macAddr: '00:11:22:33:44:55',
);

final _dummyLogoPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

Uint8List _makeValidBmp({required int width, required int height}) {
  // 1-bit uncompressed Windows BMP (compact and decodable by Flutter's engine).
  final rowStride = ((width + 31) ~/ 32) * 4;
  final pixelBytes = rowStride * height;
  const paletteBytes = 8; // 2 BGRA entries
  const headerBytes = 14 + 40;
  final totalBytes = headerBytes + paletteBytes + pixelBytes;
  final data = ByteData(totalBytes);

  // BITMAPFILEHEADER
  data.setUint8(0, 0x42); // 'B'
  data.setUint8(1, 0x4D); // 'M'
  data.setUint32(2, totalBytes, Endian.little);
  data.setUint32(10, headerBytes + paletteBytes, Endian.little);

  // BITMAPINFOHEADER
  data.setUint32(14, 40, Endian.little);
  data.setInt32(18, width, Endian.little);
  data.setInt32(22, height, Endian.little);
  data.setUint16(26, 1, Endian.little); // planes
  data.setUint16(28, 1, Endian.little); // bpp
  data.setUint32(30, 0, Endian.little); // BI_RGB
  data.setUint32(34, pixelBytes, Endian.little);

  // Palette entry 1 = white
  data.setUint32(headerBytes + 4, 0x00FFFFFF, Endian.little);
  return data.buffer.asUint8List();
}

class _FakeDeviceInfo implements DeviceInfoService {
  @override
  Future<DeviceInfo> getDeviceInfo() async => const DeviceInfo(
    name: 'nasne-test',
    softwareVersion: '0260',
    currDate: '2026-12-06T12:00:00+09:00',
    pref: '東京都',
  );

  @override
  Future<bool?> checkSoftwareUpdate() async => null;

  @override
  Future<List<HddEntry>> listHdds() async => const [
    HddEntry(id: 0, internal: true, mounted: true, registered: true),
  ];

  @override
  Future<HddInfo> getHddInfo(int id) async => const HddInfo(
    id: 0,
    internal: true,
    format: 'xfs',
    name: '内蔵HDD',
    usedBytes: 100000000000,
    freeBytes: 400000000000,
    totalBytes: 500000000000,
  );

  @override
  Future<NetworkInfo> getNetworkInfo() async => const NetworkInfo(
    macAddr: '00:11:22:33:44:55',
    ipv4Addr: '192.0.2.77',
    gateway: '192.0.2.1',
    dhcpEnabled: true,
  );

  @override
  Future<BcasInfo> getBcasInfo() async =>
      const BcasInfo(cardId: '0000123456789999', status: 'OK');

  @override
  Future<List<Channel>> listChannels(int broadcastingType) async => const [];

  @override
  Future<List<RecNgItem>> listRecNg() async => const [];

  @override
  Future<LiveStatus> getLiveStatus() async =>
      const LiveStatus(sections: {}, raw: {});

  @override
  Future<ClientInfo> getClientInfo() async => const ClientInfo();
}

class _FakeSettings implements SettingsService {
  @override
  Future<String> getBoxName() async => 'nasne-test';

  @override
  Future<int> getMobileBitrate() async => 0;

  @override
  Future<void> setBoxName(String name) async {}

  @override
  Future<void> setMobileBitrate(int bitrateInfo) async {}
}

class _FakeSchedules implements ScheduleService {
  @override
  Future<List<RecordSchedule>> listSchedules({
    int startingIndex = 0,
    int requestedCount = 50,
  }) async => const [];

  @override
  Future<String> createSchedule(NewRecordSchedule schedule) async => '900';

  @override
  Future<void> updateSchedule(ScheduleUpdate update) async {}

  @override
  Future<void> deleteSchedule(String id) async {}

  @override
  Future<List<RecordSchedule>> checkConflicts(
    NewRecordSchedule candidate,
  ) async => const [];
}

class _FakeTitles implements TitleCatalogService {
  _FakeTitles(this.items, {Map<String, List<int>>? thumbnails})
    : thumbnails = thumbnails ?? const {};

  final List<RecordedTitle> items;
  final Map<String, List<int>> thumbnails;

  @override
  Future<List<RecordedTitle>> listTitles({bool withMetadata = true}) async =>
      items;

  @override
  Stream<TitleListProgress> listTitlesProgressively({
    bool withMetadata = true,
  }) => Stream.value(TitleListProgress(List.of(items), complete: true));

  @override
  Future<int> countTitles() async => items.length;

  @override
  Future<int> maxTitles() async => 3000;

  @override
  Future<void> deleteTitle(String id) async {}

  @override
  Future<void> setTitleProtection(
    RecordedTitle title, {
    required bool protect,
  }) async {}

  @override
  Future<Uint8List?> fetchThumbnail(String id) async {
    final b = thumbnails[id];
    return b == null ? null : Uint8List.fromList(b);
  }

  @override
  Future<void> setResumePosition(String id, Duration position) async {}

  @override
  Future<List<Duration>> fetchChapters(
    String id, {
    required int durationSeconds,
  }) async => const [];
}

class _FakeMetadata implements MetadataService {
  @override
  Future<DidlDocument> browse(String objectId) async =>
      const DidlDocument(containers: [], items: []);

  @override
  Future<EpgGuide> getProgrammeGuide(
    int broadcastingType,
    List<Channel> channels,
  ) async => EpgGuide(broadcastingType: broadcastingType, services: const []);

  @override
  Future<Map<int, List<int>>> getChannelLogos(int broadcastingType) async =>
      const {};
}

class _FakeLiveCatalog implements LiveCatalogService {
  @override
  Future<List<LiveBand>> listLiveChannels() async => const [];
}

class _FakeDiscovery implements DiscoveryService {
  @override
  Future<List<NasneDevice>> discover({Duration? timeout}) async => const [];

  @override
  Future<NasneDevice> describe(Uri location) async =>
      NasneDevice.direct(location.host);
}

class _FakeRegistration implements RegistrationService {
  @override
  Future<RegisteredNasne> register(NasneDevice device) async => _testReg;

  @override
  Future<bool> verify(RegisteredNasne registration) async => true;
}

Widget _buildShellApp({
  required InMemoryKeyValueStore kv,
  required UiControlMode uiMode,
  List<RecordedTitle>? titles,
  Map<String, List<int>>? thumbnails,
}) {
  final bundle = DeviceServices(
    deviceInfo: _FakeDeviceInfo(),
    settings: _FakeSettings(),
    schedules: _FakeSchedules(),
    titles: _FakeTitles(titles ?? const [], thumbnails: thumbnails),
    metadata: _FakeMetadata(),
    live: _FakeLiveCatalog(),
    playback: const UnsupportedPlaybackEngine(),
  );
  return ProviderScope(
    overrides: [
      registrationStoreProvider.overrideWithValue(
        InMemoryRegistrationStore(const [_testReg]),
      ),
      keyValueStoreProvider.overrideWithValue(kv),
      uiControlModeProvider.overrideWithValue(uiMode),
      tailscaleInstalledProvider.overrideWith((ref) async => false),
      deviceServicesProvider.overrideWith((ref, reg) => bundle),
      discoveryServiceProvider.overrideWithValue(_FakeDiscovery()),
      registrationServiceProvider.overrideWithValue(_FakeRegistration()),
      epgGuideProvider.overrideWith(
        (ref, r) async =>
            const EpgGuide(broadcastingType: 2, services: []),
      ),
      schedulesProvider.overrideWith((ref, r) async => const []),
      channelsProvider.overrideWith((ref, r) async => const []),
      channelLogosProvider.overrideWith((ref, r) async => const {}),
    ],
    child: const TmhbApp(),
  );
}

Future<void> _sendSelectHoldPastThreshold(
  WidgetTester tester, {
  int repeatsBeforeDrawer = 5,
  bool sendRepeatWhileOpen = true,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
  for (var i = 0; i < repeatsBeforeDrawer; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
  }
  await tester.pump(const Duration(milliseconds: 50));
  if (sendRepeatWhileOpen) {
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pump();
  }
  await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
  await tester.pump();
}

void main() {
  testWidgets(
    '1. Default Classic mode hides サムネイル表示形状 in Settings and uses GoogleSans + LINESeedJP',
    (tester) async {
      addTearDown(() => setAppTorneTypography(false));
      final kv = InMemoryKeyValueStore();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            registrationStoreProvider.overrideWithValue(
              InMemoryRegistrationStore(const [_testReg]),
            ),
            keyValueStoreProvider.overrideWithValue(kv),
            uiControlModeProvider.overrideWithValue(UiControlMode.touch),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(isAppTorneTypographyEnabled, isFalse);
      expect(find.text('サムネイル表示形状'), findsNothing);

      for (final style in [
        appProgramTitleTextStyle(const TextStyle(fontSize: 16)),
        appDateTimeTextStyle(),
        appChannelNumberTextStyle(),
        appDetailHeadingTextStyle(),
        appCountTextStyle(),
        appDetailBodyTextStyle(),
      ]) {
        expect(style.fontFamily, 'GoogleSans');
        expect(style.fontFamilyFallback, contains('LINESeedJP'));
        expect(style.fontFamily, isNot('LogoTypeGothic'));
        expect(style.fontFamilyFallback, isNot(contains('KosugiMaru')));
      }
    },
  );

  testWidgets(
    '2a. Settings tab 5 rapid reselect taps on Touch NavigationBar toggles torne UI <-> Classic UI, persists key, shows SnackBar, switches fonts, and leaves Naska untouched',
    (tester) async {
      addTearDown(() => setAppTorneTypography(false));
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final kv = InMemoryKeyValueStore();
      await tester.pumpWidget(
        _buildShellApp(kv: kv, uiMode: UiControlMode.touch),
      );
      await tester.pumpAndSettle();

      final settingsNavTab = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('設定'),
      );
      expect(settingsNavTab, findsOneWidget);

      // 1st tap navigates from Home -> Settings (not a reselect).
      await tester.tap(settingsNavTab);
      await tester.pumpAndSettle();
      expect(find.text('サムネイル表示形状'), findsNothing);

      // 5 rapid reselect taps on already-selected Settings tab -> torne ON.
      for (var i = 0; i < 5; i++) {
        await tester.tap(settingsNavTab);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();

      expect(await kv.read(AppUiStyleNotifier.storageKey), 'true');
      expect(isAppTorneTypographyEnabled, isTrue);
      expect(appProgramTitleTextStyle().fontFamily, 'LogoTypeGothic');
      expect(appDateTimeTextStyle().fontFamilyFallback, contains('KosugiMaru'));
      expect(find.text('t○rne風 UI に切り替えました'), findsOneWidget);
      expect(find.textContaining('torne風'), findsNothing);
      expect(find.textContaining('torne 風'), findsNothing);

      // Scroll Settings list to verify 'サムネイル表示形状' & '丸型 (t○rne風)' become visible.
      final settingsScroll = find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('サムネイル表示形状'),
        300,
        scrollable: settingsScroll,
      );
      expect(find.text('サムネイル表示形状'), findsOneWidget);
      expect(find.text('丸型 (t○rne風)'), findsOneWidget);
      expect(find.textContaining('torne風'), findsNothing);

      // Verify Naska Easter egg remains disabled.
      final element = tester.element(find.byType(SettingsScreen));
      final container = ProviderScope.containerOf(element);
      expect(container.read(homeAssistantProvider).enabled, isFalse);
      expect(container.read(appUiStyleProvider), AppUiStyle.torne);

      // Wait out snackbar, then 5 more rapid reselect taps -> back to Classic.
      await tester.pump(const Duration(seconds: 3));
      for (var i = 0; i < 5; i++) {
        await tester.tap(settingsNavTab);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();

      expect(await kv.read(AppUiStyleNotifier.storageKey), 'false');
      expect(isAppTorneTypographyEnabled, isFalse);
      expect(container.read(appUiStyleProvider), AppUiStyle.classic);
      expect(appProgramTitleTextStyle().fontFamily, 'GoogleSans');
      expect(find.text('クラシック UI に戻しました'), findsOneWidget);
      expect(find.text('サムネイル表示形状'), findsNothing);
    },
  );

  testWidgets(
    '2b. Settings tab 5-tap works on TV NavigationRail and resets on tab switch or >2.5s timeout',
    (tester) async {
      addTearDown(() => setAppTorneTypography(false));
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final kv = InMemoryKeyValueStore();
      await tester.pumpWidget(
        _buildShellApp(kv: kv, uiMode: UiControlMode.tv),
      );
      await tester.pumpAndSettle();

      final settingsRailTab = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('設定'),
      );
      final homeRailTab = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text('ホーム'),
      );

      // Select Settings tab, then tap 3 times -> switch to Home -> back -> 4 times:
      // switching tabs must reset the counter so 3+4 still does not trigger.
      await tester.tap(settingsRailTab);
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await tester.tap(settingsRailTab);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.tap(homeRailTab);
      await tester.pumpAndSettle();
      await tester.tap(settingsRailTab);
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.tap(settingsRailTab);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      expect(container.read(appUiStyleProvider), AppUiStyle.classic);

      // Wait >2.5s so the 4-tap sequence expires, then tap 3 more times -> still Classic.
      await tester.pump(const Duration(seconds: 3));
      for (var i = 0; i < 3; i++) {
        await tester.tap(settingsRailTab);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();
      expect(container.read(appUiStyleProvider), AppUiStyle.classic);

      // Wait >2.5s again, then 5 clean rapid taps on NavigationRail -> toggles torne!
      await tester.pump(const Duration(seconds: 3));
      for (var i = 0; i < 5; i++) {
        await tester.tap(settingsRailTab);
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();
      expect(container.read(appUiStyleProvider), AppUiStyle.torne);
      expect(await kv.read(AppUiStyleNotifier.storageKey), 'true');
      expect(find.text('t○rne風 UI に切り替えました'), findsOneWidget);
    },
  );

  testWidgets(
    '3. isNasneAnamorphicThumbnailBmp detects 360x240 BMP only and NasneThumbnailImage unsqueezes to 160x90 inside FittedBox',
    (tester) async {
      final anamorphicBmp = _makeValidBmp(width: 360, height: 240);
      final normalBmp = _makeValidBmp(width: 320, height: 240);
      final widescreenBmp = _makeValidBmp(width: 160, height: 90);

      expect(isNasneAnamorphicThumbnailBmp(anamorphicBmp), isTrue);
      expect(isNasneAnamorphicThumbnailBmp(normalBmp), isFalse);
      expect(isNasneAnamorphicThumbnailBmp(widescreenBmp), isFalse);
      expect(isNasneAnamorphicThumbnailBmp(_dummyLogoPng), isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                NasneThumbnailImage(
                  key: const ValueKey('thumb_anamorphic'),
                  bytes: anamorphicBmp,
                  width: 68,
                  height: 68,
                  fit: BoxFit.cover,
                ),
                NasneThumbnailImage(
                  key: const ValueKey('thumb_normal'),
                  bytes: normalBmp,
                  width: 68,
                  height: 68,
                  fit: BoxFit.cover,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final anamorphicRoot = find.byKey(const ValueKey('thumb_anamorphic'));
      expect(
        find.descendant(of: anamorphicRoot, matching: find.byType(FittedBox)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: anamorphicRoot,
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.width == 160 && w.height == 90,
          ),
        ),
        findsOneWidget,
      );

      final normalRoot = find.byKey(const ValueKey('thumb_normal'));
      expect(
        find.descendant(of: normalRoot, matching: find.byType(FittedBox)),
        findsNothing,
      );
    },
  );

  testWidgets(
    '4. Classic TitlesScreen redesign puts logo + channel number below thumbnail, hides station name when logo exists, and puts fallback station name on small line 3 when logo is null',
    (tester) async {
      addTearDown(() => setAppTorneTypography(false));
      tester.view.physicalSize = const Size(420, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const chWithLogo = Channel(
        broadcastingType: 2,
        networkId: 30848,
        transportStreamId: 1,
        serviceId: 56832,
        serviceType: 1,
        channelNumber: 1,
        serviceName: 'ＮＨＫ総合１',
      );
      const chNoLogo = Channel(
        broadcastingType: 2,
        networkId: 30849,
        transportStreamId: 2,
        serviceId: 56900,
        serviceType: 1,
        channelNumber: 9,
        serviceName: 'ローカルテスト局',
      );
      final titles = [
        RecordedTitle(
          id: 't_logo',
          title: 'ロゴあり番組[字]',
          scheduledStart: DateTime.parse('2026-12-06T18:00:00+09:00'),
          scheduledDurationSeconds: 1800,
          channelName: 'ＮＨＫ総合１',
          channel: const ScheduleChannel(
            broadcastingType: 2,
            channelType: 2,
            serviceId: 56832,
          ),
          copyCountRemaining: 9,
          protectFlag: true,
        ),
        RecordedTitle(
          id: 't_nologo',
          title: 'ロゴなし番組[字]',
          scheduledStart: DateTime.parse('2026-12-06T17:00:00+09:00'),
          scheduledDurationSeconds: 1800,
          channelName: 'ローカルテスト局',
          channel: const ScheduleChannel(
            broadcastingType: 2,
            channelType: 2,
            serviceId: 56900,
          ),
          copyCountRemaining: 10,
          newFlag: true,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            registrationStoreProvider.overrideWithValue(
              InMemoryRegistrationStore(const [_testReg]),
            ),
            keyValueStoreProvider.overrideWithValue(InMemoryKeyValueStore()),
            uiControlModeProvider.overrideWithValue(UiControlMode.touch),
            deviceServicesProvider.overrideWith(
              (ref, r) => DeviceServices(
                deviceInfo: _FakeDeviceInfo(),
                settings: _FakeSettings(),
                schedules: _FakeSchedules(),
                titles: _FakeTitles(titles),
                metadata: _FakeMetadata(),
                live: _FakeLiveCatalog(),
                playback: const UnsupportedPlaybackEngine(),
              ),
            ),
            channelsProvider.overrideWith(
              (ref, r) async => const [chWithLogo, chNoLogo],
            ),
            bsChannelsProvider.overrideWith((ref, r) async => const []),
            csChannelsProvider.overrideWith((ref, r) async => const []),
            channelLogosProvider.overrideWith(
              (ref, r) async => {56832: _dummyLogoPng},
            ),
            bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
            csChannelLogosProvider.overrideWith((ref, r) async => const {}),
          ],
          child: const MaterialApp(home: TitlesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Row with logo: logo + '001' below thumbnail, line 1 title + [字], line 2 datetime & lock + '残り 9 回',
      // and station name 'ＮＨＫ総合１' intentionally omitted.
      final logoRow = find.byKey(
        ValueKey('title:${ownedItemKey(_testReg, 't_logo')}'),
      );
      expect(logoRow, findsOneWidget);
      expect(
        find.descendant(of: logoRow, matching: find.byType(ChannelLogoPlate)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: logoRow, matching: find.text('001')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: logoRow,
          matching: find.textContaining('ロゴあり番組', findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: logoRow, matching: find.byIcon(Icons.lock)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: logoRow, matching: find.text('残り 9 回')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: logoRow, matching: find.text('ＮＨＫ総合１')),
        findsNothing,
      );

      // Row without logo: '009' below thumbnail, plus 'ローカルテスト局' on small line 3 (fontSize 11).
      final noLogoRow = find.byKey(
        ValueKey('title:${ownedItemKey(_testReg, 't_nologo')}'),
      );
      expect(noLogoRow, findsOneWidget);
      expect(
        find.descendant(of: noLogoRow, matching: find.byType(ChannelLogoPlate)),
        findsNothing,
      );
      expect(
        find.descendant(of: noLogoRow, matching: find.text('009')),
        findsOneWidget,
      );
      final stationFinder = find.descendant(
        of: noLogoRow,
        matching: find.text('ローカルテスト局'),
      );
      expect(stationFinder, findsOneWidget);
      final stationText = tester.widget<Text>(stationFinder);
      expect(stationText.style?.fontSize, 11);
      expect(
        find.descendant(of: noLogoRow, matching: find.byIcon(Icons.fiber_new)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: noLogoRow, matching: find.text('残り 10 回')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    '5. torne TitlesScreen uses wider Sort (60px) & Filter (54px) FittedBox tabs and removes batch-delete from single drawer',
    (tester) async {
      addTearDown(() => setAppTorneTypography(false));
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final kv = InMemoryKeyValueStore();
      await kv.write(AppUiStyleNotifier.storageKey, 'true');

      final titles = [
        RecordedTitle(
          id: 'single_1',
          title: 'テスト録画アイテム',
          scheduledStart: DateTime.parse('2026-12-06T20:00:00+09:00'),
          scheduledDurationSeconds: 1800,
          channelName: 'テスト局',
          copyCountRemaining: 10,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            registrationStoreProvider.overrideWithValue(
              InMemoryRegistrationStore(const [_testReg]),
            ),
            keyValueStoreProvider.overrideWithValue(kv),
            uiControlModeProvider.overrideWithValue(UiControlMode.touch),
            deviceServicesProvider.overrideWith(
              (ref, r) => DeviceServices(
                deviceInfo: _FakeDeviceInfo(),
                settings: _FakeSettings(),
                schedules: _FakeSchedules(),
                titles: _FakeTitles(titles),
                metadata: _FakeMetadata(),
                live: _FakeLiveCatalog(),
                playback: const UnsupportedPlaybackEngine(),
              ),
            ),
            channelsProvider.overrideWith((ref, r) async => const []),
            bsChannelsProvider.overrideWith((ref, r) async => const []),
            csChannelsProvider.overrideWith((ref, r) async => const []),
            channelLogosProvider.overrideWith((ref, r) async => const {}),
            bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
            csChannelLogosProvider.overrideWith((ref, r) async => const {}),
          ],
          child: const MaterialApp(home: TitlesScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Sort tab is 60px wide with FittedBox wrapping '放送日新'.
      final sortTab = find.ancestor(
        of: find.text('放送日新'),
        matching: find.byType(TorneDarkTab),
      );
      expect(sortTab, findsOneWidget);
      expect(tester.getSize(sortTab).width, 60.0);
      expect(
        find.ancestor(
          of: find.text('放送日新'),
          matching: find.byType(FittedBox),
        ),
        findsOneWidget,
      );

      // Open filter dialog and enable 'ロックされているビデオのみ' so TorneGoldFilterTab (54px) slides in.
      await tester.tap(find.text('•••'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ロックされているビデオのみ'));
      await tester.pump();
      await tester.tap(find.byType(TorneCloseFab));
      await tester.pumpAndSettle();

      final filterTab = find.byType(TorneGoldFilterTab);
      expect(filterTab, findsOneWidget);
      expect(tester.getSize(filterTab).width, 54.0);
      expect(
        find.descendant(
          of: filterTab,
          matching: find.byType(FittedBox),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: filterTab, matching: find.text('絞り込み')),
        findsOneWidget,
      );

      // Reset filter via gold tab so the item reappears, then long-press to open single drawer.
      await tester.tap(filterTab);
      await tester.pumpAndSettle();

      await tester.longPress(find.text('テスト録画アイテム'));
      await tester.pumpAndSettle();

      expect(find.text('番組情報を見る'), findsOneWidget);
      expect(find.text('再生する'), findsOneWidget);
      expect(find.text('削除する'), findsOneWidget);
      expect(find.text('複数選択して一括削除…'), findsNothing);
    },
  );

  testWidgets(
    '6. showTorneGoldDropdown stretches short-label rows (BS/CS/DR) to full dropdown width',
    (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      late BuildContext hostCtx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (ctx) {
                  hostCtx = ctx;
                  return const Text('host');
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      unawaited(
        showTorneGoldDropdown<String>(
          context: hostCtx,
          items: const [
            TorneDropdownItem(value: 'BS', label: 'BS'),
            TorneDropdownItem(value: 'CS', label: 'CS'),
            TorneDropdownItem(value: 'DR', label: 'DR'),
          ],
          currentValue: 'BS',
        ),
      );
      await tester.pumpAndSettle();

      final bsBox = find.ancestor(
        of: find.text('BS'),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.minHeight == 37,
        ),
      );
      final csBox = find.ancestor(
        of: find.text('CS'),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.minHeight == 37,
        ),
      );
      final drBox = find.ancestor(
        of: find.text('DR'),
        matching: find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.minHeight == 37,
        ),
      );

      final bsW = tester.getSize(bsBox).width;
      final csW = tester.getSize(csBox).width;
      final drW = tester.getSize(drBox).width;
      expect(bsW, greaterThanOrEqualTo(180));
      expect(csW, bsW);
      expect(drW, bsW);
    },
  );

  group('7. Fire TV remote Select hold & KeyRepeat resilience', () {
    testWidgets(
      'torne TitlesScreen opens right drawer cleanly without KeyRepeat auto-triggering first action',
      (tester) async {
        addTearDown(() => setAppTorneTypography(false));
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final kv = InMemoryKeyValueStore();
        await kv.write(AppUiStyleNotifier.storageKey, 'true');
        final titles = [
          RecordedTitle(
            id: 'ftv_t1',
            title: 'リモコン長押しテスト番組',
            scheduledStart: DateTime.parse('2026-12-06T21:00:00+09:00'),
            scheduledDurationSeconds: 1800,
            channelName: 'テスト局',
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              registrationStoreProvider.overrideWithValue(
                InMemoryRegistrationStore(const [_testReg]),
              ),
              keyValueStoreProvider.overrideWithValue(kv),
              uiControlModeProvider.overrideWithValue(UiControlMode.tv),
              deviceServicesProvider.overrideWith(
                (ref, r) => DeviceServices(
                  deviceInfo: _FakeDeviceInfo(),
                  settings: _FakeSettings(),
                  schedules: _FakeSchedules(),
                  titles: _FakeTitles(titles),
                  metadata: _FakeMetadata(),
                  live: _FakeLiveCatalog(),
                  playback: const UnsupportedPlaybackEngine(),
                ),
              ),
              channelsProvider.overrideWith((ref, r) async => const []),
              bsChannelsProvider.overrideWith((ref, r) async => const []),
              csChannelsProvider.overrideWith((ref, r) async => const []),
              channelLogosProvider.overrideWith((ref, r) async => const {}),
              bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
              csChannelLogosProvider.overrideWith((ref, r) async => const {}),
            ],
            child: const MaterialApp(home: TitlesScreen()),
          ),
        );
        await tester.pumpAndSettle();

        Focus.of(
          tester.element(
            find
                .descendant(
                  of: find.byType(TorneRemoteCardFocus).first,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        ).requestFocus();
        await tester.pump();

        await _sendSelectHoldPastThreshold(tester);
        await tester.pump(const Duration(milliseconds: 200));

        // Right drawer must remain open (not auto-closed/executed by repeat).
        expect(find.text('ロックする'), findsOneWidget);
        expect(find.text('番組情報を見る'), findsOneWidget);
        expect(find.text('削除する'), findsOneWidget);
      },
    );

    testWidgets(
      'torne EpgScreen opens right drawer cleanly on remote Select hold',
      (tester) async {
        addTearDown(() => setAppTorneTypography(false));
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final kv = InMemoryKeyValueStore();
        await kv.write(AppUiStyleNotifier.storageKey, 'true');

        final nowJst = DateTime.now().toUtc().add(const Duration(hours: 9));
        final futureStart = DateTime.utc(
          nowJst.year,
          nowJst.month,
          nowJst.day,
          nowJst.hour,
          0,
        ).add(const Duration(hours: 1)).subtract(const Duration(hours: 9));
        const ch = Channel(
          broadcastingType: 2,
          networkId: 30848,
          transportStreamId: 1,
          serviceId: 56832,
          serviceType: 1,
          channelNumber: 1,
          serviceName: 'ＮＨＫ総合１',
        );
        final ev = EpgEvent(
          eventId: 701,
          start: futureStart,
          duration: const Duration(minutes: 55),
          title: 'EPG長押しテスト番組',
        );
        final guide = EpgGuide(
          broadcastingType: 2,
          services: [EpgServiceGuide(channel: ch, events: [ev])],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              registrationStoreProvider.overrideWithValue(
                InMemoryRegistrationStore(const [_testReg]),
              ),
              keyValueStoreProvider.overrideWithValue(kv),
              uiControlModeProvider.overrideWithValue(UiControlMode.tv),
              epgGuideProvider.overrideWith((ref, r) async => guide),
              schedulesProvider.overrideWith((ref, r) async => const []),
              channelLogosProvider.overrideWith((ref, r) async => const {}),
            ],
            child: const MaterialApp(home: EpgScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        tester
            .widget<InkWell>(
              find
                  .descendant(
                    of: find.byKey(
                      ValueKey('${ch.serviceId}-${ev.eventId}-${ev.start}'),
                    ),
                    matching: find.byType(InkWell),
                  )
                  .first,
            )
            .focusNode!
            .requestFocus();
        await tester.pump();

        await _sendSelectHoldPastThreshold(tester);
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('番組情報を見る'), findsOneWidget);
        expect(find.text('録画予約する'), findsOneWidget);
      },
    );

    testWidgets(
      'torne EpgSearchScreen opens right drawer cleanly on remote Select hold',
      (tester) async {
        addTearDown(() => setAppTorneTypography(false));
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final kv = InMemoryKeyValueStore();
        await kv.write(AppUiStyleNotifier.storageKey, 'true');

        final futureStart = DateTime.now().add(const Duration(hours: 2));
        const ch = Channel(
          broadcastingType: 2,
          networkId: 30848,
          transportStreamId: 1,
          serviceId: 56832,
          serviceType: 1,
          channelNumber: 1,
          serviceName: 'ＮＨＫ総合１',
        );
        final guide = EpgGuide(
          broadcastingType: 2,
          services: [
            EpgServiceGuide(
              channel: ch,
              events: [
                EpgEvent(
                  eventId: 801,
                  start: futureStart,
                  duration: const Duration(minutes: 45),
                  title: '検索ヒット特別番組',
                ),
              ],
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              registrationStoreProvider.overrideWithValue(
                InMemoryRegistrationStore(const [_testReg]),
              ),
              keyValueStoreProvider.overrideWithValue(kv),
              uiControlModeProvider.overrideWithValue(UiControlMode.tv),
              epgGuideProvider.overrideWith((ref, r) async => guide),
              bsEpgGuideProvider.overrideWith(
                (ref, r) async =>
                    const EpgGuide(broadcastingType: 3, services: []),
              ),
              csEpgGuideProvider.overrideWith(
                (ref, r) async =>
                    const EpgGuide(broadcastingType: 3, services: []),
              ),
              schedulesProvider.overrideWith((ref, r) async => const []),
              channelLogosProvider.overrideWith((ref, r) async => const {}),
              bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
              csChannelLogosProvider.overrideWith((ref, r) async => const {}),
            ],
            child: const MaterialApp(home: EpgSearchScreen(reg: _testReg)),
          ),
        );
        await tester.pumpAndSettle();

        // Open FireTvTextInputField dialog and enter search keyword.
        await tester.tap(find.byType(FireTvTextInputField));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '検索ヒット特別番組');
        await tester.tap(find.text('決定'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));

        final cardFinder = find.byType(TorneRemoteCardFocus);
        expect(cardFinder, findsWidgets);
        Focus.of(
          tester.element(
            find
                .descendant(
                  of: cardFinder.first,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        ).requestFocus();
        await tester.pump();

        await _sendSelectHoldPastThreshold(tester);
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('番組情報を見る'), findsOneWidget);
        expect(find.text('録画予約する'), findsOneWidget);
      },
    );

    testWidgets(
      'Classic TitlesScreen opens quick menu cleanly without KeyRepeat triggering delete',
      (tester) async {
        addTearDown(() => setAppTorneTypography(false));
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final titles = [
          RecordedTitle(
            id: 'classic_t1',
            title: 'クラシック長押し番組',
            scheduledStart: DateTime.parse('2026-12-06T19:00:00+09:00'),
            scheduledDurationSeconds: 1800,
            channelName: 'テスト局',
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              registrationStoreProvider.overrideWithValue(
                InMemoryRegistrationStore(const [_testReg]),
              ),
              keyValueStoreProvider.overrideWithValue(InMemoryKeyValueStore()),
              uiControlModeProvider.overrideWithValue(UiControlMode.tv),
              deviceServicesProvider.overrideWith(
                (ref, r) => DeviceServices(
                  deviceInfo: _FakeDeviceInfo(),
                  settings: _FakeSettings(),
                  schedules: _FakeSchedules(),
                  titles: _FakeTitles(titles),
                  metadata: _FakeMetadata(),
                  live: _FakeLiveCatalog(),
                  playback: const UnsupportedPlaybackEngine(),
                ),
              ),
              channelsProvider.overrideWith((ref, r) async => const []),
              bsChannelsProvider.overrideWith((ref, r) async => const []),
              csChannelsProvider.overrideWith((ref, r) async => const []),
              channelLogosProvider.overrideWith((ref, r) async => const {}),
              bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
              csChannelLogosProvider.overrideWith((ref, r) async => const {}),
            ],
            child: const MaterialApp(home: TitlesScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final row = find.byKey(
          ValueKey('title:${ownedItemKey(_testReg, 'classic_t1')}'),
        );
        Focus.of(
          tester.element(
            find
                .descendant(
                  of: row,
                  matching: find.byType(GestureDetector),
                )
                .first,
          ),
        ).requestFocus();
        await tester.pump();

        await _sendSelectHoldPastThreshold(tester);
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('この番組を削除'), findsOneWidget);
        expect(find.text('複数選択して一括削除…'), findsOneWidget);
      },
    );
  });

  group('8. 60-channel CS EPG 2D virtualization (Classic & torne)', () {
    EpgGuide build60ChannelCsGuide() {
      final nowJst = DateTime.now().toUtc().add(const Duration(hours: 9));
      final baseStart = DateTime.utc(
        nowJst.year,
        nowJst.month,
        nowJst.day,
        nowJst.hour,
        0,
      ).subtract(const Duration(hours: 9));
      final services = <EpgServiceGuide>[];
      for (var s = 0; s < 60; s++) {
        final sid = 40000 + s;
        final ch = Channel(
          broadcastingType: csBroadcastingType,
          networkId: 6,
          transportStreamId: 100 + s,
          serviceId: sid,
          serviceType: 1,
          channelNumber: 100 + s,
          serviceName: 'CSチャンネル$s',
        );
        final events = [
          for (var e = 0; e < 8; e++)
            EpgEvent(
              eventId: s * 100 + e,
              start: baseStart.add(Duration(hours: e)),
              duration: const Duration(minutes: 55),
              title: 'CS${100 + s}番組$e',
            ),
        ];
        services.add(EpgServiceGuide(channel: ch, events: events));
      }
      return EpgGuide(
        broadcastingType: csBroadcastingType,
        services: services,
      );
    }

    Set<int> collectMountedServiceIds(WidgetTester tester) {
      final ids = <int>{};
      for (final element in find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> && key.value.startsWith('400');
      }).evaluate()) {
        final keyStr = (element.widget.key! as ValueKey<String>).value;
        final prefix = keyStr.split('-').first;
        final sid = int.tryParse(prefix);
        if (sid != null) ids.add(sid);
      }
      return ids;
    }

    testWidgets(
      'Classic EPG bounds mounted channel columns well below 60 and mounts new columns on horizontal scroll',
      (tester) async {
        addTearDown(() => setAppTorneTypography(false));
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final csGuide = build60ChannelCsGuide();
        final kv = InMemoryKeyValueStore();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              registrationStoreProvider.overrideWithValue(
                InMemoryRegistrationStore(const [_testReg]),
              ),
              keyValueStoreProvider.overrideWithValue(kv),
              uiControlModeProvider.overrideWithValue(UiControlMode.touch),
              epgGuideProvider.overrideWith(
                (ref, r) async =>
                    const EpgGuide(broadcastingType: 2, services: []),
              ),
              bsEpgGuideProvider.overrideWith(
                (ref, r) async =>
                    const EpgGuide(broadcastingType: 3, services: []),
              ),
              csEpgGuideProvider.overrideWith((ref, r) async => csGuide),
              channelsProvider.overrideWith((ref, r) async => const []),
              bsChannelsProvider.overrideWith((ref, r) async => const []),
              csChannelsProvider.overrideWith(
                (ref, r) async => [for (final s in csGuide.services) s.channel],
              ),
              schedulesProvider.overrideWith((ref, r) async => const []),
              channelLogosProvider.overrideWith((ref, r) async => const {}),
              bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
              csChannelLogosProvider.overrideWith((ref, r) async => const {}),
            ],
            child: const MaterialApp(home: EpgScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('CS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(tester.takeException(), isNull);
        final initialServiceIds = collectMountedServiceIds(tester);
        expect(initialServiceIds, isNotEmpty);
        expect(initialServiceIds.length, lessThan(20));
        expect(initialServiceIds, contains(40000));
        expect(initialServiceIds, isNot(contains(40040)));

        // Scroll horizontally into later CS channels (~3000px).
        final hScrollables = find.byWidgetPredicate(
          (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
        );
        expect(hScrollables, findsWidgets);
        final state = tester.state<ScrollableState>(
          find
              .descendant(
                of: hScrollables.last,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        state.position.jumpTo(3200);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final scrolledServiceIds = collectMountedServiceIds(tester);
        expect(scrolledServiceIds.length, lessThan(20));
        expect(scrolledServiceIds.any((id) => id >= 40015), isTrue);
        expect(scrolledServiceIds, isNot(contains(40000)));
      },
    );

    testWidgets(
      'torne EPG bounds mounted channel columns well below 60 and mounts new columns on horizontal scroll',
      (tester) async {
        addTearDown(() => setAppTorneTypography(false));
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final csGuide = build60ChannelCsGuide();
        final kv = InMemoryKeyValueStore();
        await kv.write(AppUiStyleNotifier.storageKey, 'true');

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              registrationStoreProvider.overrideWithValue(
                InMemoryRegistrationStore(const [_testReg]),
              ),
              keyValueStoreProvider.overrideWithValue(kv),
              uiControlModeProvider.overrideWithValue(UiControlMode.touch),
              epgGuideProvider.overrideWith(
                (ref, r) async =>
                    const EpgGuide(broadcastingType: 2, services: []),
              ),
              bsEpgGuideProvider.overrideWith(
                (ref, r) async =>
                    const EpgGuide(broadcastingType: 3, services: []),
              ),
              csEpgGuideProvider.overrideWith((ref, r) async => csGuide),
              channelsProvider.overrideWith((ref, r) async => const []),
              bsChannelsProvider.overrideWith((ref, r) async => const []),
              csChannelsProvider.overrideWith(
                (ref, r) async => [for (final s in csGuide.services) s.channel],
              ),
              schedulesProvider.overrideWith((ref, r) async => const []),
              channelLogosProvider.overrideWith((ref, r) async => const {}),
              bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
              csChannelLogosProvider.overrideWith((ref, r) async => const {}),
            ],
            child: const MaterialApp(home: EpgScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Open band dropdown from top-right '地上' button and switch to 'CS'.
        await tester.tap(find.text('地上'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('CS'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(tester.takeException(), isNull);
        final initialServiceIds = collectMountedServiceIds(tester);
        expect(initialServiceIds, isNotEmpty);
        expect(initialServiceIds.length, lessThan(20));
        expect(initialServiceIds, contains(40000));
        expect(initialServiceIds, isNot(contains(40040)));

        final hScrollables = find.byWidgetPredicate(
          (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
        );
        expect(hScrollables, findsWidgets);
        final state = tester.state<ScrollableState>(
          find
              .descendant(
                of: hScrollables.last,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        state.position.jumpTo(3200);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final scrolledServiceIds = collectMountedServiceIds(tester);
        expect(scrolledServiceIds.length, lessThan(20));
        expect(scrolledServiceIds.any((id) => id >= 40015), isTrue);
        expect(scrolledServiceIds, isNot(contains(40000)));
      },
    );
  });

  group('9. t○rne風 UI micro-animations & zero timer leaks', () {
    testWidgets(
      'showTorneTapRing, TorneEpgRainbowFocusBox, and TorneSquareCheck animate cleanly and self-remove',
      (tester) async {
        var pressedCount = 0;
        var checked = false;
        await tester.pumpWidget(
          MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                body: Column(
                  children: [
                    Torne3DButton(
                      width: 120,
                      height: 36,
                      onPressed: () => pressedCount++,
                      child: const Text('タップ'),
                    ),
                    const SizedBox(
                      width: 140,
                      height: 60,
                      child: TorneEpgRainbowFocusBox(
                        child: SizedBox.expand(),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => checked = !checked),
                      child: TorneSquareCheck(checked: checked),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TorneEpgRainbowFocusBox), findsOneWidget);

        await tester.tap(find.text('タップ'));
        await tester.pump();
        expect(pressedCount, 1);
        // Tap ring overlay settles and removes itself within 290ms.
        await tester.pump(const Duration(milliseconds: 350));

        await tester.tap(find.byType(TorneSquareCheck));
        await tester.pumpAndSettle();
        expect(checked, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TorneFolderTitleCard expands/collapses via SizeTransition and TitlesScreen Sort FLIP + Filter stagger run without pending timers',
      (tester) async {
        addTearDown(() => setAppTorneTypography(false));
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final kv = InMemoryKeyValueStore();
        await kv.write(AppUiStyleNotifier.storageKey, 'true');

        final titles = [
          RecordedTitle(
            id: 'ep1',
            title: '連続アニメ #1',
            scheduledStart: DateTime.parse('2026-12-01T20:00:00+09:00'),
            scheduledDurationSeconds: 1800,
            channelName: 'テスト局',
          ),
          RecordedTitle(
            id: 'ep2',
            title: '連続アニメ #2',
            scheduledStart: DateTime.parse('2026-12-02T20:00:00+09:00'),
            scheduledDurationSeconds: 1800,
            channelName: 'テスト局',
          ),
          RecordedTitle(
            id: 'solo',
            title: '単発特番ABC',
            scheduledStart: DateTime.parse('2026-12-05T21:00:00+09:00'),
            scheduledDurationSeconds: 3600,
            channelName: 'テスト局',
          ),
        ];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              registrationStoreProvider.overrideWithValue(
                InMemoryRegistrationStore(const [_testReg]),
              ),
              keyValueStoreProvider.overrideWithValue(kv),
              uiControlModeProvider.overrideWithValue(UiControlMode.touch),
              deviceServicesProvider.overrideWith(
                (ref, r) => DeviceServices(
                  deviceInfo: _FakeDeviceInfo(),
                  settings: _FakeSettings(),
                  schedules: _FakeSchedules(),
                  titles: _FakeTitles(titles),
                  metadata: _FakeMetadata(),
                  live: _FakeLiveCatalog(),
                  playback: const UnsupportedPlaybackEngine(),
                ),
              ),
              channelsProvider.overrideWith((ref, r) async => const []),
              bsChannelsProvider.overrideWith((ref, r) async => const []),
              csChannelsProvider.overrideWith((ref, r) async => const []),
              channelLogosProvider.overrideWith((ref, r) async => const {}),
              bsChannelLogosProvider.overrideWith((ref, r) async => const {}),
              csChannelLogosProvider.overrideWith((ref, r) async => const {}),
            ],
            child: const MaterialApp(home: TitlesScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Expand then collapse TorneFolderTitleCard via SizeTransition.
        final folderFinder = find.byType(TorneFolderTitleCard);
        expect(folderFinder, findsOneWidget);
        expect(
          find.descendant(
            of: folderFinder,
            matching: find.byType(SizeTransition),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('全 2 本'));
        await tester.pumpAndSettle();
        expect(find.textContaining('連続アニメ #1'), findsOneWidget);

        await tester.tap(find.text('全 2 本'));
        await tester.pumpAndSettle();
        expect(find.textContaining('連続アニメ #1'), findsNothing);

        // Trigger Sort FLIP animation twice (newest -> oldest -> title).
        await tester.tap(find.text('放送日新'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pumpAndSettle();
        expect(find.text('放送日古'), findsOneWidget);

        // Trigger Filter stagger entrance via search input and clear.
        await tester.enterText(find.byType(TextField), '単発特番ABC');
        await tester.pumpAndSettle();
        expect(find.textContaining('単発特番ABC'), findsWidgets);
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
      },
    );
  });
}
