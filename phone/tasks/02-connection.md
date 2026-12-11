# 02 · The app's connection to the Mac

Implement `ReviewLink` (phone/app/lib/link/review_link.dart) over the relay: pairing, the encrypted socket,
reconnects and requests. Use only phone/app/lib/protocol/ for crypto, payloads and the pairing link; don't change
those files or review_link.dart. Don't touch screens, main.dart or pubspec.yaml (the packages you need are there:
cryptography, web_socket_channel, shared_preferences).

## Files

- `phone/app/lib/link/device_store.dart`: saves and loads, with shared_preferences, the device's X25519 seed
  (32 bytes, b64url) and the paired Mac: relay URL, room, Mac public key, Mac name. Behind a small abstract class so
  tests can use an in-memory store.
- `phone/app/lib/link/relay_link.dart`: `class RelayLink extends ReviewLink`. Takes a `DeviceStore`, a socket
  factory (`WebSocketChannel Function(Uri)`, default `WebSocketChannel.connect`) and a clock, so tests can run
  without a network.
- `phone/app/test/relay_link_test.dart`: tests with a fake socket that plays the Mac, using `PhoneCrypto` with the
  Mac's private key, so the whole encrypted exchange is exercised.

## Behavior

1. **Start**: load the store. No Mac → `unpaired`. A Mac → derive the session key, connect, `connecting`.
2. **Pair** (`pair(text)`): parse with `PairingLink.parse` (bad text → return "That isn't an Ambient pairing code.").
   Make a key pair if the device has none. Connect to `link.socketFor(devicePublic)`; send
   `{"v":1,"kind":"hello","from":<devicePublic>,"to":"mac","proof":<b64u proof>,"name":<device name>}`.
   Wait up to 20 s for the first `state` envelope that opens with the derived key: then save the Mac and return null.
   Timeout → return "Your Mac didn't answer. Check that Ambient is open and the code is fresh." and keep nothing.
   Device name: "Phone" on Android or iOS, "Browser" on the web (use `kIsWeb` / `defaultTargetPlatform`).
3. **Receiving**: `state` envelopes from `mac` to this device → open with AAD (`mac`, devicePublic, `state`),
   parse `MacState`, set `online`, record `lastSeen`, notify. `msg` envelopes → a `result` payload settles the
   request whose id equals `re`. Anything that fails to open or parse is ignored (log with `debugPrint`, no
   contents).
4. **Requests**: `answer`, `markReviewed`, `sendBack`, `refresh` build payloads with `Requests`, seal them as
   `msg` from devicePublic to `mac`, and return a `ValueNotifier<Outcome>` that settles on the Mac's `result`
   (`ok` → `Outcome.done(message)`, else `Outcome.failed(message)`), or `Outcome.failed("Your Mac didn't answer.")`
   after 15 s. Optimistically hide an answered ask or a reviewed review from `state` until the next state arrives.
5. **Liveness**: no state for 90 s, or the socket closes → `offline`. Reconnect with backoff 1, 2, 4, 8, 16, 30 s
   (capped), reset after a successful state. Send `refresh` right after each reconnect.
6. **Unpair**: close the socket, clear the store (keep the device seed), `unpaired`.
7. `dispose` closes the socket and cancels timers.

## Acceptance

- `phone/tool/gate.sh app` is green.
- Tests: pairing success (hello has a valid proof the fake Mac verifies with `PhoneCrypto.pairingProof`),
  pairing timeout, bad pairing text, receiving a state, a request settled by a result, a request timing out,
  a tampered envelope ignored, offline after 90 s of silence with a fake clock, reconnect backoff, unpair.
