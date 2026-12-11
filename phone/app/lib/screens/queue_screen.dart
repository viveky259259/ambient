// 01 Queue: asks needing attention and finished turns ready to review.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';
import '../widgets/agent_dot.dart';
import '../widgets/ask_row.dart';
import '../widgets/chat_row.dart';
import '../widgets/notch_pill.dart';
import '../widgets/prompt_card.dart';
import '../widgets/review_row.dart';
import 'chat_screen.dart';
import 'review_screen.dart';

/// Full-screen phone queue (artboard 01 Queue).
class QueueScreen extends StatelessWidget {
  const QueueScreen({super.key, required this.link, this.onSelectReview});

  final ReviewLink link;
  final ValueChanged<Review>? onSelectReview;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AmbientColors.ground,
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: () async {
              link.refresh();
            },
            child: QueueContent(
              link: link,
              embedded: false,
              onSelectReview: (review) {
                if (onSelectReview != null) {
                  onSelectReview!(review);
                  return;
                }
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => ReviewScreen(
                      link: link,
                      reviewId: review.id,
                      initialReview: review,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Scrollable queue list shared between [QueueScreen] and the web left pane.
class QueueContent extends StatelessWidget {
  const QueueContent({
    super.key,
    required this.link,
    required this.onSelectReview,
    this.embedded = false,
    this.selectedReviewId,
    this.externalPromptBusy = false,
    this.onOpenChat,
    this.selectedChatId,
  });

  final ReviewLink link;
  final ValueChanged<Review> onSelectReview;
  final bool embedded;
  final String? selectedReviewId;
  final bool externalPromptBusy;

  /// Opens a chat in place (the web's right pane). Null pushes the chat as a page of its own.
  final ValueChanged<AgentSession>? onOpenChat;

  /// The chat open in the web's right pane, shown selected.
  final String? selectedChatId;

  void _openAskSheet(BuildContext context, Ask ask) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AmbientColors.ground,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AmbientMetrics.phonePadding),
            child: PromptCard(
              ask: ask,
              link: link,
              onSettled: () => Navigator.of(sheetContext).maybePop(),
            ),
          ),
        );
      },
    );
  }

  /// Opens the chat as it is on the Mac, with a box at the bottom to message it.
  void _openChat(BuildContext context, AgentSession session) {
    final open = onOpenChat;
    if (open != null) {
      open(session);
    } else {
      showChat(context, link, session);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) {
        final state = link.state;
        final asks = state.asks;
        final reviews = state.reviews;
        final chats = state.sessions;
        final macs = machineNames(state, fallbackMac: link.macName);
        final horizontal = embedded ? 20.0 : AmbientMetrics.phonePadding;

        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: embedded ? 18 : 12, bottom: 32),
          children: [
            if (!embedded) ...[
              Center(child: NotchPill(link: link)),
              const SizedBox(height: 22),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: horizontal),
                child: Text('Your agents', style: AmbientType.queueTitle()),
              ),
              if (macs.isNotEmpty) ...[
                const SizedBox(height: 4),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  child: Text(macs.join(' · '), style: AmbientType.meta()),
                ),
              ],
            ],
            if (asks.isEmpty && reviews.isEmpty) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 40, horizontal, 24),
                child: Text(
                  'Nothing needs you.',
                  style: AmbientType.body(color: AmbientColors.inkMuted),
                ),
              ),
              if (chats.isNotEmpty)
                _ChatsSection(
                  chats: chats,
                  horizontal: horizontal,
                  selectedId: selectedChatId,
                  onOpen: (session) => _openChat(context, session),
                ),
            ] else ...[
              if (asks.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontal,
                    embedded ? 4 : AmbientMetrics.sectionTopGap,
                    horizontal,
                    12,
                  ),
                  child: const _SectionHeader(
                    dotColor: AmbientColors.waiting,
                    label: 'NEEDS YOU',
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: horizontal),
                  child: PromptCard(
                    ask: asks.first,
                    link: link,
                    externalBusy: externalPromptBusy,
                  ),
                ),
                if (asks.length > 1)
                  Padding(
                    padding: EdgeInsets.fromLTRB(horizontal, 8, horizontal, 0),
                    child: Column(
                      children: [
                        for (var i = 1; i < asks.length; i++) ...[
                          if (i > 1) const Divider(height: 1),
                          AskRow(
                            ask: asks[i],
                            onTap: () => _openAskSheet(context, asks[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
              if (chats.isNotEmpty)
                _ChatsSection(
                  chats: chats,
                  horizontal: horizontal,
                  selectedId: selectedChatId,
                  onOpen: (session) => _openChat(context, session),
                ),
              if (reviews.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    horizontal,
                    AmbientMetrics.sectionTopGap,
                    horizontal,
                    8,
                  ),
                  child: const _SectionHeader(
                    dotColor: AmbientColors.done,
                    label: 'READY TO REVIEW',
                    trailing: 'Oldest first',
                  ),
                ),
                for (var i = 0; i < reviews.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: horizontal),
                      child: const Divider(height: 1),
                    ),
                  ReviewRow(
                    review: reviews[i],
                    selected: embedded && reviews[i].id == selectedReviewId,
                    showChevron: !embedded,
                    horizontalPadding: horizontal,
                    onTap: () => onSelectReview(reviews[i]),
                  ),
                ],
              ],
            ],
          ],
        );
      },
    );
  }
}

/// The Mac's chats, most recently active first: a few, and the rest on request.
class _ChatsSection extends StatefulWidget {
  const _ChatsSection({
    required this.chats,
    required this.horizontal,
    required this.onOpen,
    this.selectedId,
  });

  final List<AgentSession> chats;
  final double horizontal;
  final String? selectedId;
  final ValueChanged<AgentSession> onOpen;

  @override
  State<_ChatsSection> createState() => _ChatsSectionState();
}

class _ChatsSectionState extends State<_ChatsSection> {
  static const _shown = 5;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final chats = [...widget.chats]
      ..sort((a, b) => (b.since ?? epoch).compareTo(a.since ?? epoch));
    final visible = _all ? chats : chats.take(_shown).toList();
    final horizontal = widget.horizontal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            horizontal,
            AmbientMetrics.sectionTopGap,
            horizontal,
            8,
          ),
          child: const _SectionHeader(
            dotColor: AmbientColors.inkMuted,
            label: 'CHATS',
            trailing: 'Tap to open',
          ),
        ),
        for (var i = 0; i < visible.length; i++) ...[
          if (i > 0)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontal),
              child: const Divider(height: 1),
            ),
          ChatRow(
            session: visible[i],
            horizontalPadding: horizontal,
            selected: visible[i].id == widget.selectedId,
            onTap: () => widget.onOpen(visible[i]),
          ),
        ],
        if (chats.length > _shown)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: horizontal - 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _all = !_all),
                child: Text(
                  _all ? 'Show fewer' : 'Show all ${chats.length} chats',
                  style: AmbientType.meta(color: AmbientColors.ink),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.dotColor,
    required this.label,
    this.trailing,
  });

  final Color dotColor;
  final String label;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        StatusDot(color: dotColor, size: 8),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AmbientType.sectionLabel(),
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Text(
            trailing!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AmbientType.meta(),
          ),
        ],
      ],
    );
  }
}
