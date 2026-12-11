# Phone and web (Ambient Review)

Id prefix: `PHN-`. Pairing a phone or browser with this Mac through a relay, the encryption between them, answering
permission prompts from the phone, finished turns as reviews, the optional Gemini summaries, and the relay itself.
The wire format is `phone/PROTOCOL.md`; the app is `phone/app`, the relay `phone/relay`.

Common setup for these cases, unless a case says otherwise:

- **Mac**: an Apple silicon Mac with Ambient running (a build that bundles `ambient-relay`), and Tailscale signed in
  with HTTPS certificates on for the tailnet. Settings › Agents › Phone › Reach this Mac through: *Tailscale*.
- **Relay (cases without Ambient)**: `cd phone/relay && PORT=8798 dart run bin/relay.dart`.
- **App**: `cd phone/app && flutter run -d chrome` (the web app), or the app on a phone, with Tailscale on and
  signed in to the same tailnet.
- Without the real Ambient, `phone/tool/fake-mac.swift` (build steps in `phone/README.md`) stands in for the Mac with
  Ambient's own `PhoneCrypto.swift`; it prints its pairing text as `PAIRING ambient-pair:v1?…`.
- Files on the Mac are under `~/.ambient/phone/`.

### PHN-001 · Pairing from the code links one device and keeps the Mac's key private

- **Priority:** P0
- **Type:** both
- **Covers:** `Sources/AmbientCore/Phone/PhoneIdentity.swift`, `Sources/AmbientCore/Phone/PhoneCrypto.swift`, `Sources/AmbientApp/Phone/PhoneLink.swift`, `Sources/AmbientApp/Settings/Panes/PhonePane.swift`
- **Automated by:** `PhoneCryptoTests.testVectorKeysAndProof`, `PhoneLinkCoreTests.testPairingOfferAcceptsOnlyItsOwnProof`, `PhoneLinkCoreTests.testPairingURIAndSocketURL`, `PhoneLinkCoreTests.testIdentityStoreKeepsOneIdentityPrivate`, `phone/app/test/e2e_fake_mac_test.dart`
- **Needs:** the relay running; the web app open

**Steps**

1. In Settings › Agents › Phone, click **Pair…**.
2. Click **Copy as Text**, paste it into the web app's pairing field and click **Pair with Mac**.
3. Run `ls -la ~/.ambient/phone/` and `python3 -m json.tool ~/.ambient/phone/identity.json | grep -c '"key"'`.
4. Paste the same text into a second browser profile and pair again.

**Expected**

- Step 1 shows a QR code, *Expires in 9:59* counting down, **Copy as Text** and **Cancel**. The Address row reads
  *Connected.*
- Within a few seconds of step 2 the app leaves the pairing screen for the queue, its notch pill reads the Mac's state,
  and Settings › Agents › Phone › Paired lists *Browser* with today's date. The QR code is gone.
- `identity.json` and `reviews.json` (once a review exists) are `-rw-------` inside a `drwx------` folder; one device
  key is listed.
- Step 4 fails: the code is spent. The app says *Your Mac didn't answer. Check that Ambient is open and the code is
  fresh.* and nothing is added under Paired.

### PHN-002 · Messages are sealed for one device and can't be moved

- **Priority:** P0
- **Type:** automated
- **Covers:** `Sources/AmbientCore/Phone/PhoneCrypto.swift`, `Sources/AmbientCore/Phone/PhoneProtocol.swift`
- **Automated by:** `PhoneCryptoTests.testVectorSealAndOpen`, `PhoneCryptoTests.testMovedMessageDoesNotOpen`, `PhoneCryptoTests.testBase64URLRoundTrip`, `phone/app/test/crypto_vector_test.dart`
- **Needs:** nothing

**Steps**

1. Run `swift test --filter PhoneCryptoTests` and, in `phone/app`, `flutter test test/crypto_vector_test.dart`.

**Expected**

- Both pass with the same fixed vector: the same public keys, session key, pairing proof and sealed bytes in CryptoKit
  and in Dart.
- A message sealed for one device, kind or sender doesn't open as another.

