import assert from "node:assert/strict";
import test from "node:test";
import { towerAttributes } from "../src/building-balance.ts";
import { DefenseSimulation, enemyWorldPosition } from "../src/defense-simulation.ts";
import { ExpeditionEconomy } from "../src/expedition-economy.ts";
import { TerrainMap } from "../src/terrain.ts";

const site = { col: 7, row: 10 };
const entry = { col: 8, row: 14 };
const goal = { col: 8, row: 3 };
const beside = { col: 8, row: 10 };
const profile = { hp: 500, contactDamage: 1 };

function corridor({ lethalContact = false, isolateGoal = false } = {}) {
  const layout = Array.from({ length: 32 }, () => Array(16).fill("#"));
  for (let row = goal.row; row <= entry.row; row += 1) layout[row][8] = ".";
  for (let row = 8; row <= 11; row += 1) layout[row][7] = "+";
  layout[entry.row][entry.col] = "S";
  layout[goal.row][goal.col] = "G";
  if (isolateGoal) layout[goal.row + 1][goal.col] = "#";
  const map = new TerrainMap(layout.map((row) => row.join("")), {
    towerPlacement: "soil", buildingBalance: "w25", autoMerge: false, towerEvolution: true,
  });
  const economy = new ExpeditionEconomy(map, 12, undefined, "challenge");
  const reports = [];
  const sim = new DefenseSimulation(map, entry, goal, (event, metadata) => {
    reports.push({ ...event, timeMs: metadata.timeMs });
    if (event.type === "towerRecovered") assert.ok(economy.recoverTowerCards(event.count));
    if (event.type === "playerHit" && lethalContact) sim.clearBattle();
  }, true, { breachMode: "charge", towerTargeting: true, towerWallSynergy: true });
  const events = (type) => reports.filter((event) => event.type === type);
  return { map, economy, sim, events };
}

test("a soil-mounted tower fires into a one-tile lane and disassembly spends the existing cooldown", () => {
  const { map, economy, sim, events } = corridor();
  const foundation = map.getCell(site);
  const topology = map.navigationRevision;
  assert.ok(map.placeBuilding("tower", site));
  assert.equal(map.navigationRevision, topology);
  assert.equal(sim.spawn(1, 1, profile), 1);
  const player = { col: 8, row: 5 };
  for (let i = 0; i < 20 && !events("towerShot").length; i += 1) sim.step(25, player);
  const shot = events("towerShot")[0];
  assert.ok(shot, "the enemy was exposed around the side of its solid foundation");
  assert.ok(shot.origin.x > 8 && shot.origin.x < 8.001);
  assert.equal(shot.origin.y, 10.5);
  assert.ok(shot.to.y > shot.origin.y + 2);
  assert.equal(shot.damage, towerAttributes("w25", 1, "ordinary").damage);

  const interval = towerAttributes("w25", 1, "ordinary").intervalMs;
  const readyAt = shot.timeMs + interval;
  const balance = economy.balance;
  const cost = economy.drawCost;
  assert.ok(!sim.startTowerDismantle(site, player));
  assert.ok(sim.startTowerDismantle(site, beside));
  assert.equal(map.getBuilding(site).dismantlesAt, readyAt);
  assert.ok(!sim.startTowerDismantle(site, beside));
  assert.equal(map.getDigFailure(beside, site), "tower-foundation");
  sim.step(readyAt - sim.elapsedMs - 1, player);
  assert.equal(economy.cards.tower, 0);
  assert.equal(events("towerShot").length, 1);
  sim.step(1, player);
  assert.equal(map.getBuilding(site), undefined);
  assert.equal(events("towerRecovered").length, 1);
  assert.deepEqual(map.getCell(site), foundation);
  assert.equal(map.navigationRevision, topology);
  assert.equal(economy.cards.tower, 1);
  assert.equal(economy.balance, balance);
  assert.equal(economy.drawCost, cost);
  assert.ok(economy.placeCard("tower", site));
  assert.equal(economy.cards.tower, 0);
  assert.equal(events("towerRecovered").length, 1);
});

