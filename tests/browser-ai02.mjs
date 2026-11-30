import assert from "node:assert/strict";
import { appendFile, mkdir, mkdtemp, readFile, realpath, writeFile } from "node:fs/promises";
import { basename, dirname, join, resolve } from "node:path";
import { chromium } from "playwright-core";
import { createFullWorld } from "../src/full-world.ts";
import { TILE_SIZE } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { BLUEPRINT_IDS, R2 } from "../src/r2-config.ts";
import { traceTowerRay } from "../src/tower-attack.ts";
import {
  aim, buildRoute, center, deploy, frameSummary, position, readProfile, research,
  same, snapshot, startFrameSample, waitFor, walk,
} from "./browser-full-controls.mjs";
import { openBrowserTestServer } from "./browser-regression-server.mjs";

const [mode = "ordinary", version = "candidate", seedArgument] = process.argv.slice(2);
assert.ok(["assay", "wild", "opening", "ordinary", "reopen"].includes(mode));
assert.ok(["baseline", "candidate"].includes(version));
assert.ok(!["ordinary", "reopen"].includes(mode) || version === "candidate");
const baseline = version === "baseline";
const seed = Number(seedArgument ?? (mode === "assay" ? 1 : 12));
assert.ok(Number.isSafeInteger(seed));
assert.ok(!["ordinary", "reopen"].includes(mode) || seed === 12, "The documented ordinary route is authored for seed 12");

const evidenceRoot = resolve(process.env.ESTD_AI02_QA_DIR ?? ".estd-private/ai02/qa");
await mkdir(evidenceRoot, { recursive: true });
const resumeDirectory = process.env.ESTD_AI02_RESUME_DIR;
assert.equal(Boolean(resumeDirectory), mode === "reopen", "Use reopen with an exact saved AI02 QA evidence directory");
const evidenceDir = resumeDirectory ? await realpath(resumeDirectory)
  : await mkdtemp(join(evidenceRoot, `${version}-${mode}-${seed}-`));
if (resumeDirectory) {
  assert.equal(dirname(evidenceDir), await realpath(evidenceRoot));
  assert.ok(basename(evidenceDir).startsWith("candidate-ordinary-12-"));
}
const profileDir = join(evidenceDir, "edge-profile");
const attemptPrefix = resumeDirectory ? `reopen-${Date.now()}-` : "";
const logFile = join(evidenceDir, `${attemptPrefix}stages.jsonl`);
const savedProfile = join(evidenceDir, "saved-profile.json");
const savedSession = join(evidenceDir, "saved-session.json");

const south = {
  base: { col: 31, row: 117 }, service: { col: 31, row: 118 },
  wall: { col: 35, row: 122 }, defense: { col: 34, row: 122 },
  towers: [{ col: 33, row: 121 }, { col: 32, row: 123 }],
  overlook: { col: 37, row: 116 },
};
const mining = "research.player.mining";
const health = "research.player.health";
const southOre = ({ col, row }) => col >= 14 && col <= 33 && row >= 105 && row < 127
  && !south.towers.some((tower) => tower.col === col && tower.row === row);

const playerPoint = ({ playerX: x, playerY: y }) => ({ x, y });
const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
const inTiles = ({ x, y }) => ({ x: x / TILE_SIZE, y: y / TILE_SIZE });
const onCanvas = (state, point) => {
  const x = (point.x - state.cameraX) * state.scale;
  const y = (point.y - state.cameraY) * state.scale;
  const padding = 8 * state.scale;
  return x >= padding && y >= padding && x < state.viewWidth - padding && y < state.viewHeight - padding;
};
const forces = (state) => state.tactics ? JSON.parse(state.tactics).enemies : undefined;
const campUnits = (state) => forces(state)?.units?.filter(({ source }) => source === "camp") ?? [];
const sourceCount = (state, source, stat) => state.full?.sources[source]?.[stat] ?? 0;
const raidFrom = (state) => state.full?.raid?.[0];

