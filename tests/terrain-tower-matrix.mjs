import assert from "node:assert/strict";
import { pathToFileURL } from "node:url";
import { placementFailure } from "../src/build-placement.ts";
import { PLAYTEST_TOWER_TUNING } from "../src/building-balance.ts";
import { DefenseSimulation, enemyWorldPosition } from "../src/defense-simulation.ts";
import { ExpeditionEconomy } from "../src/expedition-economy.ts";
import { ExpeditionRound } from "../src/expedition-round.ts";
import { MIDGAME_EXPERIMENTS, evacuationDeployment } from "../src/midgame-experiments.ts";
import { MINING_CONFIG } from "../src/mining-config.ts";
import { MiningSession } from "../src/mining.ts";
import { Player, TILE_SIZE, cellCenter } from "../src/player.ts";
import { TerrainMap } from "../src/terrain.ts";

const seed = 12;
const stepMs = 25;
const maxCombatMs = 35_000;
const cell = (col, row = 12) => ({ col, row });
const key = ({ col, row }) => `${col},${row}`;
const distance = (a, b) => Math.abs(a.col - b.col) + Math.abs(a.row - b.row);
const adjacent = (a, b) => Math.max(Math.abs(a.col - b.col), Math.abs(a.row - b.row)) === 1;
const builder = cell(14, 15);
const goal = cell(24);
const wallSites = [cell(14), cell(21)];
const layouts = ["straight", "corner"];
const lineups = ["four-single", "piercing", "burst"];
const footprints = {
  empty: {
    "four-single": [cell(15), cell(16), cell(17, 13), cell(18, 13)],
    piercing: [cell(15), cell(16), cell(17), cell(18)],
    burst: [cell(15), cell(16), cell(16, 13), cell(17, 13)],
  },
  soil: {
    "four-single": [cell(15, 13), cell(16, 13), cell(18, 13), cell(19, 13)],
    piercing: [cell(15, 13), cell(16, 13), cell(17, 13), cell(18, 13)],
    burst: [cell(15, 13), cell(16, 13), cell(17, 13), cell(16, 14)],
  },
};

function field(layoutKind, towerPlacement) {
  const entry = layoutKind === "straight" ? cell(2) : cell(9, 4);
  const grid = Array.from({ length: 32 }, () => Array(28).fill("#"));
  for (let col = entry.col; col <= goal.col; col += 1) grid[goal.row][col] = ".";
  for (let row = entry.row; row <= goal.row; row += 1) grid[row][entry.col] = ".";
  for (let col = 14; col <= 21; col += 1) {
    grid[13][col] = "+";
    grid[14][col] = col === 16 ? "+" : ".";
    grid[15][col] = ".";
  }
  grid[builder.row][builder.col] = "S";
  grid[goal.row][goal.col] = "G";
  const map = new TerrainMap(grid.map((row) => row.join("")), {
    towerPlacement, buildingBalance: "w25", towerEvolution: true, autoMerge: false,
  });
  for (const site of wallSites) assert.equal(map.placeBuilding("wall", site).hp, 25);
  return { entry, map };
}

function routeTo(map, origin, accepts, mayDig) {
  const queue = [{ position: origin, cost: 0, path: [] }];
  const visited = new Set();
  while (queue.length > 0) {
    queue.sort((a, b) => a.cost - b.cost);
    const { position, cost, path } = queue.shift();
    const id = key(position);
    if (visited.has(id)) continue;
    visited.add(id);
    if (accepts(position)) return path;
    for (const step of [cell(position.col, position.row - 1), cell(position.col + 1, position.row),
      cell(position.col, position.row + 1), cell(position.col - 1, position.row)]) {
      const state = map.getCell(step);
      if (visited.has(key(step)) || !state || state.buildingId) continue;
      const walkable = map.isWalkable(step);
      if (!walkable && !(mayDig(step) && state.terrain === "dirt" && state.terrainLevel === 1)) continue;
      queue.push({ position: step, cost: cost + 200 + (walkable ? 0 : state.hp * MINING_CONFIG.attackIntervalMs),
        path: [...path, step] });
    }
  }
  assert.fail("No legal builder path to the intended tower site");
}

