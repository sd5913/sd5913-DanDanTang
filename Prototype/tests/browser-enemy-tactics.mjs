import assert from "node:assert/strict";
import { chromium } from "playwright-core";
import { createFullWorld } from "../src/full-world.ts";
import { TILE_SIZE } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { traceTowerRay } from "../src/tower-attack.ts";
import {
  aim, center, deploy, frameSummary, position, snapshot, startFrameSample, waitFor, walk,
} from "./browser-full-controls.mjs";

const targetUrl = process.env.ESTD_FULL_PLAYTEST_URL;
assert.ok(targetUrl, "Set ESTD_FULL_PLAYTEST_URL to the production build under test");
const origin = new URL(targetUrl).origin;
const expectedBundle = process.env.ESTD_FULL_EXPECT_BUNDLE;
const cases = process.argv.slice(2);
const modes = ["fixed", "response", "bearing-fixed", "bearing-response"];
if (!cases.length) cases.push(...modes);
assert.ok(cases.every((mode) => modes.includes(mode)));

const seed = 1;
const world = createFullWorld(seed, undefined, { legacy: true });
const budgetEndMs = 26_000;
const tilePoint = (point) => ({ x: point.x / TILE_SIZE, y: point.y / TILE_SIZE });

function nearestReachable(state) {
  const from = { x: state.playerX, y: state.playerY };
  return state.visibleEnemies
    .map((enemy) => ({ enemy, gap: Math.hypot(enemy.x - from.x, enemy.y - from.y) }))
    .filter(({ enemy, gap }) => gap < R1.pistol.range
      && !traceTowerRay(world.map, tilePoint(from), tilePoint(enemy), false, true, true))
    .sort((a, b) => a.gap - b.gap)[0]?.enemy;
}

function readCombat(state) {
  return {
    atMs: state.elapsedMs,
    phase: state.phase,
    health: state.health,
    coreHp: state.campHp,
    shots: state.shotsFired,
    playerHitAttempts: Number(state.playerHits),
    sources: state.full.sources,
    firstCampHitAt: Number(state.firstCampHitAt) || undefined,
    firstSpawnAt: Number(state.firstSpawnAt) || undefined,
    firstDepartureAt: Number(state.firstDepartureAt) || undefined,
    departed: Number(state.departed),
    campDestroyedAt: state.full.collapse.startedAt,
    loss: state.full.lossCause,
  };
}

function traceKey(state) {
  return [state.health, state.campHp, state.departed, state.playerHits, state.phase,
    state.full.sources.camp.spawned, state.full.sources.camp.killed].join("/");
}

