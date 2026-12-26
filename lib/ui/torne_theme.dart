/// Torne-inspired color palettes, gradients, shadows, and 3-hour EPG rainbow
/// tokens ported 1:1 from the verified UI prototype (`torne_theme.css`).
library;

import 'package:material_ui/material_ui.dart';

/// Official 3-hour-step 8-color torne EPG hour palette.
Color torneEpgHourColor(int hourJst) {
  final h = ((hourJst % 24) + 24) % 24;
  return switch (h ~/ 3) {
    0 => const Color(0xFF368014), // 0..2
    1 => const Color(0xFF4D9898), // 3..5
    2 => const Color(0xFF32C8EA), // 6..8
    3 => const Color(0xFF68E62E), // 9..11
    4 => const Color(0xFFEE9734), // 12..14
    5 => const Color(0xFFE66030), // 15..17
    6 => const Color(0xFF5040DC), // 18..20
    _ => const Color(0xFF941090), // 21..23
  };
}

/// High-contrast 3-hour-step 8-color palette dedicated to EPG minute boxes so
/// white condensed digits remain crisp and vivid against every time band.
Color epgMinuteBoxColor(int hourJst) {
  final h = ((hourJst % 24) + 24) % 24;
  return switch (h ~/ 3) {
    0 => const Color(0xFF1F7508), // 0..2 deep vivid green
    1 => const Color(0xFF1B7D86), // 3..5 rich deep teal
    2 => const Color(0xFF0098DA), // 6..8 vivid high-contrast cyan
    3 => const Color(0xFF3BA308), // 9..11 crisp vivid green
    4 => const Color(0xFFE86A00), // 12..14 deep vivid orange
    5 => const Color(0xFFF42A04), // 15..17 vibrant vermilion red
    6 => const Color(0xFF4A24BA), // 18..20 deep royal indigo
    _ => const Color(0xFF8E0072), // 21..23 deep vivid magenta
  };
}

/// 3-hour-step horizontal glossy gradient for the left/right EPG hour rulers.
/// Outer screen edge is deeper/darker; inner grid edge is brighter/luminous.
LinearGradient epgHourRulerGradient(int hourJst, {required bool isLeft}) {
  final h = ((hourJst % 24) + 24) % 24;
  final colors = switch (h ~/ 3) {
    0 => const [
      Color(0xFF2B6926),
      Color(0xFF256B0C),
      Color(0xFF3D8D0F),
      Color(0xFF53B61E),
      Color(0xFF64C82C),
    ], // 0..2
    1 => const [
      Color(0xFF2D6E70),
      Color(0xFF368184),
      Color(0xFF4D9898),
      Color(0xFF6BB5B5),
      Color(0xFF8CD2D2),
    ], // 3..5
    2 => const [
      Color(0xFF2D9FE6),
      Color(0xFF1FAFE3),
      Color(0xFF3BD5F1),
      Color(0xFF6AEDF5),
      Color(0xFF95EFF8),
    ], // 6..8
    3 => const [
      Color(0xFF38C344),
      Color(0xFF47CD2E),
      Color(0xFF7CEC2E),
      Color(0xFFA9F942),
      Color(0xFFC7F76F),
    ], // 9..11
    4 => const [
      Color(0xFFE0782F),
      Color(0xFFE6802B),
      Color(0xFFFEAA38),
      Color(0xFFFFDC50),
      Color(0xFFFCEB79),
    ], // 12..14
    5 => const [
      Color(0xFFC4403E),
      Color(0xFFD43D22),
      Color(0xFFF96324),
      Color(0xFFFE983C),
      Color(0xFFFFB14F),
    ], // 15..17
    6 => const [
      Color(0xFF5A45B6),
      Color(0xFF4A36C2),
      Color(0xFF564EE7),
      Color(0xFF6D82FA),
      Color(0xFF809DFE),
    ], // 18..20
    _ => const [
      Color(0xFF901D75),
      Color(0xFF8B0477),
      Color(0xFFA115A4),
      Color(0xFFBF50E4),
      Color(0xFFCE6CF8),
    ], // 21..23
  };
  return LinearGradient(
    begin: isLeft ? Alignment.centerLeft : Alignment.centerRight,
    end: isLeft ? Alignment.centerRight : Alignment.centerLeft,
    stops: const [0.0, 0.25, 0.55, 0.85, 1.0],
    colors: colors,
  );
}

