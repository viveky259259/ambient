// 05 Chat: a chat as a flight recorder. Turns read top to bottom, tool calls fold into quiet runs, code is set apart.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';
import '../protocol/chat_turns.dart';
import '../protocol/models.dart';
import 'agent_dot.dart';
import 'relative_time.dart';

/// The chat's turns, newest at the bottom, where the list starts, so it stays in view as messages arrive.
class ChatTranscript extends StatelessWidget {
  const ChatTranscript({
    super.key,
    required this.lines,
    required this.agent,
    this.controller,
    this.showAllTools = false,
  });

  final List<ChatLine> lines;

  /// Every run of tool calls unfolded. Each run can still be folded on its own until this changes.
  final bool showAllTools;

  /// The agent's id, for its name and dot.
  final String agent;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final turns = groupChatLines(lines);
    return ListView.builder(
      controller: controller,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      itemCount: turns.length,
      itemBuilder: (context, index) {
        final turn = turns[turns.length - 1 - index];
        return Padding(
          padding: EdgeInsets.only(top: index == turns.length - 1 ? 0 : 18),
          child: switch (turn) {
            SpeechTurn() => SpeechTurnView(turn: turn, agent: agent),
            ToolRun() => ToolRunView(run: turn, open: showAllTools),
          },
        );
      },
    );
  }
}

/// One speaker's turn: a label with the time, then their messages. Yours sit on wash behind an ink bar.
class SpeechTurnView extends StatelessWidget {
  const SpeechTurnView({super.key, required this.turn, required this.agent});

  final SpeechTurn turn;
  final String agent;

  bool get _mine => turn.role == ChatRole.user;

  @override
  Widget build(BuildContext context) {
    final at = turn.at;
    final speaker = _mine ? 'You' : agentName(agent);
    final header = Row(
      children: [
        if (!_mine) ...[AgentDot(agent: agent), const SizedBox(width: 8)],
        Text(
          speaker.toUpperCase(),
          style: AmbientType.subLabel(color: AmbientColors.ink),
        ),
        if (at != null) ...[
          const SizedBox(width: 8),
          Text(formatClockTime(at), style: AmbientType.meta()),
        ],
        const Spacer(),
        if (!_mine)
          _CopyButton(
            text: turn.messages.join('\n\n'),
            tooltip: 'Copy message',
          ),
      ],
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < turn.messages.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          ChatProse(text: turn.messages[i]),
        ],
      ],
    );
    return Semantics(
      container: true,
      label: '$speaker said',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: header,
          ),
          const SizedBox(height: 2),
          if (_mine)
            Container(
              decoration: const BoxDecoration(
                color: AmbientColors.wash,
                border: Border(
                  left: BorderSide(color: AmbientColors.ink, width: 3),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(13, 10, 14, 10),
              child: body,
            )
          else
            Padding(padding: const EdgeInsets.only(left: 16), child: body),
        ],
      ),
    );
  }
}

/// A message's text, with fenced code as [CodeSlab]s and `inline code` in mono. Selectable, never parsed further.
class ChatProse extends StatelessWidget {
  const ChatProse({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final blocks = parseProse(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < blocks.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          switch (blocks[i]) {
            ProseText(:final text) => SelectableText.rich(
              TextSpan(
                style: AmbientType.chatBody(),
                children: [
                  for (final part in splitInlineCode(text))
                    part.code
                        ? TextSpan(
                            text: part.text,
                            style: AmbientType.mono(
                              size: 13.5,
                              height: 22 / 13.5,
                            ).copyWith(backgroundColor: AmbientColors.wash),
                          )
                        : TextSpan(text: part.text),
                ],
              ),
            ),
            ProseCode(:final code, :final language) => CodeSlab(
              code: code,
              language: language,
            ),
          },
        ],
      ],
    );
  }
}

/// Fenced code from a message: its language, a Copy button, and the code scrolling sideways rather than wrapping.
class CodeSlab extends StatelessWidget {
  const CodeSlab({super.key, required this.code, this.language = ''});

  final String code;
  final String language;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AmbientColors.wash,
        borderRadius: BorderRadius.circular(AmbientMetrics.radiusCommand),
        border: Border.all(color: AmbientColors.rule),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Row(
              children: [
                Text(
                  language.isEmpty ? 'code' : language,
                  style: AmbientType.mono(
                    size: 11,
                    color: AmbientColors.inkMuted,
                  ),
                ),
                const Spacer(),
                _CopyButton(text: code, tooltip: 'Copy code'),
              ],
            ),
          ),
          const Divider(height: 1),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: SelectableText(
              code,
              style: AmbientType.mono(height: 20 / 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tool calls in a row. Two or fewer show as lines; more fold behind a summary, with the latest call left in view
/// because it is what the agent is doing now.
class ToolRunView extends StatefulWidget {
  const ToolRunView({super.key, required this.run, this.open = false});

  final ToolRun run;

  /// Whether it starts unfolded; a change to it unfolds or folds the run again.
  final bool open;

  /// Runs this long or shorter are never folded.
  static const unfoldedLimit = 2;

  @override
  State<ToolRunView> createState() => _ToolRunViewState();
}

class _ToolRunViewState extends State<ToolRunView> {
  late bool _open = widget.open;

  @override
  void didUpdateWidget(covariant ToolRunView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open != widget.open) _open = widget.open;
  }

  @override
  Widget build(BuildContext context) {
    final calls = widget.run.calls;
    final folds = calls.length > ToolRunView.unfoldedLimit;
    final shown = !folds || _open ? calls : [calls.last];
    return Container(
      margin: const EdgeInsets.only(left: 16),
      padding: const EdgeInsets.only(left: 12),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: AmbientColors.rule, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (folds)
            Semantics(
              button: true,
              expanded: _open,
              child: InkWell(
                borderRadius: BorderRadius.circular(
                  AmbientMetrics.radiusCommand,
                ),
                onTap: () => setState(() => _open = !_open),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: AmbientMetrics.minTapTarget,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _open ? Icons.expand_more : Icons.chevron_right,
                        size: 16,
                        color: AmbientColors.inkMuted,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          widget.run.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AmbientType.mono(
                            size: 12,
                            fontWeight: FontWeight.w600,
                            color: AmbientColors.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: const Cubic(0.22, 1, 0.36, 1),
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final call in shown) ToolCallLine(call: call)],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Bash  npx playwright test checkout": the tool in ink, what it ran in muted mono.
class ToolCallLine extends StatelessWidget {
  const ToolCallLine({super.key, required this.call});

  final ToolCall call;

  @override
  Widget build(BuildContext context) {
    final style = AmbientType.mono(
      height: 20 / 12.5,
      color: AmbientColors.inkMuted,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text.rich(
        TextSpan(
          style: style,
          children: [
            TextSpan(
              text: call.tool,
              style: style.copyWith(
                color: AmbientColors.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (call.detail.isNotEmpty) TextSpan(text: '  ${call.detail}'),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Copies [text]; the icon turns to a check for a moment so the tap is felt.
class _CopyButton extends StatefulWidget {
  const _CopyButton({required this.text, required this.tooltip});

  final String text;
  final String tooltip;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  Timer? _reset;
  bool _copied = false;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: _copied ? 'Copied' : widget.tooltip,
      onPressed: _copy,
      iconSize: 16,
      constraints: const BoxConstraints.tightFor(
        width: AmbientMetrics.minTapTarget,
        height: AmbientMetrics.minTapTarget,
      ),
      color: _copied ? AmbientColors.done : AmbientColors.inkMuted,
      icon: Icon(_copied ? Icons.check : Icons.content_copy),
    );
  }
}
