import assert from "node:assert/strict";
import { mkdtemp, mkdir, readFile, writeFile } from "node:fs/promises";
import { join, resolve } from "node:path";
import { chromium } from "playwright-core";

import { createFullWorld, FULL_WORLD } from "../src/full-world.ts";
import { FULL_COLLAPSE_WARNING_MS } from "../src/full-events.ts";
import { traceTowerRay } from "../src/tower-attack.ts";
import { openBrowserTestServer } from "./browser-regression-server.mjs";
import {
  aim, buildRoute, cellKey, center, deploy, frameSummary, openSetup, position,
  readProfile, research, same, snapshot, startFrameSample, waitFor, walk,
} from "./browser-full-controls.mjs";

const externalOrigin = process.env.ESTD_FULL_ORIGIN;
let service;
let origin;
const initialSeed = Number(process.env.ESTD_COLLAPSE_SEED ?? 1);
const output = resolve(process.env.ESTD_COLLAPSE_OUTPUT ?? ".estd-private/full-collapse-browser");
const mode = process.env.ESTD_COLLAPSE_MODE ?? "all";
const point = (col, row) => ({ col, row });
const station = {
  base: point(31, 117), service: point(31, 118), firingCell: point(34, 122),
  towers: [point(33, 121), point(32, 123), point(33, 120), point(34, 121)],
};
const southOre = (cell) => cell.col >= 14 && cell.col <= 32 && cell.row >= 105 && cell.row < 127
  && !station.towers.some((tower) => same(cell, tower));
const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
const evidence = [];
const tileSize = 24;
const emptyTile = { terrain: "empty", terrainLevel: 0, buildingId: null, hp: null, maxHp: null };
const soilBreakCount = (state) => Object.values(state.soilBreaksByTier ?? {}).reduce((count, tier) => count + tier, 0);

function record(stage, state, details = {}) {
  const result = {
    stage, atMs: state.elapsedMs, seed: Number(state.seed), runId: state.runId,
    player: position(state), phase: state.phase, health: state.health, gold: state.gold, campHp: state.campHp,
    peakActive: state.peakActive, workingBases: Number(state.workingBases || 0), shots: state.shotsFired,
    threat: state.full?.threat, collapse: state.full?.collapse,
    ledger: { mining: state.mining, kills: state.kills, production: state.production, supplies: state.supplies,
      refunds: state.refunds, extraction: Number(state.extraction || 0), spending: state.spending,
      baseSpending: state.baseSpending, researchSpending: state.researchSpending },
    ...details,
  };
  evidence.push(result);
  console.log(JSON.stringify(result));
}

function lines(world, route, state) {
  const buildings = new Map(state.full.buildings.map((b) => [cellKey(b.cell), b]));
  const map = {
    getCell(cell) {
      const terrain = route.isOpen(cell) ? emptyTile : world.map.getCell(cell);
      const building = buildings.get(cellKey(cell));
      return terrain && building ? { ...terrain, buildingId: building.id } : terrain;
    },
    getBuilding(cell) { return buildings.get(cellKey(cell)); },
    isPassableStructure(building) {
      const ground = route.isOpen(building.cell);
      return ground && (building.kind === "tower" || building.kind === "technology");
    },
  };
  const from = { x: state.playerX / tileSize, y: state.playerY / tileSize };
  return (enemy) => !traceTowerRay(map, from, { x: enemy.x / tileSize, y: enemy.y / tileSize }, false, true, true);
}

