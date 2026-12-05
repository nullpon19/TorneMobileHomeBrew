/// ARIB programme mark parsing & miniature EPG/title badges (Phase 41).
///
/// Separates broadcast attribute tags (`[字]`, `[二]`, `[多]`, `[解]`, `[デ]`,
/// `[再]`, `[生]`, etc.) into compact bordered badges, while turning
/// premier/final markers (`[新]`, `[終]`, `[初]`) into colored inline badges at
/// the start of the cleaned title.
library;

import 'package:material_ui/material_ui.dart';

import 'app_typography.dart';

enum EpgInlineBadgeKind {
  shin('新'),
  shu('終'),
  hatsu('初');

  const EpgInlineBadgeKind(this.label);
  final String label;
}

class ParsedBroadcastTitle {
  const ParsedBroadcastTitle({
    required this.cleanTitle,
    this.inlineBadges = const [],
    this.attributeBadges = const [],
  });

  final String cleanTitle;
  final List<EpgInlineBadgeKind> inlineBadges;
  final List<String> attributeBadges;
}

const Map<String, EpgInlineBadgeKind> _inlineMarkerMap = {
  '新': EpgInlineBadgeKind.shin,
  '終': EpgInlineBadgeKind.shu,
  '初': EpgInlineBadgeKind.hatsu,
};

const Set<String> _knownAttributeMarks = {
  '字',
  '二',
  '多',
  '解',
  'デ',
  '再',
  '生',
  '無',
  '料',
  '手',
  '双',
  '吹',
  '声',
  '映',
  '前',
  '後',
  '天',
  '交',
  '販',
  'HV',
  'SD',
  'P',
  'W',
  'MV',
  'S',
  'SS',
  'B',
  'N',
  'PPV',
};

final RegExp _markTokenPattern = RegExp(
  r'[\[［【(（]([^\]］】)）]{1,6})[\]］】)）]',
);

ParsedBroadcastTitle parseBroadcastTitleBadges(String rawTitle) {
  final inlineBadges = <EpgInlineBadgeKind>[];
  final attributeBadges = <String>[];
  final inlineSeen = <EpgInlineBadgeKind>{};
  final attrSeen = <String>{};

  final stripped = rawTitle.replaceAllMapped(_markTokenPattern, (match) {
    final full = match.group(0) ?? '';
    final inner = (match.group(1) ?? '').trim();
    final inlineKind = _inlineMarkerMap[inner];
    if (inlineKind != null) {
      if (inlineSeen.add(inlineKind)) {
        inlineBadges.add(inlineKind);
      }
      return '';
    }
    if (_knownAttributeMarks.contains(inner)) {
      if (attrSeen.add(inner)) {
        attributeBadges.add(inner);
      }
      return '';
    }
    return full;
  });

  final collapsed = stripped.replaceAll(RegExp(r'[\s\u3000]+'), ' ').trim();
  final cleanTitle = collapsed.isEmpty ? rawTitle.trim() : collapsed;
  return ParsedBroadcastTitle(
    cleanTitle: cleanTitle,
    inlineBadges: List.unmodifiable(inlineBadges),
    attributeBadges: List.unmodifiable(attributeBadges),
  );
}

class EpgAttributeMiniBadge extends StatelessWidget {
  const EpgAttributeMiniBadge({
    super.key,
    required this.label,
    this.inverted = false,
    this.isDark = false,
    this.badgeScale = 1.0,
    this.torneAccent = false,
  });

  final String label;
  final bool inverted;
  final bool isDark;
  final double badgeScale;
  final bool torneAccent;

  @override
  Widget build(BuildContext context) {
    final Color fgColor;
    final Color borderColor;
    final Color bgColor;
    if (inverted) {
      fgColor = Colors.white;
      borderColor = Colors.white70;
      bgColor = Colors.white.withValues(alpha: 0.14);
    } else if (label == '生') {
      fgColor = isDark ? const Color(0xFFFF8A80) : const Color(0xFFDC2626);
      borderColor = fgColor.withValues(alpha: 0.78);
      bgColor = fgColor.withValues(alpha: 0.12);
    } else if (label == '再') {
      fgColor = isDark ? const Color(0xFF81D4FA) : const Color(0xFF2563EB);
      borderColor = fgColor.withValues(alpha: 0.75);
      bgColor = fgColor.withValues(alpha: 0.10);
    } else {
      fgColor = isDark ? Colors.white70 : Colors.black87;
      borderColor = isDark ? Colors.white38 : Colors.black38;
      bgColor = isDark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.05);
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 3.0 * badgeScale,
        vertical: 0.5 * badgeScale,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(2.5 * badgeScale),
        border: Border.all(color: borderColor, width: 0.8),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: appGothicTextStyle(
          TextStyle(
            color: fgColor,
            fontSize: 8.5 * badgeScale,
            fontWeight: FontWeight.w700,
            height: 1.05,
          ),
        ),
      ),
    );
  }
}

