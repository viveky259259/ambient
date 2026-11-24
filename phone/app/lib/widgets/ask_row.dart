// Plain queue row for secondary asks and questions.
import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../protocol/models.dart';
import 'agent_dot.dart';
import 'relative_time.dart';

/// Displays an additional [Ask] as a tappable row with a trailing chevron.
class AskRow extends StatelessWidget {
  const AskRow({super.key, required this.ask, this.onTap, this.clock});

  final Ask ask;
  final VoidCallback? onTap;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    final prefix = '${agentName(ask.agent)} · ${ask.project} · ${ask.machine}';
    return Semantics(
      button: true,
      label: '${ask.headline}, ${agentName(ask.agent)} in ${ask.project}',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AmbientMetrics.minTapTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: AmbientMetrics.rowVerticalPadding,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: AgentDot(agent: ask.agent),
                ),
                const SizedBox(width: AmbientMetrics.rowGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ask.headline, style: AmbientType.rowTitle()),
                      const SizedBox(height: 3),
                      if (ask.askedAt != null)
                        RelativeTime(
                          time: ask.askedAt,
                          prefix: '$prefix · ',
                          withAgo: false,
                          clock: clock,
                        )
                      else
                        Text(prefix, style: AmbientType.meta()),
                    ],
                  ),
                ),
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
            ),
          ),
        ),
      ),
    );
  }
}
