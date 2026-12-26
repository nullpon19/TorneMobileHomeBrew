/// App-wide typography roles switchable between Classic and torne-style modes:
/// - Classic (default): `GoogleSans` + `LINESeedJP` across all screens & metadata
/// - torne-style (hidden Easter-egg mode):
///   - Base UI chrome, settings & attribute badges: `GoogleSans` + `LINESeedJP`
///   - Programme titles, channel names & main-screen display headings:
///     `LogoTypeGothic` (`.otf`, Regular `w400` without faux bold)
///   - Information text (dates/times, counts, 3-digit channel numbers,
///     programme detail headings + body copy, EPG cell excerpts, mini-EPG meta):
///     `GoogleSans` + `KosugiMaru`
library;

import 'package:material_ui/material_ui.dart';

bool _useTorneTypography = false;

/// Whether the torne-style font hierarchy (`LogoTypeGothic` + `KosugiMaru`)
/// is currently enabled. Defaults to `false` (Classic `GoogleSans` + `LINESeedJP`).
bool get isAppTorneTypographyEnabled => _useTorneTypography;

/// Updates the active typography mode (`true` for torne, `false` for Classic).
void setAppTorneTypography(bool enabled) {
  _useTorneTypography = enabled;
}

/// Base UI font family (`GoogleSans` + `LINESeedJP`) for buttons, tabs, menus,
/// dialogs, settings screens, and broadcast attribute badges.
const String appBaseFontFamily = 'GoogleSans';

/// Fallback chain for base UI chrome (`GoogleSans` + `LINESeedJP`).
const List<String> appBaseFontFallback = <String>[
  'LINESeedJP',
  'NotoSansCJK',
  'sans-serif',
];

/// Display/title font family (`ロゴたいぷゴシック` OTF) for programme titles,
/// channel names, and main-screen AppBar headings in torne mode.
const String appTitleFontFamily = 'LogoTypeGothic';

/// Fallback chain for glyphs outside `LogoTypeGothic` (extended kanji, etc.).
const List<String> appTitleFontFallback = <String>[
  'LINESeedJP',
  'NotoSansCJK',
  'sans-serif',
];

/// Primary Latin/numeric family for `Google Sans + 丸ゴシック`.
const String appRoundedFontFamily = 'GoogleSans';

/// Fallback chain pairing `GoogleSans` with rounded Japanese `KosugiMaru`.
const List<String> appRoundedFontFallback = <String>[
  'KosugiMaru',
  'LINESeedJP',
  'NotoSansCJK',
  'sans-serif',
];

/// Primary Latin/numeric family for Classic & Gothic UI (settings & badges).
const String appGothicFontFamily = 'GoogleSans';

/// Fallback chain pairing `GoogleSans` with `LINESeedJP`.
const List<String> appGothicFontFallback = <String>[
  'LINESeedJP',
  'NotoSansCJK',
  'sans-serif',
];

/// Styles programme titles:
/// - In torne mode: `LogoTypeGothic` Regular (`FontWeight.w400`) without faux bold.
/// - In Classic mode (default): `GoogleSans` + `LINESeedJP`.
TextStyle appProgramTitleTextStyle([TextStyle? base, bool? torneStyle]) {
  final effective = base ?? const TextStyle();
  if (!(torneStyle ?? _useTorneTypography)) {
    return effective.copyWith(
      fontFamily: appGothicFontFamily,
      fontFamilyFallback: appGothicFontFallback,
    );
  }
  return effective.copyWith(
    fontFamily: appTitleFontFamily,
    fontFamilyFallback: appTitleFontFallback,
    fontWeight: FontWeight.w400,
    letterSpacing: effective.letterSpacing ?? -0.6,
  );
}

/// Styles main-screen AppBar headings (`番組表`, `録画予約`, `録画済み`, etc.).
TextStyle appDisplayHeadingTextStyle([TextStyle? base, bool? torneStyle]) =>
    appProgramTitleTextStyle(base, torneStyle);

/// Styles broadcast station/channel names.
TextStyle appChannelNameTextStyle([TextStyle? base, bool? torneStyle]) =>
    appProgramTitleTextStyle(base, torneStyle);