class EpgInlineTitleBadge extends StatelessWidget {
  const EpgInlineTitleBadge({
    super.key,
    required this.kind,
    this.inverted = false,
    this.compact = false,
    this.badgeScale = 1.0,
  });

  final EpgInlineBadgeKind kind;
  final bool inverted;
  final bool compact;
  final double badgeScale;

  @override
  Widget build(BuildContext context) {
    final Color accent = switch (kind) {
      EpgInlineBadgeKind.shin => const Color(0xFFE65100),
      EpgInlineBadgeKind.shu => const Color(0xFF1565C0),
      EpgInlineBadgeKind.hatsu => const Color(0xFF00695C),
    };
    final bgColor = inverted ? Colors.white : accent;
    final fgColor = inverted ? accent : Colors.white;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: (compact ? 3.0 : 4.0) * badgeScale,
        vertical: (compact ? 0.5 : 1.0) * badgeScale,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(3.0 * badgeScale),
      ),
      child: Text(
        kind.label,
        maxLines: 1,
        style: appGothicTextStyle(
          TextStyle(
            color: fgColor,
            fontSize: (compact ? 8.0 : 9.5) * badgeScale,
            fontWeight: FontWeight.w800,
            height: 1.05,
          ),
        ),
      ),
    );
  }
}

/// Builds [TextSpan] segments for [text] highlighting every case-insensitive
/// match of [query] with [highlightBg] / [highlightFg].
List<InlineSpan> buildHighlightedTextSpans(
  String text,
  String? query, {
  TextStyle? baseStyle,
  required Color highlightBg,
  required Color highlightFg,
  bool boldMatch = true,
}) {
  final q = query?.trim() ?? '';
  if (q.isEmpty || text.isEmpty) {
    return [TextSpan(text: text, style: baseStyle)];
  }
  final lowerText = text.toLowerCase();
  final lowerQ = q.toLowerCase();
  final spans = <InlineSpan>[];
  var cursor = 0;
  while (cursor < text.length) {
    final idx = lowerText.indexOf(lowerQ, cursor);
    if (idx < 0) {
      spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
      break;
    }
    if (idx > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, idx), style: baseStyle));
    }
    spans.add(
      TextSpan(
        text: text.substring(idx, idx + q.length),
        style: (baseStyle ?? const TextStyle()).copyWith(
          backgroundColor: highlightBg,
          color: highlightFg,
          fontWeight: boldMatch ? FontWeight.bold : null,
        ),
      ),
    );
    cursor = idx + q.length;
  }
  return spans;
}

class EpgFormattedTitleText extends StatelessWidget {
  const EpgFormattedTitleText({
    super.key,
    required this.parsed,
    this.style,
    this.maxLines = 1,
    this.textAlign,
    this.inverted = false,
    this.compact = false,
    this.badgeScale = 1.0,
    this.highlightQuery,
    this.useProgramTitleFont = true,
  });

  final ParsedBroadcastTitle parsed;
  final TextStyle? style;
  final int maxLines;
  final TextAlign? textAlign;
  final bool inverted;
  final bool compact;
  final double badgeScale;
  final String? highlightQuery;
  final bool useProgramTitleFont;

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = useProgramTitleFont
        ? appProgramTitleTextStyle(style)
        : style;
    final hasQuery = (highlightQuery?.trim().isNotEmpty ?? false);
    if (parsed.inlineBadges.isEmpty && !hasQuery) {
      return Text(
        parsed.cleanTitle,
        style: effectiveStyle,
        maxLines: maxLines,
        textAlign: textAlign,
        overflow: TextOverflow.ellipsis,
      );
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final highlightBg = isDark
        ? const Color(0xFFFFD54F).withValues(alpha: 0.38)
        : const Color(0xFFFFF176);
    final highlightFg = isDark ? Colors.white : Colors.black;
    return Text.rich(
      TextSpan(
        style: effectiveStyle,
        children: [
          for (final kind in parsed.inlineBadges)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsets.only(right: 3 * badgeScale),
                child: EpgInlineTitleBadge(
                  kind: kind,
                  inverted: inverted,
                  compact: compact,
                  badgeScale: badgeScale,
                ),
              ),
            ),
          if (hasQuery)
            ...buildHighlightedTextSpans(
              parsed.cleanTitle,
              highlightQuery,
              baseStyle: effectiveStyle,
              highlightBg: highlightBg,
              highlightFg: highlightFg,
              boldMatch: !useProgramTitleFont,
            )
          else
            TextSpan(text: parsed.cleanTitle),
        ],
      ),
      style: effectiveStyle,
      maxLines: maxLines,
      textAlign: textAlign,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// Compact title row with inline `[新]`/`[終]`/`[初]` pill(s) and trailing
/// attribute mini-badges (`[字]`, `[二]`, `[再]`, etc.) so long titles elide
/// cleanly without hiding the broadcast attribute icons.
class BroadcastTitleLine extends StatelessWidget {
  const BroadcastTitleLine({
    super.key,
    required this.rawTitle,
    this.style,
    this.maxLines = 1,
    this.textAlign,
    this.mainAxisAlignment = MainAxisAlignment.start,
    this.darkSurface = false,
    this.inverted = false,
    this.badgeScale = 1.05,
    this.maxAttributeBadges = 5,
    this.highlightQuery,
    this.useProgramTitleFont = true,
  });