function summary(state) {
  if (!state) return undefined;
  return {
    tick: state.elapsedMs, phase: state.phase, bundle: state.bundle, fingerprint: state.fingerprint,
    position: position(state), point: playerPoint(state), health: state.health, gold: state.gold,
    shots: state.shotsFired, ammo: state.magazineAmmo, firstEnemyHitAt: state.firstEnemyHitAt,
    mining: state.mining, kills: state.kills, production: state.production, baseSpending: state.baseSpending,
    researchSpending: state.researchSpending, spending: state.spending, towerHits: state.towerHits,
    wallDamage: Number(state.wallDamage), playerHits: Number(state.playerHits), peakActive: state.peakActive,
    campHp: state.campHp, firstSpawnAt: Number(state.firstSpawnAt), firstDepartureAt: Number(state.firstDepartureAt),
    departed: Number(state.departed), sources: state.full?.sources,
  };
}

async function note(stage, state, evidence) {
  const line = JSON.stringify({ stage, seed, ...summary(state), ...evidence });
  console.log(line);
  await appendFile(logFile, line + "\n", "utf8");
}

async function setup(page, origin) {
  const url = new URL("/", origin);
  url.searchParams.set("seed", String(seed));
  url.searchParams.set("r1metrics", "1");
  url.searchParams.set("tacticsmetrics", "1");
  assert.equal((await page.goto(url.href))?.status(), 200);
  await page.locator("#r2-start:enabled").waitFor();
  await note("Production entry in Edge", await snapshot(page), { origin, evidenceDir, mode, version });
  const before = await snapshot(page);
  await page.waitForTimeout(750);
  const after = await snapshot(page);
  assert.match(after.bundle, /^\/assets\/r1-main-[^/]+\.js$/);
  assert.equal(before.elapsedMs, 0);
  assert.equal(after.elapsedMs, 0);
  assert.equal(Number(after.firstSpawnAt || 0), 0);
  await note("Shelter held the expedition clock and production", after, { wallClockWaitMs: 750 });
}

async function startRun(page, options) {
  const first = await deploy(page, options);
  assert.equal(first.fingerprint, world.fingerprint);
  if (!baseline) assert.ok(Array.isArray(first.full.raid), "The read-only raid history is available");
  assert.equal(first.full.threat, "threat.base");
  assert.equal(first.shotsFired, 0);
  assert.equal(sourceCount(first, "camp", "spawned"), 0, "There are no preloaded camp troops");
  assert.ok(first.elapsedMs < 1_320, "Opening sample must precede first camp production");
  await note("Live zero-gold opening", first, { blueprints: first.knownBlueprints, runId: first.runId });
  return first;
}

async function firstProduction(page) {
  const expected = baseline ? 61_320 : 1_320;
  const state = await waitFor(page, "First physically produced camp soldier",
    (s) => Number(s.firstSpawnAt) > 0 && campUnits(s).length === 1, expected + 20_000);
  assert.equal(Number(state.firstSpawnAt), expected);
  assert.equal(sourceCount(state, "camp", "spawned"), 1);
  assert.equal(sourceCount(state, "camp", "killed"), 0);
  await note("First camp spawn", state, { unit: campUnits(state)[0], campStatus: await page.locator("#r1-camp").textContent() });
  return state;
}

function observedMap(state, world, route) {
  const buildingMap = new Map(state.full.buildings.map((building) => [`${building.cell.col},${building.cell.row}`, building]));
  const getBuilding = ({ col, row }) => buildingMap.get(`${col},${row}`);
  return {
    getBuilding,
    isPassableStructure: (building) => route?.isOpen(building.cell) ?? false,
    getCell(cell) {
      const authored = world.map.getCell(cell);
      if (!authored) return undefined;
      const terrain = route?.isOpen(cell) ? "empty" : authored.terrain;
      return { ...authored, terrain, buildingId: getBuilding(cell)?.id ?? null };
    },
  };
}

function reachable(state, world, { limit = R1.pistol.range - 6, filter = () => true, route } = {}) {
  const origin = playerPoint(state);
  const map = observedMap(state, world, route);
  return state.visibleEnemies.filter((enemy) => filter(enemy) && onCanvas(state, enemy) && distance(origin, enemy) < limit &&
    !traceTowerRay(map, inTiles(origin), inTiles(enemy), false, true, true))
    .sort((a, b) => distance(origin, a) - distance(origin, b));
}

