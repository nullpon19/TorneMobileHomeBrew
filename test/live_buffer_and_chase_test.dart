/// Phase 1 (live pre-buffer latch, startup preload race, ring log, proxy retry)
/// and Phase 2 (chase playback retention policy, instability detector, chase
/// TimeSeekRange proxy reconnect, TS aligner duration) regression tests.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tmhb/app/bootstrap.dart';
import 'package:tmhb/app/debug_log.dart';
import 'package:tmhb/app/log_share.dart';
import 'package:tmhb/app/playback_event_ring_log.dart';
import 'package:tmhb/app/providers.dart';
import 'package:tmhb/core/core.dart';
import 'package:tmhb/ui/live_chase_policy.dart';
import 'package:tmhb/ui/player_cache_policy.dart';
import 'package:tmhb/ui/player_error_policy.dart';
import 'package:tmhb/ui/player_screen.dart';
import 'package:tmhb/ui/recording_stop_action.dart';

class _FakeLiveJikkyoConn implements JikkyoLiveConnection {
  @override
  bool get isConnected => true;

  @override
  Future<void> dispose() async {}
}

class _FakeLiveJikkyoClient implements JikkyoClient {
  void Function(JikkyoComment comment)? _onComment;
  void Function(bool connected)? _onConnectionChanged;

  void emit(JikkyoComment c) => _onComment?.call(c);
  void setConnected(bool v) => _onConnectionChanged?.call(v);

  @override
  Future<Map<String, JikkyoChannelLiveInfo>> fetchChannelsInfo({
    bool forceRefresh = false,
  }) async => const {};

  @override
  Future<List<JikkyoComment>> fetchKakolog({
    required String jkId,
    required DateTime startTime,
    required DateTime endTime,
  }) async => const [];

  @override
  JikkyoLiveConnection connectLive({
    required String jkId,
    required void Function(JikkyoComment comment) onComment,
    void Function(bool connected)? onConnectionChanged,
  }) {
    _onComment = onComment;
    _onConnectionChanged = onConnectionChanged;
    return _FakeLiveJikkyoConn();
  }

  @override
  void dispose() {}
}

class _FakeSoapTransport implements SoapTransport {
  _FakeSoapTransport(this.onCall);

  final Future<SoapResponse> Function(
    Uri controlUrl,
    String serviceType,
    String action,
    Map<String, String> args,
  )
  onCall;

  @override
  Duration get timeout => const Duration(seconds: 20);

  @override
  Future<SoapResponse> call({
    required Uri controlUrl,
    required String serviceType,
    required String action,
    Map<String, String> args = const {},
  }) => onCall(controlUrl, serviceType, action, args);
}

Uint8List _buildSyntheticTsChunk({
  required int packetCount,
  int startPts90k = 90000,
  int step90k = 3000,
}) {
  const pktSize = 188;
  final out = Uint8List(packetCount * pktSize);
  for (var i = 0; i < packetCount; i++) {
    final base = i * pktSize;
    out[base] = 0x47;
    out[base + 1] = 0x41; // PUSI + PID 0x100
    out[base + 2] = 0x00;
    out[base + 3] = 0x10; // payload only
    // PES header with PTS only
    out[base + 4] = 0x00;
    out[base + 5] = 0x00;
    out[base + 6] = 0x01;
    out[base + 7] = 0xE0; // video stream
    out[base + 8] = 0x00;
    out[base + 9] = 0x00;
    out[base + 10] = 0x80;
    out[base + 11] = 0x80; // PTS flag
    out[base + 12] = 0x05;
    final pts = (startPts90k + i * step90k) & 0x1FFFFFFFF;
    out[base + 13] = 0x21 | (((pts >> 30) & 0x07) << 1);
    out[base + 14] = (pts >> 22) & 0xFF;
    out[base + 15] = 0x01 | (((pts >> 15) & 0x7F) << 1);
    out[base + 16] = (pts >> 7) & 0xFF;
    out[base + 17] = 0x01 | ((pts & 0x7F) << 1);
  }
  return out;
}

Future<List<int>> _readAllBytes(HttpClientResponse response) async {
  final out = <int>[];
  await for (final chunk in response) {
    out.addAll(chunk);
  }
  return out;
}

