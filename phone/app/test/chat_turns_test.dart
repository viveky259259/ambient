// How a chat's lines become turns, tool runs and code: the reading order the Chat page is built on.
import 'package:ambient_review/protocol/chat_turns.dart';
import 'package:ambient_review/protocol/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('groupChatLines', () {
    test('lines from one speaker in a row are one turn', () {
      final turns = groupChatLines(const [
        ChatLine(ChatRole.user, 'Fix the flaky test.'),
        ChatLine(ChatRole.agent, 'Looking at it.'),
        ChatLine(ChatRole.agent, 'Found it: a timer.'),
        ChatLine(ChatRole.user, 'Thanks'),
      ]);

      expect(turns, hasLength(3));
      final agent = turns[1] as SpeechTurn;
      expect(agent.role, ChatRole.agent);
      expect(agent.messages, ['Looking at it.', 'Found it: a timer.']);
      expect((turns[2] as SpeechTurn).role, ChatRole.user);
    });

    test('tool calls in a row are one run, split at the first colon', () {
      final turns = groupChatLines(const [
        ChatLine(ChatRole.tool, 'Bash: swift test --filter Board: Tests'),
        ChatLine(ChatRole.tool, 'Read'),
        ChatLine(ChatRole.agent, 'Done.'),
        ChatLine(ChatRole.tool, 'Edit: Sources/Board.swift'),
      ]);

      expect(turns, hasLength(3));
      final run = turns[0] as ToolRun;
      expect(run.calls.map((c) => c.tool), ['Bash', 'Read']);
      expect(run.calls[0].detail, 'swift test --filter Board: Tests');
      expect(run.calls[1].detail, isEmpty);
      expect((turns[2] as ToolRun).calls.single.tool, 'Edit');
    });

    test('a turn keeps the time of its first line', () {
      final first = DateTime(2026, 12, 11, 9, 12);
      final turns = groupChatLines([
        ChatLine(ChatRole.agent, 'a', first),
        ChatLine(ChatRole.agent, 'b', first.add(const Duration(minutes: 3))),
      ]);
      expect((turns.single as SpeechTurn).at, first);
    });

    test('no lines, no turns', () {
      expect(groupChatLines(const []), isEmpty);
    });
  });

  group('ToolRun.summary', () {
    test('counts repeats and keeps first-seen order', () {
      final run = ToolRun([
        for (final t in ['Bash', 'Edit', 'Bash', 'Read', 'Bash'])
          ToolCall.parse('$t: x'),
      ]);
      expect(run.summary, '5 tool calls · Bash ×3, Edit, Read');
    });
  });

  group('parseProse', () {
    test('fenced code becomes a code block with its language', () {
      final blocks = parseProse(
        'Run this:\n```bash\nswift test\nswift build\n```\nThen tell me.',
      );
      expect(blocks, hasLength(3));
      expect(blocks[0], isA<ProseText>());
      expect((blocks[0] as ProseText).text, 'Run this:');
      final code = blocks[1] as ProseCode;
      expect(code.language, 'bash');
      expect(code.code, 'swift test\nswift build');
      expect((blocks[2] as ProseText).text, 'Then tell me.');
    });

    test('an unclosed fence runs to the end, as the agent was cut off', () {
      final blocks = parseProse('```\nlet a = 1');
      expect(blocks.single, isA<ProseCode>());
      expect((blocks.single as ProseCode).code, 'let a = 1');
      expect((blocks.single as ProseCode).language, isEmpty);
    });

    test('plain text is one block, blank lines kept inside it', () {
      final blocks = parseProse('one\n\ntwo');
      expect((blocks.single as ProseText).text, 'one\n\ntwo');
    });
  });

  group('splitInlineCode', () {
    test('backticked runs are code, the rest is text', () {
      expect(splitInlineCode('Edit `Board.swift` then run `swift test`.'), [
        (text: 'Edit ', code: false),
        (text: 'Board.swift', code: true),
        (text: ' then run ', code: false),
        (text: 'swift test', code: true),
        (text: '.', code: false),
      ]);
    });

    test('a lone backtick stays as text', () {
      expect(splitInlineCode("it's a ` mark"), [
        (text: "it's a ` mark", code: false),
      ]);
    });
  });
}
