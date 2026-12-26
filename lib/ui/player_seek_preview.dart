/// Seek-bar thumbnail preview: while the viewer drags the seek bar of a
/// recording, a small card above the bar shows the frame nearest the drag
/// position and the position itself.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/core.dart';
import 'format.dart';

/// Where one title's seek-preview frames come from: the position map (fetched
/// once per title) and one frame by entry index. Both answer empty / null on
/// any failure — a missing preview must never disturb playback.
class SeekThumbnailSource {
  const SeekThumbnailSource({required this.loadMap, required this.loadEntry});

  /// The title's thumbnail entry positions, in recording time.
  final Future<List<Duration>> Function() loadMap;

  /// The decoded image bytes of entry [entry], or null.
  final Future<Uint8List?> Function(int entry) loadEntry;
}

/// One title's preview state: the map, fetched once, and a bounded LRU cache
/// of decoded frames.
///
/// Entry fetches run one at a time with the newest request winning so a fast
/// scrub never queues a backlog against the nasne.
class SeekPreviewController {
  SeekPreviewController(this._source, [this._diag = const DiagLog.none()]);

  final SeekThumbnailSource _source;
  final DiagLog _diag;

  /// Decoded frames kept per title (~6 MB worst case for 260 KB BMPs).
  static const int cacheCap = 24;

  Future<List<Duration>>? _mapFuture;
  List<Duration>? _positions;
  bool _mapFailed = false;

  /// Entry index to image bytes, insertion-ordered; hits re-insert for LRU.
  final Map<int, Uint8List> _cache = {};

  int? _fetchingEntry;
  int? _pendingEntry;
  Completer<Uint8List?>? _pendingCompleter;

  /// The entry positions once the map has landed, else null.
  List<Duration>? get positions => _positions;

  /// Fetches the map if it has not landed yet. Transient errors are retried on
  /// the next call; a success is fetched once per title.
  Future<List<Duration>> ensureMap() {
    final landed = _positions;
    if (landed != null) return Future.value(landed);
    if (_mapFailed) {
      _mapFailed = false;
      _mapFuture = null;
    }
    return _mapFuture ??= _loadMap();
  }

  Future<List<Duration>> _loadMap() async {
    final watch = Stopwatch()..start();
    try {
      final positions = await _source.loadMap();
      _positions = positions;
      _diag(
        DiagCategory.seekPreview,
        'seek preview: map loaded, ${positions.length} entries'
        '${positions.isEmpty ? '' : ', last at ${positions.last.inSeconds}s'}'
        ' in ${watch.elapsedMilliseconds}ms',
      );
      return positions;
    } catch (e) {
      _mapFailed = true;
      _diag(
        DiagCategory.seekPreview,
        'seek preview: map load failed: $e',
      );
      return const [];
    }
  }

  /// The entry nearest [target], or null while the map is still in flight
  /// (or empty).
  int? entryFor(Duration target) {
    final positions = _positions;
    if (positions == null || positions.isEmpty) return null;
    return thumbnailEntryForPosition(positions, target);
  }

  /// The cached frame for [entry], or null. A hit promotes LRU recency.
  Uint8List? cachedEntry(int entry) {
    final bytes = _cache.remove(entry);
    if (bytes == null) return null;
    _cache[entry] = bytes;
    return bytes;
  }

  /// The frame for [entry]: from cache when present, else fetched one at a
  /// time with latest-request-wins coalescing.
  Future<Uint8List?> entryImage(int entry) {
    final cached = cachedEntry(entry);
    if (cached != null) return Future.value(cached);
    if (_fetchingEntry == entry) {
      if (_pendingEntry == entry && _pendingCompleter != null) {
        return _pendingCompleter!.future;
      }
      final completer = Completer<Uint8List?>();
      _pendingEntry = entry;
      _pendingCompleter = completer;
      return completer.future;
    }
    if (_fetchingEntry != null) {
      _pendingCompleter?.complete(null);
      final completer = Completer<Uint8List?>();
      _pendingEntry = entry;
      _pendingCompleter = completer;
      return completer.future;
    }
    return _fetch(entry);
  }

  Future<Uint8List?> _fetch(int entry) async {
    _fetchingEntry = entry;
    final watch = Stopwatch()..start();
    Uint8List? bytes;
    try {
      bytes = await _source.loadEntry(entry);
    } catch (e) {
      _diag(
        DiagCategory.seekPreview,
        'seek preview: entry $entry fetch failed: $e',
      );
    }
    _fetchingEntry = null;
    if (bytes != null) {
      _cache[entry] = bytes;
      while (_cache.length > cacheCap) {
        _cache.remove(_cache.keys.first);
      }
      _diag(
        DiagCategory.seekPreview,
        'seek preview: entry $entry fetched, ${bytes.length} bytes'
        ' in ${watch.elapsedMilliseconds}ms',
      );
    } else {
      _diag(
        DiagCategory.seekPreview,
        'seek preview: entry $entry unavailable'
        ' in ${watch.elapsedMilliseconds}ms',
      );
    }
    final pending = _pendingEntry;
    final completer = _pendingCompleter;
    _pendingEntry = null;
    _pendingCompleter = null;
    if (pending != null && completer != null && !completer.isCompleted) {
      if (pending == entry) {
        completer.complete(bytes);
      } else {
        unawaited(_fetch(pending).then(completer.complete));
      }
    }
    return bytes;
  }
}

/// The preview card: 16:9 frame over the drag position's timestamp.
class SeekPreviewCard extends StatelessWidget {
  const SeekPreviewCard({
    super.key,
    required this.image,
    required this.position,
  });

  final Uint8List? image;
  final Duration position;

  static const double width = 160;
  static const double imageHeight = width * 9 / 16;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('seek-preview-card'),
      width: width,
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: width,
            height: imageHeight,
            child: image == null
                ? const ColoredBox(color: Colors.black54)
                : Image.memory(image!, fit: BoxFit.fill, gaplessPlayback: true),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              formatPlaybackPosition(position),
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}

/// Where the card's left edge sits for a thumb at [thumbX] inside an area
/// [areaWidth] wide: centred on the thumb and kept inside with an 8px margin.
double seekPreviewCardLeft({
  required double thumbX,
  required double areaWidth,
  double cardWidth = SeekPreviewCard.width,
}) {
  final maxLeft = math.max(8.0, areaWidth - cardWidth - 8);
  return (thumbX - cardWidth / 2).clamp(8.0, maxLeft).toDouble();
}

/// The drag position a pointer at [x] on a bar spanning [left]..[right] names,
/// for a recording [duration] long.
Duration? seekPreviewTarget({
  required double x,
  required double left,
  required double right,
  required Duration duration,
}) {
  if (right <= left || duration <= Duration.zero) return null;
  final fraction = ((x - left) / (right - left)).clamp(0.0, 1.0).toDouble();
  return Duration(milliseconds: (duration.inMilliseconds * fraction).round());
}
