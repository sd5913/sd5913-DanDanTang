import assert from "node:assert/strict";
import test from "node:test";
import { cellCenter, TILE_SIZE } from "../src/player.ts";
import { R1Armory } from "../src/r1-armory.ts";
import { R1 } from "../src/r1-config.ts";
import { TerrainMap } from "../src/terrain.ts";

const cell = (col, row = 5) => ({ col, row });
const point = (col, row = 5) => cellCenter(cell(col, row));
const origin = point(2);
const body = (id, col, row = 5, radius = 3) =>
  ({ id, point: point(col, row), hp: 6, radius, kind: "soldier" });

function terrain(changes = []) {
  const layout = Array.from({ length: 32 }, (_, row) =>
    Array.from({ length: 24 }, (_, col) => row === 0 || row === 31 || col === 0 || col === 23 ? "#" : "."));
  layout[5][2] = "S";
  for (const [col, row, marker] of changes) layout[row][col] = marker;
  return new TerrainMap(layout.map((row) => row.join("")), { towerPlacement: "soil", autoMerge: false });
}

function targets(enemies = [], camp = { hp: 0, cell: cell(13) }) {
  const hits = [];
  return {
    enemies, camp, hits,
    hitEnemy: (id, damage, at) => hits.push({ id, damage, at }),
    hitCamp: (damage, at) => hits.push({ id: "camp", damage, at }),
  };
}

function fund(armory, count = 10) {
  // Simulate the verified death callbacks separately from the placement test.
  for (let index = 0; index < count; index += 1) armory.creditKill(100 + index);
}

test("remote hand firing preserves four partial hits and rewards the fifth exactly once", () => {
  const map = terrain([[5, 5, "+"], [6, 5, "+"]]);
  const armory = new R1Armory(map);
  const battle = targets();
  for (let i = 0; i < 4; i += 1) armory.fire(i * 200, origin, point(6), battle);
  assert.equal(map.getCell(cell(5)).hp, 1);
  assert.equal(map.getCell(cell(6)).hp, 5);
  assert.equal(armory.gold, 0);

  armory.fire(800, origin, point(2, 7), battle);
  assert.equal(armory.shots.at(-1).hit, "miss");
  assert.equal(map.getCell(cell(5)).hp, 1);
  assert.equal(armory.gold, 0);
  armory.fire(1_000, point(4, 5), point(6), battle);
  assert.equal(map.getCell(cell(5)).terrain, "empty");
  assert.equal(map.getCell(cell(6)).hp, 5);
  assert.equal(armory.gold, R1.economy.soilGold);
  assert.equal(armory.firstMiningAt, 1_000);
  armory.fire(1_200, origin, point(6), battle);
  assert.equal(map.getCell(cell(6)).hp, 4);
  assert.equal(armory.ledger.mining, R1.economy.soilGold);
});

test("pistol continuously resolves the first real body with its ray ending at the contact", () => {
  const map = terrain([[7, 5, "+"]]);
  const armory = new R1Armory(map);
  const enemy = body(4, 4);
  const battle = targets([body(3, 6), enemy, body(5, 8)]);
  armory.fire(0, origin, point(10), battle);
  assert.deepEqual(battle.hits, [{ id: 4, damage: R1.pistol.damage, at: 0 }]);
  const shot = armory.shots.at(-1);
  assert.equal(shot.hit, "enemy");
  assert.equal(shot.to.x, enemy.point.x - enemy.radius);
  assert.equal(shot.to.y, enemy.point.y);
  assert.equal(map.getCell(cell(7)).hp, 5);
});

