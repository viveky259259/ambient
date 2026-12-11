// 05 Chat: one chat's messages, read from the agent's transcript on the Mac, with a box at the bottom to message it.
// The phone shows it as a page; the web shows the same pane beside the queue.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';
import '../widgets/agent_dot.dart';
import '../widgets/chat_row.dart';
import '../widgets/chat_transcript.dart';
import '../widgets/relative_time.dart';
import 'window_screen.dart';

/// Opens [ChatScreen] for [session].
Future<void> showChat(
  BuildContext context,
  ReviewLink link,
  AgentSession session,
) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ChatScreen(link: link, session: session),
    ),
  );
}

/// A chat as a page of its own, on the phone.
class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    required this.link,
    required this.session,
    this.every = const Duration(seconds: 4),
  });

  final ReviewLink link;
  final AgentSession session;

  /// How often the messages are read again while the chat is open.
  final Duration every;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AmbientColors.ground,
      body: SafeArea(
        child: ChatPane(
          link: link,
          session: session,
          every: every,
          leading: const BackButton(color: AmbientColors.ink),
        ),
      ),
    );
  }
}

/// A chat: its header, its messages kept fresh by reading them again every [every], and the box to message it.
class ChatPane extends StatefulWidget {
  const ChatPane({
    super.key,
    required this.link,
    required this.session,
    this.every = const Duration(seconds: 4),
    this.leading,
    this.onClose,
  });

  final ReviewLink link;
  final AgentSession session;
  final Duration every;

  /// Shown before the title: the back button on the phone.
  final Widget? leading;

  /// Closes the pane on the web; Esc does the same. Null on the phone, where Back does.
  final VoidCallback? onClose;

  @override
  State<ChatPane> createState() => _ChatPaneState();
}

class _ChatPaneState extends State<ChatPane> {
  /// Scrolled this far above the newest message, the "Latest" pill shows.
  static const _latestPillOffset = 240.0;

