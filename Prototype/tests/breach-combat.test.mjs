import assert from "node:assert/strict";
import test from "node:test";
import { DEFENSE_CONFIG, DefenseSimulation, enemyWorldPosition } from "../src/defense-simulation.ts";
import { ENEMY_RADIUS, boxDistance } from "../src/enemy-contact.ts";
import { ExpeditionEconomy } from "../src/expedition-economy.ts";
import { ExpeditionRound } from "../src/expedition-round.ts";
import { TILE_SIZE, cellCenter } from "../src/player.ts";
import { TerrainMap } from "../src/terrain.ts";

const cell = (col, row = 8) => ({ col, row });
const entry = cell(2);
const gate = cell(8);
const target = cell(23);
const oneEnemy = { count: 1, enemyHp: 7, wallDamage: 3, contactDamage: 2 };
const armorPlan = ({ hp = 14, slots = [0], intervalMs = 100 } = {}) => ({ intervalMs, armor: { hp, slots } });

function lane({ breachMode = "charge", oldWall = false, bypass = false, narrow = false } = {}) {
  const layout = Array.from({ length: 32 }, () => Array(28).fill("#"));
  for (let col = entry.col; col <= target.col; col += 1) layout[entry.row][col] = ".";
  layout[entry.row][entry.col] = "S";
  layout[target.row][target.col] = "G";
  if (!narrow) {
    for (const site of [cell(6, 7), cell(7, 7), cell(6, 9), cell(7, 9), cell(8, 7), cell(8, 6), cell(8, 5)]) {
      layout[site.row][site.col] = ".";
    }
  }
  if (bypass) {
    layout[7][8] = "+";
    layout[7][9] = ".";
  }

  const map = new TerrainMap(layout.map((row) => row.join("")), { buildingBalance: "w25", autoMerge: false });
  if (oldWall) assert.ok(map.placeBuilding("wall", cell(8, 7)));
  const wall = map.placeBuilding("wall", gate);
  assert.ok(wall);
  const economy = new ExpeditionEconomy(map, 12, undefined, "challenge");
  const reports = [];
  const simulation = new DefenseSimulation(map, entry, target, (event, metadata) => {
    const cohort = metadata.waveId ?? (metadata.evacuationBatch === undefined ? undefined : -metadata.evacuationBatch);
    const credit = economy.handleEvent(event, cohort);
    reports.push({ event, metadata, credit });
  }, true, { breachMode, towerTargeting: true, towerWallSynergy: true });

  const reportsFor = (type, enemyId) => reports.filter(({ event }) =>
    event.type === type && (enemyId === undefined || event.enemyId === enemyId));
  const advanceTo = (timeMs, player) => {
    while (simulation.elapsedMs < timeMs) simulation.step(Math.min(25, timeMs - simulation.elapsedMs), player);
  };
  const until = (predicate, player) => {
    const untilMs = simulation.elapsedMs + 16_000;
    while (!predicate() && simulation.elapsedMs < untilMs) simulation.step(25, player);
    assert.ok(predicate(), "Expected state was not reached in the fixed-step corridor");
  };
  const wave = (order = oneEnemy, deployment = armorPlan()) => {
    assert.equal(simulation.requestWave(1, order, deployment), order.count);
  };
  const charging = () => [...simulation.enemies].find((enemy) => enemy.breach);
  const start = () => {
    wave();
    until(charging);
    return charging();
  };
  return { map, wall, economy, simulation, reportsFor, advanceTo, until, wave, charging, start };
}

