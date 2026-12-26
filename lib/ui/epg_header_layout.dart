/// Programme-guide header sizing & scroll-driven chrome hiding for short
/// landscape phone windows (width > height && height < 500dp).
library;

import 'dart:ui' show Size;

/// Heights of the guide's header rows for one window size.
class EpgHeaderLayout {
  const EpgHeaderLayout._({
    required this.compact,
    required this.appBarHeight,
    required this.bandVerticalPadding,
    required this.daySelectorHeight,
    required this.channelHeaderHeight,
    required this.channelLogoHeight,
  });

  /// Standard layout for portrait phones, tablets, TVs, and desktop windows.
  static const EpgHeaderLayout normal = EpgHeaderLayout._(
    compact: false,
    appBarHeight: null,
    bandVerticalPadding: 8,
    daySelectorHeight: 48,
    channelHeaderHeight: 54,
    channelLogoHeight: 22,
  );

  /// Short-landscape layout that reclaims ~50dp+ of vertical grid height on
  /// landscape phones (~360–430dp tall).
  static const EpgHeaderLayout compactLayout = EpgHeaderLayout._(
    compact: true,
    appBarHeight: 40,
    bandVerticalPadding: 4,
    daySelectorHeight: 28,
    channelHeaderHeight: 44,
    channelLogoHeight: 16,
  );

  /// Landscape windows shorter than this use [compactLayout].
  static const double compactMaxHeight = 500;

  factory EpgHeaderLayout.forSize(Size size) =>
      size.width > size.height && size.height < compactMaxHeight
      ? compactLayout
      : normal;

  final bool compact;
  final double? appBarHeight;
  final double bandVerticalPadding;
  final double daySelectorHeight;
  final double channelHeaderHeight;
  final double channelLogoHeight;
}

/// Scroll-driven hiding of the title bar and band switch in compact landscape
/// mode. Scrolling down past [hideThreshold] hides them; scrolling back up
/// past [showThreshold] or reaching the top brings them back.
class EpgChromeHider {
  static const double hideThreshold = 48;
  static const double showThreshold = 24;

  bool hidden = false;
  double _accumulated = 0;

  /// Feeds one user-driven scroll delta (positive = scrolling down).
  /// Returns true when [hidden] changes.
  bool update({
    required bool compact,
    required double offset,
    required double delta,
  }) {
    if (!compact || offset <= 0) {
      _accumulated = 0;
      if (!hidden) return false;
      hidden = false;
      return true;
    }
    if (delta == 0) return false;
    if ((_accumulated > 0) != (delta > 0)) _accumulated = 0;
    _accumulated += delta;
    if (!hidden && _accumulated > hideThreshold) {
      hidden = true;
      _accumulated = 0;
      return true;
    }
    if (hidden && _accumulated < -showThreshold) {
      hidden = false;
      _accumulated = 0;
      return true;
    }
    return false;
  }
}
