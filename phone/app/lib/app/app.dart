// Root MaterialApp switching between Pair, phone Queue, and >= 900 px Web layout.
import 'package:flutter/material.dart';

import '../link/review_link.dart';
import '../screens/pair_screen.dart';
import '../screens/queue_screen.dart';
import '../screens/web_layout.dart';
import 'theme.dart';

/// Top-level application widget wired to a [ReviewLink].
class AmbientReviewApp extends StatelessWidget {
  const AmbientReviewApp({super.key, required this.link});

  final ReviewLink link;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ambient Review',
      debugShowCheckedModeBanner: false,
      theme: buildAmbientTheme(),
      home: _RootShell(link: link),
    );
  }
}

class _RootShell extends StatelessWidget {
  const _RootShell({required this.link});

  final ReviewLink link;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) {
        if (link.status == LinkStatus.unpaired) {
          return PairScreen(link: link);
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
