/// Cross-platform ARIB STD-B24 built-in sound player.
///
/// Android uses the low-latency Kotlin AudioTrack synthesizer in
/// `FireTvHelper`; iOS, macOS, and Windows synthesize identical 44.1 kHz WAV
/// bytes in Dart and play them through `com.markun.tmhb/arib_sound` without
/// interrupting mpv playback audio.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/arib_chime_wav.dart';
import 'firetv_helper.dart';

/// Maps a physical antenna reception level (`0..maxLevel`) to a musical
/// continuous alignment beep pitch (`260 Hz` at level 0 up to `1320 Hz` at
/// max level).
double antennaToneFrequencyHz({
  required int level,
  required int maxLevel,
}) {
  final safeMax = maxLevel <= 0 ? 80 : maxLevel;
  final ratio = (level / safeMax).clamp(0.0, 1.0);
  return 260.0 * math.pow(1320.0 / 260.0, ratio);
}

class AribSoundPlayer {
  AribSoundPlayer({
    FireTvHelper? fireTvHelper,
    MethodChannel? channel,
    bool? isAndroidOverride,
    bool? isNativeWavSupportedOverride,
  }) : _fireTvHelper = fireTvHelper ?? FireTvHelper(),
       _channel = channel ?? const MethodChannel(_channelName),
       _isAndroidOverride = isAndroidOverride, // ignore: prefer_initializing_formals
       _isNativeWavSupportedOverride = isNativeWavSupportedOverride; // ignore: prefer_initializing_formals

  static const String _channelName = 'com.markun.tmhb/arib_sound';

  final FireTvHelper _fireTvHelper;
  final MethodChannel _channel;
  final bool? _isAndroidOverride;
  final bool? _isNativeWavSupportedOverride;

  bool get _isAndroid => _isAndroidOverride ?? _fireTvHelper.isAndroid;
  bool get _isNativeWavSupported =>
      _isNativeWavSupportedOverride ??
      (!kIsWeb && (Platform.isIOS || Platform.isMacOS || Platform.isWindows));

  Future<bool> playAribBuiltinSound(int soundId, {bool urgent = false}) async {
    if (_isAndroid) {
      return _fireTvHelper.playAribBuiltinSound(soundId, urgent: urgent);
    }
    if (!_isNativeWavSupported) return false;
    try {
      final wav = synthesizeAribBuiltinSoundWav(soundId, urgent: urgent);
      return await _channel.invokeMethod<bool>('playWav', {'wav': wav}) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Starts or smoothly glides a continuous antenna alignment tone at
  /// [frequencyHz] across Android / Fire TV, iOS / iPadOS, macOS, and Windows.
  Future<bool> setAntennaTone(double frequencyHz) async {
    if (_isAndroid) {
      return _fireTvHelper.setAntennaTone(frequencyHz);
    }
    if (!_isNativeWavSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('setAntennaTone', {
            'frequencyHz': frequencyHz,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Stops the continuous antenna alignment tone cleanly.
  Future<void> stopAntennaTone() async {
    if (_isAndroid) {
      await _fireTvHelper.stopAntennaTone();
      return;
    }
    if (!_isNativeWavSupported) return;
    try {
      await _channel.invokeMethod<bool>('stopAntennaTone');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}
