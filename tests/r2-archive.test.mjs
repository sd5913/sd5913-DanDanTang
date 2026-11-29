import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import {
  createR2RunId,
  decodeR2Pending,
  decodeR2Profile,
  ensureR2Profile,
  makeFullSettlement,
  makeR2Settlement,
  readR2Pending,
  readR2Profile,
  R2_PENDING_PREFIX,
  R2_PROFILE_KEY,
  saveR2Settlement,
} from "../src/r2-archive.ts";
import { BLUEPRINT_IDS, R2 } from "../src/r2-config.ts";

function memoryOrigin() {
  const bytes = new Map();
  const primary = { raw: null };
  const faults = { main: false, pending: false, cleanup: false };
  const storage = {
    get length() { return bytes.size; },
    key(index) { return [...bytes.keys()][index] ?? null; },
    getItem(key) { return bytes.get(key) ?? null; },
    setItem(key, value) {
      if (faults.pending) throw new Error("simulated pending write error");
      bytes.set(key, value);
    },
    removeItem(key) {
      if (faults.cleanup) throw new Error("simulated cleanup error");
      bytes.delete(key);
    },
  };
  let currentWriter = Promise.resolve();
  const platform = {
    storage: () => storage,
    transaction(mode, operation) {
      const running = currentWriter.then(() => {
        let replacement = primary.raw;
        const result = operation(primary.raw, (value) => {
          assert.equal(mode, "readwrite");
          replacement = value;
        });
        if (replacement !== primary.raw && faults.main) throw new Error("simulated transaction abort");
        primary.raw = replacement;
        return result;
      });
      currentWriter = running.catch(() => {});
      return running;
    },
  };
  return { bytes, primary, faults, platform };
}

const profileFrom = (platform) => ensureR2Profile(platform).then((result) => {
  assert.equal(result.status, "ok");
  return result.profile;
});

test("R2 opens without writing until Start and shares an identity between competing starts", async () => {
  const { platform, bytes, primary } = memoryOrigin();
  assert.deepEqual(await readR2Profile(platform), { status: "missing" });
  assert.equal(bytes.size, 0);
  assert.equal(primary.raw, null);
  const [left, right] = await Promise.all([profileFrom(platform), profileFrom(platform)]);
  assert.equal(left.profileId, right.profileId);
  assert.deepEqual(decodeR2Profile(primary.raw), { status: "ok", profile: left });
  assert.notEqual(createR2RunId(), createR2RunId());
});

test("concurrent R2 settlements merge latest history and keep one receipt for an exact replay", async () => {
  const { platform, bytes, primary } = memoryOrigin();
  const start = await profileFrom(platform);
  const left = makeR2Settlement(start, createR2RunId(), BLUEPRINT_IDS.slice(0, 1));
  const right = makeR2Settlement(start, createR2RunId(), BLUEPRINT_IDS.slice(1));
  assert.ok(Object.isFrozen(right.increment.discovered.blueprintIds));
  assert.deepEqual(decodeR2Pending(JSON.stringify(right)), { status: "ok", packet: right });

  const results = await Promise.all([
    saveR2Settlement(left, {}, platform),
    saveR2Settlement(right, {}, platform),
    saveR2Settlement(left, {}, platform),
  ]);
  assert.deepEqual(results.map(({ status }) => status), ["saved", "saved", "already-saved"]);
  const { profile } = await readR2Profile(platform);
  assert.deepEqual(profile.archive.profile.progress.blueprintIds, BLUEPRINT_IDS);
  assert.deepEqual(profile.archive.profile.progress.unlockedContentIds, [R2.smg.id]);
  assert.equal(profile.archive.settlements.length, 2);
  assert.equal(profile.receipts.length, 2);
  const committed = primary.raw;
  const wrong = makeR2Settlement(start, left.increment.runId, [BLUEPRINT_IDS[1]]);
  assert.equal((await saveR2Settlement(wrong, {}, platform)).status, "conflict");
  assert.equal(primary.raw, committed);
});

