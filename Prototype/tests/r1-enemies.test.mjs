import assert from "node:assert/strict";
import test from "node:test";
import { boxDistance } from "../src/enemy-contact.ts";
import { cellCenter, PLAYER_HALF_SIZE, TILE_SIZE, worldToCell } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { createR1World, R1_CAMP, R1_ENTRY } from "../src/r1-world.ts";
import { TerrainMap } from "../src/terrain.ts";

const wallCell = { col: 20, row: 92 };
const nearSpawn = { col: 19, row: 92 };

function fixture({ wallHp, player = cellCenter(nearSpawn), seed = 12, step = 25, onCampDestroyed } = {}) {
  const { map } = createR1World(seed);
  if (wallHp !== undefined) assert.ok(map.placeBuilding("wall", wallCell, wallHp));
  const battle = new R1Enemies(map, R1_CAMP, R1_ENTRY, map.spawn, onCampDestroyed);
  return timeline(map, battle, player, step);
}

function timeline(map, battle, initialPlayer, step = 25) {
  let now = 0;
  let player = initialPlayer;
  const playerHits = [];
  const advance = (time) => {
    while (now < time) {
      const delta = Math.min(step, time - now);
      now += delta;
      battle.update(now, delta, player, (damage, at) => playerHits.push({ damage, at }));
    }
  };
  return {
    map, battle, playerHits, advance,
    get now() { return now; },
    movePlayer(point) { player = point; },
    waitFor(predicate, limitMs) {
      const limit = now + limitMs;
      while (!predicate() && now < limit) advance(now + step);
      assert.ok(predicate(), "Expected battle condition at " + String(now));
    },
  };
}

function attackers(battle) {
  return battle.enemies.filter((enemy) => enemy.stance === "wall");
}

test("camp naturally wakes, rallies visible bodies, and continues production after dispatch", () => {
  const run = fixture({ wallHp: 60 });
  const { battle } = run;
  run.advance(R1.camp.sleepMs - 25);
  assert.equal(battle.camp.phase, "sleeping");
  assert.equal(battle.enemies.length, 0);
  run.advance(R1.camp.sleepMs);
  assert.equal(battle.camp.phase, "rallying");
  run.advance(R1.camp.sleepMs + R1.camp.productionMs * (R1.camp.rallySize - 1));
  assert.equal(battle.camp.rally, R1.camp.rallySize - 1);
  assert.equal(battle.camp.departed, 0);
  assert.ok(battle.enemies.every((enemy) => enemy.stance === "rally"));
  run.advance(R1.camp.sleepMs + R1.camp.productionMs * R1.camp.rallySize);
  assert.equal(battle.camp.departed, R1.camp.rallySize);
  assert.equal(battle.camp.phase, "departing");
  assert.equal(battle.camp.firstSpawnAt, R1.camp.sleepMs + R1.camp.productionMs);
  assert.equal(battle.camp.firstDepartureAt, run.now);
  run.advance(run.now + R1.camp.productionMs);
  assert.equal(battle.camp.phase, "departing");
  assert.equal(battle.camp.rally, 1);
  assert.equal(battle.enemies.length, R1.camp.rallySize + 1);
});

test("camp damage awakens and dispatches guards, and striking a rallying unit releases it early", () => {
  const guard = fixture();
  guard.battle.hitCamp(3, guard.now);
  guard.advance(50);
  assert.equal(guard.battle.camp.wakeAt, 0);
  assert.equal(guard.battle.camp.hp, R1.camp.hp - 3);
  assert.equal(guard.battle.camp.departed, R1.camp.earlyGuardSize);

  const rally = fixture();
  rally.advance(R1.camp.sleepMs + R1.camp.productionMs * 2);
  const [first, second] = rally.battle.enemies;
  assert.equal(first.stance, "rally");
  assert.equal(second.stance, "rally");
  assert.equal(rally.battle.hitEnemy(first.id, first.hp, rally.now), true);
  assert.equal(rally.battle.hitEnemy(first.id, first.hp, rally.now), false);
  assert.equal(rally.battle.stats.killed, 1);
  assert.equal(rally.battle.camp.departed, 1);
  assert.equal(second.deployed, true);
});