/// Returns the JST hour (0..23) of the latest time band covered by a programme.
/// Uses `end - 1s` when `end > start` so exact hour boundaries (e.g. 17:00-18:00)
/// stay in the ending hour band (15..17) while cross-band programmes
/// (e.g. 16:30-23:10 -> 23:09:59, 23:30-00:30 -> 00:29:59) adopt the latest band.
int epgReservedBandHourJst(DateTime start, DateTime end) {
  final sample = end.isAfter(start)
      ? end.subtract(const Duration(seconds: 1))
      : start;
  return sample.toUtc().add(const Duration(hours: 9)).hour;
}

/// Vertical rich gradient for reserved programme cells in the target 3-hour band.
LinearGradient epgReservedHourGradient(int hourJst, {bool isDark = false}) {
  final h = ((hourJst % 24) + 24) % 24;
  final colors = switch (h ~/ 3) {
    0 => isDark
        ? const [Color(0xFF337C16), Color(0xFF26620F), Color(0xFF1A4709)]
        : const [Color(0xFF3D961A), Color(0xFF2E7611), Color(0xFF1F540A)],
    1 => isDark
        ? const [Color(0xFF408585), Color(0xFF306969), Color(0xFF224D4D)]
        : const [Color(0xFF4FA2A2), Color(0xFF3C8282), Color(0xFF295F5F)],
    2 => isDark
        ? const [Color(0xFF2396B8), Color(0xFF187796), Color(0xFF105872)]
        : const [Color(0xFF2DB4DA), Color(0xFF1F92B5), Color(0xFF146E8C)],
    3 => isDark
        ? const [Color(0xFF4FA31B), Color(0xFF3D8213), Color(0xFF2B610C)]
        : const [Color(0xFF5DC020), Color(0xFF479D15), Color(0xFF33780D)],
    4 => isDark
        ? const [Color(0xFFC9731E), Color(0xFFA85911), Color(0xFF854209)]
        : const [Color(0xFFE68924), Color(0xFFC96C14), Color(0xFFA3500A)],
    5 => isDark
        ? const [Color(0xFFC9441A), Color(0xFFA8300F), Color(0xFF852008)]
        : const [Color(0xFFEA5322), Color(0xFFCC3B13), Color(0xFFA1270A)],
    6 => isDark
        ? const [Color(0xFF4A3CC4), Color(0xFF392CA2), Color(0xFF281E7D)]
        : const [Color(0xFF5747E0), Color(0xFF4334C0), Color(0xFF2F2296)],
    _ => isDark
        ? const [Color(0xFF9E1174), Color(0xFF7E0A5E), Color(0xFF5E0347)]
        : const [Color(0xFFB41385), Color(0xFF920C6F), Color(0xFF700356)],
  };
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    stops: const [0.0, 0.52, 1.0],
    colors: colors,
  );
}

/// Immutable design-token bundle for light and dark torne surfaces.
@immutable
class TornePalette {
  const TornePalette({
    required this.isDark,
    required this.canvasGradient,
    required this.chromeTopGradient,
    required this.countStripGradient,
    required this.searchStripGradient,
    required this.cardSingleGradient,
    required this.cardFolderGradient,
    required this.cardSingleBorder,
    required this.cardFolderBorder,
    required this.folderTabGradient,
    required this.folderSpineGradient,
    required this.cardShadows,
    required this.cardFolderShadows,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textCountStrip,
    required this.textFolderCount,
    required this.sortTabGradient,
    required this.sortTabBorder,
    required this.sortTabText,
    required this.filterTabGradient,
    required this.btn3dSurfaceGradient,
    required this.btn3dBevelGradient,
    required this.btn3dOuterShadows,
    required this.btn3dInnerShadows,
    required this.checkOffGradient,
    required this.checkOffBorder,
    required this.checkOnGradient,
    required this.modalBgGradient,
    required this.modalBevelGradient,
    required this.modalDivider,
    required this.dropdownBgGradient,
    required this.dropdownBevelGradient,
    required this.dropdownBorder,
    required this.dropdownRowHover,
    required this.drawerBgGradient,
    required this.drawerLeftBorder,
    required this.drawerRowBorder,
    required this.drawerRowHighlight,
    required this.drawerRowActiveGradient,
    required this.drawerText,
    required this.drawerIconColor,
    required this.focusAmber,
    required this.epgCellBg,
    required this.epgCellBorder,
    required this.epgPastBg,
    required this.epgPastText,
    required this.epgPastMinuteBg,
    required this.epgDramaBg,
    required this.epgDramaGradient,
    required this.epgMovieBg,
    required this.epgMovieGradient,
    required this.epgAnimeBg,
    required this.epgAnimeGradient,
    required this.epgGutterBase,
    required this.epgReservedCreamGradient,
    required this.epgNowLineColor,
    required this.epgOrangeBadgeColor,
    required this.epgReservedGradient,
    required this.epgRecBarColor,
    required this.epgAttrBorder,
    required this.epgAttrBg,
    required this.epgAttrText,
    required this.epgDividerGold,
    required this.modalShadows,
  });