async function oneShot(page, before, target) {
  await aim(page, target);
  await page.mouse.down();
  try {
    const after = await waitFor(page, "Exactly one real shot fires", (s) => s.shotsFired > before.shotsFired, 2_500);
    assert.equal(after.shotsFired, before.shotsFired + 1);
    return after;
  } finally {
    await page.mouse.up();
  }
}

async function pistolFight(page, world, start, belongsToGroup, count, route, provocation) {
  const deadline = start.elapsedMs + 13_000;
  let state = start;
  let reloads = 0;
  let nextShotAt = start.elapsedMs + R1.pistol.intervalMs;
  const outcomes = new Map();
  if (provocation) outcomes.set(provocation.id, provocation);
  const provedKills = () => [...outcomes.values()].filter((unit) => unit.shots.at(-1).hpAfter === 0);
  while (state.phase === "playing" && state.elapsedMs < deadline) {
    const ids = new Set((forces(state)?.units ?? []).filter(belongsToGroup).map(({ id }) => id));
    const [target] = reachable(state, world, { route, filter: (enemy) => ids.has(enemy.id) });
    if (!target || state.elapsedMs < nextShotAt) {
      await page.waitForTimeout(25);
      state = await snapshot(page);
      continue;
    }
    if (state.magazineAmmo === 0) {
      await page.keyboard.press("F");
      state = await waitFor(page, "Pistol completes manual reload", (s) => s.magazineAmmo === R1.pistol.magazine, 2_000);
      reloads += 1;
      continue;
    }
    const shootBefore = state;
    const fired = await oneShot(page, shootBefore, target);
    nextShotAt = fired.elapsedMs + R1.pistol.intervalMs;
    const afterById = new Map(fired.visibleEnemies.map((enemy) => [enemy.id, enemy]));
    const affected = shootBefore.visibleEnemies.filter((enemy) => ids.has(enemy.id)).filter((enemy) => {
      const after = afterById.get(enemy.id);
      return after ? after.hp < enemy.hp : fired.kills === shootBefore.kills + 1
        && same(position(shootBefore), position(fired));
    });
    if (affected.length === 1) {
      const damaged = affected[0];
      const after = afterById.get(damaged.id);
      const unit = outcomes.get(damaged.id) ?? { id: damaged.id, initialHp: damaged.hp, shots: [] };
      unit.shots.push({ at: fired.elapsedMs, hpBefore: damaged.hp, hpAfter: after?.hp ?? 0 });
      outcomes.set(damaged.id, unit);
    }
    await note("Pistol shot at actual soldier", fired, { aimedId: target.id, provedHits: affected.map(({ id }) => id) });
    state = fired;
    if (provedKills().length === count) break;
  }
  const tested = provedKills();
  assert.equal(tested.length, count, "The normal inputs precisely observe the required pistol kills");
  const expectedHp = baseline ? R1.enemy.soldier.hp : 2 * R1.enemy.soldier.hp;
  for (const unit of tested) {
    assert.equal(unit.initialHp, expectedHp);
    assert.equal(unit.shots.length, Math.ceil(expectedHp / R1.pistol.damage));
    assert.ok(unit.shots.every(({ hpBefore, hpAfter }) => hpBefore - hpAfter === R1.pistol.damage));
  }
  assert.equal(state.spending, 0);
  return { state, evidence: {
    tested, unitsObserved: [...outcomes.values()], reloads, elapsedMs: state.elapsedMs - start.elapsedMs,
    shotsDuringFight: state.shotsFired - start.shotsFired, healthLost: start.health - state.health,
  } };
}