test("destroying a camp cancels production, emits one event, and leaves living soldiers active", () => {
  const notices = [];
  const run = fixture({ onCampDestroyed: (event) => {
    notices.push({ event, phase: run.battle.camp.phase, rally: run.battle.camp.rally });
  } });
  const { battle } = run;
  run.advance(R1.camp.sleepMs + R1.camp.productionMs * 2);
  const first = battle.enemies[0];
  const before = first.point;
  battle.hitCamp(R1.camp.hp, run.now);
  assert.equal(battle.camp.phase, "destroyed");
  assert.equal(battle.stats.campDestroyedAt, run.now);
  battle.hitCamp(3, run.now);
  assert.deepEqual(notices, [{ event: { type: "camp-destroyed", at: run.now, cell: R1_CAMP }, phase: "destroyed", rally: 0 }]);
  assert.equal(battle.camp.rally, 0);
  assert.equal(battle.stats.spawned, 2);
  run.advance(run.now + R1.camp.productionMs * 7);
  assert.equal(battle.stats.spawned, 2);
  assert.equal(battle.enemies.length, 2);
  assert.notDeepEqual(first.point, before);
  assert.ok(run.playerHits.length > 0);
});

test("the live population cap preserves existing units and birth strength is fixed per enemy", () => {
  const run = fixture();
  run.advance(110_000);
  const { battle } = run;
  assert.equal(battle.enemies.length, R1.camp.activeLimit);
  const ids = battle.enemies.map(({ id }) => id);
  const spawned = battle.stats.spawned;
  run.advance(112_000);
  assert.equal(battle.stats.spawned, spawned);
  assert.deepEqual(battle.enemies.map(({ id }) => id), ids);
  assert.ok(battle.enemies.every(({ kind, hp }) => kind === "soldier" && hp === R1.enemy.soldier.hp));

  for (const { id, hp } of battle.enemies.slice(0, R1.camp.heavyEvery)) battle.hitEnemy(id, hp, run.now);
  run.advance(run.now + R1.camp.productionMs * (R1.camp.heavyEvery + 2));
  const heavy = battle.enemies.find(({ kind }) => kind === "heavy");
  assert.ok(heavy);
  assert.equal(heavy.hp, R1.enemy.heavy.hp);
  assert.equal(heavy.radius, R1.enemy.heavy.radius);
  assert.equal(heavy.id % R1.camp.heavyEvery, 0);
  assert.ok(battle.enemies.length <= R1.camp.activeLimit);
});

test("a complete frontage holds four separated attackers, rear soldiers wait and replace a casualty", () => {
  const run = fixture({ wallHp: 400 });
  const { map, battle } = run;
  run.waitFor(() => battle.stats.wallAttackers === R1.enemy.cellCapacity && battle.camp.departed >= 6, 75_000);
  const front = attackers(battle);
  const candidates = battle.enemies.filter(({ deployed, stance }) => deployed && stance !== "wall");
  assert.ok(candidates.length >= 2);
  assert.ok(candidates.every(({ lastAttackAt }) => lastAttackAt === undefined));
  const old = battle.stats.wallHits;
  run.advance(run.now + R1.enemy.wallAttackMs);
  assert.equal(battle.stats.wallHits - old, front.length);
  for (const enemy of front) {
    assert.equal(worldToCell(enemy.point.x, enemy.point.y).col, wallCell.col + 1);
    assert.ok(boxDistance(enemy.point, cellCenter(wallCell), TILE_SIZE / 2) - enemy.radius <= R1.enemy.attackRange);
    assert.ok(front.filter((other) => other !== enemy).every((other) =>
      Math.hypot(enemy.point.x - other.point.x, enemy.point.y - other.point.y) >= enemy.radius + other.radius - 0.001));
  }
  const before = new Set(front.map(({ id }) => id));
  assert.equal(battle.hitEnemy(front[1].id, front[1].hp, run.now), true);
  run.waitFor(() => attackers(battle).some(({ id }) => !before.has(id)), 3_000);
  assert.ok(map.getBuilding(wallCell).hp > 0);
  assert.equal(run.playerHits.length, 0);
});

