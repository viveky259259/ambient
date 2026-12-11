// Design tokens and theme from phone/DESIGN.md.
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../protocol/models.dart';

/// Color tokens from phone/DESIGN.md.
abstract final class AmbientColors {
  static const ground = Color(0xFFFFFFFF);
  static const ink = Color(0xFF1D1D1F);
  static const inkMuted = Color(0xFF6E6E73);
  static const rule = Color(0xFFE8E8ED);
  static const wash = Color(0xFFF5F5F7);
  static const notch = Color(0xFF000000);

  static const waiting = Color(0xFFF5A524);
  static const done = Color(0xFF3FB950);
  static const error = Color(0xFFF85149);

  static const claude = Color(0xFFD97757);
  static const codex = Color(0xFF10A37F);
  static const gemini = Color(0xFF4F8DF7);

  static const promptBg = Color(0xFFFFF8EB);
  static const promptBorder = Color(0xFFF6D9A6);
  static const promptCommandBorder = Color(0xFFF1E2C4);
  static const promptDenyBorder = Color(0xFFE3D5BA);

  static const passChipBg = Color(0xFFEAF7EC);
  static const passChipText = Color(0xFF1F7A33);

  static const failChipBg = Color(0xFFFDECEB);
  static const failChipText = Color(0xFFB42318);
  static const verdictText = Color(0xFF8F1D14);

  static const riskChipBg = Color(0xFFFFF3DC);
  static const riskChipText = Color(0xFF8A5A00);

  static const diffAddedBg = Color(0xFFEAF7EC);
  static const diffAddedText = Color(0xFF14532D);
  static const diffRemovedBg = Color(0xFFFDECEB);
  static const diffRemovedText = Color(0xFF8F1D14);
  static const diffGutter = Color(0xFFB0B0B5);
}

/// Radius and spacing tokens from phone/DESIGN.md.
abstract final class AmbientMetrics {
  static const double radiusCommand = 8;
  static const double radiusButton = 12;
  static const double radiusCard = 14;
  static const double radiusPill = 999;

  static const double phonePadding = 24;
  static const double rowVerticalPadding = 14;
  static const double rowGap = 12;
  static const double sectionTopGap = 24;

  static const double minTapTarget = 44;
  static const double webBreakpoint = 900;
  static const double webQueueWidth = 420;

  /// The widest a chat's reading column gets on the web.
  static const double chatColumnMax = 760;
  static const double fileAddedColumnWidth = 44;
  static const double fileRemovedColumnWidth = 36;
  static const double diffGutterWidth = 28;
}

/// Typography helpers using Inter and JetBrains Mono.
abstract final class AmbientType {
  static TextStyle pairTitle({Color color = Colors.white}) {
    return GoogleFonts.inter(
      fontSize: 40,
      height: 42 / 40,
      fontWeight: FontWeight.w800,
      letterSpacing: -1.2,
      color: color,
    );
  }

  static TextStyle queueTitle({Color color = AmbientColors.ink}) {
    return GoogleFonts.inter(
      fontSize: 34,
      height: 38 / 34,
      fontWeight: FontWeight.w800,
      letterSpacing: -1.0,
      color: color,
    );
  }

  static TextStyle screenTitle({Color color = AmbientColors.ink}) {
    return GoogleFonts.inter(
      fontSize: 28,
      height: 32 / 28,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.8,
      color: color,
    );
  }

  static TextStyle promptHeadline({Color color = AmbientColors.ink}) {
    return GoogleFonts.inter(
      fontSize: 20,
      height: 25 / 20,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.3,
      color: color,
    );
  }

  static TextStyle rowTitle({Color color = AmbientColors.ink}) {
    return GoogleFonts.inter(
      fontSize: 16,
      height: 21 / 16,
      fontWeight: FontWeight.w600,
      color: color,
    );
  }

  static TextStyle body({Color color = AmbientColors.ink}) {
    return GoogleFonts.inter(
      fontSize: 16,
      height: 23 / 16,
      fontWeight: FontWeight.w400,
      color: color,
    );
  }