async function pistolAssay(page, world) {
  await startRun(page);
  await walk(page, south.defense);
  const before = await waitFor(page, "Matched camp assay time", (state) => state.elapsedMs >= 6_000, 9_000);
  assert.equal(before.shotsFired, 0);
  const alarm = await oneShot(page, before, center(world.camp));
  const beforeUnits = campUnits(before);
  const body = beforeUnits.find(({ id, hp }) => alarm.visibleEnemies.some((unit) => unit.id === id && unit.hp === hp - R1.pistol.damage));
  const provocation = body ? { id: body.id, initialHp: body.hp, shots: [{
    at: alarm.elapsedMs, hpBefore: body.hp, hpAfter: body.hp - R1.pistol.damage,
  }] } : undefined;
  const hitCamp = alarm.campHp === before.campHp - R1.pistol.damage;
  assert.ok(hitCamp || (!baseline && provocation), "The initial shot really damages the camp or a standby guard");
  await note("One real pistol hit provokes the camp", alarm, { before: summary(before), beforeUnits, hitCamp, provocation });
  let start = alarm;
  if (!baseline) {
    assert.equal(beforeUnits.length, 4);
    assert.ok(beforeUnits.every(({ passive, bornAt }, index) => passive && bornAt === (index + 1) * 1_320));
    start = await waitFor(page, "Already produced defenders respond to the one hit",
      (s) => campUnits(s).some(({ id, passive }) => !passive && beforeUnits.some((unit) => unit.id === id)));
    assert.ok(campUnits(start).every(({ bornAt }) => bornAt % 1_320 === 0));
    await note("The genuine hit activates existing camp defenders under normal production", start, { units: campUnits(start) });
  }
  const { state, evidence } = await pistolFight(page, world, start, ({ source }) => source === "camp", 1, undefined, provocation);
  await note("Pistol assay measured live damage", state, { fight: evidence });
}

async function wildAssay(page, world) {
  await startRun(page);
  const groups = baseline ? world.patrols : world.encounters;
  const group = groups.find(({ tier, entry }) => tier === 1 && entry.col > world.camp.col);
  assert.ok(group?.count >= 2 && group?.count <= 4);
  const belongsToGroup = ({ sourceId }) => sourceId === group.id;
  const route = buildRoute(page, world);
  let state;
  for (const waypoint of world.routes.east.filter(({ row }) => row < 110 && row >= group.entry.row - 2)) {
    await route.go(waypoint, { protect: false, tier: 1 });
    state = await snapshot(page);
    const ids = new Set((forces(state)?.units ?? []).filter(belongsToGroup).map(({ id }) => id));
    if (reachable(state, world, { route, filter: ({ id }) => ids.has(id) }).length) break;
  }
  assert.ok(state?.elapsedMs < 45_000, "The small encounter remains an initial-weapon assay before raid pressure");
  await note("Initial pistol reaches a real Tier I encounter", state, { group });
  const result = await pistolFight(page, world, state, belongsToGroup, group.count, route);
  await note("Small encounter cleared by real pistol inputs", result.state, {
    group, fight: result.evidence,
  });
}

function assertRaid(raid) {
  assert.ok(raid?.formedAt, "The browser observed a normal raid");
  assert.equal(raid.memberIds.length, 50);
  assert.equal(new Set(raid.memberIds).size, 50);
  assert.ok(raid.formedAt >= 50 * 1_320);
}

async function witnessRaid(page, world, { waitForApproach = false } = {}) {
  const state = await waitFor(page, "Fifty real camp members form a normal raid",
    (s) => raidFrom(s)?.memberIds?.length === 50, 105_000);
  const raid = raidFrom(state);
  assertRaid(raid);
  assert.equal(state.campHp, world.pressure.campHp);
  await note("Normal fifty-member camp raid", state, {
    raid, campStatus: await page.locator("#r1-camp").textContent(), campHint: await page.locator("#r1-camp-hint").textContent(),
  });
  const departure = await waitFor(page, "A real raid body leaves the camp", (s) => {
    const current = raidFrom(s);
    return current?.firstExitAt >= raid.formedAt && (!waitForApproach || s.visibleEnemies?.some(({ id }) => current.exitedIds.includes(id)));
  }, 24_000);
  const departed = raidFrom(departure);
  const witnessed = departure.visibleEnemies.filter(({ id }) => departed.exitedIds.includes(id));
  await note("Raid exits physically and comes into player view", departure, { raid: departed, witnessed });
  await page.screenshot({ path: join(evidenceDir, "raid.png") });
  return departed;
}

