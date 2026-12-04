// Widget tests for 04 Web layout (>= 900 px) and keyboard shortcuts.
import 'package:ambient_review/app/app.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/screens/web_layout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('web layout appears at 1440x900 and J/K/R/A keys work', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = SampleLink(delay: Duration.zero);
    await tester.pumpWidget(AmbientReviewApp(link: link));
    await tester.pumpAndSettle();

    expect(find.byType(WebLayout), findsOneWidget);
    expect(find.text('Ambient'), findsOneWidget);
    // Initial selection is rev-1; its summary appears in the right pane.
    expect(
      find.text('Drop agent-made tasks three days after their last session.'),
      findsOneWidget,
    );

    // J moves selection to rev-2.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();

    expect(find.text('Says done. 2 of 214 tests fail.'), findsOneWidget);
    expect(
      find.text(
        'Share the clipboard between Studio and Daily over the voice sync link.',
      ),
      findsOneWidget,
    );

    // K moves selection back to rev-1.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.pumpAndSettle();

    expect(
      find.text('Drop agent-made tasks three days after their last session.'),
      findsOneWidget,
    );

    // R marks rev-1 reviewed and advances selection to rev-2.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.pumpAndSettle();

    expect(find.text('Says done. 2 of 214 tests fail.'), findsOneWidget);
    expect(link.state.reviews.map((r) => r.id), ['rev-2', 'rev-3']);

    // A allows the oldest ask.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pumpAndSettle();

    expect(link.state.asks, hasLength(1));
    expect(link.state.asks.first.id, 'ask-2');
  });
}