async function play(browser, mode) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  const page = await context.newPage();
  const bearing = mode.startsWith("bearing");
  const respond = mode.endsWith("response");
  const firingCell = { col: bearing ? 40 : 34, row: 122 };
  const fireAtMs = bearing ? 9_000 : 2_500;
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  let held = false;
  try {
    const url = new URL(origin);
    url.searchParams.set("seed", String(seed));
    url.searchParams.set("r1metrics", "1");
    url.searchParams.set("tacticsmetrics", "1");
    assert.equal((await page.goto(url.href))?.status(), 200);
    await page.locator("#r2-start:enabled").waitFor();
    const shelter = await snapshot(page);
    assert.equal(shelter.elapsedMs, 0);
    assert.match(shelter.bundle, /^\/assets\/r1-main-[^/]+\.js$/);
    if (expectedBundle) assert.equal(shelter.bundle, "/assets/" + expectedBundle);

    const opening = await deploy(page);
    assert.equal(opening.fingerprint, world.fingerprint);
    assert.equal(opening.full.threat, "threat.base");
    assert.equal(opening.campHp, world.pressure.campHp);
    assert.equal(opening.health, R1.player.hp);
    assert.deepEqual(opening.knownBlueprints, []);
    assert.ok(Object.values(opening.full.levels).every((level) => level === 0));

    await startFrameSample(page);
    if (bearing) {
      // The camp rock blocks sight from the entry. Both ends of the route are open.
      for (const cell of [{ col: 31, row: 118 }, { col: 41, row: 118 }, { col: 41, row: 122 }]) {
        await walk(page, cell);
      }
      assert.ok(traceTowerRay(world.map, tilePoint(center(world.entry)), tilePoint(center(firingCell)), false, true, true));
    }
    await walk(page, firingCell);
    await aim(page, center(world.camp));
    const start = await waitFor(page, "The shared opening time", (state) => state.elapsedMs >= fireAtMs, fireAtMs + 3_000);
    assert.equal(start.shotsFired, 0);
    assert.equal(start.campHp, world.pressure.campHp);
    assert.deepEqual(position(start), firingCell);
    assert.ok(start.elapsedMs <= fireAtMs + 250, "The browser reached the scripted firing window");
    const responses = [];
    const trace = [readCombat(start)];
    let key = traceKey(start);
    let state = start;
    let targetId;
    let firstReachable;
    const deadline = Date.now() + 55_000;
    await page.mouse.down();
    held = true;
    if (bearing) {
      try {
        const hit = await waitFor(page, "One real shot hits the camp from the far side", ({ campHp }) => campHp < start.campHp);
        assert.equal(hit.shotsFired, 1);
        assert.equal(hit.campHp, start.campHp - R1.pistol.damage);
      } finally {
        await page.mouse.up();
        held = false;
      }
    }
    do {
      await page.waitForTimeout(35);
      state = await snapshot(page);
      const next = traceKey(state);
      if (key !== next) {
        trace.push(readCombat(state));
        key = next;
      }
      const target = nearestReachable(state);
      if (target && !firstReachable) {
        firstReachable = { atMs: state.elapsedMs, id: target.id, point: { x: target.x, y: target.y } };
      }
      if (state.elapsedMs >= budgetEndMs || state.phase !== "playing" || state.campHp === 0) break;
      if (!respond) continue;
      if (target?.id !== targetId) {
        targetId = target?.id;
        responses.push({ atMs: state.elapsedMs, enemyId: targetId ?? null });
      }
      if (bearing && !target) {
        if (held) await page.mouse.up();
        held = false;
        continue;
      }
      await aim(page, target ?? center(world.camp));
      if (!held) {
        await page.mouse.down();
        held = true;
      }
    } while (Date.now() < deadline);

    assert.ok(state.elapsedMs >= budgetEndMs || state.phase === "lost" || state.campHp === 0, "The replay reached its combat endpoint");
    assert.equal(state.spending, 0);
    assert.equal(state.mining, 0);
    assert.equal(state.slot, 1);
    if (mode === "bearing-fixed") assert.equal(state.shotsFired, 1);
    assert.deepEqual(errors, []);
    const result = {
      mode, seed, origin, browser: browser.version(), headless: true, normalClock: true,
      bundle: state.bundle, fingerprint: state.fingerprint, firingCell, fireAtMs, budgetEndMs,
      openingBudget: { health: opening.health, gold: opening.gold, equipment: "weapon.pistol" },
      startPoint: { x: start.playerX, y: start.playerY }, spending: state.spending, firstReachable,
      end: readCombat(state), responses, trace,
      tactics: state.tactics ? JSON.parse(state.tactics) : undefined,
      frames: await frameSummary(page),
    };
    console.log(JSON.stringify(result));
    return result;
  } catch (error) {
    console.error(JSON.stringify({ mode, error: String(error), state: await snapshot(page).catch(() => undefined), errors }));
    throw error;
  } finally {
    if (held) await page.mouse.up();
    await context.close();
  }
}

const browser = await chromium.launch({ channel: "msedge", headless: true });
try {
  const results = new Map();
  for (const mode of cases) results.set(mode, await play(browser, mode));
  const fixed = results.get("bearing-fixed");
  const response = results.get("bearing-response");
  if (fixed?.tactics?.enemies && response?.tactics?.enemies) {
    assert.ok(fixed.firstReachable && response.firstReachable, "The east firing position is reached in both runs");
    assert.ok(fixed.end.health < fixed.openingBudget.health, "The approaching guards cause real damage");
    assert.ok(response.end.health > fixed.end.health && response.end.phase === "playing",
      "Responding to the guards improves survival on the same building and research budget");
    assert.ok(response.end.sources.camp.killed > 0);
  }
} finally {
  await browser.close();
}