test("full settlements capture immutable run deltas and refuse contradictory profile progress", async () => {
  const { platform, primary } = memoryOrigin();
  const start = await profileFrom(platform);
  const discovered = {
    blueprintIds: BLUEPRINT_IDS.slice(0, 1),
    elementFragments: [{ elementId: "element.earth", count: 2 }, { elementId: "element.fire", count: 4 }],
    cardPoolEligibilityIds: ["form.shotgun", "form.sniper"],
    unlockedContentIds: ["title.warden", "threat.high", "boss.warden"],
  };
  const packet = makeFullSettlement(start, "run.full", discovered);
  discovered.elementFragments[0].count = 3;
  assert.equal(packet.increment.discovered.elementFragments[0].count, 2);
  assert.ok(Object.isFrozen(packet.increment.discovered.elementFragments[0]));
  assert.deepEqual(decodeR2Pending(JSON.stringify(packet)), { status: "ok", packet });

  const result = await saveR2Settlement(packet, {}, platform);
  assert.equal(result.status, "saved");
  assert.deepEqual(result.profile.archive.profile.progress, {
    ...packet.increment.discovered,
    cardPoolEligibilityIds: ["element.fire", "form.shotgun", "form.sniper"],
    unlockedContentIds: ["boss.warden", "threat.high", "title.warden"],
  });
  assert.deepEqual(result.profile.receipts, [packet.increment]);
  assert.deepEqual(await readR2Profile(platform), { status: "ok", profile: result.profile });

  const reordered = Object.fromEntries(Object.entries(packet.increment.discovered)
    .map(([field, entries]) => [field, [...entries].reverse()]));
  assert.equal((await saveR2Settlement(makeFullSettlement(start, "run.full", reordered), {}, platform)).status,
    "already-saved");

  const committed = primary.raw;
  for (const edit of [
    { elementFragments: discovered.elementFragments },
    { cardPoolEligibilityIds: ["form.shotgun"] },
    { unlockedContentIds: ["title.warden"] },
  ]) {
    const conflict = makeFullSettlement(start, "run.full", { ...packet.increment.discovered, ...edit });
    assert.equal((await saveR2Settlement(conflict, {}, platform)).status, "conflict");
    assert.equal(primary.raw, committed);
  }

  for (const edit of [
    { elementFragments: [{ elementId: "element.fire", count: 0 }] },
    { elementFragments: [{ elementId: "element.fire", count: 5 }] },
    { elementFragments: [{ elementId: "element.unknown", count: 1 }] },
    { elementFragments: [{ elementId: "element.fire", count: 1 }, { elementId: "element.fire", count: 2 }] },
    { cardPoolEligibilityIds: ["element.fire"] },
    { unlockedContentIds: ["weapon.smg"] },
  ]) {
    const invalid = makeFullSettlement(start, "run.invalid", { ...packet.increment.discovered, ...edit });
    assert.equal((await saveR2Settlement(invalid, {}, platform)).status, "corrupt");
    assert.equal(primary.raw, committed);
  }
  for (const edit of [
    { cardPoolEligibilityIds: ["form.shotgun", "form.sniper"] },
    { cardPoolEligibilityIds: ["element.earth", "element.fire", "form.shotgun", "form.sniper"] },
    { unlockedContentIds: ["threat.high"] },
    { elementFragments: [{ elementId: "element.fire", count: 4 }, { elementId: "element.earth", count: 1 }] },
  ]) {
    const invalid = JSON.parse(committed);
    Object.assign(invalid.archive.profile.progress, edit);
    assert.deepEqual(decodeR2Profile(JSON.stringify(invalid)), { status: "corrupt" });
  }
});