### PHN-003 · A prompt answered on the phone settles on the Mac

- **Priority:** P0
- **Type:** both
- **Covers:** `Sources/AmbientApp/Phone/PhoneLink.swift`, `Sources/AmbientCore/Phone/PhoneProtocol.swift`
- **Automated by:** `PhoneLinkCoreTests.testDecodesRequests`, `PhoneLinkCoreTests.testRejectsMalformedRequests`, `PhoneLinkCoreTests.testStateListsAsksAndOldestReviewsFirst`, `phone/app/test/e2e_fake_mac_test.dart`
- **Needs:** a paired device (PHN-001); Answer prompts on in Settings › Appearance › Notch; Claude Code

**Steps**

1. Turn the island off (Settings › Appearance › Notch) and switch to another app than the terminal.
2. In a Claude Code session, ask it to run `ls` in a folder where it must ask first.
3. In the app, tap **Allow once** on the prompt card.
4. Repeat steps 2–3 and tap **Deny**.
5. Repeat step 2 and answer nothing for a minute.

**Expected**

- The prompt card appears in the app within a second or two: *Approve a command*, the command in the mono box, the
  agent, project and Mac, and a thin amber bar for the time left (up to a minute while a phone is paired, even with
  the island off).
- After step 3 the buttons show a spinner, then the card leaves; Claude Code runs the command without asking in the
  terminal.
- After step 4 Claude Code reports the user denied it from Ambient.
- After step 5 the card leaves the app and Claude Code asks in the terminal as usual. Ambient never answers by itself.
- Answering a prompt that already went back shows *This prompt already went back to the agent.*

### PHN-004 · A finished turn in a git project becomes a review

- **Priority:** P1
- **Type:** both
- **Covers:** `Sources/AmbientCore/Phone/PhoneReviews.swift`, `Sources/AmbientApp/Phone/PhoneLink.swift`
- **Automated by:** `PhoneLinkCoreTests.testReviewsAFinishedTurnInARealRepository`, `PhoneLinkCoreTests.testParsesNumstatAndRenames`, `PhoneLinkCoreTests.testCutsDiffAtAFileBoundary`, `PhoneLinkCoreTests.testFlagsRisks`, `PhoneLinkCoreTests.testReviewBookKeepsOnePerSessionAndAtMostFifty`
- **Needs:** a paired device; a git project; Claude Code or Codex

**Steps**

1. In the project, ask the agent to edit one tracked file, commit, then create a new file without committing.
2. When the turn finishes, open *Ready to review* in the app and tap the review.
3. Tap a file to open its diff, then go back and tap **Mark reviewed**.
4. Ask the agent to change `package-lock.json` (or another lockfile) and a file under a `migrations/` folder.
5. In a folder that isn't a git repository, run a turn that changes a file.

**Expected**

- Step 2: one review titled with the session's title, *N files*, green and red line counts that include the commit,
  the edit and the new file, and the diff of each. No check chip: tests aren't run yet (`checks` is `none`).
- Step 3: the diff shows the hunk header and added and removed lines; the review leaves the queue on Mark reviewed
  and stays gone after quitting and reopening Ambient.
- Step 4: the review's chip reads *Migration · New dependency*.
- Step 5: no review.
- A second turn in the same session replaces its earlier review rather than adding another.

### PHN-005 · Gemini summaries are off until turned on, and only then send the diff

- **Priority:** P1
- **Type:** both
- **Covers:** `Sources/AmbientCore/Phone/ReviewSummarizer.swift`, `Sources/AmbientApp/Settings/Panes/PhonePane.swift`
- **Automated by:** `PhoneLinkCoreTests.testParsesAgySummaries`
- **Needs:** a paired device; Antigravity's `agy` installed (`~/.local/bin/agy`) and signed in

**Steps**

1. With *Summarize with Gemini* off (the default), finish a turn that changes a file and open its review.
2. Turn *Summarize with Gemini* on in Settings › Agents › Phone and finish another turn.
3. Uninstall or rename `~/.local/bin/agy` and reopen Settings › Agents › Phone.

