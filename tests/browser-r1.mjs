import assert from "node:assert/strict";
import { mkdir, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { chromium } from "playwright-core";
import { openBrowserTestServer } from "./browser-regression-server.mjs";

const TILE = 24;
const viewport = { width: 1280, height: 900 };
const scriptsRoot = dirname(fileURLToPath(import.meta.url));
const at = (col, row) => ({ col, row });
const center = ({ col, row }) => ({ x: (col + 0.5) * TILE, y: (row + 0.5) * TILE });
const spawn = at(19, 92);
const camp = at(29, 92);
const frontWall = at(23, 92);
const frontTower = at(23, 91);
const groundFront = at(22, 92);
const excavatedGround = at(20, 91);
const expandedGround = at(21, 91);
const shelter = at(20, 90);
const oreCells = [at(18, 92), at(19, 91), at(19, 93), at(20, 91), at(20, 93)];
const reserveOre = [at(17, 92), at(18, 91), at(18, 93)];
const select = { tower: "#r1-buy-tower", wall: "#r1-buy-wall", salvage: "#r1-salvage" };
const knownNumbers = ["viewWidth", "viewHeight", "cameraX", "cameraY", "scale",
  "playerX", "playerY", "playerCol", "playerRow", "hoverCol", "hoverRow", "hoverHp", "wallHp",
  "elapsedMs", "shotsFired", "towerHits", "towerFirstHitAt", "departed", "firstSpawnAt", "firstDepartureAt",
  "firstWallHitAt", "firstBreachAt", "peakWallAttackers", "wallHits", "campHp", "campDestroyedAt",
  "enemyCount", "spawned", "killed", "mining", "kills", "refunds", "spending", "firstIncomeAt", "firstMiningAt", "firstTowerAt",
  "firstWallAt", "firstArrivalAt", "firstEnemyHitAt", "firstCampHitAt", "pistolHits", "pistolKills",
  "hoverTowerHp", "hoverTowerDismantlesAt", "groundTowerHits", "firstGroundTowerHitAt", "groundTowerDamage",
  "lastGroundTowerHitAt", "lastGroundTowerHitEnemyId", "groundTowersDestroyed", "lastGroundTowerDestroyedAt"];

async function snapshot(page) {
  return page.evaluate(({ numberFields }) => {
    const node = document.getElementById("r1-status");
    const result = { ...(node?.dataset ?? {}) };
    for (const field of numberFields) {
      if (Object.hasOwn(result, field) && result[field] !== "") result[field] = Number(result[field]);
    }
    const text = (id) => document.getElementById(id)?.textContent?.trim() ?? "";
    const numberFromText = (id) => Number(text(id).match(/\d+/)?.[0]);
    result.phase = document.getElementById("r1-state")?.dataset.phase;
    result.bundle = performance.getEntriesByType("resource").map(({ name }) => new URL(name).pathname)
      .find((name) => /\/assets\/r1-main-[^/]+\.js$/.test(name));
    result.gold = numberFromText("r1-gold");
    result.health = numberFromText("r1-health");
    result.ammo = text("r1-ammo");
    result.campText = text("r1-camp");
    result.feedback = text("r1-feedback");
    result.mode = text("r1-mode");
    result.inspect = text("r1-hover");
    result.visibleEnemies = JSON.parse(node?.dataset.visibleEnemies ?? "[]");
    if (result.latestTowerShot) result.latestTowerShot = JSON.parse(result.latestTowerShot);
    return result;
  }, { numberFields: knownNumbers });
}

async function untilField(page, field, minimum, timeout = 6000) {
  await page.waitForFunction(({ field, minimum }) => {
    const raw = document.getElementById("r1-status")?.dataset[field];
    return raw !== undefined && raw !== "" && Number(raw) >= minimum;
  }, { field, minimum }, { timeout });
}

async function openRound(page, baseUrl, seed, metrics = true) {
  const url = new URL("/", baseUrl);
  url.searchParams.set("seed", String(seed));
  if (metrics) url.searchParams.set("r1metrics", "1");
  assert.equal((await page.goto(url.href))?.status(), 200);
  await page.locator("#r1-canvas").waitFor();
  await untilField(page, "viewWidth", 1);
  const initial = await snapshot(page);
  assert.equal(initial.phase, "playing");
  assert.ok(initial.bundle, "The official production bundle must be loaded");
  assert.equal(initial.gold, 0);
  assert.equal(initial.playerCol, spawn.col);
  assert.equal(initial.playerRow, spawn.row);
  assert.match(initial.campText, /沉睡/);
  for (const id of Object.values(select)) assert.equal(await page.locator(id).count(), 1);
  if (metrics) {
    assert.equal(initial.shotsFired, 0, "A fresh production round has not fired");
    assert.equal(initial.groundTowerHits, 0);
    assert.equal(initial.refunds, 0);
  }
  return initial;
}

async function aimAt(page, point) {
  const state = await snapshot(page);
  const canvas = await page.locator("#r1-canvas").boundingBox();
  assert.ok(canvas && canvas.width > 0 && canvas.height > 0);
  const scaleX = state.scale * canvas.width / state.viewWidth;
  const scaleY = state.scale * canvas.height / state.viewHeight;
  const localX = (point.x - state.cameraX) * scaleX;
  const localY = (point.y - state.cameraY) * scaleY;
  assert.ok(localX >= 0 && localX < canvas.width && localY >= 0 && localY < canvas.height,
    "Aim outside the playable viewport at " + JSON.stringify({ point, player: [state.playerX, state.playerY],
      camera: [state.cameraX, state.cameraY], localX, localY }));
  await page.mouse.move(canvas.x + localX, canvas.y + localY);
}

async function hover(page, position) {
  await aimAt(page, center(position));
  await page.waitForFunction(({ col, row }) => {
    const data = document.getElementById("r1-status")?.dataset;
    return Number(data?.hoverCol) === col && Number(data?.hoverRow) === row;
  }, position, { timeout: 2500 });
  return snapshot(page);
}

async function walk(page, position) {
  const target = center(position);
  for (const [field, reverse, forward] of [["playerX", "A", "D"], ["playerY", "W", "S"]]) {
    const current = (await snapshot(page))[field];
    const direction = Math.sign(target[field === "playerX" ? "x" : "y"] - current);
    const goal = target[field === "playerX" ? "x" : "y"];
    if (Math.abs(goal - current) <= 2) continue;
    const key = direction > 0 ? forward : reverse;
    await page.keyboard.down(key);
    try {
      await page.waitForFunction(({ field, goal, direction }) => {
        const data = document.getElementById("r1-status")?.dataset;
        return (goal - Number(data?.[field])) * direction <= 2;
      }, { field, goal, direction }, { timeout: 3800 });
    } finally {
      await page.keyboard.up(key);
    }
  }
  const result = await snapshot(page);
  assert.equal(result.playerCol, position.col, JSON.stringify(result));
  assert.equal(result.playerRow, position.row, JSON.stringify(result));
  return result;
}

async function shootOnce(page, position) {
  await aimAt(page, position);
  const previous = (await snapshot(page)).shotsFired;
  assert.ok(Number.isInteger(previous));
  await page.mouse.down();
  try {
    await untilField(page, "shotsFired", previous + 1, 3500);
  } finally {
    await page.mouse.up();
  }
  const result = await snapshot(page);
  assert.equal(result.shotsFired, previous + 1, "One trigger check must fire exactly once");
  return result;
}

async function digFive(page, position, remaining = 5) {
  const before = await hover(page, position);
  assert.equal(before.hoverTerrain, "dirt", JSON.stringify(before));
  assert.equal(before.hoverHp, remaining);
  for (let index = 1; index <= remaining; index += 1) {
    await shootOnce(page, center(position));
    const hit = await hover(page, position);
    assert.equal(hit.hoverHp, remaining - index, JSON.stringify(hit));
    assert.equal(hit.hoverTerrain, index < remaining ? "dirt" : "empty");
    assert.equal(hit.gold, before.gold + (index === remaining ? 2 : 0),
      "A tile pays once on the actual fifth hit");
  }
}

async function applySelection(page, position, expectedCost, before) {
  before ??= await snapshot(page);
  await hover(page, position);
  await page.mouse.down();
  await page.mouse.up();
  if (expectedCost > 0) await untilField(page, "spending", before.spending + expectedCost, 4000);
  const after = await hover(page, position);
  assert.equal(after.spending, before.spending + expectedCost, "Only a successful purchase increases expenditure");
  assert.equal(after.gold, after.mining + after.kills + after.refunds - after.spending, "Wallet reconciles with actual earnings");
  assert.equal(after.shotsFired, before.shotsFired, "Selecting and placing does not fire the pistol");
  if (expectedCost > 0) assert.equal(after.mode, "射击模式", "A paid placement consumes the build selection");
  return after;
}

async function chooseAndApply(page, kind, position, expectedCost) {
  const before = await snapshot(page);
  await page.locator(select[kind]).click();
  return applySelection(page, position, expectedCost, before);
}

function recordMoment(trace, stage, state) {
  trace.push({ stage, elapsedMs: state.elapsedMs, currentGold: state.gold, health: state.health,
    shotsFired: state.shotsFired, campHp: state.campHp, wallHp: state.wallHp, enemyCount: state.enemyCount,
    wallHits: state.wallHits, towerHits: state.towerHits, groundTowerHits: state.groundTowerHits,
    groundTowersDestroyed: state.groundTowersDestroyed });
}

async function fundFirstBuild(page, trace, partialCheck = false) {
  for (const [index, position] of oreCells.entries()) {
    if (partialCheck && index === 0) {
      await shootOnce(page, center(position));
      await shootOnce(page, center(position));
      const damaged = await hover(page, position);
      assert.equal(damaged.hoverHp, 3);
      assert.equal(damaged.gold, 0);
      await hover(page, at(19, 91));
      assert.equal((await hover(page, position)).hoverHp, 3);
      await digFive(page, position, 3);
    } else await digFive(page, position);
    if (index === 0) recordMoment(trace, "first mining income", await snapshot(page));
  }
  assert.equal((await snapshot(page)).gold, 10);
  if (partialCheck) {
    const before = await snapshot(page);
    const miss = await shootOnce(page, center(at(21, 92)));
    assert.equal(miss.gold, before.gold, "An empty shot does not create mining income");
    assert.equal(miss.campHp, before.campHp, "The camp starts beyond pistol range");
  }
}

async function checkInvalidPlacements(page) {
  const farWall = await chooseAndApply(page, "wall", frontWall, 0);
  assert.ok(farWall.hoverBuilding === "" || farWall.hoverBuilding === "none" || farWall.hoverBuilding === undefined,
    "The attempted far wall did not occupy its cell: " + JSON.stringify(farWall));
  await page.keyboard.press("Escape");
  const rock = at(22, 91);
  assert.equal((await hover(page, rock)).hoverTerrain, "rock");
  const invalidTower = await chooseAndApply(page, "tower", rock, 0);
  assert.ok(!invalidTower.hoverBuilding || invalidTower.hoverBuilding === "none");
  assert.match(invalidTower.feedback, /地形/);
  await page.keyboard.press("Escape");
}

async function buyInitialDefense(page, trace) {
  await checkInvalidPlacements(page);
  await buyTower(page, trace);
  return buyWall(page, trace);
}

async function buyTower(page, trace, soilHp = 5) {
  const tower = await chooseAndApply(page, "tower", frontTower, 5);
  assert.equal(tower.hoverBuilding, "tower");
  assert.equal(tower.hoverHp, soilHp, "Paying for a tower preserves the soil foundation");
  assert.equal(tower.hoverTowerHp, 12);
  assert.equal(tower.hoverTowerSupport, "soil");
  recordMoment(trace, "first paid tower", tower);
  return tower;
}

async function buyGroundTower(page, trace, position, label) {
  const ground = await hover(page, position);
  assert.equal(ground.hoverTerrain, "empty");
  assert.equal(ground.hoverHp, 0);
  const tower = await chooseAndApply(page, "tower", position, 5);
  assert.equal(tower.hoverBuilding, "tower");
  assert.equal(tower.hoverTerrain, "empty");
  assert.equal(tower.hoverHp, 0);
  assert.equal(tower.hoverTowerSupport, "ground");
  assert.equal(tower.hoverTowerHp, 12);
  recordMoment(trace, label, tower);
  return tower;
}

async function buyWall(page, trace) {
  await walk(page, at(22, 92));
  const overlap = await chooseAndApply(page, "wall", at(22, 92), 0);
  assert.ok(!overlap.hoverBuilding || overlap.hoverBuilding === "none");
  await page.keyboard.press("Escape");
  const wall = await chooseAndApply(page, "wall", frontWall, 5);
  assert.equal(wall.hoverBuilding, "wall");
  recordMoment(trace, "first paid wall", wall);
  return wall;
}

async function takeFrameSamples(page, startAt) {
  await page.evaluate((startAt) => {
    const samples = [];
    const visits = [];
    const nativeFrames = Function.prototype.toString.call(requestAnimationFrame).includes("[native code]");
    const watch = { samples, visits, nativeFrames, firstElapsed: undefined, lastElapsed: undefined, peak: 0 };
    window.r1BrowserTiming = watch;
    let previousTime;
    let previousEvents = "";
    const frame = (time) => {
      const phase = document.getElementById("r1-state")?.dataset.phase;
      const data = document.getElementById("r1-status")?.dataset;
      const elapsed = Number(data?.elapsedMs);
      if (elapsed >= startAt) {
        watch.firstElapsed ??= elapsed;
        watch.lastElapsed = elapsed;
        if (previousTime !== undefined) samples.push(time - previousTime);
        previousTime = time;
        watch.peak = Math.max(watch.peak, Number(data?.enemyCount) || 0);
        const eventFlags = [data?.spawned, data?.departed, data?.towerHits, data?.wallHits, data?.firstBreachAt].join("/");
        if (previousEvents !== eventFlags) visits.push({ elapsed, eventFlags });
        previousEvents = eventFlags;
      }
      if (phase === "playing") requestAnimationFrame(frame);
    };
    requestAnimationFrame(frame);
  }, startAt);
}

async function frameEvidence(page) {
  return page.evaluate(() => {
    const { samples, visits, firstElapsed, lastElapsed, peak, nativeFrames } = window.r1BrowserTiming;
    const sorted = [...samples].sort((a, b) => a - b);
    const quantile = (p) => sorted[Math.ceil(sorted.length * p) - 1];
    return { startMs: firstElapsed, endMs: lastElapsed, peak, nativeFrames, samples: sorted.length,
      p95: quantile(0.95), p99: quantile(0.99), maximum: sorted.at(-1), visits };
  });
}

async function waitForTerminal(page, outcome, timeout) {
  await page.waitForFunction(() => document.getElementById("r1-state")?.dataset.phase !== "playing", undefined, { timeout });
  const terminal = await snapshot(page);
  assert.equal(terminal.phase, outcome, JSON.stringify(terminal));
  return terminal;
}

async function attackUntilVictory(page, trace, minimumSpawns = 6) {
  const initial = await snapshot(page);
  const holdUntilX = center(at(23, 92)).x;
  const safeWestX = center(at(18, 92)).x;
  let movement;
  const setMovement = async (next) => {
    if (next === movement) return;
    if (movement) await page.keyboard.up(movement);
    movement = next;
    if (movement) await page.keyboard.down(movement);
  };
  await aimAt(page, { x: initial.playerX + 90, y: center(camp).y });
  await page.mouse.down();
  try {
    for (let steps = 0; steps < 360; steps += 1) {
      const state = await snapshot(page);
      if (state.phase !== "playing") break;
      const player = { x: state.playerX, y: state.playerY };
      const closest = state.visibleEnemies.reduce((previous, enemy) => {
        const distance = Math.hypot(enemy.x - player.x, enemy.y - player.y);
        return !previous || distance < previous.distance ? { ...enemy, distance } : previous;
      }, undefined);
      const campCenter = center(camp);
      const campDirection = { x: player.x + Math.min(campCenter.x - player.x, 105), y: campCenter.y };
      const target = closest && (closest.distance <= 126 || state.campHp <= 0) ? closest : campDirection;
      await aimAt(page, target);
      if (closest?.distance < 33 && state.playerX > safeWestX && closest.x > state.playerX) {
        await setMovement("A");
      } else if ((!closest || closest.distance > 95) && state.playerX < holdUntilX) {
        await setMovement("D");
      } else await setMovement(undefined);
      await page.waitForTimeout(105);
    }
  } finally {
    await setMovement(undefined);
    await page.mouse.up();
  }
  const result = await waitForTerminal(page, "won", 12_000);
  assert.ok(result.shotsFired > initial.shotsFired && result.campHp === 0 && result.enemyCount === 0 && result.health > 0);
  assert.ok(result.campDestroyedAt > initial.elapsedMs, "Pistol fire during the paid defense defeats the camp");
  assert.ok(result.firstEnemyHitAt >= initial.elapsedMs, "Player pistol hits a live enemy during the defense");
  assert.ok(result.spawned >= minimumSpawns && result.killed === result.spawned);
  assert.equal(result.kills, result.killed, "Every confirmed kill pays one gold exactly once");
  recordMoment(trace, "exhibition completed", result);
  return result;
}

async function victory(page, baseUrl, seed) {
  const trace = [];
  const initial = await openRound(page, baseUrl, seed);
  await fundFirstBuild(page, trace, true);
  for (const position of reserveOre) await digFive(page, position);
  await checkInvalidPlacements(page);
  await walk(page, at(20, 92));
  await digFive(page, expandedGround);
  await buyWall(page, trace);
  await walk(page, at(20, 92));
  await takeFrameSamples(page, 56_000);
  await untilField(page, "firstDepartureAt", 65_100, 75_000);
  const firstSquad = await snapshot(page);
  recordMoment(trace, "first natural squad", firstSquad);
  assert.equal(firstSquad.departed, 6);
  assert.ok(firstSquad.firstSpawnAt >= 60_850 && firstSquad.firstDepartureAt > firstSquad.firstSpawnAt);
  await buyGroundTower(page, trace, groundFront, "paid tower behind wall");
  await walk(page, shelter);
  await untilField(page, "towerHits", 1, 10_000);
  const fullWallShot = await snapshot(page);
  recordMoment(trace, "center shot hits through full-health wall", fullWallShot);
  assert.equal(fullWallShot.wallHp, 60);
  assert.equal(fullWallShot.wallHits, 0);
  assert.deepEqual(fullWallShot.latestTowerShot?.from, center(groundFront));
  assert.equal(fullWallShot.latestTowerShot?.hit, "enemy");
  assert.ok(fullWallShot.latestTowerShot?.to.x > (frontWall.col + 1) * TILE);
  await untilField(page, "wallHits", 1, 20_000);
  const firstWall = await snapshot(page);
  recordMoment(trace, "first actual wall contact", firstWall);
  assert.ok(firstWall.firstWallHitAt > firstWall.firstDepartureAt);
  await untilField(page, "peakWallAttackers", 2, 20_000);
  await untilField(page, "firstBreachAt", firstWall.firstWallHitAt, 45_000);
  const breach = await snapshot(page);
  recordMoment(trace, "wall breached", breach);
  assert.ok(breach.towerHits > 0 && breach.towerFirstHitAt < breach.firstWallHitAt,
    "An actual tower hit predates the first wall impact: " + JSON.stringify(breach));
  await untilField(page, "firstGroundTowerHitAt", breach.firstBreachAt, 12_000);
  const groundContact = await hover(page, groundFront);
  recordMoment(trace, "ground tower contacted after breach", groundContact);
  assert.ok(groundContact.firstGroundTowerHitAt > breach.firstBreachAt);
  assert.ok(groundContact.groundTowerDamage > 0);
  await untilField(page, "groundTowersDestroyed", 1, 24_000);
  const destroyed = await hover(page, groundFront);
  recordMoment(trace, "enemy destroys ground tower", destroyed);
  assert.equal(destroyed.lastGroundTowerDestroyedAt, destroyed.lastGroundTowerHitAt);
  assert.equal(destroyed.groundTowerDamage, 12);
  assert.equal(destroyed.refunds, 0);
  assert.equal(destroyed.hoverTerrain, "empty");
  assert.equal(destroyed.hoverBuilding, "");
  const attacker = destroyed.visibleEnemies.find(({ id }) => id === destroyed.lastGroundTowerHitEnemyId);
  assert.ok(attacker, "The enemy that destroyed the tower is still alive");
  await page.waitForFunction(({ id, x, y }) => {
    const bodies = JSON.parse(document.getElementById("r1-status")?.dataset.visibleEnemies ?? "[]");
    const body = bodies.find((enemy) => enemy.id === id);
    return !!body && Math.hypot(body.x - x, body.y - y) > 2 && body.stance !== "tower";
  }, { id: attacker.id, x: attacker.x, y: attacker.y }, { timeout: 3500 });
  const continued = await snapshot(page);
  const moved = continued.visibleEnemies.find(({ id }) => id === attacker.id);
  assert.equal(continued.kills, destroyed.kills, "Tower destruction cannot pay out as a kill");
  await buyGroundTower(page, trace, expandedGround, "paid tower in excavated clearing");
  await walk(page, at(20, 92));
  const terminal = await attackUntilVictory(page, trace);
  const frames = await frameEvidence(page);
  assert.ok(frames.nativeFrames && frames.samples > 250 && frames.endMs - frames.startMs > 10_000);
  assert.ok(frames.peak >= 2 && frames.visits.length > 8);
  await page.keyboard.press("R");
  await page.waitForFunction(() => document.getElementById("r1-state")?.dataset.phase === "playing");
  const restarted = await snapshot(page);
  assert.equal(restarted.gold, 0);
  assert.equal(restarted.shotsFired, 0);
  assert.equal(restarted.campHp, initial.campHp);
  assert.equal(restarted.enemyCount, 0);
  assert.equal(restarted.refunds, 0);
  assert.equal(restarted.groundTowersDestroyed, 0);
  assert.equal((await hover(page, oreCells[0])).hoverHp, 5);
  return { seed, initial, trace, terminal, restarted, nativeFrames: frames,
    defense: { fullWallShot, groundContact, destroyed, attacker, moved } };
}

async function defeat(page, baseUrl, seed) {
  const trace = [];
  const initial = await openRound(page, baseUrl, seed);
  await fundFirstBuild(page, trace);
  const built = await buyInitialDefense(page, trace);
  const terminal = await waitForTerminal(page, "lost", 115_000);
  assert.equal(terminal.health, 0);
  assert.equal(terminal.shotsFired, built.shotsFired);
  assert.equal(terminal.spending, 10);
  assert.equal(terminal.mining, 10);
  assert.ok(terminal.firstDepartureAt >= 60_000 && terminal.enemyCount > 0);
  assert.ok(terminal.firstBreachAt > terminal.firstWallHitAt);
  recordMoment(trace, "front line breached and player defeated", terminal);
  await page.waitForTimeout(350);
  const held = await snapshot(page);
  for (const field of ["elapsedMs", "gold", "spawned", "shotsFired", "enemyCount", "health"]) {
    assert.equal(held[field], terminal[field], "Terminal freezes " + field);
  }
  await page.locator("#new-round").click();
  await page.waitForURL((url) => url.searchParams.get("seed") !== String(seed));
  await untilField(page, "viewWidth", 1);
  const next = await snapshot(page);
  assert.equal(next.phase, "playing");
  assert.equal(next.gold, 0);
  assert.equal(next.enemyCount, 0);
  assert.equal(next.shotsFired, 0);
  return { seed, initial, trace, built, terminal, next };
}

async function rush(page, baseUrl, seed) {
  const trace = [];
  const initial = await openRound(page, baseUrl, seed);
  await walk(page, at(23, 92));
  const terminal = await attackUntilVictory(page, trace, 1);
  assert.equal(terminal.spending, 0);
  assert.equal(terminal.mining, 0);
  assert.equal(terminal.wallHits, 0);
  assert.ok(terminal.firstCampHitAt < terminal.firstDepartureAt && terminal.firstDepartureAt < 60_000);
  assert.ok(terminal.elapsedMs < 60_000, "A pistol rush can finish during the natural sleep window");
  return { seed, initial, trace, terminal };
}

async function opening(page, baseUrl, seed) {
  const trace = [];
  const bare = await openRound(page, baseUrl, seed, false);
  const initial = await openRound(page, baseUrl, seed);
  assert.equal(bare.fingerprint, initial.fingerprint);
  assert.equal(bare.health, initial.health);
  assert.equal(bare.bundle, initial.bundle);
  await fundFirstBuild(page, trace);
  for (const position of reserveOre) await digFive(page, position);
  await checkInvalidPlacements(page);
  const occupied = await chooseAndApply(page, "tower", spawn, 0);
  assert.equal(occupied.hoverBuilding, "");
  assert.match(occupied.feedback, /占用/);
  assert.equal(occupied.mode, "选择防御塔位置");

  const unseen = await applySelection(page, at(28, 92), 0);
  assert.equal(unseen.hoverVisible, "false");
  assert.match(unseen.feedback, /视野/);
  assert.equal(unseen.mode, "选择防御塔位置");

  const natural = await applySelection(page, groundFront, 5);
  assert.equal(natural.hoverBuilding, "tower");
  assert.equal(natural.hoverTerrain, "empty");
  assert.equal(natural.hoverHp, 0);
  assert.equal(natural.hoverTowerSupport, "ground");
  assert.equal(natural.hoverTowerHp, 12);
  recordMoment(trace, "paid distant natural ground tower after denied clicks", natural);
  const excavated = await buyGroundTower(page, trace, excavatedGround, "paid excavated ground tower");
  const passed = await walk(page, at(24, 92));
  assert.ok(passed.playerX > center(groundFront).x, "Player walks through the paid tower in the one-tile lane");
  await walk(page, at(23, 92));
  await shootOnce(page, center(frontTower));
  await shootOnce(page, center(frontTower));
  assert.equal((await hover(page, frontTower)).hoverHp, 3);
  await walk(page, spawn);
  const soil = await buyTower(page, trace, 3);
  assert.ok(soil.elapsedMs < 60_000 && soil.spending === 15);
  await walk(page, at(21, 92));
  const pending = await chooseAndApply(page, "salvage", groundFront, 0);
  assert.ok(pending.hoverTowerDismantlesAt > pending.elapsedMs);
  await untilField(page, "refunds", 2);
  const salvaged = await hover(page, groundFront);
  assert.equal(salvaged.hoverBuilding, "");
  assert.equal(salvaged.hoverTerrain, "empty");
  assert.equal(salvaged.hoverHp, 0);
  assert.equal(salvaged.refunds, 2);
  const secondAttempt = await chooseAndApply(page, "salvage", groundFront, 0);
  assert.equal(secondAttempt.refunds, 2);
  assert.equal(secondAttempt.hoverBuilding, "");
  await page.keyboard.press("Escape");
  await walk(page, at(23, 92));
  await chooseAndApply(page, "salvage", frontTower, 0);
  await untilField(page, "refunds", 4);
  const clearedSoil = await hover(page, frontTower);
  assert.equal(clearedSoil.hoverBuilding, "");
  assert.equal(clearedSoil.hoverTerrain, "dirt");
  assert.equal(clearedSoil.hoverHp, 3);
  await page.waitForTimeout(875);
  const unchanged = await snapshot(page);
  assert.equal(unchanged.refunds, 4);
  assert.equal(unchanged.mining, natural.mining);
  await walk(page, at(20, 92));
  const blockedWall = await chooseAndApply(page, "wall", excavatedGround, 0);
  assert.equal(blockedWall.hoverBuilding, "tower");
  assert.match(blockedWall.feedback, /占用/);
  assert.equal(blockedWall.mode, "选择围墙位置");
  const wall = await applySelection(page, at(21, 92), 5);
  assert.equal(wall.hoverBuilding, "wall");
  recordMoment(trace, "paid wall after an occupied tile", wall);
  const secondPending = await chooseAndApply(page, "salvage", excavatedGround, 0);
  assert.ok(secondPending.hoverTowerDismantlesAt > secondPending.elapsedMs);
  await page.keyboard.press("R");
  await untilField(page, "viewWidth", 1);
  const restarted = await snapshot(page);
  assert.equal(restarted.gold, 0);
  assert.equal(restarted.refunds, 0);
  assert.equal(restarted.spending, 0);
  assert.equal((await hover(page, excavatedGround)).hoverTerrain, "dirt");
  assert.equal((await hover(page, groundFront)).hoverBuilding, "");
  await page.waitForTimeout(400);
  assert.equal((await snapshot(page)).refunds, 0);
  return { seed, initial, trace, built: soil, natural, excavated, passed, pending, salvaged, clearedSoil, unchanged, restarted };
}

async function onPage(browser, run) {
  const page = await browser.newPage({ viewport });
  const errors = [];
  page.on("pageerror", (error) => errors.push(error.message));
  page.on("console", (message) => { if (message.type() === "error") errors.push(message.text()); });
  try {
    const evidence = await run(page);
    assert.deepEqual(errors, []);
    return evidence;
  } catch (error) {
    const current = await snapshot(page).catch(() => ({}));
    console.error("R1 last observed browser state", JSON.stringify(current), errors);
    throw error;
  } finally {
    await page.close();
  }
}

export async function runR1Browser({ scenario = "all", record = false } = {}) {
  const { url, close } = await openBrowserTestServer({ playtest: true, r1Playtest: true });
  let browser;
  try {
    browser = await chromium.launch({ channel: "msedge" });
    const tests = {
      opening: () => onPage(browser, (page) => opening(page, url, 38)),
      victory: () => onPage(browser, (page) => victory(page, url, 12)),
      defeat: () => onPage(browser, (page) => defeat(page, url, 515)),
      rush: () => onPage(browser, (page) => rush(page, url, 12)),
    };
    const results = {};
    for (const test of scenario === "all" ? ["opening", "victory", "defeat"] : [scenario]) {
      assert.ok(tests[test], "Unknown scenario " + test);
      results[test] = await tests[test]();
      const { seed, trace, terminal, built, nativeFrames } = results[test];
      console.log(JSON.stringify({ scenario: test, seed, trace, terminal: terminal ?? built,
        nativeFrames: nativeFrames && { ...nativeFrames, visits: nativeFrames.visits.length } }));
    }
    const mapSignatures = Object.values(results).map(({ initial }) => initial.fingerprint ?? initial.mapFingerprint);
    if (scenario === "all") {
      assert.ok(mapSignatures.every(Boolean), "The live maps publish read-only seeded layout fingerprints");
      assert.equal(new Set(mapSignatures).size, 3);
    }
    const evidence = { browser: browser.version(), viewport, normalClock: true, results };
    if (record) {
      const directory = join(scriptsRoot, "..", ".estd-private");
      await mkdir(directory, { recursive: true });
      await writeFile(join(directory, "r1-edge-" + scenario + ".json"), JSON.stringify(evidence, null, 2));
    }
    return evidence;
  } finally {
    try {
      await browser?.close();
    } finally {
      await close();
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const scenario = process.argv.find((argument) => argument.startsWith("--scenario="))?.split("=")[1];
  await runR1Browser({ record: process.argv.includes("--record"), scenario });
}
