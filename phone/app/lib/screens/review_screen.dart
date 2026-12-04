// 02 Review: verdict, summary, file changes, Send back sheet and actions.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';
import '../widgets/agent_dot.dart';
import '../widgets/diff_view.dart';
import '../widgets/notch_pill.dart';
import '../widgets/relative_time.dart';
import 'diff_screen.dart';

/// Returns the prefilled Send back note for [review].
String initialSendBackNote(Review review) {
  if (review.checks.state == CheckState.fail) {
    if (review.checks.failing.isNotEmpty) {
      return 'Fix the failing tests: ${review.checks.failing.join(', ')}';
    }
    return 'Fix the failing tests: ';
  }
  return '';
}

/// Full-screen phone review detail (artboard 02 Review).
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.link,
    required this.reviewId,
    this.initialReview,
  });

  final ReviewLink link;
  final String reviewId;
  final Review? initialReview;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  ValueListenable<Outcome>? _markingOutcome;

  @override
  void dispose() {
    _markingOutcome?.removeListener(_onMarkSettled);
    super.dispose();
  }

  Review? _currentReview() {
    for (final review in widget.link.state.reviews) {
      if (review.id == widget.reviewId) {
        return review;
      }
    }
    return widget.initialReview;
  }

  void _markReviewed(Review review) {
    if (_markingOutcome != null) return;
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
    setState(() {});
    if (outcome.ok == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(outcome.message ?? 'Could not mark review done.'),
        ),
      );
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _openFileDiff(Review review, FileChange file) {
    final parsed = parseUnifiedDiff(review.diff);
    final matchIndex = parsed.indexWhere((f) => f.path == file.path);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DiffScreen(
          link: widget.link,
          review: review,
          initialFileIndex: matchIndex >= 0 ? matchIndex : 0,
        ),
      ),
    );
  }

  Future<void> _openSendBack(Review review) async {
    final sent = await showSendBackSheet(
      context: context,
      link: widget.link,
      review: review,
    );
    if (sent && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  void _openOnMac(Review review) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Open Ambient on ${review.machine} to view this turn.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AmbientColors.ground,
        body: SafeArea(
          child: ListenableBuilder(
            listenable: widget.link,
            builder: (context, _) {
              final review = _currentReview();
              if (review == null) {
                return Center(
                  child: Text(
                    'Review no longer available.',
                    style: AmbientType.meta(),
                  ),
                );
              }
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(
                        AmbientMetrics.phonePadding,
                        12,
                        AmbientMetrics.phonePadding,
                        28,
                      ),
                      children: [
                        Center(child: NotchPill(link: widget.link)),
                        const SizedBox(height: 12),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Semantics(
                            button: true,
                            label: 'Back to Queue',
                            child: InkWell(
                              onTap: () => Navigator.of(context).maybePop(),
                              borderRadius: BorderRadius.circular(8),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minHeight: AmbientMetrics.minTapTarget,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: 1,
                                  child: Text(
                                    '‹ Queue',
                                    style: AmbientType.meta(
                                      color: AmbientColors.inkMuted,
                                    ).copyWith(fontSize: 15),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        ReviewMetaLine(review: review),
                        const SizedBox(height: 8),
                        Text(review.title, style: AmbientType.screenTitle()),
                        if (shouldShowVerdict(review)) ...[
                          const SizedBox(height: 18),
                          ReviewVerdictBox(review: review),
                        ],
                        const SizedBox(height: 22),
                        ReviewSummary(review: review, twoColumns: false),
                        const SizedBox(height: AmbientMetrics.sectionTopGap),
                        ReviewFilesSection(
                          review: review,
                          onTapFile: (file) => _openFileDiff(review, file),
                        ),
                      ],
                    ),
                  ),
                  ReviewActionBar(
                    review: review,
                    markingReviewed: _markingOutcome != null,
                    onSendBack: () => _openSendBack(review),
                    onOpenOnMac: () => _openOnMac(review),
                    onMarkReviewed: () => _markReviewed(review),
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

/// Whether the review requires a verdict warning box.
bool shouldShowVerdict(Review review) {
  return review.checks.state == CheckState.fail || review.risks.isNotEmpty;
}

/// Meta line with agent dot, agent name, project, machine and relative time.
class ReviewMetaLine extends StatelessWidget {
  const ReviewMetaLine({super.key, required this.review});

  final Review review;

  @override
  Widget build(BuildContext context) {
    final prefix =
        '${agentName(review.agent)} · ${review.project} · ${review.machine}';
    return Row(
      children: [
        AgentDot(agent: review.agent),
        const SizedBox(width: 8),
        Expanded(
          child: review.finishedAt != null
              ? RelativeTime(
                  time: review.finishedAt,
                  prefix: '$prefix · ',
                  withAgo: true,
                )
              : Text(prefix, style: AmbientType.meta()),
        ),
      ],
    );
  }
}

/// Verdict warning box rendered only when checks fail or risks are flagged.
class ReviewVerdictBox extends StatelessWidget {
  const ReviewVerdictBox({super.key, required this.review});

  final Review review;

  @override
  Widget build(BuildContext context) {
    final checksFailed = review.checks.state == CheckState.fail;
    final headline = checksFailed
        ? 'Says done. ${review.checks.failed} of ${review.checks.total} tests fail.'
        : 'Says done. Flagged risks: ${review.risks.join(' · ')}.';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AmbientColors.failChipBg,
        borderRadius: BorderRadius.circular(AmbientMetrics.radiusCard),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headline,
            style: GoogleFonts.inter(
              fontSize: 15,
              height: 21 / 15,
              fontWeight: FontWeight.w600,
              color: AmbientColors.verdictText,
            ),
          ),
          if (checksFailed && review.risks.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Risks: ${review.risks.join(' · ')}',
              style: GoogleFonts.inter(
                fontSize: 13,
                height: 18 / 13,
                fontWeight: FontWeight.w500,
                color: AmbientColors.verdictText,
              ),
            ),
          ],
          if (review.checks.failing.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final name in review.checks.failing)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  name,
                  style: AmbientType.mono(
                    size: 12.5,
                    height: 18 / 12.5,
                    color: AmbientColors.verdictText,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// "You asked" / "It did" summary block (stacked on phone, two columns on web).
class ReviewSummary extends StatelessWidget {
  const ReviewSummary({
    super.key,
    required this.review,
    required this.twoColumns,
  });

  final Review review;
  final bool twoColumns;

  @override
  Widget build(BuildContext context) {
    final hasAsked = review.asked != null && review.asked!.isNotEmpty;
    final hasDid = review.did != null && review.did!.isNotEmpty;

    if (!hasAsked && !hasDid) {
      return Text('Writing summary…', style: AmbientType.meta());
    }

    final askedBlock = hasAsked
        ? _SummaryColumn(label: 'YOU ASKED', text: review.asked!)
        : null;
    final didBlock = hasDid
        ? _SummaryColumn(label: 'IT DID', text: review.did!)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (twoColumns && askedBlock != null && didBlock != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: askedBlock),
              const SizedBox(width: 28),
              Expanded(child: didBlock),
            ],
          )
        else ...[
          ?askedBlock,
          if (askedBlock != null && didBlock != null)
            const SizedBox(height: 18),
          ?didBlock,
        ],
        if (review.summarizer != null && review.summarizer!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Summary by ${review.summarizer!}',
            style: GoogleFonts.inter(
              fontSize: 12,
              height: 16 / 12,
              color: AmbientColors.inkMuted,
            ),
          ),
        ],
      ],
    );
  }
}

class _SummaryColumn extends StatelessWidget {
  const _SummaryColumn({required this.label, required this.text});

  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AmbientType.subLabel()),
        const SizedBox(height: 6),
        Text(text, style: AmbientType.body()),
      ],
    );
  }
}