test("one, three and four actual attackers add damage on a cycle at different simulation step sizes", () => {
  for (const keep of [1, 3, 4]) {
    for (const step of [16, 43]) {
      const run = fixture({ wallHp: 400, step });
      const { map, battle } = run;
      run.waitFor(() => battle.camp.departed >= R1.camp.rallySize, 70_000);
      battle.hitCamp(R1.camp.hp, run.now);
      for (const enemy of battle.enemies.slice(keep)) battle.hitEnemy(enemy.id, enemy.hp, run.now);
      run.waitFor(() => attackers(battle).length === keep, 10_000);
      const hp = map.getBuilding(wallCell).hp;
      const hits = battle.stats.wallHits;
      run.advance(run.now + 3 * R1.enemy.wallAttackMs);
      assert.equal(battle.stats.wallHits - hits, keep * 3);
      assert.equal(hp - map.getBuilding(wallCell).hp, keep * 3 * R1.enemy.soldier.wallDamage);
    }
  }
});

test("W60 breaches after thirty actual hits, surviving enemies enter and physically attack the player", () => {
  const run = fixture({ wallHp: R1.wall.hp });
  const { map, battle } = run;
  run.waitFor(() => battle.stats.firstBreachAt !== undefined, 80_000);
  const { wallDamage, wallHits, spawned, killed } = battle.stats;
  assert.equal(wallDamage, R1.wall.hp);
  assert.equal(wallHits, R1.wall.hp / R1.enemy.soldier.wallDamage);
  assert.equal(killed, 0);
  assert.equal(battle.enemies.length, spawned);
  assert.equal(map.isWalkable(wallCell), true);
  assert.equal(run.playerHits.length, 0);
  run.waitFor(() => run.playerHits.length > 0, 2_000);
  const touching = battle.enemies.filter((enemy) => enemy.stance === "player");
  const player = cellCenter(nearSpawn);
  assert.ok(touching.length > 0);
  for (const enemy of touching) {
    assert.ok(boxDistance(enemy.point, player, PLAYER_HALF_SIZE) - enemy.radius <= R1.enemy.attackRange + 0.001);
  }
  assert.ok(battle.stats.pathSearches >= 3);
});

test("an uncovered bypass routes around a wall instead of passively damaging it", () => {
  const rows = Array.from({ length: 32 }, (_, row) => {
    if (row === 15) return "#S........#";
    if (row === 16) return "##........#";
    return "###########";
  });
  const map = new TerrainMap(rows, { autoMerge: false, towerPlacement: "soil" });
  const cell = { col: 4, row: 15 };
  assert.ok(map.placeBuilding("wall", cell, 60));
  const battle = new R1Enemies(map, { col: 10, row: 15 }, { col: 9, row: 15 }, map.spawn);
  const run = timeline(map, battle, cellCenter(map.spawn));
  battle.hitCamp(3, 0);
  run.waitFor(() => run.playerHits.length > 0, 12_000);
  assert.equal(battle.stats.wallHits, 0);
  assert.equal(map.getBuilding(cell).hp, 60);
});