**Expected**

- Step 1: the review has no *You asked* / *It did* and no agy process runs (`pgrep -fl agy` shows none).
- Step 2: within about a minute the review gains *You asked* and *It did* in plain sentences and *Summary by Gemini
  3.8 Flash through agy*. The diff is the only project content sent.
- Step 3: the toggle is disabled with *Needs Antigravity's agy command.*

### PHN-006 · The relay routes only what each side may send, and keeps nothing readable

- **Priority:** P0
- **Type:** automated
- **Covers:** `phone/relay/lib/relay.dart`, `phone/relay/lib/src/envelope.dart`, `phone/relay/lib/src/room.dart`, `phone/relay/bin/relay.dart`
- **Automated by:** `phone/relay/test/relay_test.dart`
- **Needs:** the Dart SDK

**Steps**

1. In `phone/relay`, run `dart test`.
2. Run the relay and `curl -s http://127.0.0.1:8798/healthz` and `curl -s -o /dev/null -w '%{http_code}' 'http://127.0.0.1:8798/v1/rooms/bad?as=mac'`.

**Expected**

- All tests pass, covering: routing by recipient, the latest state kept per device for 24 hours and sent on connect,
  up to 100 messages queued for an offline Mac for 10 minutes, 1 MiB and 20-frames-a-second limits, and the direction
  rules (only the Mac sends state; devices only talk to the Mac).
- `healthz` answers `ok`; the bad room answers `400`.
- The relay's log shows one line per connect and disconnect with the room cut to 6 characters, and never an envelope.

### PHN-007 · The app shows the state offline and catches up

- **Priority:** P2
- **Type:** both
- **Covers:** `Sources/AmbientApp/Phone/PhoneLink.swift`
- **Automated by:** `phone/app/test/relay_link_test.dart`
- **Needs:** a paired device

**Steps**

1. With the app open, stop the relay for two minutes, then start it again.
2. Quit Ambient, open the app, then open Ambient again.

**Expected**

- Step 1: after 90 seconds without a state the notch pill turns gray and says the Mac is offline with the last time
  seen; within 30 seconds of the relay coming back the queue is current again, without re-pairing.
- Step 2: the app shows the last state the relay kept, then updates once Ambient reconnects.

### PHN-008 · Ambient runs the relay and publishes it on the tailnet

- **Priority:** P0
- **Type:** both
- **Covers:** `Sources/AmbientCore/Phone/Tailscale.swift`, `Sources/AmbientApp/Phone/RelayHost.swift`, `Sources/AmbientApp/Settings/Panes/PhonePane.swift`, `Resources/AmbientRelay.entitlements`
- **Automated by:** `PhoneTailscaleTests.testReadyWhenRunningWithCertificates`, `PhoneTailscaleTests.testNeedsHTTPSWhenTheTailnetHasNoCertificates`, `PhoneTailscaleTests.testNotRunningWhenLoggedOutOrStopped`, `PhoneTailscaleTests.testServeTouchesOnlyAmbientsPath`, `PhoneTailscaleTests.testReadsTheRelaysPort`
- **Needs:** a phone (or second computer) on the same tailnet

**Steps**

1. Run `tailscale serve status` and note what's there.
2. In Settings › Agents › Phone, choose *Tailscale* and click **Pair…**.
3. Run `tailscale serve status`, `lsof -nP -iTCP -sTCP:LISTEN | grep ambient-r` and `curl -s https://<mac>.<tailnet>.ts.net/ambient/healthz` from another device on the tailnet.
4. Pair the phone from the code (PHN-001) with Wi-Fi off on the phone, over cellular.
5. Quit Ambient and run `pgrep -fl ambient-relay`; open Ambient again.
6. Forget the device, then run `tailscale serve status`.
7. Sign out of Tailscale on the Mac and click **Try Again**.

**Expected**

- Step 2: the Tailscale row reads *Starting…*, then *Published at <mac>.<tailnet>.ts.net* and *Serving at …/ambient*
  once connected; the QR code appears.
