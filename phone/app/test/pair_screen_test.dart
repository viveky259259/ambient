// Widget tests for 00 Pair screen.
import 'package:ambient_review/app/app.dart';
import 'package:ambient_review/link/review_link.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/protocol/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _PairingTestLink extends ReviewLink {
  _PairingTestLink({this.pairError});

  String? pairError;
  LinkStatus _status = LinkStatus.unpaired;
  MacState _state = MacState.empty;
  String? lastSubmitted;

  @override
  LinkStatus get status => _status;

  @override
  MacState get state => _state;

  @override
  DateTime? get lastSeen => null;

  @override
  String? get macName => _state.mac.isEmpty ? null : _state.mac;

  @override
  Future<String?> pair(String link) async {
    lastSubmitted = link;
    if (pairError != null) {
      return pairError;
    }
    _state = sampleState(DateTime(2026, 11, 24, 9, 41));
    _status = LinkStatus.online;
    notifyListeners();
    return null;
  }

  @override
  Future<void> unpair() async {}

  @override
  ValueListenable<Outcome> answer(Ask ask, {required bool allow}) =>
      ValueNotifier(const Outcome.done());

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

  testWidgets('shows Pair screen when unpaired and surfaces pairing error', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = _PairingTestLink(pairError: 'Invalid pairing code.');
    await tester.pumpWidget(AmbientReviewApp(link: link));

    expect(find.text('Your agents, in your pocket.'), findsOneWidget);
    expect(find.text('01'), findsOneWidget);
    expect(find.text('02'), findsOneWidget);
    expect(find.text('Scan pairing code'), findsOneWidget);

    final pasteToggle = find.text('On the web? Paste the code instead.');
    await tester.ensureVisible(pasteToggle);
    await tester.tap(pasteToggle);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'bad-code');
    final pairButton = find.text('Pair with Mac');
    await tester.ensureVisible(pairButton);
    await tester.tap(pairButton);
    await tester.pumpAndSettle();

    expect(link.lastSubmitted, 'bad-code');
    expect(find.text('Invalid pairing code.'), findsOneWidget);

    link.pairError = null;
    await tester.enterText(find.byType(TextField), 'ambient-pair:v1?ok=1');
    await tester.ensureVisible(pairButton);
    await tester.tap(pairButton);
    await tester.pumpAndSettle();

    expect(find.text('Your agents'), findsOneWidget);
  });

  testWidgets('a code in the address pairs at once, and only once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final link = _PairingTestLink(pairError: 'This code expired.');
    await tester.pumpWidget(
      AmbientReviewApp(link: link, pairCode: 'ambient-pair:v1?from=qr'),
    );
    await tester.pumpAndSettle();

    expect(link.lastSubmitted, 'ambient-pair:v1?from=qr');
    expect(find.text('This code expired.'), findsOneWidget);
    expect(find.text('Pair with Mac'), findsOneWidget);

    link.lastSubmitted = null;
    link.notifyListeners();
    await tester.pumpAndSettle();
    expect(link.lastSubmitted, isNull);
  });
}