async function testOpening(page, world) {
  await startRun(page);
  await firstProduction(page);
  if (baseline) {
    const after = await waitFor(page, "Baseline first automatic departure", (s) => Number(s.firstDepartureAt) > 0, 25_000);
    await note("Baseline camp timing", after, { squads: forces(after)?.squads?.filter(({ source }) => source === "camp") });
    return;
  }
  const raid = await witnessRaid(page, world);
  let state = await snapshot(page);
  const settleAt = state.elapsedMs + 16_000;
  while (state.phase === "playing" && state.elapsedMs < settleAt && raidFrom(state)?.exitedIds.length !== 50) {
    await page.waitForTimeout(100);
    state = await snapshot(page);
  }
  const tracked = raidFrom(state);
  assert.deepEqual(tracked?.memberIds, raid.memberIds);
  await note("Unprovoked first-wave exit accounting", state, { raid: tracked });
}

async function paidResearch(page, route, id) {
  const before = await snapshot(page);
  const price = before.full.prices.player;
  await route.earn(price, southOre);
  await route.go(south.service);
  if (!await page.locator("#r2-research-player").isVisible()) await page.locator("#r2-research").click();
  await page.locator(`#full-target option[value="${id}"]`).waitFor({ state: "attached" });
  assert.equal((await research(page, "player", { target: id })).price, price);
  const after = await waitFor(page, `Paid research advances ${id}`,
    ({ full }) => full.levels[id] === before.full.levels[id] + 1);
  await note("Paid active research", after, { researchId: id, level: after.full.levels[id], price });
}

async function pickup(page, route, site, options = {}) {
  await route.go(site.cell, { tier: 3, ...options });
  await page.keyboard.press("E");
  const state = await waitFor(page, `Physical discovery ${site.id}`,
    ({ full }) => full.rewards.some(({ sourceId }) => sourceId === site.id));
  await note("Real map discovery", state, { site: site.id, blueprints: state.knownBlueprints });
  return state;
}

async function fireSmg(page, target) {
  const before = await snapshot(page);
  await page.keyboard.press("2");
  await waitFor(page, "Equipped real SMG", ({ slot }) => slot === 2);
  await aim(page, center(target));
  await page.mouse.down();
  try {
    return await waitFor(page, "Fired real SMG", (state) => state.smgFires > before.smgFires);
  } finally {
    await page.mouse.up();
  }
}

function fallback(state, route) {
  const current = position(state);
  const threats = state.visibleEnemies.filter(({ passive }) => !passive);
  const margin = (point) => Math.min(...threats.map((enemy) => distance(point, enemy)));
  const currentMargin = margin(playerPoint(state));
  const buildings = state.full.buildings.map(({ cell }) => cell);
  const options = [];
  for (const [dc, dr] of [[-1, 0], [1, 0], [0, -1], [0, 1]]) {
    for (let step = 1; step <= 4; step += 1) {
      const cell = { col: current.col + step * dc, row: current.row + step * dr };
      if (!route.isOpen(cell) || buildings.some((building) => same(building, cell))) break;
      const gap = margin(center(cell));
      if (gap < currentMargin - TILE_SIZE / 2) break;
      options.push({ cell, margin: gap });
    }
  }
  return options.sort((a, b) => b.margin - a.margin)
    .find(({ margin: gap }) => gap > currentMargin + TILE_SIZE)?.cell;
}

async function defend(page, world, route) {
  const deadline = Date.now() + 22_000;
  let state = await snapshot(page);
  let held = false;
  try {
    while (state.phase === "playing" && Date.now() < deadline) {
      const [enemy] = reachable(state, world, { route, filter: (body) => !body.passive });
      if (!enemy) return;
      const retreat = distance(playerPoint(state), enemy) < 44 ? fallback(state, route) : undefined;
      if (retreat) {
        if (held) { await page.mouse.up(); held = false; }
        await walk(page, retreat);
        state = await snapshot(page);
        continue;
      }
      await aim(page, enemy);
      if (!held) { await page.mouse.down(); held = true; }
      await page.waitForTimeout(45);
      state = await snapshot(page);
    }
  } finally {
    if (held) await page.mouse.up();
  }
  assert.equal(state.phase, "playing", "Player survived local combat");
}