- Step 3: the earlier mounts are unchanged and one more is listed, `/ambient` proxying to `http://127.0.0.1:47878`
  (or the port it settled on); the relay listens on 127.0.0.1 only; `healthz` answers `ok` over HTTPS.
- Step 4: pairing and prompts work over cellular: nothing but Tailscale is needed.
- Step 5: no relay process is left after quitting; after reopening, the paired phone reconnects at the same address.
- Step 6: the `/ambient` mount is gone and everything else in `tailscale serve status` is as in step 1.
- Step 7: *Sign in to Tailscale on this Mac.* and nothing is served. Without HTTPS certificates on the tailnet it reads
  *Turn on HTTPS certificates for your tailnet: Tailscale's admin console › DNS.*; on an Intel Mac, *The phone relay
  needs an Apple silicon Mac for now. Use a custom relay instead.*

**Known gap:** sending a review back to the agent isn't built: **Send back** answers *Sending back isn't available
yet. Open it on your Mac.*

**Known gap:** push notifications while the app is closed aren't built; the app is current only once opened.

### PHN-009 · Scanning the code with the phone's camera opens the web app and pairs it

- **Priority:** P1
- **Type:** both
- **Covers:** `Sources/AmbientCore/Phone/PhoneIdentity.swift`, `Sources/AmbientApp/Phone/PhoneLink.swift`, `Sources/AmbientApp/Settings/Panes/PhonePane.swift`, `Sources/AmbientApp/Preferences.swift`
- **Automated by:** `PhoneLinkCoreTests.testQRCodeOpensTheWebAppWithTheCodeAfterTheHash`, `phone/app/test/pairing_link_test.dart`, `phone/app/test/pair_screen_test.dart`
- **Needs:** the web app hosted over HTTPS (for example `flutter build web --base-href /review/`, served at a path
  your phone can reach); an iPhone or Android phone on the tailnet

**Steps**

1. In Settings › Agents › Phone, type the web app's address (`https://…/review/`) in **Web app** and press Return.
2. Click **Pair…** and scan the QR code with the phone's camera app.
3. Look at the address bar in the browser that opens, then reload the page.
4. Clear **Web app** and click **Pair…** again.

**Expected**

- Step 1: the row reads *The QR code opens it.*; an address without `https://` reads *Use an https:// address.* and
  the QR code stays the bare code.
- Step 2: the camera offers to open the web app; it opens with the code filled in and pairs without a tap, then shows
  *Your agents*. An expired or used code shows *Your Mac didn't answer…* under **Pair with Mac**.
- Step 3: the address is the web app's alone, with nothing after `#`; reloading doesn't pair again.
- Step 4: the QR code holds the bare `ambient-pair:v1?…` code again, for the Ambient Review app to scan.

### PHN-010 · A message from the phone is typed into the chat on the Mac

- **Priority:** P0
- **Type:** both
- **Covers:** `Sources/AmbientApp/Phone/ChatDelivery.swift`, `Sources/AmbientCore/Phone/ProcessListing.swift`, `Sources/AmbientApp/Focus/Focuser.swift`, `Sources/AmbientApp/Phone/PhoneLink.swift`, `Sources/AmbientCore/Phone/PhoneProtocol.swift`
- **Automated by:** `PhoneLinkCoreTests.testDecodesMessagesForAChat`, `PhoneLinkCoreTests.testReadsTheTerminalsForegroundProcesses`, `PhoneLinkCoreTests.testOnlyChatsTheMacCanReachCanBeMessagedOrSentBack`, `phone/app/test/chat_message_test.dart`
- **Needs:** a paired phone (PHN-001); Accessibility on for Ambient; a Claude Code chat in Terminal or iTerm2, one in
  tmux, and one in the Claude desktop app

**Steps**

1. On the phone, open **Your agents** and look at **Chats**.
2. Copy something to the Mac's clipboard. Tap the Terminal chat, write `say hello` and tap **Send**. Don't touch the Mac.
3. Repeat for the tmux chat and the Claude app chat, and once while the agent in a terminal chat is busy.
4. In a terminal chat, quit the agent (`/exit`) so the tab shows a shell, then send a message to it from the phone
   before Ambient notices it ended.
