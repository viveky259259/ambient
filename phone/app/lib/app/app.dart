// Root MaterialApp switching between Pair, phone Queue, and >= 900 px Web layout.
import 'package:flutter/material.dart';

import '../link/review_link.dart';
import '../screens/pair_screen.dart';
import '../screens/queue_screen.dart';
import '../screens/web_layout.dart';
import 'theme.dart';

/// Top-level application widget wired to a [ReviewLink].
class AmbientReviewApp extends StatelessWidget {
  const AmbientReviewApp({super.key, required this.link, this.pairCode});

  final ReviewLink link;

  /// A pairing code the app was opened with (the Mac's QR code links to the web app with one); paired at once.
  final String? pairCode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ambient Review',
      debugShowCheckedModeBanner: false,
      theme: buildAmbientTheme(),
      home: _RootShell(link: link, pairCode: pairCode),
    );
  }
}

class _RootShell extends StatefulWidget {
  const _RootShell({required this.link, this.pairCode});

  final ReviewLink link;
  final String? pairCode;

  @override
  State<_RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<_RootShell> {
  /// Handed to the first pairing screen only, so it pairs once.
  String? _pairCode;

  @override
  void initState() {
    super.initState();
    _pairCode = widget.pairCode;
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) {
        if (link.status == LinkStatus.unpaired) {
          final code = _pairCode;
          _pairCode = null;
          return PairScreen(link: link, initialCode: code);
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= AmbientMetrics.webBreakpoint) {
              return WebLayout(link: link);
            }
            return QueueScreen(link: link);
          },
        );
      },
    );
  }
}
