# Dictation

Id prefix: `DCT-`

Dictating into whichever app has the cursor: hold the shortcut (⌃⌥D by default) and talk, let go and the words are typed
there. A quick tap keeps it listening until the next press. The words are recognized on this Mac. The island shows them as
they're heard. The shortcut is under *Settings › Voice & Sound › Read Aloud › Dictation*.

Shared setup: Accessibility, the microphone and speech recognition allowed for Ambient; a working microphone as this
Mac's input (*System Settings › Sound › Input*); TextEdit open with an empty document.

Console for every case: `log stream --predicate 'subsystem == "com.viveky259259.Ambient" AND category == "dictation"'`.

### DCT-001 · Hold ⌃⌥D, talk, let go: the words are typed in a native app

- **Priority:** P0
- **Type:** both
- **Covers:** `Sources/AmbientApp/Dictation/DictationController.swift`, `Sources/AmbientApp/Dictation/TextInserter.swift`, `Sources/AmbientApp/Dictation/DictationRow.swift`, `Sources/AmbientCore/Speech/Dictation.swift`, `Sources/AmbientApp/Speech/HotKey.swift`, `Sources/AmbientCore/Speech/KeyHold.swift`, `Sources/AmbientApp/Speech/ShortcutCenter.swift`
- **Automated by:** `DictationStepTests`, `DictationTextTests`, `KeyHoldTests`
- **Needs:** the shared setup

**Steps**

1. Click into the empty TextEdit document.
2. Hold ⌃⌥D, say "Please send the notes to the whole team before lunch" (it takes a few seconds, well past the point
   where held keys start to repeat), and let go.

**Expected**

- While the keys are held, the island shows a red microphone, a five-bar level meter that moves with your voice, and the
  words as they're heard (*Listening…* until the first word).
- Words appear in the document while you're still talking, a couple of words behind your voice.
- After letting go the island shows *Typing…* for at most about a second, the last words arrive, and the island goes
  back to what it showed before. It does not stay listening, however long the keys were held.
- The sentence is in the document, at the cursor, with single spaces between the words and nothing else added.
- Console shows a line with the seconds, the peak level and the character count, then
  `N characters into com.apple.TextEdit via Accessibility`.
- TextEdit stays the frontmost app throughout: Ambient never takes the keyboard.

### DCT-002 · A tap keeps listening until the next press

- **Priority:** P1
- **Type:** both
- **Covers:** `Sources/AmbientApp/Dictation/DictationController.swift`, `Sources/AmbientCore/Speech/Dictation.swift`, `Sources/AmbientApp/Speech/HotKey.swift`
- **Automated by:** `DictationStepTests`
- **Needs:** the shared setup

**Steps**

1. Click into the TextEdit document.
2. Tap ⌃⌥D and let go at once (well under half a second).
3. With no keys held, say a sentence.
4. Press ⌃⌥D again.

**Expected**

- After step 2 the island keeps showing the microphone and the level meter, with no keys held.
- After step 4 the sentence is typed in the document, all of it, and the island stops listening: that one press
  stops it, however quickly step 2's tap was let go.

### DCT-003 · Words are pasted where Accessibility can't type them

- **Priority:** P0
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Dictation/TextInserter.swift`
- **Automated by:** none
- **Needs:** the shared setup; Claude's desktop app or a browser with a text field; Terminal

**Steps**

1. Copy the word `before` in any app, so the clipboard holds it.
2. Click into the message box of Claude's desktop app (or a text field on a web page), hold ⌃⌥D, say a sentence, let go.
3. Wait two seconds, then press ⌘V in the same box.
4. Click into a Terminal window at a shell prompt and repeat step 2.

**Expected**

- After step 2 the sentence is in the message box once, not twice.
- Console shows `via paste` for it.
- Step 3 pastes `before`: the clipboard is back as it was.
- After step 4 the sentence is at the shell prompt, not run.

### DCT-004 · A space joins the words to what's before the cursor

- **Priority:** P2
- **Type:** both
- **Covers:** `Sources/AmbientApp/Dictation/TextInserter.swift`, `Sources/AmbientCore/Speech/Dictation.swift`
- **Automated by:** `DictationTextTests`
- **Needs:** the shared setup

**Steps**

1. In TextEdit type `Hello` and leave the cursor right after the `o`.
2. Hold ⌃⌥D, say "there", let go.
3. Press Return, then dictate "next line" the same way.

**Expected**

- The first line reads `Hello there`, with one space.
- The second line starts with the dictated words, with no space in front.

### DCT-005 · Password fields are refused

- **Priority:** P0
- **Type:** both
- **Covers:** `Sources/AmbientApp/Dictation/TextInserter.swift`, `Sources/AmbientApp/Dictation/DictationController.swift`, `Sources/AmbientCore/Speech/Dictation.swift`
- **Automated by:** `DictationSecureLatchTests`, `DictationDeliveryTests`
- **Needs:** the shared setup; any password field, for example a website's sign-in form

**Steps**

1. Click into a password field.
2. Hold ⌃⌥D, say a word, let go.
3. Copy the word `before` in any app. Click into an ordinary text field, tap ⌃⌥D so it keeps listening, and say a
   sentence.
4. Still listening, click into the password field. Then press ⌘V in an ordinary field.

**Expected**

- After step 2 a short *Tink* sounds and the island shows a struck-through microphone and *Dictation is off in password
  fields* for about five seconds.
- Nothing is typed in the field, and the clipboard is unchanged.
- The orange microphone dot in the menu bar never appears: nothing was recorded.
- Within a second of the click in step 4 the island shows the same note and listening stops. Words already typed into
  the ordinary field as you talked (all but the last two or so) stay there; nothing more is typed in it, nothing at all
  in the password field, and ⌘V pastes `before`: none of the sentence reached the clipboard.
- The same holds when the password field has the cursor only for a moment: repeat steps 3 and 4, but click straight back
  into the ordinary field. Listening has stopped, and nothing is typed there.

### DCT-006 · If the cursor moved, the words go on the clipboard

- **Priority:** P1
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Dictation/TextInserter.swift`, `Sources/AmbientApp/Dictation/DictationController.swift`
- **Automated by:** none
- **Needs:** the shared setup; a second app with a text field

