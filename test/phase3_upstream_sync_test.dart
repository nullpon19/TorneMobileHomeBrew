import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tmhb/app/debug_log.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/format.dart';
import 'package:tmhb/ui/player_audio_policy.dart';
import 'package:tmhb/ui/player_chapter_policy.dart';
import 'package:tmhb/ui/player_deinterlace_policy.dart';
import 'package:tmhb/ui/player_seek_preview.dart';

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

Uint8List _buildThumbnailMapPayload(List<int> ptsUnits) {
  final bytes = Uint8List(4 + ptsUnits.length * 4);
  final bd = ByteData.sublistView(bytes);
  bd.setUint32(0, ptsUnits.length, Endian.big);
  for (var i = 0; i < ptsUnits.length; i++) {
    bd.setUint32(4 + i * 4, ptsUnits[i], Endian.big);
  }
  return bytes;
}

void main() {
  group('PlaybackQuality 3-way selection & legacy migration', () {
    const resDr = TitleRes(
      url: 'http://nasne/content?quality=dr',
      protocolInfo: 'http-get:*:video/mpeg:*',
      quality: 'dr',
    );
    const resX3 = TitleRes(
      url: 'http://nasne/content?quality=x3',
      protocolInfo: 'http-get:*:video/mpeg:*',
      quality: 'x3',
    );
    const resMobile = TitleRes(
      url: 'http://nasne/content?quality=mobile',
      protocolInfo: 'http-get:*:video/mpeg:*',
      quality: 'mobile',
    );
    const resUnnamed = TitleRes(
      url: 'http://nasne/content',
      protocolInfo: 'http-get:*:video/mpeg:*',
    );

    test('parses explicit and legacy values', () {
      expect(parsePlaybackQuality('dr'), PlaybackQuality.dr);
      expect(parsePlaybackQuality('x3'), PlaybackQuality.x3);
      expect(parsePlaybackQuality('mobile'), PlaybackQuality.mobile);
      expect(parsePlaybackQuality('other'), isNull);
      expect(playbackQualityFromLegacyUseMobile('true'), PlaybackQuality.mobile);
      expect(playbackQualityFromLegacyUseMobile('false'), PlaybackQuality.dr);
      expect(playbackQualityFromLegacyUseMobile(null), isNull);
    });

    test('selects DR / x3 / mobile and falls back gracefully', () {
      const allThree = [resDr, resX3, resMobile];
      expect(allThree.availableQualities, [
        PlaybackQuality.dr,
        PlaybackQuality.x3,
        PlaybackQuality.mobile,
      ]);
      expect(allThree.resForPreferredQuality(PlaybackQuality.x3), resX3);
      expect(allThree.resForPreferredQuality(PlaybackQuality.mobile), resMobile);

      const drAndMobile = [resDr, resMobile];
      expect(drAndMobile.effectiveQuality(PlaybackQuality.x3), PlaybackQuality.dr);
      expect(drAndMobile.resForPreferredQuality(PlaybackQuality.x3), resDr);

      const unnamedOnly = [resUnnamed];
      expect(unnamedOnly.availableQualities, [PlaybackQuality.dr]);
      expect(unnamedOnly.qualityLabel(PlaybackQuality.dr), '元画質');
      expect(unnamedOnly.resForPreferredQuality(PlaybackQuality.mobile), resUnnamed);
    });

    test('migrates legacy firetv_default_use_mobile and writes both keys', () async {
      final kv = _MemKv()..data['firetv_default_use_mobile'] = 'true';
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(container.dispose);

      expect(container.read(playbackQualityChoiceProvider), PlaybackQuality.dr);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(playbackQualityChoiceProvider),
        PlaybackQuality.mobile,
      );

      await container
          .read(playbackQualityChoiceProvider.notifier)
          .set(PlaybackQuality.x3);
      expect(kv.data['playback_quality'], 'x3');
      expect(kv.data['firetv_default_use_mobile'], 'false');
      expect(container.read(playbackQualityProvider), isFalse);
    });
  });

  group('DeinterlaceMode', () {
    test('parses modes and maps to mpv property values', () {
      expect(parseDeinterlaceMode('off'), DeinterlaceMode.off);
      expect(parseDeinterlaceMode('auto'), DeinterlaceMode.auto);
      expect(parseDeinterlaceMode('on'), DeinterlaceMode.on);
      expect(parseDeinterlaceMode('invalid'), DeinterlaceMode.auto);

      expect(deinterlacePropertyFor(DeinterlaceMode.off), 'no');
      expect(deinterlacePropertyFor(DeinterlaceMode.auto), 'auto');
      expect(deinterlacePropertyFor(DeinterlaceMode.on), 'yes');
    });

    test('provider loads persisted mode and updates store', () async {
      final kv = _MemKv()..data['video_deinterlace_mode'] = 'on';
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(container.dispose);

      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.auto);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.on);

      await container
          .read(deinterlaceModeProvider.notifier)
          .set(DeinterlaceMode.off);
      expect(kv.data['video_deinterlace_mode'], 'off');
      expect(container.read(deinterlaceModeProvider), DeinterlaceMode.off);
    });
  });

  group('Live audio startup recovery & Android 9 options', () {
    test('recognizes live audio packet errors', () {
      expect(isLiveAudioPacketError('Error decoding audio.'), isTrue);
      expect(isLiveAudioPacketError(' Error decoding audio '), isTrue);
      expect(isLiveAudioPacketError('http 503 service unavailable'), isFalse);
    });

    test('holds startup audio errors within window and escalates after timeout', () {
      final t0 = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final recovery = LiveAudioStartupRecovery();

      expect(
        recovery.onError(
          'Error decoding audio.',
          live: true,
          alreadyPlaying: false,
          now: t0,
        ),
        LiveAudioStartupDecision.hold,
      );
      expect(recovery.pending, isTrue);

      // Once playback starts, pending recovery resolves cleanly.
      expect(recovery.onPlaybackStarted(), isTrue);
      expect(recovery.pending, isFalse);
      expect(
        recovery.onError(
          'Error decoding audio.',
          live: true,
          alreadyPlaying: true,
          now: t0.add(const Duration(seconds: 2)),
        ),
        LiveAudioStartupDecision.notApplicable,
      );

      // After reset, window expiry surfaces the error.
      recovery.reset();
      expect(
        recovery.onError(
          'Error decoding audio.',
          live: true,
          alreadyPlaying: false,
          now: t0,
        ),
        LiveAudioStartupDecision.hold,
      );
      expect(
        recovery.onError(
          'Error decoding audio.',
          live: true,
          alreadyPlaying: false,
          now: t0.add(liveAudioStartupRecoveryWindow),
        ),
        LiveAudioStartupDecision.surface,
      );
      expect(recovery.onWindowExpired(), isFalse);
    });

    test('applies Android 9 live audio options only on handheld API 28 live', () {
      expect(
        android9LiveAudioOptions(
          isAndroid: true,
          live: true,
          tvVariant: false,
          androidSdkInt: 28,
        ),
        isNotEmpty,
      );
      expect(
        android9LiveAudioOptions(
          isAndroid: true,
          live: true,
          tvVariant: true,
          androidSdkInt: 28,
        ),
        isEmpty,
      );
      expect(
        android9LiveAudioOptions(
          isAndroid: true,
          live: false,
          tvVariant: false,
          androidSdkInt: 28,
        ),
        isEmpty,
      );
      expect(
        android9LiveAudioOptions(
          isAndroid: true,
          live: true,
          tvVariant: false,
          androidSdkInt: 30,
        ),
        isEmpty,
      );
    });
  });

  group('ChapterSeekCoalescer', () {
    test('coalesces rapid presses into a single final target seek', () async {
      final committed = <Duration>[];
      final coalescer = ChapterSeekCoalescer(
        committed.add,
        delay: const Duration(milliseconds: 25),
      );
      addTearDown(coalescer.cancel);

      coalescer.request(const Duration(seconds: 30));
      coalescer.request(const Duration(seconds: 60));
      coalescer.request(const Duration(seconds: 90));
      expect(committed, isEmpty);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(committed, [const Duration(seconds: 90)]);
    });

    test('cancel suppresses pending seek', () async {
      final committed = <Duration>[];
      final coalescer = ChapterSeekCoalescer(
        committed.add,
        delay: const Duration(milliseconds: 25),
      );
      coalescer.request(const Duration(seconds: 30));
      coalescer.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(committed, isEmpty);
    });
  });

  group('Seek-bar thumbnail preview', () {
    test('parseThumbnailMap unwraps 2^24 PTS wrap-around', () {
      const wrap = 1 << 24;
      final payload = _buildThumbnailMapPayload([
        wrap - 1000,
        1639, // wrapped forward by 2639 units (~15s)
        4278, // +2639 units (~30s)
      ]);
      final positions = parseThumbnailMap(payload);
      expect(positions.length, 3);
      expect(positions[0], Duration.zero);
      expect(positions[1].inSeconds, 15);
      expect(positions[2].inSeconds, 30);
    });

    test('thumbnailEntryForPosition picks nearest entry with earlier tie-break', () {
      final positions = [
        Duration.zero,
        const Duration(seconds: 15),
        const Duration(seconds: 30),
      ];
      expect(thumbnailEntryForPosition(const [], Duration.zero), isNull);
      expect(thumbnailEntryForPosition(positions, Duration.zero), 0);
      expect(thumbnailEntryForPosition(positions, const Duration(seconds: 7)), 0);
      expect(
        thumbnailEntryForPosition(positions, const Duration(milliseconds: 7500)),
        0,
      );
      expect(thumbnailEntryForPosition(positions, const Duration(seconds: 8)), 1);
      expect(thumbnailEntryForPosition(positions, const Duration(seconds: 99)), 2);
    });

    test('SeekPreviewController coalesces latest request and enforces LRU cap', () async {
      final firstCompleter = Completer<Uint8List?>();
      final fetchedEntries = <int>[];
      final source = SeekThumbnailSource(
        loadMap: () async => [
          for (var i = 0; i < 30; i++) Duration(seconds: i * 15),
        ],
        loadEntry: (entry) {
          fetchedEntries.add(entry);
          if (entry == 1) return firstCompleter.future;
          return Future.value(Uint8List.fromList([entry]));
        },
      );
      final controller = SeekPreviewController(source);
      final map = await controller.ensureMap();
      expect(map.length, 30);

      final f1 = controller.entryImage(1);
      final f2 = controller.entryImage(2);
      final f3 = controller.entryImage(3);
      // f2 was superseded by f3 while f1 was in flight.
      expect(await f2, isNull);

      firstCompleter.complete(Uint8List.fromList([1]));
      expect(await f1, Uint8List.fromList([1]));
      expect(await f3, Uint8List.fromList([3]));
      expect(fetchedEntries, [1, 3]);

      // Fill beyond cacheCap (24) and confirm earliest untouched entries evict.
      for (var i = 4; i < 30; i++) {
        await controller.entryImage(i);
      }
      expect(controller.cachedEntry(1), isNull);
      expect(controller.cachedEntry(29), isNotNull);
    });

    test('formatPlaybackPosition and layout helpers clamp cleanly', () {
      expect(formatPlaybackPosition(const Duration(seconds: 65)), '01:05');
      expect(
        formatPlaybackPosition(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
      expect(seekPreviewCardLeft(thumbX: 0, areaWidth: 400), 8.0);
      expect(
        seekPreviewCardLeft(thumbX: 400, areaWidth: 400),
        400 - SeekPreviewCard.width - 8,
      );
      expect(
        seekPreviewTarget(
          x: 50,
          left: 0,
          right: 100,
          duration: const Duration(seconds: 200),
        ),
        const Duration(seconds: 100),
      );
    });

    testWidgets('SeekPreviewCard renders timestamp plate without image', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SeekPreviewCard(
              image: null,
              position: Duration(minutes: 12, seconds: 34),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('seek-preview-card')), findsOneWidget);
      expect(find.text('12:34'), findsOneWidget);
    });

    test('DiagCategory.seekPreview has Japanese label and is enabled by default', () {
      expect(diagCategoryLabel(DiagCategory.seekPreview), isNotEmpty);
      expect(
        const DebugSettings().categories.contains(DiagCategory.seekPreview),
        isTrue,
      );
    });
  });
}
