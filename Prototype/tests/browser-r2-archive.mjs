import assert from "node:assert/strict";
import { once } from "node:events";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";
import { build } from "vite";

const blueprintIds = ["blueprint.smg.i", "blueprint.smg.ii", "blueprint.smg.iii"];

const artifact = await build({
  configFile: false,
  logLevel: "silent",
  build: {
    write: false,
    lib: { entry: fileURLToPath(new URL("../src/r2-archive.ts", import.meta.url)), formats: ["es"], fileName: "archive" },
  },
});
const compiled = (Array.isArray(artifact) ? artifact[0] : artifact).output.find((file) => file.type === "chunk" && file.isEntry);
assert.ok(compiled);

const server = createServer((request, response) => {
  if (request.url === "/archive.js") {
    response.writeHead(200, { "Content-Type": "text/javascript; charset=utf-8" });
    response.end(compiled.code);
  } else if (request.url === "/") {
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end("<!doctype html><html lang='en'><title>R2 archive adapter verification</title></html>");
  } else {
    response.writeHead(404);
    response.end();
  }
});
server.listen(0, "127.0.0.1");
await once(server, "listening");
const origin = "http://127.0.0.1:" + server.address().port;
let browser;

async function open(context) {
  const page = await context.newPage();
  assert.equal((await page.goto(origin + "/")).status(), 200);
  return page;
}

