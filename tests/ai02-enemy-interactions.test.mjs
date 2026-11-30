import assert from "node:assert/strict";
import test from "node:test";
import { boxDistance } from "../src/enemy-contact.ts";
import { createFullWorld, FULL_THREATS } from "../src/full-world.ts";
import { cellCenter, PLAYER_HALF_SIZE, TILE_SIZE, worldToCell } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { R2 } from "../src/r2-config.ts";
import { TerrainMap } from "../src/terrain.ts";

function simulation(map, camp, entry, pressure) {
  const forces = new R1Enemies(map, camp, entry, map.spawn, undefined, { ...pressure, tactics: true });
  forces.setTacticsDiagnostics(true);
  let at = 0;
  let player = cellCenter(map.spawn);
  return {
    map, forces,
    setPlayer(point) { player = point; },
    advance(until) {
      while (at < until) {
        at += R1.stepMs;
        forces.update(at, R1.stepMs, player, () => {});
      }
    },
  };
}

function lane({ encounter, obstacle, detour, patrolTo, rallyWidth = 0, productionMs = 100_000 } = {}) {
  const layout = Array.from({ length: 32 }, () => Array(30).fill("#"));
  const row = 4;
  for (let col = 1; col < layout[0].length - 1; col += 1) layout[row][col] = ".";
  if (detour) for (let col = 4; col <= 7; col += 1) layout[row - 1][col] = ".";
  if (obstacle) layout[row][obstacle[0]] = obstacle[1];
  layout[row][27] = "S";
  const map = new TerrainMap(layout.map((cells) => cells.join("")), {
    autoMerge: false, towerPlacement: "dual", r2Base: true,
  });
  const entry = { col: 9, row };
  const rallyCells = Array.from({ length: rallyWidth }, (_, index) => ({ col: entry.col + index, row }));
  const patrolEntry = { col: 4, row };
  const encounters = encounter ? [{
    id: "encounter.test", entry: patrolEntry, route: patrolTo ? [patrolEntry, patrolTo] : [patrolEntry],
    tier: 1, source: "patrol", count: 1,
  }] : [];
  return simulation(map, { col: entry.col, row: row + 1 }, entry, {
    ...FULL_THREATS["threat.base"], productionMs, patrols: [],
    ai02: { encounters, rallyCells, exitCells: [{ col: entry.col - 1, row }, { col: entry.col + rallyWidth, row }] },
  });
}

for (const [kind, targetKind] of [["wall", "wall"], ["tower", "tower"], ["technology", "base"]]) {
  test(`an unlocked patrol observes a nearby ${targetKind}, walks to contact and attacks`, () => {
    const { map, forces, advance } = lane({ encounter: true, patrolTo: { col: 8, row: 4 } });
    const target = map.placeBuilding(kind, { col: 7, row: 4 }, 6);
    assert.ok(target);
    const [unit] = forces.enemies;
    advance(10);
    const observed = forces.tacticsSnapshot().events.find(({ type, targetId }) =>
      type === "target-observed" && targetId === target.id);
    assert.equal(observed?.enemyId, unit.id);
    assert.equal(map.getBuilding(target.cell).hp, 6);

    advance(3_500);
    const hit = forces.tacticsSnapshot().events.find(({ type, targetId }) => type === "attack-hit" && targetId === target.id);
    assert.ok(hit?.at > observed.at);
    assert.equal(hit.reason, targetKind);
    const halfSize = targetKind === "wall" ? TILE_SIZE / 2
      : targetKind === "tower" ? R1.tower.groundHalfSize : R2.base.groundHalfSize;
    assert.ok(boxDistance(hit.from, cellCenter(target.cell), halfSize) <= unit.radius + R1.enemy.attackRange + 0.0001);
    assert.equal(map.getBuilding(target.cell), undefined);
    assert.equal(unit.aggroTargetId, undefined);
    assert.equal(forces.tacticsSnapshot().units[0].currentActionTarget, undefined);
  });
}