test("wall contact starts one 900 ms charge outside the wall even after the wave phase ends", () => {
  const s = lane();
  s.wave();
  s.advanceTo(DEFENSE_CONFIG.travelMs * (gate.col - entry.col - 1));
  assert.equal(s.reportsFor("wallChargeStarted").length, 0, "adjacent cell center is not wall contact");
  assert.equal(s.map.getBuilding(gate).hp, 25);
  s.until(s.charging);
  const enemy = s.charging();
  const { startedAtMs, endsAtMs, estimatedDamage, maxDamage } = enemy.breach;
  assert.equal(endsAtMs - startedAtMs, 900);
  assert.deepEqual([estimatedDamage, maxDamage], [6, 6]);
  assert.equal(enemy.wallDamage, 3);
  assert.ok(Math.abs(boxDistance(enemyWorldPosition(enemy), cellCenter(gate), TILE_SIZE / 2) - ENEMY_RADIUS) < 1e-7);
  const firstPosition = enemyWorldPosition(enemy);
  s.simulation.finishAttackPhase(1, "time-limit");
  s.advanceTo(endsAtMs - 1);
  assert.deepEqual(enemyWorldPosition(enemy), firstPosition);
  assert.equal(s.simulation.getWaveMetrics(1).active, 1);
  assert.equal(s.reportsFor("wallImpact").length, 0);
  s.advanceTo(endsAtMs + 25);
  const [hit] = s.reportsFor("wallImpact");
  assert.ok(hit);
  assert.equal(hit.metadata.timeMs, endsAtMs);
  assert.equal(hit.event.damage, 6);
  assert.equal(s.map.getBuilding(gate).hp, 19);
  assert.equal(s.reportsFor("wallChargeStarted").length, 1);
  assert.equal(s.simulation.getWaveMetrics(1).active, 0);
  assert.equal(s.economy.totals.killIncome, 0);
});

test("a real tower wounds the charger, drops its estimate, and leaves its deadline intact", () => {
  const s = lane();
  const enemy = s.start();
  const deadline = enemy.breach.endsAtMs;
  const tower = s.map.placeBuilding("tower", cell(7, 7));
  assert.ok(tower);
  s.advanceTo(deadline - 1);
  assert.ok(enemy.hp > 0 && enemy.hp < 14, "damage must come from real tower strikes");
  assert.ok(s.reportsFor("towerShot", enemy.id).length > 0);
  assert.equal(enemy.breach.endsAtMs, deadline);
  assert.equal(s.reportsFor("wallChargeStarted").length, 1);
  const expected = Math.ceil(6 * enemy.hp / 14);
  assert.equal(enemy.breach.estimatedDamage, expected);
  assert.ok(s.reportsFor("wallChargeChanged", enemy.id).length > 0);
  s.advanceTo(deadline + 25);
  assert.equal(s.reportsFor("wallImpact", enemy.id)[0].event.damage, expected);
  assert.equal(s.map.getBuilding(gate).hp, 25 - expected);
  assert.equal(s.simulation.getWaveMetrics(1).wallDamageWeakening, 6 - expected);
  const { breach } = s.reportsFor("wallImpact", enemy.id)[0].event;
  assert.equal(breach.contactHp, 14);
  assert.equal(breach.resolutionHp, enemy.hp);
  assert.equal(breach.nominalDamage, expected);
});

test("real tower kills disarm the pending impact and reward only once", () => {
  const s = lane();
  const enemy = s.start();
  const deadline = enemy.breach.endsAtMs;
  for (const site of [cell(6, 7), cell(7, 7), cell(6, 9), cell(7, 9)]) {
    assert.ok(s.map.placeBuilding("tower", site));
  }
  s.advanceTo(deadline + 1_000);
  assert.equal(s.reportsFor("towerKill", enemy.id).length, 1);
  assert.equal(s.reportsFor("wallImpact", enemy.id).length, 0);
  assert.equal(s.map.getBuilding(gate).hp, 25);
  assert.equal(s.economy.totals.killIncome, 2);
  assert.equal(s.simulation.getWaveMetrics(1).enemyKinds.armored.towerKills, 1);
  assert.equal(s.simulation.getWaveMetrics(1).wallDamageWeakening, 0);
  assert.equal(s.simulation.spawnCounts.removed, 1);
});

