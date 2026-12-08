// The payloads of phone/PROTOCOL.md, as the app reads and writes them.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

enum Mood { idle, working, waiting, done, error }

// Top-level functions use block bodies: falcon reads a top-level `=>` as running to the end of the file.
Mood moodFrom(Object? value) {
  return Mood.values.firstWhere(
    (m) => m.name == value,
    orElse: () => Mood.idle,
  );
}

DateTime? _date(Object? value) {
  return value is String ? DateTime.tryParse(value)?.toLocal() : null;
}

String _string(Object? value, [String fallback = '']) {
  return value is String ? value : fallback;
}

int _int(Object? value) {
  return value is num ? value.toInt() : 0;
}

List<Map<String, Object?>> _list(Object? value) {
  return value is List
      ? value.whereType<Map<String, Object?>>().toList()
      : const [];
}

/// Display names for Ambient's agent ids.
const agentNames = {
  'claude': 'Claude Code',
  'codex': 'Codex',
  'gemini': 'Gemini CLI',
  'antigravity': 'Antigravity',
  'cursor': 'Cursor',
  'copilot': 'Copilot CLI',
  'opencode': 'OpenCode',
  'custom': 'Agent',
};

String agentName(String id) {
  return agentNames[id] ?? id;
}

class AgentSession {
  const AgentSession({
    required this.id,
    required this.agent,
    required this.project,
    required this.title,
    required this.machine,
    required this.state,
    this.since,
    this.canMessage = false,
  });

  factory AgentSession.fromJson(Map<String, Object?> json) => AgentSession(
    id: _string(json['id']),
    agent: _string(json['agent'], 'custom'),
    project: _string(json['project']),
    title: _string(json['title']),
    machine: _string(json['machine']),
    state: moodFrom(json['state']),
    since: _date(json['since']),
    canMessage: json['canMessage'] == true,
  );

  final String id;
  final String agent;
  final String project;
  final String title;
  final String machine;
  final Mood state;
  final DateTime? since;

  /// Whether the Mac can type a message into this chat.
  final bool canMessage;
}

/// A permission prompt or question waiting for the user.
class Ask {
  const Ask({
    required this.id,
    required this.sessionId,
    required this.agent,
    required this.project,
    required this.machine,
    required this.headline,
    required this.tool,
    required this.showsAll,
    this.hint,
    this.askedAt,
    this.deadline,
  });

  factory Ask.fromJson(Map<String, Object?> json) => Ask(
    id: _string(json['id']),
    sessionId: _string(json['sessionId']),
    agent: _string(json['agent'], 'custom'),
    project: _string(json['project']),
    machine: _string(json['machine']),
    headline: _string(json['headline'], 'Approve a tool'),
    tool: _string(json['tool']),
    hint: json['hint'] as String?,
    showsAll: json['showsAll'] == true,
    askedAt: _date(json['askedAt']),
    deadline: _date(json['deadline']),
  );

  final String id;
  final String sessionId;
  final String agent;
  final String project;
  final String machine;
  final String headline;
  final String tool;
  final String? hint;
  final bool showsAll;
  final DateTime? askedAt;
  final DateTime? deadline;
}

class FileChange {
  const FileChange(this.path, this.added, this.removed);

  factory FileChange.fromJson(Map<String, Object?> json) => FileChange(
    _string(json['path']),
    _int(json['added']),
    _int(json['removed']),
  );

  final String path;
  final int added;
  final int removed;
}

enum CheckState { pass, fail, running, none }

class Checks {
  const Checks({
    this.state = CheckState.none,
    this.passed = 0,
    this.failed = 0,
    this.failing = const [],
  });

  factory Checks.fromJson(Object? value) {
    if (value is! Map<String, Object?>) return const Checks();
    return Checks(
      state: CheckState.values.firstWhere(
        (s) => s.name == value['state'],
        orElse: () => CheckState.none,
      ),
      passed: _int(value['passed']),
      failed: _int(value['failed']),
      failing:
          (value['failing'] as List?)?.whereType<String>().toList() ?? const [],
    );
  }

  final CheckState state;
  final int passed;
  final int failed;
  final List<String> failing;

  int get total => passed + failed;
}

/// A finished turn waiting to be reviewed.
class Review {
  const Review({
    required this.id,
    required this.sessionId,
    required this.agent,
    required this.project,
    required this.machine,
    required this.title,
    required this.added,
    required this.removed,
    required this.files,
    required this.checks,
    required this.risks,
    required this.diff,
    required this.diffCut,
    required this.canSendBack,
    this.finishedAt,
    this.asked,
    this.did,
    this.summarizer,
  });

