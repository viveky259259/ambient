# 01 · The relay

Build the relay described in phone/PROTOCOL.md ("Envelopes (what the relay sees)") as the Dart package in
`phone/relay`. It never decrypts anything: it routes envelopes between a Mac and its devices.

## Files

- `phone/relay/pubspec.yaml`: add `shelf`, `shelf_web_socket`, `web_socket_channel`; dev: `test`.
  Package name `ambient_relay`, description "Routes Ambient's end-to-end encrypted messages between a Mac and its phones."
- `phone/relay/lib/relay.dart` (replace the template): a `Relay` class with `Handler get handler` (shelf) and a
  `Clock` you can replace in tests. Split it into small files under `lib/src/` if it grows past ~250 lines
  (for example `envelope.dart` for validation, `room.dart` for routing and caches).
- `phone/relay/bin/relay.dart` (replace the template): serves the handler on `PORT` (default 8787) and
  `0.0.0.0`; logs one line per connect and disconnect (room id cut to 6 characters, role), never envelope contents.
- `phone/relay/Dockerfile`: two-stage `dart compile exe`, runs as a non-root user, `EXPOSE 8787`.
- `phone/relay/test/relay_test.dart`: tests against a real server on an ephemeral port (`shelf_io.serve` on port 0).
- Delete the template's `lib/relay.dart` contents and `test/relay_test.dart` contents first; keep the names.

## Behavior (all of it must be tested)

1. `GET /healthz` → 200 `ok`.
2. `GET /v1/rooms/<room>?as=<role>` upgrades to a WebSocket. `room` is 22 base64url characters (16 bytes);
   `as` is `mac` or 43 base64url characters (a 32-byte key). Anything else → 400 before upgrading.
3. Envelope validation: JSON object, `v == 1`, `kind` in `hello|state|msg`, `from` equals the socket's `as`,
   `to` is `mac` or a 43-character key; `hello` needs `proof` and may have `name` (≤ 64 chars); `state`/`msg` need
   `n` (16 base64url chars) and `c` (non-empty). Invalid → close the socket with code 4400.
4. Routing: deliver to every open socket in the room whose `as` equals `to`. `hello` is always delivered to `mac`.
   Several sockets may share a role (a browser tab and a phone may both be the same device; reconnects overlap).
5. `state` cache: the latest `state` envelope per (room, recipient) is kept for 24 h and sent first when that
   recipient connects. A newer one replaces it.
6. Offline Mac queue: `msg` and `hello` envelopes to `mac` while no Mac socket is open are queued, at most 100 per
   room, each for 10 minutes, and flushed in order when the Mac connects. Older ones are dropped first.
7. Limits: frame over 1 MiB → close 4413; more than 20 frames per second on one socket → close 4429.
8. Rooms with no sockets, no cache and no queue are forgotten. Expired cache and queue entries are removed by a
   sweep every 60 s (driven by the clock in tests).
9. Server-side ping every 25 s so proxies keep sockets open.

## Acceptance

- `phone/tool/gate.sh relay` is green (the gate uses falcon's `recommended` preset).
- Tests cover each numbered behavior above, including: the state cache delivered on connect; the offline queue
  flushed in order and capped at 100; expiry with a fake clock; a device can't send as `mac`; oversize and
  flood closes.
