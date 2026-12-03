/// Local notification & OS background grace-task bridge via
/// `com.markun.tmhb/local_notifications`.
///
/// Used when playback pauses in the background (outside PiP) so the user is
/// visibly reminded that the nasne tuner/stream is still held, can tap an
/// action to release it immediately, and sees confirmation if it auto-releases.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class BackgroundSessionNotifier {
  BackgroundSessionNotifier({
    MethodChannel? channel,
    bool? hasPlatformImplementationOverride,
  }) : _channel = channel ?? const MethodChannel(_channelName),
       // ignore: prefer_initializing_formals
       _hasPlatformImplementationOverride = hasPlatformImplementationOverride;

  static const String _channelName = 'com.markun.tmhb/local_notifications';

  final MethodChannel _channel;
  final bool? _hasPlatformImplementationOverride;

  bool get _supported =>
      _hasPlatformImplementationOverride ?? (!kIsWeb && Platform.isIOS);

  void setOnStopRequested(FutureOr<void> Function()? handler) {
    if (!_supported) return;
    if (handler == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onBackgroundStopRequested') {
        await handler();
      }
      return null;
    });
  }

  Future<bool> requestPermission() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPermission') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> showBackgroundSessionNotification({
    required String title,
    required String body,
    int releaseMinutes = 0,
    String? releasedTitle,
    String? releasedBody,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('showBackgroundSessionNotification', {
        'title': title,
        'body': body,
        'releaseMinutes': releaseMinutes,
        'releasedTitle': ?releasedTitle,
        'releasedBody': ?releasedBody,
      });
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<void> cancelBackgroundSessionNotifications() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>(
        'cancelBackgroundSessionNotifications',
      );
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<void> beginBackgroundGraceTask() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('beginBackgroundGraceTask');
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<void> endBackgroundGraceTask() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('endBackgroundGraceTask');
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }
}