async function combatTravel(page, world, route, points) {
  for (const cell of points) {
    await defend(page, world, route);
    await route.go(cell, { tier: 3, protect: false });
  }
  await defend(page, world, route);
}

async function buildFieldTowers(page, world, route, cell) {
  await combatTravel(page, world, route, [cell]);
  const before = await snapshot(page);
  const road = [...world.routes.east, ...world.routes.west];
  const map = observedMap(before, world, route);
  const origin = inTiles(playerPoint(before));
  const offsets = [[-1, 0], [1, 0], [-2, 0], [2, 0], [-1, -1], [1, -1], [-1, 1], [1, 1], [-2, -1], [2, -1]];
  const beside = offsets.map(([dc, dr]) => ({ col: cell.col + dc, row: cell.row + dr }));
  const pads = beside.filter((point) => {
    if (map.getCell(point)?.terrain !== "dirt" || map.getBuilding(point) || road.some((waypoint) => same(point, waypoint))) return false;
    const cover = traceTowerRay(map, origin, inTiles(center(point)), false, true, true);
    return !!cover && same(cover.cell, point);
  });
  const count = Math.min(pads.length, Math.floor(before.gold / R1.tower.cost), 2);
  for (const pad of pads.slice(0, count)) await route.construct("tower", pad);
  if (count) await note("Real income pays for forward tower support", await snapshot(page), { pads: pads.slice(0, count) });
}

function recordPursuit(page, encounterIds) {
  const first = new Map();
  const proved = new Map();
  let stopped = false;
  const task = (async () => {
    do {
      const state = await snapshot(page);
      const wild = (forces(state)?.units ?? []).filter(({ sourceId, aggroTargetId }) => encounterIds.has(sourceId) && aggroTargetId);
      const visibleIds = new Set((state.visibleEnemies ?? []).map(({ id }) => id));
      for (const unit of wild) {
        const sample = { tick: state.elapsedMs, player: playerPoint(state), unit: unit.point, visible: visibleIds.has(unit.id) };
        if (sample.visible && !first.has(unit.id)) first.set(unit.id, {
          sourceId: unit.sourceId, target: unit.aggroTargetId, lockAt: unit.aggroAt, start: sample,
        });
        const start = first.get(unit.id);
        if (!start || start.target !== unit.aggroTargetId || !Number.isFinite(start.lockAt) || proved.has(unit.id)) continue;
        if (sample.tick - start.lockAt > 8_000 && distance(sample.player, sample.unit) > R1.enemy.senseRange) {
          const result = { id: unit.id, ...start, end: sample, durationMs: sample.tick - start.lockAt };
          proved.set(unit.id, result);
          if (proved.size <= 2) {
            await note("Same visible wild encounter tracks beyond eight seconds and first sight range", state, { pursuit: result });
          }
        }
      }
      await page.waitForTimeout(120);
    } while (!stopped);
  })();
  task.catch(() => {});
  return { proved, async stop() { stopped = true; await task; } };
}

