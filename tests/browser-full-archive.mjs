import assert from "node:assert/strict";
import { once } from "node:events";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";
import { build } from "vite";

const bundle = await build({
  configFile: false,
  logLevel: "silent",
  build: {
    write: false,
    lib: {
      entry: fileURLToPath(new URL("../src/r2-archive.ts", import.meta.url)),
      formats: ["es"],
      fileName: "archive",
    },
  },
});
const entry = (Array.isArray(bundle) ? bundle[0] : bundle).output.find((file) => file.type === "chunk" && file.isEntry);
assert.ok(entry);

const server = createServer((request, response) => {
  if (request.url === "/archive.js") {
    response.writeHead(200, { "Content-Type": "text/javascript; charset=utf-8" });
    response.end(entry.code);
    return;
  }
  response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
  response.end("<!doctype html><title>Full progression archive verification</title>");
});
server.listen(0, "127.0.0.1");
await once(server, "listening");
const origin = "http://127.0.0.1:" + server.address().port;

const discoveries = (overrides = {}) => ({
  blueprintIds: [], elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [], ...overrides,
});
const fragment = (elementId, count) => ({ elementId, count });
const progress = (result) => result.profile.archive.profile.progress;
const expectedBlueprints = ["blueprint.smg.i", "blueprint.smg.ii", "blueprint.smg.iii"];

async function open(context) {
  const page = await context.newPage();
  assert.equal((await page.goto(origin))?.status(), 200);
  return page;
}

async function concurrentFragments(left, right) {
  const start = await left.evaluate(async () => (await import("/archive.js")).ensureR2Profile());
  assert.equal(start.status, "ok");
  const { profile } = start;
  const seed = await left.evaluate(async ({ profile, discovery }) => {
    const { makeFullSettlement, saveR2Settlement } = await import("/archive.js");
    return saveR2Settlement(makeFullSettlement(profile, "run.historic-two", discovery));
  }, { profile, discovery: discoveries({ blueprintIds: [expectedBlueprints[0]], elementFragments: [fragment("element.fire", 2)] }) });
  assert.equal(seed.status, "saved");
  assert.deepEqual(progress(seed).elementFragments, [fragment("element.fire", 2)]);
  assert.deepEqual(progress(seed).cardPoolEligibilityIds, []);
  const same = await right.evaluate(async () => (await import("/archive.js")).readR2Profile());
  assert.deepEqual(same.profile, seed.profile);

  const additions = [
    discoveries({
      blueprintIds: expectedBlueprints.slice(1, 2),
      elementFragments: [fragment("element.fire", 1), fragment("element.wood", 1)],
      cardPoolEligibilityIds: ["form.shotgun"],
    }),
    discoveries({
      blueprintIds: expectedBlueprints.slice(2),
      elementFragments: [fragment("element.fire", 1)],
      unlockedContentIds: ["boss.warden", "title.warden"],
    }),
  ];
  const writes = await Promise.all([left, right].map((page, index) =>
    page.evaluate(async ({ historical, discovery, index }) => {
      const { makeFullSettlement, saveR2Settlement } = await import("/archive.js");
      const packet = makeFullSettlement(historical, `run.fragment-tab-${index}`, discovery);
      return { packet, result: await saveR2Settlement(packet) };
    }, { historical: seed.profile, discovery: additions[index], index })));
  assert.deepEqual(writes.map(({ result }) => result.status), ["saved", "saved"]);
  assert.deepEqual(writes.map(({ result }) => progress(result).elementFragments.find(({ elementId }) => elementId === "element.fire").count).sort(),
    [3, 4]);
  assert.equal(writes.filter(({ result }) => progress(result).cardPoolEligibilityIds.includes("element.fire")).length, 1);
  const persisted = await left.evaluate(async () => (await import("/archive.js")).readR2Profile());
  assert.deepEqual(progress(persisted), discoveries({
    blueprintIds: expectedBlueprints,
    elementFragments: [fragment("element.fire", 4), fragment("element.wood", 1)],
    cardPoolEligibilityIds: ["element.fire", "form.shotgun"],
    unlockedContentIds: ["boss.warden", "title.warden", "weapon.smg"],
  }));
  assert.equal(persisted.profile.receipts.length, 3);
  return { historical: seed.profile, persisted, original: writes[0].packet };
}

