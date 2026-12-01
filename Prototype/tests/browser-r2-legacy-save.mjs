import assert from "node:assert/strict";
import { mkdtemp, readFile, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";
import { openBrowserTestServer } from "./browser-regression-server.mjs";

// Fixed field names from R2.0. Generating these with the current serializer would
// allow a breaking change to the reader and writer to pass the same test.
const blueprints = ["blueprint.smg.i", "blueprint.smg.ii", "blueprint.smg.iii"];
const discoveries = (ids) => ({ blueprintIds: ids, elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [] });
const increment = (runId, ids) => ({ schemaVersion: 1, recordType: "run-increment", runId, discovered: discoveries(ids) });
const previous = increment("run.old-return", [blueprints[0]]);
const pending = increment("run.old-pending", blueprints.slice(1));
const history = {
  schemaVersion: 1, recordType: "r2-profile", profileId: "profile.compatibility",
  archive: {
    schemaVersion: 1, recordType: "archive",
    profile: { schemaVersion: 1, recordType: "permanent-profile", progress: discoveries([blueprints[0]]) },
    settlements: [{ schemaVersion: 1, recordType: "settlement", runId: previous.runId, outcome: "success", archiveCommitted: true }],
  },
  receipts: [previous],
};
const packet = { schemaVersion: 1, recordType: "r2-pending", outcome: "success", profileId: history.profileId, history, increment: pending };
const storageKey = "estd.r2.pending.v1." + pending.runId;

async function accessOldDatabase(page, initial) {
  return page.evaluate(({ initial, packet, storageKey }) => new Promise((resolve, reject) => {
    const request = indexedDB.open("estd.r2.archive", 1);
    request.onerror = () => reject(request.error);
    request.onupgradeneeded = () => request.result.createObjectStore("state");
    request.onsuccess = () => {
      const db = request.result;
      const tx = db.transaction("state", initial ? "readwrite" : "readonly");
      const store = tx.objectStore("state");
      const operation = initial ? store.put(JSON.stringify(initial), "profile") : store.get("profile");
      tx.onabort = () => reject(tx.error);
      tx.oncomplete = () => {
        db.close();
        if (initial) localStorage.setItem(storageKey, JSON.stringify(packet));
        resolve(initial ? null : operation.result);
      };
    };
  }), { initial, packet, storageKey });
}

const service = process.env.ESTD_PLAYTEST_URL ? { url: process.env.ESTD_PLAYTEST_URL, close: async () => {} }
  : await openBrowserTestServer({ playtest: true });
const stage = process.argv[2];
const preparing = stage === "prepare" || stage === "prepare-v1";
let browser;
async function replay() {
  const origin = new URL("/", service.url).href;
  let page;
  if (preparing || stage === "recover") {
    const record = process.env.ESTD_UPGRADE_RECORD;
    assert.ok(record && process.env.ESTD_PLAYTEST_URL, "Specify a local test record path and the existing origin");
    let directory;
    if (preparing) {
      directory = await mkdtemp(join(tmpdir(),"estd-upgrade-"));
      await writeFile(record,JSON.stringify({ directory,origin }),{flag:"wx"});
    } else {
      const saved = JSON.parse(await readFile(record,"utf8"));
      assert.equal(saved.origin,origin);
      assert.ok(saved.directory.startsWith(join(tmpdir(),"estd-upgrade-")));
      directory = saved.directory;
    }
    browser = await chromium.launchPersistentContext(directory,{channel:"msedge",headless:true});
    page = browser.pages()[0] ?? await browser.newPage();
  } else {
    browser = await chromium.launch({ channel: "msedge",headless:true });
    page = await browser.newPage();
  }
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  await page.goto(origin);
  if (stage !== "recover") {
    await page.locator("#r2-start:enabled").waitFor();
    assert.equal(await accessOldDatabase(page),undefined);
    await accessOldDatabase(page, history);
    await page.reload();
  }
  await page.locator("#r2-retry-save:visible").waitFor();
  assert.match(await page.locator("#r2-archive-ids").innerText(), /1\/3/);
  if (preparing) {
    assert.equal(await page.locator("#full-shelter-map").count(), stage === "prepare-v1" ? 1 : 0);
    const source = await bundleName(page);
    console.log(JSON.stringify({stage,origin,bundle:source,legacyProfile:true,pending:true}));
    return;
  }
  if (stage === "recover") assert.equal(await page.locator("#full-shelter-map").count(),1);
  await page.locator("#r2-retry-save").click();
  await page.waitForFunction(() => document.querySelector("#r2-save")?.dataset.status === "saved");
  const once = await accessOldDatabase(page);
  const result = JSON.parse(once);
  assert.equal(result.profileId, history.profileId);
  assert.deepEqual(result.receipts, [previous, pending]);
  assert.deepEqual(result.archive.profile.progress.blueprintIds, blueprints);
  assert.deepEqual(result.archive.profile.progress.unlockedContentIds, ["weapon.smg"]);
  assert.equal(await page.evaluate((key) => localStorage.getItem(key), storageKey), null);

  await page.reload();
  await page.locator("#r2-import:enabled").waitFor();
  page.once("dialog", (dialog) => dialog.accept());
  await page.locator("#r2-import").setInputFiles({ name: "retry.json", mimeType: "application/json", buffer: Buffer.from(JSON.stringify(packet)) });
  await page.waitForFunction(() => document.querySelector("#r2-save")?.dataset.status === "saved");
  assert.equal(await accessOldDatabase(page), once);
  assert.equal(await page.locator("#r2-carry").isEnabled(), true);
  assert.deepEqual(errors, []);
  const bundle = await bundleName(page);
  console.log(JSON.stringify({ browser: stage ? browser.browser().version() : browser.version(), origin, bundle, initialBlueprints: 1, recoveredBlueprints: 3,
    totalReceipts: result.receipts.length, repeatIdentical: true, pendingCleared: true }));
}
async function bundleName(page) {
  const bundle = await page.evaluate(() => performance.getEntriesByType("resource").map(({ name }) => new URL(name).pathname)
    .find((path) => /\/assets\/r1-main-[^/]+\.js$/.test(path)));
  assert.ok(bundle);
  if (process.env.ESTD_R2_EXPECT_BUNDLE) assert.equal(bundle, "/assets/" + process.env.ESTD_R2_EXPECT_BUNDLE);
  return bundle;
}

try { await replay(); } finally {
  try { await browser?.close(); } finally { await service.close(); }
}
