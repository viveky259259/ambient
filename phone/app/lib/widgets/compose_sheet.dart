// Bottom sheet for writing to an agent: Send back on a review.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../app/theme.dart';
import '../link/review_link.dart';

/// Opens a sheet with a text field and Send; [send] delivers the text. Returns true once it was delivered.
Future<bool> showComposeSheet({
  required BuildContext context,
  required String title,
  required String subtitle,
  required String fieldLabel,
  required String hint,
  required String failure,
  required ValueListenable<Outcome> Function(String text) send,
  String initialText = '',
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: AmbientColors.ground,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => ComposeSheet(
      title: title,
      subtitle: subtitle,
      fieldLabel: fieldLabel,
      hint: hint,
      failure: failure,
      initialText: initialText,
      send: send,
    ),
  );
  return result == true;
}

/// The sheet [showComposeSheet] shows; pops with true when the Mac took the text.
class ComposeSheet extends StatefulWidget {
  const ComposeSheet({
    super.key,
    required this.title,
    required this.subtitle,
    required this.fieldLabel,
    required this.hint,
    required this.failure,
    required this.send,
    this.initialText = '',
  });

  final String title;
  final String subtitle;
  final String fieldLabel;
  final String hint;

  /// Shown when the Mac refuses without saying why.
  final String failure;
  final String initialText;
  final ValueListenable<Outcome> Function(String text) send;

  @override
  State<ComposeSheet> createState() => _ComposeSheetState();
}

class _ComposeSheetState extends State<ComposeSheet> {
  late final TextEditingController _controller;
  ValueListenable<Outcome>? _pending;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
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
    final outcome = widget.send(text);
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
        _error = outcome.message ?? widget.failure;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  OutlineInputBorder _border(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(AmbientMetrics.radiusButton),
    borderSide: BorderSide(color: color),
  );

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
            Text(widget.title, style: AmbientType.promptHeadline()),
            const SizedBox(height: 6),
            Text(widget.subtitle, style: AmbientType.meta()),
            const SizedBox(height: 14),
            Semantics(
              textField: true,
              label: widget.fieldLabel,
              child: TextField(
                controller: _controller,
                enabled: _pending == null,
                autofocus: true,
                maxLines: 5,
                minLines: 3,
                maxLength: 2000,
                style: AmbientType.body(),
                decoration: InputDecoration(
                  hintText: widget.hint,
                  hintStyle: AmbientType.body(color: AmbientColors.inkMuted),
                  border: _border(AmbientColors.rule),
                  enabledBorder: _border(AmbientColors.rule),
                  focusedBorder: _border(AmbientColors.ink),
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
              label: 'Send',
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
