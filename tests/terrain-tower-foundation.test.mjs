import assert from "node:assert/strict";
import test from "node:test";
import { placementFailure } from "../src/build-placement.ts";
import { EnemyNavigation } from "../src/enemy-navigation.ts";
import { ExpeditionEconomy } from "../src/expedition-economy.ts";
import { cellCenter } from "../src/player.ts";
import { TerrainMap } from "../src/terrain.ts";

const cell = (col, row = 4) => ({ col, row });
const spawn = cell(2);
const goal = cell(12);
const soilGate = cell(8);
const foundations = [3, 4, 5, 6].map((col) => cell(col, 5));
const technology = cell(11, 4);

function fixture(towerPlacement) {
  const layout = Array.from({ length: 32 }, () => Array(24).fill("#"));
  for (let col = spawn.col; col <= goal.col; col += 1) layout[4][col] = ".";
  layout[4][spawn.col] = "S";
  layout[4][goal.col] = "G";
  layout[4][soilGate.col] = "+";
  layout[5][2] = "~";
  for (const { row, col } of foundations) layout[row][col] = "+";
  layout[5][7] = "2";
  return new TerrainMap(layout.map((row) => row.join("")), {
    towerPlacement, towerEvolution: true, buildingBalance: "w25", autoMerge: false,
  });
}

function underlying(map, position) {
  const { terrain, terrainLevel, hp, maxHp } = map.getCell(position);
  return { terrain, terrainLevel, hp, maxHp };
}

function placementContext(origin, overrides = {}) {
  return {
    playerPosition: cellCenter(origin), roundEnded: false,
    visible: true, reserved: false, enemyOccupies: () => false, cardCount: 1,
    ...overrides,
  };
}

test("soil tower placement uses the same eligibility in preview and construction", () => {
  const soil = fixture("soil");
  const empty = fixture();
  const [site] = foundations;
  const origin = cell(3);
  const conditions = placementContext(origin);
  assert.equal(placementFailure(soil, site, conditions, "tower"), undefined);
  assert.equal(placementFailure(soil, site, conditions, "wall"), "terrain");
  assert.equal(placementFailure(soil, site, { ...conditions, visible: false }, "tower"), "not-visible");
  assert.equal(placementFailure(soil, site, { ...conditions, reserved: true }, "tower"), "reserved");
  assert.equal(placementFailure(soil, site, { ...conditions, enemyOccupies: () => true }, "tower"), "enemy-occupied");
  assert.equal(placementFailure(soil, site, { ...conditions, cardCount: 0 }, "tower"), "out-of-stock");
  assert.equal(placementFailure(soil, foundations.at(-1), conditions, "tower"), "out-of-range");
  assert.equal(soil.canPlaceBuilding("tower", cell(7, 5)), true, "tool-level two soil is still a tower foundation");
  for (const invalid of [cell(4), cell(2, 3), cell(2, 5)]) {
    assert.equal(soil.canPlaceBuilding("tower", invalid), false);
    assert.equal(soil.placeBuilding("tower", invalid), undefined);
  }
  assert.equal(soil.placeBuilding("economy", site), undefined);
  assert.ok(soil.placeBuilding("tower", site));
  assert.equal(placementFailure(soil, site, conditions, "tower"), "occupied");
  assert.equal(empty.placeBuilding("tower", site), undefined);
  assert.ok(empty.placeBuilding("tower", cell(3)));
});

test("damaged soil survives placing, merging and removing towers without reopening paths", () => {
  const map = fixture("soil");
  const navigation = new EnemyNavigation(map);
  const route = () => navigation.next(spawn, goal, true, true);
  const oldRevision = map.revision;
  const oldTopology = map.navigationRevision;
  const before = route();
  assert.equal(before.kind, "unreachable");
  const warmedSearches = navigation.searchCount;

  const placed = foundations.map((site) => {
    const origin = cell(site.col);
    assert.equal(map.applyDigDamage(origin, site, 2).hp, 3);
    const tower = map.placeBuilding("tower", site);
    assert.ok(tower);
    assert.equal(map.getDigFailure(origin, site), "tower-foundation");
    assert.equal(map.applyDigDamage(origin, site, 5).effective, false);
    assert.equal(map.getAttackableBuilding(site), undefined);
    assert.equal(map.damageBuilding(site, tower.id, 1), undefined);
    assert.equal(map.isWalkable(site), false);
    return tower;
  });

  const gateTower = map.placeBuilding("tower", soilGate);
  assert.ok(gateTower);
  assert.deepEqual(route(), before, "The alternative structure breach field must not treat the tower as a route.");
  assert.equal(navigation.searchCount, warmedSearches);

  const ready = map.previewReadySynthesis(foundations.at(-1));
  assert.ok(ready);
  const result = map.executeBuildingSynthesis(ready, cell(3));
  assert.equal(result.success, true);
  assert.equal(result.building.id, placed[0].id);
  assert.equal(result.building.evolution.kind, "piercing");
  assert.deepEqual(result.released, foundations.slice(1));
  assert.equal(map.removeBuilding(result.building.cell, result.building.id).id, placed[0].id);
  for (const site of foundations) {
    assert.equal(map.getBuilding(site), undefined);
    assert.deepEqual(underlying(map, site), { terrain: "dirt", terrainLevel: 1, hp: 3, maxHp: 5 });
    assert.equal(map.isWalkable(site), false);
  }
  assert.ok(map.revision > oldRevision);
  assert.equal(map.navigationRevision, oldTopology);
  assert.deepEqual(route(), before);
  assert.equal(navigation.searchCount, warmedSearches);
  assert.equal(map.applyDigDamage(cell(3), foundations[0], 3).cleared, true);
  assert.equal(map.isWalkable(foundations[0]), true);
  assert.equal(map.navigationRevision, oldTopology + 1);
});