function prepareDefense(map, economy, lineup) {
  const sites = footprints[map.towerPlacement][lineup];
  const foundationIds = new Set(sites.map(key));
  const player = new Player(map.spawn);
  const mining = new MiningSession(map);
  const mined = [];
  const walked = [];
  let elapsedMs = 0;
  let availableTowerCards = 4;
  let illegalPlacements = 0;

  const credit = (strike) => {
    if (strike?.result.effective) economy.creditMiningDamage(strike.result.damage);
  };
  const clear = (target) => {
    assert.equal(distance(player.cell, target), 1);
    assert.equal(map.getCell(target).terrain, "dirt");
    credit(mining.begin(player.cell, target, elapsedMs));
    for (let tick = 0; tick < 10 && !map.isWalkable(target); tick += 1) {
      elapsedMs += MINING_CONFIG.attackIntervalMs;
      credit(mining.update(player.cell, elapsedMs));
    }
    assert.ok(map.isWalkable(target), "All excavations must be achieved by legal tool strikes");
    mining.stop();
    mined.push(target);
  };
  const move = (target) => {
    assert.equal(distance(player.cell, target), 1);
    if (!map.isWalkable(target)) clear(target);
    const from = player.cell;
    for (let elapsed = 0; elapsed < 200; elapsed += stepMs) {
      player.move(target.col - from.col, target.row - from.row, stepMs, map);
      elapsedMs += stepMs;
    }
    assert.deepEqual(player.cell, target);
    assert.deepEqual(player.position, cellCenter(target), "Movement must reach the center using the real collider");
    walked.push(target);
  };
  const mayDig = (position) => map.towerPlacement === "empty" || !foundationIds.has(key(position));
  for (const site of sites) {
    const needsMine = map.towerPlacement === "empty" && map.getCell(site).terrain === "dirt";
    const route = routeTo(map, player.cell, (position) => needsMine ? distance(position, site) === 1 : adjacent(position, site),
      (position) => mayDig(position) && key(position) !== key(site));
    for (const next of route) move(next);
    if (needsMine) clear(site);
    const failure = placementFailure(map, site, {
      playerPosition: player.position, roundEnded: false, visible: true, reserved: false,
      enemyOccupies: () => false, cardCount: availableTowerCards,
    }, "tower");
    if (failure !== undefined) illegalPlacements += 1;
    assert.equal(failure, undefined);
    assert.ok(map.placeBuilding("tower", site));
    availableTowerCards -= 1;
  }
  assert.equal(availableTowerCards, 0);
  let released = [];
  if (lineup !== "four-single") {
    const upgrade = map.previewReadySynthesis(sites[0]);
    assert.ok(upgrade);
    const result = map.executeBuildingSynthesis(upgrade, player.cell);
    assert.ok(result.success);
    assert.equal(result.building.evolution.kind, lineup);
    released = result.released;
  }
  return {
    cardBudget: 4, placedTowerCards: 4, sites, released,
    releasedWalkable: released.filter((position) => map.isWalkable(position)).length,
    additionalDigs: mined.length, mined, walkTiles: walked.length, walked,
    elapsedMs, illegalPlacements, recoveredTowerCards: economy.totals.towerCardsRecovered ?? 0,
    miningIncome: economy.totals.miningIncome ?? 0,
  };
}

function eventsPerSecond(times) {
  if (times.length < 2) return null;
  const duration = Math.max(...times) - Math.min(...times);
  return duration === 0 ? null : (times.length - 1) * 1_000 / duration;
}

