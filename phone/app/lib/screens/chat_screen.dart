// One chat: its messages, read from the agent's transcript on the Mac, with a box at the bottom to message it.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';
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

class ChatScreen extends StatefulWidget {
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
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _text = TextEditingController();
  ValueListenable<Outcome>? _reading;
  ValueListenable<Outcome>? _sending;
  List<ChatLine>? _lines;
  String? _readError;
  String? _sendNote;
  bool _sendFailed = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _read();
    _poll = Timer.periodic(widget.every, (_) => _read());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _reading?.removeListener(_onReadChanged);
    _sending?.removeListener(_onSendChanged);
    _text.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final title = session.title.isNotEmpty ? session.title : session.project;
    return Scaffold(
      backgroundColor: AmbientColors.wash,
      appBar: AppBar(
        backgroundColor: AmbientColors.ground,
        foregroundColor: AmbientColors.ink,
        title: Text(
          title,
          style: AmbientType.rowTitle(),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'See the window',
            onPressed: () => showWindow(context, widget.link, session),
            icon: const Icon(Icons.photo_camera_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 2,
              child: _reading != null && _lines == null
                  ? const LinearProgressIndicator(minHeight: 2)
                  : null,
            ),
            Expanded(child: _messages()),
            _composer(),
          ],
        ),
      ),
    );
  }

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
                  onPressed: () =>
                      showWindow(context, widget.link, widget.session),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('See the window'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    // Newest at the bottom, where the list starts, so it stays in view as messages arrive.
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      itemCount: lines.length,
      itemBuilder: (context, index) =>
          ChatBubble(line: lines[lines.length - 1 - index]),
    );
  }

  Widget _composer() {
    final session = widget.session;
    final agent = agentName(session.agent);
    if (!session.canMessage) {
      return Container(
        color: AmbientColors.ground,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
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
        color: AmbientColors.ground,
        border: Border(top: BorderSide(color: AmbientColors.rule)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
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
                child: Semantics(
                  textField: true,
                  label: 'Message for $agent',
                  child: TextField(
                    controller: _text,
                    enabled: !sending,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 2000,
                    style: AmbientType.body(),
                    decoration: InputDecoration(
                      hintText: 'Message $agent…',
                      hintStyle: AmbientType.body(
                        color: AmbientColors.inkMuted,
                      ),
                      counterText: '',
                      isDense: true,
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
              const SizedBox(width: 6),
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
        ],
      ),
    );
  }

  OutlineInputBorder _border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(AmbientMetrics.radiusButton),
    borderSide: BorderSide(color: color),
  );
}

/// One line of a chat: the user's on the right, the agent's on the left, a tool call as a quiet line.
class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.line});

  final ChatLine line;

  @override
  Widget build(BuildContext context) {
    switch (line.role) {
      case ChatRole.tool:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.terminal,
                  size: 14,
                  color: AmbientColors.inkMuted,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  line.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AmbientType.mono(
                    size: 11.5,
                    color: AmbientColors.inkMuted,
                  ),
                ),
              ),
            ],
          ),
        );
      case ChatRole.user:
      case ChatRole.agent:
        final mine = line.role == ChatRole.user;
        return Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.82,
            ),
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 5),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: mine ? AmbientColors.ink : AmbientColors.ground,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(mine ? 16 : 4),
                  bottomRight: Radius.circular(mine ? 4 : 16),
                ),
                border: mine ? null : Border.all(color: AmbientColors.rule),
              ),
              child: SelectableText(
                line.text,
                style: AmbientType.body(
                  color: mine ? Colors.white : AmbientColors.ink,
                ),
              ),
            ),
          ),
        );
    }
  }
}