  final bool isDark;
  final LinearGradient canvasGradient;
  final LinearGradient chromeTopGradient;
  final LinearGradient countStripGradient;
  final LinearGradient searchStripGradient;

  final LinearGradient cardSingleGradient;
  final LinearGradient cardFolderGradient;
  final Color cardSingleBorder;
  final Color cardFolderBorder;
  final LinearGradient folderTabGradient;
  final LinearGradient folderSpineGradient;
  final List<BoxShadow> cardShadows;
  final List<BoxShadow> cardFolderShadows;

  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textCountStrip;
  final Color textFolderCount;

  final LinearGradient sortTabGradient;
  final Color sortTabBorder;
  final Color sortTabText;
  final LinearGradient filterTabGradient;

  final LinearGradient btn3dSurfaceGradient;
  final LinearGradient btn3dBevelGradient;
  final List<BoxShadow> btn3dOuterShadows;
  final List<BoxShadow> btn3dInnerShadows;

  final LinearGradient checkOffGradient;
  final Color checkOffBorder;
  final RadialGradient checkOnGradient;

  final LinearGradient modalBgGradient;
  final LinearGradient modalBevelGradient;
  final Color modalDivider;
  final LinearGradient dropdownBgGradient;
  final LinearGradient dropdownBevelGradient;
  final Color dropdownBorder;
  final Color dropdownRowHover;

  final LinearGradient drawerBgGradient;
  final Color drawerLeftBorder;
  final Color drawerRowBorder;
  final Color drawerRowHighlight;
  final LinearGradient drawerRowActiveGradient;
  final Color drawerText;
  final Color drawerIconColor;

  final Color focusAmber;

  final Color epgCellBg;
  final Color epgCellBorder;
  final Color epgPastBg;
  final Color epgPastText;
  final Color epgPastMinuteBg;
  final Color epgDramaBg;
  final LinearGradient epgDramaGradient;
  final Color epgMovieBg;
  final LinearGradient epgMovieGradient;
  final Color epgAnimeBg;
  final LinearGradient epgAnimeGradient;
  final Color epgGutterBase;
  final LinearGradient epgReservedCreamGradient;
  final Color epgNowLineColor;
  final Color epgOrangeBadgeColor;
  final LinearGradient epgReservedGradient;
  final Color epgRecBarColor;
  final Color epgAttrBorder;
  final Color epgAttrBg;
  final Color epgAttrText;
  final Color epgDividerGold;
  final List<BoxShadow> modalShadows;

  static TornePalette of(BuildContext context) {
    return fromBrightness(Theme.of(context).brightness);
  }

  static TornePalette fromBrightness(Brightness brightness) {
    return brightness == Brightness.dark ? dark : light;
  }