async function combat(page, world, route, { camp = false, maxMs = 25_000, reach = 138, allowLoss = false } = {}) {
  let held = false;
  const start = Date.now();
  try {
    do {
      const state = await snapshot(page);
      if (state.phase !== "playing") {
        if (allowLoss && state.phase === "lost") return state;
        record("combat terminated", state, { camp });
        assert.equal(state.phase, "playing");
      }
      if (camp && state.campHp === 0 && state.full.collapse.startedAt !== undefined) return state;
      const relative = { x: state.playerX, y: state.playerY };
      const clear = lines(world, route, state);
      const nearest = (state.visibleEnemies ?? []).filter((enemy) => distance(enemy, relative) <= reach && clear(enemy))
        .sort((a, b) => distance(a, relative) - distance(b, relative))[0];
      if (!nearest && !camp) return state;
      const target = nearest ?? center(world.camp);
      if (nearest && !camp && distance(nearest, relative) < 26) {
        const here = position(state);
        const walls = new Set(state.full.buildings.filter(({ kind }) => kind === "wall").map(({ cell }) => cellKey(cell)));
        const choices = [point(here.col - 1, here.row), point(here.col + 1, here.row),
          point(here.col, here.row - 1), point(here.col, here.row + 1)]
          .filter((cell) => route.isOpen(cell) && !walls.has(cellKey(cell)))
          .filter((cell) => (state.visibleEnemies ?? []).every((enemy) => distance(enemy, center(cell)) >= 20))
          .sort((a, b) => distance(center(b), nearest) - distance(center(a), nearest));
        const step = choices[0];
        if (step && distance(center(step), nearest) > distance(relative, nearest) + 10) {
          if (held) { await page.mouse.up(); held = false; }
          await walk(page, step);
          continue;
        }
      }
      await aim(page, target);
      if (!held) { await page.mouse.down(); held = true; }
      await page.waitForTimeout(42);
    } while (Date.now() - start < maxMs);
  } finally {
    if (held) await page.mouse.up();
  }
  const last = await snapshot(page);
  record("combat deadline", last, { camp });
  assert.fail(camp ? "Core did not fall within live action window" : "A reachable patrol did not clear");
}

async function deployed(page, seed, threat = "threat.base", carry = false, viaRetry = false) {
  if (viaRetry) {
    await Promise.all([
      page.waitForNavigation({ waitUntil: "domcontentloaded" }), page.locator("#retry-round").click(),
    ]);
    await page.locator("#r2-start:enabled").waitFor();
    assert.equal((await snapshot(page)).elapsedMs, 0);
  } else {
    await openSetup(page, origin, seed);
  }
  const state = await deploy(page, { threat, carry });
  const world = createFullWorld(seed, threat, { legacy: true });
  assert.equal(state.fingerprint, world.fingerprint);
  assert.equal(state.full.threat, threat);
  assert.equal(state.campHp, world.pressure.campHp);
  assert.equal(state.gold, 0);
  assert.ok(Object.values(state.full.levels).every((level) => level === 0));
  assert.equal(state.full.cards.length, 0);
  assert.equal(state.full.groups.length, 0);
  return { state, world, route: buildRoute(page, world) };
}

async function financeOpening(page, world, route) {
  await route.earn(35, southOre);
  await route.go(station.service, { tier: 1 });
  await route.construct("base", station.base);
  for (const tower of station.towers.slice(0, 3)) await route.construct("tower", tower);
  record("opening funded by pistol mining", await snapshot(page));
  for (const [pool, suffix] of [
    ["player", "mining"], ["player", "mining"], ["economy", "production"],
    ["player", "movement"], ["player", "health"], ["player", "movement"], ["player", "mining"],
  ]) {
    const target = `research.${pool}.${suffix}`;
    const initial = await snapshot(page);
    const price = initial.full.prices[pool];
    if (price > initial.gold) await route.earn(price, southOre);
    await route.go(station.service, { tier: 1 });
    await combat(page, world, route);
    const result = await research(page, pool, { target });
    assert.equal(result.price, price);
    const selected = await waitFor(page, "Paid level advanced", (state) => state.full.levels[target] === initial.full.levels[target] + 1);
    record("paid opening research", selected, { target, price, level: selected.full.levels[target] });
  }
}

async function canTraverse(page, world, route, cells, startIndex = 0) {
  for (let i = startIndex; i < cells.length;) {
    const at = position(await snapshot(page));
    if (same(at, cells[i])) { i += 1; continue; }
    const end = Math.min(i + 4, cells.length);
    const next = cells[i];
    await combat(page, world, route);
    if (!same(position(await snapshot(page)), at)) await route.go(at, { tier: 1 });
    await route.follow(cells.slice(i, end));
    i = end;
    if (next.row <= 105 && next.row % 10 === 0) record("west route preparation checkpoint", await snapshot(page));
  }
}