test("a foreground wall is observed while it hides a base behind it", () => {
  const { map, forces, advance } = lane({ encounter: true });
  const wall = map.placeBuilding("wall", { col: 6, row: 4 }, 60);
  const base = map.placeBuilding("technology", { col: 7, row: 4 });
  assert.ok(wall && base);
  advance(2_100);
  const observations = forces.tacticsSnapshot().events.filter(({ type }) => type === "target-observed");
  assert.ok(observations.some(({ targetId }) => targetId === wall.id));
  assert.ok(observations.every(({ targetId }) => targetId !== base.id));
  assert.ok(map.getBuilding(wall.cell).hp < 60);
  assert.equal(map.getBuilding(base.cell).hp, base.hp);
});

test("an observed tower remains the objective when a wall hides it and a clear approach still exists", () => {
  const { map, forces, advance } = lane({ encounter: true, detour: true });
  const tower = map.placeBuilding("tower", { col: 7, row: 4 }, 24);
  assert.ok(tower);
  advance(10);
  const wall = map.placeBuilding("wall", { col: 6, row: 4 }, R1.wall.hp);
  assert.ok(wall);
  advance(20);
  assert.equal(forces.tacticsSnapshot().units[0].currentActionTarget, tower.id);
  advance(4_000);
  assert.ok(map.getBuilding(tower.cell).hp < tower.hp);
  assert.equal(map.getBuilding(wall.cell).hp, wall.hp);
});

test("towers behind rock or beyond the shared sight radius are neither observed nor damaged", () => {
  for (const [obstacle, col] of [[[6, "#"], 7], [undefined, 10]]) {
    const { map, forces, advance } = lane({ encounter: true, obstacle });
    const tower = map.placeBuilding("tower", { col, row: 4 });
    assert.ok(tower);
    advance(3_200);
    assert.equal(map.getBuilding(tower.cell).hp, tower.hp);
    assert.ok(forces.tacticsSnapshot().events.every(({ targetId }) => targetId !== tower.id));
  }
});

test("first sight of the player preempts an unlocked patrol's structure approach", () => {
  const { map, forces, advance, setPlayer } = lane({ encounter: true });
  const tower = map.placeBuilding("tower", { col: 7, row: 4 });
  assert.ok(tower);
  advance(10);
  assert.equal(forces.tacticsSnapshot().units[0].currentActionTarget, tower.id);
  setPlayer(cellCenter({ col: 2, row: 4 }));
  advance(2_500);
  assert.equal(forces.enemies[0].aggroTargetId, R1.player.id);
  assert.equal(forces.tacticsSnapshot().units[0].currentActionTarget, R1.player.id);
  assert.equal(map.getBuilding(tower.cell).hp, tower.hp);
  assert.ok(forces.stats.playerHits > 0);
});

function parkedAtCenter(forces, cell) {
  const center = cellCenter(cell);
  const guard = forces.enemies.find(({ passive, point }) => passive && point.x === center.x && point.y === center.y);
  assert.ok(guard, `Expected a parked guard at ${cell.col}, ${cell.row}`);
  return guard;
}

function guardDistance(a, b) {
  return Math.hypot(a.point.x - b.point.x, a.point.y - b.point.y);
}

test("physical touch wakes the two-tile group without chaining, and weapon damage still raises the camp alarm", () => {
  const { forces, setPlayer, advance } = lane({ rallyWidth: 7, productionMs: 100 });
  advance(1_100);
  assert.equal(forces.camp.rally, 11);
  const touched = parkedAtCenter(forces, { col: 13, row: 4 });
  const boundary = parkedAtCenter(forces, { col: 11, row: 4 });
  const distant = parkedAtCenter(forces, { col: 10, row: 4 });
  const wakeRadius = 2 * TILE_SIZE;
  assert.equal(guardDistance(touched, boundary), wakeRadius);
  assert.ok(guardDistance(touched, distant) > wakeRadius);
  assert.ok(guardDistance(boundary, distant) <= wakeRadius);
  const expected = forces.enemies.filter((guard) => guardDistance(touched, guard) <= wakeRadius).map(({ id }) => id);

  const point = { x: touched.point.x + PLAYER_HALF_SIZE + touched.radius, y: touched.point.y };
  setPlayer({ ...point, x: point.x + 0.2 });
  advance(1_110);
  assert.ok(forces.enemies.every(({ passive }) => passive));
  assert.ok(forces.tacticsSnapshot().events.every(({ type }) => !type.startsWith("garrison-")));

  setPlayer(point);
  advance(1_120);
  assert.equal(touched.passive, false);
  assert.equal(touched.aggroTargetId, R1.player.id);
  assert.equal(boundary.passive, false);
  assert.equal(distant.passive, true);
  assert.deepEqual(forces.enemies.filter(({ passive }) => !passive).map(({ id }) => id), expected);
  const events = forces.tacticsSnapshot().events;
  assert.deepEqual(events.filter(({ type }) => type === "garrison-contact").map(({ enemyId }) => enemyId), [touched.id]);
  assert.deepEqual(events.find(({ type }) => type === "garrison-wake")?.members, expected);
  assert.equal(forces.camp.lastAlarmAt, undefined);
  assert.equal(forces.camp.passive, true);
  assert.equal(forces.camp.rally, forces.enemies.length - expected.length);
  forces.hitEnemy(distant.id, 1, 1_120, point);
  assert.equal(forces.camp.lastAlarmAt, 1_120);
  assert.equal(forces.camp.rally, 0);
  assert.ok(forces.enemies.every(({ passive }) => !passive));
});

