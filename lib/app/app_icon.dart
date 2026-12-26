/// Selectable app icons (plan 173 + Katte-ban default): allows
/// switching the launcher icon between the Katte-ban gray Nasuka
/// icon (default here) and the three upstream icons.
///
/// Android phone/tablet switches through activity-aliases in
/// AndroidManifest.xml; iOS/iPadOS switches through
/// `UIApplication.setAlternateIconName`. Fire TV / Android TV
/// (16:9 banner kept fixed for Fire OS stability) and desktop
/// platforms report `isSupported == false` and hide the setting.
library;

import 'dart:io';

import 'package:flutter/services.dart';

/// One selectable launcher icon.
enum AppIconChoice {
  /// Katte-ban default: gray Nasuka icon.
  katte('katte', 'ナスカ (勝手版・グレー)', 'assets/icon/preview_katte.png'),

  /// Upstream default (plan 173): Nasuka in 3D.
  newIcon('new', 'ナスカ (3D)', 'assets/icon/preview_new.png'),

  /// Upstream plan-171 icon: Nasuka illustration.
  illustration(
    'illustration',
    'ナスカ (イラスト)',
    'assets/icon/preview_illustration.png',
  ),

  /// Pre-Nasuka icon.
  legacy('legacy', '旧アイコン', 'assets/icon/preview_legacy.png');

  const AppIconChoice(this.id, this.label, this.previewAsset);

  /// Stable storage & method-channel id.
  final String id;

  /// Human-readable label shown in the settings UI.
  final String label;

  /// Bundled preview asset shown in the settings tile & picker.
  final String previewAsset;

  /// Parses a known [id], or returns null when unrecognized or missing.
  static AppIconChoice? tryFromId(String? id) => switch (id) {
    'katte' => AppIconChoice.katte,
    'new' => AppIconChoice.newIcon,
    'illustration' => AppIconChoice.illustration,
    'legacy' => AppIconChoice.legacy,
    _ => null,
  };

  /// Restores a stored [id]; unrecognized or missing values fall
  /// back to [AppIconChoice.katte].
  static AppIconChoice fromId(String? id) =>
      tryFromId(id) ?? AppIconChoice.katte;
}

/// The launcher-icon state reported by the platform.
class AppIconPlatformState {
  const AppIconPlatformState(this.enabledChoices);

  /// Choices whose launcher entry is effectively enabled.
  final List<AppIconChoice> enabledChoices;

  /// Whether exactly [choice] is enabled and nothing else is.
  bool isExactly(AppIconChoice choice) =>
      enabledChoices.length == 1 && enabledChoices.single == choice;
}

/// Applies an [AppIconChoice] to the platform's launcher icon.
abstract interface class AppIconSwitcher {
  /// Whether this device supports runtime launcher-icon switching
  /// (Android phone/tablet and iOS/iPadOS only; TV and desktop
  /// return `false`).
  bool get isSupported;

  /// Whether startup can inspect the platform's actual enabled aliases
  /// and repair a mismatch (Android phone/tablet only; iOS and TV are false).
  bool get supportsStartupReconcile;

  /// Applies [choice] and returns whether the platform accepted it.
  Future<bool> apply(AppIconChoice choice);

  /// The platform's actual enabled launcher choices, or null when unavailable.
  Future<AppIconPlatformState?> currentState();
}

/// [AppIconSwitcher] backed by the `com.markun.tmhb/app_icon`
/// method channel.
class MethodChannelAppIconSwitcher implements AppIconSwitcher {
  MethodChannelAppIconSwitcher({
    MethodChannel? channel,
    bool? isAndroid,
    this.isAndroidTv = false,
    bool? isIOS,
  }) : _channel = channel ?? const MethodChannel(_channelName),
       _isAndroid = isAndroid ?? Platform.isAndroid,
       _isIOS = isIOS ?? Platform.isIOS;

  static const _channelName = 'com.markun.tmhb/app_icon';

  final MethodChannel _channel;
  final bool _isAndroid;
  final bool isAndroidTv;
  final bool _isIOS;

  @override
  bool get isSupported => (_isAndroid && !isAndroidTv) || _isIOS;

  @override
  bool get supportsStartupReconcile => _isAndroid && !isAndroidTv;

  @override
  Future<bool> apply(AppIconChoice choice) async {
    if (!isSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('setIcon', choice.id) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<AppIconPlatformState?> currentState() async {
    if (!supportsStartupReconcile) return null;
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('getIconState');
      if (raw == null) return null;
      return AppIconPlatformState([
        for (final id in raw.whereType<String>()) ?AppIconChoice.tryFromId(id),
      ]);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
