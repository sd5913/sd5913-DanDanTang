import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { FullCollapse } from "../src/full-events.ts";
import { createFullWorld, FULL_WORLD } from "../src/full-world.ts";
import { cellCenter, Player, TILE_SIZE } from "../src/player.ts";
import { R1Armory } from "../src/r1-armory.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { BLUEPRINT_IDS, R2 } from "../src/r2-config.ts";
import { R2Progression } from "../src/r2-progression.ts";
import { traceTowerRay } from "../src/tower-attack.ts";

const vectors = JSON.parse(readFileSync(new URL("./fixtures/full-world-v1.json", import.meta.url)));
const directions = [[0, -1], [1, 0], [0, 1], [-1, 0]];

function cellIndex(map, cell) { return cell.row * map.columns + cell.col; }

function flood(map, maxTier) {
  const seen = new Set();
  const queue = [map.spawn];
  while (queue.length) {
    const cell = queue.pop();
    if (!map.isInside(cell)) continue;
    const index = cellIndex(map, cell);
    const tile = map.getCell(cell);
    if (seen.has(index) || !tile || tile.terrainLevel > maxTier
      || (tile.terrain !== "empty" && tile.terrain !== "dirt")) continue;
    seen.add(index);
    for (const [dx, dy] of directions) queue.push({ col: cell.col + dx, row: cell.row + dy });
  }
  return (cell) => seen.has(cellIndex(map, cell));
}

for (const { seed, fingerprint, element } of vectors.seedSamples) {
  test(`full world ${seed} has two ordinary approaches and independent red chambers`, () => {
    const field = createFullWorld(seed);
    const { map, metadata, pickups, events, patrols } = field;
    assert.equal(field.fingerprint, fingerprint);
    assert.equal(createFullWorld(seed, "threat.high").fingerprint, fingerprint);
    assert.deepEqual({ columns: metadata.columns, rows: metadata.rows }, vectors.worldSize);
    assert.deepEqual(metadata.generator, vectors.generator);
    assert.deepEqual(metadata.recipe, vectors.recipe);
    assert.deepEqual(metadata.random, vectors.random);
    assert.equal(metadata.seed.requested, seed);
    assert.equal(metadata.seed.effective, seed);
    assert.equal(metadata.seed.usedFallback, false);
    assert.equal(new Set(Object.values(metadata.randomSalts)).size, 3);
    const reachesSource = flood(map, 4);
    const reachesWithoutRed = flood(map, 3);
    assert.ok(reachesWithoutRed(field.extraction));
    assert.ok(!flood(map, 0)(field.extraction));
    assert.deepEqual(pickups.filter(({ kind }) => kind === "blueprint").map(({ blueprintId }) => blueprintId).sort(),
      [...BLUEPRINT_IDS].sort());
    for (const pickup of pickups) {
      assert.ok(reachesWithoutRed(pickup.cell));
      assert.ok(!map.canPlaceBuilding("tower", pickup.cell));
      if (pickup.kind === "fragment") assert.equal(pickup.element, element);
    }
    for (const site of events) {
      assert.ok(reachesSource(site.cell));
      assert.ok(!reachesWithoutRed(site.cell));
      assert.equal(map.getCell(site.cell).terrain, "empty");
      if (site.kind === "element-cache") assert.equal(site.element, element);
      if (site.kind === "boss") {
        assert.ok(reachesSource(site.lair));
        for (const gate of site.reinforcements) assert.ok(map.isWalkable(gate));
      }
    }
    for (const patrol of patrols) {
      assert.ok(reachesSource(patrol.entry));
      assert.ok(map.isWalkable(patrol.entry));
      assert.ok(patrol.route.every((cell) => map.isWalkable(cell)));
    }
    assert.notDeepEqual(field.routes.west, field.routes.east);
    for (const route of Object.values(field.routes)) {
      assert.deepEqual(route[0], map.spawn);
      assert.deepEqual(route.at(-1), field.extraction);
      const seams = [0, 0, 0, 0];
      for (let index = 1; index < route.length; index += 1) {
        const before = route[index - 1];
        const cell = route[index];
        const tile = map.getCell(cell);
        assert.equal(Math.abs(cell.col - before.col) + Math.abs(cell.row - before.row), 1);
        assert.ok(tile.terrain === "empty" || tile.terrain === "dirt");
        if (tile.terrain === "dirt") seams[tile.terrainLevel - 1] += 1;
      }
      assert.deepEqual(seams, vectors.seamCounts);
    }
  });
}

test("tier IV is real destructible ground and lakes are independent of stratum", () => {
  const { map } = createFullWorld(12);
  const gate = { col: 15, row: 89 };
  assert.equal(map.getCell(gate).terrain, "dirt");
  assert.deepEqual([map.getCell(gate).terrainLevel, map.getCell(gate).maxHp], [4, FULL_WORLD.tierFour.hp]);
  assert.equal(map.applyProjectileDamage(gate, 1, "any-tier").hp, 119);
  assert.equal(map.isWalkable(gate), false);
  assert.equal(map.placeBuilding("tower", gate)?.kind, "tower");
  assert.equal(map.applyProjectileDamage(gate, 119, "any-tier").reason, "tower-foundation");
  map.removeBuilding(gate);
  assert.equal(map.applyProjectileDamage(gate, 119, "any-tier").cleared, true);
  assert.ok(map.isWalkable(gate));
  let lakeTiles = 0;
  let highlandRocks = 0;
  for (let row = 0; row < map.rows; row += 1) {
    for (let col = 0; col < map.columns; col += 1) {
      const cell = { col, row };
      const tile = map.getCell(cell);
      if (tile.terrain === "rock" && map.getBiome(cell) === "highland") highlandRocks += 1;
      if (tile.terrain !== "water") continue;
      lakeTiles += 1;
      assert.equal(map.getBiome(cell), "lake");
      assert.equal(map.isWalkable(cell), false);
      assert.equal(map.applyProjectileDamage(cell, 999, "any-tier").reason, "water");
    }
  }
  assert.ok(lakeTiles > 50);
  assert.ok(highlandRocks > 20);
  assert.equal(map.getBiome(map.spawn), "plain");
});