test("pistol crosses water and protects friendly walls, soil bases, and rock", () => {
  const map = terrain([[3, 5, "~"], [7, 5, "+"], [6, 6, "#"]]);
  const armory = new R1Armory(map);
  const wall = map.placeBuilding("wall", cell(5), R1.wall.hp);
  assert.ok(wall);
  const battle = targets([body(1, 6)]);
  armory.fire(0, origin, point(7), battle);
  assert.equal(armory.shots.at(-1).hit, "blocked");
  assert.equal(armory.shots.at(-1).to.x, 5 * TILE_SIZE);
  assert.equal(map.getBuilding(cell(5)).hp, R1.wall.hp);
  assert.equal(battle.hits.length, 0);
  assert.deepEqual(armory.pistolPreview(origin, point(7)), armory.shots.at(-1).to);

  map.removeBuilding(cell(5), wall.id);
  armory.fire(200, origin, point(7), battle);
  assert.deepEqual(battle.hits, [{ id: 1, damage: R1.pistol.damage, at: 200 }]);
  assert.ok(map.placeBuilding("tower", cell(7)));
  armory.fire(400, origin, point(7), targets());
  assert.equal(armory.shots.at(-1).hit, "blocked");
  assert.equal(map.getCell(cell(7)).hp, 5);
  armory.fire(600, point(6, 7), point(6, 4), targets());
  assert.equal(armory.shots.at(-1).hit, "blocked");
  assert.equal(armory.gold, 0);
});

test("camp uses its first visible solid tile and farther targets never intercept it", () => {
  const map = terrain([[5, 5, "+"], [7, 5, "#"]]);
  const armory = new R1Armory(map);
  const battle = targets([body(6, 8)], { hp: 12, cell: cell(7) });
  armory.fire(0, origin, point(10), battle);
  assert.equal(map.getCell(cell(5)).hp, 4);
  assert.equal(battle.hits.length, 0);
  assert.ok(map.applyProjectileDamage(cell(5), 99).cleared);
  armory.fire(200, origin, point(10), battle);
  assert.deepEqual(battle.hits, [{ id: "camp", damage: R1.pistol.damage, at: 200 }]);
  assert.equal(armory.shots.at(-1).to.x, 7 * TILE_SIZE);
  assert.equal(armory.gold, 0, "direct map state changes cannot mint gold");
});

test("manual and empty-magazine reloads and click spamming all obey pistol clocks", () => {
  const armory = new R1Armory(terrain());
  const battle = targets();
  armory.fire(0, origin, origin, battle);
  assert.equal(armory.pistolFires, 0);
  armory.fire(0, origin, point(6), battle);
  armory.fire(20, origin, point(6), battle);
  assert.equal(armory.ammo, R1.pistol.magazine - 1);
  armory.reload(30);
  armory.fire(31, origin, point(6), battle);
  assert.equal(armory.pistolFires, 1);
  const now = 30 + R1.pistol.reloadMs;
  for (let shot = 0; shot < R1.pistol.magazine; shot += 1) {
    armory.fire(now + shot * R1.pistol.intervalMs, origin, point(6), battle);
  }
  assert.equal(armory.ammo, 0);
  assert.ok(armory.reloadUntil > now);
  const end = armory.reloadUntil;
  armory.advance(end - 1);
  assert.equal(armory.ammo, 0);
  armory.advance(end);
  assert.equal(armory.ammo, R1.pistol.magazine);
  assert.equal(armory.reloadUntil, 0);
});

test("direct purchases share live validation, body cross-boundary occupancy, and exact accounting", () => {
  const map = terrain([[7, 5, "+"], [8, 5, "+"], [9, 5, "2"], [10, 5, "#"]]);
  const armory = new R1Armory(map);
  assert.equal(armory.build("tower", cell(7), origin, true, [], 100), "insufficient-gold");
  fund(armory, 10);
  armory.creditKill(100);
  assert.equal(armory.gold, 10 * R1.economy.killGold);
  const initial = armory.gold;
  assert.equal(armory.build("tower", cell(7), origin, false, [], 100), "not-visible");
  assert.equal(armory.build("wall", cell(6), origin, true, [], 100), "too-far");
  assert.equal(armory.build("tower", cell(10), origin, true, [], 100), "invalid-terrain");
  const edgeBody = { ...body(1, 4), point: { x: 4 * TILE_SIZE + 0.5, y: point(4).y }, radius: 3 };
  assert.equal(armory.build("wall", cell(3), origin, true, [edgeBody], 100), "occupied");
  assert.equal(armory.build("wall", cell(2), origin, true, [], 100), "too-far");
  assert.equal(armory.gold, initial);

  assert.equal(armory.placement("tower", cell(7), origin, true, []), undefined);
  assert.equal(armory.build("tower", cell(7), origin, true, [], 100), undefined);
  assert.equal(map.getCell(cell(7)).hp, 5);
  assert.equal(map.isWalkable(cell(7)), false);
  assert.equal(map.getAttackableBuilding(cell(7)), undefined);
  assert.equal(armory.placement("wall", cell(3, 6), origin, true, []), undefined);
  assert.equal(armory.build("wall", cell(3, 6), origin, true, [], 110), undefined);
  assert.equal(map.getBuilding(cell(3, 6)).hp, R1.wall.hp);
  assert.equal(armory.ledger.spending, R1.tower.cost + R1.wall.cost);
  assert.equal(armory.gold, 0);
});

