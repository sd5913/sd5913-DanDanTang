import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { R1 } from "../src/r1-config.ts";
import {
  decodeProgressionRecord, prepareProgressionSettlement, PROGRESSION_SCHEMA_VERSION,
} from "../src/progression-records.ts";

const version = { schemaVersion: PROGRESSION_SCHEMA_VERSION };
const fixtureUrl = new URL("./fixtures/progression-settlement-v1.json", import.meta.url);
const { initial, run, secondRunId, expectedSuccess, expectedFailureSettlement } =
  JSON.parse(readFileSync(fixtureUrl, "utf8"));

test("profile and run records round-trip through plain JSON", () => {
  for (const record of [initial, initial.profile, run]) {
    assert.deepEqual(decodeProgressionRecord(JSON.stringify(record)), { status: "ok", record });
  }
});

test("missing, corrupt, and unsupported archives stay distinct", () => {
  assert.deepEqual(decodeProgressionRecord(null), { status: "missing" });
  for (const source of ["", "null", "[]", "broken", "{}"]) {
    assert.deepEqual(decodeProgressionRecord(source), { status: "corrupt" });
  }
  assert.deepEqual(decodeProgressionRecord(JSON.stringify({ ...initial, schemaVersion: 2 })),
    { status: "unsupported-version", version: 2 });
  const nestedFuture = { ...initial, profile: { ...initial.profile, schemaVersion: 2 } };
  assert.deepEqual(decodeProgressionRecord(JSON.stringify(nestedFuture)), { status: "unsupported-version", version: 2 });
});

test("decoding rejects ambiguous identities, repeated records and invalid fragment counts", () => {
  const duplicate = { ...run.discovered, blueprintIds: ["blueprint.sample-old", "blueprint.sample-old"] };
  const badId = { ...run.discovered, unlockedContentIds: ["Display name from UI"] };
  const negative = { ...run.discovered, elementFragments: [{ elementId: "element.sample-metal", count: -1 }] };
  const extra = { ...run, runtimeNode: { x: 1, y: 2 } };
  const success = { ...version, recordType: "settlement", runId: "run.sample-1", outcome: "success", archiveCommitted: true };
  for (const item of [
    { ...run, runId: "fixture.readable" }, extra, { ...run, discovered: duplicate }, { ...run, discovered: badId },
    { ...run, discovered: negative }, { ...initial, settlements: [success, success] }, { ...success, archiveCommitted: false },
  ]) assert.deepEqual(decodeProgressionRecord(JSON.stringify(item)), { status: "corrupt" });
});

test("successful settlement stages one atomic, deterministic archive without altering its inputs", () => {
  const original = JSON.stringify(initial);
  const before = JSON.stringify(run);
  const result = prepareProgressionSettlement(initial, run, "success");
  assert.equal(result.status, "prepared");
  assert.deepEqual(result.archive, expectedSuccess);
  assert.equal(result.archive.profile.progress.unlockedContentIds[0], R1.pistol.id);
  assert.deepEqual(decodeProgressionRecord(JSON.stringify(result.archive)), { status: "ok", record: result.archive });
  assert.deepEqual(prepareProgressionSettlement(result.archive, run, "success"), { status: "already-settled" });
  assert.deepEqual(prepareProgressionSettlement(result.archive, run, "failure"), { status: "outcome-conflict" });
  assert.equal(JSON.stringify(initial), original);
  assert.equal(JSON.stringify(run), before);
});

test("failure keeps the historical profile and cannot later grant that run's findings", () => {
  const success = prepareProgressionSettlement(initial, run, "success");
  const later = { ...run, runId: secondRunId };
  const failure = prepareProgressionSettlement(success.archive, later, "failure");
  assert.equal(failure.status, "prepared");
  assert.deepEqual(failure.archive.profile, success.archive.profile);
  assert.deepEqual(failure.archive.settlements.at(-1), expectedFailureSettlement);
  assert.deepEqual(prepareProgressionSettlement(failure.archive, later, "success"), { status: "outcome-conflict" });
});

test("integer overflow cannot produce a partially updated archive", () => {
  const overflowing = {
    ...run, discovered: { ...run.discovered, elementFragments: [{ elementId: "element.sample-metal", count: Number.MAX_SAFE_INTEGER }] },
  };
  const before = JSON.stringify(initial);
  assert.deepEqual(prepareProgressionSettlement(initial, overflowing, "success"), { status: "fragment-overflow" });
  assert.equal(JSON.stringify(initial), before);
});
