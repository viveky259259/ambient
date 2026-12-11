// 04 Web: two-pane desktop/web layout (>= 900 px) with J/K/R/A/D keys.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';
import '../widgets/diff_view.dart';
import '../widgets/notch_pill.dart';
import 'chat_screen.dart';
import 'queue_screen.dart';
import 'review_screen.dart';

/// Two-pane web layout shown when the viewport is at least 900 px wide.
class WebLayout extends StatefulWidget {
  const WebLayout({super.key, required this.link});

  final ReviewLink link;

  @override
  State<WebLayout> createState() => _WebLayoutState();
}

class _WebLayoutState extends State<WebLayout> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'WebLayout');
  String? _selectedReviewId;
  int _lastSelectedIndex = 0;

  /// The chat open in the right pane in place of the selected review.
  AgentSession? _openChat;

  ValueListenable<Outcome>? _markingOutcome;
  ValueListenable<Outcome>? _answerOutcome;

  @override
  void initState() {
    super.initState();
    widget.link.addListener(_syncSelection);
    _syncSelection();
  }

  @override
  void didUpdateWidget(covariant WebLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.link != widget.link) {
      oldWidget.link.removeListener(_syncSelection);
      widget.link.addListener(_syncSelection);
      _syncSelection();
    }
  }

  @override
  void dispose() {
    widget.link.removeListener(_syncSelection);
    _markingOutcome?.removeListener(_onMarkSettled);
    _answerOutcome?.removeListener(_onAnswerSettled);
    _focusNode.dispose();
    super.dispose();
  }

  void _syncSelection() {
    final reviews = widget.link.state.reviews;
    if (reviews.isEmpty) {
      _selectedReviewId = null;
      _lastSelectedIndex = 0;
      return;
    }
    final idx = reviews.indexWhere((r) => r.id == _selectedReviewId);
    if (idx >= 0) {
      _lastSelectedIndex = idx;
      return;
    }
    final nextIdx = _lastSelectedIndex.clamp(0, reviews.length - 1);
    _selectedReviewId = reviews[nextIdx].id;
    _lastSelectedIndex = nextIdx;
  }

  Review? _selectedReview() {
    final reviews = widget.link.state.reviews;
    if (reviews.isEmpty) return null;
    for (var i = 0; i < reviews.length; i++) {
      if (reviews[i].id == _selectedReviewId) {
        return reviews[i];
      }
    }
    return reviews.first;
  }

  void _selectReview(Review review) {
    final reviews = widget.link.state.reviews;
    final idx = reviews.indexWhere((r) => r.id == review.id);
    setState(() {
      _openChat = null;
      _selectedReviewId = review.id;
      if (idx >= 0) _lastSelectedIndex = idx;
    });
  }

  void _showChat(AgentSession session) => setState(() => _openChat = session);

  void _closeChat() {
    if (_openChat == null) return;
    setState(() => _openChat = null);
    _focusNode.requestFocus();
  }

  /// The open chat as the Mac last described it, so its state and title stay current.
  AgentSession? _currentChat() {
    final open = _openChat;
    if (open == null) return null;
    for (final session in widget.link.state.sessions) {
      if (session.id == open.id) return session;
    }
    return open;
  }

  void _moveSelection(int delta) {
    final reviews = widget.link.state.reviews;
    if (reviews.isEmpty) return;
    if (_openChat != null) setState(() => _openChat = null);
    final current = reviews.indexWhere((r) => r.id == _selectedReviewId);
    final base = current < 0 ? 0 : current;
    final target = (base + delta).clamp(0, reviews.length - 1);
    if (target == current) return;
    setState(() {
      _selectedReviewId = reviews[target].id;
      _lastSelectedIndex = target;
    });
  }

  void _markSelectedReviewed() {
    final review = _selectedReview();
    if (review == null || _markingOutcome != null) return;
    final reviews = widget.link.state.reviews;
    final idx = reviews.indexWhere((r) => r.id == review.id);
    if (idx >= 0) {
      _lastSelectedIndex = idx;
    }
    final outcome = widget.link.markReviewed(review);
    setState(() {
      _markingOutcome = outcome;
    });
    if (!outcome.value.isPending) {
      _finishMarkReviewed(outcome.value);
      return;
    }
    outcome.addListener(_onMarkSettled);
  }

  void _onMarkSettled() {
    final outcome = _markingOutcome?.value;
    if (outcome == null || outcome.isPending) return;
    _finishMarkReviewed(outcome);
  }

  void _finishMarkReviewed(Outcome outcome) {
    _markingOutcome?.removeListener(_onMarkSettled);
    _markingOutcome = null;
    if (!mounted) return;
    setState(() {
      _syncSelection();
    });
    if (outcome.ok == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(outcome.message ?? 'Could not mark review done.'),
        ),
      );
    }
  }

  void _answerOldestAsk({required bool allow}) {
    final asks = widget.link.state.asks;
    if (asks.isEmpty || _answerOutcome != null) return;
    final outcome = widget.link.answer(asks.first, allow: allow);
    setState(() {
      _answerOutcome = outcome;
    });
    if (!outcome.value.isPending) {
      _finishAnswer(outcome.value);
      return;
    }
    outcome.addListener(_onAnswerSettled);
  }

  void _onAnswerSettled() {
    final outcome = _answerOutcome?.value;
    if (outcome == null || outcome.isPending) return;
    _finishAnswer(outcome);
  }

  void _finishAnswer(Outcome outcome) {
    _answerOutcome?.removeListener(_onAnswerSettled);
    _answerOutcome = null;
    if (!mounted) return;
    setState(() {});
    if (outcome.ok == false) {
      final msg =
          outcome.message ?? 'This prompt already went back to the agent.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _openSendBack(Review review) async {
    final sent = await showSendBackSheet(
      context: context,
      link: widget.link,
      review: review,
    );
    if (sent && mounted) {
      setState(() {
        _syncSelection();
      });
    }
  }

  void _openOnMac(Review review) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Open Ambient on ${review.machine} to view this turn.'),
      ),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    final primaryWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (primaryWidget is EditableText) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape && _openChat != null) {
      _closeChat();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyJ) {
      _moveSelection(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyK) {
      _moveSelection(-1);
      return KeyEventResult.handled;
    }
    // R would mark a review that isn't on screen while a chat is open.
    if (key == LogicalKeyboardKey.keyR && _openChat == null) {
      _markSelectedReviewed();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyA) {
      _answerOldestAsk(allow: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyD) {
      _answerOldestAsk(allow: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Scaffold(
          backgroundColor: AmbientColors.ground,
          body: ListenableBuilder(
            listenable: widget.link,
            builder: (context, _) {
              _syncSelection();
              final state = widget.link.state;
              final macs = machineNames(
                state,
                fallbackMac: widget.link.macName,
              );
              final selected = _selectedReview();
              final chat = _currentChat();

              return Column(
                children: [
                  _WebTopBar(link: widget.link, macNames: macs),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: AmbientMetrics.webQueueWidth,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              border: Border(
                                right: BorderSide(color: AmbientColors.rule),
                              ),
                            ),
                            child: QueueContent(
                              link: widget.link,
                              embedded: true,
                              selectedReviewId: chat == null
                                  ? selected?.id
                                  : null,
                              externalPromptBusy: _answerOutcome != null,
                              onSelectReview: _selectReview,
                              onOpenChat: _showChat,
                              selectedChatId: chat?.id,
                            ),
                          ),
                        ),
                        Expanded(
                          child: chat != null
                              ? ChatPane(
                                  key: ValueKey(chat.id),
                                  link: widget.link,
                                  session: chat,
                                  onClose: _closeChat,
                                )
                              : selected == null
                              ? Center(
                                  child: Text(
                                    'Nothing to review.',
                                    style: AmbientType.body(
                                      color: AmbientColors.inkMuted,
                                    ),
                                  ),
                                )
                              : _WebReviewPane(
                                  review: selected,
                                  markingReviewed: _markingOutcome != null,
                                  onSendBack: () => _openSendBack(selected),
                                  onOpenOnMac: () => _openOnMac(selected),
                                  onMarkReviewed: _markSelectedReviewed,
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _WebTopBar extends StatelessWidget {
  const _WebTopBar({required this.link, required this.macNames});

  final ReviewLink link;
  final List<String> macNames;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        color: AmbientColors.ground,
        border: Border(bottom: BorderSide(color: AmbientColors.rule)),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Row(
            children: [
              Text(
                'Ambient',
                style: GoogleFonts.inter(
                  fontSize: 18,
                  height: 22 / 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: AmbientColors.ink,
                ),
              ),
              const Spacer(),
              if (macNames.isNotEmpty)
                Text(
                  macNames.join(' · '),
                  style: AmbientType.meta(color: AmbientColors.inkMuted),
                ),
            ],
          ),
          NotchPill(link: link),
        ],
      ),
    );
  }
}

class _WebReviewPane extends StatelessWidget {
  const _WebReviewPane({
    required this.review,
    required this.markingReviewed,
    required this.onSendBack,
    required this.onOpenOnMac,
    required this.onMarkReviewed,
  });

  final Review review;
  final bool markingReviewed;
  final VoidCallback onSendBack;
  final VoidCallback onOpenOnMac;
  final VoidCallback onMarkReviewed;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 28),
      children: [
        ReviewMetaLine(review: review),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(review.title, style: AmbientType.screenTitle()),
            ),
            const SizedBox(width: 20),
            _WebHeaderActions(
              review: review,
              markingReviewed: markingReviewed,
              onSendBack: onSendBack,
              onOpenOnMac: onOpenOnMac,
              onMarkReviewed: onMarkReviewed,
            ),
          ],
        ),
        if (!review.canSendBack) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Text(cantSendBackNote(review), style: AmbientType.meta()),
          ),
        ],
        if (shouldShowVerdict(review)) ...[
          const SizedBox(height: 20),
          ReviewVerdictBox(review: review),
        ],
        const SizedBox(height: 24),
        ReviewSummary(review: review, twoColumns: true),
        const SizedBox(height: 24),
        ReviewFilesSection(review: review),
        const SizedBox(height: 24),
        Container(
          decoration: BoxDecoration(
            color: AmbientColors.ground,
            borderRadius: BorderRadius.circular(AmbientMetrics.radiusCard),
            border: Border.all(color: AmbientColors.rule),
          ),
          clipBehavior: Clip.antiAlias,
          child: DiffView(
            diff: review.diff,
            diffCut: review.diffCut,
            showFileHeaders: true,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Shortcuts: J / K navigate · R mark reviewed · A allow · D deny',
          style: AmbientType.meta(color: AmbientColors.inkMuted),
        ),
      ],
    );
  }
}

