// A chat's lines as the Chat page reads them: speaker turns, runs of tool calls, and code inside messages.
import 'models.dart';

/// One block of the transcript: a speaker's turn or a run of tool calls.
sealed class ChatTurn {
  const ChatTurn();
}

/// Consecutive messages from the user or from the agent.
final class SpeechTurn extends ChatTurn {
  const SpeechTurn(this.role, this.messages, [this.at]);

  final ChatRole role;
  final List<String> messages;

  /// When its first message was written, when the Mac said.
  final DateTime? at;
}

/// Consecutive tool calls.
final class ToolRun extends ChatTurn {
  const ToolRun(this.calls);

  final List<ToolCall> calls;

  /// "5 tool calls · Bash ×3, Edit, Read": each tool once, in the order it first ran.
  String get summary {
    final counts = <String, int>{};
    for (final call in calls) {
      counts[call.tool] = (counts[call.tool] ?? 0) + 1;
    }
    final names = counts.entries
        .map((e) => e.value > 1 ? '${e.key} ×${e.value}' : e.key)
        .join(', ');
    return '${calls.length} tool calls · $names';
  }
}

/// One tool call as the Mac describes it: "Bash: Run the checkout tests".
final class ToolCall {
  const ToolCall(this.tool, this.detail);

  /// Splits at the first ": ", so a command with colons in it stays whole.
  factory ToolCall.parse(String line) {
    final at = line.indexOf(': ');
    if (at <= 0) return ToolCall(line.trim(), '');
    return ToolCall(
      line.substring(0, at).trim(),
      line.substring(at + 2).trim(),
    );
  }

  final String tool;
  final String detail;
}

/// Groups [lines], oldest first, into turns in the same order.
List<ChatTurn> groupChatLines(List<ChatLine> lines) {
  final turns = <ChatTurn>[];
  for (final line in lines) {
    final last = turns.isEmpty ? null : turns.last;
    if (line.role == ChatRole.tool) {
      final call = ToolCall.parse(line.text);
      if (last is ToolRun) {
        turns[turns.length - 1] = ToolRun([...last.calls, call]);
      } else {
        turns.add(ToolRun([call]));
      }
      continue;
    }
    if (last is SpeechTurn && last.role == line.role) {
      turns[turns.length - 1] = SpeechTurn(last.role, [
        ...last.messages,
        line.text,
      ], last.at);
    } else {
      turns.add(SpeechTurn(line.role, [line.text], line.at));
    }
  }
  return turns;
}

/// A piece of a message: plain text, or fenced code.
sealed class ProseBlock {
  const ProseBlock();
}

final class ProseText extends ProseBlock {
  const ProseText(this.text);
  final String text;
}

final class ProseCode extends ProseBlock {
  const ProseCode(this.code, this.language);
  final String code;

  /// What followed the opening fence, like "bash"; empty when nothing did.
  final String language;
}

/// Splits [text] at ``` fences. Deliberately not Markdown: nothing in a chat is trusted to become markup, and code is
/// the one thing worth setting apart.
List<ProseBlock> parseProse(String text) {
  final blocks = <ProseBlock>[];
  final prose = <String>[];
  List<String>? code;
  var language = '';

  void flushProse() {
    final joined = prose.join('\n').trim();
    if (joined.isNotEmpty) blocks.add(ProseText(joined));
    prose.clear();
  }

  for (final line in text.split('\n')) {
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('```')) {
      final open = code;
      if (open != null) {
        blocks.add(ProseCode(open.join('\n'), language));
        code = null;
      } else {
        flushProse();
        code = [];
        language = trimmed.substring(3).trim();
      }
      continue;
    }
    (code ?? prose).add(line);
  }
  final open = code;
  if (open != null) blocks.add(ProseCode(open.join('\n'), language));
  flushProse();
  return blocks;
}

/// Splits [text] at single backticks into text and inline code. An unmatched backtick stays text.
List<({String text, bool code})> splitInlineCode(String text) {
  final parts = <({String text, bool code})>[];
  var rest = text;
  while (rest.isNotEmpty) {
    final open = rest.indexOf('`');
    final close = open < 0 ? -1 : rest.indexOf('`', open + 1);
    if (open < 0 || close < 0) {
      parts.add((text: rest, code: false));
      break;
    }
    if (open > 0) parts.add((text: rest.substring(0, open), code: false));
    if (close > open + 1) {
      parts.add((text: rest.substring(open + 1, close), code: true));
    }
    rest = rest.substring(close + 1);
  }
  return parts;
}
