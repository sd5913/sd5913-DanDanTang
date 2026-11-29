import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { R2 } from "../src/r2-config.ts";
import { createR2World } from "../src/r2-world.ts";
import { R1_CAMP, R1_ENTRY } from "../src/r1-world.ts";
import { TerrainMap } from "../src/terrain.ts";
import { traceTowerRay } from "../src/tower-attack.ts";

const historicalWorld = JSON.parse(readFileSync(new URL("./fixtures/r2-world-v2.json", import.meta.url)));
const currentWorld = JSON.parse(readFileSync(new URL("./fixtures/r2-world-v3.json", import.meta.url)));
const key = ({ col, row }) => col + "," + row;
const neighbors = [[-1, 0], [1, 0], [0, -1], [0, 1]];

function reachableThroughStrata(map, start, deepestSoilTier) {
  const cells = [start];
  const visited = new Set([key(start)]);
  for (const { col, row } of cells) {
    for (const [dx, dy] of neighbors) {
      const next = { col: col + dx, row: row + dy };
      const tile = map.getCell(next);
      if (!tile || visited.has(key(next))) continue;
      if (tile.terrain !== "empty" && (tile.terrain !== "dirt" || tile.terrainLevel > deepestSoilTier)) continue;
      visited.add(key(next));
      cells.push(next);
    }
  }
  return { cells, canReach: (cell) => visited.has(key(cell)) };
}

for (const { fixture, generator, recipe, generate, hp } of [
  { fixture: historicalWorld, generator: 2, recipe: 1, generate: (seed) => createR2World(seed, 1), hp: [5, 8, 12] },
  { fixture: currentWorld, generator: 3, recipe: 2, generate: (seed) => createR2World(seed), hp: [5, 30, 80] },
]) {
  test("R2 generator " + generator + " reproduces its committed layout, pickup and soil samples", () => {
    assert.equal(fixture.generatorVersion, generator);
    const fingerprints = new Set();
    for (const sample of fixture.cases) {
      const world = generate(sample.seed);
      const repeat = generate(sample.seed);
      assert.deepEqual(world.metadata.seed, { requested: sample.seed, effective: sample.seed, usedFallback: false });
      assert.equal(world.metadata.generator.version, generator);
      assert.equal(world.metadata.recipe.version, recipe);
      assert.equal(world.fingerprint, sample.fingerprint);
      assert.deepEqual(world.pickups.map(({ blueprintId, cell, bonus }) => [blueprintId, cell.col, cell.row, bonus]), sample.pickups);
      assert.deepEqual(repeat.world.layout, world.world.layout);
      assert.deepEqual(repeat.pickups, world.pickups);
      assert.ok(world.map.isWalkable(R1_ENTRY));
      assert.equal(world.map.getCell(R1_CAMP).terrain, "rock");
      for (const [index, row] of [91, 65, 33].entries()) {
        const tile = world.map.getCell({ col: 19, row });
        assert.deepEqual([tile.terrain, tile.terrainLevel, tile.hp, tile.maxHp], ["dirt", index + 1, hp[index], hp[index]]);
      }
      for (const biome of ["plain", "highland", "lake"]) {
        assert.ok(world.world.layout.some((row, y) => [...row].some((_, col) => world.map.getBiome({ col, row: y }) === biome)));
      }
      fingerprints.add(world.fingerprint);
    }
    assert.equal(fingerprints.size, fixture.cases.length);
  });
}

for (const { seed } of currentWorld.cases) {
  test("R2 seed " + seed + " connects all pickups and extraction through the deeper strata", () => {
    const { map, pickups, extraction } = createR2World(seed);
    const byStratum = [1, 2, 3].map((tier) => reachableThroughStrata(map, map.spawn, tier));
    assert.equal(byStratum[0].canReach(extraction), false);
    assert.equal(byStratum[1].canReach(extraction), false);
    assert.equal(byStratum[2].canReach(extraction), true);
    assert.equal(new Set(pickups.map((item) => item.blueprintId)).size, 3);
    assert.equal(pickups.filter((item) => item.bonus === R2.pickup.supplyGold).length, 1);
    for (const [index, item] of pickups.entries()) {
      assert.equal(map.getCell(item.cell).terrain, "empty");
      assert.equal(byStratum[index].canReach(item.cell), true);
      if (index > 0) assert.equal(byStratum[index - 1].canReach(item.cell), false);
      assert.ok(Math.abs(item.cell.col - map.spawn.col) >= 4);
      assert.equal(map.canPlaceBuilding("tower", item.cell), false);
      assert.equal(map.canPlaceBuilding("technology", item.cell), false);
    }
    assert.ok(byStratum[0].cells.some((cell) => map.canPlaceBuilding("technology", cell)), "Early ground supports optional research");
    assert.equal(map.canPlaceBuilding("wall", extraction), false);
    assert.equal(map.canPlaceBuilding("technology", extraction), false);
    assert.ok(map.canPlaceBuilding("tower", { col: extraction.col + 1, row: extraction.row }));

    const excavationHp = { 1: 0, 2: 0, 3: 0 };
    assert.equal(map.spawn.col, extraction.col);
    for (let row = map.spawn.row - 1; row >= extraction.row; row -= 1) {
      const tile = map.getCell({ col: extraction.col, row });
      assert.ok(tile.terrain === "empty" || tile.terrain === "dirt", "The spine remains traversable after excavation");
      if (tile.terrain === "dirt") excavationHp[tile.terrainLevel] += tile.hp;
    }
    assert.deepEqual(excavationHp, { 1: 20, 2: 120, 3: 320 });
    assert.ok(map.isWalkable({ col: 19, row: 64 }));
    assert.ok(map.isWalkable({ col: 19, row: 32 }));
  });
}

test("R2 projectile policy bypasses only the legacy numerical tool check", () => {
  const { map } = createR2World(12);
  const cell = { col: 19, row: 65 };
  const from = { col: 19, row: 66 };
  const intact = map.getCell(cell);
  assert.equal(map.applyDigDamage(from, cell, 1).reason, "tool-level");
  assert.equal(map.applyDigDamage(from, cell, 1, "any-tier").reason, "tool-level");
  assert.equal(map.applyProjectileDamage(cell, 1).reason, "tool-level");
  assert.equal(map.applyProjectileDamage(cell, 1, Infinity).reason, "tool-level");
  assert.equal(map.getCell(cell), intact);
  assert.equal(map.getProjectileDamageFailure(cell, "any-tier"), undefined);
  assert.equal(map.applyProjectileDamage(cell, 1, "any-tier").hp, 29);
  assert.equal(map.applyProjectileDamage(cell, 1, 2).hp, 28);
  const tower = map.placeBuilding("tower", cell, 5);
  assert.ok(tower);
  assert.equal(map.getProjectileDamageFailure(cell, "any-tier"), "tower-foundation");
  assert.equal(map.applyProjectileDamage(cell, 28, "any-tier").reason, "tower-foundation");
  assert.equal(map.getCell(cell).hp, 28);
});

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
