/// Opening a URL in the system browser (plan 154).
///
/// The first consumer is the registered-nasne menu's nasneHOME
/// action: nasneHOME is the unit's own web UI, so the app hands
/// its URL to the OS instead of reimplementing it.
library;

import 'dart:io';

import 'package:flutter/services.dart';

/// A command that opens a URL in the desktop's default browser.
class BrowserCommand {
  const BrowserCommand(
    this.executable,
    this.arguments, {
    required this.exitCodeMatters,
  });

  /// The program to run (`open`, `xdg-open`, `cmd`).
  final String executable;

  /// Its arguments: the URL to open (plus fixed launcher arguments).
  final List<String> arguments;

  /// Whether a non-zero exit code means the open failed.
  final bool exitCodeMatters;
}

/// The browser command that opens [url] on desktop platforms, or null on mobile.
BrowserCommand? browserCommandFor({
  required bool isWindows,
  required bool isMacOS,
  required bool isLinux,
  required String url,
}) {
  if (isWindows) {
    return BrowserCommand(
      'cmd',
      ['/c', 'start', '', url],
      exitCodeMatters: false,
    );
  }
  if (isMacOS) {
    return BrowserCommand('open', [url], exitCodeMatters: true);
  }
  if (isLinux) {
    return BrowserCommand('xdg-open', [url], exitCodeMatters: true);
  }
  return null;
}

/// The platform call behind [ExternalBrowserOpener] on mobile.
typedef PlatformOpenUrl = Future<bool> Function(String url);

/// Opens URLs in the system browser.
class ExternalBrowserOpener {
  ExternalBrowserOpener({
    Future<ProcessResult> Function(String executable, List<String> arguments)?
    runProcess,
    PlatformOpenUrl? platformOpen,
    bool? isWindows,
    bool? isMacOS,
    bool? isLinux,
    bool? isAndroid,
    bool? isIOS,
  }) : _runProcess = runProcess ?? Process.run,
       _platformOpen = platformOpen ?? _channelOpenUrl,
       _isWindows = isWindows ?? Platform.isWindows,
       _isMacOS = isMacOS ?? Platform.isMacOS,
       _isLinux = isLinux ?? Platform.isLinux,
       _isAndroid = isAndroid ?? Platform.isAndroid,
       _isIOS = isIOS ?? Platform.isIOS;

  static const MethodChannel _channel = MethodChannel(
    'com.markun.tmhb/external_browser',
  );

  final Future<ProcessResult> Function(String executable, List<String> arguments)
  _runProcess;
  final PlatformOpenUrl _platformOpen;
  final bool _isWindows;
  final bool _isMacOS;
  final bool _isLinux;
  final bool _isAndroid;
  final bool _isIOS;

  static Future<bool> _channelOpenUrl(String url) async {
    try {
      return await _channel.invokeMethod<bool>('openUrl', url) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Opens [url] in the system browser and returns whether the platform took it.
  Future<bool> open(String url) async {
    final cmd = browserCommandFor(
      isWindows: _isWindows,
      isMacOS: _isMacOS,
      isLinux: _isLinux,
      url: url,
    );
    if (cmd != null) {
      final result = await _runProcess(cmd.executable, cmd.arguments);
      return !cmd.exitCodeMatters || result.exitCode == 0;
    }
    if (_isAndroid || _isIOS) {
      return _platformOpen(url);
    }
    return false;
  }
}
