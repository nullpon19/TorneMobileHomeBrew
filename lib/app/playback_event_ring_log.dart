/// Always-on compact ring-buffered playback event logger (safe non-secret
/// numeric/enum telemetry only) written under `<store>/debug_logs/playback_events.log`
/// so field playback issues retain post-mortem context even when the verbose
/// debug switch is OFF.
library;

import 'dart:io';

import 'bootstrap.dart';

class PlaybackEventRingLog {
  PlaybackEventRingLog(
    this._storeDirectory, {
    this.maxLines = 400,
    this.maxBytes = 64 * 1024,
  });

  final Directory _storeDirectory;
  final int maxLines;
  final int maxBytes;

  File get logFile =>
      File('${_storeDirectory.path}/$debugLogsDirectoryName/playback_events.log');

  Future<void> _chain = Future<void>.value();

  /// Records one compact single-line playback telemetry entry.
  /// Callers must pass only safe numeric/enum/stage facts (never URLs, IPs,
  /// credentials, keys, or programme titles).
  void record(String event, [Map<String, Object?> fields = const {}]) {
    final ts = DateTime.now().toIso8601String();
    final buf = StringBuffer('$ts [$event]');
    for (final entry in fields.entries) {
      final val = entry.value;
      if (val == null) continue;
      final sanitized = '$val'.replaceAll(RegExp(r'[\r\n]+'), ' ');
      buf.write(' ${entry.key}=$sanitized');
    }
    final line = buf.toString();
    _chain = _chain.then((_) => _append(line)).catchError((_) {});
  }

  /// Waits until all queued writes are flushed to disk (for tests).
  Future<void> flush() => _chain;

  Future<void> _append(String line) async {
    final file = logFile;
    await file.parent.create(recursive: true);
    List<String> lines = <String>[];
    if (await file.exists()) {
      final existing = await file.readAsString();
      if (existing.isNotEmpty) {
        lines = existing
            .split('\n')
            .where((l) => l.isNotEmpty)
            .toList(growable: true);
      }
    }
    lines.add(line);
    if (lines.length > maxLines) {
      lines = lines.sublist(lines.length - maxLines);
    }
    var joined = '${lines.join('\n')}\n';
    while (joined.length > maxBytes && lines.length > 1) {
      final drop = lines.length > 20 ? 10 : 1;
      lines = lines.sublist(drop);
      joined = '${lines.join('\n')}\n';
    }
    await file.writeAsString(joined, flush: true);
  }
}