  /// A chat message: a step denser than [body], since chats run long.
  static TextStyle chatBody({Color color = AmbientColors.ink}) {
    return GoogleFonts.inter(
      fontSize: 15,
      height: 22 / 15,
      fontWeight: FontWeight.w400,
      color: color,
    );
  }

  static TextStyle meta({Color color = AmbientColors.inkMuted}) {
    return GoogleFonts.inter(
      fontSize: 13,
      height: 18 / 13,
      fontWeight: FontWeight.w400,
      color: color,
    );
  }

  static TextStyle sectionLabel({Color color = AmbientColors.ink}) {
    return GoogleFonts.inter(
      fontSize: 13,
      height: 16 / 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 13 * 0.06,
      color: color,
    );
  }

  static TextStyle subLabel({Color color = AmbientColors.inkMuted}) {
    return GoogleFonts.inter(
      fontSize: 12,
      height: 16 / 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 12 * 0.06,
      color: color,
    );
  }

  static TextStyle mono({
    double size = 12.5,
    double? height,
    FontWeight fontWeight = FontWeight.w400,
    Color color = AmbientColors.ink,
  }) {
    return GoogleFonts.jetBrainsMono(
      fontSize: size,
      height: height,
      fontWeight: fontWeight,
      color: color,
    );
  }

  static TextStyle diffLine({Color color = AmbientColors.ink}) {
    return GoogleFonts.jetBrainsMono(
      fontSize: 12.5,
      height: 20 / 12.5,
      fontWeight: FontWeight.w400,
      color: color,
    );
  }
}

/// Returns the 8 px dot color for an agent id.
Color agentColor(String agent) {
  switch (agent) {
    case 'claude':
      return AmbientColors.claude;
    case 'codex':
      return AmbientColors.codex;
    case 'gemini':
      return AmbientColors.gemini;
    default:
      return AmbientColors.inkMuted;
  }
}

/// Returns the signal-lamp color for a mood.
Color moodColor(Mood mood) {
  switch (mood) {
    case Mood.waiting:
      return AmbientColors.waiting;
    case Mood.done:
      return AmbientColors.done;
    case Mood.error:
      return AmbientColors.error;
    case Mood.working:
      return AmbientColors.gemini;
    case Mood.idle:
      return AmbientColors.inkMuted;
  }
}

/// Collects the distinct Mac / machine names shown in the current state.
List<String> machineNames(MacState state, {String? fallbackMac}) {
  final names = <String>{};
  if (state.mac.isNotEmpty) {
    names.add(state.mac);
  } else if (fallbackMac != null && fallbackMac.isNotEmpty) {
    names.add(fallbackMac);
  }
  for (final session in state.sessions) {
    if (session.machine.isNotEmpty) names.add(session.machine);
  }
  for (final ask in state.asks) {
    if (ask.machine.isNotEmpty) names.add(ask.machine);
  }
  for (final review in state.reviews) {
    if (review.machine.isNotEmpty) names.add(review.machine);
  }
  return names.toList();
}

/// Application ThemeData using the signal-lamp palette and Inter text theme.
ThemeData buildAmbientTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    scaffoldBackgroundColor: AmbientColors.ground,
    dividerColor: AmbientColors.rule,
    colorScheme: const ColorScheme.light(
      primary: AmbientColors.ink,
      onPrimary: Colors.white,
      secondary: AmbientColors.waiting,
      onSecondary: AmbientColors.ink,
      surface: AmbientColors.ground,
      onSurface: AmbientColors.ink,
      error: AmbientColors.error,
      onError: Colors.white,
      outline: AmbientColors.rule,
    ),
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: GoogleFonts.inter().fontFamily,
      bodyColor: AmbientColors.ink,
      displayColor: AmbientColors.ink,
    ),
    dividerTheme: const DividerThemeData(
      color: AmbientColors.rule,
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: AmbientColors.ink,
      contentTextStyle: GoogleFonts.inter(
        color: Colors.white,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AmbientMetrics.radiusButton),
      ),
    ),
  );
}