**Steps**

1. Click into the TextEdit document and tap ⌃⌥D so it keeps listening.
2. Say a sentence, then click into a text field in another app.
3. Press ⌃⌥D.
4. Press ⌘V.

**Expected**

- While you talk in step 2, TextEdit gets the sentence as it's heard, all but its last couple of words. Nothing is typed
  in the other app.
- After step 3 the island shows *The cursor moved, so the rest is on the clipboard. Press ⌘V to paste it.*, and nothing
  more is typed in either app.
- Step 4 pastes those last words, with a space in front, so pasted back after the words in TextEdit they complete the
  sentence. (Said in one breath with the click straight after it, nothing may be typed yet: then the notice says *it's
  on the clipboard* and step 4 pastes the whole sentence.)
- The same happens when the click into the other field comes just after step 3's press, while the island shows
  *Typing…*.

### DCT-007 · ✕ in the island throws the words away

- **Priority:** P2
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Dictation/DictationRow.swift`, `Sources/AmbientApp/Dictation/DictationController.swift`, `Sources/AmbientApp/Island/IslandView.swift`
- **Automated by:** `IslandViewModelTests`
- **Needs:** the shared setup

**Steps**

1. Click into the TextEdit document and tap ⌃⌥D so it keeps listening.
2. Say a sentence, then click ✕ at the right of the island's dictation row.

**Expected**

- The row goes away at once. The words typed before the click stay, and nothing more is typed.
- TextEdit is still the frontmost app, with its cursor where it was.
- The orange microphone dot in the menu bar goes out within a few seconds.

### DCT-008 · A silent microphone is named, and silence in a room is not

- **Priority:** P1
- **Type:** both
- **Covers:** `Sources/AmbientApp/Dictation/DictationController.swift`, `Sources/AmbientCore/Speech/Dictation.swift`, `Sources/AmbientApp/VoiceSync/VoiceRecorder.swift`
- **Automated by:** `DictationTextTests`
- **Needs:** the shared setup; a way to make the input give no sound at all, for example Ambient Microphone as the input with the other Mac not lending

**Steps**

1. With a working microphone, hold ⌃⌥D for three seconds without speaking, and let go.
2. Make the input one that gives no sound, hold ⌃⌥D for three seconds, and let go.

**Expected**

- After step 1 the island shows *Didn't catch that* for about five seconds, and nothing is typed.
- After step 2 it shows *No sound from* and the input's name, then *Check the input in System Settings › Sound.*
- Console shows the peak level for each: above 0.004 for the first, 0.000 for the second.

### DCT-009 · The first press asks for what dictation needs

- **Priority:** P1
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Dictation/DictationController.swift`
- **Automated by:** none
- **Needs:** a Mac where Ambient has never been allowed the microphone or speech recognition (`tccutil reset Microphone com.viveky259259.Ambient` and `tccutil reset SpeechRecognition com.viveky259259.Ambient`)

**Steps**

1. Click into a text field and press ⌃⌥D.
2. Allow the microphone, then speech recognition, in the two prompts macOS shows.
3. Hold ⌃⌥D, say a sentence, let go.

**Expected**

- Step 1 records nothing and types nothing: only macOS's prompts appear.
- After step 2 the island shows *Ready. Hold ⌃⌥D and talk.*
- Step 3 types the sentence.
- With Accessibility not allowed instead, the first press shows a dialog titled *Let Ambient type what you say* with
  *Open Accessibility Settings* and *Not Now*; later presses show a note in the island and no dialog.

### DCT-010 · Changing the dictation shortcut