test("ordinary enemies and the two comparison rules retain immediate resolution", () => {
  for (const [mode, deployment, expected] of [
    ["legacy", armorPlan(), 3], ["threat", armorPlan(), 6], ["charge", { intervalMs: 100 }, 3],
  ]) {
    const s = lane({ breachMode: mode });
    s.wave(oneEnemy, deployment);
    s.until(() => s.reportsFor("wallImpact").length === 1);
    assert.equal(s.reportsFor("wallChargeStarted").length, 0, mode);
    assert.equal(s.reportsFor("wallImpact")[0].event.damage, expected, mode);
  }
});

test("a wall upgrade retaining its identity keeps the live charge deadline", () => {
  const s = lane();
  for (const row of [7, 6, 5]) assert.ok(s.map.placeBuilding("wall", cell(8, row)));
  const enemy = s.start();
  const deadline = enemy.breach.endsAtMs;
  const upgrade = s.map.executeBuildingSynthesis(s.map.previewReadySynthesis(gate), cell(9));
  assert.ok(upgrade.success);
  assert.equal(upgrade.building.id, s.wall.id);
  s.advanceTo(deadline - 1);
  assert.equal(enemy.breach.endsAtMs, deadline);
  assert.equal(s.reportsFor("wallChargeCancelled").length, 0);
  s.advanceTo(deadline + 25);
  assert.equal(s.reportsFor("wallImpact")[0].event.wallId, s.wall.id);
  assert.equal(s.map.getBuilding(gate).hp, upgrade.building.hp - 6);
});

test("a consumed wall aborts contact and the enemy advances through the opened path", () => {
  const s = lane({ oldWall: true });
  for (const row of [6, 5]) assert.ok(s.map.placeBuilding("wall", cell(8, row)));
  const enemy = s.start();
  const deadline = enemy.breach.endsAtMs;
  const upgrade = s.map.executeBuildingSynthesis(s.map.previewReadySynthesis(gate), cell(9));
  assert.ok(upgrade.success);
  assert.notEqual(upgrade.building.id, s.wall.id);
  assert.equal(s.map.getBuilding(gate), undefined);
  s.advanceTo(deadline + 200);
  assert.equal(s.reportsFor("wallChargeCancelled", enemy.id).length, 1);
  assert.equal(s.reportsFor("wallImpact", enemy.id).length, 0);
  assert.ok([...s.simulation.enemies].some((unit) => unit.id === enemy.id && unit.cell.col > gate.col));
  assert.equal(s.economy.totals.killIncome, 0);
});

test("a replacement on the same cell starts a fresh timer and caps actual damage at remaining HP", () => {
  const s = lane();
  const enemy = s.start();
  const original = { ...enemy.breach };
  s.advanceTo(s.simulation.elapsedMs + 100);
  assert.ok(s.map.impactWall(gate, s.wall.id, 25).destroyed);
  const replacement = s.map.placeBuilding("wall", gate);
  assert.notEqual(replacement.id, s.wall.id);
  assert.equal(s.map.impactWall(gate, replacement.id, 23).hp, 2);
  s.until(() => enemy.breach?.wallId === replacement.id);
  const next = { ...enemy.breach };
  assert.ok(next.startedAtMs > original.startedAtMs);
  assert.equal(next.endsAtMs - next.startedAtMs, 900);
  assert.equal(s.reportsFor("wallChargeCancelled", enemy.id).length, 1);
  s.advanceTo(original.endsAtMs + 25);
  assert.equal(s.reportsFor("wallImpact", enemy.id).length, 0);
  s.advanceTo(next.endsAtMs + 25);
  const [hit] = s.reportsFor("wallImpact", enemy.id);
  assert.equal(hit.event.wallId, replacement.id);
  assert.equal(hit.event.damage, 2);
  assert.equal(hit.event.destroyed, true);
  assert.equal(hit.event.breach.nominalDamage, 6);
  assert.equal(s.simulation.getWaveMetrics(1).wallDamageWeakening, 0, "The durability cap is not armor weakening");
});