test("a simultaneous touch wakes the union of both contact radii", () => {
  const { forces, advance } = lane({ rallyWidth: 7, productionMs: 100 });
  advance(1_100);
  const touched = parkedAtCenter(forces, { col: 13, row: 4 });
  const point = { x: touched.point.x - PLAYER_HALF_SIZE - touched.radius, y: touched.point.y };
  const contacts = forces.enemies.filter((guard) => boxDistance(guard.point, point, PLAYER_HALF_SIZE) <= guard.radius);
  assert.equal(contacts.length, 2);
  const [first, second] = contacts;
  const wakeRadius = 2 * TILE_SIZE;
  const firstRing = forces.enemies.filter((guard) => guardDistance(first, guard) <= wakeRadius);
  const secondRing = forces.enemies.filter((guard) => guardDistance(second, guard) <= wakeRadius);
  assert.ok(firstRing.some((guard) => !secondRing.includes(guard)));
  assert.ok(secondRing.some((guard) => !firstRing.includes(guard)));
  const expected = forces.enemies.filter((guard) => firstRing.includes(guard) || secondRing.includes(guard)).map(({ id }) => id);
  assert.equal(forces.touchGarrison(point, 1_110), true);
  assert.deepEqual(forces.enemies.filter(({ passive }) => !passive).map(({ id }) => id), expected);
  assert.deepEqual(forces.tacticsSnapshot().events.filter(({ type }) => type === "garrison-contact").map(({ enemyId }) => enemyId),
    contacts.map(({ id }) => id));
});

test("a nearby guard hears the alert through a wall and investigates the contact cell", () => {
  const layout = [
    "##################",
    "##################",
    "##################",
    "#########...######",
    "#..............S##",
    "#########.########",
    ...Array(26).fill("##################"),
  ];
  const map = new TerrainMap(layout, { autoMerge: false, towerPlacement: "dual", r2Base: true });
  const entry = { col: 9, row: 4 };
  const across = { col: 11, row: 4 };
  const detour = [{ col: 9, row: 3 }, { col: 10, row: 3 }, { col: 11, row: 3 }];
  const { forces, setPlayer, advance } = simulation(map, { col: 9, row: 6 }, entry, {
    ...FULL_THREATS["threat.base"], productionMs: 100, patrols: [],
    ai02: { encounters: [], rallyCells: [entry, ...detour, across], exitCells: [{ col: 8, row: 4 }, { col: 12, row: 4 }] },
  });
  advance(1_000);
  const touched = parkedAtCenter(forces, entry);
  const occluded = parkedAtCenter(forces, across);
  const diagonal = parkedAtCenter(forces, detour[2]);
  const initial = occluded.point;
  const wall = map.placeBuilding("wall", { col: 10, row: 4 }, R1.wall.hp);
  assert.ok(wall);
  const point = { x: touched.point.x, y: touched.point.y + PLAYER_HALF_SIZE + touched.radius };
  setPlayer(point);
  advance(1_010);

  assert.equal(touched.aggroTargetId, R1.player.id);
  assert.equal(occluded.passive, false);
  assert.equal(occluded.aggroTargetId, undefined);
  assert.equal(diagonal.passive, true);
  const investigation = { at: 1_010, by: touched.id, source: "contact", cell: entry };
  assert.deepEqual(forces.tacticsSnapshot().units.find(({ id }) => id === occluded.id)?.investigation, investigation);
  setPlayer(cellCenter({ col: 6, row: 4 }));
  advance(1_150);
  assert.deepEqual(occluded.investigation, investigation);
  assert.equal(occluded.aggroTargetId, undefined);
  assert.ok(occluded.point.y < initial.y);
  assert.ok(forces.tacticsSnapshot().events.every(({ type, enemyId }) => enemyId !== occluded.id
    || (type !== "permanent-aggro" && type !== "player-swing-started" && type !== "attack-hit")));
});

