import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { R2 } from "../src/r2-config.ts";
import { createR2World } from "../src/r2-world.ts";
import { R1_CAMP, R1_ENTRY } from "../src/r1-world.ts";
import { TerrainMap } from "../src/terrain.ts";
import { traceTowerRay } from "../src/tower-attack.ts";

const cases = JSON.parse(readFileSync(new URL("./fixtures/r2-world-v2.json", import.meta.url))).cases;
const key = ({ col, row }) => col + "," + row;
const neighbors = [[-1, 0], [1, 0], [0, -1], [0, 1]];

function reachable(map, start, permit) {
  const cells = [start];
  const visited = new Set([key(start)]);
  for (const { col, row } of cells) {
    for (const [dx, dy] of neighbors) {
      const next = { col: col + dx, row: row + dy };
      const tile = map.getCell(next);
      if (!tile || visited.has(key(next))) continue;
      if (tile.terrain !== "empty" && (tile.terrain !== "dirt" || tile.terrainLevel > permit)) continue;
      visited.add(key(next));
      cells.push(next);
    }
  }
  return { cells, visited, canReach: (cell) => visited.has(key(cell)) };
}

test("same seeds reproduce R2 layouts, side branches and generator versions", () => {
  const fingerprints = new Set();
  for (const sample of cases) {
    const world = createR2World(sample.seed);
    assert.deepEqual(world.metadata.seed, { requested: sample.seed, effective: sample.seed, usedFallback: false });
    assert.equal(world.metadata.generator.version, 2);
    assert.equal(world.metadata.recipe.version, 1);
    assert.equal(world.fingerprint, sample.fingerprint);
    assert.deepEqual(world.pickups.map(({ blueprintId, cell, bonus }) => [blueprintId, cell.col, cell.row, bonus]), sample.pickups);
    assert.deepEqual(createR2World(sample.seed).world.layout, world.world.layout);
    assert.deepEqual(createR2World(sample.seed).pickups, world.pickups);
    assert.ok(world.map.isWalkable(R1_ENTRY));
    assert.equal(world.map.getCell(R1_CAMP).terrain, "rock");
    for (const biome of ["plain", "highland", "lake"]) {
      assert.ok(world.world.layout.some((row, y) => [...row].some((_, col) => world.map.getBiome({ col, row: y }) === biome)));
    }
    fingerprints.add(world.fingerprint);
  }
  assert.equal(fingerprints.size, cases.length);
});

for (const { seed } of cases) {
  test("R2 seed " + seed + " gates extraction behind both permits with pre-gate ore and reachable pickups", () => {
    const { map, pickups, extraction } = createR2World(seed);
    const byPermit = [1, 2, 3].map((permit) => reachable(map, map.spawn, permit));
    assert.equal(byPermit[0].canReach(extraction), false);
    assert.equal(byPermit[1].canReach(extraction), false);
    assert.equal(byPermit[2].canReach(extraction), true);
    assert.equal(new Set(pickups.map((item) => item.blueprintId)).size, 3);
    assert.equal(pickups.filter((item) => item.bonus === R2.pickup.supplyGold).length, 1);
    for (const [index, item] of pickups.entries()) {
      assert.equal(map.getCell(item.cell).terrain, "empty");
      assert.equal(byPermit[index].canReach(item.cell), true);
      if (index > 0) assert.equal(byPermit[index - 1].canReach(item.cell), false);
      assert.ok(Math.abs(item.cell.col - map.spawn.col) >= 4);
      assert.equal(map.canPlaceBuilding("tower", item.cell), false);
      assert.equal(map.canPlaceBuilding("technology", item.cell), false);
    }
    for (const [index, budget] of [R2.base.cost + R2.tiers[2].cost,
      R2.base.cost + R2.tiers[2].cost + R2.tiers[3].cost].entries()) {
      const reachableTiles = byPermit[index].cells.map((cell) => map.getCell(cell));
      const potentialGold = reachableTiles.reduce((sum, tile) =>
        sum + (tile.terrain === "dirt" ? R2.tiers[tile.terrainLevel].reward : 0), 0);
      assert.ok(potentialGold >= budget, "mining alone must fund the required permits");
      assert.ok(byPermit[index].cells.some((cell) => map.canPlaceBuilding("technology", cell)),
        "a free work site must exist before each permit");
    }
    assert.equal(map.canPlaceBuilding("wall", extraction), false);
    assert.equal(map.canPlaceBuilding("technology", extraction), false);
    assert.ok(map.canPlaceBuilding("tower", { col: extraction.col + 1, row: extraction.row }));

    const second = { col: 19, row: 65 };
    const third = { col: 19, row: 33 };
    for (const [tier, cell] of [[2, second], [3, third]]) {
      const hp = R2.tiers[tier].hp;
      assert.equal(map.getCell(cell).hp, hp);
      const noPermit = map.applyProjectileDamage(cell, hp, tier - 1);
      assert.equal(noPermit.reason, "tool-level");
      assert.equal(map.getCell(cell).hp, hp);
      assert.equal(map.applyProjectileDamage(cell, hp, tier).cleared, true);
    }
  });
}

test("R2 bases reserve building occupancy without blocking movement or friendly fire", () => {
  const { map } = createR2World(38);
  const cell = { col: 20, row: 92 };
  const revision = map.navigationRevision;
  const base = map.placeBuilding("technology", cell, R2.base.hp);
  assert.ok(base);
  assert.ok(map.isBase(base));
  assert.ok(map.isWalkable(cell));
  assert.equal(map.getCell(cell).buildingId, base.id);
  assert.equal(map.canPlaceBuilding("wall", cell), false);
  assert.equal(map.canPlaceBuilding("tower", cell), false);
  assert.equal(traceTowerRay(map, { x: 19.5, y: 92.5 }, { x: 21.5, y: 92.5 }, false, true), undefined);
  assert.equal(map.markBaseDismantling(cell, base.id, 350).dismantlesAt, 350);
  assert.equal(map.damageBuilding(cell, base.id, 2).hp, 28);
  assert.equal(map.cancelBaseDismantling(cell, base.id).dismantlesAt, undefined);
  assert.equal(map.damageBuilding(cell, base.id, 28).destroyed, true);
  assert.equal(map.getBuilding(cell), undefined);
  assert.equal(map.navigationRevision, revision);

  const legacy = new TerrainMap(Array.from({ length: 32 }, (_, row) => row === 1 ? "#S..#" : "#####"));
  const tech = legacy.placeBuilding("technology", { col: 2, row: 1 }, 10);
  assert.ok(tech);
  assert.equal(legacy.isBase(tech), false);
  assert.equal(legacy.isWalkable(tech.cell), false);
  assert.equal(legacy.markBaseDismantling(tech.cell, tech.id, 350), undefined);
  assert.equal(traceTowerRay(legacy, { x: 1.5, y: 1.5 }, { x: 3.5, y: 1.5 }, false)?.blocker, "BLOCKED_BY_STRUCTURE");
});