test("opening a bypass cannot interrupt a valid ongoing contact", () => {
  const s = lane({ bypass: true });
  const enemy = s.start();
  const deadline = enemy.breach.endsAtMs;
  assert.ok(s.map.applyDigDamage(cell(7, 7), cell(8, 7), 100, 2).cleared);
  s.advanceTo(deadline - 1);
  assert.equal(enemy.breach.endsAtMs, deadline);
  assert.equal(s.reportsFor("wallChargeCancelled", enemy.id).length, 0);
  s.advanceTo(deadline + 25);
  assert.equal(s.reportsFor("wallImpact", enemy.id).length, 1);
});

test("same-side player contact during the last charge step prevents a second resolution", () => {
  const s = lane();
  const enemy = s.start();
  const deadline = enemy.breach.endsAtMs;
  s.advanceTo(deadline - 1);
  s.advanceTo(deadline + 100, { cell: enemy.cell, position: enemyWorldPosition(enemy) });
  assert.equal(s.reportsFor("playerHit", enemy.id).length, 1);
  assert.equal(s.reportsFor("playerHit", enemy.id)[0].event.damage, 2);
  assert.equal(s.reportsFor("wallImpact", enemy.id).length, 0);
  assert.equal(s.reportsFor("towerKill", enemy.id).length, 0);
  assert.equal(s.simulation.spawnCounts.removed, 1);
});

test("followers wait behind the real charger in a one-tile lane and resume after it resolves", () => {
  const s = lane({ narrow: true });
  s.wave({ ...oneEnemy, count: 4 });
  s.until(s.charging);
  const charger = s.charging();
  const deadline = charger.breach.endsAtMs;
  s.advanceTo(deadline - 1);
  const followers = [...s.simulation.enemies].filter(({ id }) => id !== charger.id);
  assert.ok(followers.length >= 2);
  const chargerPoint = enemyWorldPosition(charger);
  for (const follower of followers) {
    const { x, y } = enemyWorldPosition(follower);
    assert.equal(y, chargerPoint.y);
    assert.ok(chargerPoint.x - x >= 2 * ENEMY_RADIUS - 1e-7, "A follower cannot pass through or overlap the charger");
  }
  assert.equal(s.reportsFor("wallImpact").length, 0);
  s.until(() => s.reportsFor("wallImpact").length === 4);
  assert.equal(s.reportsFor("wallImpact")[0].event.enemyId, charger.id);
  assert.equal(s.simulation.spawnCounts.removed, 4);
});

test("reset clears a live charge before the next round without a delayed impact", () => {
  const s = lane();
  const deadline = s.start().breach.endsAtMs;
  s.simulation.reset();
  s.advanceTo(deadline + 1_000);
  assert.equal([...s.simulation.enemies].length, 0);
  assert.equal(s.reportsFor("wallImpact").length, 0);
  assert.equal(s.map.getBuilding(gate).hp, 25);
});

test("evacuation stays active when only the final charged enemy remains, then resolves all 32", () => {
  const s = lane();
  for (const col of [10, 12, 14, 16, 18, 20]) assert.ok(s.map.placeBuilding("wall", cell(col)));
  const round = new ExpeditionRound(false, "challenge", true);
  let foundSoloCharge = false;
  const enqueue = ({ batch, order }) => assert.equal(s.simulation.requestEvacuationBatch(batch, order,
    armorPlan({ slots: [order.count - 1] })), order.count);
  enqueue(round.activateEvacuation(2, target.row));
  for (let i = 0; i < 1_200 && round.phase === "evacuating"; i += 1) {
    s.simulation.step(25);
    const next = round.updateEvacuation(25, s.simulation.evacuationBatches);
    if (next) enqueue(next);
    const last = s.simulation.evacuationBatches[1];
    if (last?.spawned === 20 && last.active === 1 && s.charging()) {
      foundSoloCharge = true;
      assert.equal(round.phase, "evacuating");
      assert.equal(last.resolved, 19);
    }
  }
  assert.ok(foundSoloCharge);
  assert.equal(round.phase, "won");
  assert.deepEqual(s.simulation.evacuationBatches.map(({ spawned, resolved, active }) => [spawned, resolved, active]),
    [[12, 12, 0], [20, 20, 0]]);
  assert.equal(round.evacuation.hp, 6);
});
