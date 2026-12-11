# The build loop: agy builds, falcon gates, graft isolates and lands

Every piece of Ambient Review is built in the same loop. Claude Code plans, writes the contracts and reviews;
Antigravity agents (`agy`, Gemini 4 Neon) write the feature code; falcon and the tests decide whether it's good
enough; graft keeps each attempt in its own copy of the repository and lands only what passed.

```
            ┌──────────────── plan ────────────────┐
            │ Claude writes phone/tasks/NN-*.md     │
            │ (scope, files, acceptance checks)     │
            └──────────────────┬───────────────────┘
                               ▼
  graft fork ──▶ session (own branch, own port, copy-on-write)
                               │
            checkpoint "before-NN"
                               ▼
     ┌──────▶ agy-task.sh  (Gemini 4 Neon, edits + dart/flutter/falcon only)
     │                         │
     │                         ▼
     │        gate.sh  via graft's job queue
     │        format · analyze · falcon errors · falcon score ≥ 80 · tests · web build
     │                         │
     │          fail ◀─────────┴─────────▶ pass
     │           │                          │
     │   feedback file: failing step's log  ▼
     │   + falcon review findings     Claude reviews the diff
     └── (at most 3 rounds; if a        (protocol, design, security)
         round scores worse: rewind)         │
                                             ▼
                               graft land --into feat/phone-review
                               (rebases, reruns the gate, fast-forwards)
```

## The pieces

| Piece | Where | Role |
| --- | --- | --- |
| Contract | `phone/PROTOCOL.md` | Wire format and crypto. Only Claude changes it, and only with a test vector on both sides |
| Design | `phone/DESIGN.md`, Paper file "Ambient Review — Phone & Web" | Tokens and screens, exported from Paper |
| Tasks | `phone/tasks/NN-name.md` | One unit of work for agy: files it may touch, acceptance checks |
| Builder | `phone/tool/agy-task.sh` | Runs agy headless in the session, with only `dart`, `flutter` and `falcon` allowed |
| Gate | `phone/tool/gate.sh app\|relay\|swift\|all` | The checks a change must pass; writes `phone/.loop/gate-*.json` |
| Isolation | graft sessions | One session per task; parallel tasks only when `graft conflicts` says they don't overlap |

## Running one task

```bash
# 1. a session for the task (Claude does this through graft's MCP tools: fork, checkpoint)
cd <session path>

# 2. build
phone/tool/agy-task.sh phone/tasks/03-relay.md

# 3. gate, through graft's job queue so parallel sessions don't overload the Mac
<graft run …> -- phone/tool/gate.sh relay

# 4. on failure: write the failing log and falcon's review findings to a file, and continue the same agy conversation
phone/tool/agy-task.sh phone/tasks/03-relay.md phone/.loop/feedback-03.md
```

`agy-task.sh` re-runs itself from a frozen copy: an edit to it mid-run once broke an agent halfway.

Stop after three rounds. If a round makes the falcon score worse, rewind to the checkpoint and either split the task
or have Claude write that part.

## Who does what

- **Claude Code**: tasks, contracts (protocol, crypto, Swift bridge), reviewing every diff, landing.
- **agy (Gemini 4 Neon High)**: Flutter screens and state, the relay, tests. **Gemini 3.8 Flash** writes the
  per-review summaries at run time on the Mac (`asked`, `did`).
- **falcon**: static analysis with the `flutter` preset, the quality score, and `review` findings fed back to agy.
- **graft**: a session per task, checkpoints before each agy round, `land` into `feat/phone-review` with the gate as
  its test command.

## Gate thresholds

- `dart format` clean, `dart analyze --fatal-warnings` clean.
- `falcon check --preset flutter --semantic --fail-on error` (relay: `--preset recommended`). Warnings don't block:
  falcon 0.6 measures every top-level function, `main()` included, to the end of its file, and
  `prefer-trailing-comma` contradicts `dart format`. They go to agy with the review findings instead.
- `falcon score` at least 80 (set `FALCON_MIN_SCORE` to change).
- `flutter test` / `dart test` green; the web build succeeds.
- Swift: `swift build` and the `Phone*` tests.