void main() {
  group('Startup playback settings preload (race elimination)', () {
    test('loadInitialPlaybackSettings restores buffer & retention synchronously into container', () async {
      final dir = await Directory.systemTemp.createTemp('tmhb_preload_test');
      addTearDown(() => dir.delete(recursive: true));

      final kv = JsonFileKeyValueStore(File('${dir.path}/$keyValueFileName'));
      await kv.write(LiveBufferSecondsNotifier.storageKey, '180');
      await kv.write(RecordedBufferSecondsNotifier.storageKey, '600');
      await kv.write(RecordedPreBufferWaitSecondsNotifier.storageKey, '180');
      await kv.write(
        ChaseRecordingRetentionPolicyNotifier.storageKey,
        ChaseRecordingRetentionPolicy.autoDelete.storageValue,
      );

      final preloaded = await loadInitialPlaybackSettings(dir);
      expect(preloaded.liveBufferSeconds, 180);
      expect(preloaded.recordedBufferSeconds, 600);
      expect(preloaded.recordedPreBufferWaitSeconds, 180);
      expect(
        preloaded.chaseRetentionPolicy,
        ChaseRecordingRetentionPolicy.autoDelete,
      );

      final container = fileStoreContainer(
        dir,
        initialPlaybackSettings: preloaded,
      );
      addTearDown(container.dispose);

      // Immediate synchronous read must return 180 (not 0).
      expect(container.read(liveBufferSecondsProvider), 180);
      expect(container.read(recordedBufferSecondsProvider), 600);
      expect(container.read(recordedPreBufferWaitSecondsProvider), 180);
      expect(
        container.read(chaseRecordingRetentionPolicyProvider),
        ChaseRecordingRetentionPolicy.autoDelete,
      );
    });

    test('loadInitialPlaybackSettings defaults invalid/missing entries safely', () async {
      final dir = await Directory.systemTemp.createTemp('tmhb_preload_def');
      addTearDown(() => dir.delete(recursive: true));

      final kv = JsonFileKeyValueStore(File('${dir.path}/$keyValueFileName'));
      await kv.write(LiveBufferSecondsNotifier.storageKey, '9999');
      await kv.write(ChaseRecordingRetentionPolicyNotifier.storageKey, 'bad');

      final preloaded = await loadInitialPlaybackSettings(dir);
      expect(preloaded.liveBufferSeconds, defaultLiveBufferSeconds);
      expect(preloaded.recordedBufferSeconds, defaultRecordedBufferSeconds);
      expect(
        preloaded.chaseRetentionPolicy,
        ChaseRecordingRetentionPolicy.ask,
      );
    });
  });

  group('Always-on PlaybackEventRingLog', () {
    test('writes bounded ring log under debug_logs and survives FileDebugLogSink pruning', () async {
      final dir = await Directory.systemTemp.createTemp('tmhb_ringlog_test');
      addTearDown(() => dir.delete(recursive: true));

      final ring = PlaybackEventRingLog(dir, maxLines: 5, maxBytes: 4096);
      for (var i = 0; i < 8; i++) {
        ring.record('open', {'seq': i, 'target': 180});
      }
      await ring.flush();

      final content = await ring.logFile.readAsString();
      final lines = content.trim().split('\n');
      expect(lines, hasLength(5));
      expect(lines.first, contains('seq=3'));
      expect(lines.last, contains('seq=7'));

      final debugSink = FileDebugLogSink(
        dir,
        maxFiles: 1,
        maxFileBytes: 120,
        maxTotalBytes: 1 << 20,
      );
      for (var i = 0; i < 12; i++) {
        debugSink.write(DiagCategory.playback, 'debug entry $i ${'a' * 30}');
      }
      await debugSink.flush();

      expect(await ring.logFile.exists(), isTrue);
      final collected = await collectDebugLogFiles(dir);
      expect(
        collected.any((f) => f.path.endsWith('playback_events.log')),
        isTrue,
      );
    });
  });

  group('Pre-buffer latch anti-15s-drop guard', () {
    test('does not latch pre-buffering early when position advances before target seconds', () {
      expect(
        shouldLatchInitialPlaybackStarted(
          hasVideoFrame: true,
          playingNow: true,
          buffering: false,
          positionAtFirstFrame: Duration.zero,
          currentPosition: const Duration(seconds: 15),
          preBufferTargetSeconds: 180,
          preBufferCurrentSeconds: 15.0,
        ),
        isFalse,
      );
      expect(
        shouldLatchInitialPlaybackStarted(
          hasVideoFrame: true,
          playingNow: true,
          buffering: false,
          positionAtFirstFrame: Duration.zero,
          currentPosition: const Duration(seconds: 180),
          preBufferTargetSeconds: 180,
          preBufferCurrentSeconds: 179.5,
        ),
        isTrue,
      );
      expect(
        shouldLatchInitialPlaybackStarted(
          hasVideoFrame: true,
          playingNow: true,
          buffering: true,
          preBufferTargetSeconds: 180,
          preBufferCurrentSeconds: 20.0,
          cacheFull: true,
        ),
        isTrue,
      );
    });
  });

  group('Chase playback policies & models', () {
    test('LiveInstabilityDetector triggers at threshold within sliding window and honors dismiss', () {
      final detector = LiveInstabilityDetector(
        window: const Duration(seconds: 90),
        threshold: 2,
      );
      final t0 = DateTime.utc(2026, 11, 28, 10, 0, 0);
      expect(detector.recordEvent(t0), isFalse);
      // Outside 90s window -> resets count to 1.
      expect(detector.recordEvent(t0.add(const Duration(seconds: 95))), isFalse);
      // Within 90s of previous -> triggers once.
      expect(
        detector.recordEvent(t0.add(const Duration(seconds: 120))),
        isTrue,
      );
      expect(detector.suggested, isTrue);
      // Subsequent event does not re-trigger.
      expect(
        detector.recordEvent(t0.add(const Duration(seconds: 125))),
        isFalse,
      );

      detector.reset();
      detector.dismiss();
      expect(detector.recordEvent(t0), isFalse);
      expect(detector.recordEvent(t0.add(const Duration(seconds: 5))), isFalse);
    });

    test('LiveInstabilityDetector default threshold is 4 and requires 3s sustained rebuffer', () {
      expect(kMinInstabilityRebufferDuration, const Duration(seconds: 3));
      final detector = LiveInstabilityDetector();
      expect(detector.window, const Duration(seconds: 90));
      expect(detector.threshold, 4);
      final t0 = DateTime.utc(2026, 12, 2, 22, 0, 0);
      expect(detector.recordEvent(t0), isFalse);
      expect(detector.recordEvent(t0.add(const Duration(seconds: 15))), isFalse);
      expect(detector.recordEvent(t0.add(const Duration(seconds: 30))), isFalse);
      expect(detector.recordEvent(t0.add(const Duration(seconds: 45))), isTrue);
    });

    test('PendingChaseCleanupEntry JSON encode/decode round-trips safely', () {
      final encoded = PendingChaseCleanupEntry.encodeList([
        const PendingChaseCleanupEntry(
          host: 'nasne-a.local',
          scheduleId: 'sched-1',
          titleId: 'title-1',
          createdAtIso: '2026-11-28T10:00:00Z',
        ),
      ]);
      final decoded = PendingChaseCleanupEntry.decodeList(encoded);
      expect(decoded, hasLength(1));
      expect(decoded.single.host, 'nasne-a.local');
      expect(decoded.single.scheduleId, 'sched-1');
      expect(decoded.single.titleId, 'title-1');
      expect(PendingChaseCleanupEntry.decodeList('not-json'), isEmpty);
    });

    test('findMatchingChaseRecordingItem excludes baseline IDs and extracts titleId', () {
      final matched = findMatchingChaseRecordingItem(
        [
          const DidlItem(
            id: '0/video/all/pvr?id=1001',
            parentId: '0/video/all',
            title: 'Old Recording',
            channelName: 'Station A',
            res: [
              TitleRes(
                url: 'http://example.invalid/pvr?id=1001&quality=mobile',
                protocolInfo: 'http-get:*:application/x-dtcp1:DLNA.ORG_OP=10',
                quality: 'mobile',
              ),
            ],
          ),
          const DidlItem(
            id: '0/video/all/pvr?id=1002',
            parentId: '0/video/all',
            title: 'New Chase Recording',
            channelName: 'Station B',
            date: '2026-11-28T10:01:00+09:00',
            res: [
              TitleRes(
                url: 'http://example.invalid/pvr?id=1002&quality=mobile',
                protocolInfo: 'http-get:*:application/x-dtcp1:DLNA.ORG_OP=10',
                quality: 'mobile',
              ),
            ],
          ),
        ],
        existingTitleIds: const {'1001'},
        expectedChannelName: 'Station B',
      );
      expect(matched, isNotNull);
      expect(matched!.titleId, '1002');
      expect(extractCanonicalTitleIdFromDidlId(matched.id), '1002');
    });

    test('findMatchingChaseRecordingItem matches new recording whose dc:date is programme start (>5m before startedAfter)', () {
      final matched = findMatchingChaseRecordingItem(
        [
          const DidlItem(
            id: '0/video/all/pvr?id=1003',
            parentId: '0/video/all',
            title: 'Mid-programme Chase',
            channelName: 'Station B',
            date: '2026-11-28T09:15:00+09:00',
            res: [
              TitleRes(
                url: 'http://example.invalid/pvr?id=1003&quality=mobile',
                protocolInfo: 'http-get:*:application/x-dtcp1:DLNA.ORG_OP=10',
                quality: 'mobile',
              ),
            ],
          ),
        ],
        existingTitleIds: const {'1001'},
        expectedChannelName: 'Station B',
        startedAfter: DateTime.parse('2026-11-28T10:00:00+09:00'),
      );
      expect(matched, isNotNull);
      expect(extractCanonicalTitleIdFromDidlId(matched!.id), '1003');
    });

    test('findMatchingChaseRecordingItem prefers in-progress item (duration == null) when joining existing recording', () {
      final matched = findMatchingChaseRecordingItem(
        [
          const DidlItem(
            id: '0/video/all/pvr?id=1001',
            parentId: '0/video/all',
            title: 'Finished Earlier Show',
            channelName: 'Station B',
            date: '2026-11-28T09:30:00+09:00',
            res: [
              TitleRes(
                url: 'http://example.invalid/pvr?id=1001&quality=mobile',
                protocolInfo: 'http-get:*:application/x-dtcp1:DLNA.ORG_OP=10',
                quality: 'mobile',
                duration: Duration(minutes: 30),
              ),
            ],
          ),
          const DidlItem(
            id: '0/video/all/pvr?id=1004',
            parentId: '0/video/all',
            title: 'Live In-Progress Recording',
            channelName: 'Station B',
            date: '2026-11-28T10:00:00+09:00',
            res: [
              TitleRes(
                url: 'http://example.invalid/pvr?id=1004&quality=mobile',
                protocolInfo: 'http-get:*:application/x-dtcp1:DLNA.ORG_OP=10',
                quality: 'mobile',
              ),
            ],
          ),
        ],
        existingTitleIds: const <String>{},
        expectedChannelName: 'Station B',
        startedAfter: DateTime.parse('2026-11-28T10:15:00+09:00'),
      );
      expect(matched, isNotNull);
      expect(extractCanonicalTitleIdFromDidlId(matched!.id), '1004');
    });

    test('DlnaMetadataService.browsePage fetches single page with requestedCount', () async {
      var calls = 0;
      Map<String, String>? seenArgs;
      final dlna = DlnaMetadataService(
        soap: _FakeSoapTransport((url, svc, action, args) async {
          calls++;
          seenArgs = args;
          return const SoapResponse({
            'Result':
                '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
                'xmlns:dc="http://purl.org/dc/elements/1.1/">'
                '<item id="0/video/all/pvr?id=2001" parentID="0/video/all" restricted="1">'
                '<dc:title>Page Item</dc:title></item></DIDL-Lite>',
            'NumberReturned': '1',
            'TotalMatches': '500',
          });
        }),
        controlUrl: Uri.parse('http://example.invalid/cd'),
      );
      final doc = await dlna.browsePage('0/video/all', requestedCount: 20);
      expect(calls, 1);
      expect(seenArgs?['RequestedCount'], '20');
      expect(seenArgs?['StartingIndex'], '0');
      expect(doc.items, hasLength(1));
      expect(doc.items.single.id, '0/video/all/pvr?id=2001');
    });

    test('LiveTsContinuityAligner tracks emittedDurationSeconds across segments', () {
      final aligner = LiveTsContinuityAligner();
      final chunk1 = _buildSyntheticTsChunk(
        packetCount: 10,
        startPts90k: 90000,
        step90k: 9000, // 0.1s per packet -> 0.9s span
      );
      final out1 = aligner.process(chunk1);
      expect(out1.length, chunk1.length);
      expect(aligner.emittedDurationSeconds, closeTo(0.9, 0.01));

      aligner.beginNewSegment();
      final chunk2 = _buildSyntheticTsChunk(
        packetCount: 6,
        startPts90k: 0,
        step90k: 9000, // 0.5s span + 0.1s reconnect gap
      );
      final out2 = aligner.process(chunk2);
      expect(out2.length, chunk2.length);
      expect(aligner.emittedDurationSeconds, greaterThan(1.3));
    });
  });

  group('DtcpProxy retry recovery & chase TimeSeekRange reconnect', () {
    test('requestNo > 1 retries cleanly instead of sticky 502 after initial failure', () async {
      var upstreamAttempt = 0;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final payload = Uint8List.fromList(List.generate(188 * 4, (i) => i & 0xFF));
      server.listen((req) async {
        upstreamAttempt++;
        if (upstreamAttempt <= 2) {
          req.response.statusCode = HttpStatus.serviceUnavailable;
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.add(payload);
        await req.response.close();
      });

      var reauthCount = 0;
      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/live'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: true,
        isEncrypted: false,
        autoReconnect: true,
        maxInitialReconnectAttempts: 1,
        reconnectBackoff: const [Duration(milliseconds: 20)],
        onReauthenticate: () async {
          reauthCount++;
        },
      );
      addTearDown(proxy.stop);

      // Wait for initial pump attempts (1 + 1 = 2) to finish and close queue with error.
      await Future<void>.delayed(const Duration(milliseconds: 200));

      final client = HttpClient();
      addTearDown(client.close);

      // First downstream request hits sticky 502 because initial start failed.
      final req1 = await client.getUrl(proxy.uri);
      final resp1 = await req1.close();
      await resp1.drain<void>();
      expect(resp1.statusCode, HttpStatus.badGateway);

      // Explicit retry via resetToLiveEdge(forceReauthenticate: true) + request #2 succeeds!
      await proxy.resetToLiveEdge(forceReauthenticate: true);
      expect(reauthCount, greaterThanOrEqualTo(1));
      final req2 = await client.getUrl(proxy.uri);
      final resp2 = await req2.close();
      expect(resp2.statusCode, HttpStatus.ok);
      final bytes = <int>[];
      await for (final chunk in resp2) {
        bytes.addAll(chunk);
        if (bytes.length >= payload.length) break;
      }
      expect(bytes.sublist(0, payload.length), payload);
    });

    test('chase recording proxy reconnects via TimeSeekRange and stops on empty EOFs', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final seenTimeSeekHeaders = <String?>[];
      final seg1 = _buildSyntheticTsChunk(
        packetCount: 6,
        startPts90k: 0,
        step90k: 18000, // 0.2s per packet => 0..1.0s
      );
      final seg2 = _buildSyntheticTsChunk(
        packetCount: 4,
        startPts90k: 108000,
        step90k: 18000,
      );
      var callNo = 0;
      server.listen((req) async {
        callNo++;
        seenTimeSeekHeaders.add(req.headers.value('TimeSeekRange.dlna.org'));
        req.response.statusCode = HttpStatus.ok;
        if (callNo == 1) {
          req.response.add(seg1);
        } else if (callNo == 2) {
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=1.200-*/*',
            preserveHeaderCase: true,
          );
          req.response.add(seg2);
        }
        // callNo >= 3 returns empty body (simulating finished recording EOF).
        await req.response.close();
      });

      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/chase'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: false,
        isChaseRecording: true,
        chaseSegmentPaceDelay: Duration.zero,
        isEncrypted: false,
        supportsTimeSeek: true,
        autoReconnect: true,
        reconnectBackoff: const [Duration(milliseconds: 20)],
      );
      addTearDown(proxy.stop);

      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(proxy.uri);
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.ok);
      final received = await _readAllBytes(resp);

      expect(received.length, seg1.length + seg2.length);
      expect(seenTimeSeekHeaders.length, greaterThanOrEqualTo(3));
      expect(seenTimeSeekHeaders[0], isNull);
      expect(seenTimeSeekHeaders[1], startsWith('npt='));
    });

    test('chase proxy continues past empty EOFs & 406 while recording is active and finishes once recording stops', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final seg1 = _buildSyntheticTsChunk(
        packetCount: 6,
        startPts90k: 0,
        step90k: 18000, // 0..1.0s
      );
      final seg2 = _buildSyntheticTsChunk(
        packetCount: 4,
        startPts90k: 108000,
        step90k: 18000,
      );
      var callNo = 0;
      var recordingActive = true;
      server.listen((req) async {
        callNo++;
        if (callNo == 1) {
          req.response.statusCode = HttpStatus.ok;
          req.response.add(seg1);
          await req.response.close();
          return;
        }
        // calls 2..5 simulate growing edge: 4 empty EOFs + 1 HTTP 406 before new data arrives
        if (callNo <= 4) {
          req.response.statusCode = HttpStatus.ok;
          await req.response.close();
          return;
        }
        if (callNo == 5) {
          req.response.statusCode = HttpStatus.notAcceptable; // 406
          await req.response.close();
          return;
        }
        if (callNo == 6) {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=1.200-2.000/*',
            preserveHeaderCase: true,
          );
          req.response.add(seg2);
          await req.response.close();
          recordingActive = false;
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        await req.response.close();
      });

      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/chase-active'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: false,
        isChaseRecording: true,
        isRecordingStillActive: () async => recordingActive,
        chaseEdgePollDelay: const Duration(milliseconds: 20),
        chaseSegmentPaceDelay: Duration.zero,
        isEncrypted: false,
        supportsTimeSeek: true,
        autoReconnect: true,
        reconnectBackoff: const [Duration(milliseconds: 20)],
      );
      addTearDown(proxy.stop);

      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(proxy.uri);
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.ok);
      final received = await _readAllBytes(resp);

      expect(received.length, seg1.length + seg2.length);
      expect(callNo, greaterThanOrEqualTo(7));
    });

    test('chase proxy guards against duplicate-GOP snapback (endSeconds <= prevResume)', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final seg1 = _buildSyntheticTsChunk(
        packetCount: 6,
        startPts90k: 0,
        step90k: 18000, // 1.0s
      );
      final dupSeg = _buildSyntheticTsChunk(
        packetCount: 6,
        startPts90k: 0,
        step90k: 18000,
      );
      final seg2 = _buildSyntheticTsChunk(
        packetCount: 4,
        startPts90k: 108000,
        step90k: 18000,
      );
      var callNo = 0;
      var recordingActive = true;
      server.listen((req) async {
        callNo++;
        req.response.statusCode = HttpStatus.ok;
        if (callNo == 1) {
          req.response.add(seg1);
        } else if (callNo == 2) {
          // Nasne snaps back to an already-emitted GOP (end=1.000 <= prevResume=1.000)
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=0.500-1.000/*',
            preserveHeaderCase: true,
          );
          req.response.add(dupSeg);
        } else if (callNo == 3) {
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=1.200-2.000/*',
            preserveHeaderCase: true,
          );
          req.response.add(seg2);
          recordingActive = false;
        }
        await req.response.close();
      });

      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/chase-snapback'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: false,
        isChaseRecording: true,
        isRecordingStillActive: () async => recordingActive,
        chaseEdgePollDelay: const Duration(milliseconds: 20),
        chaseSegmentPaceDelay: Duration.zero,
        isEncrypted: false,
        supportsTimeSeek: true,
        autoReconnect: true,
        reconnectBackoff: const [Duration(milliseconds: 20)],
      );
      addTearDown(proxy.stop);

      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(proxy.uri);
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.ok);
      final received = await _readAllBytes(resp);

      expect(received.length, seg1.length + seg2.length);
    });

    test('DlnaMetadataService.browseMetadata & isDidlItemStillRecording distinguish recording state', () async {
      Map<String, String>? seenArgs;
      final dlna = DlnaMetadataService(
        soap: _FakeSoapTransport((url, svc, action, args) async {
          seenArgs = args;
          return const SoapResponse({
            'Result':
                '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
                'xmlns:dc="http://purl.org/dc/elements/1.1/">'
                '<item id="0/video/all/pvr?id=3001" parentID="0/video/all" restricted="1">'
                '<dc:title>Live Rec</dc:title>'
                '<res protocolInfo="http-get:*:application/x-dtcp1:DLNA.ORG_OP=10">http://example.invalid/rec?id=3001</res>'
                '</item></DIDL-Lite>',
            'NumberReturned': '1',
            'TotalMatches': '1',
          });
        }),
        controlUrl: Uri.parse('http://example.invalid/cd'),
      );
      final activeDoc = await dlna.browseMetadata('0/video/all/pvr?id=3001');
      expect(seenArgs?['BrowseFlag'], 'BrowseMetadata');
      expect(seenArgs?['ObjectID'], '0/video/all/pvr?id=3001');
      expect(isDidlItemStillRecording(activeDoc), isTrue);

      const finishedDoc = DidlDocument(
        containers: [],
        items: [
          DidlItem(
            id: '0/video/all/pvr?id=3001',
            parentId: '0/video/all',
            title: 'Done Rec',
            res: [
              TitleRes(
                url: 'http://example.invalid/rec?id=3001',
                protocolInfo: 'http-get:*:application/x-dtcp1:DLNA.ORG_OP=11',
                duration: Duration(minutes: 30),
              ),
            ],
          ),
        ],
      );
      expect(isDidlItemStillRecording(finishedDoc), isFalse);
    });

    test('chase proxy deduplicates GOP overlap seamlessly via bytes=START-END/* header', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final full = _buildSyntheticTsChunk(
        packetCount: 14,
        startPts90k: 0,
        step90k: 18000,
      );
      final seg1 = Uint8List.sublistView(full, 0, 10 * 188); // bytes 0..1879
      // Snapback: nasne re-sends from packet 5 (byte 940) through packet 13 (byte 2631)
      final seg2Overlap = Uint8List.sublistView(full, 5 * 188, 14 * 188);
      var callNo = 0;
      var recordingActive = true;
      server.listen((req) async {
        callNo++;
        req.response.statusCode = HttpStatus.ok;
        if (callNo == 1) {
          req.response.add(seg1);
        } else if (callNo == 2) {
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=0.900-2.340/* bytes=940-2631/*',
            preserveHeaderCase: true,
          );
          req.response.add(seg2Overlap);
          recordingActive = false;
        }
        await req.response.close();
      });

      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/chase-bytes'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: false,
        isChaseRecording: true,
        isRecordingStillActive: () async => recordingActive,
        chaseEdgePollDelay: const Duration(milliseconds: 20),
        chaseSegmentPaceDelay: Duration.zero,
        isEncrypted: false,
        supportsTimeSeek: true,
        autoReconnect: true,
        reconnectBackoff: const [Duration(milliseconds: 20)],
      );
      addTearDown(proxy.stop);

      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(proxy.uri);
      final resp = await req.close();
      final received = await _readAllBytes(resp);

      expect(received.length, full.length);
      expect(received, full);
    });

    test('LiveTsContinuityAligner drops overlapping raw-PTS packets without rebasing', () {
      final aligner = LiveTsContinuityAligner();
      final seg1 = _buildSyntheticTsChunk(
        packetCount: 6,
        startPts90k: 0,
        step90k: 18000, // 0, 18k, 36k, 54k, 72k, 90k
      );
      final out1 = aligner.process(seg1);
      expect(out1.length, seg1.length);

      aligner.beginNewSegment(
        skipInitialSeconds: 0.4,
        preserveContinuousRawTimeline: true,
      );
      // Starts back at 54k (overlapping 54k, 72k, 90k), then 108k, 126k.
      final seg2 = _buildSyntheticTsChunk(
        packetCount: 5,
        startPts90k: 54000,
        step90k: 18000,
      );
      final out2 = aligner.process(seg2);
      // Only packets strictly > 90k (108k and 126k -> 2 packets) must remain, un-rebased!
      expect(out2.length, 2 * 188);
      expect(out2, Uint8List.sublistView(seg2, 3 * 188));
      expect(aligner.currentPtsOffset90k, 0);
    });

    test('LiveTsContinuityAligner drops skipInitialSeconds when encoder resets PTS to 0', () {
      final aligner = LiveTsContinuityAligner();
      final seg1 = _buildSyntheticTsChunk(
        packetCount: 5,
        startPts90k: 900000,
        step90k: 18000, // 10.0s .. 10.8s
      );
      expect(aligner.process(seg1).length, seg1.length);

      aligner.beginNewSegment(
        skipInitialSeconds: 0.4, // drop 0, 18k (< 36k), keep >= 36k
        preserveContinuousRawTimeline: true,
      );
      final seg2 = _buildSyntheticTsChunk(
        packetCount: 5,
        startPts90k: 0,
        step90k: 18000, // 0, 18k, 36k, 54k, 72k
      );
      final out2 = aligner.process(seg2);
      expect(out2.length, 3 * 188);
      expect(aligner.currentPtsOffset90k, isNot(0));
    });

    test('computeMpvBufferPlan caps chase/in-progress wait to <=2s with no initial pause', () {
      final chasePlan = computeMpvBufferPlan(
        live: false,
        bufferSeconds: 60,
        isAndroid: true,
        cacheDirPath: '/tmp/mpv_cache',
        availableDiskBytes: 4 * 1024 * 1024 * 1024,
        isChaseOrInProgress: true,
      );
      expect(chasePlan.cachePauseInitial, isFalse);
      expect(chasePlan.cachePauseWaitSeconds, 2);
      expect(chasePlan.rebufferWaitSeconds, 2);
      expect(chasePlan.useDiskCache, isTrue);

      final normalRecorded = computeMpvBufferPlan(
        live: false,
        bufferSeconds: 60,
        isAndroid: true,
        cacheDirPath: '/tmp/mpv_cache',
        availableDiskBytes: 4 * 1024 * 1024 * 1024,
      );
      expect(normalRecorded.cachePauseInitial, isTrue);
      expect(normalRecorded.cachePauseWaitSeconds, 5);
    });

    test('chase proxy uses 1.5s lookback, recovers byteStitch after seekToTime, and resyncs offset', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final full = _buildSyntheticTsChunk(
        packetCount: 24,
        startPts90k: 0,
        step90k: 90000, // 1.0s per packet -> 0..23s
      );
      final seenSeekHeaders = <String?>[];
      final traces = <String>[];
      var callNo = 0;
      var recordingActive = true;
      final seg2Started = Completer<void>();
      final releaseSeg2 = Completer<void>();

      server.listen((req) async {
        callNo++;
        final hdr = req.headers.value('timeseekrange.dlna.org');
        seenSeekHeaders.add(hdr);
        req.response.statusCode = HttpStatus.ok;
        if (callNo == 1) {
          // Packets 0..9 (bytes 0..1879, npt=0..9)
          req.response.add(Uint8List.sublistView(full, 0, 10 * 188));
        } else if (callNo == 2) {
          // Continuation should request npt=7.500- (1.5s lookback from ~9.0s)
          // Return packets 7..12 (bytes 1316..2443) and pause before closing so test can seek.
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=7.000-12.000/* bytes=1316-2443/*',
            preserveHeaderCase: true,
          );
          req.response.add(Uint8List.sublistView(full, 7 * 188, 13 * 188));
          if (!seg2Started.isCompleted) seg2Started.complete();
          await releaseSeg2.future;
        } else if (callNo == 3) {
          // Explicit seek to 15.0s -> server snaps to packet 15..18 (bytes 2820..3571, npt=15..18)
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=15.000-18.000/* bytes=2820-3571/*',
            preserveHeaderCase: true,
          );
          req.response.add(Uint8List.sublistView(full, 15 * 188, 19 * 188));
        } else if (callNo == 4) {
          // Continuation after seek MUST clear explicit seek and re-enable byteStitch=true!
          // Requested npt=16.500- (18.0 - 1.5), snaps to packet 17..23 (bytes 3196..4511)
          // Since filePos after call #3 = 3572 and startByte = 3196 <= 3572 -> byteStitch=true!
          req.response.headers.set(
            'TimeSeekRange.dlna.org',
            'npt=17.000-23.000/* bytes=3196-4511/*',
            preserveHeaderCase: true,
          );
          req.response.add(Uint8List.sublistView(full, 17 * 188, 24 * 188));
          recordingActive = false;
        }
        await req.response.close();
      });

      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/chase-seek'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: false,
        isChaseRecording: true,
        isRecordingStillActive: () async => recordingActive,
        chaseEdgePollDelay: const Duration(milliseconds: 20),
        chaseSegmentPaceDelay: Duration.zero,
        onTraceLog: traces.add,
        isEncrypted: false,
        supportsTimeSeek: true,
        autoReconnect: true,
        reconnectBackoff: const [Duration(milliseconds: 20)],
      );
      addTearDown(proxy.stop);

      final client = HttpClient();
      addTearDown(client.close);
      final req1 = await client.getUrl(proxy.uri);
      final resp1 = await req1.close();
      final sub = resp1.listen((_) {});
      addTearDown(sub.cancel);

      await seg2Started.future.timeout(const Duration(seconds: 5));
      // Allow call #2's byteStitch trace to flush before seeking.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!releaseSeg2.isCompleted) releaseSeg2.complete();

      await proxy.seekToTime(const Duration(seconds: 15));
      final req2 = await client.getUrl(proxy.uri);
      final resp2 = await req2.close();
      final afterSeekBytes = await _readAllBytes(resp2);

      // Call #2 requested ~1.5s before end of seg1 (~9s or 10s -> <= 8.5s)
      expect(seenSeekHeaders.length, greaterThanOrEqualTo(4));
      final seg2ReqNpt = DtcpMediaFetcher.parseDlnaNptSeconds(
        seenSeekHeaders[1]!.replaceFirst('npt=', '').replaceAll('-', ''),
      )!;
      expect(seg2ReqNpt, lessThanOrEqualTo(8.6));
      expect(seenSeekHeaders[2], 'npt=15.000-');
      expect(seenSeekHeaders[3], 'npt=16.500-');

      // Bytes delivered after seekToTime(15s) must equal exact packets 15..23 with 0 gaps/dups!
      expect(afterSeekBytes, Uint8List.sublistView(full, 15 * 188, 24 * 188));

      // Verify post-seek continuation recovered byteStitch=true!
      expect(
        traces.any((t) => t.contains('byteStitch=true') && t.contains('3196-4511/*')),
        isTrue,
      );
    });

    test('findActiveScheduleForTitle matches channel+time, fallback, and rejects expired', () {
      final now = DateTime.parse('2026-11-29T12:15:00+09:00');
      const ch1 = ScheduleChannel(
        broadcastingType: 2,
        channelType: 2,
        serviceId: 1024,
      );
      const ch2 = ScheduleChannel(
        broadcastingType: 2,
        channelType: 2,
        serviceId: 1032,
      );
      final expired = RecordSchedule(
        id: '10',
        start: DateTime.parse('2026-11-29T11:00:00+09:00'),
        durationSeconds: 1800,
        conditionId: '1',
        channel: ch1,
        desiredQualityMode: 4,
        desiredMatchingId: '1',
        reservationCreatorId: 'id',
        priorityFlag: 1,
        recordDestinationId: 'HDD',
        title: '終了番組',
      );
      final activeOther = RecordSchedule(
        id: '11',
        start: DateTime.parse('2026-11-29T12:00:00+09:00'),
        durationSeconds: 3600,
        conditionId: '1',
        channel: ch2,
        desiredQualityMode: 4,
        desiredMatchingId: '2',
        reservationCreatorId: 'id',
        priorityFlag: 1,
        recordDestinationId: 'HDD',
        title: '別局番組',
      );
      final activeSame = RecordSchedule(
        id: '12',
        start: DateTime.parse('2026-11-29T12:10:00+09:00'),
        durationSeconds: 1800,
        conditionId: '1',
        channel: ch1,
        desiredQualityMode: 4,
        desiredMatchingId: '3',
        reservationCreatorId: 'id',
        priorityFlag: 1,
        recordDestinationId: 'HDD',
        title: '対象番組',
      );

      final titleWithChannel = RecordedTitle(
        id: 't1',
        title: '対象番組',
        scheduledStart: DateTime.parse('2026-11-29T12:10:00+09:00'),
        scheduledDurationSeconds: 1800,
        channel: ch1,
        recordingFlag: true,
      );
      expect(
        findActiveScheduleForTitle(
          [expired, activeOther, activeSame],
          titleWithChannel,
          now: now,
        )?.id,
        '12',
      );
      expect(
        findActiveScheduleForTitle([expired], titleWithChannel, now: now),
        isNull,
      );

      final titleNoChannel = RecordedTitle(
        id: 't2',
        title: '別局番組',
        recordingFlag: true,
      );
      expect(
        findActiveScheduleForTitle([activeOther], titleNoChannel, now: now)?.id,
        '11',
      );
    });

    test('isNearRecordedEnd returns false when treated as live/growing stream', () {
      expect(
        isNearRecordedEnd(
          live: true,
          position: const Duration(seconds: 120),
          duration: const Duration(seconds: 121),
        ),
        isFalse,
      );
      expect(
        isNearRecordedEnd(
          live: false,
          position: const Duration(seconds: 120),
          duration: const Duration(seconds: 121),
        ),
        isTrue,
      );
    });

    test('DtcpProxy.seekToTime invokes onReauthenticate after upstream error and resumes at target', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final full = _buildSyntheticTsChunk(
        packetCount: 16,
        startPts90k: 0,
        step90k: 90000,
      );
      var callNo = 0;
      var dropUpstream = true;
      var reauthCalls = 0;
      final firstDropObserved = Completer<void>();

      server.listen((req) async {
        callNo++;
        if (callNo == 1) {
          req.response.statusCode = HttpStatus.ok;
          req.response.add(Uint8List.sublistView(full, 0, 6 * 188));
          await req.response.close();
          return;
        }
        if (dropUpstream) {
          // Keep failing upstream so _consecutiveReconnectErrors / _lastUpstreamError stay set.
          req.response.statusCode = HttpStatus.internalServerError;
          await req.response.close();
          if (callNo >= 3 && !firstDropObserved.isCompleted) {
            firstDropObserved.complete();
          }
          return;
        }
        // After seekToTime triggers reauth, deliver exact bytes from target=10s.
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(
          'TimeSeekRange.dlna.org',
          'npt=10.000-15.000/* bytes=1880-3007/*',
          preserveHeaderCase: true,
        );
        req.response.add(Uint8List.sublistView(full, 10 * 188, 16 * 188));
        await req.response.close();
      });

      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      var recordingActive = true;
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/chase-reauth'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: false,
        isChaseRecording: true,
        isRecordingStillActive: () async => recordingActive,
        chaseEdgePollDelay: const Duration(milliseconds: 20),
        chaseSegmentPaceDelay: Duration.zero,
        isEncrypted: false,
        supportsTimeSeek: true,
        autoReconnect: true,
        reconnectBackoff: const [Duration(milliseconds: 20)],
        onReauthenticate: () async {
          reauthCalls++;
          if (dropUpstream) {
            throw Exception('transient network down during background retry');
          }
          recordingActive = false;
        },
      );
      addTearDown(proxy.stop);

      final client = HttpClient();
      addTearDown(client.close);
      final req1 = await client.getUrl(proxy.uri);
      final resp1 = await req1.close();
      final sub = resp1.listen((_) {});
      addTearDown(sub.cancel);

      await firstDropObserved.future.timeout(const Duration(seconds: 5));
      dropUpstream = false;
      final reauthBeforeSeek = reauthCalls;
      await proxy.seekToTime(const Duration(seconds: 10));
      expect(reauthCalls, greaterThan(reauthBeforeSeek));

      final req2 = await client.getUrl(proxy.uri);
      final resp2 = await req2.close();
      final resumed = await _readAllBytes(resp2);
      expect(resumed, Uint8List.sublistView(full, 10 * 188, 16 * 188));
    });

    test('canOfferContinueChaseRecording honors tuner allowance and scheduleEnd', () {
      final now = DateTime.parse('2026-11-29T13:15:00+09:00');
      expect(
        canOfferContinueChaseRecording(
          allowContinueRecording: true,
          scheduleEnd: now.add(const Duration(minutes: 15)),
          now: now,
        ),
        isTrue,
      );
      expect(
        canOfferContinueChaseRecording(
          allowContinueRecording: true,
          scheduleEnd: now.subtract(const Duration(seconds: 1)),
          now: now,
        ),
        isFalse,
      );
      expect(
        canOfferContinueChaseRecording(
          allowContinueRecording: false,
          scheduleEnd: now.add(const Duration(minutes: 15)),
          now: now,
        ),
        isFalse,
      );
    });

    test('resolveChaseJikkyoPlaybackClock tracks recordingStartedAt + offset clamped to now', () {
      final now = DateTime.parse('2026-11-29T13:10:00+09:00');
      final startedAt = DateTime.parse('2026-11-29T13:05:00+09:00');
      expect(
        resolveChaseJikkyoPlaybackClock(
          now: now,
          recordingStartedAt: startedAt,
          playbackPosition: const Duration(minutes: 3),
        ),
        DateTime.parse('2026-11-29T13:08:00+09:00'),
      );
      expect(
        resolveChaseJikkyoPlaybackClock(
          now: now,
          recordingStartedAt: startedAt,
          playbackPosition: const Duration(minutes: 6),
        ),
        now,
      );
      expect(
        resolveChaseJikkyoPlaybackClock(
          now: now,
          recordingStartedAt: null,
          playbackPosition: const Duration(minutes: 2),
        ),
        now,
      );
    });

    test('JikkyoPlaybackController holds 15-min live retention and replays chase-delayed comments', () {
      expect(JikkyoPlaybackController.liveRetentionMs, 15 * 60 * 1000);
      expect(JikkyoPlaybackController.maxLiveBufferItems, 6000);

      final fakeClient = _FakeLiveJikkyoClient();
      final ctrl = JikkyoPlaybackController(client: fakeClient);
      addTearDown(ctrl.dispose);

      ctrl.startLive(jkId: 'jk1', initialNasneTitle: 'Test');
      fakeClient.setConnected(true);
      expect(ctrl.liveConnected, isTrue);

      final now = DateTime.now();
      final twoMinAgo = now.subtract(const Duration(minutes: 2));
      fakeClient.emit(
        JikkyoComment(
          no: 1,
          timestampMs: twoMinAgo.millisecondsSinceEpoch - 500,
          text: 'chase delayed comment',
        ),
      );

      final out = ctrl.pollLiveComments(
        effectivePlaybackClock: twoMinAgo,
        delaySeconds: 0,
      );
      expect(out.map((c) => c.text), ['chase delayed comment']);
    });

    test('computeMpvBufferPlan honors recordedPreBufferWaitSeconds for low-speed recorded playback', () {
      final lowSpeedPlan = computeMpvBufferPlan(
        live: false,
        bufferSeconds: 300,
        isAndroid: true,
        cacheDirPath: '/tmp/mpv_cache',
        availableDiskBytes: 4 * 1024 * 1024 * 1024,
        recordedPreBufferWaitSeconds: 180,
      );
      expect(lowSpeedPlan.cachePauseInitial, isTrue);
      expect(lowSpeedPlan.cachePauseWaitSeconds, 180);
      expect(lowSpeedPlan.rebufferWaitSeconds, 60);
      expect(lowSpeedPlan.startTimeoutSeconds, greaterThanOrEqualTo(600));

      final defaultPlan = computeMpvBufferPlan(
        live: false,
        bufferSeconds: 300,
        isAndroid: true,
        cacheDirPath: '/tmp/mpv_cache',
        availableDiskBytes: 4 * 1024 * 1024 * 1024,
      );
      expect(defaultPlan.cachePauseWaitSeconds, 5);
      expect(defaultPlan.rebufferWaitSeconds, 5);
    });

    test('DtcpProxy reconnects completed recorded mobile stream via TimeSeekRange on mid-stream error and closes cleanly on EOF', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final full = _buildSyntheticTsChunk(
        packetCount: 14,
        startPts90k: 0,
        step90k: 90000,
      );
      var callNo = 0;
      final seenHeaders = <String?>[];
      final traces = <String>[];

      server.listen((req) async {
        callNo++;
        seenHeaders.add(req.headers.value('timeseekrange.dlna.org'));
        if (callNo == 1) {
          // Deliver packets 0..7 then drop mid-stream with truncated Content-Length!
          final socket = await req.response.detachSocket(writeHeaders: false);
          socket.add(
            ascii.encode(
              'HTTP/1.1 200 OK\r\n'
              'Content-Length: ${full.length}\r\n'
              'Connection: close\r\n\r\n',
            ),
          );
          socket.add(Uint8List.sublistView(full, 0, 8 * 188));
          await socket.flush();
          socket.destroy();
          return;
        }
        // Reconnect requests npt=~5.5s, server snaps to packet 5..13 and sends total end=13.0s
        // Completed recording closes cleanly at genuine EOF -> proxy must close cleanly.
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(
          'TimeSeekRange.dlna.org',
          'npt=5.000-13.000/13.000 bytes=940-2631/2632',
          preserveHeaderCase: true,
        );
        req.response.add(Uint8List.sublistView(full, 5 * 188, 14 * 188));
        await req.response.close();
      });

      final fetcher = DtcpMediaFetcher(headRetryDelays: const []);
      addTearDown(fetcher.close);
      final proxy = await DtcpProxy.start(
        contentUrl: Uri.parse('http://127.0.0.1:${server.port}/recorded-mobile'),
        keyForLabel: (_) async => Uint8List(16),
        fetcher: fetcher,
        isLive: false,
        isChaseRecording: false,
        chaseSegmentPaceDelay: Duration.zero,
        onTraceLog: traces.add,
        isEncrypted: false,
        supportsTimeSeek: true,
        autoReconnect: true,
        reconnectBackoff: const [Duration(milliseconds: 20)],
      );
      addTearDown(proxy.stop);

      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(proxy.uri);
      final resp = await req.close();
      final received = await _readAllBytes(resp);

      expect(received, full);
      expect(callNo, 2);
      expect(seenHeaders[1], startsWith('npt='));
      expect(traces.any((t) => t.contains('byteStitch=true')), isTrue);
    });
  });

  group('LiveRebufferRecoveryPolicy', () {
    test('defines expected constants and ladders for 0/15/30/60/180/300 seconds', () {
      expect(liveRebufferRecoveryLadderStepsSeconds, [15, 30, 60, 120]);
      expect(liveRebufferEscalationWindow, const Duration(seconds: 180));
      expect(liveRebufferEscalationThreshold, 2);
      expect(liveRebufferDecayStableDuration, const Duration(minutes: 5));
      expect(liveRebufferStableMarginSeconds, 1.5);

      final p0 = LiveRebufferRecoveryPolicy(configuredSeconds: 0);
      expect(p0.enabled, isFalse);
      expect(p0.ladder, [0]);
      expect(p0.targetWaitSeconds, 0);

      final p15 = LiveRebufferRecoveryPolicy(configuredSeconds: 15);
      expect(p15.enabled, isFalse);
      expect(p15.ladder, [15]);
      expect(p15.targetWaitSeconds, 15);

      final p30 = LiveRebufferRecoveryPolicy(configuredSeconds: 30);
      expect(p30.enabled, isTrue);
      expect(p30.ladder, [15, 30]);
      expect(p30.targetWaitSeconds, 15);

      final p60 = LiveRebufferRecoveryPolicy(configuredSeconds: 60);
      expect(p60.enabled, isTrue);
      expect(p60.ladder, [15, 30, 60]);

      final p180 = LiveRebufferRecoveryPolicy(configuredSeconds: 180);
      expect(p180.enabled, isTrue);
      expect(p180.ladder, [15, 30, 60, 120, 180]);

      final p300 = LiveRebufferRecoveryPolicy(configuredSeconds: 300);
      expect(p300.enabled, isTrue);
      expect(p300.ladder, [15, 30, 60, 120, 300]);
    });

    test('escalates on 2nd sustained rebuffer within 180s and ignores expired events', () {
      final policy = LiveRebufferRecoveryPolicy(configuredSeconds: 300);
      final t0 = DateTime.utc(2026, 12, 20, 10, 0, 0);

      // First event -> stays at level 0 (15s).
      final r1 = policy.recordSustainedRebuffer(t0);
      expect(r1.escalated, isFalse);
      expect(r1.level, 0);
      expect(r1.targetWaitSeconds, 15);
      expect(r1.countInWindow, 1);

      // Outside 180s window -> old event expires, count resets to 1.
      final r2 = policy.recordSustainedRebuffer(
        t0.add(const Duration(seconds: 181)),
      );
      expect(r2.escalated, isFalse);
      expect(r2.level, 0);
      expect(r2.countInWindow, 1);

      // Exactly within 180s of previous event -> escalates to level 1 (30s).
      final r3 = policy.recordSustainedRebuffer(
        t0.add(const Duration(seconds: 361)),
      );
      expect(r3.escalated, isTrue);
      expect(r3.level, 1);
      expect(r3.targetWaitSeconds, 30);
      expect(r3.countInWindow, 2);

      // Each subsequent event while window count >= 2 escalates one step.
      final r4 = policy.recordSustainedRebuffer(
        t0.add(const Duration(seconds: 400)),
      );
      expect(r4.escalated, isTrue);
      expect(r4.level, 2);
      expect(r4.targetWaitSeconds, 60);
    });

    test('caps at max level and never exceeds configuredSeconds', () {
      final policy = LiveRebufferRecoveryPolicy(configuredSeconds: 60);
      final t0 = DateTime.utc(2026, 12, 20, 10, 0, 0);

      expect(policy.recordSustainedRebuffer(t0).escalated, isFalse);
      final r1 = policy.recordSustainedRebuffer(
        t0.add(const Duration(seconds: 10)),
      );
      expect(r1.escalated, isTrue);
      expect(r1.level, 1);
      expect(r1.targetWaitSeconds, 30);

      final r2 = policy.recordSustainedRebuffer(
        t0.add(const Duration(seconds: 20)),
      );
      expect(r2.escalated, isTrue);
      expect(r2.level, 2);
      expect(r2.targetWaitSeconds, 60);

      // Already at max level -> does not escalate further.
      final r3 = policy.recordSustainedRebuffer(
        t0.add(const Duration(seconds: 30)),
      );
      expect(r3.escalated, isFalse);
      expect(r3.level, 2);
      expect(r3.targetWaitSeconds, 60);
    });

    test('decays one level per 5 stable minutes and resets streak below target or pause', () {
      final policy = LiveRebufferRecoveryPolicy(
        configuredSeconds: 60,
        initialLevel: 2,
      );
      final t0 = DateTime.utc(2026, 12, 20, 10, 0, 0);

      expect(
        policy.recordStablePlayback(t0, bufferAtTarget: true).decayed,
        isFalse,
      );
      expect(
        policy
            .recordStablePlayback(
              t0.add(const Duration(minutes: 4)),
              bufferAtTarget: true,
            )
            .decayed,
        isFalse,
      );
      // Drop below target resets streak to zero.
      final dropped = policy.recordStablePlayback(
        t0.add(const Duration(minutes: 4, seconds: 30)),
        bufferAtTarget: false,
      );
      expect(dropped.decayed, isFalse);
      expect(dropped.stableSeconds, 0);
      expect(policy.level, 2);

      // Restarting streak from t1 = +5m -> still level 2 at +9m, decays at +10m.
      final t1 = t0.add(const Duration(minutes: 5));
      expect(
        policy.recordStablePlayback(t1, bufferAtTarget: true).decayed,
        isFalse,
      );
      expect(
        policy
            .recordStablePlayback(
              t1.add(const Duration(minutes: 4)),
              bufferAtTarget: true,
            )
            .decayed,
        isFalse,
      );
      final d1 = policy.recordStablePlayback(
        t1.add(const Duration(minutes: 5)),
        bufferAtTarget: true,
      );
      expect(d1.decayed, isTrue);
      expect(d1.level, 1);
      expect(d1.targetWaitSeconds, 30);
      expect(d1.stableSeconds, 300);

      // User pause clears streak without changing level.
      policy.clearStableStreak();
      expect(policy.level, 1);
      final t2 = t1.add(const Duration(minutes: 7));
      expect(
        policy.recordStablePlayback(t2, bufferAtTarget: true).decayed,
        isFalse,
      );
      expect(
        policy
            .recordStablePlayback(
              t2.add(const Duration(minutes: 4)),
              bufferAtTarget: true,
            )
            .decayed,
        isFalse,
      );
      final d2 = policy.recordStablePlayback(
        t2.add(const Duration(minutes: 5)),
        bufferAtTarget: true,
      );
      expect(d2.decayed, isTrue);
      expect(d2.level, 0);
      expect(d2.targetWaitSeconds, 15);
    });

    test('reset clears level and history, reconfigure clamps preserved level', () {
      final policy = LiveRebufferRecoveryPolicy(configuredSeconds: 300);
      final t0 = DateTime.utc(2026, 12, 20, 10, 0, 0);
      policy.recordSustainedRebuffer(t0);
      policy.recordSustainedRebuffer(t0.add(const Duration(seconds: 20)));
      policy.recordSustainedRebuffer(t0.add(const Duration(seconds: 40)));
      expect(policy.level, 2);
      expect(policy.targetWaitSeconds, 60);

      final same = policy.reconfigure(60);
      expect(same.level, 2);
      expect(same.targetWaitSeconds, 60);

      final clamped = policy.reconfigure(30);
      expect(clamped.level, 1);
      expect(clamped.targetWaitSeconds, 30);

      final disabled = policy.reconfigure(15);
      expect(disabled.enabled, isFalse);
      expect(disabled.level, 0);
      expect(disabled.targetWaitSeconds, 15);

      policy.reset();
      expect(policy.level, 0);
      expect(policy.targetWaitSeconds, 15);
      expect(policy.recentEventCount, 0);
      // After reset, a single event must not escalate immediately.
      expect(
        policy
            .recordSustainedRebuffer(t0.add(const Duration(seconds: 50)))
            .escalated,
        isFalse,
      );
    });

    test('stall and resume watchdog timeouts scale with active recovery target', () {
      for (final target in [15, 30, 60, 120, 180, 300]) {
        expect(
          computeEffectiveStallTimeout(live: true, rebufferWaitSeconds: target),
          Duration(seconds: target + 20),
        );
        expect(
          computeResumeWatchdogTimeout(live: true, rebufferWaitSeconds: target),
          Duration(seconds: target + 30),
        );
      }
      expect(
        computeEffectiveStallTimeout(live: true, rebufferWaitSeconds: 0),
        const Duration(seconds: 30),
      );
      expect(
        computeResumeWatchdogTimeout(live: true, rebufferWaitSeconds: 0),
        const Duration(seconds: 45),
      );
    });
  });
}