test("unseen player positions leave the known activity route unchanged until a physical target is detected", () => {
  function hiddenPlayer(column) {
    const rows = Array.from({ length: 32 }, (_, row) => {
      if (row === 15) return "#S........#";
      if (row === 17) return "#.........#";
      return "###########";
    });
    const map = new TerrainMap(rows, { autoMerge: false, towerPlacement: "soil" });
    const battle = new R1Enemies(map, { col: 10, row: 15 }, { col: 9, row: 15 }, map.spawn);
    const run = timeline(map, battle, cellCenter({ col: column, row: 17 }));
    battle.hitCamp(3, 0);
    run.advance(R1.camp.productionMs * 3);
    return run;
  }
  const floor = hiddenPlayer(2);
  const side = hiddenPlayer(8);
  assert.deepEqual(floor.battle.enemies.map(({ point }) => point), side.battle.enemies.map(({ point }) => point));
  assert.equal(floor.playerHits.length, 0);
  assert.equal(side.playerHits.length, 0);
  floor.movePlayer(cellCenter(floor.map.spawn));
  floor.waitFor(() => floor.playerHits.length > 0, 10_000);
});

const towerCell = { col: 4, row: 15 };
const laneWall = { col: 5, row: 15 };

function towerLane(options = {}) {
  const rows = Array.from({ length: 32 }, (_, row) => {
    if (row === 14) return "####+######";
    if (row === 15) return "#S........#";
    if (row === 17) return "#.........#";
    return "###########";
  });
  return new TerrainMap(rows, { autoMerge: false, towerPlacement: "dual", ...options });
}

test("a local enemy attacks a nonblocking R2 base through actual contact and survivor continues", () => {
  const map = towerLane({ r2Base: true });
  const revision = map.navigationRevision;
  const base = map.placeBuilding("technology", towerCell, 30);
  assert.ok(base);
  assert.ok(map.isWalkable(towerCell));
  const { battle, waitFor, advance } = soloTowerRun(map);
  const soldier = battle.enemies[0];
  const killed = battle.stats.killed;
  waitFor(() => battle.stats.baseHits === 1, 4_000);
  assert.equal(soldier.stance, "base");
  assert.equal(map.getBuilding(base.cell).hp, 28);
  assert.equal(battle.stats.groundTowerHits, 0);
  assert.ok(map.markBaseDismantling(base.cell, base.id, 20_000));
  const finisher = battle.stats.firstBaseHitAt + 14 * R1.enemy.wallAttackMs;
  advance(finisher - 1);
  assert.equal(map.getBuilding(base.cell).hp, 2);
  advance(finisher);
  assert.equal(battle.stats.baseHits, 15);
  assert.equal(battle.stats.baseDamage, 30);
  assert.equal(battle.stats.basesDestroyed, 1);
  assert.equal(map.getBuilding(base.cell), undefined);
  assert.equal(map.navigationRevision, revision);
  assert.equal(battle.stats.killed, killed);
  assert.equal(battle.enemies[0], soldier);
  const x = soldier.point.x;
  advance(finisher + 800);
  assert.ok(soldier.point.x < x - 10, "existing soldier resumes movement after destruction");
});

function soloTowerRun(map, player = cellCenter({ col: 3, row: 17 }), entry = { col: 9, row: 15 }) {
  const battle = new R1Enemies(map, { col: 10, row: 15 }, entry, map.spawn);
  const run = timeline(map, battle, player);
  battle.hitCamp(3, 0);
  run.advance(50);
  battle.hitCamp(R1.camp.hp, run.now);
  for (const { id, hp } of battle.enemies.slice(1)) battle.hitEnemy(id, hp, run.now);
  assert.equal(battle.enemies.length, 1, "fixture retains a real spawned soldier");
  return run;
}