/// Styles 3-digit channel numbers (`051`, `081`, etc.) using bold `GoogleSans`
/// with tabular figures (`KosugiMaru` fallback in torne mode, `LINESeedJP` in Classic).
TextStyle appChannelNumberTextStyle([TextStyle? base, bool? torneStyle]) {
  final effective = base ?? const TextStyle();
  final useTorne = torneStyle ?? _useTorneTypography;
  return effective.copyWith(
    fontFamily: useTorne ? appRoundedFontFamily : appGothicFontFamily,
    fontFamilyFallback:
        useTorne ? appRoundedFontFallback : appGothicFontFallback,
    fontWeight: FontWeight.w700,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

/// Styles programme detail section headings (`番組内容`, `出演者`, etc.).
TextStyle appDetailHeadingTextStyle([TextStyle? base, bool? torneStyle]) {
  final useTorne = torneStyle ?? _useTorneTypography;
  if (!useTorne) {
    return appGothicTextStyle(base, false);
  }
  return appRoundedTextStyle(base, false, true)
      .copyWith(fontWeight: FontWeight.w400);
}

/// Styles information text (`GoogleSans` + `KosugiMaru` in torne mode,
/// `GoogleSans` + `LINESeedJP` in Classic mode).
TextStyle appRoundedTextStyle([
  TextStyle? base,
  bool tabularFigures = false,
  bool? torneStyle,
]) {
  final useTorne = torneStyle ?? _useTorneTypography;
  if (!useTorne) {
    return appGothicTextStyle(base, tabularFigures);
  }
  final effective = base ?? const TextStyle();
  return effective.copyWith(
    fontFamily: appRoundedFontFamily,
    fontFamilyFallback: appRoundedFontFallback,
    fontFeatures: tabularFigures
        ? const [FontFeature.tabularFigures()]
        : effective.fontFeatures,
  );
}

/// Styles dates, times, durations, and countdowns with tabular numerals.
TextStyle appDateTimeTextStyle([TextStyle? base, bool? torneStyle]) =>
    appRoundedTextStyle(base, true, torneStyle);

/// Styles counts such as `残り X 回`, `全 X 本`, and `全 X 件` with tabular numerals.
TextStyle appCountTextStyle([TextStyle? base, bool? torneStyle]) =>
    appRoundedTextStyle(base, true, torneStyle);

/// Styles programme detail body copy.
TextStyle appDetailBodyTextStyle([TextStyle? base, bool? torneStyle]) =>
    appRoundedTextStyle(base, false, torneStyle);

/// Styles text using the existing `GoogleSans` + `LINESeedJP` Gothic font.
TextStyle appGothicTextStyle([
  TextStyle? base,
  bool tabularFigures = false,
]) {
  final effective = base ?? const TextStyle();
  return effective.copyWith(
    fontFamily: appGothicFontFamily,
    fontFamilyFallback: appGothicFontFallback,
    fontFeatures: tabularFigures
        ? const [FontFeature.tabularFigures()]
        : effective.fontFeatures,
  );
}

/// Returns a copy of [base] whose `textTheme` and `primaryTextTheme` use the
/// existing `GoogleSans` + `LINESeedJP` Gothic typography.
ThemeData applyAppGothicFontToTheme(ThemeData base) {
  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: appGothicFontFamily,
      fontFamilyFallback: appGothicFontFallback,
    ),
    primaryTextTheme: base.primaryTextTheme.apply(
      fontFamily: appGothicFontFamily,
      fontFamilyFallback: appGothicFontFallback,
    ),
  );
}

/// Scopes settings screens, sub-screens, and settings dialogs to the existing
/// `GoogleSans` + `LINESeedJP` Gothic font while keeping base screens on
/// `LogoTypeGothic`.
class AppGothicScope extends StatelessWidget {
  const AppGothicScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final gothicTheme = applyAppGothicFontToTheme(Theme.of(context));
    return Theme(
      data: gothicTheme,
      child: DefaultTextStyle.merge(
        style: const TextStyle(
          fontFamily: appGothicFontFamily,
          fontFamilyFallback: appGothicFontFallback,
        ),
        child: child,
      ),
    );
  }
}
