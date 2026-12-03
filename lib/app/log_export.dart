/// Writing the debug logs into the public Downloads folder (`Downloads/tmhb-log/`).
///
/// Helps Android / Fire TV devices where the OS share sheet offers too few
/// destinations to retrieve diagnostic logs without ADB or cloud accounts.
library;

import 'dart:io';

import 'package:flutter/services.dart';

import 'log_share.dart';

/// The subdirectory of the public Downloads folder the exported logs land in.
const String logExportDirectoryName = 'tmhb-log';

/// Stamped exported filename `<yyyyMMdd-HHmmss-mmm>_<sourceName>`.
String exportedLogFileName(DateTime exportedAt, String sourceName) {
  String two(int v) => v.toString().padLeft(2, '0');
  final ms = exportedAt.millisecond.toString().padLeft(3, '0');
  return '${exportedAt.year}${two(exportedAt.month)}${two(exportedAt.day)}-'
      '${two(exportedAt.hour)}${two(exportedAt.minute)}'
      '${two(exportedAt.second)}-$ms'
      '_$sourceName';
}

/// One log file handed to the platform side for export.
class LogExportFile {
  const LogExportFile({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;
}

/// Platform export callback returning the target folder path.
typedef PlatformExportLogs = Future<String?> Function(
  List<LogExportFile> files,
);

/// Outcome of a [DebugLogDownloadsExporter.export] attempt.
enum DebugLogExportOutcome { exported, noLogs, unsupported }

/// Result of a [DebugLogDownloadsExporter.export] call.
class DebugLogExportResult {
  const DebugLogExportResult({
    required this.outcome,
    this.fileCount = 0,
    this.directoryPath,
  });

  final DebugLogExportOutcome outcome;
  final int fileCount;
  final String? directoryPath;
}

/// Exports recorded debug logs into `Downloads/tmhb-log/` on Android.
class DebugLogDownloadsExporter {
  DebugLogDownloadsExporter({
    required this._storeDirectory,
    PlatformExportLogs? platformExport,
    bool? supported,
    DateTime Function()? now,
  }) : _platformExport = platformExport ?? _platformExportLogs,
       _supported = supported ?? Platform.isAndroid,
       _now = now ?? DateTime.now;

  static const MethodChannel _channel = MethodChannel(
    'com.markun.tmhb/log_export',
  );

  final Directory _storeDirectory;
  final PlatformExportLogs _platformExport;
  final bool _supported;
  final DateTime Function() _now;

  static Future<String?> _platformExportLogs(List<LogExportFile> files) {
    return _channel.invokeMethod<String>('exportLogsToDownloads', {
      'files': [
        for (final file in files) {'name': file.name, 'bytes': file.bytes},
      ],
    });
  }

  /// Exports the current log files into `Downloads/tmhb-log/`.
  Future<DebugLogExportResult> export() async {
    final files = await collectDebugLogFiles(_storeDirectory);
    if (files.isEmpty) {
      return const DebugLogExportResult(outcome: DebugLogExportOutcome.noLogs);
    }
    if (!_supported) {
      return const DebugLogExportResult(
        outcome: DebugLogExportOutcome.unsupported,
      );
    }
    final exportedAt = _now();
    final payload = <LogExportFile>[];
    for (final file in files) {
      try {
        payload.add(
          LogExportFile(
            name: exportedLogFileName(exportedAt, file.path.split('/').last),
            bytes: await file.readAsBytes(),
          ),
        );
      } on FileSystemException {
        // Ignore files rotated away between listing and reading.
      }
    }
    if (payload.isEmpty) {
      return const DebugLogExportResult(outcome: DebugLogExportOutcome.noLogs);
    }
    final directoryPath = await _platformExport(payload);
    return DebugLogExportResult(
      outcome: DebugLogExportOutcome.exported,
      fileCount: payload.length,
      directoryPath: directoryPath,
    );
  }
}
