// One agent chat on the Mac, in the queue's Chats section.
import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../protocol/models.dart';
import 'agent_dot.dart';

/// Names of the moods as a chat's state reads.
const moodWords = {
  Mood.idle: 'Idle',
  Mood.working: 'Working',
  Mood.waiting: 'Waiting for you',
  Mood.done: 'Done',
  Mood.error: 'Error',
};

/// A chat: its agent, title and state. Tapping opens it; the bubble marks chats the Mac can type a message into.
class ChatRow extends StatelessWidget {
  const ChatRow({
    super.key,
    required this.session,
    required this.horizontalPadding,
    this.selected = false,
    this.onTap,
  });

  final AgentSession session;
  final double horizontalPadding;

  /// Open in the web layout's right pane: wash with a 3 px ink bar, as a selected review is.
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final title = session.title.isNotEmpty ? session.title : session.project;
    final where = [
      agentName(session.agent),
      if (session.project.isNotEmpty && session.title.isNotEmpty)
        session.project,
      moodWords[session.state] ?? '',
    ].where((part) => part.isNotEmpty).join(' · ');
    final canMessage = session.canMessage;

    return Semantics(
      button: true,
      selected: selected,
      label: 'Open $title',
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
                  child: StatusDot(color: moodColor(session.state)),
                ),
                const SizedBox(width: AmbientMetrics.rowGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AmbientType.rowTitle(),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        where,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AmbientType.meta(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    canMessage
                        ? Icons.chat_bubble_outline
                        : Icons.desktop_mac_outlined,
                    size: 18,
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