class _WebHeaderActions extends StatelessWidget {
  const _WebHeaderActions({
    required this.review,
    required this.markingReviewed,
    required this.onSendBack,
    required this.onOpenOnMac,
    required this.onMarkReviewed,
  });

  final Review review;
  final bool markingReviewed;
  final VoidCallback onSendBack;
  final VoidCallback onOpenOnMac;
  final VoidCallback onMarkReviewed;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        Semantics(
          button: true,
          label: 'Open on Mac',
          child: OutlinedButton(
            onPressed: onOpenOnMac,
            style: OutlinedButton.styleFrom(
              foregroundColor: AmbientColors.ink,
              side: const BorderSide(color: AmbientColors.rule),
              minimumSize: const Size(0, AmbientMetrics.minTapTarget),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  AmbientMetrics.radiusButton,
                ),
              ),
            ),
            child: Text(
              'Open on Mac',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AmbientColors.ink,
              ),
            ),
          ),
        ),
        Semantics(
          button: true,
          label: 'Mark reviewed',
          child: OutlinedButton(
            onPressed: markingReviewed ? null : onMarkReviewed,
            style: OutlinedButton.styleFrom(
              foregroundColor: AmbientColors.ink,
              side: const BorderSide(color: AmbientColors.rule),
              minimumSize: const Size(0, AmbientMetrics.minTapTarget),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  AmbientMetrics.radiusButton,
                ),
              ),
            ),
            child: markingReviewed
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AmbientColors.ink,
                      ),
                    ),
                  )
                : Text(
                    'Mark reviewed',
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AmbientColors.ink,
                    ),
                  ),
          ),
        ),
        if (review.canSendBack)
          Semantics(
            button: true,
            label: 'Send back to ${agentName(review.agent)}',
            child: FilledButton(
              onPressed: markingReviewed ? null : onSendBack,
              style: FilledButton.styleFrom(
                backgroundColor: AmbientColors.ink,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, AmbientMetrics.minTapTarget),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    AmbientMetrics.radiusButton,
                  ),
                ),
              ),
              child: Text(
                'Send back',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