function nearestIndex(cells, target) {
  let best = 0;
  for (let i = 1; i < cells.length; i += 1) {
    const distance = (cell) => Math.abs(cell.col - target.col) + Math.abs(cell.row - target.row);
    if (distance(cells[i]) < distance(cells[best])) best = i;
  }
  return best;
}

async function pickup(page, world, route, site) {
  await route.go(site.cell, { tier: 3 });
  await combat(page, world, route);
  if (!same(position(await snapshot(page)), site.cell)) await route.go(site.cell, { tier: 3 });
  await page.keyboard.press("E");
  const state = await waitFor(page, "Real interaction at " + site.id, ({ full }) =>
    full?.rewards.some(({ sourceId }) => sourceId === site.id), 4_000);
  record("legitimate field pickup", state, { pickup: site });
  return state;
}

function marginAt(at, row, world, campDestroyedAt) {
  const deadline = campDestroyedAt + FULL_COLLAPSE_WARNING_MS +
    (world.map.rows - 1 - row) / world.pressure.collapseRowsPerSecond * 1_000;
  return Number((deadline - at).toFixed(1));
}

async function preparedSuccess(page) {
  const { state, world, route } = await deployed(page, initialSeed);
  assert.equal(await page.locator('#full-threat option[value="threat.high"]').isDisabled(), true);
  record("fresh paid-route profile", state, { bundle: state.bundle, fingerprint: state.fingerprint });
  await startFrameSample(page);
  await financeOpening(page, world, route);
  await route.go(FULL_WORLD.spawn, { tier: 1 });
  const west = world.routes.west;
  const rewards = world.pickups.filter((site) => site.kind === "blueprint" || site.id === "pickup.element.1")
    .map((site) => ({ site, index: nearestIndex(west, site.cell) }))
    .filter(({ site, index }) => Math.abs(west[index].col - site.cell.col) <= 9)
    .sort((a, b) => a.index - b.index);
  let from = 0;
  for (const { site, index } of rewards) {
    await canTraverse(page, world, route, west.slice(0, index + 1), from);
    await pickup(page, world, route, site);
    await route.go(west[index], { tier: 3 });
    from = index + 1;
  }
  await canTraverse(page, world, route, west, from);
  const prepared = await snapshot(page);
  assert.equal(prepared.campHp, world.pressure.campHp);
  assert.ok(prepared.full.discovered.elementFragments.length > 0, "Route collected genuine discovery to bank");
  assert.ok(prepared.soilBreaksByTier[2] > 0 && prepared.soilBreaksByTier[3] > 0);
  const freshDirtOnRoute = west.filter((cell) => world.map.getCell(cell).terrain === "dirt").length;
  record("prepared the entire west escape lane with the core intact", prepared,
    { westCells: west.length, routeDirtOpened: freshDirtOnRoute, opened: soilBreakCount(prepared), soil: prepared.soilBreaksByTier,
      weaponReserve: prepared.reserve, discoveries: prepared.full.discovered });

  const reversed = [...west].reverse();
  await canTraverse(page, world, route, reversed);
  await route.go(station.firingCell, { tier: 1 });
  if (prepared.knownBlueprints?.length === 3) {
    await page.keyboard.press("2");
    await waitFor(page, "Select legitimately unlocked SMG", ({ slot }) => slot === 2);
  }
  const atCore = await snapshot(page);
  record("returned south to attack the core", atCore);
  const camp = await combat(page, world, route, { camp: true, reach: 186, maxMs: 35_000 });
  const destroyedAt = camp.full.collapse.startedAt;
  record("core destroyed and warning active", camp, { warningMs: FULL_COLLAPSE_WARNING_MS });

  const splits = [];
  await route.go(FULL_WORLD.spawn, { protect: false });
  let cursor = 0;
  for (const row of [103, 75, 46, 20, world.extraction.row]) {
    const index = west.findIndex((cell, index) => index >= cursor && cell.row === row);
    const stop = row === world.extraction.row ? west.length - 1 : index;
    assert.ok(stop >= cursor);
    await route.follow(west.slice(cursor, stop + 1), { protect: false });
    const middle = await snapshot(page);
    const marginMs = marginAt(middle.elapsedMs, middle.playerRow, world, destroyedAt);
    assert.ok(marginMs > 0);
    const split = { atMs: middle.elapsedMs, playerRow: middle.playerRow, frontier: middle.full.collapse.frontier, marginMs };
    splits.push(split);
    record("prepared escape split", middle, split);
    cursor = stop + 1;
  }
  const beforeChannel = await snapshot(page);
  await page.keyboard.press("E");
  await page.locator("#r2-save[data-status=saved]").waitFor({ timeout: 15_000 });
  const terminal = await snapshot(page);
  const archive = await readProfile(page);
  assert.equal(terminal.phase, "won");
  assert.equal(terminal.campHp, 0);
  assert.ok(terminal.elapsedMs >= beforeChannel.elapsedMs + 2_900);
  assert.equal(terminal.mining, camp.mining, "The escape used the already cleared route");
  assert.ok(terminal.full.collapse.frontier < world.map.rows);
  assert.ok(archive.archive.profile.progress.unlockedContentIds.includes("threat.high"));
  assert.equal(archive.receipts.filter(({ runId }) => runId === terminal.runId).length, 1);
  assert.deepEqual(archive.archive.profile.progress.elementFragments, terminal.full.discovered.elementFragments);
  const marginMs = marginAt(terminal.elapsedMs, world.extraction.row, world, destroyedAt);
  assert.ok(marginMs > 0);
  record("genuine collapse escape committed to IndexedDB", terminal,
    { beforeChannelMs: beforeChannel.elapsedMs, durationMs: terminal.elapsedMs - destroyedAt,
      remainingMs: marginMs, minimumSplitMarginMs: Math.min(marginMs, ...splits.map((split) => split.marginMs)),
      receipt: archive.receipts.find(({ runId }) => runId === terminal.runId), profileId: archive.profileId,
      frames: await frameSummary(page), archived: archive.archive.profile.progress });
  await writeFile(join(output, "saved-profile.json"), JSON.stringify(archive, null, 2));
  return archive;
}

