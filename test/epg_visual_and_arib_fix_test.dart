import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/app_typography.dart';
import 'package:tmhb/ui/epg_screen.dart';
import 'package:tmhb/ui/epg_subchannel_visibility.dart';
import 'package:tmhb/ui/epg_title_badges.dart';
import 'package:tmhb/ui/torne_theme.dart';
import 'package:tmhb/ui/torne_widgets.dart';

class _MemKv implements KeyValueStore {
  final Map<String, String> _map = {};

  @override
  Future<String?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, String value) async => _map[key] = value;

  @override
  Future<void> delete(String key) async => _map.remove(key);
}

Uint8List _buildEitSection({
  required int serviceId,
  required int networkId,
  required int tsId,
  required int tableId,
  required bool freeCaMode,
  required List<int> descriptors,
  int eventId = 100,
}) {
  final metaHi = (freeCaMode ? 0x10 : 0x00) | ((descriptors.length >> 8) & 0x0f);
  final metaLo = descriptors.length & 0xff;
  final event = <int>[
    (eventId >> 8) & 0xff,
    eventId & 0xff,
    0xef,
    0xb0,
    0x16,
    0x30,
    0x00,
    0x06,
    0x40,
    0x00,
    metaHi,
    metaLo,
    ...descriptors,
  ];
  final sectionLen = 11 + event.length + 4;
  final data = <int>[
    tableId,
    0xb0 | ((sectionLen >> 8) & 0x0f),
    sectionLen & 0xff,
    (serviceId >> 8) & 0xff,
    serviceId & 0xff,
    0xc1,
    0,
    0,
    (tsId >> 8) & 0xff,
    tsId & 0xff,
    (networkId >> 8) & 0xff,
    networkId & 0xff,
    0,
    tableId,
    ...event,
  ];
  final crc = crc32Mpeg(data);
  return Uint8List.fromList([
    ...data,
    (crc >> 24) & 0xff,
    (crc >> 16) & 0xff,
    (crc >> 8) & 0xff,
    crc & 0xff,
  ]);
}

List<int> _extDescriptor({
  required int number,
  required int lastNumber,
  required List<({List<int> label, List<int> value})> items,
  List<int> text = const [],
}) {
  final itemBytes = <int>[];
  for (final it in items) {
    itemBytes
      ..add(it.label.length)
      ..addAll(it.label)
      ..add(it.value.length)
      ..addAll(it.value);
  }
  final body = <int>[
    ((number & 0x0f) << 4) | (lastNumber & 0x0f),
    0x6a,
    0x70,
    0x6e, // 'jpn'
    itemBytes.length,
    ...itemBytes,
    text.length,
    ...text,
  ];
  return <int>[0x4e, body.length, ...body];
}