test("ground tower behind a wall takes only real periodic contact damage after breach; its killer continues", () => {
  const map = towerLane();
  const tower = map.placeBuilding("tower", towerCell, R1.tower.hp);
  const wall = map.placeBuilding("wall", laneWall, 6);
  const soilTower = map.placeBuilding("tower", { col: 4, row: 14 }, R1.tower.hp);
  assert.ok(tower && wall && soilTower);
  const { battle, waitFor, advance } = soloTowerRun(map);
  const soldier = battle.enemies[0];
  const killedBefore = battle.stats.killed;
  waitFor(() => battle.stats.wallHits > 0, 4_000);
  assert.equal(battle.stats.groundTowerHits, 0);
  assert.equal(map.getBuilding(towerCell).hp, R1.tower.hp);
  waitFor(() => battle.stats.firstBreachAt !== undefined, 3_000);
  const revision = map.navigationRevision;
  waitFor(() => battle.stats.firstGroundTowerHitAt !== undefined, 3_000);
  assert.equal(soldier.stance, "tower");
  assert.equal(soldier.tower.id, tower.id);
  assert.ok(boxDistance(soldier.point, cellCenter(towerCell), R1.tower.groundHalfSize)
    <= soldier.radius + R1.enemy.attackRange + 0.001);
  assert.ok(battle.stats.firstGroundTowerHitAt > battle.stats.firstBreachAt);
  assert.equal(map.getBuilding(towerCell).hp, R1.tower.hp - R1.enemy.soldier.wallDamage);

  const start = battle.stats.firstGroundTowerHitAt;
  const finishingHit = start + (R1.tower.hp / R1.enemy.soldier.wallDamage - 1) * R1.enemy.wallAttackMs;
  assert.ok(map.markTowerDismantling(towerCell, tower.id, finishingHit));
  advance(start + R1.enemy.wallAttackMs - 1);
  assert.equal(battle.stats.groundTowerHits, 1);
  advance(finishingHit);
  assert.equal(battle.stats.groundTowerHits, 6);
  assert.equal(battle.stats.groundTowerDamage, 12);
  assert.equal(battle.stats.groundTowersDestroyed, 1);
  assert.equal(battle.stats.lastGroundTowerDestroyedAt, finishingHit);
  assert.equal(battle.stats.lastGroundTowerHitEnemyId, soldier.id);
  assert.equal(battle.stats.lastGroundTowerHitTowerId, tower.id);
  assert.equal(map.getBuilding(towerCell), undefined);
  assert.equal(map.getBuilding(soilTower.cell).hp, R1.tower.hp);
  assert.equal(map.isWalkable(towerCell), true);
  assert.equal(map.navigationRevision, revision);
  assert.equal(soldier.tower, undefined);
  assert.equal(battle.stats.killed, killedBefore);
  assert.equal(battle.enemies[0], soldier);
  const x = soldier.point.x;
  advance(finishingHit + 800);
  assert.ok(soldier.point.x < x - 10, "survivor keeps moving through the one-tile route");
  assert.equal(battle.stats.groundTowersDestroyed, 1);
});

test("an enemy actively pursuing the visible player crosses a nonblocking ground tower without changing targets", () => {
  const map = towerLane();
  const first = { col: 7, row: 15 };
  const second = { col: 6, row: 15 };
  assert.ok(map.placeBuilding("tower", first, R1.tower.hp));
  const run = soloTowerRun(map, cellCenter({ col: 5, row: 15 }));
  const soldier = run.battle.enemies[0];
  run.waitFor(() => soldier.seesPlayer && soldier.point.x < cellCenter({ col: 9, row: 15 }).x - 8, 1000);
  assert.ok(map.placeBuilding("tower", second, R1.tower.hp));
  run.waitFor(() => run.playerHits.length > 0, 3_000);
  assert.ok(soldier.point.x < cellCenter(second).x - TILE_SIZE / 2);
  assert.equal(run.battle.stats.groundTowerHits, 0);
  assert.equal(map.getBuilding(first).hp, R1.tower.hp);
  assert.equal(map.getBuilding(second).hp, R1.tower.hp);
});