try {
  browser = await chromium.launch({ channel: "msedge" });
  const context = await browser.newContext();
  const left = await open(context);
  const right = await open(context);

  assert.equal(await left.evaluate(async () => (await (await import("/archive.js")).readR2Profile()).status), "missing");
  const [first, same] = await Promise.all([left, right].map((page) => page.evaluate(async () =>
    (await import("/archive.js")).ensureR2Profile())));
  assert.equal(first.status, "ok");
  assert.equal(same.status, "ok");
  assert.equal(first.profile.profileId, same.profile.profileId);

  const concurrent = await Promise.all([left, right].map((page, index) => page.evaluate(async ({ profile, ids }) => {
    const adapter = await import("/archive.js");
    const packet = adapter.makeR2Settlement(profile, adapter.createR2RunId(), ids);
    const result = await adapter.saveR2Settlement(packet);
    return { packet, status: result.status, committedBlueprints: result.profile?.archive.profile.progress.blueprintIds };
  }, { profile: first.profile, ids: index ? blueprintIds.slice(1) : blueprintIds.slice(0, 1) })));
  assert.deepEqual(concurrent.map(({ status }) => status), ["saved", "saved"]);
  assert.notEqual(concurrent[0].packet.increment.runId, concurrent[1].packet.increment.runId);
  assert.ok(concurrent.some(({ committedBlueprints }) => committedBlueprints?.length === 3),
    "A completed writer must report the full revision from both serialized transactions");

  await Promise.all([left.close(), right.close()]);
  const reopened = await open(context);
  const afterReopen = await reopened.evaluate(async ({ original, ids }) => {
    const adapter = await import("/archive.js");
    const current = await adapter.readR2Profile();
    const same = await adapter.saveR2Settlement(original);
    const clash = adapter.makeR2Settlement(original.history, original.increment.runId, ids);
    const conflict = await adapter.saveR2Settlement(clash);
    return { current, replay: same.status, conflict: conflict.status };
  }, { original: concurrent[0].packet, ids: blueprintIds.slice(1) });
  assert.equal(afterReopen.current.status, "ok");
  assert.deepEqual(afterReopen.current.profile.archive.profile.progress.blueprintIds, blueprintIds);
  assert.deepEqual(afterReopen.current.profile.archive.profile.progress.unlockedContentIds, ["weapon.smg"]);
  assert.equal(afterReopen.current.profile.receipts.length, 2);
  assert.equal(afterReopen.replay, "already-saved");
  assert.equal(afterReopen.conflict, "conflict");

  const failed = await reopened.evaluate(async (ids) => {
    const adapter = await import("/archive.js");
    const prior = (await adapter.readR2Profile()).profile;
    const packet = adapter.makeR2Settlement(prior, adapter.createR2RunId(), ids);
    const nativePut = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (value, key) {
      const request = nativePut.call(this, value, key);
      if (this.name === adapter.R2_ARCHIVE_STORE && key === adapter.R2_ARCHIVE_RECORD) this.transaction.abort();
      return request;
    };
    try {
      return { result: await adapter.saveR2Settlement(packet), prior: await adapter.readR2Profile(), export: JSON.stringify(packet) };
    } finally {
      IDBObjectStore.prototype.put = nativePut;
    }
  }, blueprintIds.slice(0, 1));
  assert.deepEqual(failed.result, { status: "write-failed", pendingRetained: true });
  assert.equal(failed.prior.profile.receipts.length, 2);

  await reopened.reload();
  const retried = await reopened.evaluate(async () => {
    const adapter = await import("/archive.js");
    const loaded = await adapter.readR2Pending();
    const packet = loaded.packets[0];
    const nativeRemove = Storage.prototype.removeItem;
    Storage.prototype.removeItem = function (key) {
      if (key.startsWith(adapter.R2_PENDING_PREFIX)) throw new DOMException("Test-only cleanup refusal", "SecurityError");
      return nativeRemove.call(this, key);
    };
    try {
      const result = await adapter.saveR2Settlement(packet);
      return { result, packet, key: adapter.R2_PENDING_PREFIX + packet.increment.runId };
    } finally {
      Storage.prototype.removeItem = nativeRemove;
    }
  });
  assert.equal(retried.result.status, "saved");
  assert.equal(retried.result.pendingRetained, true);
  assert.equal(retried.packet.increment.runId, JSON.parse(failed.export).increment.runId);

  await reopened.reload();
  const residue = await reopened.evaluate(async () => (await import("/archive.js")).readR2Pending());
  assert.deepEqual(residue, { status: "ok", packets: [] });
  await reopened.waitForFunction((key) => localStorage.getItem(key) === null, retried.key);

  const isolated = await browser.newContext();
  const recovery = await open(isolated);
  const recovered = await recovery.evaluate(async (text) => {
    const adapter = await import("/archive.js");
    const before = await adapter.readR2Profile();
    const { packet } = adapter.decodeR2Pending(text);
    const blocked = await adapter.saveR2Settlement(packet);
    const restored = await adapter.saveR2Settlement(packet, { allowCreate: true });
    return { before, blocked, restored };
  }, failed.export);
  assert.deepEqual(recovered.before, { status: "missing" });
  assert.equal(recovered.blocked.status, "missing-profile");
  assert.equal(recovered.restored.status, "saved");
  assert.equal(recovered.restored.profile.profileId, first.profile.profileId);
  assert.equal(recovered.restored.profile.receipts.length, 3);
  assert.deepEqual(recovered.restored.profile.archive.profile.progress.blueprintIds, blueprintIds);

  const failures = await recovery.evaluate(async (text) => {
    const adapter = await import("/archive.js");
    const future = JSON.stringify({ ...(await adapter.readR2Profile()).profile, schemaVersion: 2 });
    const db = await new Promise((resolve, reject) => {
      const request = indexedDB.open(adapter.R2_ARCHIVE_DB, 1);
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
    const transaction = (mode, action) => new Promise((resolve, reject) => {
      const tx = db.transaction(adapter.R2_ARCHIVE_STORE, mode);
      const request = action(tx.objectStore(adapter.R2_ARCHIVE_STORE));
      tx.oncomplete = () => resolve(request.result);
      tx.onabort = () => reject(tx.error);
    });
    try {
      const report = [];
      for (const raw of ["{", future]) {
        await transaction("readwrite", (store) => store.put(raw, adapter.R2_ARCHIVE_RECORD));
        const { packet } = adapter.decodeR2Pending(text);
        report.push({
          read: (await adapter.readR2Profile()).status,
          start: (await adapter.ensureR2Profile()).status,
          restore: (await adapter.saveR2Settlement(packet, { allowCreate: true })).status,
          preserved: await transaction("readonly", (store) => store.get(adapter.R2_ARCHIVE_RECORD)) === raw,
        });
      }
      return report;
    } finally {
      db.close();
    }
  }, failed.export);
  assert.deepEqual(failures, [
    { read: "corrupt", start: "corrupt", restore: "corrupt", preserved: true },
    { read: "unsupported-version", start: "unsupported-version", restore: "unsupported-version", preserved: true },
  ]);

  console.log(JSON.stringify({
    browser: browser.version(), test: "compiled R2 archive adapter", nativeIndexedDB: true, serializedWriteResults: true,
    isolatedBrowserContexts: true, simultaneousWrites: 2, reloads: 2, reopenedOriginalTab: true,
    exactReplay: "already-saved", alteredReplay: "conflict", savedBlueprints: blueprintIds.length,
    transactionAbortRetrySameRun: true, stalePendingCleanup: true, recoveryIntoMissingProfile: true,
    corruptAndFuturePreserved: true,
  }));
} finally {
  await browser?.close();
  await new Promise((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
}
