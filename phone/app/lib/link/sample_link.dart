// The design's sample data behind the ReviewLink interface: for widget tests and `--dart-define=SAMPLE=true`.
import 'package:flutter/foundation.dart';

import '../protocol/models.dart';
import 'review_link.dart';

const _diff = '''diff --git a/Sources/AmbientCore/VoiceSync/VoiceWire.swift b/Sources/AmbientCore/VoiceSync/VoiceWire.swift
--- a/Sources/AmbientCore/VoiceSync/VoiceWire.swift
+++ b/Sources/AmbientCore/VoiceSync/VoiceWire.swift
@@ -41,9 +41,22 @@ enum VoiceFrame
     case voice(VoiceChunk)
     case transcript(String)
-    case end
+    case clipboard(ClipItem)
+    case end(epoch: UInt64)
 }
diff --git a/Sources/AmbientApp/ClipboardSync.swift b/Sources/AmbientApp/ClipboardSync.swift
--- /dev/null
+++ b/Sources/AmbientApp/ClipboardSync.swift
@@ -0,0 +1,3 @@
+final class ClipboardSync {
+    // Watches the pasteboard and sends changes over the voice link.
+}
''';

MacState sampleState(DateTime now) {
  return MacState(
    mac: 'Studio',
    mood: Mood.waiting,
    at: now,
    sessions: [
      AgentSession(
        id: 'claude:1',
        agent: 'claude',
        project: 'ambient',
        title: 'Run the task store tests',
        machine: 'Studio',
        state: Mood.waiting,
        since: now.subtract(const Duration(minutes: 4)),
        canMessage: true,
      ),
      AgentSession(
        id: 'codex:2',
        agent: 'codex',
        project: 'yaml-cafe',
        title: 'Tighten the pricing copy',
        machine: 'Studio',
        state: Mood.working,
        since: now.subtract(const Duration(minutes: 9)),
      ),
    ],
    asks: [
      Ask(
        id: 'ask-1',
        sessionId: 'claude:1',
        agent: 'claude',
        project: 'ambient',
        machine: 'Studio',
        headline: 'Approve a command',
        tool: 'Bash',
        hint: 'swift test --filter TaskStoreTests',
        showsAll: true,
        askedAt: now.subtract(const Duration(minutes: 4)),
        deadline: now.add(const Duration(seconds: 40)),
      ),
      Ask(
        id: 'ask-2',
        sessionId: 'codex:2',
        agent: 'codex',
        project: 'yaml-cafe',
        machine: 'devbox',
        headline: 'Answer a question · Ship it today?',
        tool: 'question',
        showsAll: true,
        askedAt: now.subtract(const Duration(minutes: 11)),
      ),
    ],
    reviews: [
      Review(
        id: 'rev-1',
        sessionId: 'claude:3',
        agent: 'claude',
        project: 'ambient',
        machine: 'Studio',
        title: 'Prune finished tasks after three days',
        finishedAt: now.subtract(const Duration(minutes: 22)),
        asked: 'Drop agent-made tasks three days after their last session.',
        did: 'Added a prune pass to TaskStore and settled stuck tasks on launch.',
        summarizer: 'Gemini 3.8 Flash through agy',
        added: 128,
        removed: 14,
        files: List.generate(
          6,
          (i) => FileChange('Sources/AmbientCore/Task$i.swift', 20, 2),
        ),
        checks: const Checks(state: CheckState.pass, passed: 214),
        risks: const [],
        diff: _diff,
        diffCut: false,
        canSendBack: true,
      ),
      Review(
        id: 'rev-2',
        sessionId: 'codex:4',
        agent: 'codex',
        project: 'ambient',
        machine: 'Studio',
        title: 'Shared clipboard between Macs',
        finishedAt: now.subtract(const Duration(minutes: 9)),
        asked: 'Share the clipboard between Studio and Daily over the voice sync link.',
        did: "Added a clipboard frame to the wire format and a watcher on each Mac. It didn't update the epoch check, which is why two tests fail.",
        summarizer: 'Gemini 3.8 Flash through agy',
        added: 61,
        removed: 7,
        files: const [
          FileChange('Sources/AmbientCore/VoiceSync/VoiceWire.swift', 38, 5),
          FileChange('Sources/AmbientApp/ClipboardSync.swift', 21, 0),
          FileChange('Sources/AmbientCore/VoiceSync/VoiceInbox.swift', 2, 2),
        ],
        checks: const Checks(
          state: CheckState.fail,
          passed: 212,
          failed: 2,
          failing: [
            'VoiceSyncTests.clipboardRoundTrip',
            'VoiceSyncTests.epochReset',
          ],
        ),
        risks: const [],
        diff: _diff,
        diffCut: false,
        canSendBack: true,
      ),
      Review(
        id: 'rev-3',
        sessionId: 'gemini:5',
        agent: 'gemini',
        project: 'ambient',
        machine: 'Studio',
        title: 'Move session store to SQLite',
        finishedAt: now,
        added: 402,
        removed: 318,
        files: const [
          FileChange('Sources/AmbientCore/SessionStore.swift', 402, 318),
        ],
        checks: const Checks(state: CheckState.running),
        risks: const ['Migration', 'New dependency'],
        diff: _diff,
        diffCut: false,
        canSendBack: false,
      ),
    ],
  );
}

