// Black notch pill carrying overall connection and queue state.
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import 'agent_dot.dart';
import 'relative_time.dart';

/// Centered black pill displaying the live signal-lamp state.
class NotchPill extends StatelessWidget {
  const NotchPill({super.key, required this.link});

  final ReviewLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) {
        final content = _describe(link);
        final isOffline = link.status == LinkStatus.offline;
        return Semantics(
          label: content.semanticsLabel,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: isOffline ? AmbientColors.inkMuted : AmbientColors.notch,
              borderRadius: BorderRadius.circular(AmbientMetrics.radiusPill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusDot(color: content.orbColor, size: 8, glow: content.glow),
                const SizedBox(width: 8),
                Flexible(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: content.primary,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            height: 16 / 13,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        if (content.secondary != null)
                          TextSpan(
                            text: content.secondary,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              height: 16 / 13,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.55),
                            ),
                          ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PillContent {
  const _PillContent({
    required this.orbColor,
    required this.glow,
    required this.primary,
    this.secondary,
  });

  final Color orbColor;
  final bool glow;
  final String primary;
  final String? secondary;

  String get semanticsLabel => '$primary${secondary ?? ''}';
}

_PillContent _describe(ReviewLink link) {
  final mac = (link.macName != null && link.macName!.isNotEmpty)
      ? link.macName!
      : (link.state.mac.isNotEmpty ? link.state.mac : 'Mac');

  if (link.status == LinkStatus.offline) {
    final seen = link.lastSeen;
    final primary = seen != null
        ? '$mac offline · last seen ${formatClockTime(seen)}'
        : '$mac offline';
    return _PillContent(
      orbColor: Colors.white.withValues(alpha: 0.55),
      glow: false,
      primary: primary,
    );
  }

  if (link.status == LinkStatus.connecting) {
    return _PillContent(
      orbColor: AmbientColors.waiting,
      glow: true,
      primary: 'Connecting to $mac…',
    );
  }

  final asks = link.state.asks.length;
  final reviews = link.state.reviews.length;

  if (asks == 0 && reviews == 0) {
    return const _PillContent(
      orbColor: AmbientColors.done,
      glow: true,
      primary: 'Nothing needs you',
    );
  }

  if (asks > 0 && reviews > 0) {
    return _PillContent(
      orbColor: AmbientColors.waiting,
      glow: true,
      primary: '$asks need you',
      secondary: ' · $reviews to review',
    );
  }

  if (asks > 0) {
    return _PillContent(
      orbColor: AmbientColors.waiting,
      glow: true,
      primary: '$asks need you',
    );
  }

  return _PillContent(
    orbColor: AmbientColors.done,
    glow: true,
    primary: '$reviews to review',
  );
}