  factory Review.fromJson(Map<String, Object?> json) => Review(
    id: _string(json['id']),
    sessionId: _string(json['sessionId']),
    agent: _string(json['agent'], 'custom'),
    project: _string(json['project']),
    machine: _string(json['machine']),
    title: _string(json['title']),
    finishedAt: _date(json['finishedAt']),
    asked: json['asked'] as String?,
    did: json['did'] as String?,
    summarizer: json['summarizer'] as String?,
    added: _int(json['added']),
    removed: _int(json['removed']),
    files: _list(json['files']).map(FileChange.fromJson).toList(),
    checks: Checks.fromJson(json['checks']),
    risks: (json['risks'] as List?)?.whereType<String>().toList() ?? const [],
    diff: _string(json['diff']),
    diffCut: json['diffCut'] == true,
    canSendBack: json['canSendBack'] == true,
  );

  final String id;
  final String sessionId;
  final String agent;
  final String project;
  final String machine;
  final String title;
  final DateTime? finishedAt;
  final String? asked;
  final String? did;
  final String? summarizer;
  final int added;
  final int removed;
  final List<FileChange> files;
  final Checks checks;
  final List<String> risks;
  final String diff;
  final bool diffCut;
  final bool canSendBack;
}

/// Everything the Mac shows the phone at one moment.
class MacState {
  const MacState({
    required this.mac,
    required this.mood,
    required this.sessions,
    required this.asks,
    required this.reviews,
    this.at,
  });

  factory MacState.fromJson(Map<String, Object?> json) => MacState(
    mac: _string(json['mac'], 'Mac'),
    mood: moodFrom(json['mood']),
    at: _date(json['at']),
    sessions: _list(json['sessions']).map(AgentSession.fromJson).toList(),
    asks: _list(json['asks']).map(Ask.fromJson).toList(),
    reviews: _list(json['reviews']).map(Review.fromJson).toList(),
  );

  static const empty = MacState(
    mac: '',
    mood: Mood.idle,
    sessions: [],
    asks: [],
    reviews: [],
  );

  final String mac;
  final Mood mood;
  final DateTime? at;
  final List<AgentSession> sessions;
  final List<Ask> asks;
  final List<Review> reviews;
}

final _random = Random.secure();

/// A random id for a request.
String newId() {
  return List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Requests the device sends the Mac.
class Requests {
  Requests._();

  static Map<String, Object?> answer(String ask, bool allow) => {
    'type': 'answer',
    'id': newId(),
    'ask': ask,
    'answer': allow ? 'allow' : 'deny',
  };

  static Map<String, Object?> reviewed(String review) => {
    'type': 'reviewed',
    'id': newId(),
    'review': review,
  };

  static Map<String, Object?> message(String session, String text) => {
    'type': 'message',
    'id': newId(),
    'session': session,
    'text': text.length > 2000 ? text.substring(0, 2000) : text,
  };

  static Map<String, Object?> sendBack(String review, String text) => {
    'type': 'sendBack',
    'id': newId(),
    'review': review,
    'text': text.length > 2000 ? text.substring(0, 2000) : text,
  };

  static Map<String, Object?> screenshot(String session) => {
    'type': 'screenshot',
    'id': newId(),
    'session': session,
  };

  static Map<String, Object?> chat(String session) => {
    'type': 'chat',
    'id': newId(),
    'session': session,
  };

  static Map<String, Object?> refresh() => {'type': 'refresh', 'id': newId()};
}

/// One line of a chat: something the user said, the agent's answer, or a tool it ran.
class ChatLine {
  const ChatLine(this.role, this.text, [this.at]);

  factory ChatLine.fromJson(Map<String, Object?> json) => ChatLine(
    switch (json['role']) {
      'user' => ChatRole.user,
      'tool' => ChatRole.tool,
      _ => ChatRole.agent,
    },
    _string(json['text']),
    json['at'] is num
        ? DateTime.fromMillisecondsSinceEpoch((json['at'] as num).toInt())
        : null,
  );

  final ChatRole role;
  final String text;
  final DateTime? at;
}

enum ChatRole { user, agent, tool }

/// The Mac's answer to a request.
class RequestResult {
  const RequestResult(
    this.re,
    this.ok,
    this.message, {
    this.image,
    this.text,
    this.lines,
  });

  factory RequestResult.fromJson(Map<String, Object?> json) => RequestResult(
    _string(json['re']),
    json['ok'] == true,
    json['message'] as String?,
    image: _bytes(json['image']),
    text: json['text'] as String?,
    lines: json['lines'] is List
        ? [
            for (final line in json['lines'] as List)
              if (line is Map) ChatLine.fromJson(line.cast<String, Object?>()),
          ]
        : null,
  );

  final String re;
  final bool ok;
  final String? message;

  /// A screenshot's picture of the chat (JPEG), or for a terminal chat its text.
  final Uint8List? image;
  final String? text;

  /// A chat's latest messages, oldest first.
  final List<ChatLine>? lines;

  static Uint8List? _bytes(Object? value) {
    if (value is! String || value.isEmpty) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }
}
