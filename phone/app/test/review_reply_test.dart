// A review whose chat can't take a reply says so, where Send back would be, on the phone and the web.
import 'package:ambient_review/app/app.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

const _note =
    "Gemini CLI's chat on Studio can't take a reply from here. "
    'Open it on your Mac to answer.';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AmbientReviewApp(link: SampleLink(delay: Duration.zero)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('on the phone', (tester) async {
    await open(tester, const Size(390, 2400));
    await tester.tap(find.text('Move session store to SQLite'));
    await tester.pumpAndSettle();
    expect(find.text('Send back'), findsNothing);
    expect(find.text(_note), findsOneWidget);
  });

  testWidgets('on the web', (tester) async {
    await open(tester, const Size(1440, 900));
    expect(find.text(_note), findsNothing, reason: 'rev-1 can be sent back');
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Send back'), findsNothing);
    expect(find.text(_note), findsOneWidget);
  });
}