/// "N files" header with totals and file rows with fixed 44 px / 36 px columns.
class ReviewFilesSection extends StatelessWidget {
  const ReviewFilesSection({super.key, required this.review, this.onTapFile});

  final Review review;
  final ValueChanged<FileChange>? onTapFile;

  @override
  Widget build(BuildContext context) {
    final count = review.files.length;
    final header = count == 1 ? '1 FILE' : '$count FILES';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                header,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AmbientType.sectionLabel(),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '+${review.added}',
              style: AmbientType.mono(
                size: 12.5,
                fontWeight: FontWeight.w600,
                color: AmbientColors.done,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '−${review.removed}',
              style: AmbientType.mono(
                size: 12.5,
                fontWeight: FontWeight.w600,
                color: AmbientColors.error,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Divider(height: 1),
        for (var i = 0; i < review.files.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          _FileChangeRow(
            file: review.files[i],
            onTap: onTapFile != null ? () => onTapFile!(review.files[i]) : null,
          ),
        ],
      ],
    );
  }
}

class _FileChangeRow extends StatelessWidget {
  const _FileChangeRow({required this.file, this.onTap});

  final FileChange file;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      label: 'View diff for ${file.path}',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AmbientMetrics.minTapTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    file.path,
                    overflow: TextOverflow.ellipsis,
                    style: AmbientType.mono(size: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: AmbientMetrics.fileAddedColumnWidth,
                  child: Text(
                    '+${file.added}',
                    textAlign: TextAlign.right,
                    style: AmbientType.mono(
                      size: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AmbientColors.done,
                    ),
                  ),
                ),
                SizedBox(
                  width: AmbientMetrics.fileRemovedColumnWidth,
                  child: Text(
                    '−${file.removed}',
                    textAlign: TextAlign.right,
                    style: AmbientType.mono(
                      size: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AmbientColors.error,
                    ),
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

/// Bottom action bar on phone: Send back (when supported), Open on Mac, Mark reviewed.
class ReviewActionBar extends StatelessWidget {
  const ReviewActionBar({
    super.key,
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
    return Container(
      decoration: const BoxDecoration(
        color: AmbientColors.ground,
        border: Border(top: BorderSide(color: AmbientColors.rule)),
      ),
      padding: const EdgeInsets.fromLTRB(
        AmbientMetrics.phonePadding,
        14,
        AmbientMetrics.phonePadding,
        16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (review.canSendBack) ...[
            Semantics(
              button: true,
              label: 'Send back to ${agentName(review.agent)}',
              child: SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: markingReviewed ? null : onSendBack,
                  style: FilledButton.styleFrom(
                    backgroundColor: AmbientColors.ink,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AmbientMetrics.radiusButton,
                      ),
                    ),
                  ),
                  child: Text(
                    'Send back',
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Send back resumes this ${agentName(review.agent)} session on ${review.machine} with your note.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12,
                height: 17 / 12,
                color: AmbientColors.inkMuted,
              ),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label: 'Open on Mac',
                  child: SizedBox(
                    height: 46,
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
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Semantics(
                  button: true,
                  label: 'Mark reviewed',
                  child: SizedBox(
                    height: 46,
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
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens the Send back modal sheet and returns true if the note was sent.
Future<bool> showSendBackSheet({
  required BuildContext context,
  required ReviewLink link,
  required Review review,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: AmbientColors.ground,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _SendBackSheet(link: link, review: review),
  );
  return result == true;
}

class _SendBackSheet extends StatefulWidget {
  const _SendBackSheet({required this.link, required this.review});

  final ReviewLink link;
  final Review review;

  @override
  State<_SendBackSheet> createState() => _SendBackSheetState();
}

class _SendBackSheetState extends State<_SendBackSheet> {
  late final TextEditingController _controller;
  ValueListenable<Outcome>? _pending;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: initialSendBackNote(widget.review),
    );
    _controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _pending?.removeListener(_onOutcomeChanged);
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    setState(() {});
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty || _pending != null) return;
    final outcome = widget.link.sendBack(widget.review, text);
    setState(() {
      _pending = outcome;
      _error = null;
    });
    if (!outcome.value.isPending) {
      _handleOutcome(outcome.value);
      return;
    }
    outcome.addListener(_onOutcomeChanged);
  }

  void _onOutcomeChanged() {
    final outcome = _pending?.value;
    if (outcome == null || outcome.isPending) return;
    _handleOutcome(outcome);
  }

  void _handleOutcome(Outcome outcome) {
    _pending?.removeListener(_onOutcomeChanged);
    _pending = null;
    if (!mounted) return;
    if (outcome.ok == false) {
      setState(() {
        _error = outcome.message ?? 'Could not send back to Mac.';
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final canSend = _controller.text.trim().isNotEmpty && _pending == null;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AmbientMetrics.phonePadding,
          20,
          AmbientMetrics.phonePadding,
          20 + bottomInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Send back', style: AmbientType.promptHeadline()),
            const SizedBox(height: 6),
            Text(
              'Resumes ${agentName(widget.review.agent)} on ${widget.review.machine}.',
              style: AmbientType.meta(),
            ),
            const SizedBox(height: 14),
            Semantics(
              textField: true,
              label: 'Note for ${agentName(widget.review.agent)}',
              child: TextField(
                controller: _controller,
                enabled: _pending == null,
                autofocus: true,
                maxLines: 5,
                minLines: 3,
                maxLength: 2000,
                style: AmbientType.body(),
                decoration: InputDecoration(
                  hintText: 'Tell the agent what to fix…',
                  hintStyle: AmbientType.body(color: AmbientColors.inkMuted),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(
                      AmbientMetrics.radiusButton,
                    ),
                    borderSide: const BorderSide(color: AmbientColors.rule),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(
                      AmbientMetrics.radiusButton,
                    ),
                    borderSide: const BorderSide(color: AmbientColors.rule),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(
                      AmbientMetrics.radiusButton,
                    ),
                    borderSide: const BorderSide(color: AmbientColors.ink),
                  ),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: AmbientType.meta(color: AmbientColors.error),
              ),
            ],
            const SizedBox(height: 12),
            Semantics(
              button: true,
              label: 'Send note',
              child: SizedBox(
                height: 50,
                child: FilledButton(
                  onPressed: canSend ? _send : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: AmbientColors.ink,
                    disabledBackgroundColor: AmbientColors.rule,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AmbientMetrics.radiusButton,
                      ),
                    ),
                  ),
                  child: _pending != null
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Colors.white,
                            ),
                          ),
                        )
                      : Text(
                          'Send',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: canSend
                                ? Colors.white
                                : AmbientColors.inkMuted,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
