# 03 · The screens

Build the five screens in phone/DESIGN.md (Paper artboards 00 Pair, 01 Queue, 02 Review, 03 Diff, 04 Web) on
top of the `ReviewLink` interface (phone/app/lib/link/review_link.dart). Use `SampleLink` for previews and tests.
Don't change anything under lib/protocol/ or lib/link/; another agent is writing the real link.

## Files

- `phone/app/pubspec.yaml`: add `google_fonts` (Inter, JetBrains Mono) and `mobile_scanner` (QR on iOS and
  Android only; on the web show the paste field). Nothing else.
- `phone/app/lib/main.dart`: replace the counter app. `runApp(AmbientReviewApp(link: …))` where the link is
  `SampleLink()` when `const bool.fromEnvironment('SAMPLE')` is true, and otherwise comes from a
  `ReviewLink Function()` factory in `lib/app/link_factory.dart` that returns `SampleLink()` for now with a
  `// TODO(link): RelayLink` comment (task 02 wires the real one).
- `phone/app/lib/app/theme.dart`: the tokens from DESIGN.md as constants and a `ThemeData`.
- `phone/app/lib/app/app.dart`: `AmbientReviewApp`: a `MaterialApp` that shows Pair while the link is
  `unpaired`, else the Queue; at ≥ 900 px wide, the Web layout instead of pushing routes.
- `phone/app/lib/screens/`: `pair_screen.dart`, `queue_screen.dart`, `review_screen.dart`, `diff_screen.dart`,
  `web_layout.dart`.
- `phone/app/lib/widgets/`: `notch_pill.dart`, `prompt_card.dart`, `review_row.dart`, `ask_row.dart`,
  `check_chip.dart`, `diff_view.dart` (parses a unified diff into files and hunks), `agent_dot.dart`,
  `relative_time.dart`.
- `phone/app/test/`: widget tests per screen with `SampleLink`, and a unit test for the diff parser.

## Must match the design

Spacing, sizes, colors, type and copy exactly as in DESIGN.md. In particular: the notch pill's text
("2 need you · 3 to review", "Nothing needs you" when both are 0, "Studio offline · last seen 9:12" when
offline); the prompt card with Deny and **Allow once** (1.4× wider); review rows with green/red counts and one
chip (pass / fail / risks / "Checking…" while running); the verdict box only when checks fail or risks exist;
Send back hidden when `canSendBack` is false; file rows with fixed 44 px / 36 px count columns; the diff view with
a 28 px gutter and colored added/removed rows; the web layout's two panes and J / K / R / A / D keys.

## Behavior

- Answer: Allow once / Deny disable both buttons and show a small spinner until the outcome settles; a failure
  shows the outcome's message in a SnackBar.
- Send back opens a bottom sheet with a prefilled note: "Fix the failing tests: <names>" when checks failed,
  otherwise empty; Send is disabled while the note is empty.
- Mark reviewed pops back to the queue (phone) or selects the next review (web).
- Relative times tick every 30 s. The prompt card shows a thin amber bar for the time left before its deadline.
- Pair screen: Scan (mobile) or a text field (web) calls `link.pair(text)` and shows its error under the button.
- Every interactive control has a semantics label; tap targets ≥ 44 px.

## Acceptance

- `phone/tool/gate.sh app` is green, including `flutter build web`.
- Widget tests: the queue shows 2 asks and 3 reviews from SampleLink; tapping Allow once removes the ask; the
  review screen shows the verdict for rev-2 and hides Send back for rev-3; the diff screen renders 2 files from the
  sample diff; the web layout appears at 1440 × 900 and J moves the selection.