  static const TornePalette light = TornePalette(
    isDark: false,
    canvasGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.45, 1.0],
      colors: [Color(0xFFE9EAEC), Color(0xFFDEDFE2), Color(0xFFE4E5E8)],
    ),
    chromeTopGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xE0F7F7F8), Color(0xD6E7E8EB)],
    ),
    countStripGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xD12B2C30), Color(0xCC4E5056)],
    ),
    searchStripGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xD6E0E1E4), Color(0xD1D4D5D8)],
    ),
    cardSingleGradient: LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      stops: [0.0, 0.18, 0.50, 0.82, 1.0],
      colors: [
        Color(0xFFE4E4E4),
        Color(0xFFE6E6E6),
        Color(0xFFF3F3F3),
        Color(0xFFFFFFFF),
        Color(0xFFFFFFFF),
      ],
    ),
    cardFolderGradient: LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFFE3E3E3), Color(0xFFEBEBEB), Color(0xFFF4F4F4)],
    ),
    cardSingleBorder: Color(0xFFB8BBC2),
    cardFolderBorder: Color(0xFFB8AB6E),
    folderTabGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFFF3ECC3), Color(0xFFDED59A)],
    ),
    folderSpineGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.48, 1.0],
      colors: [Color(0xFFE2D9A5), Color(0xFFCBC081), Color(0xFF9F9154)],
    ),
    cardShadows: [
      BoxShadow(
        color: Color(0x3D000000),
        blurRadius: 2.5,
        offset: Offset.zero,
      ),
      BoxShadow(
        color: Color(0x24000000),
        blurRadius: 4.0,
        offset: Offset(0, 2),
      ),
    ],
    cardFolderShadows: [
      BoxShadow(
        color: Color(0x57807234),
        blurRadius: 2.5,
        offset: Offset.zero,
      ),
      BoxShadow(
        color: Color(0x38554B23),
        blurRadius: 5.0,
        offset: Offset(0, 2),
      ),
    ],
    textPrimary: Color(0xFF222327),
    textSecondary: Color(0xFF5A5D64),
    textMuted: Color(0xFF7B7E86),
    textCountStrip: Color(0xFFF5F5F7),
    textFolderCount: Color(0xFF35363A),
    sortTabGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.48, 0.51, 1.0],
      colors: [
        Color(0xFF63656B),
        Color(0xFF494B50),
        Color(0xFF35373C),
        Color(0xFF25272B),
      ],
    ),
    sortTabBorder: Color(0xEBFFFFFF),
    sortTabText: Color(0xFFFFFFFF),
    filterTabGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.35, 0.68, 1.0],
      colors: [
        Color(0xFFF3EED9),
        Color(0xFFD8CE99),
        Color(0xFFB1A366),
        Color(0xFF8F8249),
      ],
    ),
    btn3dSurfaceGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.50, 0.75],
      colors: [Color(0xFFE5E5E5), Color(0xFFECECEC), Color(0xFFF5F5F5)],
    ),
    btn3dBevelGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFFECECEC), Color(0xFFF2F2F2), Color(0xFFF9F9F9)],
    ),
    btn3dOuterShadows: [
      BoxShadow(
        color: Color(0x47000000),
        blurRadius: 3.0,
        spreadRadius: 0.5,
        offset: Offset.zero,
      ),
      BoxShadow(
        color: Color(0x24000000),
        blurRadius: 3.0,
        spreadRadius: 1.5,
        offset: Offset.zero,
      ),
    ],
    btn3dInnerShadows: [
      BoxShadow(
        color: Color(0x33000000),
        blurRadius: 3.0,
        spreadRadius: 0.0,
        offset: Offset.zero,
      ),
    ],
    checkOffGradient: LinearGradient(
      begin: Alignment(-0.75, -0.85),
      end: Alignment(0.75, 0.85),
      stops: [0.0, 0.48, 1.0],
      colors: [Color(0xFFA2A5AC), Color(0xFFC0C3CA), Color(0xFFE2E4E9)],
    ),
    checkOffBorder: Color(0xFFFFFFFF),
    checkOnGradient: RadialGradient(
      center: Alignment(-0.24, -0.52),
      radius: 0.95,
      stops: [0.0, 0.46, 1.0],
      colors: [Color(0xFFFF9BE0), Color(0xFFEF2CA4), Color(0xFFC2147F)],
    ),
    modalBgGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFFF8F8F9), Color(0xFFF1F2F4)],
    ),
    modalBevelGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFFE7E8EB), Color(0xFFEFF0F2), Color(0xFFE4E5E8)],
    ),
    modalDivider: Color(0xFFD6D8DE),
    dropdownBgGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFFF8F8F8), Color(0xFFEFEFEF), Color(0xFFE5E5E5)],
    ),
    dropdownBevelGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFFFDFDFD), Color(0xFFF5F5F5), Color(0xFFEEEEEE)],
    ),
    dropdownBorder: Color(0xFFB5A977),
    dropdownRowHover: Color(0xFFF3EFE0),
    drawerBgGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.46, 1.0],
      colors: [Color(0xFFE2E3E5), Color(0xFFE9E9EB), Color(0xFFF2F2F3)],
    ),
    drawerLeftBorder: Color(0xFFB5A35A),
    drawerRowBorder: Color(0x1C000000),
    drawerRowHighlight: Color(0xB8FFFFFF),
    drawerRowActiveGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.36, 0.74, 1.0],
      colors: [
        Color(0xFF9D8F4F),
        Color(0xFFB8A966),
        Color(0xFFD5C88E),
        Color(0xFFEEE8CB),
      ],
    ),
    drawerText: Color(0xFF4A4C52),
    drawerIconColor: Color(0xFFC4C6CC),
    focusAmber: Colors.amber,
    epgCellBg: Color(0xFFFFFFFF),
    epgCellBorder: Color(0xFFD7D9DF),
    epgPastBg: Color(0xFFF3F3F5),
    epgPastText: Color(0xFFA6A8AE),
    epgPastMinuteBg: Color(0xFFC2C4C8),
    epgDramaBg: Color(0xFFB0ECF9),
    epgDramaGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFF9FE8F7), Color(0xFFB0ECF9), Color(0xFFC6F2FC)],
    ),
    epgMovieBg: Color(0xFFB0F8CB),
    epgMovieGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFFA1F5C0), Color(0xFFB0F8CB), Color(0xFFC6FCD9)],
    ),
    epgAnimeBg: Color(0xFFFFD1EC),
    epgAnimeGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFFFFC5E5), Color(0xFFFFD1EC), Color(0xFFFFDCF0)],
    ),
    epgGutterBase: Color(0xFFF3F3F5),
    epgReservedCreamGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFFFFEEB8), Color(0xFFFFE4B7), Color(0xFFFEDAB8)],
    ),
    epgNowLineColor: Color(0xFFD63B3B),
    epgOrangeBadgeColor: Color(0xFFED8F27),
    epgReservedGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.55, 1.0],
      colors: [Color(0xFFFFA818), Color(0xFFF58A08), Color(0xFFEB7500)],
    ),
    epgRecBarColor: Color(0xFFDC2626),
    epgAttrBorder: Color(0xFF8A8E98),
    epgAttrBg: Color(0xFFF8F9FB),
    epgAttrText: Color(0xFF4C5059),
    epgDividerGold: Color(0xFFB5A66C),
    modalShadows: [
      BoxShadow(color: Color(0x4D000000), blurRadius: 3.0),
      BoxShadow(
        color: Color(0x7A000000),
        blurRadius: 42.0,
        offset: Offset(0, 18),
      ),
    ],
  );

  static const TornePalette dark = TornePalette(
    isDark: true,
    canvasGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFF16181D), Color(0xFF111318), Color(0xFF15171C)],
    ),
    chromeTopGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xE0272A32), Color(0xD61D1F26)],
    ),
    countStripGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xD60D0E12), Color(0xD121242B)],
    ),
    searchStripGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xD620232A), Color(0xD1191B21)],
    ),
    cardSingleGradient: LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFF1C1F26), Color(0xFF232730), Color(0xFF2C313C)],
    ),
    cardFolderGradient: LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFF1D2028), Color(0xFF252933), Color(0xFF2D323E)],
    ),
    cardSingleBorder: Color(0xFF3E4350),
    cardFolderBorder: Color(0xFF8B7E48),
    folderTabGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF696039), Color(0xFF4D4628)],
    ),
    folderSpineGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFF8E8048), Color(0xFF6E6334), Color(0xFF4C4422)],
    ),
    cardShadows: [
      BoxShadow(color: Color(0x85000000), blurRadius: 3.0),
      BoxShadow(
        color: Color(0x6B000000),
        blurRadius: 7.0,
        offset: Offset(0, 3),
      ),
    ],
    cardFolderShadows: [
      BoxShadow(color: Color(0x52918244), blurRadius: 3.0),
      BoxShadow(
        color: Color(0x80000000),
        blurRadius: 8.0,
        offset: Offset(0, 3),
      ),
    ],
    textPrimary: Color(0xFFECEEF4),
    textSecondary: Color(0xFFA9AFB9),
    textMuted: Color(0xFF7F8590),
    textCountStrip: Color(0xFFE6E8EF),
    textFolderCount: Color(0xFFD7D4C4),
    sortTabGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.48, 0.51, 1.0],
      colors: [
        Color(0xFF4C505A),
        Color(0xFF353840),
        Color(0xFF26282E),
        Color(0xFF1B1D22),
      ],
    ),
    sortTabBorder: Color(0xC7E2E8F0),
    sortTabText: Color(0xFFF3F4F8),
    filterTabGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFF8B8052), Color(0xFF70653C), Color(0xFF524929)],
    ),
    btn3dSurfaceGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFF21242C), Color(0xFF2A2E38), Color(0xFF333844)],
    ),
    btn3dBevelGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFF2D313C), Color(0xFF373C49), Color(0xFF434958)],
    ),
    btn3dOuterShadows: [
      BoxShadow(color: Color(0x8F000000), blurRadius: 3.0),
      BoxShadow(
        color: Color(0x5C000000),
        blurRadius: 3.0,
        spreadRadius: 2.0,
      ),
    ],
    btn3dInnerShadows: [
      BoxShadow(color: Color(0x6B000000), blurRadius: 3.0),
    ],
    checkOffGradient: LinearGradient(
      begin: Alignment(-0.75, -0.85),
      end: Alignment(0.75, 0.85),
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFF1B1E25), Color(0xFF2C303A), Color(0xFF434856)],
    ),
    checkOffBorder: Color(0x47FFFFFF),
    checkOnGradient: RadialGradient(
      center: Alignment(-0.24, -0.52),
      radius: 0.95,
      stops: [0.0, 0.46, 1.0],
      colors: [Color(0xFFFF9BE0), Color(0xFFEF2CA4), Color(0xFFC2147F)],
    ),
    modalBgGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF252831), Color(0xFF1F222A)],
    ),
    modalBevelGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFF353946), Color(0xFF3D4252), Color(0xFF313542)],
    ),
    modalDivider: Color(0xFF353945),
    dropdownBgGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFF303440), Color(0xFF272B35), Color(0xFF20232B)],
    ),
    dropdownBevelGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.52, 1.0],
      colors: [Color(0xFF3E4352), Color(0xFF343946), Color(0xFF2C303C)],
    ),
    dropdownBorder: Color(0xFF9A8C54),
    dropdownRowHover: Color(0xFF353224),
    drawerBgGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.50, 1.0],
      colors: [Color(0xFF1D2027), Color(0xFF242832), Color(0xFF2D323E)],
    ),
    drawerLeftBorder: Color(0xFFC5B162),
    drawerRowBorder: Color(0x57000000),
    drawerRowHighlight: Color(0x0FFFFFFF),
    drawerRowActiveGradient: LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      stops: [0.0, 0.44, 1.0],
      colors: [Color(0xFF8B7938), Color(0xFFA9954C), Color(0xFF524926)],
    ),
    drawerText: Color(0xFFD7DAE4),
    drawerIconColor: Color(0xFF565C6B),
    focusAmber: Colors.amberAccent,
    epgCellBg: Color(0xFF181A20),
    epgCellBorder: Color(0xFF2B2F3A),
    epgPastBg: Color(0xFF252932),
    epgPastText: Color(0xFF7B818E),
    epgPastMinuteBg: Color(0xFF474C58),
    epgDramaBg: Color(0xFF1B3440),
    epgDramaGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFF1E3E4C), Color(0xFF18323E), Color(0xFF132731)],
    ),
    epgMovieBg: Color(0xFF173826),
    epgMovieGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFF1A402B), Color(0xFF143221), Color(0xFF0F2619)],
    ),
    epgAnimeBg: Color(0xFF382235),
    epgAnimeGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFF47243F), Color(0xFF3A1D34), Color(0xFF2E1629)],
    ),
    epgGutterBase: Color(0xFF151820),
    epgReservedCreamGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.5, 1.0],
      colors: [Color(0xFF4B4024), Color(0xFF433620), Color(0xFF3A2C1B)],
    ),
    epgNowLineColor: Color(0xFFEF5350),
    epgOrangeBadgeColor: Color(0xFFF5A23E),
    epgReservedGradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      stops: [0.0, 0.55, 1.0],
      colors: [Color(0xFFFFA818), Color(0xFFF58A08), Color(0xFFEB7500)],
    ),
    epgRecBarColor: Color(0xFFEF4444),
    epgAttrBorder: Color(0xFF6E7482),
    epgAttrBg: Color(0xFF232732),
    epgAttrText: Color(0xFFD0D4DC),
    epgDividerGold: Color(0xFF9A8C54),
    modalShadows: [
      BoxShadow(color: Color(0x8C000000), blurRadius: 3.0),
      BoxShadow(
        color: Color(0xB8000000),
        blurRadius: 42.0,
        offset: Offset(0, 18),
      ),
    ],
  );
}
