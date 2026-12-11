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
# 1. the relay (Ambient runs it for you; this is for testing without Ambient)
cd phone/relay && PORT=8798 dart run bin/relay.dart  # 8787 by default
```

```bash
# 2. a stand-in for Ambient (uses Ambient's own crypto, touches nothing of the real app)
cp phone/tool/fake-mac.swift phone/.loop/main.swift
swiftc -O Sources/AmbientCore/Phone/PhoneCrypto.swift phone/.loop/main.swift -o phone/.loop/fake-mac
phone/.loop/fake-mac ws://127.0.0.1:8798              # prints PAIRING ambient-pair:v1?…
```

```bash
# 3. the app, in a browser; paste the pairing text
cd phone/app && flutter run -d chrome
```

## How a phone reaches the Mac: Tailscale

Each Mac runs its own relay. Ambient starts the relay it bundles (`Contents/Helpers/ambient-relay`) on
`127.0.0.1` and publishes it on your tailnet with `tailscale serve`, at `https://<mac>.<tailnet>.ts.net/ambient`.
Only your own devices can reach it, Tailscale gives it a real certificate, and there's no shared server to run or
pay for: every Mac carries its own load.

What you need:

- Tailscale on the Mac, signed in, with **HTTPS certificates** turned on for the tailnet (admin console › DNS).
- Tailscale on the phone (or the computer running the web app), signed in to the same tailnet.
- An Apple silicon Mac: Dart can't build the relay for Intel from Apple silicon yet. Intel Macs can use a relay you
  run (below).

Then: Settings › Agents › Phone › **Pair…**, and scan the code with the app (or paste it into the web app). Ambient
adds only its own `/ambient` mount to `tailscale serve`, next to whatever you serve already, and removes it when you
forget your last device. Prompts reach the phone only when Answer prompts is on (Appearance › Notch), and only from
Claude Code and Codex, whose hooks can take an answer.

To pair a phone with just its camera: the relay also serves the web app, built into Ambient.app, at
`https://<mac>.<tailnet>.ts.net/ambient/`, so it's up whenever the relay is (a device is paired, or a code is
showing). The QR code holds `https://…/ambient/#ambient-pair:v1?…`: the camera opens the web app, which reads the code
after `#`, takes it out of the address bar and pairs. The part after `#` never reaches the server. To use a copy you
host yourself (`flutter build web --base-href /review/`, then any static host over HTTPS), type its address in
Settings › Agents › Phone › **Web app**. The Ambient Review app also reads these links.

## Or a relay you run

Settings › Agents › Phone › Reach this Mac through › **A relay you run**, and give its `wss://` address.
`relay/Dockerfile` builds a small native binary; any host that keeps WebSockets open works (Fly.io, Cloud Run with
session affinity, a VPS behind Caddy). The relay serves under any path prefix, and these environment variables set it
up: `PORT` (0 picks a free one), `HOST` (`127.0.0.1` to keep it local), `RELAY_EXIT_ON_EOF=1` (exit when standard
input closes, as when Ambient runs it).

## Not built yet

- Sending a review back to the agent as a new prompt (the app shows the button only when the Mac says it can).
- Running the project's tests after a turn: `checks` is always `none` for now.
- Push notifications when the app is closed. The relay keeps the latest state, so the app is current the moment
  it opens.