  final String rawTitle;
  final TextStyle? style;
  final int maxLines;
  final TextAlign? textAlign;
  final MainAxisAlignment mainAxisAlignment;
  final bool darkSurface;
  final bool inverted;
  final double badgeScale;
  final int maxAttributeBadges;
  final String? highlightQuery;
  final bool useProgramTitleFont;

  @override
  Widget build(BuildContext context) {
    final parsed = parseBroadcastTitleBadges(rawTitle);
    final attrs = parsed.attributeBadges.length > maxAttributeBadges
        ? parsed.attributeBadges.sublist(0, maxAttributeBadges)
        : parsed.attributeBadges;
    final inlineScale = (badgeScale * 1.05).clamp(1.0, 1.3);
    if (attrs.isEmpty) {
      return EpgFormattedTitleText(
        parsed: parsed,
        style: style,
        maxLines: maxLines,
        textAlign: textAlign,
        inverted: inverted,
        badgeScale: inlineScale,
        highlightQuery: highlightQuery,
        useProgramTitleFont: useProgramTitleFont,
      );
    }
    return Row(
      mainAxisAlignment: mainAxisAlignment,
      mainAxisSize: mainAxisAlignment == MainAxisAlignment.center
          ? MainAxisSize.min
          : MainAxisSize.max,
      crossAxisAlignment: maxLines == 1
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Flexible(
          child: EpgFormattedTitleText(
            parsed: parsed,
            style: style,
            maxLines: maxLines,
            textAlign: textAlign,
            inverted: inverted,
            badgeScale: inlineScale,
            highlightQuery: highlightQuery,
            useProgramTitleFont: useProgramTitleFont,
          ),
        ),
        const SizedBox(width: 6),
        Padding(
          padding: EdgeInsets.only(top: maxLines == 1 ? 0 : 2),
          child: Wrap(
            spacing: 3,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final tag in attrs)
                EpgAttributeMiniBadge(
                  label: tag,
                  inverted: inverted,
                  isDark: darkSurface,
                  badgeScale: badgeScale,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Multi-line detail/dialog heading with inline `[新]`/`[終]`/`[初]` pill(s)
/// and separated attribute mini-badges neatly aligned underneath.
class BroadcastTitleHeading extends StatelessWidget {
  const BroadcastTitleHeading({
    super.key,
    required this.rawTitle,
    this.style,
    this.maxLines = 3,
    this.darkSurface = false,
    this.badgeScale = 1.15,
    this.useProgramTitleFont = true,
  });

  final String rawTitle;
  final TextStyle? style;
  final int maxLines;
  final bool darkSurface;
  final double badgeScale;
  final bool useProgramTitleFont;

  @override
  Widget build(BuildContext context) {
    final parsed = parseBroadcastTitleBadges(rawTitle);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        EpgFormattedTitleText(
          parsed: parsed,
          style: style,
          maxLines: maxLines,
          badgeScale: (badgeScale * 1.08).clamp(1.0, 1.4),
          useProgramTitleFont: useProgramTitleFont,
        ),
        if (parsed.attributeBadges.isNotEmpty) ...[
          const SizedBox(height: 5),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final tag in parsed.attributeBadges)
                EpgAttributeMiniBadge(
                  label: tag,
                  isDark: darkSurface,
                  badgeScale: badgeScale,
                ),
            ],
          ),
        ],
      ],
    );
  }
}