test("collapse removes occupied rows, mining, line of sight and units without granting kills", () => {
  const field = createFullWorld(12);
  const { map } = field;
  const wall = map.placeBuilding("wall", { col: 35, row: 122 });
  assert.ok(wall);
  const fieldCenter = cellCenter(map.spawn);
  const collapse = new FullCollapse(map, field.threat);
  const forces = new R1Enemies(map, field.camp, field.entry, map.spawn, (event) => collapse.start(event), field.pressure);
  forces.hitCamp(1, 10);
  forces.update(20, 10, fieldCenter, () => {});
  assert.equal(forces.sources.camp.spawned, 1);
  forces.hitCamp(forces.camp.hp, 20);
  assert.equal(collapse.start({ type: "camp-destroyed", at: 21, cell: field.camp }), false);
  assert.equal(collapse.startedAt, 20);
  assert.equal(collapse.startsAt, 20 + vectors.collapse.warningMs);
  const activeBefore = map.navigationRevision;
  assert.equal(collapse.advance(collapse.startsAt - 1), false);
  assert.equal(map.navigationRevision, activeBefore);
  assert.ok(map.isActive(wall.cell));
  const reached = collapse.deadlineAt(122) + 1;
  assert.equal(collapse.advance(reached), true);
  assert.equal(collapse.frontier, 122);
  assert.equal(collapse.contains(fieldCenter), true);
  assert.equal(map.navigationRevision, activeBefore + 1);
  assert.ok(map.isInside(wall.cell));
  assert.equal(map.isActive(wall.cell), false);
  assert.equal(map.getCell(wall.cell), undefined);
  assert.equal(map.getBuilding(wall.cell), undefined);
  assert.equal(map.isWalkable(wall.cell), false);
  assert.equal(map.canPlaceBuilding("tower", wall.cell), false);
  assert.equal(map.applyProjectileDamage(wall.cell, 999, "any-tier").effective, false);
  assert.equal(traceTowerRay(map, { x: 35.5, y: 121.5 }, { x: 35.5, y: 123.5 }, true).blocker, "BLOCKED_BY_BOUNDARY");
  forces.discardInvalidTerrain();
  assert.equal(forces.sources.camp.collapsed, 1);
  assert.equal(forces.stats.killed, 0);
  assert.equal(forces.camp.rally, 0);
  map.reset();
  assert.equal(map.firstInvalidRow, map.rows);
  assert.ok(map.isWalkable(map.spawn));
});

function timing(min, max, received) { assert.ok(received >= min && received <= max, `expected ${min}–${max}, saw ${received}`); }

function traverse(seed, threat, prepared) {
  const field = createFullWorld(seed, threat);
  const { map, routes } = field;
  const armory = new R1Armory(map, new R2Progression(seed));
  const player = new Player(map.spawn);
  const collapse = new FullCollapse(map, threat);
  // Isolate the terrain clock. Movement uses collision and pistol shots use the real weapon and reload rules.
  const targets = { enemies: [], camp: { cell: field.camp, hp: 0 }, hitEnemy() {}, hitCamp() {} };
  let time = 0;
  function walk(route) {
    for (let index = 1; index < route.length; index += 1) {
      const reference = route[index - 1];
      const cell = route[index];
      const center = cellCenter(cell);
      const start = time;
      while (Math.hypot(player.position.x - center.x, player.position.y - center.y) > 0.01) {
        assert.ok(time - start < 60_000, "movement or mining stalls");
        time += R1.stepMs;
        if (map.getCell(cell)?.terrain === "dirt") armory.fire(time, player.position, center, targets);
        else player.move(cell.col - reference.col, cell.row - reference.row, R1.stepMs, map);
        collapse.advance(time);
        if (collapse.contains(player.position)) return false;
      }
    }
    return true;
  }
  if (prepared) {
    assert.ok(walk(routes.west));
    assert.ok(walk([...routes.west].reverse()));
  }
  const campAt = time;
  collapse.start({ type: "camp-destroyed", at: campAt, cell: field.camp });
  const arrived = walk(routes.west);
  if (arrived) {
    time += R2.extraction.durationMs;
    collapse.advance(time);
    assert.ok(!collapse.contains(player.position));
  }
  return { arrived, elapsed: time - campAt, deadline: collapse.deadlineAt(field.extraction.row) - campAt,
    lost: collapse.contains(player.position), remainingTilesToExit: player.cell.row - field.extraction.row };
}

test("a prepared west route clears the fixed frontier; a bare-pistol early raid gets caught at its remaining walls", (t) => {
  const { seed, threat } = vectors.collapse;
  const prepared = traverse(seed, threat, true);
  const early = traverse(seed, threat, false);
  assert.ok(prepared.arrived && !prepared.lost);
  assert.ok(!early.arrived && early.lost);
  assert.ok(early.remainingTilesToExit > 50);
  timing(...vectors.collapse.extractionDeadlineAfterCampMs, prepared.deadline);
  timing(...vectors.collapse.preparedMovementAndExtractionMs, prepared.elapsed);
  timing(...vectors.collapse.unpreparedFailureAfterCampMs, early.elapsed);
  t.diagnostic(JSON.stringify({ seed, threat, prepared, early }));
});