async function reopenedAndLost(page, permanent) {
  assert.ok(permanent?.archive.profile.progress.unlockedContentIds.includes("threat.high"));
  const reopened = await deployed(page, 38, "threat.high");
  assert.deepEqual(await readProfile(page), permanent);
  assert.equal(reopened.state.campHp, createFullWorld(38, "threat.high").pressure.campHp);
  record("reopened Edge, selected and entered high threat", reopened.state, { profileId: permanent.profileId });

  const carry = permanent.archive.profile.progress.blueprintIds.length === 3;
  const base = await deployed(page, 38, "threat.base", carry, true);
  assert.notEqual(base.state.runId, reopened.state.runId);
  assert.equal(base.state.campHp, createFullWorld(38).pressure.campHp);
  const { world, route } = base;
  const newFragment = world.pickups.find(({ kind }) => kind === "fragment");
  const first = world.pickups.find(({ kind }) => kind === "blueprint");
  if (first.cell.col < 30) await pickup(page, world, route, first);
  const gathered = await pickup(page, world, route, newFragment);
  const discovered = gathered.full.discovered.elementFragments;
  assert.deepEqual(discovered, [{ elementId: newFragment.element, count: 1 }]);
  const countdown = await snapshot(page);
  assert.equal(countdown.campHp, world.pressure.campHp);
  await route.go(station.firingCell, { tier: 1 });
  if (carry) await page.keyboard.press("2");
  const camp = await combat(page, world, route, { camp: true, reach: 186, maxMs: 28_000, allowLoss: true });
  if (camp.campHp === 0) record("unprepared branch destroys core after a fresh discovery", camp, { fragment: newFragment.element });
  const lost = camp.phase === "lost" ? camp : await waitFor(page, "Actual loss after a new fragment", ({ phase }) => phase === "lost", 50_000);
  assert.deepEqual(await readProfile(page), permanent);
  assert.ok(lost.full.discovered.elementFragments.some(({ elementId }) => elementId === newFragment.element));
  assert.ok(["collapse", "combat"].includes(lost.full.lossCause));
  record("loss preserved the full saved archive", lost, {
    cause: lost.full.lossCause, freshFragment: newFragment.element,
    failedRunUnarchived: !permanent.receipts.some((receipt) => receipt.runId === lost.runId),
  });
}