function measureDefense(layoutKind, lineup, towerPlacement) {
  const { entry, map } = field(layoutKind, towerPlacement);
  const economy = new ExpeditionEconomy(map, seed, undefined, "challenge", MIDGAME_EXPERIMENTS.combined.economy);
  const deployment = prepareDefense(map, economy, lineup);
  const round = new ExpeditionRound(false, "challenge", true);
  const arrivals = new Map();
  const spawnTimes = new Map();
  const resolutions = new Set();
  const shots = new Map();
  const shotKinds = { standard: 0, piercing: 0, piercingFallback: 0, burst: 0 };
  const impacts = [];
  let peakActive = 0;
  let towerKills = 0;
  let structuresHit = 0;
  const simulation = new DefenseSimulation(map, entry, goal, (event, metadata) => {
    const { timeMs, evacuationBatch } = metadata;
    if (event.type === "towerShot") {
      const group = `${event.towerId}:${timeMs}`;
      shots.set(group, (shots.get(group) ?? 0) + 1);
      if (metadata.towerHit?.kind === "standard") shotKinds.standard += 1;
    }
    if (event.type === "towerEffect") shotKinds[event.effect.kind] += 1;
    if (event.type === "wallImpact") impacts.push({ ...event, timeMs });
    if (event.type === "buildingHit") structuresHit += 1;
    if (event.type === "towerKill") {
      towerKills += 1;
      economy.handleEvent(event, -evacuationBatch);
    }
    if (event.type === "wallImpact" || event.type === "towerKill" || event.type === "evacuationHit") {
      assert.ok(!resolutions.has(event.enemyId));
      resolutions.add(event.enemyId);
    }
    if (event.type === "evacuationHit") {
      const applied = round.hitEvacuation(event.damage);
      simulation.recordEvacuationDamage(evacuationBatch, applied);
    }
  }, true, { breachMode: "charge", towerTargeting: true, towerWallSynergy: true, towerTuning: PLAYTEST_TOWER_TUNING });
  const queue = ({ batch, order }) => {
    const pattern = evacuationDeployment("combined", batch, { seed, stage: 2, count: order.count });
    assert.equal(simulation.requestEvacuationBatch(batch, order, pattern), order.count);
  };
  queue(round.activateEvacuation(2, goal.row));
  const observationLine = cellCenter(cell(12)).x;
  while (simulation.elapsedMs < maxCombatMs && round.phase === "evacuating") {
    simulation.step(stepMs);
    for (const enemy of simulation.enemies) {
      spawnTimes.set(enemy.id, enemy.spawnedAtMs);
      const point = enemyWorldPosition(enemy);
      if (point.x >= observationLine && Math.floor(point.y / TILE_SIZE) === goal.row && !arrivals.has(enemy.id)) {
        arrivals.set(enemy.id, simulation.elapsedMs);
      }
    }
    peakActive = Math.max(peakActive, simulation.spawnCounts.spawned - simulation.spawnCounts.removed);
    const next = round.updateEvacuation(stepMs, simulation.evacuationBatches);
    if (next) queue(next);
  }
  const terminal = round.phase;
  if (terminal === "lost") simulation.clearBattle();

  const hitsByShot = {};
  for (const shotsHit of shots.values()) hitsByShot[shotsHit] = (hitsByShot[shotsHit] ?? 0) + 1;
  return {
    layout: layoutKind, lineup, towerPlacement, deployment, terminal,
    defense: {
      elapsedMs: simulation.elapsedMs, goal, deviceHp: round.evacuation.hp, towerKills, structuresHit,
      firstEffectiveShotMs: shots.size > 0 ? Number([...shots.keys()][0].split(":").at(-1)) : null,
      hitsByShot, shotKinds, wallDamage: impacts.reduce((sum, event) => sum + event.damage, 0),
      firstWallImpactMs: impacts[0]?.timeMs ?? null,
      firstWallBreachMs: impacts.find(({ destroyed }) => destroyed)?.timeMs ?? null,
      nominalWeakening: impacts.reduce((sum, { breach }) => sum + (breach ? breach.maxDamage - breach.nominalDamage : 0), 0),
      sampledArrivals: arrivals.size, arrivalRatePerSec: eventsPerSecond([...arrivals.values()]),
      releaseRatePerSec: eventsPerSecond([...spawnTimes.values()]), spawns: simulation.spawnCounts.spawned,
      legalResolutions: resolutions.size, peakActive, killIncome: economy.totals.killIncome,
      pathSearches: simulation.searchCount, batches: simulation.evacuationBatches,
    },
  };
}

export function runTerrainTowerMatrix() {
  const runs = layouts.flatMap((layout) => lineups.flatMap((lineup) =>
    ["empty", "soil"].map((mode) => measureDefense(layout, lineup, mode))));
  assert.equal(runs.length, 12);
  return {
    label: "Prepared costs-and-combat fixture. Four issued tower cards and two prepared W25 walls per run.",
    notes: "Paired terrain, seed, arrival orders, wall budget, and goal match. The legacy layout uses inline positions for its fixed beam. The soil layout uses the adjacent ridge. Actual walking and mining count toward deployment time. Combat timing starts after deployment and stops on terminal loss or victory. Arrival and release rates use samples from fixed 25ms steps. This is separate from the paid playthrough.",
    seed, stepMs, runs,
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  console.log(JSON.stringify(runTerrainTowerMatrix()));
}
