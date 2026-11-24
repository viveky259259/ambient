// Prompt card for the oldest pending permission ask.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';
import 'agent_dot.dart';
import 'relative_time.dart';

/// Highlighted amber card for answering an [Ask] with Deny or Allow once.
class PromptCard extends StatefulWidget {
  const PromptCard({
    super.key,
    required this.ask,
    required this.link,
    this.externalBusy = false,
    this.onSettled,
    this.clock,
  });

  final Ask ask;
  final ReviewLink link;
  final bool externalBusy;
  final VoidCallback? onSettled;
  final DateTime Function()? clock;

  @override
  State<PromptCard> createState() => _PromptCardState();
}

class _PromptCardState extends State<PromptCard> {
  ValueListenable<Outcome>? _pending;
  bool? _pendingAllow;
  Timer? _deadlineTimer;

  @override
  void initState() {
    super.initState();
    _syncDeadlineTimer();
  }

  @override
  void didUpdateWidget(covariant PromptCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ask.id != widget.ask.id) {
      _detachOutcome();
    }
    if (oldWidget.ask.deadline != widget.ask.deadline) {
      _syncDeadlineTimer();
    }
  }

  @override
  void dispose() {
    _deadlineTimer?.cancel();
    _detachOutcome();
    super.dispose();
  }

  void _syncDeadlineTimer() {
    _deadlineTimer?.cancel();
    _deadlineTimer = null;
    if (widget.ask.deadline != null) {
      _deadlineTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) {
          setState(() {});
        }
      });
    }
  }

  void _detachOutcome() {
    _pending?.removeListener(_onOutcomeChanged);
    _pending = null;
    _pendingAllow = null;
  }

  void _submit({required bool allow}) {
    if (_pending != null || widget.externalBusy) {
      return;
    }
    final outcome = widget.link.answer(widget.ask, allow: allow);
    setState(() {
      _pending = outcome;
      _pendingAllow = allow;
    });
    if (!outcome.value.isPending) {
      _handleOutcome(outcome.value);
      return;
    }
    outcome.addListener(_onOutcomeChanged);
  }

  void _onOutcomeChanged() {
    final outcome = _pending?.value;
    if (outcome == null || outcome.isPending) {
      return;
    }
    _handleOutcome(outcome);
  }

  void _handleOutcome(Outcome outcome) {
    _detachOutcome();
    if (!mounted) {
      return;
    }
    setState(() {});
    if (outcome.ok == false) {
      final message =
          outcome.message ?? 'This prompt already went back to the agent.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } else {
      widget.onSettled?.call();
    }
  }

  double? _deadlineFraction() {
    final deadline = widget.ask.deadline;
    if (deadline == null) {
      return null;
    }
    final now = widget.clock?.call() ?? DateTime.now();
    final askedAt = widget.ask.askedAt;
    final totalMs = askedAt != null
        ? deadline.difference(askedAt).inMilliseconds
        : const Duration(minutes: 5).inMilliseconds;
    final effectiveTotal = totalMs > 0
        ? totalMs
        : const Duration(minutes: 1).inMilliseconds;
    final remainingMs = deadline.difference(now).inMilliseconds;
    return (remainingMs / effectiveTotal).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final ask = widget.ask;
    final busy = _pending != null || widget.externalBusy;
    final progress = _deadlineFraction();
    final hint = ask.hint;

    return Container(
      decoration: BoxDecoration(
        color: AmbientColors.promptBg,
        borderRadius: BorderRadius.circular(AmbientMetrics.radiusCard),
        border: Border.all(color: AmbientColors.promptBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (progress != null)
            SizedBox(
              height: 3,
              child: ColoredBox(
                color: AmbientColors.promptBorder.withValues(alpha: 0.45),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: progress,
                  child: const ColoredBox(color: AmbientColors.waiting),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PromptHeader(ask: ask, clock: widget.clock),
                const SizedBox(height: 10),
                Text(ask.headline, style: AmbientType.promptHeadline()),
                if (hint != null && hint.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AmbientColors.ground,
                      borderRadius: BorderRadius.circular(
                        AmbientMetrics.radiusCommand,
                      ),
                      border: Border.all(
                        color: AmbientColors.promptCommandBorder,
                      ),
                    ),
                    child: Text(
                      hint,
                      style: AmbientType.mono(size: 13, height: 19 / 13),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      flex: 10,
                      child: _PromptActionButton(
                        label: 'Deny',
                        semanticsLabel: 'Deny ${ask.headline}',
                        filled: false,
                        disabled: busy,
                        loading: _pending != null && _pendingAllow == false,
                        onPressed: () => _submit(allow: false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 14,
                      child: _PromptActionButton(
                        label: 'Allow once',
                        semanticsLabel: 'Allow once ${ask.headline}',
                        filled: true,
                        disabled: busy,
                        loading: _pending != null && _pendingAllow == true,
                        onPressed: () => _submit(allow: true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PromptHeader extends StatelessWidget {
  const _PromptHeader({required this.ask, this.clock});

  final Ask ask;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        AgentDot(agent: ask.agent),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '${agentName(ask.agent)} · ${ask.project}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AmbientType.meta(color: AmbientColors.inkMuted),
          ),
        ),
        const SizedBox(width: 8),
        if (ask.askedAt != null)
          RelativeTime(
            time: ask.askedAt,
            prefix: '${ask.machine} · ',
            withAgo: false,
            clock: clock,
          )
        else
          Text(ask.machine, style: AmbientType.meta()),
      ],
    );
  }
}

class _PromptActionButton extends StatelessWidget {
  const _PromptActionButton({
    required this.label,
    required this.semanticsLabel,
    required this.filled,
    required this.disabled,
    required this.loading,
    required this.onPressed,
  });

  final String label;
  final String semanticsLabel;
  final bool filled;
  final bool disabled;
  final bool loading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : AmbientColors.ink;
    final child = loading
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(fg),
            ),
          )
        : Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 15,
              height: 20 / 15,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          );

    return Semantics(
      button: true,
      label: semanticsLabel,
      child: SizedBox(
        height: 48,
        child: filled
            ? FilledButton(
                onPressed: disabled ? null : onPressed,
                style: FilledButton.styleFrom(
                  backgroundColor: AmbientColors.ink,
                  disabledBackgroundColor: AmbientColors.ink.withValues(
                    alpha: 0.55,
                  ),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, AmbientMetrics.minTapTarget),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      AmbientMetrics.radiusButton,
                    ),
                  ),
                ),
                child: child,
              )
            : OutlinedButton(
                onPressed: disabled ? null : onPressed,
                style: OutlinedButton.styleFrom(
                  backgroundColor: AmbientColors.ground,
                  foregroundColor: AmbientColors.ink,
                  minimumSize: const Size(0, AmbientMetrics.minTapTarget),
                  side: const BorderSide(color: AmbientColors.promptDenyBorder),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      AmbientMetrics.radiusButton,
                    ),
                  ),
                ),
                child: child,
              ),
      ),
    );
  }
}
