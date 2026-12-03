import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { combine, describeEngine, parseEngineMode, runEngine, shadowRecord, type EngineRanking } from "./qa-engine.ts";

const ranking = (...ids: string[]): EngineRanking => ({
  ranked: ids.map((id, at) => ({ id, score: ids.length - at, basis: at < 2 ? "changed" : "reached", files: [] })),
  uncovered_changed: ["Sources/New.swift"],
  not_walked: [],
});

test("modes: shadow, union and rank are the only ones; --engine alone means shadow", () => {
  assert.equal(parseEngineMode(undefined), "shadow");
  assert.equal(parseEngineMode("union"), "union");
  assert.throws(() => parseEngineMode("skip"), /shadow, union or rank/);
});

test("shadow runs exactly the glob cases, in their order, and leaves nothing out", () => {
  const plan = combine(["A", "B"], ranking("C", "B", "A"), "shadow", 1);
  assert.deepEqual(plan, { run: ["A", "B"], notRun: [] });
});

test("union adds the engine's top cases to the glob set and lists the rest as not run", () => {
  const plan = combine(["A", "B"], ranking("C", "B", "D", "E"), "union", 2);
  assert.deepEqual(plan, { run: ["A", "B", "C"], notRun: ["D", "E"] });
});

test("rank runs the engine's top cases and lists every other case as not run, never dropped", () => {
  // Z is a glob case the engine did not list: it is still named, after the engine's own order.
  const plan = combine(["A", "B", "Z"], ranking("C", "B", "A", "D"), "rank", 2);
  assert.deepEqual(plan, { run: ["C", "B"], notRun: ["A", "D", "Z"] });
});

test("the shadow record compares both lists without changing either", () => {
  const record = shadowRecord({
    at: "2026-12-04T10:00:00Z",
    base: "b",
    head: "h",
    glob: ["A", "B"],
    ranking: ranking("C", "B", "A"),
    seconds: 1.5,
  });
  assert.deepEqual(record.glob, ["A", "B"]);
  assert.deepEqual(record.engine.map((entry) => entry.id), ["C", "B", "A"]);
  assert.deepEqual(record.engine_only, ["C"]);
  assert.deepEqual(record.glob_only, []);
  assert.equal(record.engine_seconds, 1.5);
  assert.deepEqual(record.uncovered_changed, ["Sources/New.swift"]);
});

test("the engine is described in a few lines, top cases first, without the word skip", () => {
  const text = describeEngine(ranking("C", "B", "A"), combine(["A", "B"], ranking("C", "B", "A"), "union", 1), "union", "text");
  assert.match(text, /Blast-radius ranking \(union\)/);
  assert.match(text, /Not run, ranked lower \(0\)/);
  assert.doesNotMatch(text.toLowerCase(), /skip/);
});

test("runEngine hands the cases to the CLI and reads its ranked cases back", () => {
  const dir = mkdtempSync(join(tmpdir(), "qa-engine-"));
  // A stand-in CLI: checks the arguments it is given and writes cases.json where asked.
  const cli = join(dir, "fake-cli.mjs");
  writeFileSync(
    cli,
    `import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
     const a = process.argv.slice(2);
     const get = (n) => a[a.indexOf(n) + 1];
     if (a[0] !== "m..h" || get("--scope") !== "repository") process.exit(9);
     const cases = JSON.parse(readFileSync(get("--cases"), "utf8"));
     mkdirSync(get("--out"), { recursive: true });
     writeFileSync(get("--out") + "/cases.json", JSON.stringify({ ranked: cases.map((c) => ({ id: c.id, score: 1, basis: "changed", files: [] })), uncovered_changed: [], not_walked: [] }));
     console.log(JSON.stringify({ cases: get("--out") + "/cases.json" }));`,
  );
  const result = runEngine({
    cli,
    repo: dir,
    range: "m..h",
    cases: [{ id: "A", priority: "P1", type: "manual", covers: ["x"], automatedBy: [], title: "", file: "", line: 1, needs: "", knownGap: false }],
    timeoutMs: 20_000,
  });
  assert.deepEqual(result.ranking.ranked.map((entry) => entry.id), ["A"]);
  assert.ok(result.seconds >= 0);
  assert.deepEqual(JSON.parse(readFileSync(join(result.out, "descriptors.json"), "utf8")), [
    { id: "A", priority: "P1", covers: ["x"], automated_by: [] },
  ]);
});

test("runEngine says what failed when the CLI fails", () => {
  const dir = mkdtempSync(join(tmpdir(), "qa-engine-"));
  const cli = join(dir, "broken.mjs");
  writeFileSync(cli, `console.error("boom"); process.exit(1);`);
  assert.throws(() => runEngine({ cli, repo: dir, range: "a..b", cases: [], timeoutMs: 20_000 }), /blast radius failed.*boom/s);
});
