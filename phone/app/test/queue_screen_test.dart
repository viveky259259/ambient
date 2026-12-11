// Widget tests for 01 Queue screen, NotchPill, and PromptCard.
import 'package:ambient_review/app/app.dart';
import 'package:ambient_review/link/review_link.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/protocol/models.dart';
import 'package:ambient_review/widgets/ask_row.dart';
import 'package:ambient_review/widgets/prompt_card.dart';
import 'package:ambient_review/widgets/review_row.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _StubLink extends ReviewLink {
  _StubLink({
    required this.status,
    required this.state,
    this.lastSeen,
    this.macName,
    this.answerOutcome,
  });

  @override
  final LinkStatus status;

  @override
  final MacState state;

  @override
  final DateTime? lastSeen;

  @override
  final String? macName;

  final Outcome? answerOutcome;

  @override
  Future<String?> pair(String link) async => null;

  @override
  Future<void> unpair() async {}

  @override
  ValueListenable<Outcome> answer(Ask ask, {required bool allow}) =>
      ValueNotifier(answerOutcome ?? const Outcome.done());

  @override
  ValueListenable<Outcome> markReviewed(Review review) =>
      ValueNotifier(const Outcome.done());

  @override
  ValueListenable<Outcome> sendBack(Review review, String text) =>
      ValueNotifier(const Outcome.done());

  @override
  void refresh() {}
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('queue shows 2 asks and 3 reviews and Allow once removes ask', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = SampleLink(delay: const Duration(milliseconds: 50));
    await tester.pumpWidget(AmbientReviewApp(link: link));

    expect(find.text('Your agents'), findsOneWidget);
    expect(find.byType(PromptCard), findsOneWidget);
    expect(find.byType(AskRow), findsOneWidget);
    expect(find.byType(ReviewRow), findsNWidgets(3));
    expect(find.text('Approve a command'), findsOneWidget);
    expect(find.text('Answer a question · Ship it today?'), findsOneWidget);
    expect(find.textContaining('2 need you'), findsOneWidget);
    expect(find.textContaining('3 to review'), findsOneWidget);

    final denyWidth = tester
        .getSize(find.widgetWithText(OutlinedButton, 'Deny'))
        .width;
    final allowWidth = tester
        .getSize(find.widgetWithText(FilledButton, 'Allow once'))
        .width;
    expect(allowWidth / denyWidth, closeTo(1.4, 0.1));

    await tester.tap(find.text('Allow once'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();

    expect(find.text('Approve a command'), findsNothing);
    expect(find.byType(PromptCard), findsOneWidget);
    expect(find.byType(AskRow), findsNothing);
    expect(find.text('Answer a question · Ship it today?'), findsOneWidget);
  });

  testWidgets('shows failure message in SnackBar when answer fails', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = _StubLink(
      status: LinkStatus.online,
      state: sampleState(DateTime(2026, 11, 24, 9, 41)),
      macName: 'Studio',
      answerOutcome: const Outcome.failed(
        'This prompt already went back to the agent.',
      ),
    );
    await tester.pumpWidget(AmbientReviewApp(link: link));

    await tester.tap(find.text('Deny'));
    await tester.pumpAndSettle();

    expect(
      find.text('This prompt already went back to the agent.'),
      findsOneWidget,
    );
  });

  testWidgets('shows empty state and offline notch pill copy', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final emptyLink = _StubLink(
      status: LinkStatus.online,
      state: const MacState(
        mac: 'Studio',
        mood: Mood.idle,
        sessions: [],
        asks: [],
        reviews: [],
      ),
      macName: 'Studio',
    );
    await tester.pumpWidget(AmbientReviewApp(link: emptyLink));
    expect(find.text('Nothing needs you'), findsOneWidget);
    expect(find.text('Nothing needs you.'), findsOneWidget);

    final offlineLink = _StubLink(
      status: LinkStatus.offline,
      state: MacState.empty,
      macName: 'Studio',
      lastSeen: DateTime(2026, 11, 24, 9, 12),
    );
    await tester.pumpWidget(AmbientReviewApp(link: offlineLink));
    expect(find.text('Studio offline · last seen 9:12'), findsOneWidget);
  });
}