- **Priority:** P2
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Settings/Panes/VoicePane.swift`, `Sources/AmbientApp/Speech/ShortcutCenter.swift`, `Sources/AmbientApp/Preferences.swift`
- **Automated by:** `PreferencesTests`
- **Needs:** the shared setup

**Steps**

1. Open *Settings › Voice & Sound › Read Aloud* and find the *Dictation* section.
2. Click the shortcut, press ⌃⌥J.
3. In TextEdit, hold ⌃⌥J, say a sentence, let go. Then try ⌃⌥D.
4. Back in Settings, click *Reset*.

**Expected**

- After step 2 the button reads ⌃⌥J and a *Reset* button appears beside it.
- In step 3, ⌃⌥J dictates and ⌃⌥D does nothing.
- After step 4 the button reads ⌃⌥D again and ⌃⌥D dictates.

### DCT-011 · Dictation gives way to a voice being recorded, and stops reading aloud

- **Priority:** P2
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Dictation/DictationController.swift`, `Sources/AmbientApp/AppDelegate.swift`
- **Automated by:** none
- **Needs:** the shared setup; a paired Mac for voice sync; a voice chosen for reading aloud

**Steps**

1. Press ⌃⌥V to start recording a voice for the other Mac, then press ⌃⌥D.
2. Cancel the voice. Select a long paragraph, press ⌥⎋ so it's read aloud, then hold ⌃⌥D.

**Expected**

- Right after the ⌃⌥D press in step 1 the island shows *Send or cancel the voice you're recording first* for about five
  seconds, then the voice's card again. The voice keeps recording throughout, and nothing is dictated.
- In step 2 reading aloud stops as dictation starts, so what was being read isn't typed.

### DCT-012 · A permission prompt leaves dictation's ✕ in reach

- **Priority:** P2
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Island/IslandView.swift`, `Sources/AmbientApp/Island/IslandViewModel.swift`, `Sources/AmbientApp/Dictation/DictationRow.swift`
- **Automated by:** `IslandViewModelTests`
- **Needs:** the shared setup; Claude Code connected, with permission prompts answered from the island

**Steps**

1. Click into the TextEdit document and tap ⌃⌥D so it keeps listening.
2. In a Claude Code session in another window, have it ask permission, for example to run `rm -rf build`. Click back
   into TextEdit.
3. Click ✕ in the dictation row.

**Expected**

- After step 2 the island shows the dictation row, with its level meter and ✕, above the permission prompt.
- After step 3 the row goes away, the prompt stays, and nothing is typed.

### DCT-013 · Putting the clipboard back after a paste isn't shared as a new copy

- **Priority:** P1
- **Type:** manual
- **Covers:** `Sources/AmbientApp/Dictation/TextInserter.swift`, `Sources/AmbientApp/VoiceSync/VoiceSyncController.swift`
- **Automated by:** none
- **Needs:** the shared setup; a second Mac paired both ways and connected, with Ambient running on it; Claude's desktop app or a browser

**Steps**

1. On this Mac, turn *Settings › Voice & Sound › Voice Sync › Share the clipboard* off.
2. Copy the words `local only` in any app.
3. Turn *Share the clipboard* on.
4. Click into the message box of Claude's desktop app (or a text field on a web page), hold ⌃⌥D, say a sentence, let go.
5. Wait five seconds. On the other Mac, click into a text field and press ⌘V.
6. On this Mac, copy the word `shared`. Wait five seconds, and press ⌘V on the other Mac again.

**Expected**

- After step 4 the sentence is in the message box, and the console shows `via paste`.
- Step 5 pastes whatever the other Mac's clipboard held before: neither `local only` nor the dictated sentence arrived.
- Step 6 pastes `shared`: sharing itself still works.

### DCT-014 · Words are typed while you talk

- **Priority:** P0
- **Type:** both
- **Covers:** `Sources/AmbientApp/Dictation/DictationController.swift`, `Sources/AmbientApp/Dictation/TextInserter.swift`, `Sources/AmbientCore/Speech/Dictation.swift`, `Sources/AmbientApp/VoiceSync/VoiceRecorder.swift`
- **Automated by:** `DictationStreamTests`, `DictationDeliveryTests`
- **Needs:** the shared setup; Claude's desktop app or a browser with a text field

**Steps**

1. Click into the empty TextEdit document. Hold ⌃⌥D and say, at an even pace, "The quick brown fox jumps over the lazy
   dog and then runs back home before it gets dark". Keep holding for two seconds after the last word, then let go.
2. Click into the message box of Claude's desktop app (or a text field on a web page). Tap ⌃⌥D so it keeps listening,
   say the same sentence, wait two seconds, and press ⌃⌥D again.
3. In the same box, hold ⌃⌥D, say the sentence, and let go.

**Expected**

- In step 1 the first words are in the document within about two seconds of being said, and more follow as you talk.
  While you hold after the last word, all but the last two words are there; they arrive within about a second of
  letting go.
- In step 2 the words arrive in the box as you talk, in the same way, and the last ones at the second press. Console
  shows `via paste` several times.
- In step 3 the words arrive as you talk while the keys are held, as in step 2: ⌘V goes to the app by itself, so the
  held ⌃⌥ aren't added to it. No ⌃⌥⌘V shortcut fires in the app, and the clipboard is back as it was afterwards.
- In every step the sentence is there once, in order, with single spaces between the words.