/// A link that never leaves the device: requests succeed after a short delay and update the sample state.
class SampleLink extends ReviewLink {
  SampleLink({DateTime? now, this.delay = const Duration(milliseconds: 300)})
    : _state = sampleState(now ?? DateTime.now()),
      _lastSeen = now ?? DateTime.now();

  final Duration delay;
  MacState _state;
  final DateTime _lastSeen;

  @override
  LinkStatus get status => LinkStatus.online;

  @override
  MacState get state => _state;

  @override
  DateTime? get lastSeen => _lastSeen;

  @override
  String? get macName => _state.mac;

  @override
  Future<String?> pair(String link) async => null;

  @override
  Future<void> unpair() async {}

  ValueListenable<Outcome> _settle(void Function() apply) {
    final outcome = ValueNotifier<Outcome>(const Outcome.pending());
    Future<void>.delayed(delay, () {
      apply();
      outcome.value = const Outcome.done();
      notifyListeners();
    });
    return outcome;
  }

  MacState _with({List<Ask>? asks, List<Review>? reviews}) => MacState(
    mac: _state.mac,
    mood: _state.mood,
    at: _state.at,
    sessions: _state.sessions,
    asks: asks ?? _state.asks,
    reviews: reviews ?? _state.reviews,
  );

  @override
  ValueListenable<Outcome> answer(Ask ask, {required bool allow}) => _settle(
    () =>
        _state = _with(asks: _state.asks.where((a) => a.id != ask.id).toList()),
  );

  @override
  ValueListenable<Outcome> markReviewed(Review review) => _settle(
    () => _state = _with(
      reviews: _state.reviews.where((r) => r.id != review.id).toList(),
    ),
  );

  @override
  ValueListenable<Outcome> sendBack(Review review, String text) =>
      markReviewed(review);

  @override
  ValueListenable<Outcome> message(AgentSession session, String text) =>
      session.canMessage
      ? ValueNotifier(const Outcome.done())
      : ValueNotifier(
          const Outcome.failed("Ambient can't type into this chat."),
        );

  @override
  ValueListenable<Outcome> screenshot(AgentSession session) =>
      session.canMessage
      ? ValueNotifier(
          Outcome.done(
            null,
            null,
            '> Fixed the flaky test in checkout.spec.ts\n'
            '  Ran the suite: 142 passed.\n\n'
            '> _',
          ),
        )
      : ValueNotifier(const Outcome.failed("Ambient can't show this chat."));

  @override
  ValueListenable<Outcome> chat(AgentSession session) => ValueNotifier(
    const Outcome.done(null, null, null, [
      ChatLine(
        ChatRole.user,
        'The checkout test is flaky again. Can you fix it?',
      ),
      ChatLine(ChatRole.tool, 'Bash: Run the checkout tests'),
      ChatLine(ChatRole.tool, 'Read: web/checkout.spec.ts'),
      ChatLine(ChatRole.tool, 'Edit: web/checkout.spec.ts'),
      ChatLine(
        ChatRole.tool,
        'Bash: npx playwright test checkout --repeat-each 20',
      ),
      ChatLine(
        ChatRole.agent,
        'Fixed the flaky test in `checkout.spec.ts`: it waited on a timer '
        'instead of the network call.\n\n'
        '```ts\nawait page.waitForResponse("**/api/cart");\n```\n'
        'Ran the suite 20 times: 142 passed.',
      ),
    ]),
  );

  @override
  void refresh() => notifyListeners();
}