test("a mounted merge preserves the oldest tower's cooldown and a dismantle returns four cards", () => {
  const { map, economy, sim, events } = corridor();
  const tower = map.placeBuilding("tower", site);
  assert.ok(tower);
  assert.equal(sim.spawn(1, 1, profile), 1);
  const player = { col: 8, row: 5 };
  for (let i = 0; i < 20 && !events("towerShot").length; i += 1) sim.step(25, player);
  const shot = events("towerShot")[0];
  assert.ok(shot);
  for (const row of [8, 9, 11]) assert.ok(map.placeBuilding("tower", { row, col: 7 }));
  const plan = map.previewReadySynthesis(site);
  assert.ok(plan);
  const result = map.executeBuildingSynthesis(plan, beside);
  assert.ok(result.success);
  assert.equal(map.getBuilding(site).id, tower.id);
  assert.ok(sim.startTowerDismantle(site, beside));
  const readyAt = shot.timeMs + towerAttributes("w25", 1, "ordinary").intervalMs;
  assert.equal(map.getBuilding(site).dismantlesAt, readyAt);
  sim.step(readyAt - sim.elapsedMs, player);
  assert.equal(economy.cards.tower, 4);
  assert.equal(events("towerRecovered").length, 1);
  for (const row of [8, 9, 10, 11]) assert.equal(map.getCell({ row, col: 7 }).terrain, "dirt");
});

test("mounted towers stay off the pursuit list and a terminal stop cannot refund a pending tower", () => {
  const { map, economy, sim, events } = corridor();
  const player = { col: 8, row: 8 };
  assert.equal(sim.spawn(1, 1, profile), 1);
  sim.step(25, player);
  const searches = sim.searchCount;
  assert.ok(map.placeBuilding("tower", site));
  for (let i = 0; i < 20 && !events("towerShot").length; i += 1) sim.step(25, player);
  assert.ok(events("targetSelected").some(({ target }) => target.kind === "player"));
  assert.equal(events("targetSelected").some(({ target }) => target.kind === "building"), false);
  assert.equal(sim.searchCount, searches);
  assert.ok(sim.startTowerDismantle(site, beside));
  assert.ok(map.getBuilding(site)?.dismantlesAt > sim.elapsedMs);
  sim.clearBattle();
  sim.step(2_000);
  assert.ok(map.getBuilding(site));
  assert.equal(events("towerRecovered").length, 0);
  assert.equal(economy.cards.tower, 0);
  map.reset();
  sim.reset();
  sim.step(2_000);
  assert.equal(events("towerRecovered").length, 0);
  assert.equal(map.getCell(site).terrain, "dirt");
});

test("lethal substep contact wins before a refund due at the end of the frame", () => {
  const { map, economy, sim, events } = corridor({ lethalContact: true });
  const player = { col: 8, row: 5 };
  assert.ok(map.placeBuilding("tower", site));
  assert.equal(sim.spawn(1, 1, profile), 1);
  for (let i = 0; i < 20 && !events("towerShot").length; i += 1) sim.step(25, player);
  assert.ok(sim.startTowerDismantle(site, beside));
  const deadline = map.getBuilding(site).dismantlesAt;
  sim.step(deadline - sim.elapsedMs - 20, player);
  const [enemy] = sim.enemies;
  sim.step(40, { cell: enemy.cell, position: enemyWorldPosition(enemy) });
  assert.ok(events("playerHit")[0].timeMs < deadline);
  assert.equal(events("towerRecovered").length, 0);
  assert.equal(economy.cards.tower, 0);
  assert.ok(map.getBuilding(site));
});

test("a wall blocking a reachable player is breached when the objective is isolated and only soil towers remain", () => {
  const { map, sim, events } = corridor({ isolateGoal: true });
  assert.ok(map.placeBuilding("tower", site));
  assert.ok(map.placeBuilding("wall", beside));
  assert.equal(sim.spawn(1, 1, profile), 1);
  const player = { col: 8, row: 8 };
  for (let i = 0; i < 200 && !events("wallImpact").length; i += 1) sim.step(25, player);
  assert.equal(events("wallImpact").length, 1);
  assert.equal(map.getBuilding(beside).hp, 24);
  assert.ok(map.getBuilding(site));
});
