// Queue row for a finished turn waiting to be reviewed.
import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../protocol/models.dart';
import 'agent_dot.dart';
import 'check_chip.dart';
import 'relative_time.dart';

/// Displays a [Review] with agent dot, title, meta, diff counts and one chip.
class ReviewRow extends StatelessWidget {
  const ReviewRow({
    super.key,
    required this.review,
    required this.onTap,
    this.selected = false,
    this.showChevron = true,
    this.horizontalPadding = 0,
    this.clock,
  });

  final Review review;
  final VoidCallback onTap;
  final bool selected;
  final bool showChevron;
  final double horizontalPadding;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    final fileCount = review.files.length;
    final filesLabel = fileCount == 1 ? '1 file' : '$fileCount files';
    final metaPrefix =
        '${agentName(review.agent)} · ${review.project} · $filesLabel';

    return Semantics(
      button: true,
      selected: selected,
      label:
          'Review ${review.title}, ${agentName(review.agent)} in ${review.project}',
      child: Material(
        color: selected ? AmbientColors.wash : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: selected
                ? const BoxDecoration(
                    border: Border(
                      left: BorderSide(color: AmbientColors.ink, width: 3),
                    ),
                  )
                : null,
            constraints: const BoxConstraints(
              minHeight: AmbientMetrics.minTapTarget,
            ),
            padding: EdgeInsets.fromLTRB(
              selected
                  ? (horizontalPadding - 3).clamp(0, double.infinity)
                  : horizontalPadding,
              AmbientMetrics.rowVerticalPadding,
              horizontalPadding,
              AmbientMetrics.rowVerticalPadding,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: AgentDot(agent: review.agent),
                ),
                const SizedBox(width: AmbientMetrics.rowGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(review.title, style: AmbientType.rowTitle()),
                      const SizedBox(height: 3),
                      if (review.finishedAt != null)
                        RelativeTime(
                          time: review.finishedAt,
                          prefix: '$metaPrefix · ',
                          withAgo: true,
                          clock: clock,
                        )
                      else
                        Text(metaPrefix, style: AmbientType.meta()),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '+${review.added}',
                            style: AmbientType.mono(
                              size: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AmbientColors.done,
                            ),
                          ),
                          Text(
                            '−${review.removed}',
                            style: AmbientType.mono(
                              size: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AmbientColors.error,
                            ),
                          ),
                          CheckChip(checks: review.checks, risks: review.risks),
                        ],
                      ),
                    ],
                  ),
                ),
                if (showChevron) ...[
                  const SizedBox(width: 8),
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: AmbientColors.inkMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
