# Ambient Review

Answer your coding agents' prompts and review what they finished, from your phone or a browser.

| Folder | What |
| --- | --- |
| `app/` | The Flutter app: iOS, Android and web from one codebase |
| `relay/` | The Dart relay that passes sealed messages between a Mac and its devices |
| `../Sources/AmbientCore/Phone/`, `../Sources/AmbientApp/Phone/` | Ambient's side: pairing, reviews, the socket |
| `PROTOCOL.md` | The wire format and the encryption. Start here |
| `DESIGN.md` | Tokens and screens, from the Paper file |
| `LOOP.md` | How it's built: agy writes tasks, falcon and tests gate them, graft lands them |
| `tasks/` | The task specs agy builds from |
| `tool/` | `gate.sh`, `agy-task.sh`, and `fake-mac.swift` for end-to-end tests |

## Try it on one Mac

```bash
# 1. the relay
cd phone/relay && dart run bin/relay.dart            # listens on :8787
```

```bash
# 2. a stand-in for Ambient (uses Ambient's own crypto, touches nothing of the real app)
cp phone/tool/fake-mac.swift phone/.loop/main.swift
swiftc -O Sources/AmbientCore/Phone/PhoneCrypto.swift phone/.loop/main.swift -o phone/.loop/fake-mac
phone/.loop/fake-mac ws://127.0.0.1:8787              # prints PAIRING ambient-pair:v1?…
```

```bash
# 3. the app, in a browser; paste the pairing text
cd phone/app && flutter run -d chrome
```

With the real Ambient: Settings › Agents › Phone, set the relay address, click Pair…, and scan the code with the
app. Prompts reach the phone only when Answer prompts is on (Appearance › Notch), and only from Claude Code and
Codex, whose hooks can take an answer.

## Deploying the relay

`relay/Dockerfile` builds a small native binary. Any host that keeps WebSockets open works (Fly.io, Cloud Run with
session affinity, a VPS behind Caddy). Put it behind TLS and use the `wss://` address in Ambient.

## Not built yet

- Sending a review back to the agent as a new prompt (the app shows the button only when the Mac says it can).
- Running the project's tests after a turn: `checks` is always `none` for now.
- Push notifications when the app is closed. The relay keeps the latest state, so the app is current the moment
  it opens.