void main() {
  group('ARIB 0x4E multi-descriptor raw byte merging (mojibake regression)', () {
    const ch = Channel(
      broadcastingType: 2,
      networkId: 32000,
      transportStreamId: 32000,
      serviceId: 1024,
      serviceType: 1,
      channelNumber: 51,
      serviceName: 'テスト局',
    );

    test('decodes split 2-byte character and persisted GR alphanumeric state across 0x4E parts', () {
      // Label: 番組内容 in JIS/ARIB Kanji (G0 default)
      // 番(0x48,0x56) 組(0x41,0x48) 内(0x46,0x62) 容(0x4d,0x46)
      const labelBytes = [0x48, 0x56, 0x41, 0x48, 0x46, 0x62, 0x4d, 0x46];

      // Part 0 switches GR to G1 (alphanumeric via LS1R: 0x1B 0x7E), writes "A" via GR (0xC1),
      // then writes the first byte of ▽ (0x22) at the very end of part 0.
      const part0Value = [
        0x1b, 0x7e, // LS1R: GR = G1 (alnum)
        0x89, // MSZ (half-width)
        0xc1, // 'A' in GR (0x41 | 0x80)
        0x8a, // NSZ (full-width)
        0x22, // First byte of ▽ (0x22, 0x26) split at descriptor boundary!
      ];

      // Part 1 (continuation: empty label) starts with second byte of ▽ (0x26),
      // then 中島健人 (0x43,0x66 0x45,0x67 0x37,0x72 0x3f,0x4d), × (0x21,0x5f),
      // MSZ (0x89), and "King" in GR (0xCB 0xE9 0xEE 0xE7) relying on LS1R from part 0!
      const part1Value = [
        0x26, // Second byte of ▽
        0x43, 0x66, // 中
        0x45, 0x67, // 島
        0x37, 0x72, // 健
        0x3f, 0x4d, // 人
        0x21, 0x5f, // ×
        0x89, // MSZ
        0xcb, 0xe9, 0xee, 0xe7, // "King" in GR (G1 alnum)
      ];

      final descriptors = <int>[
        ..._extDescriptor(
          number: 0,
          lastNumber: 1,
          items: [(label: labelBytes, value: part0Value)],
        ),
        ..._extDescriptor(
          number: 1,
          lastNumber: 1,
          items: [(label: const [], value: part1Value)],
        ),
      ];

      final raw = _buildEitSection(
        serviceId: ch.serviceId,
        networkId: ch.networkId,
        tsId: ch.transportStreamId,
        tableId: 0x58,
        freeCaMode: false,
        descriptors: descriptors,
      );

      final guide = parseEpgGuide(raw, const [ch], broadcastingType: 2);
      expect(guide.services, hasLength(1));
      final ev = guide.services.single.events.single;
      expect(ev.description, 'A▽中島健人×King');
    });

    test('decodeAribB24 does not swallow a trailing control byte after an orphaned 2-byte lead', () {
      // Orphaned lead byte 0x5f immediately followed by MSZ (0x89) and LS1R (0x1b 0x7e) + GR 'A' (0xc1)
      final decoded = decodeAribB24(const [0x5f, 0x89, 0x1b, 0x7e, 0xc1]);
      expect(decoded, 'A');
    });
  });

  group('Paid broadcast (free_CA_mode) parsing, caching & resolution', () {
    const paidCh = Channel(
      broadcastingType: 3,
      networkId: 4,
      transportStreamId: 17489,
      serviceId: 191,
      serviceType: 1,
      channelNumber: 191,
      serviceName: 'WOWOWプライム',
      freeCaMode: true,
    );

    test('parses EIT free_CA_mode bit for both paid (1) and free (0) events', () {
      final paidBytes = _buildEitSection(
        serviceId: paidCh.serviceId,
        networkId: paidCh.networkId,
        tsId: paidCh.transportStreamId,
        tableId: 0x50,
        freeCaMode: true,
        eventId: 1,
        descriptors: const [],
      );
      final freeBytes = _buildEitSection(
        serviceId: paidCh.serviceId,
        networkId: paidCh.networkId,
        tsId: paidCh.transportStreamId,
        tableId: 0x50,
        freeCaMode: false,
        eventId: 2,
        descriptors: const [],
      );

      final combined = Uint8List.fromList([...paidBytes, ...freeBytes]);
      final guide = parseEpgGuide(combined, const [paidCh], broadcastingType: 3);
      final events = guide.services.single.events;
      expect(events, hasLength(2));
      expect(events.firstWhere((e) => e.eventId == 1).freeCaMode, isTrue);
      expect(events.firstWhere((e) => e.eventId == 2).freeCaMode, isFalse);
    });

    test('Channel.fromJson and ChannelCache preserve freeCAMode', () async {
      final parsed = Channel.fromJson({
        'networkId': 4,
        'transportStreamId': 17489,
        'serviceId': 191,
        'serviceType': 1,
        'channelNumber': 191,
        'serviceName': 'WOWOWプライム',
        'freeCAMode': 1,
      }, broadcastingType: 3);
      expect(parsed.freeCaMode, isTrue);

      final kv = _MemKv();
      final cache = ChannelCache(kv);
      await cache.save('192.0.2.1', 3, [parsed]);
      final loaded = await cache.load('192.0.2.1', 3);
      expect(loaded?.single.freeCaMode, isTrue);
    });

    test('EpgGuideCache round-trips freeCaMode and handles legacy null entries', () async {
      final kv = _MemKv();
      final cache = EpgGuideCache(kv);
      final evPaid = EpgEvent(
        eventId: 10,
        start: DateTime.utc(2026, 12, 25, 10),
        duration: const Duration(hours: 1),
        title: '有料番組',
        freeCaMode: true,
      );
      final evFree = EpgEvent(
        eventId: 11,
        start: DateTime.utc(2026, 12, 25, 11),
        duration: const Duration(hours: 1),
        title: '無料枠',
        freeCaMode: false,
      );
      final evLegacy = EpgEvent(
        eventId: 12,
        start: DateTime.utc(2026, 12, 25, 12),
        duration: const Duration(hours: 1),
        title: '旧キャッシュ番組',
      );
      await cache.save(
        '192.0.2.1',
        3,
        EpgGuide(
          broadcastingType: 3,
          services: [
            EpgServiceGuide(
              channel: paidCh,
              events: [evPaid, evFree, evLegacy],
            ),
          ],
        ),
      );
      final loaded = await cache.load('192.0.2.1', 3);
      final list = loaded[paidCh.serviceId]!;
      expect(list.firstWhere((e) => e.eventId == 10).freeCaMode, isTrue);
      expect(list.firstWhere((e) => e.eventId == 11).freeCaMode, isFalse);
      expect(list.firstWhere((e) => e.eventId == 12).freeCaMode, isNull);
    });

    test('isPaidBroadcastEvent honours [無], [料]/[PPV], per-event freeCaMode, then channel fallback', () {
      final start = DateTime.utc(2026, 12, 25, 10);
      const dur = Duration(hours: 1);

      // [無] overrides everything
      expect(
        isPaidBroadcastEvent(
          EpgEvent(eventId: 1, start: start, duration: dur, title: '[無]無料放送', freeCaMode: true),
          channel: paidCh,
        ),
        isFalse,
      );
      // [料] / [PPV] marks paid even if freeCaMode is false
      expect(
        isPaidBroadcastEvent(
          EpgEvent(eventId: 2, start: start, duration: dur, title: '[料]特番', freeCaMode: false),
        ),
        isTrue,
      );
      expect(
        isPaidBroadcastEvent(
          EpgEvent(eventId: 3, start: start, duration: dur, title: '[PPV]ライブ', freeCaMode: false),
        ),
        isTrue,
      );
      // Per-event false overrides paid channel
      expect(
        isPaidBroadcastEvent(
          EpgEvent(eventId: 4, start: start, duration: dur, title: '無料開放', freeCaMode: false),
          channel: paidCh,
        ),
        isFalse,
      );
      // Per-event true
      expect(
        isPaidBroadcastEvent(
          EpgEvent(eventId: 5, start: start, duration: dur, title: '映画', freeCaMode: true),
        ),
        isTrue,
      );
      // Legacy null falls back to channel.freeCaMode
      expect(
        isPaidBroadcastEvent(
          EpgEvent(eventId: 6, start: start, duration: dur, title: '旧キャッシュ'),
          channel: paidCh,
        ),
        isTrue,
      );
    });
  });

  group('Time-band gradients and latest-band reservation colour calculation', () {
    test('epgReservedBandHourJst selects latest covered band using end - 1s', () {
      // 16:30..23:10 JST -> 23:09:59 -> hour 23 (21..23 magenta band)
      final msteStart = DateTime.utc(2026, 12, 25, 7, 30);
      final msteEnd = DateTime.utc(2026, 12, 25, 14, 10);
      expect(epgReservedBandHourJst(msteStart, msteEnd), 23);

      // 17:00..18:00 JST -> 17:59:59 -> hour 17 (15..17 red-orange band, NOT 18)
      final exactStart = DateTime.utc(2026, 12, 25, 8, 0);
      final exactEnd = DateTime.utc(2026, 12, 25, 9, 0);
      expect(epgReservedBandHourJst(exactStart, exactEnd), 17);

      // 23:30..00:30 JST (cross midnight) -> 00:29:59 -> hour 0 (0..2 green band)
      final crossStart = DateTime.utc(2026, 12, 25, 14, 30);
      final crossEnd = DateTime.utc(2026, 12, 25, 15, 30);
      expect(epgReservedBandHourJst(crossStart, crossEnd), 0);
    });

    test('epgHourRulerGradient mirrors left and right horizontal directions', () {
      final left = epgHourRulerGradient(16, isLeft: true);
      final right = epgHourRulerGradient(16, isLeft: false);
      expect(left.begin, Alignment.centerLeft);
      expect(left.end, Alignment.centerRight);
      expect(right.begin, Alignment.centerRight);
      expect(right.end, Alignment.centerLeft);
      expect(left.colors, right.colors);
    });
  });

  group('Visual badge widgets', () {
    testWidgets('EpgMinuteBox, EpgPaidBroadcastBadge, and recording corner badge render cleanly', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: const [
                EpgMinuteBox(
                  minuteText: '30',
                  backgroundColor: Color(0xFFE66030),
                ),
                BroadcastTitleLine(
                  rawTitle: '[初][映]キネマの神様[SS][字]',
                  isPaid: true,
                  outlineOrangeBadges: true,
                ),
                BroadcastTitleHeading(
                  rawTitle: '有料ライブ特番[字]',
                  isPaid: true,
                ),
                TorneDoubleRimDialog(
                  showReservedClockBadge: true,
                  isRecordingBadge: true,
                  child: Text('録画中テスト'),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('30'), findsOneWidget);
      expect(find.byType(EpgPaidBroadcastBadge), findsNWidgets(2));
      expect(find.text('¥'), findsNWidgets(2));
      expect(
        tester.widget<TorneReservedCornerBadge>(
          find.byType(TorneReservedCornerBadge),
        ).isRecording,
        isTrue,
      );

      // Minute box is strictly square (1:1)
      final minuteSize = tester.getSize(find.byType(EpgMinuteBox));
      expect(minuteSize.width, closeTo(minuteSize.height, 0.01));

      // Orange outline single-char badges are strictly square with sharp corners (no borderRadius)
      final attrBox = tester.getSize(
        find.byWidgetPredicate(
          (w) => w is EpgAttributeMiniBadge && w.label == '字' && w.torneAccent,
        ),
      );
      expect(attrBox.width, closeTo(attrBox.height, 0.01));
    });
  });

  group('High-contrast minute colours & multi-channel station merging', () {
    test('epgMinuteBoxColor returns high-contrast colours for each 3-hour band', () {
      expect(epgMinuteBoxColor(16), const Color(0xFFF42A04));
      expect(epgMinuteBoxColor(19), const Color(0xFF4A24BA));
      expect(epgMinuteBoxColor(22), const Color(0xFF8E0072));
      expect(epgMinuteBoxColor(1), const Color(0xFF1F7508));
    });

    test('areSameStationMultiChannels merges same-station subchannels without merging WOWOW/BS10', () {
      const nhk1 = Channel(
        broadcastingType: 2,
        networkId: 32000,
        transportStreamId: 32000,
        serviceId: 1024,
        serviceType: 1,
        channelNumber: 11,
        serviceName: 'NHK総合1',
      );
      const nhk2 = Channel(
        broadcastingType: 2,
        networkId: 32000,
        transportStreamId: 32000,
        serviceId: 1025,
        serviceType: 1,
        channelNumber: 12,
        serviceName: 'NHK総合2',
      );
      const etv1 = Channel(
        broadcastingType: 2,
        networkId: 32001,
        transportStreamId: 32001,
        serviceId: 1032,
        serviceType: 1,
        channelNumber: 21,
        serviceName: 'NHK Eテレ1',
      );
      expect(areSameStationMultiChannels(nhk1, nhk2), isTrue);
      expect(areSameStationMultiChannels(nhk1, etv1), isFalse);

      const bs101 = Channel(
        broadcastingType: 3,
        networkId: 4,
        transportStreamId: 16625,
        serviceId: 101,
        serviceType: 1,
        channelNumber: 101,
        serviceName: 'NHK BS',
      );
      const bs102 = Channel(
        broadcastingType: 3,
        networkId: 4,
        transportStreamId: 16625,
        serviceId: 102,
        serviceType: 1,
        channelNumber: 102,
        serviceName: 'NHK BS2',
      );
      const wowow1 = Channel(
        broadcastingType: 3,
        networkId: 4,
        transportStreamId: 17489,
        serviceId: 191,
        serviceType: 1,
        channelNumber: 191,
        serviceName: 'WOWOWプライム',
      );
      const wowow2 = Channel(
        broadcastingType: 3,
        networkId: 4,
        transportStreamId: 17489,
        serviceId: 192,
        serviceType: 1,
        channelNumber: 192,
        serviceName: 'WOWOWライブ',
      );
      expect(areSameStationMultiChannels(bs101, bs102), isTrue);
      expect(areSameStationMultiChannels(wowow1, wowow2), isFalse);

      final services = [
        const EpgServiceGuide(channel: nhk1, events: []),
        const EpgServiceGuide(channel: nhk2, events: []),
        const EpgServiceGuide(channel: etv1, events: []),
      ];
      final expanded = expandColRangeForMultiChannelGroups(services, 1, 2);
      expect(expanded.startCol, 0);
      expect(expanded.endCol, 2);
    });

    test('canMergeSimulcastSubchannelSlot handles empty subchannel slots, title matches, and split programmes', () {
      final base = DateTime.utc(2026, 12, 25, 9, 0);
      final mainEv = EpgEvent(
        eventId: 1,
        start: base,
        duration: const Duration(hours: 1),
        title: 'NHKニュース7[二][字]',
      );

      // 1. ARIB empty simulcast slot (no events on subchannel)
      expect(
        canMergeSimulcastSubchannelSlot(mainEvent: mainEv, subEvents: const []),
        isTrue,
      );

      // 2. Untitled filler event on subchannel
      expect(
        canMergeSimulcastSubchannelSlot(
          mainEvent: mainEv,
          subEvents: [
            EpgEvent(
              eventId: 2,
              start: base,
              duration: const Duration(hours: 1),
              title: '   ',
            ),
          ],
        ),
        isTrue,
      );

      // 3. Matching clean title with badge variation & <=2min offset
      expect(
        canMergeSimulcastSubchannelSlot(
          mainEvent: mainEv,
          subEvents: [
            EpgEvent(
              eventId: 3,
              start: base.add(const Duration(minutes: 1)),
              duration: const Duration(minutes: 59),
              title: 'NHKニュース7[字]',
            ),
          ],
        ),
        isTrue,
      );

      // 4. Different programme on subchannel -> must stay split
      expect(
        canMergeSimulcastSubchannelSlot(
          mainEvent: mainEv,
          subEvents: [
            EpgEvent(
              eventId: 4,
              start: base,
              duration: const Duration(hours: 1),
              title: 'サブチャンネル別編成スポーツ中継',
            ),
          ],
        ),
        isFalse,
      );

      // 5. Multiple split programmes during the slot -> must stay split
      expect(
        canMergeSimulcastSubchannelSlot(
          mainEvent: mainEv,
          subEvents: [
            EpgEvent(
              eventId: 5,
              start: base,
              duration: const Duration(minutes: 30),
              title: 'NHKニュース7',
            ),
            EpgEvent(
              eventId: 6,
              start: base.add(const Duration(minutes: 30)),
              duration: const Duration(minutes: 30),
              title: 'サブ編成後半',
            ),
          ],
        ),
        isFalse,
      );

      // 6. Start/end offset exceeding 2 minutes -> must stay split
      expect(
        canMergeSimulcastSubchannelSlot(
          mainEvent: mainEv,
          subEvents: [
            EpgEvent(
              eventId: 7,
              start: base.add(const Duration(minutes: 5)),
              duration: const Duration(minutes: 55),
              title: 'NHKニュース7',
            ),
          ],
        ),
        isFalse,
      );
    });
  });

  group('Phase 3 typography, subchannel tab, and rotating rainbow focus frame', () {
    test('appProgramTitleTextStyle tightens tracking only when title font mode is active', () {
      final tightened = appProgramTitleTextStyle(const TextStyle(fontSize: 14), true);
      expect(tightened.fontFamily, appTitleFontFamily);
      expect(tightened.letterSpacing, -0.6);

      final custom = appProgramTitleTextStyle(
        const TextStyle(fontSize: 14, letterSpacing: 0.2),
        true,
      );
      expect(custom.letterSpacing, 0.2);

      final classic = appProgramTitleTextStyle(const TextStyle(fontSize: 14), false);
      expect(classic.letterSpacing, isNull);
    });

    testWidgets('TorneDarkTab distinguishes subchannel lighter metallic surface and TorneEpgRainbowFocusBox animates cleanly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                TorneDarkTab(
                  width: 90,
                  height: 24,
                  isSubchannel: false,
                  child: Text('メイン局'),
                ),
                TorneDarkTab(
                  width: 90,
                  height: 24,
                  isSubchannel: true,
                  child: Text('サブ局'),
                ),
                TorneEpgRainbowFocusBox(
                  child: SizedBox(width: 120, height: 60, child: Text('選択枠')),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('メイン局'), findsOneWidget);
      expect(find.text('サブ局'), findsOneWidget);
      expect(find.text('選択枠'), findsOneWidget);

      // Verify disableAnimations stops rotation cleanly so pumpAndSettle completes
      await tester.pumpWidget(
        const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: TorneEpgRainbowFocusBox(
                child: SizedBox(width: 120, height: 60, child: Text('静止枠')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('静止枠'), findsOneWidget);
    });

    test('applyEpgZoomRubberBand preserves in-range zoom 1:1 and smoothly resists past MAX/MIN', () {
      // Strictly 1:1 inside [epgMinZoomScale, epgMaxZoomScale]
      expect(applyEpgZoomRubberBand(epgMinZoomScale), epgMinZoomScale);
      expect(applyEpgZoomRubberBand(1.0), 1.0);
      expect(applyEpgZoomRubberBand(epgMaxZoomScale), epgMaxZoomScale);

      // Gentle damped overscale past MAX
      final over1 = applyEpgZoomRubberBand(epgMaxZoomScale + 0.30);
      final over2 = applyEpgZoomRubberBand(epgMaxZoomScale + 1.20);
      expect(over1, greaterThan(epgMaxZoomScale));
      expect(over1, lessThan(epgMaxZoomScale + 0.30));
      expect(over2, greaterThan(over1));
      expect(over2, lessThan(epgMaxZoomScale + 0.30));

      // Gentle damped underscale past MIN
      final under1 = applyEpgZoomRubberBand(epgMinZoomScale - 0.15);
      final under2 = applyEpgZoomRubberBand(epgMinZoomScale - 0.40);
      expect(under1, lessThan(epgMinZoomScale));
      expect(under1, greaterThan(epgMinZoomScale - 0.15));
      expect(under2, lessThan(under1));
      expect(under2, greaterThan(epgMinZoomScale - 0.11));
    });
  });
}
