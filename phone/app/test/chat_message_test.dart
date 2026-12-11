// Opening a chat from the queue's Chats section: its messages from the Mac, with a box to message it.
import 'package:ambient_review/app/app.dart';
import 'package:ambient_review/link/review_link.dart';
import 'package:ambient_review/link/sample_link.dart';
import 'package:ambient_review/protocol/models.dart';
import 'package:ambient_review/screens/chat_screen.dart';
import 'package:ambient_review/screens/window_screen.dart';
import 'package:ambient_review/widgets/chat_row.dart';
import 'package:ambient_review/widgets/chat_transcript.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _RecordingLink extends SampleLink {
  _RecordingLink() : super(delay: Duration.zero);

  final sent = <(String, String)>[];

  /// From this read on, the Mac doesn't answer.
  int? failFromRead;

  @override
  ValueListenable<Outcome> message(AgentSession session, String text) {
    sent.add((session.id, text));
    return super.message(session, text);
  }

  var reads = 0;

  @override
  ValueListenable<Outcome> chat(AgentSession session) {
    reads++;
    final fail = failFromRead;
    if (fail != null && reads >= fail) {
      return ValueNotifier(const Outcome.failed('The Mac went quiet.'));
    }
    return super.chat(session);
  }
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Future<_RecordingLink> openApp(
    WidgetTester tester, {
    Size size = const Size(390, 2400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final link = _RecordingLink();
    await tester.pumpWidget(AmbientReviewApp(link: link));
    await tester.pumpAndSettle();
    return link;
  }

  Future<_RecordingLink> openChat(WidgetTester tester) async {
    final link = await openApp(tester);
    await tester.tap(find.text('Run the task store tests'));
    await tester.pumpAndSettle();
    return link;
  }

  testWidgets('tapping a chat shows its turns, tool calls and code', (
    tester,
  ) async {
    await openChat(tester);

    expect(find.byType(ChatScreen), findsOneWidget);
    // You, a run of four tool calls, then the agent.
    expect(find.byType(SpeechTurnView), findsNWidgets(2));
    expect(find.byType(ToolRunView), findsOneWidget);
    expect(find.text('YOU'), findsOneWidget);
    expect(find.text('CLAUDE CODE'), findsOneWidget);
    expect(
      find.text('The checkout test is flaky again. Can you fix it?'),
      findsOneWidget,
    );
    expect(find.textContaining('142 passed'), findsOneWidget);
    expect(find.byType(CodeSlab), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'Message Claude Code…'),
      findsOneWidget,
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
  });

  testWidgets('a run of tool calls folds, keeping the latest call in view', (
    tester,
  ) async {
    await openChat(tester);

    expect(find.text('4 tool calls · Bash ×2, Read, Edit'), findsOneWidget);
    expect(
      find.textContaining('--repeat-each 20', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Run the checkout tests', findRichText: true),
      findsNothing,
    );

    await tester.tap(find.text('4 tool calls · Bash ×2, Read, Edit'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Run the checkout tests', findRichText: true),
      findsOneWidget,
    );
  });

  testWidgets('show all unfolds every run of tool calls, and folds them back', (
    tester,
  ) async {
    await openChat(tester);
    final hidden = find.textContaining(
      'Run the checkout tests',
      findRichText: true,
    );
    expect(hidden, findsNothing);

    await tester.tap(find.byTooltip('Show all tool calls'));
    await tester.pumpAndSettle();
    expect(hidden, findsOneWidget);
    expect(
      find.textContaining('web/checkout.spec.ts', findRichText: true),
      findsNWidgets(2),
    );

    await tester.tap(find.byTooltip('Fold tool calls'));
    await tester.pumpAndSettle();
    expect(hidden, findsNothing);
  });

  testWidgets('code in a message copies in one tap', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await openChat(tester);

    await tester.tap(find.byTooltip('Copy code'));
    await tester.pump();
    expect(copied, 'await page.waitForResponse("**/api/cart");');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the box at the bottom messages the chat and reads it again', (
    tester,
  ) async {
    final link = await openChat(tester);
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

  testWidgets('Enter sends; Shift+Enter does not', (tester) async {
    final link = await openChat(tester);

    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'first line');
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(link.sent, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(link.sent.single.$2, startsWith('first line'));
  });

  testWidgets('a failed refresh keeps the messages and says so', (
    tester,
  ) async {
    final link = await openChat(tester);
    link.failFromRead = 2;

    await tester.pump(const Duration(seconds: 5));
    expect(link.reads, 2);
    expect(
      find.text('The checkout test is flaky again. Can you fix it?'),
      findsOneWidget,
    );
    expect(find.textContaining("Couldn't refresh"), findsOneWidget);
    expect(find.textContaining('The Mac went quiet.'), findsOneWidget);

    link.failFromRead = null;
    await tester.pump(const Duration(seconds: 4));
    expect(find.textContaining("Couldn't refresh"), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  testWidgets('a chat the Mac can\'t type into still shows its messages', (
    tester,
  ) async {
    final link = await openApp(tester);

    await tester.tap(find.text('Tighten the pricing copy'));
    await tester.pumpAndSettle();

    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(SpeechTurnView), findsNWidgets(2));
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
    await openChat(tester);

    await tester.tap(find.byTooltip('See the window'));
    await tester.pumpAndSettle();
    expect(find.byType(WindowScreen), findsOneWidget);
    expect(find.textContaining('Ran the suite: 142 passed'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  group('on the web', () {
    const wide = Size(1440, 900);

    testWidgets('a chat opens beside the queue, and Esc closes it', (
      tester,
    ) async {
      await openApp(tester, size: wide);
      const summary =
          'Drop agent-made tasks three days after their last session.';
      expect(find.text(summary), findsOneWidget);

      await tester.tap(find.text('Run the task store tests'));
      await tester.pumpAndSettle();

      expect(find.byType(ChatScreen), findsNothing, reason: 'no new page');
      expect(find.byType(ChatPane), findsOneWidget);
      expect(find.byType(ChatRow), findsNWidgets(2), reason: 'queue stays');
      final row = tester.widget<ChatRow>(
        find.ancestor(
          of: find.text('Run the task store tests'),
          matching: find.byType(ChatRow),
        ),
      );
      expect(row.selected, isTrue);
      expect(find.text(summary), findsNothing);
      expect(
        find.text('Enter to send · Shift+Enter for a new line · Esc to close'),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ChatPane), findsNothing);
      expect(find.text(summary), findsOneWidget);
    });

    testWidgets('J goes back to the reviews from an open chat', (tester) async {
      await openApp(tester, size: wide);
      await tester.tap(find.text('Tighten the pricing copy'));
      await tester.pumpAndSettle();
      expect(find.byType(ChatPane), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pumpAndSettle();
      expect(find.byType(ChatPane), findsNothing);
      expect(find.text('Says done. 2 of 214 tests fail.'), findsOneWidget);
    });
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