  final _text = TextEditingController();
  final _scroll = ScrollController();
  ValueListenable<Outcome>? _reading;
  ValueListenable<Outcome>? _sending;
  List<ChatLine>? _lines;
  DateTime? _readAt;
  String? _readError;
  String? _sendNote;
  bool _sendFailed = false;
  bool _showLatest = false;
  bool _showAllTools = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _scroll.addListener(_onScroll);
    _read();
    _poll = Timer.periodic(widget.every, (_) => _read());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _reading?.removeListener(_onReadChanged);
    _sending?.removeListener(_onSendChanged);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final away = _scroll.hasClients && _scroll.offset > _latestPillOffset;
    if (away != _showLatest) setState(() => _showLatest = away);
  }

  void _jumpToLatest() {
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 240),
      curve: const Cubic(0.22, 1, 0.36, 1),
    );
  }

  // Reading the messages.

  void _read() {
    if (_reading != null || !mounted) return;
    final outcome = widget.link.chat(widget.session);
    setState(() => _reading = outcome);
    if (outcome.value.isPending) {
      outcome.addListener(_onReadChanged);
    } else {
      _settleRead(outcome.value);
    }
  }

  void _onReadChanged() {
    final outcome = _reading?.value;
    if (outcome == null || outcome.isPending) return;
    _settleRead(outcome);
  }

  void _settleRead(Outcome outcome) {
    _reading?.removeListener(_onReadChanged);
    if (!mounted) return;
    setState(() {
      _reading = null;
      if (outcome.ok == true && outcome.lines != null) {
        _lines = outcome.lines;
        _readAt = DateTime.now();
        _readError = null;
      } else {
        _readError = outcome.message ?? "Your Mac didn't send the chat.";
      }
    });
  }

  // Messaging it.

  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty || _sending != null) return;
    final outcome = widget.link.message(widget.session, text);
    setState(() {
      _sending = outcome;
      _sendNote = null;
      _sendFailed = false;
    });
    if (outcome.value.isPending) {
      outcome.addListener(_onSendChanged);
    } else {
      _settleSend(outcome.value);
    }
  }

  void _onSendChanged() {
    final outcome = _sending?.value;
    if (outcome == null || outcome.isPending) return;
    _settleSend(outcome);
  }

  void _settleSend(Outcome outcome) {
    _sending?.removeListener(_onSendChanged);
    if (!mounted) return;
    final ok = outcome.ok != false;
    setState(() {
      _sending = null;
      _sendFailed = !ok;
      _sendNote = ok
          ? null
          : outcome.message ?? "Your Mac didn't take the message.";
      if (ok) _text.clear();
    });
    if (ok) _read();
  }

  /// Enter sends from a hardware keyboard; Shift+Enter falls through to the field as a new line.
  KeyEventResult _onComposerKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!enter || HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    _send();
    return KeyEventResult.handled;
  }

  void _seeWindow() => showWindow(context, widget.link, widget.session);

  @override
  Widget build(BuildContext context) {
    final onClose = widget.onClose;
    final pane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChatHeader(
          session: widget.session,
          leading: widget.leading,
          onSeeWindow: _seeWindow,
          onClose: onClose,
          showAllTools: _showAllTools,
          onToggleTools: () => setState(() => _showAllTools = !_showAllTools),
        ),
        SizedBox(
          height: 2,
          child: _reading != null && _lines == null
              ? const LinearProgressIndicator(minHeight: 2)
              : null,
        ),
        if (_readError != null && _lines != null)
          _StaleNote(error: _readError!, readAt: _readAt),
        Expanded(child: _messages()),
        _column(_composer()),
      ],
    );
    if (onClose == null) return pane;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onClose},
      child: pane,
    );
  }

  /// Caps [child] at the reading column's width, centered, as the web's pane is wide.
  Widget _column(Widget child) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AmbientMetrics.chatColumnMax),
      child: child,
    ),
  );

  Widget _messages() {
    final lines = _lines;
    if (lines == null || lines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _readError ??
                    (lines == null
                        ? 'Reading the chat on ${widget.session.machine}…'
                        : 'No messages in this chat yet.'),
                textAlign: TextAlign.center,
                style: AmbientType.meta(
                  color: _readError != null
                      ? AmbientColors.error
                      : AmbientColors.inkMuted,
                ),
              ),
              if (_readError != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _seeWindow,
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('See the window'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: _column(
            ChatTranscript(
              lines: lines,
              agent: widget.session.agent,
              controller: _scroll,
              showAllTools: _showAllTools,
            ),
          ),
        ),
        if (_showLatest)
          Positioned(
            bottom: 12,
            left: 0,
            right: 0,
            child: Center(
              child: ActionChip(
                onPressed: _jumpToLatest,
                avatar: const Icon(Icons.arrow_downward, size: 16),
                label: const Text('Latest'),
                labelStyle: AmbientType.meta(color: Colors.white),
                iconTheme: const IconThemeData(color: Colors.white),
                backgroundColor: AmbientColors.ink,
                side: BorderSide.none,
                shape: const StadiumBorder(),
              ),
            ),
          ),
      ],
    );
  }

  Widget _composer() {
    final session = widget.session;
    final agent = agentName(session.agent);
    if (!session.canMessage) {
      return Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AmbientColors.rule)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Text(
          "Ambient can't type into this chat. Open it on your Mac to answer.",
          style: AmbientType.meta(),
        ),
      );
    }
    final sending = _sending != null;
    final canSend = _text.text.trim().isNotEmpty && !sending;
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AmbientColors.rule)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_sendNote != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
              child: Text(
                _sendNote!,
                style: AmbientType.meta(
                  color: _sendFailed
                      ? AmbientColors.error
                      : AmbientColors.inkMuted,
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Focus(
                  onKeyEvent: _onComposerKey,
                  child: Semantics(
                    textField: true,
                    label: 'Message for $agent',
                    child: TextField(
                      controller: _text,
                      enabled: !sending,
                      minLines: 1,
                      maxLines: 6,
                      maxLength: 2000,
                      style: AmbientType.chatBody(),
                      decoration: InputDecoration(
                        hintText: 'Message $agent…',
                        hintStyle: AmbientType.chatBody(
                          color: AmbientColors.inkMuted,
                        ),
                        counterText: '',
                        isDense: true,
                        filled: true,
                        fillColor: AmbientColors.wash,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: _border(AmbientColors.rule),
                        enabledBorder: _border(AmbientColors.rule),
                        focusedBorder: _border(AmbientColors.ink),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 46,
                height: 46,
                child: IconButton.filled(
                  tooltip: 'Send',
                  onPressed: canSend ? _send : null,
                  style: IconButton.styleFrom(
                    backgroundColor: AmbientColors.ink,
                    disabledBackgroundColor: AmbientColors.rule,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AmbientMetrics.radiusButton,
                      ),
                    ),
                  ),
                  icon: sending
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
                      : const Icon(Icons.arrow_upward, size: 20),
                ),
              ),
            ],
          ),
          if (widget.onClose != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text(
                'Enter to send · Shift+Enter for a new line · Esc to close',
                style: AmbientType.meta(),
              ),
            ),
        ],
      ),
    );
  }

  OutlineInputBorder _border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(AmbientMetrics.radiusButton),
    borderSide: BorderSide(color: color),
  );
}

