import assert from "node:assert/strict";
import { mkdtemp, realpath, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { pathToFileURL } from "node:url";
import { chromium } from "playwright-core";
import { R1 } from "../src/r1-config.ts";
import { BLUEPRINT_IDS, R2 } from "../src/r2-config.ts";
import { R2_ARCHIVE_DB, R2_ARCHIVE_RECORD, R2_ARCHIVE_STORE } from "../src/r2-archive.ts";
import { createR2World } from "../src/r2-world.ts";
import { openBrowserTestServer } from "./browser-regression-server.mjs";

const TILE = 24;
const OPENING = { col: 19, row: 92 };
const CAMP = { col: 29, row: 92 };
const WALL = { col: 23, row: 92 };
const FIRST_TIER_II = { col: 19, row: 65 };
const FIRST_TIER_III = { col: 19, row: 33 };
const MATCHED_PISTOL_TILE = { col: 19, row: 63 };
const BUILD_BUTTONS = { base: "#r1-buy-base", tower: "#r1-buy-tower", wall: "#r1-buy-wall" };
const PRESS_KEYS = { col: ["A", "D"], row: ["W", "S"] };
const directions = [[1, 0], [0, -1], [-1, 0], [0, 1]];
const center = ({ col, row }) => ({ x: (col + 0.5) * TILE, y: (row + 0.5) * TILE });
const position = (state) => ({ col: state.playerCol, row: state.playerRow });
const key = ({ col, row }) => row * 100 + col;
const same = (a, b) => a.col === b.col && a.row === b.row;
const numeric = [
  "elapsedMs", "playerX", "playerY", "playerCol", "playerRow", "cameraX", "cameraY", "scale", "viewWidth", "viewHeight",
  "hoverCol", "hoverRow", "hoverHp", "hoverMaxHp", "hoverTerrainLevel", "hoverSoilDamage", "slot", "magazineAmmo", "smgFires",
  "baseSpending", "production", "supplies", "mining", "kills", "refunds", "researchSpending", "spending",
  "firstBaseAt", "firstBlueprintAt", "firstSmgAt", "firstResearchAt",
  "campHp", "campDestroyedAt", "firstDepartureAt", "firstBreachAt", "towerHits", "wallHits",
  "spawned", "killed", "enemyCount", "peakActive", "shotsFired", "firstEnemyHitAt",
];
const arrays = ["visibleEnemies", "blueprints", "knownBlueprints"];
const tierRecords = ["soilHitsByTier", "soilBreaksByTier", "firstSoilBreakAt"];

async function snapshot(page) {
  return page.evaluate(({ numeric, arrays, tierRecords }) => {
    const data = { ...document.querySelector("#r1-status")?.dataset };
    const text = (id) => document.getElementById(id)?.textContent?.trim() ?? "";
    for (const name of numeric) if (data[name] !== undefined && data[name] !== "") data[name] = Number(data[name]);
    for (const name of arrays) data[name] = JSON.parse(data[name] || "[]");
    for (const name of tierRecords) data[name] = JSON.parse(data[name] || "{}");
    for (const name of ["gold", "health"]) data[name] = Number(text("r1-" + name).split("/")[0]);
    data.phase = document.querySelector("#r1-state")?.dataset.phase;
    data.ammo = text("r1-ammo");
    data.inspected = text("r1-hover");
    data.save = document.querySelector("#r2-save")?.dataset.status;
    data.origin = location.origin;
    data.bundle = performance.getEntriesByType("resource").map(({ name }) => new URL(name).pathname)
      .find((name) => /\/assets\/r[12]-main-[^/]+\.js$/.test(name));
    return data;
  }, { numeric, arrays, tierRecords });
}

async function waitField(page, field, minimum, timeout = 8_000) {
  await page.waitForFunction(({ field, minimum }) => {
    const data = document.querySelector("#r1-status")?.dataset;
    return Number(data?.[field] || 0) >= minimum || document.querySelector("#r1-state")?.dataset.phase === "lost";
  }, { field, minimum }, { timeout });
  const state = await snapshot(page);
  assert.notEqual(state.phase, "lost", JSON.stringify(state));
  assert.ok(state[field] >= minimum, JSON.stringify(state));
  return state;
}

async function openSetup(page, url, seed) {
  const launch = new URL("/", url);
  launch.searchParams.set("seed", String(seed));
  launch.searchParams.set("r1metrics", "1");
  assert.equal((await page.goto(launch.href))?.status(), 200);
  await page.locator("#r2-start").waitFor();
}

async function persistedProfile(page, fixture) {
  const raw = await page.evaluate(({ database, storeName, record, fixture }) => new Promise((resolve, reject) => {
    const open = indexedDB.open(database, 1);
    open.onerror = () => reject(open.error);
    open.onupgradeneeded = () => {
      if (fixture) open.result.createObjectStore(storeName);
      else open.transaction.abort();
    };
    open.onsuccess = () => {
      const db = open.result;
      const transaction = db.transaction(storeName, fixture ? "readwrite" : "readonly");
      const store = transaction.objectStore(storeName);
      const request = fixture ? store.put(JSON.stringify(fixture), record) : store.get(record);
      transaction.oncomplete = () => {
        db.close();
        resolve(fixture ? null : request.result ?? null);
      };
      transaction.onabort = () => {
        db.close();
        reject(transaction.error);
      };
    };
  }), { database: R2_ARCHIVE_DB, storeName: R2_ARCHIVE_STORE, record: R2_ARCHIVE_RECORD, fixture });
  return raw === null ? null : JSON.parse(raw);
}

async function start(page, carry = false) {
  if (carry) {
    const button = page.locator("#r2-carry");
    if (await button.getAttribute("type") === "checkbox") await button.check();
    else await button.click();
  }
  await page.locator("#r2-start").click();
  await waitField(page, "viewWidth", 1);
  const state = await snapshot(page);
  assert.equal(state.phase, "playing");
  assert.equal(state.gold, 0);
  for (const field of ["permit", "permitSpending", "permit2At", "permit3At"]) assert.equal(state[field], undefined);
  assert.equal(await page.locator("#r2-permit-status, #r2-permit").count(), 0);
  assert.ok(state.elapsedMs < 4_000, "The loadout screen does not advance the simulation");
  assert.ok(state.runId && state.bundle, "A fresh run exposes its unique ID and production bundle");
  assert.equal(state.contentVersion, R2.contentVersion);
  if (process.env.ESTD_R2_EXPECT_BUNDLE) assert.equal(state.bundle, "/assets/" + process.env.ESTD_R2_EXPECT_BUNDLE);
  return state;
}

async function aim(page, point) {
  const { cameraX, cameraY, scale, viewWidth, viewHeight } = await snapshot(page);
  const box = await page.locator("#r1-canvas").boundingBox();
  assert.ok(box && scale > 0);
  const x = (point.x - cameraX) * scale * box.width / viewWidth;
  const y = (point.y - cameraY) * scale * box.height / viewHeight;
  assert.ok(x >= 0 && y >= 0 && x < box.width && y < box.height,
    JSON.stringify({ point, cameraX, cameraY, scale, box }));
  await page.mouse.move(box.x + x, box.y + y);
}

async function hover(page, target) {
  await aim(page, center(target));
  await page.waitForFunction(({ col, row }) => {
    const hit = document.querySelector("#r1-status")?.dataset;
    return Number(hit?.hoverCol) === col && Number(hit?.hoverRow) === row;
  }, target, { timeout: 3_000 });
  return snapshot(page);
}

async function walk(page, target) {
  const destination = center(target);
  for (const [axis, field, value] of [["col", "playerX", destination.x], ["row", "playerY", destination.y]]) {
    const current = (await snapshot(page))[field];
    if (Math.abs(current - value) < 2) continue;
    const direction = current < value ? 1 : -1;
    const keyName = PRESS_KEYS[axis][direction < 0 ? 0 : 1];
    await page.keyboard.down(keyName);
    try {
      await page.waitForFunction(({ field, value, direction }) => {
        const data = document.querySelector("#r1-status")?.dataset;
        return direction * (value - Number(data?.[field])) <= 2
          || document.querySelector("#r1-state")?.dataset.phase === "lost";
      }, { field, value, direction }, { timeout: 14_000 });
    } finally {
      await page.keyboard.up(keyName);
    }
  }
  const state = await snapshot(page);
  assert.equal(state.phase, "playing", JSON.stringify(state));
  assert.deepEqual(position(state), target);
}

function routeTools(page, world) {
  const excavated = new Set();
  const barriers = new Set();
  const tile = (point) => excavated.has(key(point)) ? { terrain: "empty", terrainLevel: 0 } : world.map.getCell(point);
  const open = (point) => tile(point)?.terrain === "empty" && !barriers.has(key(point));

  async function dig(target) {
    const before = await hover(page, target);
    if (before.hoverTerrain === "empty") {
      excavated.add(key(target));
      return;
    }
    assert.equal(before.hoverTerrain, "dirt", JSON.stringify({ target, before }));
    assert.ok(before.hoverSoilDamage > 0, "The target is the current valid soil impact");
    const tier = before.hoverTerrainLevel;
    await page.mouse.down();
    try {
      await page.waitForFunction(({ col, row }) => {
        const data = document.querySelector("#r1-status")?.dataset;
        return (Number(data?.hoverCol) === col && Number(data?.hoverRow) === row && data?.hoverTerrain === "empty")
          || document.querySelector("#r1-state")?.dataset.phase === "lost";
      }, target, { timeout: 40_000 });
    } finally {
      await page.mouse.up();
    }
    const after = await snapshot(page);
    assert.equal(after.phase, "playing", JSON.stringify({ target, after }));
    assert.equal(after.soilBreaksByTier[tier], before.soilBreaksByTier[tier] + 1);
    excavated.add(key(target));
    return {
      target, tier, startHp: before.hoverHp, damage: before.hoverSoilDamage, slot: before.slot,
      startAmmo: before.magazineAmmo, startReserve: before.reserve, endAmmo: after.magazineAmmo, endReserve: after.reserve,
      hits: after.soilHitsByTier[tier] - before.soilHitsByTier[tier],
      startedAtMs: before.elapsedMs, completedAtMs: after.elapsedMs, elapsedMs: after.elapsedMs - before.elapsedMs,
    };
  }

  async function spine(target) {
    let from = position(await snapshot(page));
    assert.ok(from.col === target.col || from.row === target.row, "Spine segment must follow one grid axis");
    const dx = Math.sign(target.col - from.col);
    const dy = Math.sign(target.row - from.row);
    let destination = from;
    while (!same(destination, target)) {
      const cell = { col: destination.col + dx, row: destination.row + dy };
      if (!open(cell)) {
        assert.equal(tile(cell)?.terrain, "dirt", JSON.stringify({ cell, tile: tile(cell) }));
        if (!same(from, destination)) await walk(page, destination);
        from = destination;
        await dig(cell);
      }
      destination = cell;
    }
    await walk(page, destination);
  }

  function explore(start, bounds, offer) {
    const queue = [{ point: start, route: [] }];
    const seen = new Set([key(start)]);
    for (const { point, route } of queue) {
      for (const [dx, dy] of directions) {
        const cell = { col: point.col + dx, row: point.row + dy };
        if (cell.col < bounds.minCol || cell.col > bounds.maxCol || cell.row < bounds.minRow || cell.row > bounds.maxRow
          || seen.has(key(cell))) continue;
        seen.add(key(cell));
        if (offer(cell)) return { route, cell };
        if (open(cell)) queue.push({ point: cell, route: [...route, cell] });
      }
    }
  }

  async function travel(target, bounds = { minCol: 1, maxCol: 38, minRow: 1, maxRow: 94 }) {
    const current = position(await snapshot(page));
    if (same(current, target)) return;
    const path = explore(current, bounds, (cell) => same(cell, target) && open(cell));
    assert.ok(path, "An open route to " + JSON.stringify(target) + " from " + JSON.stringify(current));
    for (const point of [...path.route, target]) await walk(page, point);
  }

  async function earn(targetGold, bounds, origin) {
    for (let attempt = 0; attempt < 90; attempt += 1) {
      const state = await snapshot(page);
      assert.equal(state.phase, "playing", JSON.stringify(state));
      if (state.gold >= targetGold) {
        if (origin) await travel(origin);
        return state;
      }
      const path = explore(position(state), bounds, (cell) => tile(cell)?.terrain === "dirt" && tile(cell).terrainLevel === 1);
      assert.ok(path, "Reachable tier I soil is available for the early budget");
      for (const point of path.route) await walk(page, point);
      await dig(path.cell);
    }
    assert.fail("The legitimate mining budget was not reached");
  }

  return { dig, spine, travel, earn, barriers, tile };
}

function observe(page, trace, stage) {
  return snapshot(page).then((state) => {
    trace.push({ stage, elapsedMs: state.elapsedMs, health: state.health, gold: state.gold, mining: state.mining, kills: state.kills,
      supplies: state.supplies, production: state.production, spending: state.spending, baseSpending: state.baseSpending,
      researchSpending: state.researchSpending, smgFires: state.smgFires,
      soilHitsByTier: state.soilHitsByTier, soilBreaksByTier: state.soilBreaksByTier,
      blueprintIds: state.blueprints, position: position(state) });
    console.log(JSON.stringify(trace.at(-1)));
    return state;
  });
}

async function clickHovered(page, target) {
  await hover(page, target);
  await page.mouse.down();
  await page.mouse.up();
}

async function payBase(page, site) {
  const before = await snapshot(page);
  await page.locator(BUILD_BUTTONS.base).click();
  await clickHovered(page, site);
  return waitField(page, "baseSpending", before.baseSpending + R2.base.cost);
}

async function payDefense(page, kind, site) {
  const before = await snapshot(page);
  await page.locator(BUILD_BUTTONS[kind]).click();
  await clickHovered(page, site);
  const state = await waitField(page, "spending", before.spending + R1[kind].cost);
  assert.equal(state.shotsFired, before.shotsFired);
  return state;
}

async function research(page, pool, id) {
  const button = page.locator("#r2-research");
  const poolButton = page.locator("#r2-research-" + pool);
  if (!await poolButton.isVisible()) await button.click();
  assert.deepEqual(await page.locator("#r2-research-panel .r1-actions button").evaluateAll((buttons) => buttons.map(({ id }) => id)),
    ["r2-research-tower", "r2-research-player", "r2-research-economy"]);
  await poolButton.click();
  await waitField(page, "researchSpending", R2.research.prices[0]);
  const choice = id ? page.locator('#r2-options [data-research-id="' + id + '"]') : page.locator("#r2-choice-0");
  await choice.waitFor();
  const selected = await choice.getAttribute("data-research-id");
  assert.ok(selected);
  await choice.click();
  if (await poolButton.isVisible()) await button.click();
  return selected;
}

async function shootSmg(page, target) {
  const before = await snapshot(page);
  await page.keyboard.press("2");
  await waitField(page, "slot", 2);
  await hover(page, target);
  await page.mouse.down();
  try {
    await waitField(page, "smgFires", before.smgFires + 1);
  } finally {
    await page.mouse.up();
  }
}

async function loadPistol(page) {
  await page.keyboard.press("1");
  await page.keyboard.press("F");
  const state = await waitField(page, "magazineAmmo", R1.pistol.magazine);
  assert.equal(state.slot, 1);
}

async function firstPistolHit(page, target, tier, soilName) {
  const before = await hover(page, target);
  assert.equal(before.slot, 1);
  assert.equal(before.hoverTerrainLevel, tier);
  assert.equal(before.hoverHp, R2.tiers[tier].hp);
  assert.equal(before.hoverMaxHp, before.hoverHp);
  assert.equal(before.hoverSoilDamage, R1.pistol.soilDamage);
  assert.ok(before.inspected.includes(soilName + " " + before.hoverHp + "/" + before.hoverMaxHp + " HP"), before.inspected);
  await page.mouse.down();
  await page.mouse.up();
  const hit = await waitField(page, "shotsFired", before.shotsFired + 1);
  assert.equal(hit.shotsFired, before.shotsFired + 1);
  assert.equal(hit.soilHitsByTier[tier], before.soilHitsByTier[tier] + 1);
  assert.equal(hit.hoverHp, before.hoverHp - R1.pistol.soilDamage);
  assert.equal(hit.mining, before.mining);
  assert.ok(hit.inspected.includes(soilName + " " + hit.hoverHp + "/" + hit.hoverMaxHp + " HP"), hit.inspected);
  assert.ok(hit.inspected.includes("每发对土伤害 1") && hit.inspected.includes("预计 " + hit.hoverHp + " 次有效命中"), hit.inspected);
  return { target, tier, beforeHp: before.hoverHp, afterHp: hit.hoverHp, atMs: hit.elapsedMs, text: hit.inspected };
}

async function compareTierII(page, route, secondPickup) {
  const start = { col: FIRST_TIER_II.col, row: FIRST_TIER_II.row + 1 };
  await route.spine(start);
  const blocked = await hover(page, MATCHED_PISTOL_TILE);
  assert.equal(blocked.hoverVisible, "true");
  assert.equal(blocked.hoverTerrainLevel, 2);
  assert.equal(blocked.hoverSoilDamage, "");
  assert.equal(blocked.inspected, "", "The farther tile is not the first valid impact");
  await loadPistol(page);
  const initialHit = await firstPistolHit(page, FIRST_TIER_II, 2, "二阶土");

  await route.spine({ col: start.col, row: FIRST_TIER_II.row + 9 });
  const outOfSight = await hover(page, FIRST_TIER_II);
  assert.equal(outOfSight.hoverVisible, "false");
  assert.equal(outOfSight.hoverHp, "");
  assert.equal(outOfSight.inspected, "", "An explored tile outside current vision exposes no health");
  await route.spine(start);
  const returned = await hover(page, FIRST_TIER_II);
  assert.equal(returned.hoverHp, initialHit.afterHp);
  assert.equal(returned.inspected, initialHit.text);
  const resumed = await route.dig(FIRST_TIER_II);
  assert.equal(resumed.startHp, initialHit.afterHp);
  assert.equal(resumed.hits, initialHit.afterHp);

  await route.spine({ col: start.col, row: MATCHED_PISTOL_TILE.row + 1 });
  await loadPistol(page);
  const pistol = await route.dig(MATCHED_PISTOL_TILE);
  assert.equal(pistol.startAmmo, R1.pistol.magazine);
  assert.equal(pistol.startHp, R2.tiers[2].hp);
  assert.equal(pistol.hits, pistol.startHp);

  const direction = Math.sign(secondPickup.cell.col - OPENING.col);
  const branchStart = { col: OPENING.col + direction, row: secondPickup.cell.row };
  await route.spine({ col: OPENING.col, row: branchStart.row });
  await route.spine(branchStart);
  await page.keyboard.press("2");
  await waitField(page, "slot", 2);
  const trial = await route.dig({ col: branchStart.col + direction, row: branchStart.row });
  assert.equal(trial.startAmmo, R2.smg.magazine);
  assert.equal(Number(trial.startReserve), R2.smg.trialReserve);
  assert.equal(trial.startHp, pistol.startHp);
  assert.equal(trial.damage, pistol.damage);
  assert.equal(trial.hits, pistol.hits);
  assert.ok(trial.elapsedMs < pistol.elapsedMs, JSON.stringify({ pistol, trial }));
  await page.keyboard.press("1");
  return {
    initialHit,
    interruption: { hiddenAtMs: outOfSight.elapsedMs, returnedAtMs: returned.elapsedMs, hpOnReturn: returned.hoverHp },
    resumed, pistol, trial,
  };
}

async function startFrames(page) {
  await page.evaluate(() => {
    const frames = { active: [], save: [], peak: 0, samples: 0, shots: 0, walls: 0, last: 0 };
    globalThis.r2Frames = frames;
    const tick = (at) => {
      const node = document.querySelector("#r1-status");
      const enemies = Number(node?.dataset.enemyCount || 0);
      const elapsedMs = Number(node?.dataset.elapsedMs || 0);
      const phase = document.querySelector("#r1-state")?.dataset.phase;
      const save = document.querySelector("#r2-save")?.dataset.status;
      if (enemies > 0 && frames.last > 0) {
        frames.active.push(at - frames.last);
        frames.activeStartMs ??= elapsedMs;
        frames.activeEndMs = elapsedMs;
      }
      if (phase === "won" && frames.last > 0) {
        frames.save.push(at - frames.last);
        frames.extractedAt ??= at;
        if (save === "saved") frames.savedAt = at;
      }
      frames.peak = Math.max(frames.peak, enemies);
      frames.shots = Number(node?.dataset.shotsFired || 0);
      frames.walls = Number(node?.dataset.wallHits || 0);
      frames.samples += 1;
      frames.last = at;
      if (phase === "playing" || (phase === "won" && save !== "saved" && save !== "failed")) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  });
}

async function collectFrames(page) {
  return page.evaluate(() => {
    const { active, save, peak, samples, shots, walls, activeStartMs, activeEndMs, extractedAt, savedAt } = globalThis.r2Frames;
    const sorted = active.toSorted((a, b) => a - b);
    return { activeSamples: sorted.length, activeStartMs, activeEndMs, totalSamples: samples, peak, shots, walls,
      p95: sorted[Math.floor(sorted.length * 0.95)], p99: sorted[Math.floor(sorted.length * 0.99)], maximum: sorted.at(-1),
      saveFrameSamples: save.length, saveFrameMaxMs: save.length ? Math.max(...save) : undefined,
      visibleSaveDelayMs: savedAt !== undefined ? savedAt - extractedAt : undefined };
  });
}

async function defendAndClearCamp(page) {
  await waitField(page, "wallHits", 1, 90_000);
  const defended = await snapshot(page);
  assert.ok(defended.firstDepartureAt >= 60_000 && defended.towerHits > 0);
  await waitField(page, "firstBreachAt", 1, 65_000);
  let movement;
  const setMovement = async (keyName) => {
    if (movement === keyName) return;
    if (movement) await page.keyboard.up(movement);
    movement = keyName;
    if (movement) await page.keyboard.down(movement);
  };
  const start = await snapshot(page);
  await aim(page, { x: start.playerX + 80, y: center(CAMP).y });
  await page.mouse.down();
  try {
    for (let iteration = 0; iteration < 290; iteration += 1) {
      const state = await snapshot(page);
      assert.equal(state.phase, "playing", JSON.stringify(state));
      if (state.campHp === 0 && state.enemyCount === 0) break;
      const player = { x: state.playerX, y: state.playerY };
      const target = state.visibleEnemies.reduce((nearest, body) => {
        const distance = Math.hypot(body.x - player.x, body.y - player.y);
        return !nearest || distance < nearest.distance ? { ...body, distance } : nearest;
      }, undefined);
      const retreat = target && target.distance < 37 && target.x > player.x && player.x > center({ col: 15, row: 92 }).x;
      const advance = (!target || target.distance > 97) && player.x < center(WALL).x;
      await setMovement(retreat ? "A" : advance ? "D" : undefined);
      await aim(page, target && target.distance < 125 ? target : { x: player.x + 105, y: center(CAMP).y });
      await page.waitForTimeout(100);
    }
  } finally {
    await setMovement(undefined);
    await page.mouse.up();
  }
  const state = await snapshot(page);
  assert.equal(state.campHp, 0, "The player actively destroys the camp by shooting");
  assert.equal(state.enemyCount, 0, "Naturally spawned enemies are actually defeated");
  assert.equal(state.phase, "playing", "Clearing the camp is not extraction");
  assert.ok(state.firstEnemyHitAt > defended.firstDepartureAt);
  assert.ok(state.shotsFired > start.shotsFired);
}

async function pickup(page, route, site) {
  await route.spine({ col: OPENING.col, row: site.cell.row });
  await route.spine(site.cell);
  await page.keyboard.press("E");
  await page.waitForFunction((id) => JSON.parse(document.querySelector("#r1-status")?.dataset.knownBlueprints || "[]").includes(id),
    site.blueprintId, { timeout: 5_000 });
  await route.spine({ col: OPENING.col, row: site.cell.row });
}

async function firstRound(page, url) {
  const seed = 12;
  const world = createR2World(seed);
  const trace = [];
  const base = { col: 18, row: 92 };
  const defense = { col: 22, row: 92 };
  const early = { minCol: 12, maxCol: 20, minRow: 85, maxRow: 94 };
  await openSetup(page, url, seed);
  const initial = await start(page);
  assert.equal(initial.baseSpending, 0);
  assert.equal(initial.fingerprint, world.fingerprint);
  assert.deepEqual(initial.blueprints, []);
  await startFrames(page);
  const route = routeTools(page, world);
  // Guarantee the original center exit and the base location are mined with normal input.
  await route.dig(base);
  await route.dig({ col: 19, row: 91 });
  await route.earn(30, early, OPENING);
  await payBase(page, base);
  await observe(page, trace, "paid base");
  await walk(page, defense);
  const soilTower = { col: 23, row: 91 };
  await payDefense(page, "tower", soilTower);
  await payDefense(page, "wall", WALL);
  route.barriers.add(key(WALL));
  await observe(page, trace, "paid soil tower and near wall");
  await walk(page, OPENING);
  await defendAndClearCamp(page);
  route.barriers.delete(key(WALL));
  await observe(page, trace, "real wave, wall breach and active defense");
  await route.travel(OPENING);
  await route.earn(R2.research.prices[0], early, OPENING);
  const selectedResearch = await research(page, "tower");
  await observe(page, trace, "paid first research");

  await pickup(page, route, world.pickups[0]);
  const first = await observe(page, trace, "first blueprint grants the trial");
  assert.deepEqual(first.knownBlueprints, [world.pickups[0].blueprintId]);
  const comparison = await compareTierII(page, route, world.pickups[1]);
  const trial = await observe(page, trace, "preserved partial damage and mined a matched tier II tile with the trial SMG");
  assert.ok(trial.smgFires > 0);

  await pickup(page, route, world.pickups[1]);
  const supply = await observe(page, trace, "second blueprint and one supply payout");
  assert.equal(supply.supplies, R2.pickup.supplyGold);
  await route.spine({ col: OPENING.col, row: 36 });
  const localBase = { col: 20, row: 36 };
  if (route.tile(localBase)?.terrain === "dirt") await route.dig(localBase);
  assert.ok((await snapshot(page)).gold >= R2.base.cost, "Real income covers the second base");
  await payBase(page, localBase);
  await observe(page, trace, "paid second base from live income");

  await route.spine({ col: FIRST_TIER_III.col, row: FIRST_TIER_III.row + 1 });
  await loadPistol(page);
  const firstTierIIIHit = await firstPistolHit(page, FIRST_TIER_III, 3, "三阶土");
  const firstTierIIIBreak = await route.dig(FIRST_TIER_III);
  assert.equal(firstTierIIIBreak.hits, firstTierIIIHit.afterHp);
  await observe(page, trace, "broke tier III with the pistol");
  await pickup(page, route, world.pickups[2]);
  const complete = await observe(page, trace, "three distinct blueprints");
  assert.deepEqual(complete.knownBlueprints.toSorted(), [...BLUEPRINT_IDS].toSorted());
  await shootSmg(page, { col: OPENING.col, row: world.pickups[2].cell.row - 3 });
  const unlimited = await observe(page, trace, "fired unlocked SMG");
  assert.ok(unlimited.smgFires > trial.smgFires);
  assert.ok(["infinite", "∞", "-1", "null"].includes(unlimited.reserve), "Unlimited reserve appears in production telemetry");
  await route.spine(world.extraction);
  await page.keyboard.press("E");
  await page.locator("#r2-save[data-status=saved]").waitFor({ timeout: 15_000 });
  const terminal = await observe(page, trace, "ordinary extraction and real save");
  assert.equal(terminal.phase, "won");
  assert.ok(terminal.health > 0 && terminal.wallHits > 0 && terminal.towerHits > 0 && terminal.smgFires > 1);
  assert.ok(terminal.firstSoilBreakAt[2] > comparison.initialHit.atMs);
  assert.ok(terminal.firstSoilBreakAt[3] > firstTierIIIHit.atMs);
  assert.equal(terminal.gold, terminal.mining + terminal.kills + terminal.refunds + terminal.production + terminal.supplies - terminal.spending);
  const spending = { base: terminal.baseSpending, research: terminal.researchSpending, tower: R1.tower.cost, wall: R1.wall.cost };
  assert.equal(terminal.spending, Object.values(spending).reduce((total, cost) => total + cost, 0));
  const saved = await persistedProfile(page);
  assert.deepEqual(saved.archive.profile.progress.blueprintIds.toSorted(), [...BLUEPRINT_IDS].toSorted());
  assert.equal(saved.archive.settlements.filter(({ runId }) => runId === initial.runId).length, 1);
  const frames = await collectFrames(page);
  assert.ok(frames.activeSamples > 100 && frames.peak > 0);
  return { seed, initial, terminal, trace, saved, frames, spending, selectedResearch, comparison, firstTierIIIHit, firstTierIIIBreak };
}

async function proveReload(page, url, previous) {
  await openSetup(page, url, previous.seed);
  const reread = await persistedProfile(page);
  assert.deepEqual(reread, previous.saved, "A fresh Edge process reads the same durable archive");
  const next = await start(page, true);
  assert.notEqual(next.runId, previous.initial.runId);
  assert.equal(next.bundle, previous.initial.bundle);
  assert.equal(next.researchSpending, 0);
  assert.deepEqual(next.soilHitsByTier, { 1: 0, 2: 0, 3: 0 });
  assert.equal(next.slot, 1);
  await shootSmg(page, { col: 18, row: 92 });
  const fired = await snapshot(page);
  assert.ok(fired.smgFires > 0, "The selected permanent loadout actually fires in the new run");
  assert.deepEqual(fired.knownBlueprints.toSorted(), [...BLUEPRINT_IDS].toSorted());
  assert.ok(["infinite", "∞", "-1", "null"].includes(fired.reserve));
  return { next, fired };
}

async function historicalDefeat(page, url) {
  const seed = 515;
  const world = createR2World(seed);
  const historical = [BLUEPRINT_IDS[0]];
  const historyFixture = {
    schemaVersion: 1, recordType: "r2-profile", profileId: "profile.history-i",
    archive: { schemaVersion: 1, recordType: "archive",
      profile: { schemaVersion: 1, recordType: "permanent-profile",
        progress: { blueprintIds: historical, elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [] } },
      settlements: [] },
    receipts: [],
  };
  // The historical profile is the only injected fixture. Route, research, loot and combat use live input.
  await openSetup(page, url, seed);
  await persistedProfile(page, historyFixture);
  const trace = [];
  await openSetup(page, url, seed);
  const initial = await start(page);
  assert.equal(initial.fingerprint, world.fingerprint);
  assert.deepEqual(initial.knownBlueprints, historical);
  assert.ok(await page.locator("#r2-carry").isDisabled());
  const route = routeTools(page, world);
  const base = { col: 18, row: 92 };
  const early = { minCol: 11, maxCol: 20, minRow: 84, maxRow: 94 };
  await route.dig(base);
  await route.dig({ col: 19, row: 91 });
  await route.earn(30, early, OPENING);
  await payBase(page, base);
  await route.earn(R2.research.prices[0], early, OPENING);
  await research(page, "player", "research.player.mining");
  await pickup(page, route, world.pickups[0]);
  assert.equal(world.pickups[0].blueprintId, BLUEPRINT_IDS[1]);
  await observe(page, trace, "collected II with only historical I seeded");
  await pickup(page, route, world.pickups[1]);
  await pickup(page, route, world.pickups[2]);
  assert.equal(world.pickups[2].blueprintId, BLUEPRINT_IDS[2]);
  const complete = await observe(page, trace, "collected III and temporarily unlocked infinite reserve");
  assert.deepEqual(complete.blueprints.toSorted(), BLUEPRINT_IDS.slice(1).toSorted());
  await shootSmg(page, { col: OPENING.col, row: world.pickups[2].cell.row - 3 });
  assert.equal((await snapshot(page)).reserve, "infinite");
  // Return to the living enemy camp and allow the enemy attacks to cause a real death.
  try {
    for (const row of [36, 52, 70, 84, 92]) await route.spine({ col: 19, row });
    await walk(page, { col: 22, row: 92 });
  } catch (error) {
    if ((await snapshot(page)).phase !== "lost") throw error;
  }
  await page.waitForFunction(() => document.querySelector("#r1-state")?.dataset.phase === "lost", undefined, { timeout: 40_000 });
  const terminal = await observe(page, trace, "actual combat death");
  assert.equal(terminal.health, 0);
  assert.ok(terminal.enemyCount > 0);
  const afterDeath = await persistedProfile(page);
  assert.deepEqual(afterDeath, historyFixture);
  await openSetup(page, url, seed);
  const saved = await persistedProfile(page);
  assert.deepEqual(saved, historyFixture, "The real archive keeps historical I and discards the unextracted II and III");
  assert.ok(await page.locator("#r2-carry").isDisabled());
  return { seed, historical, initial, complete, terminal, trace, saved };
}

async function withErrors(page, operation) {
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  try {
    const result = await operation();
    assert.deepEqual(errors, []);
    return result;
  } catch (error) {
    console.error("R2 last browser state", JSON.stringify(await snapshot(page).catch(() => ({}))), errors);
    throw error;
  }
}

export async function runR2Browser({ scenario = "full", playtestUrl = process.env.ESTD_R2_PLAYTEST_URL } = {}) {
  const { url, close } = playtestUrl ? { url: playtestUrl, close: async () => {} }
    : await openBrowserTestServer({ playtest: true, r2Playtest: true });
  const tempRoot = await realpath(tmpdir());
  const profile = await mkdtemp(join(tempRoot, "estd-r2-edge-"));
  const options = { channel: "msedge", viewport: { width: 1280, height: 900 } };
  let context;
  try {
    context = await chromium.launchPersistentContext(profile, options);
    let page = context.pages()[0] ?? await context.newPage();
    assert.ok(["full", "defeat"].includes(scenario));
    if (scenario === "defeat") {
      return { scenario, normalClock: true, defeat: await withErrors(page, () => historicalDefeat(page, url)) };
    }
    const first = await withErrors(page, () => firstRound(page, url));
    await context.close();
    context = undefined;
    context = await chromium.launchPersistentContext(profile, options);
    page = context.pages()[0] ?? await context.newPage();
    const reload = await withErrors(page, () => proveReload(page, url, first));
    return { browser: context.browser()?.version(), normalClock: true, first, reload };
  } finally {
    try { await context?.close(); } finally {
      await close();
      const target = await realpath(profile);
      assert.equal(dirname(target), tempRoot);
      assert.equal(target, profile);
      await rm(target, { recursive: true, maxRetries: 3 });
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const scenario = process.argv.find((argument) => argument.startsWith("--scenario="))?.slice("--scenario=".length);
  const evidence = await runR2Browser({ scenario });
  console.log(JSON.stringify({ result: "r2-browser-production", ...evidence }));
}
