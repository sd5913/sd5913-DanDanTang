import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import { PLAYTEST_TOWER_TUNING } from "../src/building-balance.ts";
import { DefenseSimulation, enemyWorldPosition } from "../src/defense-simulation.ts";
import { ExpeditionEconomy } from "../src/expedition-economy.ts";
import { ExpeditionRound } from "../src/expedition-round.ts";
import { MIDGAME_EXPERIMENTS, evacuationDeployment } from "../src/midgame-experiments.ts";
import { TILE_SIZE, cellCenter } from "../src/player.ts";
import { TerrainMap } from "../src/terrain.ts";

const stepMs = 25;
const maxMs = 35_000;
const seed = 12;
const armorModes = ["legacy", "threat", "charge"];
const layouts = ["straight", "corner"];
const lineups = ["reserve", "four-single", "piercing", "burst"];
const cell = (col, row = 12) => ({ col, row });
const walls = [cell(12), cell(17)];
const goal = cell(23);
const builder = cell(13, 11);
const straight = [cell(13), cell(14), cell(15), cell(16)];
const corner = [cell(13), cell(14), cell(14, 11), cell(15, 11)];
const firstTower = straight[0];

function fixture(layoutKind, lineup) {
  const entry = layoutKind === "straight" ? cell(2) : cell(10, 3);
  const layout = Array.from({ length: 32 }, () => Array(28).fill("#"));
  for (let col = entry.col; col <= goal.col; col += 1) layout[goal.row][col] = ".";
  for (let row = entry.row; row <= goal.row; row += 1) layout[row][entry.col] = ".";
  for (const site of [builder, ...straight, ...corner]) layout[site.row][site.col] = ".";
  layout[entry.row][entry.col] = "S";
  layout[goal.row][goal.col] = "G";
  const map = new TerrainMap(layout.map((row) => row.join("")), {
    buildingBalance: "w25", autoMerge: false, towerEvolution: true,
  });
  const startingWalls = walls.map((site) => {
    const wall = map.placeBuilding("wall", site);
    assert.ok(wall);
    assert.equal(wall.hp, 25);
    return { id: wall.id, hp: wall.hp, site };
  });
  const footprint = lineup === "reserve" ? [] : lineup === "piercing" ? straight : corner;
  for (const site of footprint) assert.ok(map.placeBuilding("tower", site));
  let released = [];
  if (lineup === "piercing" || lineup === "burst") {
    const result = map.executeBuildingSynthesis(map.previewReadySynthesis(firstTower), builder);
    assert.ok(result.success);
    assert.equal(result.building.evolution.kind, lineup);
    released = result.released;
  }

  // All three armor rules use identical terrain, structures, and enemy input for this layout and lineup.
  return { entry, map, startingWalls, footprint, released };
}

function arrivalRate(times) {
  if (times.length < 2 || times[0] === times.at(-1)) return null;
  return (times.length - 1) * 1_000 / (times.at(-1) - times[0]);
}