async function ordinary(page, world) {
  const first = await startRun(page);
  assert.deepEqual(first.knownBlueprints, []);
  assert.ok(await page.locator("#r2-carry").isDisabled());
  await firstProduction(page);
  await startFrameSample(page);
  let pursuers;
  const route = buildRoute(page, world);
  try {
    await route.earn(R2.base.cost + R1.wall.cost + 2 * R1.tower.cost, southOre);
    await route.go(south.service);
    await route.construct("base", south.base);
    for (const tower of south.towers) await route.construct("tower", tower);
    await route.go(south.defense);
    await route.construct("wall", south.wall);
    const built = await snapshot(page);
    assert.equal(built.baseSpending, R2.base.cost);
    assert.equal(built.spending, R2.base.cost + R1.wall.cost + 2 * R1.tower.cost);
    assert.ok(built.mining > 0);
    await note("Real mining pays for base, towers, wall", built);
    await paidResearch(page, route, mining);
    await paidResearch(page, route, mining);
    await paidResearch(page, route, health);
    await route.go(south.overlook, { protect: false });
    await page.keyboard.press("F");
    const raid = await witnessRaid(page, world, { waitForApproach: true });

    pursuers = recordPursuit(page, new Set(world.encounters.map(({ id }) => id)));
    const blueprints = world.pickups.filter(({ kind }) => kind === "blueprint");
    const eastAt = (row) => world.routes.east.find((cell) => cell.row === row);
    const westAt = (row) => world.routes.west.find((cell) => cell.row === row);
    const firstGroup = world.encounters.find(({ tier, entry }) => tier === 1 && entry.col > world.camp.col);
    await route.go(eastAt(firstGroup.entry.row + 3), { tier: 1, protect: false });
    await pickup(page, route, blueprints[0], { protect: false });
    const trial = await fireSmg(page, { col: blueprints[0].cell.col, row: blueprints[0].cell.row - 1 });
    assert.notEqual(trial.reserve, "infinite");
    await note("Physical first blueprint enabled finite SMG trial", trial, { reserve: trial.reserve });
    await page.keyboard.press("1");
    await route.go(eastAt(85), { tier: 3, protect: false });
    await waitFor(page, "Wild pursuit persists despite leaving initial sight range", () => pursuers.proved.size > 0, 8_000);
    await combatTravel(page, world, route, [eastAt(83), eastAt(78), eastAt(74)]);
    await pickup(page, route, blueprints[1], { protect: false });
    await buildFieldTowers(page, world, route, eastAt(68));
    await combatTravel(page, world, route, [65, 62, 59, 56, 53].map(eastAt));
    await buildFieldTowers(page, world, route, eastAt(50));
    await combatTravel(page, world, route, [47, 45, 42].map(eastAt));
    await combatTravel(page, world, route, [westAt(42), ...[39, 36, 33, 31, 28, 26, 24].map(westAt)]);
    await pickup(page, route, blueprints[2], { protect: false });
    assert.ok(pursuers.proved.size > 0, "At least one observed wild enemy maintains a lock past eight seconds and first sight range");
    await route.go(world.extraction, { tier: 3 });
    const ready = await snapshot(page);
    assert.deepEqual([...ready.knownBlueprints].sort(), BLUEPRINT_IDS);
    assert.ok(ready.campHp > 0, "Ordinary extraction kept the camp present");
    await page.keyboard.press("E");
    await page.locator("#r2-save[data-status=saved]").waitFor({ timeout: 15_000 });
    const terminal = await snapshot(page);
    assert.equal(terminal.phase, "won");
    assert.ok(terminal.elapsedMs >= ready.elapsedMs + R2.extraction.durationMs - 100);
    const saved = await readProfile(page);
    const receipt = saved.receipts.at(-1);
    assert.equal(receipt.runId, terminal.runId);
    assert.deepEqual(saved.archive.profile.progress.blueprintIds, BLUEPRINT_IDS);
    assert.ok(saved.archive.profile.progress.unlockedContentIds.includes("weapon.smg"));
    await writeFile(savedProfile, JSON.stringify(saved, null, 2), "utf8");
    await writeFile(savedSession, JSON.stringify({ origin: new URL(page.url()).origin, bundle: terminal.bundle,
      runId: terminal.runId, profileId: saved.profileId, fingerprint: terminal.fingerprint }), "utf8");
    await note("Normal extraction with an actual archived receipt", terminal, {
      receipt, runId: terminal.runId, profileId: saved.profileId, frames: await frameSummary(page, raid.formedAt),
      raid: raidFrom(terminal),
    });
    await page.screenshot({ path: join(evidenceDir, "archive.png") });
    return saved;
  } finally {
    await pursuers?.stop();
  }
}