5. Send a message while moving the Mac's mouse.
6. On a review whose chat is still open, tap **Send back**, write a note and send it.
7. Turn Accessibility off for Ambient and look at **Chats** again.

**Expected**

- Step 1: every chat on this Mac is listed with its agent and state; chats Ambient can type into show a speech
  bubble, the others a Mac icon and *Ambient can't type into this chat. Open it on your Mac.* when tapped.
- Step 2: the chat comes to the front, the message appears in it and is sent; the phone shows *Sent to …*; the
  clipboard holds what you copied, not the message.
- Step 3: the tmux message arrives without the pane coming to the front; the Claude app opens that chat and sends it;
  a busy agent queues it as typed input.
- Step 4: nothing is typed into the shell; the phone shows *The agent isn't in front in its terminal, so nothing was
  typed.*
- Step 5: *Someone is using this Mac right now. Try again in a few seconds.*, and nothing is typed.
- Step 6: the note is typed into the chat and the review leaves the queue.
- Step 7: only tmux chats can still be messaged.

**Known gap:** chats in editors (VS Code, Cursor) come to the front by window title; the message goes wherever that
window's keyboard focus is, which may not be the agent's chat box.

### PHN-011 · A chat's latest messages show on the phone, read from its transcript

- **Priority:** P1
- **Type:** both
- **Covers:** `Sources/AmbientCore/Phone/ChatTranscript.swift`, `Sources/AmbientApp/Phone/PhoneLink.swift`, `Sources/AmbientCore/Phone/PhoneProtocol.swift`
- **Automated by:** `ChatTranscriptTests.testReadsAClaudeChatWithoutTheAgentsOwnNotes`, `ChatTranscriptTests.testReadsACodexRollout`, `ChatTranscriptTests.testAgentsWithoutATranscriptHereGiveNothing`, `ChatTranscriptTests.testReadsOnlyTheEndOfABigTranscriptAndKeepsUnderTheFrameLimit`, `ChatTranscriptTests.testDecodesChatRequestsAndCarriesTheLinesBack`
- **Needs:** a paired device (PHN-001); a Claude Code or Codex session with a few turns

**Steps**

1. In the app, under **CHATS**, open the Claude Code session.
2. On the Mac, send that session one more prompt and wait for its answer.
3. Open a chat from an agent other than Claude Code or Codex.

**Expected**

- Step 1: the chat shows its latest messages, oldest first: what you asked, the agent's answers and the tools it ran,
  without the agent's own notes. A message box for that agent sits at the bottom.
- Step 2: the new prompt and answer appear on the phone while the chat is open, without reopening it.
- Step 3: no messages are shown for that agent, and nothing is made up in their place.

### PHN-012 · See the window: a picture of the chat's window on the Mac, or a tmux pane's text

- **Priority:** P1
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Phone/WindowShot.swift`, `Sources/AmbientApp/Phone/ChatDelivery.swift`, `Sources/AmbientCore/Phone/PhoneProtocol.swift`
- **Automated by:** `PhoneLinkCoreTests.testDecodesScreenshotRequestsAndCarriesThePictureBack`
- **Needs:** a paired device (PHN-001); a chat in a terminal window and one in a tmux pane

**Steps**

1. Turn Screen Recording off for Ambient (System Settings › Privacy & Security). In the app, open a chat and tap
   **See the window**.
2. Turn Screen Recording on for Ambient. Leave the Mac alone for 3 seconds, then tap **See the window** again.
3. While typing on the Mac, tap **Take again**.
4. Open the tmux chat and tap **See the window**.

**Expected**

- Step 1: the phone shows *Allow Screen Recording for Ambient: Settings › Agents › Phone on your Mac.* and no picture.
- Step 2: the chat comes to the front on the Mac, and **Window on the Mac** shows that one window, nothing else on the
  screen.
- Step 3: no picture is taken; the phone shows *Someone is using this Mac right now. Try again in a few seconds.*
- Step 4: the phone shows the pane's text instead of a picture.
