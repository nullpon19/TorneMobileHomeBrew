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

({
  String initialBody,
  List<Map<String, Object>> countdownUpdates,
  String releasedTitle,
  String releasedBody,
}) buildBackgroundCountdownNotificationPayload({
  required String baseTitle,
  required String summary,
  required DateTime pausedAt,
  required int releaseMinutes,
}) {
  if (releaseMinutes <= 0) {
    return (
      initialBody: '$summary — アプリに戻ると再開できます（通知から終了で nasne 解放）',
      countdownUpdates: const [],
      releasedTitle: 'nasne との接続を自動解放しました',
      releasedBody: '$summary — バックグラウンド一時停止を終了しました。',
    );
  }
  final releaseAt = pausedAt.add(Duration(minutes: releaseMinutes));
  final releaseTimeStr =
      '${releaseAt.hour.toString().padLeft(2, '0')}:${releaseAt.minute.toString().padLeft(2, '0')}';
  final updates = <Map<String, Object>>[
    for (var remaining = releaseMinutes - 1; remaining >= 1; remaining--)
      {
        'delaySeconds': (releaseMinutes - remaining) * 60,
        'title': '$baseTitle（あと $remaining 分）',
        'body': '$summary — $releaseTimeStr に自動解放（長押しで今すぐ解放）',
      },
  ];
  return (
    initialBody:
        '$summary — $releaseTimeStr に自動解放（あと $releaseMinutes 分・長押しで今すぐ解放）',
    countdownUpdates: updates,
    releasedTitle: 'nasne との接続を自動解放しました',
    releasedBody: '$summary — バックグラウンド一時停止が $releaseMinutes 分を超えたため、視聴を終了しました。',
  );
}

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
    List<Map<String, Object>> countdownUpdates = const [],
    String? releasedTitle,
    String? releasedBody,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('showBackgroundSessionNotification', {
        'title': title,
        'body': body,
        'releaseMinutes': releaseMinutes,
        if (countdownUpdates.isNotEmpty) 'countdownUpdates': countdownUpdates,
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
