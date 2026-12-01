import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { FULL_ENCOUNTERS } from "../src/full-encounters.ts";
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
    const field = createFullWorld(seed, "threat.base", { legacy: true });
    const { map, metadata, pickups, events, patrols } = field;
    assert.equal(field.fingerprint, fingerprint);
    assert.equal(createFullWorld(seed, "threat.high", { legacy: true }).fingerprint, fingerprint);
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

const encounterVectors = [
  { seed: 12, fingerprint: "84a119a4", count: 33, west: { col: 25, row: 88 }, east: { col: 42, row: 103 } },
  { seed: 38, fingerprint: "172354d4", count: 35, west: { col: 19, row: 102 }, east: { col: 42, row: 101 } },
  { seed: 515, fingerprint: "1ebd269a", count: 33, west: { col: 20, row: 102 }, east: { col: 39, row: 95 } },
];

const tileDistance = (a, b) => Math.hypot(a.col - b.col, a.row - b.row);
const tileCenter = (cell) => ({ x: cell.col + 0.5, y: cell.row + 0.5 });

for (const { seed, fingerprint, count, west, east } of encounterVectors) {
  test(`full world ${seed} seeds finite encounters near both main routes without disturbing generation`, () => {
    const field = createFullWorld(seed);
    const { encounters, map, metadata, pickups, events, patrols, routes, world } = field;
    const baseline = createFullWorld(seed, "threat.base", { legacy: true });
    const highThreat = createFullWorld(seed, "threat.high");

    assert.equal(field.fingerprint, fingerprint);
    assert.equal(highThreat.fingerprint, fingerprint);
    assert.deepEqual(highThreat.encounters, encounters);
    assert.deepEqual(metadata.generator, { ...vectors.generator, version: 5 });
    assert.deepEqual(metadata.recipe, { ...vectors.recipe, version: 2 });
    assert.deepEqual(metadata.encounters, { id: "estd.full.encounters", version: 1 });
    assert.equal(new Set(Object.values(metadata.randomSalts)).size, 4);
    assert.deepEqual(pickups, baseline.pickups);
    assert.deepEqual(events, baseline.events);
    assert.deepEqual(routes, baseline.routes);
    assert.deepEqual(patrols, baseline.patrols.filter(group => group.source === "event"));

    for (let row = 0; row < map.rows; row += 1) {
      for (let col = 0; col < map.columns; col += 1) {
        if (row >= 120 && row <= 126 && col >= 36 && col <= 44) continue;
        assert.equal(world.layout[row][col], baseline.world.layout[row][col]);
      }
    }
    const westStart = routes.west.slice(0, routes.west.findIndex(cell => cell.row === 112));
    assert.ok(westStart.every(cell => map.isWalkable(cell)));
    assert.equal(map.getCell({ col: 28, row: 120 }).terrain, "dirt");
    assert.ok(flood(map, 0)({ col: 29, row: 120 }));

    assert.equal(encounters.length, 8);
    assert.equal(new Set(encounters.map(group => group.id)).size, encounters.length);
    assert.equal(encounters.reduce((sum, group) => sum + group.count, 0), count);
    assert.deepEqual(encounters.find(group => group.id === "patrol.wild.1.west").entry, west);
    assert.deepEqual(encounters.find(group => group.id === "patrol.wild.1.east").entry, east);
    const reachesEncounter = flood(map, 4);
    const boss = events.find(event => event.kind === "boss");
    for (const [index, group] of encounters.entries()) {
      assert.equal(group.source, "patrol");
      assert.equal(group.refillMs, undefined);
      assert.deepEqual(group.route[0], group.entry);
      assert.equal(group.route.length, 4);
      const [min, max] = FULL_ENCOUNTERS.groupSize[group.tier];
      assert.ok(group.count >= min && group.count <= max);
      const side = group.id.endsWith(".west") ? "west" : "east";
      assert.ok(routes[side].some(cell => map.isWalkable(cell) && tileDistance(cell, group.entry) <= R1.enemy.senseRange / TILE_SIZE
        && !traceTowerRay(map, tileCenter(group.entry), tileCenter(cell), false)));
      for (const [step, cell] of group.route.entries()) {
        assert.equal(world.layout[cell.row][cell.col], ".");
        assert.ok(map.isWalkable(cell) && reachesEncounter(cell) && !map.getBuilding(cell));
        assert.equal(tileDistance(cell, group.route[(step + 1) % group.route.length]), 1);
        const nearestSpawn = { col: Math.max(25, Math.min(cell.col, 41)), row: Math.max(116, Math.min(cell.row, 126)) };
        assert.ok(tileDistance(cell, nearestSpawn) >= FULL_ENCOUNTERS.safetyRadius);
        assert.ok(tileDistance(cell, field.extraction) >= FULL_ENCOUNTERS.safetyRadius);
        assert.ok(pickups.every(pickup => tileDistance(cell, pickup.cell) >= 2));
        const arena = boss.arena;
        const nearestArena = { col: Math.max(arena.left, Math.min(cell.col, arena.right)),
          row: Math.max(arena.top, Math.min(cell.row, arena.bottom)) };
        assert.ok(tileDistance(cell, nearestArena) > R1.enemy.senseRange / TILE_SIZE);
      }
      for (const other of encounters.slice(index + 1)) {
        assert.ok(tileDistance(group.entry, other.entry) >= FULL_ENCOUNTERS.minimumSpacing);
      }
    }
  });
}

test("full world keeps a finite budget when one red margin has no legal clearing", () => {
  const { encounters } = createFullWorld(388);
  assert.equal(encounters.length, 7);
  assert.deepEqual(new Set(encounters.map(group => group.tier)), new Set([1, 2, 3, 4]));
  assert.equal(encounters.filter(group => group.tier === 4).length, 1);
  assert.equal(encounters.reduce((sum, group) => sum + group.count, 0), 33);
});

test("camp staging space is connected to its entry and has two actual openings into the south clearing", () => {
  const { entry, camp, map, rallyCells, exitCells } = createFullWorld(12);
  assert.equal(rallyCells.length, 44);
  assert.ok(rallyCells.length > Math.ceil((50 - 25) / R1.enemy.cellCapacity) + 25);
  assert.equal(map.isWalkable(camp), false);
  const rally = new Set(rallyCells.map(cell => cellIndex(map, cell)));
  const traverseStaging = (start, occupied) => {
    const visited = new Set([cellIndex(map, start)]);
    const outside = new Set();
    const queue = [start];
    for (const cell of queue) {
      assert.ok(map.isWalkable(cell));
      for (const neighbor of map.getWalkableNeighbors(cell)) {
        const key = cellIndex(map, neighbor);
        if (key === occupied) continue;
        if (!rally.has(key)) outside.add(key);
        else if (!visited.has(key)) {
          visited.add(key);
          queue.push(neighbor);
        }
      }
    }
    return { visited, outside };
  };

  const { visited, outside } = traverseStaging(entry);
  assert.deepEqual(visited, rally);
  assert.deepEqual(exitCells, [{ col: 35, row: 122 }, { col: 41, row: 119 }]);
  assert.deepEqual(outside, new Set(exitCells.map(cell => cellIndex(map, cell))));
  const reachesFromSpawn = flood(map, 0);
  assert.ok(exitCells.every(cell => reachesFromSpawn(cell) && map.canPlaceBuilding("wall", cell)));

  const withOccupiedEntry = traverseStaging({ col: 38, row: 124 }, cellIndex(map, entry));
  assert.deepEqual(withOccupiedEntry.outside, outside);
});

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