test("the failed write keeps a pending packet for the same run and permits a verified retry", async () => {
  const { platform, bytes, faults } = memoryOrigin();
  const start = await profileFrom(platform);
  const packet = makeR2Settlement(start, createR2RunId(), [BLUEPRINT_IDS[0]]);
  faults.main = true;
  assert.deepEqual(await saveR2Settlement(packet, {}, platform), { status: "write-failed", pendingRetained: true });
  assert.deepEqual(await readR2Profile(platform), { status: "ok", profile: start });
  const pending = await readR2Pending(platform);
  assert.equal(pending.status, "ok");
  assert.equal(pending.packets[0].increment.runId, packet.increment.runId);
  assert.equal(bytes.get(R2_PENDING_PREFIX + packet.increment.runId), JSON.stringify(packet));
  faults.main = false;
  const retried = await saveR2Settlement(pending.packets[0], {}, platform);
  assert.equal(retried.status, "saved");
  assert.equal(retried.profile.receipts[0].runId, packet.increment.runId);
  assert.deepEqual(await readR2Pending(platform), { status: "ok", packets: [] });
});

test("main commit survives pending cleanup failure and restarts can remove the stale packet", async () => {
  const { platform, bytes, faults } = memoryOrigin();
  const start = await profileFrom(platform);
  const packet = makeR2Settlement(start, createR2RunId(), BLUEPRINT_IDS.slice(0, 2));
  const key = R2_PENDING_PREFIX + packet.increment.runId;
  faults.cleanup = true;
  const committed = await saveR2Settlement(packet, {}, platform);
  assert.equal(committed.status, "saved");
  assert.equal(committed.pendingRetained, true);
  assert.equal(bytes.has(key), true);
  assert.deepEqual(await readR2Pending(platform), { status: "ok", packets: [] });
  faults.cleanup = false;
  assert.deepEqual(await readR2Pending(platform), { status: "ok", packets: [] });
  assert.equal(bytes.has(key), false);
  assert.equal((await readR2Profile(platform)).profile.receipts.length, 1);
});

test("an export recovers an unwritten profile only on request and cannot overwrite another profile", async () => {
  const source = memoryOrigin();
  source.faults.main = source.faults.pending = true;
  const start = await ensureR2Profile(source.platform);
  assert.equal(start.status, "write-failed");
  const packet = makeR2Settlement(start.profile, createR2RunId(), BLUEPRINT_IDS);
  assert.deepEqual(await saveR2Settlement(packet, { allowCreate: true }, source.platform),
    { status: "write-failed", pendingRetained: false });

  const target = memoryOrigin();
  const imported = decodeR2Pending(JSON.stringify(packet));
  assert.equal(imported.status, "ok");
  assert.equal((await saveR2Settlement(imported.packet, {}, target.platform)).status, "missing-profile");
  assert.equal(target.bytes.size, 0);
  const restored = await saveR2Settlement(imported.packet, { allowCreate: true }, target.platform);
  assert.equal(restored.status, "saved");
  assert.equal(restored.profile.profileId, start.profile.profileId);
  assert.deepEqual(restored.profile.archive.profile.progress.blueprintIds, BLUEPRINT_IDS);

  const other = memoryOrigin();
  const another = await profileFrom(other.platform);
  assert.equal((await saveR2Settlement(imported.packet, { allowCreate: true }, other.platform)).status, "different-profile");
  assert.deepEqual(await readR2Profile(other.platform), { status: "ok", profile: another });
});

test("unsupported, malformed and non-R2 content never overwrite a primary archive", async () => {
  const { bytes, platform, primary } = memoryOrigin();
  const start = await profileFrom(platform);
  const packet = makeR2Settlement(start, createR2RunId(), BLUEPRINT_IDS);
  for (const [value, status] of [["{", "corrupt"], [JSON.stringify({ ...start, schemaVersion: 2 }), "unsupported-version"]]) {
    primary.raw = value;
    bytes.set(R2_PROFILE_KEY, JSON.stringify(start));
    assert.equal((await readR2Profile(platform)).status, status);
    assert.equal((await ensureR2Profile(platform)).status, status);
    assert.equal((await saveR2Settlement(packet, { allowCreate: true }, platform)).status, status);
    assert.equal(primary.raw, value);
    assert.equal(bytes.get(R2_PROFILE_KEY), JSON.stringify(start));
  }
  const invalid = structuredClone(packet);
  invalid.increment.discovered.blueprintIds = ["blueprint.foreign.i"];
  assert.equal(decodeR2Pending(JSON.stringify(invalid)).status, "corrupt");
  assert.equal(decodeR2Pending(JSON.stringify({ ...packet, outcome: "failure" })).status, "corrupt");
  assert.equal(decodeR2Pending(JSON.stringify({ ...packet, schemaVersion: 2 })).status, "unsupported-version");
});