test("body overlap permits ground tower hits, and player contact shares the existing attack deadline", () => {
  const map = towerLane();
  assert.ok(map.placeBuilding("tower", towerCell, R1.tower.hp));
  const run = soloTowerRun(map, undefined, towerCell);
  const { battle } = run;
  run.waitFor(() => battle.stats.groundTowerHits === 1, 500);
  const soldier = battle.enemies[0];
  assert.deepEqual(worldToCell(soldier.point.x, soldier.point.y), towerCell);
  assert.ok(boxDistance(soldier.point, cellCenter(towerCell), R1.tower.groundHalfSize) < soldier.radius);
  const towerHitAt = battle.stats.lastGroundTowerHitAt;
  run.movePlayer({ x: soldier.point.x + PLAYER_HALF_SIZE + soldier.radius + 1, y: soldier.point.y });
  run.advance(towerHitAt + R1.enemy.wallAttackMs - 1);
  assert.equal(run.playerHits.length, 0);
  assert.equal(battle.stats.groundTowerHits, 1);
  run.advance(towerHitAt + R1.enemy.wallAttackMs);
  assert.equal(run.playerHits.length, 1);
  assert.equal(battle.stats.groundTowerHits, 1);
  assert.equal(soldier.tower, undefined);
});

test("an occluded tower is not a global pursuit target, and a removed tower clears retained targeting", () => {
  const map = towerLane();
  const occluded = { col: 6, row: 17 };
  assert.ok(map.placeBuilding("tower", occluded, R1.tower.hp));
  const run = soloTowerRun(map);
  run.advance(1_500);
  const { battle } = run;
  const soldier = battle.enemies[0];
  assert.equal(soldier.tower, undefined);
  assert.equal(battle.stats.groundTowerHits, 0);

  const tower = map.placeBuilding("tower", towerCell, R1.tower.hp);
  assert.ok(tower);
  run.waitFor(() => soldier.tower?.id === tower.id, 1_500);
  assert.ok(map.removeBuilding(towerCell, tower.id));
  run.advance(run.now + 25);
  assert.equal(soldier.tower, undefined);
  assert.notEqual(soldier.stance, "tower");
  assert.equal(map.getBuilding(occluded).hp, R1.tower.hp);
  assert.equal(battle.stats.groundTowersDestroyed, 0);
});


test("a naturally spawned heavy needs three four-damage contacts to destroy a 12 HP tower", () => {
  const map = towerLane();
  const tower = map.placeBuilding("tower", towerCell, R1.tower.hp);
  const wall = map.placeBuilding("wall", laneWall, 10_000);
  assert.ok(tower && wall);
  const battle = new R1Enemies(map, { col: 10, row: 15 }, { col: 9, row: 15 }, map.spawn);
  const run = timeline(map, battle, cellCenter({ col: 3, row: 17 }));
  run.advance(R1.camp.heavyAfterMs);
  for (const { id, hp } of [...battle.enemies]) battle.hitEnemy(id, hp, run.now);
  run.waitFor(() => battle.enemies.some(({ kind }) => kind === "heavy"), R1.camp.productionMs * (R1.camp.heavyEvery + 1));
  const heavy = battle.enemies.find(({ kind }) => kind === "heavy");
  battle.hitCamp(R1.camp.hp, run.now);
  for (const { id, hp } of battle.enemies.filter((enemy) => enemy !== heavy)) battle.hitEnemy(id, hp, run.now);
  assert.ok(map.removeBuilding(laneWall, wall.id));

  run.waitFor(() => battle.stats.groundTowerHits === 1, 6_000);
  assert.equal(map.getBuilding(towerCell).hp, 8);
  run.advance(battle.stats.firstGroundTowerHitAt + R1.enemy.wallAttackMs);
  assert.equal(map.getBuilding(towerCell).hp, 4);
  run.advance(battle.stats.firstGroundTowerHitAt + 2 * R1.enemy.wallAttackMs);
  assert.equal(map.getBuilding(towerCell), undefined);
  assert.equal(battle.stats.groundTowerHits, 3);
  assert.equal(battle.stats.groundTowerDamage, 12);
  assert.equal(battle.stats.groundTowersDestroyed, 1);
  assert.equal(battle.stats.lastGroundTowerHitEnemyId, heavy.id);
  assert.equal(battle.enemies[0], heavy);
});