/// Whose chat, where, and how it is: the agent, the project and Mac, and its state under the mood lamp.
class _ChatHeader extends StatelessWidget {
  const _ChatHeader({
    required this.session,
    required this.onSeeWindow,
    required this.showAllTools,
    required this.onToggleTools,
    this.leading,
    this.onClose,
  });

  final AgentSession session;
  final Widget? leading;
  final VoidCallback onSeeWindow;
  final VoidCallback? onClose;
  final bool showAllTools;
  final VoidCallback onToggleTools;

  @override
  Widget build(BuildContext context) {
    final title = session.title.isNotEmpty ? session.title : session.project;
    final since = session.since;
    final where = [
      agentName(session.agent),
      if (session.project.isNotEmpty && session.title.isNotEmpty)
        session.project,
      if (session.machine.isNotEmpty) session.machine,
    ].join(' · ');
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: EdgeInsets.fromLTRB(leading == null ? 24 : 4, 8, 8, 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AmbientColors.rule)),
      ),
      child: Row(
        children: [
          ?leading,
          if (leading != null) const SizedBox(width: 4),
          AgentDot(agent: session.agent, size: 10),
          const SizedBox(width: AmbientMetrics.rowGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AmbientType.rowTitle(),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    StatusDot(color: moodColor(session.state), size: 7),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        [
                          moodWords[session.state] ?? '',
                          if (since != null)
                            formatRelativeTime(since, withAgo: true),
                          where,
                        ].where((s) => s.isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AmbientType.meta(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: showAllTools ? 'Fold tool calls' : 'Show all tool calls',
            onPressed: onToggleTools,
            isSelected: showAllTools,
            color: AmbientColors.ink,
            icon: const Icon(Icons.unfold_more, size: 20),
            selectedIcon: const Icon(Icons.unfold_less, size: 20),
          ),
          IconButton(
            tooltip: 'See the window',
            onPressed: onSeeWindow,
            color: AmbientColors.ink,
            icon: const Icon(Icons.photo_camera_outlined, size: 20),
          ),
          if (onClose != null)
            IconButton(
              tooltip: 'Close chat (Esc)',
              onPressed: onClose,
              color: AmbientColors.ink,
              icon: const Icon(Icons.close, size: 20),
            ),
        ],
      ),
    );
  }
}

/// A later read failed: the messages shown are the last ones read, and this says so.
class _StaleNote extends StatelessWidget {
  const _StaleNote({required this.error, required this.readAt});

  final String error;
  final DateTime? readAt;

  @override
  Widget build(BuildContext context) {
    final at = readAt;
    final when = at == null
        ? ''
        : ' Showing what was read at ${formatClockTime(at)}.';
    return Container(
      decoration: const BoxDecoration(
        color: AmbientColors.promptBg,
        border: Border(bottom: BorderSide(color: AmbientColors.promptBorder)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Text(
        "Couldn't refresh: $error$when",
        style: AmbientType.meta(color: AmbientColors.riskChipText),
      ),
    );
  }
}