test("a recoverable packet protects the original identity if the primary slot is missing", async () => {
  const { bytes, platform, primary } = memoryOrigin();
  const start = await profileFrom(platform);
  const packet = makeR2Settlement(start, createR2RunId(), BLUEPRINT_IDS);
  bytes.set(R2_PENDING_PREFIX + packet.increment.runId, JSON.stringify(packet));
  primary.raw = null;
  assert.deepEqual(await ensureR2Profile(platform), { status: "pending-recovery" });
  assert.deepEqual(await readR2Profile(platform), { status: "missing" });
  const restored = await saveR2Settlement(packet, { allowCreate: true }, platform);
  assert.equal(restored.status, "saved");
  assert.equal(restored.profile.profileId, start.profileId);
});

test("unavailable storage or transactions fail closed", async () => {
  const { platform } = memoryOrigin();
  const start = await profileFrom(platform);
  const packet = makeR2Settlement(start, createR2RunId(), BLUEPRINT_IDS);
  const unavailable = {
    storage() { throw new Error("disabled"); },
    transaction: (_mode, operation) => Promise.resolve().then(() => operation(null)),
  };
  assert.deepEqual(await readR2Profile(unavailable), { status: "unavailable" });
  assert.deepEqual(await ensureR2Profile(unavailable), { status: "unavailable" });
  assert.deepEqual(await saveR2Settlement(packet, {}, unavailable), { status: "unavailable" });
  const noDatabase = { storage: platform.storage, transaction: () => Promise.reject(new Error("no IndexedDB")) };
  assert.deepEqual(await saveR2Settlement(packet, {}, noDatabase), { status: "unavailable" });
  assert.equal((await readR2Profile(platform)).profile.receipts.length, 0);
});

test("portable R2 replay separates failed trial finds, successful returns, and repeated settlement", async () => {
  const fixture = JSON.parse(readFileSync(new URL("./fixtures/r2-archive-v1.json", import.meta.url), "utf8"));
  assert.equal(fixture.schemaVersion, 1);
  assert.equal(fixture.contentVersion, "r2.0", "Replay the original content version through the current archive reader");
  const { platform } = memoryOrigin();
  let profile = await profileFrom(platform);
  const snapshots = new Map();
  for (const step of fixture.runs) {
    const history = snapshots.get(step.id) ?? profile;
    snapshots.set(step.id, history);
    const packet = { ...makeR2Settlement(history, step.id, step.newBlueprints), outcome: step.outcome };
    assert.equal((await saveR2Settlement(packet, {}, platform)).status, step.expectStatus);
    const read = await readR2Profile(platform);
    assert.equal(read.status, "ok");
    profile = read.profile;
    assert.deepEqual(profile.archive.profile.progress.blueprintIds, step.archivedBlueprints);
    assert.equal(profile.receipts.length, step.receipts);
  }
});

test("a valid legacy LocalStorage archive migrates only when starting and preserves its raw bytes", async () => {
  const previous = memoryOrigin();
  const old = await profileFrom(previous.platform);
  const saved = await saveR2Settlement(makeR2Settlement(old, "run.legacy", BLUEPRINT_IDS.slice(0, 1)), {}, previous.platform);
  assert.equal(saved.status, "saved");

  const { platform, primary, bytes } = memoryOrigin();
  const oldBytes = JSON.stringify(saved.profile);
  bytes.set(R2_PROFILE_KEY, oldBytes);
  assert.deepEqual(await readR2Profile(platform), { status: "ok", profile: saved.profile });
  assert.equal(primary.raw, null);
  assert.deepEqual(await ensureR2Profile(platform), { status: "ok", profile: saved.profile });
  assert.equal(bytes.get(R2_PROFILE_KEY), oldBytes);
  assert.deepEqual(decodeR2Profile(primary.raw), { status: "ok", profile: saved.profile });
});
