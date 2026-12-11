// Widget tests for 02 Review screen, verdict box, and Send back sheet.
import 'package:ambient_review/app/app.dart';
import 'package:ambient_review/app/theme.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/screens/review_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('rev-2 shows verdict box and prefilled Send back sheet', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = SampleLink(delay: Duration.zero);
    final rev2 = link.state.reviews.firstWhere((r) => r.id == 'rev-2');

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAmbientTheme(),
        home: ReviewScreen(link: link, reviewId: rev2.id, initialReview: rev2),
      ),
    );

    expect(find.text('Shared clipboard between Macs'), findsOneWidget);
    expect(find.text('Says done. 2 of 214 tests fail.'), findsOneWidget);
    expect(find.text('VoiceSyncTests.clipboardRoundTrip'), findsOneWidget);
    expect(find.text('VoiceSyncTests.epochReset'), findsOneWidget);
    expect(find.text('Send back'), findsOneWidget);

    await tester.tap(find.text('Send back'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(
      field.controller?.text,
      'Fix the failing tests: VoiceSyncTests.clipboardRoundTrip, VoiceSyncTests.epochReset',
    );

    // Clearing the note disables Send.
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    final sendButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Send'),
    );
    expect(sendButton.onPressed, isNull);
  });

  testWidgets('rev-3 hides Send back when canSendBack is false', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = SampleLink(delay: Duration.zero);
    final rev3 = link.state.reviews.firstWhere((r) => r.id == 'rev-3');

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAmbientTheme(),
        home: ReviewScreen(link: link, reviewId: rev3.id, initialReview: rev3),
      ),
    );

    expect(find.text('Move session store to SQLite'), findsOneWidget);
    expect(find.text('Send back'), findsNothing);
    expect(find.text('Mark reviewed'), findsOneWidget);
    expect(
      find.text('Says done. Flagged risks: Migration · New dependency.'),
      findsOneWidget,
    );
  });

  testWidgets('Mark reviewed pops back to queue on phone', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = SampleLink(delay: Duration.zero);
    await tester.pumpWidget(AmbientReviewApp(link: link));

    await tester.scrollUntilVisible(
      find.text('Prune finished tasks after three days'),
      200,
    );
    await tester.ensureVisible(
      find.text('Prune finished tasks after three days'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prune finished tasks after three days'));
    await tester.pumpAndSettle();

    expect(find.text('‹ Queue'), findsOneWidget);
    expect(find.byType(ReviewVerdictBox), findsNothing);

    await tester.tap(find.text('Mark reviewed'));
    await tester.pumpAndSettle();

    // The queue keeps its scroll position; go back to the top.
    await tester.scrollUntilVisible(find.text('Your agents'), -200);
    expect(find.text('Your agents'), findsOneWidget);
    expect(find.text('Prune finished tasks after three days'), findsNothing);
  });
}
