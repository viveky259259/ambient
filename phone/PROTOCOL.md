# Ambient phone protocol, version 1

How Ambient on a Mac, the relay, and the phone or web app talk. Ambient and the app encrypt everything end to end;
the relay sees which room a message belongs to, who it's for, its size and when it was sent, and nothing else.

```
Ambient.app (Mac) ──wss──▶ relay ◀──wss── Ambient Review (phone, web)
        └──────────── end-to-end encrypted ────────────┘
```

## Identities and pairing

- The Mac has an X25519 key pair (`macKey`) and a **room**: 16 random bytes, written base64url without padding.
  The room is the relay address of that Mac. It's a secret in the sense that only paired devices learn it.
- Each device (phone, browser) makes its own X25519 key pair (`deviceKey`) the first time it pairs, and keeps it.
- Settings › Phone on the Mac shows a QR code for this URI, valid for 10 minutes and for one device:

  ```
  ambient-pair:v1?relay=<wss URL, percent-encoded>&room=<room>&mac=<macKey public, b64url>&token=<16 random bytes, b64url>&name=<Mac name, percent-encoded>
  ```

  The web app takes the same text pasted into a field.
- The device connects to the relay and sends a `hello` envelope (below) whose `proof` is
  `HMAC-SHA256(key: token, message: devicePublic ‖ roomBytes)`, base64url. The Mac checks it in constant time,
  remembers the device's public key and name, forgets the token, and answers with an encrypted `state`.
- A Mac forgets a device when you remove it in Settings › Phone. Its messages are then dropped.

## Keys

For each (Mac, device) pair both sides derive the same 32-byte key:

```
shared = X25519(own private, other public)
key    = HKDF-SHA256(ikm: shared, salt: roomBytes, info: "ambient-phone v1" ‖ macPublic ‖ devicePublic, length: 32)
```

Messages are sealed with **ChaCha20-Poly1305** (IETF, 12-byte nonce, 16-byte tag). Every message takes a fresh
random nonce. `c` is the ciphertext followed by the tag. The additional authenticated data is the UTF-8 of
`from + "\n" + to + "\n" + kind`, so the relay can't move a message to another recipient or change its kind.

`phone/app/test/crypto_vector_test.dart` and `Tests/AmbientCoreTests/PhoneCryptoTests.swift` check one fixed vector
on both sides, so the two implementations can't drift apart.

## Envelopes (what the relay sees)

One JSON object per WebSocket text frame, at most 1 MiB.

| Field | Meaning |
| --- | --- |
| `v` | `1` |
| `kind` | `hello`, `state` or `msg` |
| `from` | `mac`, or the sending device's public key (b64url) |
| `to` | `mac`, or the receiving device's public key (b64url) |
| `n` | nonce, b64url (absent on `hello`) |
| `c` | sealed payload, b64url (absent on `hello`) |
| `proof`, `name` | `hello` only |

Connecting: `GET <relay>/v1/rooms/<room>?as=<mac | device public key>` upgraded to a WebSocket. `<relay>` may
include a path: Ambient's own relay is `wss://<mac>.<tailnet>.ts.net/ambient`, published with `tailscale serve`, and
the relay answers with or without that prefix.

The relay:

- forwards each envelope to the open sockets in the room whose `as` equals `to` (`hello` always goes to `mac`);
- keeps the **latest `state` envelope for each recipient**, for 24 hours, and sends it as soon as that recipient
  connects, so a phone that was asleep sees the queue at once;
- queues up to 100 `msg` envelopes for a Mac that's offline, for 10 minutes, then drops them;
- closes a socket that sends a malformed envelope, a frame over 1 MiB, or more than 20 frames a second;
- answers `GET /healthz` with `ok`;
- keeps no other data and logs no envelope contents.

## Payloads (inside `c`)

JSON, UTF-8. Every payload has `type` and `id` (a UUID the sender makes).

### Mac → device

`state`, sealed into a `state` envelope, sent on connect, on every change (at most every 2 s, and only when it changed), and every 30 s. It stays under 80 KB: long file lists keep their biggest changes, and diffs share what is left:

```json
{
  "type": "state", "id": "…", "at": "2026-11-24T09:41:00Z",
  "mac": "Studio",
  "mood": "waiting",
  "sessions": [
    {"id": "claude:abc", "agent": "claude", "project": "ambient", "title": "Prune finished tasks",
     "machine": "Studio", "state": "working", "since": "2026-11-24T09:30:00Z",
     "canMessage": true}
  ],
  "asks": [
    {"id": "…", "sessionId": "claude:abc", "agent": "claude", "project": "ambient", "machine": "Studio",
     "headline": "Approve a command", "tool": "Bash", "hint": "swift test --filter TaskStoreTests",
     "showsAll": true, "askedAt": "…", "deadline": "…"}
  ],
  "reviews": [
    {"id": "…", "sessionId": "codex:def", "agent": "codex", "project": "ambient", "machine": "Studio",
     "title": "Shared clipboard between Macs", "finishedAt": "…",
     "asked": "Share the clipboard…", "did": "Added a clipboard frame…", "summarizer": "Gemini 4 Neon through agy",
     "added": 61, "removed": 7,
     "files": [{"path": "Sources/AmbientCore/VoiceSync/VoiceWire.swift", "added": 38, "removed": 5}],
     "checks": {"state": "fail", "passed": 212, "failed": 2, "failing": ["VoiceSyncTests.clipboardRoundTrip"]},
     "risks": ["Migration", "New dependency"],
     "diff": "diff --git a/… (unified, at most 256 KB, cut at a file boundary; a state's diffs share 512 KB)",
     "diffCut": false,
     "canSendBack": true}
  ]
}
```

- `state` (session) and `mood` take the values `idle`, `working`, `waiting`, `done`, `error`.
- `agent` takes Ambient's agent names: `claude`, `codex`, `gemini`, `antigravity`, `cursor`, `copilot`,
  `opencode`, `custom`.
- `checks.state` is `pass`, `fail`, `running` or `none`. `asked`, `did` and `summarizer` may be absent while the
  summary is being written.
- `reviews` lists finished turns not yet marked reviewed, oldest first, at most 50.

`result`, in a `msg` envelope, answers a device's request: `{"type":"result","id":"…","re":"<request id>","ok":true,"message":"…"}`.

### Device → Mac (`msg` envelopes)

| `type` | Fields | Mac does |
| --- | --- | --- |
| `answer` | `ask`, `answer`: `allow` or `deny` | Settles the prompt as if clicked on the island. Late answers get `ok: false` |
| `reviewed` | `review` | Drops it from `reviews` |
| `message` | `session` (a session's `id`), `text` (at most 2,000 characters) | Types `text` into that chat on the Mac and presses Return, where it can (`canMessage`); `ok: false` with the reason otherwise |
| `sendBack` | `review`, `text` (at most 2,000 characters) | Types `text` into the review's chat, as `message` does (`canSendBack`), and marks the review done |
| `chat` | `session` | Answers with `lines`: the chat's latest messages, oldest first, read from the end of its agent's transcript (Claude Code and Codex). `ok: false` for other agents |
| `screenshot` | `session` | Brings the chat to the front and answers with `image` (a JPEG of its window, base64, at most 450 KB) or, for a tmux pane, `text`. Needs Screen Recording; refuses when someone used the Mac in the last 3 s |
| `refresh` | none | Sends `state` now |

A `chat` line is `{"role":"user"|"agent"|"tool","text":"…","at":<ms since 1970, optional>}`. Only what the person
typed and what the agent answered or ran are sent: notes the agent's app wrote for itself (meta lines, side chains,
text wrapped in a tag such as `<system-reminder>`) and thinking are left out. A line carries at most 6,000
characters, and the oldest lines are dropped until all of them take at most 300 KB as JSON, so a result still fits
one relay frame after sealing.

How the Mac types a message: into the chat's tmux pane when it has one; otherwise it brings the chat to the front
(the same way the island opens it), checks that the chat's app is in front, pastes and presses Return, then puts the
clipboard back. It refuses rather than guess: when the agent isn't the foreground process of its terminal (so a
message never lands in a shell), when the app didn't come to the front, or when someone used the Mac in the last 3 s.
`canMessage` is true for local chats with a way back to them, and, outside tmux, needs Accessibility for Ambient.

Ambient never answers a prompt by itself. A prompt nobody answers in time goes back to the agent, as it does
from the island.
