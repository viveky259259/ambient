// A chat's window as it is on the Mac right now: a screenshot, or for a terminal chat its text.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../protocol/models.dart';

/// Opens [WindowScreen] for [session].
Future<void> showWindow(
  BuildContext context,
  ReviewLink link,
  AgentSession session,
) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => WindowScreen(link: link, session: session),
    ),
  );
}

class WindowScreen extends StatefulWidget {
  const WindowScreen({super.key, required this.link, required this.session});

  final ReviewLink link;
  final AgentSession session;

  @override
  State<WindowScreen> createState() => _WindowScreenState();
}

class _WindowScreenState extends State<WindowScreen> {
  ValueListenable<Outcome>? _pending;
  Outcome? _shown;
  String? _error;

  @override
  void initState() {
    super.initState();
    _take();
  }

  @override
  void dispose() {
    _pending?.removeListener(_onChanged);
    super.dispose();
  }

  void _take() {
    if (_pending != null) return;
    final outcome = widget.link.screenshot(widget.session);
    setState(() {
      _pending = outcome;
      _error = null;
    });
    if (outcome.value.isPending) {
      outcome.addListener(_onChanged);
    } else {
      _settle(outcome.value);
    }
  }

  void _onChanged() {
    final outcome = _pending?.value;
    if (outcome == null || outcome.isPending) return;
    _settle(outcome);
  }

  void _settle(Outcome outcome) {
    _pending?.removeListener(_onChanged);
    if (!mounted) return;
    setState(() {
      _pending = null;
      if (outcome.ok == true &&
          (outcome.image != null || outcome.text != null)) {
        _shown = outcome;
      } else {
        _error = outcome.message ?? "Your Mac didn't send the window.";
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final busy = _pending != null;
    return Scaffold(
      backgroundColor: AmbientColors.wash,
      appBar: AppBar(
        backgroundColor: AmbientColors.ground,
        foregroundColor: AmbientColors.ink,
        title: Text('Window on the Mac', style: AmbientType.rowTitle()),
        actions: [
          IconButton(
            tooltip: 'Take again',
            onPressed: busy ? null : _take,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 2,
              child: busy ? const LinearProgressIndicator(minHeight: 2) : null,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _error!,
                  style: AmbientType.meta(color: AmbientColors.error),
                ),
              ),
            Expanded(child: _content(busy)),
          ],
        ),
      ),
    );
  }

  Widget _content(bool busy) {
    final shown = _shown;
    if (shown == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            busy
                ? 'Bringing the chat to the front on ${widget.session.machine}…'
                : 'Nothing to show yet.',
            textAlign: TextAlign.center,
            style: AmbientType.meta(),
          ),
        ),
      );
    }
    final image = shown.image;
    if (image != null) {
      return InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: Image.memory(
            image,
            semanticLabel: 'Screenshot of the chat',
            gaplessPlayback: true,
          ),
        ),
      );
    }
    return SingleChildScrollView(
      reverse: true,
      padding: const EdgeInsets.all(16),
      child: SelectableText(
        shown.text ?? '',
        style: AmbientType.mono(size: 12, height: 1.4),
      ),
    );
  }
}