function simulate(layoutKind, lineup, breachMode, { raw }) {
  const { entry, map, startingWalls, footprint, released } = fixture(layoutKind, lineup);
  const round = new ExpeditionRound(false, "challenge", true);
  const economy = new ExpeditionEconomy(map, seed, undefined, "challenge", MIDGAME_EXPERIMENTS.combined.economy);
  const events = [];
  const starts = new Map();
  const settlements = new Map();
  const arrivals = new Map();
  let peakActive = 0;
  let peakCharging = 0;
  let peakWaitingApproach = 0;
  let lastPosition = new Map();
  const gateLine = cellCenter(cell(10)).x;
  const gateRow = cellCenter(walls[0]).y;

  const simulation = new DefenseSimulation(map, entry, goal, (event, metadata) => {
    const { timeMs, enemyKind, evacuationBatch } = metadata;
    const credit = economy.handleEvent(event, -evacuationBatch);
    if (event.type === "wallChargeStarted") {
      const enemy = [...simulation.enemies].find(({ id }) => id === event.enemyId);
      starts.set(event.enemyId, { hp: enemy?.hp, wallId: event.wallId, atMs: timeMs });
    }
    if (["wallImpact", "evacuationHit", "buildingHit", "towerKill", "towerEffect", "wallChargeStarted",
      "wallChargeChanged", "wallChargeCancelled"].includes(event.type)) {
      events.push({ ...event, timeMs, enemyKind, evacuationBatch, credit });
    }
    if (event.type === "evacuationHit") {
      const applied = round.hitEvacuation(event.damage);
      simulation.recordEvacuationDamage(evacuationBatch, applied);
    }
    if (["wallImpact", "towerKill", "evacuationHit"].includes(event.type)) {
      assert.ok(!settlements.has(event.enemyId), "One enemy must not resolve twice");
      settlements.set(event.enemyId, event.type);
    }
  }, true, { breachMode, towerTargeting: true, towerWallSynergy: true, towerTuning: PLAYTEST_TOWER_TUNING });
  const spawnTimes = new Map();
  const queue = ({ batch, order }) => {
    const deployment = evacuationDeployment("combined", batch, { seed, stage: 2, count: order.count });
    assert.equal(simulation.requestEvacuationBatch(batch, order, deployment), order.count);
  };

  queue(round.activateEvacuation(2, goal.row));
  while (simulation.elapsedMs < maxMs && round.phase === "evacuating") {
    simulation.step(stepMs);
    const currentPosition = new Map();
    let charging = 0;
    let waitingApproach = 0;
    for (const enemy of simulation.enemies) {
      spawnTimes.set(enemy.id, enemy.spawnedAtMs);
      const point = enemyWorldPosition(enemy);
      currentPosition.set(enemy.id, point);
      const previous = lastPosition.get(enemy.id);
      if (enemy.breach) charging += 1;
      if (point.x < cellCenter(walls[0]).x && Math.abs(point.y - gateRow) < TILE_SIZE / 2 && point.x >= gateLine) {
        if (!arrivals.has(enemy.id)) arrivals.set(enemy.id, simulation.elapsedMs);
        if (!enemy.breach && previous && previous.x === point.x && previous.y === point.y) waitingApproach += 1;
      }
    }
    lastPosition = currentPosition;
    peakActive = Math.max(peakActive, currentPosition.size);
    peakCharging = Math.max(peakCharging, charging);
    peakWaitingApproach = Math.max(peakWaitingApproach, waitingApproach);
    const next = round.updateEvacuation(stepMs, simulation.evacuationBatches);
    if (next) queue(next);
  }

  const terminal = round.phase;
  if (terminal === "lost") simulation.clearBattle();
  const impacts = events.filter(({ type }) => type === "wallImpact");
  const kills = events.filter(({ type }) => type === "towerKill");
  const first = impacts[0];
  const firstDestroyed = impacts.find(({ destroyed }) => destroyed);
  const total = (values, key) => values.reduce((sum, item) => sum + item[key], 0);
  const summary = {
    layout: layoutKind, lineup, breachMode, terminal, elapsedMs: simulation.elapsedMs,
    matchedInput: { seed, wallHp: 50, availableTowerCards: 4, placedTowerCards: footprint.length, goal, footprint, released },
    deviceHp: round.evacuation.hp, firstWallImpactMs: first?.timeMs ?? null,
    firstWallDestroyedMs: firstDestroyed?.timeMs ?? null, actualWallDamage: total(impacts, "damage"),
    nominalWeakening: impacts.reduce((sum, { breach }) => sum + (breach ? breach.maxDamage - breach.nominalDamage : 0), 0),
    impacts: impacts.length, armoredImpacts: impacts.filter(({ enemyKind }) => enemyKind === "armored").length,
    towerKills: kills.length, chargeKills: kills.filter(({ enemyId }) => starts.has(enemyId)).length,
    charges: events.filter(({ type }) => type === "wallChargeStarted").length,
    cancellations: events.filter(({ type }) => type === "wallChargeCancelled").length,
    burstAttacks: events.filter(({ type, effect }) => type === "towerEffect" && effect.kind === "burst").length,
    killIncome: economy.totals.killIncome,
    peakActive, peakCharging, peakWaitingApproach,
    observedApproachArrivals: arrivals.size, approachPerSecond: arrivalRate([...arrivals.values()].sort((a, b) => a - b)),
    sampledSpawns: spawnTimes.size, releasePerSecond: arrivalRate([...spawnTimes.values()].sort((a, b) => a - b)),
    searchCount: simulation.searchCount, batches: simulation.evacuationBatches, startingWalls,
  };
  if (raw) return { ...summary, events };
  return summary;
}

export function runBreachCombatMatrix({ raw = false } = {}) {
  const runs = layouts.flatMap((layout) => lineups.flatMap((lineup) =>
    armorModes.map((mode) => simulate(layout, lineup, mode, { raw }))));
  assert.equal(runs.length, 24);
  return { fixture: "Prepared defensive positions; not paid playthroughs or human gameplay",
    stepMs, maxMs, notes: "Stop at real loss. The approach rate uses sampled positions, and the queue peak counts stationary enemies on the observed part of the approach. The reserve lineup holds all four cards.",
    runs };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  console.log(JSON.stringify(runBreachCombatMatrix({ raw: process.argv.includes("--raw") })));
}
