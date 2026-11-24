// Single status chip for a review row: pass, fail, risks, or "Checking…".
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../app/theme.dart';
import '../protocol/models.dart';

/// Displays the single highest-signal status chip for a [Review].
class CheckChip extends StatelessWidget {
  const CheckChip({super.key, required this.checks, required this.risks});

  final Checks checks;
  final List<String> risks;

  @override
  Widget build(BuildContext context) {
    final spec = _chipSpec(checks, risks);
    if (spec == null) {
      return const SizedBox.shrink();
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: spec.background,
        borderRadius: BorderRadius.circular(AmbientMetrics.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // An icon, not a ✓ or ✕ character: the text fonts don't all have those glyphs.
          if (spec.icon != null) ...[
            Icon(spec.icon, size: 12, color: spec.foreground),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              spec.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 12,
                height: 16 / 12,
                fontWeight: FontWeight.w600,
                color: spec.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChipSpec {
  const _ChipSpec({
    required this.label,
    required this.background,
    required this.foreground,
    this.icon,
  });

  final String label;
  final IconData? icon;
  final Color background;
  final Color foreground;
}

_ChipSpec? _chipSpec(Checks checks, List<String> risks) {
  if (checks.state == CheckState.fail) {
    return _ChipSpec(
      label: '${checks.failed} of ${checks.total} fail',
      icon: Icons.close_rounded,
      background: AmbientColors.failChipBg,
      foreground: AmbientColors.failChipText,
    );
  }
  if (risks.isNotEmpty) {
    return _ChipSpec(
      label: risks.join(' · '),
      background: AmbientColors.riskChipBg,
      foreground: AmbientColors.riskChipText,
    );
  }
  if (checks.state == CheckState.running) {
    return const _ChipSpec(
      label: 'Checking…',
      background: AmbientColors.wash,
      foreground: AmbientColors.inkMuted,
    );
  }
  if (checks.state == CheckState.pass) {
    return _ChipSpec(
      label: '${checks.passed} tests',
      icon: Icons.check_rounded,
      background: AmbientColors.passChipBg,
      foreground: AmbientColors.passChipText,
    );
  }
  return null;
}
