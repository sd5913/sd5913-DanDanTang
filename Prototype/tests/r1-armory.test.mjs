import assert from "node:assert/strict";
import test from "node:test";
import { cellCenter, Player, TILE_SIZE } from "../src/player.ts";
import { R1Armory } from "../src/r1-armory.ts";
import { R1 } from "../src/r1-config.ts";
import { TerrainMap } from "../src/terrain.ts";

const cell = (col, row = 5) => ({ col, row });
const point = (col, row = 5) => cellCenter(cell(col, row));
const origin = point(2);
const body = (id, col, row = 5, radius = 3) =>
  ({ id, point: point(col, row), hp: 6, radius, kind: "soldier" });

function terrain(changes = [], towerPlacement = "soil") {
  const layout = Array.from({ length: 32 }, (_, row) =>
    Array.from({ length: 24 }, (_, col) => row === 0 || row === 31 || col === 0 || col === 23 ? "#" : "."));
  layout[5][2] = "S";
  for (const [col, row, marker] of changes) layout[row][col] = marker;
  return new TerrainMap(layout.map((row) => row.join("")), { towerPlacement, autoMerge: false });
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
  armory.settleSalvage(due);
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

test("dual-surface placement shares price and rechecks live occupancy without closing the road", () => {
  const map = terrain([[5, 5, "+"], [10, 5, "#"], [9, 5, "~"]], "dual");
  const armory = new R1Armory(map);
  const natural = cell(7);
  const opened = cell(5);
  const battle = targets();
  assert.equal(armory.build("tower", natural, origin, true, [], 0), "insufficient-gold");
  for (let shot = 0; shot < 5; shot += 1) armory.fire(shot * 200, origin, point(5), battle);
  assert.equal(map.getCell(opened).terrain, "empty");
  assert.equal(armory.ledger.mining, R1.economy.soilGold);
  fund(armory);
  const before = armory.gold;
  const navBefore = map.navigationRevision;
  const revision = map.revision;
  assert.equal(armory.placement("tower", natural, origin, true, []), undefined);
  const edgeEnemy = { ...body(1, 8), point: { x: 8 * TILE_SIZE + 0.5, y: point(8).y } };
  assert.equal(armory.build("tower", natural, origin, true, [edgeEnemy], 900), "occupied");
  assert.equal(armory.build("tower", natural, origin, false, [], 900), "not-visible");
  assert.equal(armory.build("tower", cell(9), origin, true, [], 900), "invalid-terrain");
  assert.equal(armory.build("tower", cell(10), origin, true, [], 900), "invalid-terrain");
  assert.equal(armory.build("tower", cell(-1), origin, true, [], 900), "out-of-bounds");
  assert.equal(armory.build("tower", cell(3), { ...origin, x: 3 * TILE_SIZE - 0.5 }, true, [], 900), "occupied");
  assert.equal(armory.build("wall", natural, origin, true, [], 900), "too-far");
  assert.equal(armory.gold, before);
  assert.equal(map.revision, revision);

  assert.equal(armory.build("tower", natural, origin, true, [], 900), undefined);
  assert.equal(armory.build("tower", opened, origin, true, [], 900), undefined);
  assert.equal(armory.build("tower", natural, origin, true, [], 900), "occupied");
  assert.equal(armory.build("wall", opened, point(4), true, [], 900), "occupied");
  for (const site of [natural, opened]) {
    const tower = map.getBuilding(site);
    assert.equal(tower.hp, R1.tower.hp);
    assert.equal(map.getCell(site).buildingId, tower.id);
    assert.equal(map.getCell(site).terrain, "empty");
    assert.equal(map.getAttackableBuilding(site).id, tower.id);
    assert.ok(map.isGroundTower(tower));
    assert.ok(map.isWalkable(site));
  }
  assert.equal(armory.gold, before - R1.tower.cost * 2);
  assert.equal(map.navigationRevision, navBefore);
  assert.equal(map.revision, revision + 2);
  const player = new Player(cell(4));
  for (let elapsed = 0; elapsed < 1_000; elapsed += 10) player.move(1, 0, 10, map);
  assert.ok(player.cell.col > natural.col, "real continuous movement crosses both occupied ground cells");
  assert.equal(armory.ledger.mining, R1.economy.soilGold);
});

test("aligned ground towers and full friendly wall are transparent to both ground tower shots", () => {
  const map = terrain([[8, 5, "~"]], "dual");
  const first = cell(5);
  const second = cell(6);
  const wall = cell(7);
  map.placeBuilding("tower", first, R1.tower.hp);
  map.placeBuilding("tower", second, R1.tower.hp);
  map.placeBuilding("wall", wall, R1.wall.hp);
  const armory = new R1Armory(map);
  const enemy = body(1, 9);
  const battle = targets([enemy]);
  for (const site of [first, second]) {
    const [coverage] = armory.towerPreview(site);
    assert.deepEqual(armory.towerOrigins(site).map(({ origin }) => origin), [cellCenter(site)]);
    assert.deepEqual(coverage[0], cellCenter(site));
    assert.ok(coverage.some((point) => point.x > enemy.point.x && point.y === enemy.point.y));
  }
  armory.stepTowers(100, battle);
  assert.deepEqual(battle.hits, Array(2).fill({ id: 1, damage: R1.tower.damage, at: 100 }));
  assert.deepEqual(armory.shots.map(({ from }) => from), [cellCenter(first), cellCenter(second)]);
  assert.equal(map.getBuilding(wall).hp, R1.wall.hp);

  armory.fire(200, origin, point(9), battle);
  assert.equal(armory.shots.at(-1).hit, "blocked");
  assert.equal(armory.shots.at(-1).to.x, wall.col * TILE_SIZE);
  map.removeBuilding(wall);
  armory.fire(400, origin, point(9), battle);
  assert.equal(armory.shots.at(-1).hit, "enemy");
  assert.equal(map.getBuilding(first).hp, R1.tower.hp);
  assert.equal(map.getBuilding(second).hp, R1.tower.hp);
});

test("a ground tower center can hit an overlapping enemy but adjacent soil and rock screen other targets", () => {
  for (const blocker of ["+", "#"]) {
    const map = terrain([[6, 5, blocker]], "dual");
    const site = cell(5);
    map.placeBuilding("tower", site, R1.tower.hp);
    const armory = new R1Armory(map);
    const behindBlocker = targets([body(1, 7)]);
    armory.stepTowers(100, behindBlocker);
    assert.deepEqual(behindBlocker.hits, []);
    assert.ok(armory.towerPreview(site)[0].every((point) =>
      point.y !== cellCenter(site).y || point.x < 6 * TILE_SIZE));

    const overlap = targets([body(3, 5), body(2, 5)]);
    armory.stepTowers(200, overlap);
    assert.deepEqual(overlap.hits, [{ id: 2, damage: R1.tower.damage, at: 200 }]);
    const shot = armory.shots.at(-1);
    assert.deepEqual(shot.from, cellCenter(site));
    assert.deepEqual(shot.to, shot.from);
  }
});

test("ground dismantling never refunds a lethal hit on the due step", () => {
  const map = terrain([], "dual");
  const armory = new R1Armory(map);
  const site = cell(4);
  const navBefore = map.navigationRevision;
  fund(armory);
  assert.equal(armory.build("tower", site, origin, true, [], 0), undefined);
  assert.equal(armory.build("salvage", site, point(3), true, [], 100), undefined);
  assert.equal(armory.build("salvage", site, point(3), true, [], 110), "dismantling");
  const { id, dismantlesAt } = map.getBuilding(site);
  armory.advance(dismantlesAt);
  assert.equal(map.getAttackableBuilding(site).id, id);
  assert.equal(map.damageBuilding(site, id, R1.tower.hp - 2).hp, 2);
  assert.equal(map.damageBuilding(site, id, 2).destroyed, true);
  assert.equal(map.damageBuilding(site, id, 2), undefined);
  armory.settleSalvage(dismantlesAt);
  armory.settleSalvage(dismantlesAt + 20);
  assert.equal(armory.ledger.refunds, 0);
  assert.equal(armory.ledger.mining, 0);
  assert.equal(armory.ledger.kills, 10 * R1.economy.killGold);
  assert.equal(map.getCell(site).terrain, "empty");
  assert.equal(map.getCell(site).buildingId, null);
  assert.equal(map.navigationRevision, navBefore);
});

test("normal ground dismantling refunds once, locks redeployment, and can be cancelled on termination", () => {
  const map = terrain([], "dual");
  const armory = new R1Armory(map);
  const site = cell(4);
  const navBefore = map.navigationRevision;
  fund(armory, 20);
  assert.equal(armory.build("tower", site, origin, true, [], 0), undefined);
  assert.equal(armory.build("salvage", site, point(4), true, [], 200), "too-far");
  assert.equal(armory.build("salvage", site, point(3), true, [], 200), undefined);
  const due = map.getBuilding(site).dismantlesAt;
  const battle = targets([body(1, 5)]);
  armory.stepTowers(due, battle);
  assert.deepEqual(battle.hits, []);
  armory.settleSalvage(due);
  armory.settleSalvage(due + 10);
  assert.equal(armory.ledger.refunds, R1.salvage.refund);
  assert.equal(map.getCell(site).terrain, "empty");
  assert.equal(map.getCell(site).buildingId, null);
  assert.equal(armory.build("tower", site, origin, true, [], due), "redeploying");
  const next = due + R1.salvage.redeployMs;
  armory.advance(next);
  assert.equal(armory.build("tower", site, origin, true, [], next), undefined);
  armory.stepTowers(next, battle);
  assert.deepEqual(battle.hits, []);
  armory.stepTowers(next + R1.tower.intervalMs, battle);
  assert.equal(battle.hits.length, 1);
  armory.build("salvage", site, point(3), true, [], next + 600);
  armory.cancelSalvage();
  armory.settleSalvage(next + 1_000);
  assert.equal(map.getBuilding(site).dismantlesAt, undefined);
  assert.equal(map.navigationRevision, navBefore);
  assert.equal(armory.ledger.refunds, R1.salvage.refund);
});
