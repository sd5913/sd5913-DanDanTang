import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { extname } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";
import { build } from "vite";
import { BLUEPRINT_IDS } from "../src/r2-config.ts";
import { R2_ARCHIVE_DB, R2_ARCHIVE_RECORD, R2_ARCHIVE_STORE, R2_PENDING_PREFIX, R2_PROFILE_KEY } from "../src/r2-archive.ts";

const root = fileURLToPath(new URL("..", import.meta.url));
const fixtureName = "__estdR2FixtureRun";
const faults = "__estdR2FixtureFaults";
const mime = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css" };
const pendingPrefix = R2_PENDING_PREFIX;
const profileKey = R2_PROFILE_KEY;
const database = { name: R2_ARCHIVE_DB, store: R2_ARCHIVE_STORE, record: R2_ARCHIVE_RECORD };
const archiveIds = (profile) => profile?.archive.profile.progress.blueprintIds;

async function fixtureServer() {
  let instrumented = false;
  const compiled = await build({
    root, mode: "r2-regression", logLevel: "silent", build: { write: false },
    plugins: [{
      name: "r2-browser-scenario-fixture",
      enforce: "pre",
      transform(code, id) {
        if (!id.replaceAll("\\", "/").endsWith("/src/r1-main.ts")) return;
        instrumented = true;
        // Expose the actual run solely inside this ephemeral build. No shipped browser hook.
        return code + "\nObject.defineProperty(window, '" + fixtureName + "', { get: () => run });\n";
      },
    }],
  });
  assert.ok(instrumented, "Expected the fixture build to load the current playtest module");
  const output = Array.isArray(compiled) ? compiled[0].output : compiled.output;
  const byName = new Map(output.map((item) => [item.fileName, item]));
  const server = createServer((request, response) => {
    const path = new URL(request.url, "http://127.0.0.1").pathname;
    const name = path === "/" ? "index.html" : path.slice(1);
    const file = byName.get(name);
    if (!file) return response.writeHead(404).end();
    const content = file.type === "chunk" ? file.code : file.source;
    response.writeHead(200, { "Content-Type": (mime[extname(name)] ?? "application/octet-stream") + "; charset=utf-8" });
    response.end(content);
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  return { server, origin: "http://127.0.0.1:" + server.address().port };
}

function profileWithFirstBlueprint() {
  const found = {
    blueprintIds: [BLUEPRINT_IDS[0]], elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [],
  };
  const runId = "run.fixture-history";
  return {
    schemaVersion: 1, recordType: "r2-profile", profileId: "profile.fixture-history",
    archive: {
      schemaVersion: 1, recordType: "archive",
      profile: { schemaVersion: 1, recordType: "permanent-profile", progress: found },
      settlements: [{ schemaVersion: 1, recordType: "settlement", runId, outcome: "success", archiveCommitted: true }],
    },
    receipts: [{ schemaVersion: 1, recordType: "run-increment", runId, discovered: found }],
  };
}

async function open(context, url, seed) {
  const page = await context.newPage();
  await page.setViewportSize({ width: 1280, height: 900 });
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  assert.equal((await page.goto(url + "/?seed=" + seed))?.status(), 200);
  await page.locator("#r2-start").waitFor();
  return { page, errors };
}

async function profileBytesAt(page, replacement) {
  return page.evaluate(async ({ database, replacement }) => {
    const db = await new Promise((resolve, reject) => {
      const request = indexedDB.open(database.name, 1);
      request.onupgradeneeded = () => request.result.createObjectStore(database.store);
      request.onerror = () => reject(request.error);
      request.onsuccess = () => resolve(request.result);
    });
    try {
      return await new Promise((resolve, reject) => {
        const write = replacement !== undefined;
        const transaction = db.transaction(database.store, write ? "readwrite" : "readonly");
        const store = transaction.objectStore(database.store);
        const request = write ? store.put(replacement, database.record) : store.get(database.record);
        transaction.onabort = () => reject(transaction.error);
        transaction.oncomplete = () => resolve(write ? replacement : request.result ?? null);
      });
    } finally { db.close(); }
  }, { database, replacement });
}

async function profileAt(page) {
  const bytes = await profileBytesAt(page);
  return bytes === null ? null : JSON.parse(bytes);
}

async function start(page) {
  await page.locator("#r2-start").click();
  await page.waitForFunction((name) => window[name]?.expedition, fixtureName);
  await page.locator("#r2-loadout").waitFor({ state: "hidden" });
}

async function positionAt(page, where, blueprintId) {
  await page.evaluate(({ name, where, blueprintId }) => {
    const run = window[name];
    const cell = where === "extraction" ? run.expedition.extraction
      : run.pickups.find((item) => item.blueprintId === blueprintId)?.cell;
    if (!cell) throw new Error("Fixture landmark missing");
    run.player.reset(cell);
  }, { name: fixtureName, where, blueprintId });
  await page.waitForFunction(({ name, action }) =>
    window[name].interaction() === action && !document.getElementById("r2-interact").disabled,
  { name: fixtureName, action: where === "extraction" ? "extract" : "pickup" });
}

async function collect(page, blueprintId) {
  await positionAt(page, "pickup", blueprintId);
  await page.keyboard.press("e");
  await page.waitForFunction(({ name, id }) => window[name].weapons.discoveredBlueprints.includes(id),
    { name: fixtureName, id: blueprintId });
}

async function mode(page, state) {
  await page.locator('#r2-save[data-status="' + state + '"]').waitFor({ timeout: 10_000 });
}

async function lossCase(browser, origin) {
  const context = await browser.newContext();
  try {
    const history = profileWithFirstBlueprint();
    const { page, errors } = await open(context, origin, 515);
    await page.evaluate(({ key, value }) => localStorage.setItem(key, JSON.stringify(value)), { key: profileKey, value: history });
    await page.reload();
    await page.waitForFunction(() => document.getElementById("r2-archive-ids").textContent.includes("1/3"));
    await start(page);
    assert.deepEqual(await profileAt(page), history, "Starting migrates validated historical I to IndexedDB");
    await collect(page, BLUEPRINT_IDS[1]);
    await collect(page, BLUEPRINT_IDS[2]);
    await page.keyboard.press("2");
    const temporary = await page.evaluate((name) => {
      const run = window[name];
      return { usable: run.weapons.slot === 2 && run.weapons.reserve === null, runId: run.runId };
    }, fixtureName);
    assert.equal(temporary.usable, true);
    await page.evaluate((name) => {
      const run = window[name];
      run.player.reset({ col: 26, row: 92 });
      run.health = 2;
      run.forces.hitCamp(3, run.time);
    }, fixtureName);
    await page.locator('#r1-state[data-phase="lost"]').waitFor({ timeout: 10_000 });
    const battle = await page.evaluate((name) => ({ health: window[name].health, stats: window[name].forces.stats }), fixtureName);
    assert.equal(battle.health, 0);
    assert.ok(battle.stats.playerHits > 0, "A live enemy must deliver the fatal hit");
    assert.deepEqual(await profileAt(page), history);

    await page.close();
    const reopened = await open(context, origin, 515);
    await reopened.page.waitForFunction(() => document.getElementById("r2-archive-ids").textContent.includes("1/3"));
    assert.deepEqual(archiveIds(await profileAt(reopened.page)), [BLUEPRINT_IDS[0]]);
    assert.equal(await reopened.page.locator("#r2-carry").isDisabled(), true);
    await start(reopened.page);
    const nextRun = await reopened.page.evaluate((name) => ({
      id: window[name].runId, temporary: window[name].weapons.discoveredBlueprints,
      miningLevel: window[name].progression.levels["research.player.mining"],
    }), fixtureName);
    assert.notEqual(nextRun.id, temporary.runId);
    assert.deepEqual(nextRun.temporary, []);
    assert.equal(nextRun.miningLevel, 0);
    assert.deepEqual([...errors, ...reopened.errors], []);
    return { seed: 515, fixture: "history I, placement at II/III and 2 HP; native lookup and fatal enemy contact",
      temporaryUnlimited: true, finalHP: battle.health, playerHits: battle.stats.playerHits,
      reopenedBlueprints: [BLUEPRINT_IDS[0]], migratedLegacyHistory: true, distinctRunIds: true };
  } finally { await context.close(); }
}

async function writeFault(page) {
  await page.evaluate(({ name, database, prefix }) => {
    const put = IDBObjectStore.prototype.put;
    const removeItem = Storage.prototype.removeItem;
    const control = { writes: 0, blockProfile: true, blockCleanup: false };
    window[name] = control;
    IDBObjectStore.prototype.put = function (value, key) {
      const request = put.call(this, value, key);
      if (this.name === database.store && key === database.record) {
        control.writes += 1;
        if (control.blockProfile) this.transaction.abort();
      }
      return request;
    };
    Storage.prototype.removeItem = function (position) {
      if (control.blockCleanup && position.startsWith(prefix)) throw new DOMException("Fixture cleanup refusal", "SecurityError");
      return removeItem.call(this, position);
    };
  }, { name: faults, database, prefix: pendingPrefix });
}

async function exportAt(page) {
  const event = page.waitForEvent("download");
  await page.locator("#r2-export").click();
  const download = await event;
  const bytes = await readFile(await download.path());
  return { text: bytes.toString("utf8"), bytes };
}

async function importAt(page, bytes, expectConfirmation = true) {
  const confirmation = expectConfirmation ? page.waitForEvent("dialog").then((dialog) => dialog.accept()) : undefined;
  await page.locator("#r2-import").setInputFiles({
    name: "fixture-recovered.json", mimeType: "application/json", buffer: bytes,
  });
  await confirmation;
}

async function saveFaultCase(browser, origin) {
  const context = await browser.newContext({ acceptDownloads: true });
  const recovery = await browser.newContext();
  const corrupt = await browser.newContext();
  try {
    const { page, errors } = await open(context, origin, 12);
    assert.equal(await profileAt(page), null);
    await start(page);
    const before = await profileAt(page);
    assert.deepEqual(archiveIds(before), []);
    await collect(page, BLUEPRINT_IDS[0]);
    await writeFault(page);
    await positionAt(page, "extraction");
    await page.keyboard.press("e");
    await page.waitForFunction((name) => window[name].extractionEndsAt !== undefined, fixtureName);
    await page.keyboard.press("f");
    await page.waitForFunction((name) => window[name].extractionCancellation === "action", fixtureName);
    await page.keyboard.press("e");
    await page.locator('#r1-state[data-phase="won"]').waitFor({ timeout: 8_000 });
    await mode(page, "failed");
    assert.match(await page.locator("#r2-save-text").innerText(), /暂存/);
    assert.deepEqual(await profileAt(page), before);
    const runId = await page.evaluate((name) => window[name].runId, fixtureName);
    const pendingKey = pendingPrefix + runId;
    const pending = await page.evaluate((key) => localStorage.getItem(key), pendingKey);
    const exported = await exportAt(page);
    assert.deepEqual(JSON.parse(exported.text), JSON.parse(pending));
    assert.equal(JSON.parse(exported.text).increment.runId, runId);
    assert.equal(await page.locator("#r2-start").isDisabled(), true);

    await page.evaluate((name) => {
      window[name].blockProfile = false;
      window[name].blockCleanup = true;
    }, faults);
    await page.locator("#r2-retry-save").click();
    await mode(page, "saved");
    const saved = await profileAt(page);
    assert.deepEqual(archiveIds(saved), [BLUEPRINT_IDS[0]]);
    assert.equal(saved.receipts.length, 1);
    assert.equal(saved.receipts[0].runId, runId);
    assert.equal(await page.evaluate((name) => window[name].writes, faults), 2);
    assert.notEqual(await page.evaluate((key) => localStorage.getItem(key), pendingKey), null);
    await page.reload();
    await page.waitForFunction((key) => localStorage.getItem(key) === null, pendingKey);
    assert.deepEqual(await profileAt(page), saved);

    const imported = await open(recovery, origin, 12);
    assert.equal(await profileAt(imported.page), null);
    await importAt(imported.page, exported.bytes);
    await mode(imported.page, "saved");
    assert.deepEqual(await profileAt(imported.page), saved);
    // Delay the fixture's file read to exercise the actual setup controls while import is busy.
    await imported.page.evaluate(() => {
      const nativeText = File.prototype.text;
      File.prototype.text = function () {
        return new Promise((resolve) => {
          window.__estdReleaseFixtureFile = () => {
            File.prototype.text = nativeText;
            resolve(nativeText.call(this));
          };
        });
      };
    });
    const duplicate = importAt(imported.page, exported.bytes);
    await imported.page.waitForFunction(() => typeof window.__estdReleaseFixtureFile === "function");
    try {
      assert.equal(await imported.page.locator("#r2-start").isDisabled(), true);
    } finally {
      await imported.page.evaluate(() => window.__estdReleaseFixtureFile());
    }
    await duplicate;
    await mode(imported.page, "saved");
    assert.deepEqual(await profileAt(imported.page), saved);

    // A fresh run started directly on the recovered page must settle independently.
    await start(imported.page);
    const secondId = await imported.page.evaluate((name) => window[name].runId, fixtureName);
    assert.notEqual(secondId, runId);
    await collect(imported.page, BLUEPRINT_IDS[1]);
    await positionAt(imported.page, "extraction");
    await imported.page.keyboard.press("e");
    await mode(imported.page, "saved");
    const second = await profileAt(imported.page);
    assert.deepEqual(archiveIds(second), BLUEPRINT_IDS.slice(0, 2));
    assert.deepEqual(second.receipts.map((receipt) => receipt.runId), [runId, secondId]);

    const damaged = await open(corrupt, origin, 12);
    await profileBytesAt(damaged.page, "broken-profile");
    await damaged.page.reload();
    await damaged.page.waitForFunction(() => document.getElementById("r2-profile-status").textContent.includes("损坏"));
    assert.equal(await damaged.page.locator("#r2-start").isDisabled(), true);
    // A valid import must report the existing corruption without opening settlement UI.
    const status = damaged.page.locator("#r2-profile-status");
    await status.evaluate((element) => { element.textContent = "等待导入"; });
    await importAt(damaged.page, exported.bytes, false);
    await damaged.page.waitForFunction(() => document.getElementById("r2-profile-status").textContent.includes("损坏"));
    assert.equal(await damaged.page.locator("#r2-save").isHidden(), true);
    assert.equal(await profileBytesAt(damaged.page), "broken-profile");
    assert.deepEqual([...errors, ...imported.errors, ...damaged.errors], []);
    return { seed: 12, fixture: "placed at pickup and extraction; native E, disclosure, save, download and import",
      deliberateReloadCanceledExtraction: true, transactionAborted: true, writeAttempts: 2, sameRunReceipt: true, pendingCleanupRecoveredOnReload: true,
      restoredIntoMissingProfile: true, duplicateRestoreIgnored: true, startDisabledDuringFileRead: true,
      directSecondRunSaved: true, corruptProfilePreserved: true };
  } finally { await Promise.all([context.close(), recovery.close(), corrupt.close()]); }
}

const { server, origin } = await fixtureServer();
let browser;
try {
  browser = await chromium.launch({ channel: "msedge" });
  const loss = await lossCase(browser, origin);
  const save = await saveFaultCase(browser, origin);
  console.log(JSON.stringify({ kind: "controlled R2 browser fixture", browser: browser.version(), loss, save }, null, 2));
} finally {
  await browser?.close();
  server.close();
}
