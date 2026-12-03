/// Picture-in-Picture / floating mini-player controller via `com.markun.tmhb/pip`.
///
/// Supported natively on Android (phone, tablet, Fire TV with Android 8+ PiP),
/// iOS / iPadOS (AVPictureInPictureController via AVSampleBufferDisplayLayer),
/// and desktop platforms (macOS / Windows always-on-top mini window).
/// Safely reports unsupported (`false`) on Web and test environments without a
/// registered plugin handler.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PipController {
  PipController({
    MethodChannel? channel,
    EventChannel? eventChannel,
    Stream<bool>? eventStreamOverride,
    bool? isSupportedOverride,
    bool? hasPlatformImplementationOverride,
  }) : _channel = channel ?? const MethodChannel(_channelName),
       _eventChannel = eventChannel ?? const EventChannel(_eventChannelName),
       _eventStreamOverride = eventStreamOverride, // ignore: prefer_initializing_formals
       _isSupportedOverride = isSupportedOverride, // ignore: prefer_initializing_formals
       // ignore: prefer_initializing_formals
       _hasPlatformImplementationOverride = hasPlatformImplementationOverride;

  static const String _channelName = 'com.markun.tmhb/pip';
  static const String _eventChannelName = 'com.markun.tmhb/pip_events';

  final MethodChannel _channel;
  final EventChannel _eventChannel;
  final Stream<bool>? _eventStreamOverride;
  final bool? _isSupportedOverride;
  final bool? _hasPlatformImplementationOverride;
  StreamController<bool>? _sharedModeController;
  StreamSubscription<dynamic>? _nativeSub;

  bool get _hasPlatformImplementation =>
      _hasPlatformImplementationOverride ??
      (!kIsWeb &&
          (Platform.isAndroid ||
              Platform.isIOS ||
              Platform.isMacOS ||
              Platform.isWindows));

  /// Registers callbacks invoked by native PiP controls (such as iOS PiP
  /// window play/pause, skip, background dismissal, or OS-triggered auto-PiP).
  /// Pass null to clear.
  void setNativeCommandHandler({
    void Function(bool playing)? onSetPlaying,
    void Function(int deltaSeconds)? onSkipByInterval,
    FutureOr<void> Function()? onClosedInBackground,
    FutureOr<void> Function()? onAutoPipWillStart,
  }) {
    if (onSetPlaying == null &&
        onSkipByInterval == null &&
        onClosedInBackground == null &&
        onAutoPipWillStart == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map<dynamic, dynamic>?;
      switch (call.method) {
        case 'onPipSetPlaying':
          final playing = args?['playing'] as bool?;
          if (playing != null) {
            onSetPlaying?.call(playing);
          }
          break;
        case 'onPipSkipByInterval':
          final delta = (args?['deltaSeconds'] as num?)?.toInt();
          if (delta != null) {
            onSkipByInterval?.call(delta);
          }
          break;
        case 'onPipClosedInBackground':
          await onClosedInBackground?.call();
          break;
        case 'onAutoPipWillStart':
          await onAutoPipWillStart?.call();
          break;
      }
      return null;
    });
  }

  Future<bool> isSupported() async {
    if (_isSupportedOverride != null) return _isSupportedOverride;
    if (!_hasPlatformImplementation) return false;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> enterPip({
    int aspectWidth = 16,
    int aspectHeight = 9,
    int? mpvHandle,
    bool? isPlaying,
    bool? isLive,
    String? hwdec,
  }) async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('enterPip', {
            'aspectWidth': aspectWidth,
            'aspectHeight': aspectHeight,
            'mpvHandle': ?mpvHandle,
            'isPlaying': ?isPlaying,
            'isLive': ?isLive,
            'hwdec': ?hwdec,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Attaches a freshly detached libmpv handle to an already-starting standby
  /// iOS PiP session triggered automatically by the OS.
  Future<bool> attachMpvToActivePip({
    int aspectWidth = 16,
    int aspectHeight = 9,
    required int mpvHandle,
    bool? isPlaying,
    bool? isLive,
    String? hwdec,
  }) async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('attachMpvToActivePip', {
            'aspectWidth': aspectWidth,
            'aspectHeight': aspectHeight,
            'mpvHandle': mpvHandle,
            'isPlaying': ?isPlaying,
            'isLive': ?isLive,
            'hwdec': ?hwdec,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Reports whether the most recent iOS [enterPip] call failed because the
  /// underlying mpv render context was still held by the previous renderer.
  Future<bool> wasLastStartContextBusy() async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('lastStartContextBusy') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> exitPip() async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('exitPip') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> updatePlaybackState({
    required bool isPlaying,
    bool? isLive,
  }) async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>('updatePlaybackState', {
        'isPlaying': isPlaying,
        'isLive': ?isLive,
      });
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }

  /// Publishes media metadata and lock-screen transport state on iOS / iPadOS.
  Future<void> updateNowPlaying({
    required String title,
    String? subtitle,
    required bool isPlaying,
    required bool isLive,
    Duration? duration,
    Duration? position,
  }) async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return;
    }
    try {
      final durationSec = duration != null && duration > Duration.zero
          ? duration.inMilliseconds / 1000.0
          : null;
      final elapsedSec = position != null && position >= Duration.zero
          ? position.inMilliseconds / 1000.0
          : null;
      await _channel.invokeMethod<bool>('updateNowPlaying', {
        'title': title,
        'subtitle': subtitle ?? '',
        'isPlaying': isPlaying,
        'isLive': isLive,
        'durationSeconds': ?durationSec,
        'elapsedSeconds': ?elapsedSec,
      });
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }

  /// Clears lock-screen Now Playing info and remote command handlers.
  Future<void> clearNowPlaying() async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>('clearNowPlaying');
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Future<void> setAutoPipEnabled(bool enabled) async {
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>('setAutoPipEnabled', {
        'enabled': enabled,
      });
    } on MissingPluginException {
      // Safe no-op in tests or unsupported platforms.
    } on PlatformException {
      // Non-fatal.
    }
  }

  Stream<bool> get onPipModeChanged {
    if (_eventStreamOverride != null) return _eventStreamOverride;
    if (_isSupportedOverride == false ||
        (_isSupportedOverride == null && !_hasPlatformImplementation)) {
      return const Stream<bool>.empty();
    }
    final existing = _sharedModeController;
    if (existing != null && !existing.isClosed) {
      return existing.stream;
    }
    late final StreamController<bool> controller;
    controller = StreamController<bool>.broadcast(
      onListen: () {
        if (_nativeSub != null) return;
        try {
          _nativeSub = _eventChannel.receiveBroadcastStream().listen(
            (event) {
              if (!controller.isClosed) {
                controller.add(event == true);
              }
            },
            onError: (_) {},
          );
        } on MissingPluginException {
          // Safe no-op in tests or unsupported environments.
        } on PlatformException {
          // Safe no-op when native channel is unavailable.
        }
      },
      onCancel: () {
        final active = _nativeSub;
        _nativeSub = null;
        if (active != null) {
          unawaited(active.cancel().catchError((_) {}));
        }
      },
    );
    _sharedModeController = controller;
    return controller.stream;
  }
}