test("a locked active enemy can pass through sleeping reserves in a confined lane", () => {
  const { forces, setPlayer, advance } = lane({ encounter: true, rallyWidth: 7, productionMs: 500 });
  advance(4_000);
  const [attacker, ...sleepers] = forces.enemies;
  assert.equal(sleepers.length, 8);
  setPlayer(cellCenter({ col: 7, row: 4 }));
  advance(4_010);
  assert.equal(attacker.aggroTargetId, R1.player.id);
  setPlayer(cellCenter({ col: 19, row: 4 }));
  advance(12_000);
  assert.ok(worldToCell(attacker.point.x, attacker.point.y).col >= 18);
  assert.ok(sleepers.every(({ passive }) => passive));
  assert.equal(forces.camp.lastAlarmAt, undefined);
});

test("a compacted seven-tile rally forms a real fifty-member raid and drains through its doors", () => {
  const { forces, map, advance } = lane({ rallyWidth: 7, productionMs: 100 });
  advance(4_900);
  const parked = new Map();
  assert.equal(forces.camp.rally, 49);
  for (const { id, point, passive } of forces.enemies) {
    const cell = worldToCell(point.x, point.y);
    assert.ok(passive && map.isWalkable(cell));
    const members = parked.get(cell.col) ?? new Set();
    members.add(id);
    parked.set(cell.col, members);
  }
  assert.ok([...parked.values()].some(({ size }) => size > R1.enemy.cellCapacity));
  assert.ok([...parked.values()].every(({ size }) => size <= 8));
  advance(5_000);
  const [raid] = forces.raidSnapshot();
  assert.equal(raid.formedAt, 5_000);
  assert.equal(new Set(raid.memberIds).size, 50);
  advance(20_000);
  const [settled] = forces.raidSnapshot();
  assert.equal(settled.exitedIds.length, 50, JSON.stringify(settled.insideReasons));
  assert.equal(settled.insideIds.length, 0);
});

for (const [seed, threat, deadline] of [[12, "threat.base", 84_000], [38, "threat.high", 84_000]]) {
  test(`seed ${seed} on ${threat} retains normal production and fifty physical raid exits`, () => {
    const world = createFullWorld(seed, threat);
    const { forces, advance } = simulation(world.map, world.camp, world.entry, {
      ...world.pressure, ai02: { encounters: world.encounters, rallyCells: world.rallyCells, exitCells: world.exitCells },
    });
    const formation = 50 * world.pressure.productionMs;
    advance(formation - R1.stepMs);
    assert.equal(forces.camp.rally, 49);
    const parked = Map.groupBy(forces.enemies.filter(({ passive }) => passive), ({ point }) => {
      const { col, row } = worldToCell(point.x, point.y);
      return `${col},${row}`;
    });
    if (threat === "threat.base") assert.ok([...parked.values()].some(({ length }) => length > 1));
    else {
      const heavySlots = [...parked.values()].filter((units) => units.some(({ kind }) => kind === "heavy"));
      assert.ok(heavySlots.length > 0);
      assert.ok(heavySlots.every(({ length }) => length === 1));
    }
    advance(formation);
    const [raid] = forces.raidSnapshot();
    assert.equal(forces.camp.firstSpawnAt, world.pressure.productionMs);
    assert.equal(raid.formedAt, formation);
    assert.equal(new Set(raid.memberIds).size, 50);
    advance(deadline);
    const [settled] = forces.raidSnapshot();
    assert.equal(settled.exitedIds.length, 50, JSON.stringify(settled.insideReasons));
    assert.equal(settled.collapsedIds.length, 0);
    assert.equal(settled.defeatedIds.length, 0);
  });
}
