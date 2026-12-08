// Opening a chat from the queue's Chats section: its messages from the Mac, with a box to message it.
import 'package:ambient_review/app/app.dart';
import 'package:ambient_review/link/review_link.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/protocol/models.dart';
import 'package:ambient_review/screens/chat_screen.dart';
import 'package:ambient_review/screens/window_screen.dart';
import 'package:ambient_review/widgets/chat_row.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _RecordingLink extends SampleLink {
  _RecordingLink() : super(delay: Duration.zero);

  final sent = <(String, String)>[];

  @override
  ValueListenable<Outcome> message(AgentSession session, String text) {
    sent.add((session.id, text));
    return super.message(session, text);
  }

  var reads = 0;

  @override
  ValueListenable<Outcome> chat(AgentSession session) {
    reads++;
    return super.chat(session);
  }
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Future<_RecordingLink> openApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final link = _RecordingLink();
    await tester.pumpWidget(AmbientReviewApp(link: link));
    await tester.pumpAndSettle();
    return link;
  }

  testWidgets('tapping a chat shows its messages', (tester) async {
    await openApp(tester);

    expect(find.text('CHATS'), findsOneWidget);
    expect(find.byType(ChatRow), findsNWidgets(2));

    await tester.tap(find.text('Run the task store tests'));
    await tester.pumpAndSettle();

    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(ChatBubble), findsNWidgets(3));
    expect(
      find.text('The checkout test is flaky again. Can you fix it?'),
      findsOneWidget,
    );
    expect(find.text('Bash: Run the checkout tests'), findsOneWidget);
    expect(find.textContaining('142 passed'), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'Message Claude Code…'),
      findsOneWidget,
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
  });

  testWidgets('the box at the bottom messages the chat and reads it again', (
    tester,
  ) async {
    final link = await openApp(tester);
    await tester.tap(find.text('Run the task store tests'));
    await tester.pumpAndSettle();
    expect(link.reads, 1);

    await tester.enterText(
      find.byType(TextField),
      '  run only the failing test  ',
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();

    expect(link.sent, [('claude:1', 'run only the failing test')]);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, isEmpty);
    expect(link.reads, 2);

    // And keeps reading while it's open.
    await tester.pump(const Duration(seconds: 5));
    expect(link.reads, 3);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 10));
    expect(link.reads, 3);
  });

  testWidgets('a chat the Mac can\'t type into still shows its messages', (
    tester,
  ) async {
    final link = await openApp(tester);

    await tester.tap(find.text('Tighten the pricing copy'));
    await tester.pumpAndSettle();

    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(ChatBubble), findsNWidgets(3));
    expect(find.byType(TextField), findsNothing);
    expect(
      find.text(
        "Ambient can't type into this chat. Open it on your Mac to answer.",
      ),
      findsOneWidget,
    );
    expect(link.sent, isEmpty);
  });

  testWidgets('the camera shows the chat\'s window on the Mac', (tester) async {
    await openApp(tester);
    await tester.tap(find.text('Run the task store tests'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('See the window'));
    await tester.pumpAndSettle();
    expect(find.byType(WindowScreen), findsOneWidget);
    expect(find.textContaining('Ran the suite: 142 passed'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  test('canMessage is read from the state and off by default', () {
    final on = AgentSession.fromJson({
      'id': 'claude:1',
      'agent': 'claude',
      'state': 'working',
      'canMessage': true,
    });
    final off = AgentSession.fromJson({'id': 'codex:2', 'agent': 'codex'});
    expect(on.canMessage, isTrue);
    expect(off.canMessage, isFalse);
  });
}