async function reopenedDefeat(page, world, archived) {
  assert.deepEqual(await readProfile(page), archived);
  const start = await startRun(page, { carry: true });
  const previousRunId = archived.receipts.at(-1).runId;
  assert.notEqual(start.runId, previousRunId);
  const fired = await fireSmg(page, { col: 31, row: 121 });
  assert.equal(fired.reserve, "infinite");
  await note("Reopened Edge and fired the physically archived SMG", fired, { previousRunId, runId: start.runId });
  const route = buildRoute(page, world);
  const fragment = world.pickups.find(({ kind }) => kind === "fragment");
  const found = await pickup(page, route, fragment, { protect: false });
  assert.ok(found.full.discovered.elementFragments.some(({ elementId }) => elementId === fragment.element));
  assert.deepEqual(await readProfile(page), archived);
  const [nearby] = world.encounters.filter(({ tier }) => tier === 1).sort((a, b) =>
    distance(center(a.entry), center(fragment.cell)) - distance(center(b.entry), center(fragment.cell)));
  try {
    await route.go(nearby.entry, { tier: 3, protect: false });
  } catch (error) {
    if ((await snapshot(page)).phase !== "lost") throw error;
  }
  const lost = await waitFor(page, "Real defeat leaves the earlier archive alone", ({ phase }) => phase === "lost", 100_000);
  assert.deepEqual(await readProfile(page), archived);
  assert.equal(lost.runId, start.runId);
  assert.ok(lost.full.discovered.elementFragments.some(({ elementId }) => elementId === fragment.element));
  await note("Real defeat preserved the existing archive and withheld this run's fragment", lost,
    { fragment: fragment.id, runId: lost.runId, lossCause: lost.full.lossCause, receiptCount: archived.receipts.length });
  await page.screenshot({ path: join(evidenceDir, `${attemptPrefix}defeat.png`) });
}

const target = process.env.ESTD_FULL_PLAYTEST_URL;
const archiveSession = resumeDirectory ? JSON.parse(await readFile(savedSession, "utf8")) : undefined;
if (archiveSession) {
  assert.ok(target, "Set ESTD_FULL_PLAYTEST_URL to the original test origin to resume");
  assert.equal(new URL(target).origin, archiveSession.origin, "Resume must use the original test origin");
}
const service = target ? { url: target, close: async () => {} } : await openBrowserTestServer({ playtest: true });
const origin = new URL(service.url).origin;
assert.notEqual(new URL(origin).port, "5175", "Keep software verification independent of the official preview");
const errors = [];
let page;
let context;
const world = createFullWorld(seed);

async function launch() {
  context = await chromium.launchPersistentContext(profileDir, {
    channel: "msedge", headless: true, viewport: { width: 1600, height: 1100 },
  });
  page = context.pages()[0] ?? await context.newPage();
  page.on("pageerror", (error) => errors.push(error.stack ?? error.message));
  await setup(page, origin);
}

try {
  await launch();
  if (mode === "assay") await pistolAssay(page, world);
  if (mode === "wild") await wildAssay(page, world);
  if (mode === "opening") await testOpening(page, world);
  if (mode === "ordinary") {
    const archived = await ordinary(page, world);
    await context.close();
    await launch();
    await reopenedDefeat(page, world, archived);
  }
  if (mode === "reopen") {
    const archived = JSON.parse(await readFile(savedProfile, "utf8"));
    assert.equal(archiveSession.profileId, archived.profileId);
    assert.equal(archiveSession.runId, archived.receipts.at(-1).runId);
    assert.equal(archiveSession.fingerprint, world.fingerprint);
    assert.equal(archiveSession.bundle, (await snapshot(page)).bundle);
    assert.deepEqual(archived.archive.profile.progress.blueprintIds, BLUEPRINT_IDS);
    await reopenedDefeat(page, world, archived);
  }
  assert.deepEqual(errors, []);
  await note("Edge run completed", await snapshot(page), { mode, version, origin, evidenceDir, normalClock: true,
    input: "keyboard and mouse", browser: context.browser()?.version() });
} catch (error) {
  const state = await snapshot(page).catch(() => undefined);
  await note("Edge run failed", state, { mode, version, origin, evidenceDir, error: error.message.slice(0, 1_200) });
  await writeFile(join(evidenceDir, `${attemptPrefix}failure.json`), JSON.stringify({ stack: error.stack, errors, state }, null, 2), "utf8");
  await page?.screenshot({ path: join(evidenceDir, `${attemptPrefix}failure.png`), timeout: 3_000 }).catch(() => {});
  process.exitCode = 1;
} finally {
  try {
    await context?.close();
  } finally {
    await service.close();
  }
}