test("pending dismantling keeps partial soil safe, refunds once, and preserves a redeploy clock", () => {
  const map = terrain([[5, 5, "+"]]);
  const armory = new R1Armory(map);
  const tower = cell(5);
  fund(armory);
  assert.equal(map.applyProjectileDamage(tower, 2).hp, 3);
  assert.equal(armory.build("tower", tower, origin, true, [], 0), undefined);
  assert.equal(armory.build("salvage", tower, origin, true, [], 300), "too-far");
  assert.equal(armory.build("salvage", tower, point(4), true, [], 300), undefined);
  const due = 300 + R1.salvage.durationMs;
  assert.equal(map.getBuilding(tower).dismantlesAt, due);
  armory.fire(310, origin, point(6), targets());
  assert.equal(map.getCell(tower).hp, 3);
  assert.equal(armory.ledger.refunds, 0);
  armory.advance(due);
  assert.equal(map.getBuilding(tower), undefined);
  assert.equal(map.getCell(tower).hp, 3);
  assert.equal(map.isWalkable(tower), false);
  assert.equal(armory.ledger.refunds, R1.salvage.refund);
  assert.equal(armory.build("tower", tower, origin, true, [], due), "redeploying");

  const next = due + R1.salvage.redeployMs;
  armory.advance(next);
  assert.equal(armory.ledger.refunds, R1.salvage.refund);
  assert.equal(armory.build("tower", tower, origin, true, [], next), undefined);
  const battle = targets([body(1, 7)]);
  armory.stepTowers(next, battle);
  assert.equal(battle.hits.length, 0);
  armory.stepTowers(next + R1.tower.intervalMs, battle);
  assert.equal(battle.hits.length, 1);
});

test("mounted tower previews and shots start from the same exposed edge and cross an intact friendly wall", () => {
  const map = terrain([[5, 5, "+"], [7, 5, "~"], [5, 4, "#"], [5, 6, "#"], [4, 5, "#"]]);
  const pad = cell(5);
  assert.ok(map.placeBuilding("tower", pad));
  assert.ok(map.placeBuilding("wall", cell(6), R1.wall.hp));
  const armory = new R1Armory(map);
  const enemy = body(8, 8);
  const battle = targets([body(1, 9), enemy]);
  const [preview] = armory.towerPreview(pad);
  assert.equal(armory.towerPreview(pad).length, 1);
  assert.ok(preview.some(point => point.x > enemy.point.x));
  armory.stepTowers(10, battle);
  assert.deepEqual(battle.hits, [{ id: 8, damage: R1.tower.damage, at: 10 }]);
  const shot = armory.shots.at(-1);
  assert.deepEqual(shot.from, preview[0]);
  assert.equal(shot.to.x, enemy.point.x - enemy.radius);
  assert.equal(map.getBuilding(cell(6)).hp, R1.wall.hp);
  assert.equal(armory.firstTowerHitAt, 10);
});

test("the side muzzle cannot target through another soil tile or a rock corner", () => {
  for (const marker of ["+", "#"]) {
    const map = terrain([[5, 5, "+"], [7, 5, marker], [5, 4, "#"], [5, 6, "#"], [4, 5, "#"]]);
    assert.ok(map.placeBuilding("tower", cell(5)));
    assert.ok(map.placeBuilding("wall", cell(6), R1.wall.hp));
    const armory = new R1Armory(map);
    const battle = targets([body(1, 8)]);
    armory.stepTowers(100, battle);
    assert.equal(battle.hits.length, 0);
    assert.equal(armory.towerHits, 0);
  }
});
