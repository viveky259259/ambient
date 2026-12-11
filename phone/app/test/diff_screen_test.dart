// Widget tests for 03 Diff screen.
import 'package:ambient_review/app/theme.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/screens/diff_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('renders 2 files from the sample diff and switches via pill', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = SampleLink(delay: Duration.zero);
    final review = link.state.reviews.first;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAmbientTheme(),
        home: DiffScreen(link: link, review: review),
      ),
    );

    expect(find.text('VoiceWire.swift'), findsOneWidget);
    expect(find.text('Sources/AmbientCore/VoiceSync'), findsOneWidget);
    expect(find.text('@@ -41,9 +41,22 @@ enum VoiceFrame'), findsOneWidget);
    expect(find.text('File 1 of 2'), findsOneWidget);
    expect(find.text('ClipboardSync.swift →'), findsOneWidget);

    await tester.tap(find.text('ClipboardSync.swift →'));
    await tester.pumpAndSettle();

    expect(find.text('ClipboardSync.swift'), findsOneWidget);
    expect(find.text('Sources/AmbientApp'), findsOneWidget);
    expect(find.text('File 2 of 2'), findsOneWidget);
    expect(find.text('final class ClipboardSync {'), findsOneWidget);
  });
}