async function abortAndRecover(page, { historical, persisted, original }) {
  const interrupted = await page.evaluate(async ({ historical, original, discovery }) => {
    const adapter = await import("/archive.js");
    const packet = adapter.makeFullSettlement(historical, "run.retry-full", discovery);
    const nativePut = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, key) {
      const request = nativePut.call(this, value, key);
      if (this.name === adapter.R2_ARCHIVE_STORE && key === adapter.R2_ARCHIVE_RECORD) this.transaction.abort();
      return request;
    };
    let interrupted;
    try {
      interrupted = await adapter.saveR2Settlement(packet);
    } finally {
      IDBObjectStore.prototype.put = nativePut;
    }
    const read = await adapter.readR2Profile();
    const key = adapter.R2_PENDING_PREFIX + packet.increment.runId;
    const conflicting = adapter.makeFullSettlement(historical, packet.increment.runId, { ...discovery, unlockedContentIds: [] });
    const recordedConflict = adapter.makeFullSettlement(historical, original.increment.runId,
      { ...original.increment.discovered, elementFragments: [{ elementId: "element.fire", count: 2 }] });
    return {
      interrupted, read, key, packet, pendingBytes: localStorage.getItem(key),
      exactReplay: (await adapter.saveR2Settlement(original)).status,
      pendingConflict: (await adapter.saveR2Settlement(conflicting)).status,
      recordedConflict: (await adapter.saveR2Settlement(recordedConflict)).status,
    };
  }, { historical, original, discovery: discoveries({
    elementFragments: [fragment("element.fire", 2), fragment("element.wood", 4)],
    unlockedContentIds: ["threat.high"],
  }) });
  assert.deepEqual(interrupted.interrupted, { status: "write-failed", pendingRetained: true });
  assert.deepEqual(interrupted.read, persisted);
  assert.equal(interrupted.pendingBytes, JSON.stringify(interrupted.packet));
  assert.equal(interrupted.exactReplay, "already-saved");
  assert.equal(interrupted.pendingConflict, "conflict");
  assert.equal(interrupted.recordedConflict, "conflict");

  await page.reload();
  const recovered = await page.evaluate(async ({ key, expectedBytes }) => {
    const adapter = await import("/archive.js");
    const bytesPreserved = localStorage.getItem(key) === expectedBytes;
    const pending = await adapter.readR2Pending();
    const packet = pending.packets[0];
    const saved = await adapter.saveR2Settlement(packet);
    const replay = await adapter.saveR2Settlement(packet);
    const reread = await adapter.readR2Profile();
    return { bytesPreserved, packet, saved, replay: replay.status, reread, cleared: localStorage.getItem(key) === null };
  }, { key: interrupted.key, expectedBytes: interrupted.pendingBytes });
  assert.ok(recovered.bytesPreserved);
  assert.deepEqual(recovered.packet, interrupted.packet);
  assert.equal(recovered.saved.status, "saved");
  assert.equal(recovered.replay, "already-saved");
  assert.ok(recovered.cleared);
  assert.equal(recovered.reread.profile.profileId, historical.profileId);
  assert.equal(recovered.reread.profile.receipts.length, 4);
  assert.deepEqual(progress(recovered.reread), discoveries({
    blueprintIds: expectedBlueprints,
    elementFragments: [fragment("element.fire", 4), fragment("element.wood", 4)],
    cardPoolEligibilityIds: ["element.fire", "element.wood", "form.shotgun"],
    unlockedContentIds: ["boss.warden", "threat.high", "title.warden", "weapon.smg"],
  }));
}

let browser;
try {
  browser = await chromium.launch({ channel: "msedge", headless: true });
  const context = await browser.newContext();
  const [left, right] = await Promise.all([open(context), open(context)]);
  const state = await concurrentFragments(left, right);
  await abortAndRecover(left, state);
  console.log(JSON.stringify({
    browser: browser.version(), nativeIndexedDB: true, tabs: 2, fire: "2/4 -> 3/4 -> 4/4",
    derivedPoolQualification: true, transactionAbortPreservedArchive: true,
    exactReplay: "already-saved", changedContentSameId: "conflict", retryAfterReload: true, cappedTotals: true,
  }));
} finally {
  await browser?.close();
  await new Promise((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
}
