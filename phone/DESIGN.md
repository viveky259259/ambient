# Ambient Review: design

Source of truth: the Paper file **Ambient Review — Phone & Web**
(https://app.paper.design/file/01M862FF4C7YNNRGPQ9NEFCS1D), artboards `00 Pair`, `01 Queue`, `02 Review`,
`03 Diff`, `04 Web`. Values below are copied from Paper's export; when they disagree, Paper wins.

Mood: *signal lamp*. A white ground, ink text, and Ambient's state colors as the only lights. A black notch pill
on every screen carries the overall state.

## Tokens

| Token | Value | Use |
| --- | --- | --- |
| ground | `#FFFFFF` | background |
| ink | `#1D1D1F` | text, primary buttons |
| inkMuted | `#6E6E73` | secondary text |
| rule | `#E8E8ED` | dividers, outlined buttons |
| wash | `#F5F5F7` | hunk headers, selected row (web) |
| notch | `#000000` | notch pill, pairing screen |
| waiting | `#F5A524` | needs you |
| done | `#3FB950` | ready, passing, added lines |
| error | `#F85149` | failing, removed lines |
| claude / codex / gemini | `#D97757` / `#10A37F` / `#4F8DF7` | 8 px agent dots; other agents use inkMuted |
| prompt card | bg `#FFF8EB`, border `#F6D9A6`, command box border `#F1E2C4`, Deny border `#E3D5BA` | |
| pass chip | bg `#EAF7EC`, text `#1F7A33` | |
| fail chip / verdict | bg `#FDECEB`, text `#B42318` (chip), `#8F1D14` (verdict) | |
| risk chip | bg `#FFF3DC`, text `#8A5A00` | |
| diff added / removed rows | bg `#EAF7EC` text `#14532D` / bg `#FDECEB` text `#8F1D14`; gutter `#B0B0B5` | |
| radius | 8 (command box), 12 (buttons), 14 (cards), pill | |

Type: **Inter** (bundle it; don't rely on the system font). Display 800 with tight tracking: 34/38 (queue title),
28/32 (review and diff titles), 40/42 (pairing). Row titles 600 16/21. Body 400 16/23. Meta 13/18 inkMuted.
Section labels 700 13 uppercase, tracking 0.06em. **JetBrains Mono** for commands, paths, line counts and diffs:
12–13 px, line height 20 in diffs.

Spacing: 24 px side padding on phone. Rows 14 px vertical padding, 12 px gap. Sections 22–24 px above their label.

## Screens

**00 Pair** (black). Status bar white. Coral orb (22 px, glow) · "Your agents, in your pocket." · subtitle ·
two numbered steps (`01`, `02` in coral JetBrains Mono) · bottom: white 56 px button "Scan pairing code" with a
scan icon, and below it "On the web? Paste the code instead." On the web the button becomes a paste field.

**01 Queue**. Notch pill (orb in mood color with glow · "2 need you" 600 white · "· 3 to review" 55 % white),
centered. Title "Your agents" and a line naming the Macs. Section *Needs you* (amber dot). The oldest permission
ask as a **prompt card**: agent dot, "Claude Code · ambient", right-aligned "Studio · 4 min"; headline 700 20
("Approve a command"); the hint in a mono box; Deny (outlined) and **Allow once** (ink, 1.4× wider). Further asks
and questions as plain rows with a chevron. Section *Ready to review* (green dot, "Oldest first" right). Review
rows: dot, title, meta ("Codex · ambient · 3 files · 9 min ago"), then signals: `+61` green, `−7` red, and one
chip: checks pass (`✓ 214 tests`), checks fail (`✕ 2 of 214 fail`), or the risks (`Migration · New dependency`).
Empty state: "Nothing needs you." in inkMuted.

**02 Review**. Back link "‹ Queue". Meta line with dot. Title 28/32. Verdict box only when checks fail or a risk is
flagged ("Says done. 2 of 214 tests fail." and the failing names in mono). *You asked* / *It did* (labels 700 12
uppercase, body 16/23), then "Summary by … " 12 inkMuted. *N files* header with totals, then file rows (mono path,
fixed 44 px and 36 px columns for + and −). Action bar: **Send back** (ink, full width, 50 px) with
"Send back resumes this <Agent> session on <Mac> with your note." under it, then Open on Mac and Mark reviewed
(outlined). Send back opens a sheet with the note prefilled (from the failing checks when there are any).
Hide Send back when `canSendBack` is false.

**03 Diff**. Back link to the review. File name 28/32 800, folder in mono inkMuted, totals. Hunk header row (wash,
mono 12). Diff lines with a 28 px gutter (line number, or `−` / `+`). Bottom: "File 1 of 3" and a dark pill to the
next file.

**04 Web** (≥ 900 px wide). Top bar: "Ambient" 800 18, the notch pill centered, Mac names right. Left pane 420 px:
the queue. Right pane: the selected review with the summary in two columns and the diff inline in a bordered
block. Keys: J / K next and previous, R mark reviewed, A allow, D deny. Selected row: wash with a 3 px ink bar.

## Behavior

- Answering: tapping Allow once or Deny disables both and shows a spinner until the Mac's `result`; a late answer
  shows "This prompt already went back to the agent."
- Times are relative ("4 min", "just now") and tick every 30 s. A prompt's remaining time shows as a thin amber bar
  under the card's top edge.
- Offline: the notch pill turns gray and reads "Studio offline · last seen 9:12".
- Accessibility: every control has a label; hit targets ≥ 44 px; text scales with the system setting.
