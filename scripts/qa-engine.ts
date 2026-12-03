// The blast-radius engine as a second way to pick QA cases (`qa-cases.ts select --engine`).
//
// The engine is ocean-platform's blast-radius CLI. It reads the change, follows what depends on it
// (Swift through the type and function names files mention), and ranks the cases whose
// **Covers:** files the change touches or reaches. On Ambient's own fix history it put 0.39 of
// the cases that would have caught a bug in its first 10, against 0.15 for the glob list
// (ocean-platform packages/repository-analysis/evaluation/qa-cases/README.md).
//
// Modes:
//   shadow  the glob cases run exactly as before; the engine's list is only shown and logged
//   union   the glob cases plus the engine's top N
//   rank    the engine's top N, in its order
// No mode ever drops a case silently: every case the engine or the glob list named that does not
// run is listed under "Not run, ranked lower". Only shadow is switched on in CI (.github/workflows/qa.yml).

import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { QACase } from "./qa-cases.ts";

export type EngineMode = "shadow" | "union" | "rank";

export interface EngineRanking {
  ranked: { id: string; score: number; basis: "changed" | "reached"; files: string[] }[];
  uncovered_changed: string[];
  not_walked: string[];
}

export interface EnginePlan {
  run: string[];
  notRun: string[];
}

/** How many engine cases union and rank take when no --engine-budget is given. */
export const DEFAULT_BUDGET = 25;

export function parseEngineMode(value: string | undefined): EngineMode {
  if (value === undefined || value.startsWith("--")) return "shadow";
  if (value === "shadow" || value === "union" || value === "rank") return value;
  throw new Error(`--engine must be shadow, union or rank, not ${value}`);
}

/** Which cases run, and which are named as not run; see the header for each mode. */
export function combine(glob: string[], ranking: EngineRanking, mode: EngineMode, budget: number): EnginePlan {
  const engine = ranking.ranked.map((entry) => entry.id);
  if (mode === "shadow") return { run: [...glob], notRun: [] };
  const run = mode === "union" ? [...glob] : [];
  for (const id of engine.slice(0, budget)) if (!run.includes(id)) run.push(id);
  const named = [...engine, ...glob.filter((id) => !engine.includes(id))];
  return { run, notRun: named.filter((id) => !run.includes(id)) };
}

export interface ShadowInput {
  at: string;
  base: string;
  head: string;
  glob: string[];
  ranking: EngineRanking;
  seconds: number;
}

/** One line of the shadow log: both lists side by side, for the comparison before any switch. */
export function shadowRecord(input: ShadowInput) {
  const engine = input.ranking.ranked.map(({ id, score, basis }) => ({ id, score, basis }));
  const engineIds = new Set(engine.map((entry) => entry.id));
  const globIds = new Set(input.glob);
  return {
    at: input.at,
    base: input.base,
    head: input.head,
    glob: input.glob,
    engine,
    engine_only: engine.map((entry) => entry.id).filter((id) => !globIds.has(id)),
    glob_only: input.glob.filter((id) => !engineIds.has(id)),
    uncovered_changed: input.ranking.uncovered_changed,
    not_walked: input.ranking.not_walked,
    engine_seconds: input.seconds,
  };
}

const SHOWN = 10;

/** The engine's part of the select output. */
export function describeEngine(ranking: EngineRanking, plan: EnginePlan, mode: EngineMode, format: string): string {
  const top = ranking.ranked.slice(0, SHOWN);
  const used = mode === "shadow" ? "shown and logged, not used: the cases above run as before" : `used: ${plan.run.length} cases run`;
  const lines: string[] = [];
  if (format === "markdown") {
    lines.push("", "", `### Blast-radius ranking (${mode})`, "", `${ranking.ranked.length} cases ranked; ${used}.`, "");
    lines.push(...top.map((entry, at) => `${at + 1}. ${entry.id} (${entry.basis === "changed" ? "covers a changed file" : "reached through the change"})`));
    if (mode !== "shadow") lines.push("", `**Not run, ranked lower (${plan.notRun.length}):** ${plan.notRun.join(", ") || "none"}`);
    return lines.join("\n");
  }
  lines.push("", `Blast-radius ranking (${mode}): ${ranking.ranked.length} cases ranked; ${used}.`);
  lines.push(...top.map((entry, at) => `  ${String(at + 1).padStart(2)}. ${entry.id}  ${entry.basis}`));
  if (ranking.ranked.length > SHOWN) lines.push(`  … and ${ranking.ranked.length - SHOWN} more`);
  if (mode !== "shadow") lines.push("", `Not run, ranked lower (${plan.notRun.length}):`, ...plan.notRun.map((id) => `  ${id}`));
  return lines.join("\n");
}

export interface EngineRun {
  /** ocean-platform's scripts/blast-radius.mjs, built. */
  cli: string;
  repo: string;
  /** BASE..HEAD, BASE already the merge base. */
  range: string;
  cases: QACase[];
  timeoutMs: number;
  /** The Node to run the CLI with; default this one. */
  node?: string;
}

/** Run the CLI over the whole repository (Tests/ must be read) and return its ranked cases. */
export function runEngine(run: EngineRun): { ranking: EngineRanking; seconds: number; out: string } {
  const out = mkdtempSync(join(tmpdir(), "qa-engine-"));
  const descriptors = join(out, "descriptors.json");
  writeFileSync(
    descriptors,
    JSON.stringify(run.cases.map((c) => ({ id: c.id, priority: c.priority, covers: c.covers, automated_by: c.automatedBy }))),
  );
  const started = process.hrtime.bigint();
  try {
    execFileSync(
      run.node ?? process.execPath,
      [run.cli, run.range, "--repo", run.repo, "--scope", "repository", "--cases", descriptors, "--out", join(out, "report"), "--json"],
      { encoding: "utf8", timeout: run.timeoutMs, stdio: ["ignore", "pipe", "pipe"], maxBuffer: 64 * 1024 * 1024 },
    );
  } catch (error) {
    const detail = (error as { stderr?: string }).stderr?.trim() || (error as Error).message;
    throw new Error(`blast radius failed: ${detail}`);
  }
  const seconds = Number(process.hrtime.bigint() - started) / 1e9;
  const ranking = JSON.parse(readFileSync(join(out, "report", "cases.json"), "utf8")) as EngineRanking;
  return { ranking, seconds: Math.round(seconds * 100) / 100, out };
}
