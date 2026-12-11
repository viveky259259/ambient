// 00 Pair: black pairing screen with QR scan on mobile and paste field on web.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../app/theme.dart';
import '../link/review_link.dart';
import '../widgets/agent_dot.dart';

/// Pairing screen shown while the link is [LinkStatus.unpaired].
class PairScreen extends StatefulWidget {
  const PairScreen({
    super.key,
    required this.link,
    this.forcePasteMode,
    this.initialCode,
  });

  final ReviewLink link;

  /// A code to fill in and pair with right away, from the link the app was opened with.
  final String? initialCode;

  /// Overrides platform detection in tests or previews.
  final bool? forcePasteMode;

  @override
  State<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends State<PairScreen> {
  final TextEditingController _controller = TextEditingController();
  bool _showPasteField = false;
  bool _pairing = false;
  String? _error;

  bool get _supportsScanner {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.android;
  }

  bool get _isPasteMode {
    if (widget.forcePasteMode != null) {
      return widget.forcePasteMode!;
    }
    return !_supportsScanner || _showPasteField;
  }

  @override
  void initState() {
    super.initState();
    final code = widget.initialCode;
    if (code == null) return;
    _controller.text = code;
    _showPasteField = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _submitCode(code);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submitCode(String raw) async {
    final text = raw.trim();
    if (text.isEmpty) {
      setState(() {
        _error = 'Paste a pairing code from Ambient on your Mac.';
      });
      return;
    }
    if (_pairing) return;
    setState(() {
      _pairing = true;
      _error = null;
    });
    final error = await widget.link.pair(text);
    if (!mounted) return;
    setState(() {
      _pairing = false;
      _error = error;
    });
  }

  Future<void> _openScanner() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const _QrScannerPage(),
      ),
    );
    if (scanned != null && mounted) {
      await _submitCode(scanned);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AmbientColors.notch,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AmbientMetrics.phonePadding,
                      vertical: 28,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (constraints.maxHeight - 56).clamp(
                          0,
                          double.infinity,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _PairHero(),
                          const SizedBox(height: 36),
                          _buildBottomAction(),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomAction() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_isPasteMode) _buildPasteControls() else _buildScanControls(),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13,
              height: 18 / 13,
              fontWeight: FontWeight.w500,
              color: AmbientColors.error,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildScanControls() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          label: 'Scan pairing code',
          child: SizedBox(
            height: 56,
            child: FilledButton.icon(
              onPressed: _pairing ? null : _openScanner,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: AmbientColors.ink,
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    AmbientMetrics.radiusButton,
                  ),
                ),
              ),
              icon: _pairing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          AmbientColors.ink,
                        ),
                      ),
                    )
                  : const Icon(Icons.qr_code_scanner, size: 20),
              label: Text(
                'Scan pairing code',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AmbientColors.ink,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Semantics(
          button: true,
          label: 'On the web? Paste the code instead.',
          child: TextButton(
            onPressed: _pairing
                ? null
                : () {
                    setState(() {
                      _showPasteField = true;
                      _error = null;
                    });
                  },
            style: TextButton.styleFrom(
              minimumSize: const Size.fromHeight(AmbientMetrics.minTapTarget),
              foregroundColor: Colors.white.withValues(alpha: 0.65),
            ),
            child: Text(
              'On the web? Paste the code instead.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13,
                height: 18 / 13,
                color: Colors.white.withValues(alpha: 0.65),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPasteControls() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          textField: true,
          label: 'Pairing code',
          child: TextField(
            controller: _controller,
            enabled: !_pairing,
            autocorrect: false,
            enableSuggestions: false,
            style: AmbientType.mono(size: 13, color: Colors.white),
            cursorColor: AmbientColors.claude,
            textInputAction: TextInputAction.done,
            onSubmitted: _submitCode,
            decoration: InputDecoration(
              hintText: 'ambient-pair:v1?...',
              hintStyle: AmbientType.mono(
                size: 13,
                color: Colors.white.withValues(alpha: 0.35),
              ),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.08),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 16,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(
                  AmbientMetrics.radiusButton,
                ),
                borderSide: BorderSide(
                  color: Colors.white.withValues(alpha: 0.2),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(
                  AmbientMetrics.radiusButton,
                ),
                borderSide: BorderSide(
                  color: Colors.white.withValues(alpha: 0.2),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(
                  AmbientMetrics.radiusButton,
                ),
                borderSide: const BorderSide(color: AmbientColors.claude),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Semantics(
          button: true,
          label: 'Pair with Mac',
          child: SizedBox(
            height: 56,
            child: FilledButton(
              onPressed: _pairing ? null : () => _submitCode(_controller.text),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: AmbientColors.ink,
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    AmbientMetrics.radiusButton,
                  ),
                ),
              ),
              child: _pairing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          AmbientColors.ink,
                        ),
                      ),
                    )
                  : Text(
                      'Pair with Mac',
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AmbientColors.ink,
                      ),
                    ),
            ),
          ),
        ),
        if (_supportsScanner && widget.forcePasteMode != true) ...[
          const SizedBox(height: 8),
          Semantics(
            button: true,
            label: 'Back to QR scanner',
            child: TextButton(
              onPressed: _pairing
                  ? null
                  : () {
                      setState(() {
                        _showPasteField = false;
                        _error = null;
                      });
                    },
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(AmbientMetrics.minTapTarget),
                foregroundColor: Colors.white.withValues(alpha: 0.65),
              ),
              child: Text(
                'Scan QR code instead',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: Colors.white.withValues(alpha: 0.65),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PairHero extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        const StatusDot(color: AmbientColors.claude, size: 22, glow: true),
        const SizedBox(height: 28),
        Text('Your agents, in your pocket.', style: AmbientType.pairTitle()),
        const SizedBox(height: 14),
        Text(
          'Answer permission prompts and review finished turns from your Mac, end-to-end encrypted.',
          style: AmbientType.body(color: Colors.white.withValues(alpha: 0.65)),
        ),
        const SizedBox(height: 36),
        const _PairStep(
          number: '01',
          text: 'Open Ambient on your Mac and open Settings › Agents › Phone.',
        ),
        const SizedBox(height: 18),
        const _PairStep(
          number: '02',
          text: 'Turn on Tailscale on this device, signed in to the same tailnet as your Mac. Then scan the QR code, or paste the pairing code here.',
        ),
      ],
    );
  }
}

class _PairStep extends StatelessWidget {
  const _PairStep({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          number,
          style: AmbientType.mono(
            size: 13,
            height: 22 / 13,
            fontWeight: FontWeight.w700,
            color: AmbientColors.claude,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Text(
            text,
            style: AmbientType.body(color: Colors.white.withValues(alpha: 0.9)),
          ),
        ),
      ],
    );
  }
}

class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  bool _captured = false;

  void _onDetect(BarcodeCapture capture) {
    if (_captured) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.isNotEmpty) {
        _captured = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AmbientColors.notch,
      appBar: AppBar(
        backgroundColor: AmbientColors.notch,
        foregroundColor: Colors.white,
        title: const Text('Scan pairing code'),
      ),
      body: MobileScanner(onDetect: _onDetect),
    );
  }
}
