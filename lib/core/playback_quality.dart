/// Explicit playback quality model (fork import: tak's torne mobile HB KAI):
/// DR / 3倍 / モバイル as named choices with automatic fallback and legacy
/// `playback_use_mobile` boolean migration.
library;

import 'models/title.dart';

/// One explicit playback quality. [value] matches the DIDL res `quality`
/// query value (`dr` / `x3` / `mobile`).
enum PlaybackQuality {
  dr('DR'),
  x3('3倍'),
  mobile('モバイル');

  const PlaybackQuality(this.label);

  final String label;
  String get value => name;
}

PlaybackQuality? parsePlaybackQuality(String? value) => switch (value) {
  'dr' => PlaybackQuality.dr,
  'x3' => PlaybackQuality.x3,
  'mobile' => PlaybackQuality.mobile,
  _ => null,
};

PlaybackQuality? playbackQualityFromLegacyUseMobile(String? value) =>
    switch (value) {
      'true' => PlaybackQuality.mobile,
      'false' => PlaybackQuality.dr,
      _ => null,
    };

extension PlaybackQualitySelection on List<TitleRes> {
  TitleRes? resForQuality(PlaybackQuality quality) {
    for (final r in this) {
      if (r.quality == quality.value) return r;
    }
    return null;
  }

  TitleRes? get _unnamedOriginalRes {
    if (resForQuality(PlaybackQuality.dr) != null ||
        resForQuality(PlaybackQuality.x3) != null) {
      return null;
    }
    for (final r in this) {
      if (r.quality != PlaybackQuality.mobile.value) return r;
    }
    return null;
  }

  List<PlaybackQuality> get availableQualities => [
    if (resForQuality(PlaybackQuality.dr) != null ||
        _unnamedOriginalRes != null)
      PlaybackQuality.dr,
    if (resForQuality(PlaybackQuality.x3) != null) PlaybackQuality.x3,
    if (resForQuality(PlaybackQuality.mobile) != null) PlaybackQuality.mobile,
  ];

  PlaybackQuality? effectiveQuality(PlaybackQuality preferred) {
    final available = availableQualities;
    if (available.isEmpty) return null;
    if (available.contains(preferred)) return preferred;
    const fallbackOrder = [
      PlaybackQuality.dr,
      PlaybackQuality.x3,
      PlaybackQuality.mobile,
    ];
    for (final quality in fallbackOrder) {
      if (available.contains(quality)) return quality;
    }
    return null;
  }

  TitleRes? resForPreferredQuality(PlaybackQuality preferred) {
    final effective = effectiveQuality(preferred);
    if (effective == null) return null;
    return resForQuality(effective) ??
        (effective == PlaybackQuality.dr ? _unnamedOriginalRes : null);
  }

  String qualityLabel(PlaybackQuality quality) {
    if (quality == PlaybackQuality.dr &&
        resForQuality(PlaybackQuality.dr) == null) {
      final unnamed = _unnamedOriginalRes;
      if (unnamed != null) {
        return unnamed.quality == null ? '元画質' : '元画質 (${unnamed.quality})';
      }
    }
    return quality.label;
  }
}