async function earlyFailure(page) {
  const { state, world, route } = await deployed(page, initialSeed);
  record("fresh early rush branch", state, { fingerprint: state.fingerprint, bundle: state.bundle });
  await route.go(station.firingCell);
  const camp = await combat(page, world, route, { camp: true, reach: 186, maxMs: 35_000 });
  const west = world.routes.west;
  const destroyedAt = camp.full.collapse.startedAt;
  record("early rush destroyed the same core", camp);
  await route.go(FULL_WORLD.spawn, { protect: false });
  try {
    await route.follow(west, { protect: false });
    await page.keyboard.press("E");
    const current = await waitFor(page, "Early route reaches a terminal state", ({ phase }) => phase !== "playing", 50_000);
    assert.equal(current.phase, "lost");
  } catch (error) {
    const current = await snapshot(page);
    if (current.phase !== "lost") throw error;
  }
  const lost = await snapshot(page);
  assert.equal(lost.phase, "lost");
  assert.equal(lost.full.lossCause, "collapse");
  assert.equal(lost.campHp, 0);
  record("early rushed west escape ran out of real excavation time", lost, {
    sinceCampMs: lost.elapsedMs - destroyedAt, openedAfterCamp: soilBreakCount(lost), soil: lost.soilBreaksByTier,
    frontierMargin: marginAt(lost.elapsedMs, lost.playerRow, world, destroyedAt),
  });
}

const start = async (profile) => {
  const context = await chromium.launchPersistentContext(profile, {
    channel: "msedge", headless: true, viewport: { width: 1280, height: 900 },
    args: ["--disable-background-timer-throttling", "--disable-backgrounding-occluded-windows", "--disable-renderer-backgrounding"],
  });
  return { context, page: context.pages()[0] ?? await context.newPage() };
};

assert.ok(["all", "prepared", "early", "reopened"].includes(mode));
assert.ok(mode !== "reopened" || (process.env.ESTD_COLLAPSE_PREVIOUS_EVIDENCE && externalOrigin),
  "Reopen requires the retained test record and its original served origin");
await mkdir(output, { recursive: true });
const previousEvidence = mode === "reopened" ? resolve(process.env.ESTD_COLLAPSE_PREVIOUS_EVIDENCE) : undefined;
const previous = previousEvidence
  ? JSON.parse(await readFile(join(previousEvidence, "route-evidence.json"), "utf8"))
  : undefined;
if (previous) assert.equal(new URL(externalOrigin).origin, new URL(previous.origin).origin);
const profile = previous?.profile ?? await mkdtemp(join(output, "isolated-edge-"));
let browser;
try {
  service = externalOrigin ? undefined : await openBrowserTestServer({ playtest: true, ai01Playtest: true });
  origin = externalOrigin ?? service.url;
  browser = await start(profile);
  if (mode === "early") {
    await earlyFailure(browser.page);
  } else if (previousEvidence) {
    const archive = JSON.parse(await readFile(join(previousEvidence, "saved-profile.json"), "utf8"));
    await reopenedAndLost(browser.page, archive);
  } else {
    const archive = await preparedSuccess(browser.page);
    await browser.context.close();
    browser = await start(profile);
    if (mode === "all") await reopenedAndLost(browser.page, archive);
    else {
      await openSetup(browser.page, origin, 38);
      assert.deepEqual(await readProfile(browser.page), archive);
      assert.equal(await browser.page.locator('#full-threat option[value="threat.high"]').isEnabled(), true);
    }
  }
} catch (error) {
  if (browser?.page) {
    const state = await snapshot(browser.page).catch(() => undefined);
    if (state) record("route stopped", state, { error: String(error), full: state.full, nearby: state.visibleEnemies });
    await browser.page.screenshot({ path: join(output, "failure.png") }).catch(() => undefined);
  }
  throw error;
} finally {
  await writeFile(join(output, "route-evidence.json"), JSON.stringify({ origin, profile, mode, evidence }, null, 2));
  await browser?.context.close();
  await service?.close();
}