test("pending dismantles reserve the foundation and invalidate cached synthesis without a route rebuild", () => {
  const map = fixture("soil");
  const [site] = foundations;
  for (const position of foundations) assert.ok(map.placeBuilding("tower", position));
  const tower = map.getBuilding(site);
  const before = map.previewReadySynthesis(foundations.at(-1));
  assert.ok(before);
  const oldTopology = map.navigationRevision;
  const oldRevision = map.revision;

  assert.equal(map.markTowerDismantling(site, "stale-id", 90), undefined);
  assert.equal(map.markTowerDismantling(site, tower.id, Number.NaN), undefined);
  const pending = map.markTowerDismantling(site, tower.id, 90);
  assert.equal(pending.dismantlesAt, 90);
  assert.equal(map.markTowerDismantling(site, tower.id, 120), undefined);
  assert.equal(map.getBuilding(site).dismantlesAt, 90);
  assert.equal(map.canPlaceBuilding("tower", site), false);
  assert.equal(map.getDigFailure(cell(3), site), "tower-foundation");
  assert.ok(foundations.every((position) => map.previewReadySynthesis(position) === undefined));
  assert.deepEqual(map.executeBuildingSynthesis(before, cell(3)), { success: false, reason: "invalid" });
  assert.equal(map.synthesizeBuilding(site), undefined);
  assert.equal(map.cancelTowerDismantling(site, "stale-id"), undefined);
  assert.equal(map.cancelTowerDismantling(site, tower.id).dismantlesAt, undefined);
  assert.equal(map.cancelTowerDismantling(site, tower.id), undefined);
  assert.ok(map.previewReadySynthesis(site));
  assert.equal(map.navigationRevision, oldTopology);
  assert.equal(map.revision, oldRevision + 2);
  assert.ok(map.markTowerDismantling(site, tower.id, 91));
  map.reset();
  assert.equal(map.getBuilding(site), undefined);
  assert.deepEqual(underlying(map, site), { terrain: "dirt", terrainLevel: 1, hp: 5, maxHp: 5 });
  assert.equal(map.navigationRevision, oldTopology + 1);
});

test("wall and economy synthesis still release navigable empty ground in soil mode", () => {
  for (const kind of ["wall", "economy"]) {
    const map = fixture("soil");
    const sites = foundations.map(({ col }) => cell(col));
    const topologyBefore = map.navigationRevision;
    for (const site of sites) {
      const building = map.placeBuilding(kind, site);
      assert.ok(building);
      assert.equal(map.getAttackableBuilding(site), building);
    }
    assert.equal(map.navigationRevision, topologyBefore + sites.length);
    const ready = map.previewReadySynthesis(sites.at(-1));
    assert.ok(ready);
    assert.equal(map.executeBuildingSynthesis(ready, spawn).success, true);
    assert.ok(sites.slice(1).every((site) => map.isWalkable(site)));
    assert.equal(map.isWalkable(sites[0]), false);
    assert.equal(map.navigationRevision, topologyBefore + sites.length + 1);
  }
});

test("invalid placement and recovered tower cards retain paid draw state and account separately", () => {
  const map = fixture("soil");
  const economy = new ExpeditionEconomy(map, 12, technology);
  const comparison = new ExpeditionEconomy(fixture("soil"), 12, technology);
  const initial = economy.totals;
  const initialStock = economy.cards;
  assert.equal(economy.placeCard("tower", cell(3)), undefined);
  assert.deepEqual(economy.cards, initialStock);
  assert.deepEqual(economy.totals, initial);
  assert.equal(economy.recoverTowerCards(2), false);
  assert.equal(economy.recoverTowerCards(0), false);
  assert.equal(economy.recoverTowerCards(1), true);
  assert.equal(economy.recoverTowerCards(4), true);
  assert.deepEqual(economy.cards, { ...initialStock, tower: initialStock.tower + 5 });
  assert.deepEqual(economy.totals, { ...initial, towerCardsRecovered: 5, towerDismantles: 2 });
  const draw = (account) => Array.from({ length: 3 }, () => account.drawCard());
  assert.deepEqual(draw(economy), draw(comparison));
  assert.equal(economy.totals.cardsMade, comparison.totals.cardsMade);
  assert.equal(economy.balance, comparison.balance);

  const legacy = new ExpeditionEconomy(fixture(), 12, technology);
  assert.equal(legacy.recoverTowerCards(1), false);
  assert.equal("towerCardsRecovered" in legacy.totals, false);
});
