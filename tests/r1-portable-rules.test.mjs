import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { cellCenter, TILE_SIZE } from "../src/player.ts";
import { R1Armory } from "../src/r1-armory.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { R1Run, r1Outcome } from "../src/r1-run.ts";
import { TerrainMap } from "../src/terrain.ts";

const vectors = JSON.parse(readFileSync(new URL("fixtures/r1-portable-rules-v1.json", import.meta.url), "utf8"));
const contentKinds = new Map([
  [R1.tower.id, "tower"],
  [R1.wall.id, "wall"],
  [R1.enemy.soldier.id, "soldier"],
]);
const buildingIds = { tower: R1.tower.id, wall: R1.wall.id };
const grid = ([col, row]) => ({ col, row });
const center = (cell) => cellCenter(grid(cell));
const point = ([x, y]) => ({ x, y });

function makeMap({ mapId, playerCell: [column, row], tiles = [] }) {
  const { columns, rows, fill, border, rowOverrides = [] } = vectors.maps[mapId];
  const layout = Array.from({ length: rows }, (_, y) =>
    Array.from({ length: columns }, (_, x) =>
      border && (x === 0 || y === 0 || x === columns - 1 || y === rows - 1) ? border : fill));
  for (const { row, tiles } of rowOverrides) layout[row] = [...tiles];
  for (const { cell: [x, y], marker } of tiles) layout[y][x] = marker;
  layout[row][column] = "S";
  return new TerrainMap(layout.map((row) => row.join("")), { towerPlacement: "dual", autoMerge: false });
}

function checkFields(actual, expected, label) {
  for (const [key, value] of Object.entries(expected)) assert.deepEqual(actual[key], value, label + "." + key);
}

function armoryCase({ setup, commands }) {
  const map = makeMap(setup);
  const armory = new R1Armory(map);
  let player = center(setup.playerCell);
  let lastActionMs = 0;
  for (const command of commands) {
    const { action, atMs, expect = {} } = command;
    assert.ok(atMs >= lastActionMs);
    lastActionMs = atMs;
    armory.advance(atMs);
    let denial;
    if (action === "fire") {
      armory.fire(atMs, player, center(command.aimCell), {
        enemies: [], camp: { hp: 0, cell: map.spawn },
        hitEnemy() { assert.fail("The terrain fixture has no enemies"); },
        hitCamp() { assert.fail("The terrain fixture has no camp"); },
      });
    } else if (action === "movePlayer") {
      assert.equal(map.isWalkable(grid(command.cell)), true);
      player = center(command.cell);
    } else if (action === "buy" || action === "dismantle") {
      const kind = action === "dismantle" ? "salvage" : contentKinds.get(command.contentId);
      assert.ok(kind);
      const bodies = (command.bodies ?? []).map(({ id, contentId, centerPx, radiusPx, hp }) =>
        ({ id, kind: contentKinds.get(contentId), point: point(centerPx), radius: radiusPx, hp }));
      const target = grid(command.cell);
      const preview = armory.placement(kind, target, player, command.visible, bodies);
      denial = armory.build(kind, target, player, command.visible, bodies, atMs);
      assert.equal(denial, preview, "Preview and confirmation share the same validation");
    } else if (action === "damageTower") {
      const target = grid(command.cell);
      const tower = map.getBuilding(target);
      assert.ok(tower && map.isGroundTower(tower));
      const impact = map.damageBuilding(target, tower.id, command.damage);
      assert.equal(impact?.destroyed, expect.destroyed);
    } else if (action === "creditDeaths") {
      for (const id of command.enemyInstanceIds) armory.creditKill(id);
    } else {
      assert.equal(action, "advance");
    }
    armory.settleSalvage(atMs);
    if (Object.hasOwn(expect, "denial")) assert.equal(denial ?? null, expect.denial);
    if (expect.hit) assert.equal(armory.shots.at(-1)?.hit, expect.hit);
    if (expect.wallet) checkFields({ gold: armory.gold, ...armory.ledger }, expect.wallet, action + " wallet");
    for (const { cell, ...state } of expect.tileStates ?? []) {
      const position = grid(cell);
      const building = map.getBuilding(position);
      checkFields({
        ...map.getCell(position), walkable: map.isWalkable(position),
        buildingContentId: building ? buildingIds[building.kind] : null, buildingHp: building?.hp ?? null,
        towerSupport: building?.kind === "tower" ? map.towerSupportAt(position) : null,
      }, state, "tile " + cell.join(","));
    }
  }
}

function siegeCase(wallHp, stepMs) {
  const { setup } = vectors.siege;
  const map = makeMap(setup);
  const wallCell = grid(setup.wall.cell);
  assert.ok(map.placeBuilding(contentKinds.get(setup.wall.contentId), wallCell, wallHp));
  const battle = new R1Enemies(map, grid(setup.camp.cell), grid(setup.camp.entryCell), grid(setup.knownActivityCell));
  const player = center(setup.playerCell);
  let now = 0;
  const advance = (untilMs) => {
    while (now < untilMs) {
      const deltaMs = Math.min(stepMs, untilMs - now);
      now += deltaMs;
      battle.update(now, deltaMs, player, () => {});
    }
  };
  const wait = (predicate, deadlineMs) => {
    while (!predicate() && now < deadlineMs) advance(Math.min(now + stepMs, deadlineMs));
    assert.ok(predicate(), "Condition remained false by " + deadlineMs + " simulation ms");
  };
  return { map, wallCell, battle, advance, wait, time: () => now };
}

function attackers(battle) {
  return battle.enemies.filter(({ stance }) => stance === "wall");
}

function inRange(value, { min, max }, label) {
  assert.ok(value >= min && value <= max, label + " " + value + " should be in [" + min + ", " + max + "]");
}

test("portable R1 behavior vectors use the committed content units and timings", () => {
  const { schemaVersion, contentVersion, units, siege } = vectors;
  assert.equal(schemaVersion, 1);
  assert.equal(contentVersion, R1.contentVersion);
  assert.equal(units.tileSizePx, TILE_SIZE);
  assert.equal(units.time, "simulation milliseconds");
  assert.equal(vectors.armoryCases.find(({ weaponId }) => weaponId)?.weaponId, R1.pistol.id);
  assert.equal(siege.setup.camp.contentId, R1.camp.id);
  assert.equal(siege.setup.wall.contentId, R1.wall.id);
  assert.equal(siege.setup.initialEnemyContentId, R1.enemy.soldier.id);
  assert.equal(siege.setup.camp.hp, R1.camp.hp);
  assert.equal(siege.breach.wallHp, R1.wall.hp);
  assert.equal(siege.setup.firstSquadSize, R1.camp.rallySize);
  assert.equal(siege.setup.initialEnemyHp, R1.enemy.soldier.hp);
  assert.equal(siege.setup.wallAttackIntervalMs, R1.enemy.wallAttackMs);
  assert.equal(siege.setup.damagePerWallAttack, R1.enemy.soldier.wallDamage);
  assert.equal(siege.setup.slotCapacity, R1.enemy.cellCapacity);
});

for (const scenario of vectors.armoryCases) test(scenario.id, () => armoryCase(scenario));

const { pressure, queue, breach, setup } = vectors.siege;
for (const stepMs of pressure.stepMs) {
  for (const scenario of pressure.cases) {
    test(pressure.id + "." + scenario.id + "." + stepMs + "ms", () => {
      const { map, battle, wallCell, wait, advance, time } = siegeCase(pressure.wallHp, stepMs);
      wait(() => battle.camp.departed === setup.firstSquadSize, setup.departureDeadlineMs);
      battle.hitCamp(setup.camp.hp, time());
      for (const { id, hp } of [...battle.enemies]) {
        if (!scenario.keepEnemyInstanceIds.includes(id)) assert.equal(battle.hitEnemy(id, hp, time()), true);
      }
      const { expect } = scenario;
      wait(() => attackers(battle).length === expect.attackers, time() + pressure.contactDeadlineMs);
      inRange(battle.stats.firstWallHitAt, pressure.firstHitAtMs, "First wall hit at");
      const { hp } = map.getBuilding(wallCell);
      const hits = battle.stats.wallHits;
      advance(time() + pressure.windowMs);
      checkFields({
        attackers: attackers(battle).length, hits: battle.stats.wallHits - hits,
        wallHpLost: hp - map.getBuilding(wallCell).hp, playerHits: battle.stats.playerHits,
      }, expect, scenario.id);
    });
  }
}

test(queue.id, () => {
  const { battle, time, wait, advance } = siegeCase(queue.wallHp, queue.stepMs);
  wait(() => battle.camp.departed === setup.firstSquadSize, setup.departureDeadlineMs);
  wait(() => attackers(battle).length === queue.expect.attackers, time() + queue.contactDeadlineMs);
  const front = attackers(battle);
  const frontIds = new Set(front.map(({ id }) => id));
  const rear = battle.enemies.filter(({ id, deployed }) => deployed && !frontIds.has(id));
  assert.ok(rear.length >= queue.expect.rearAtLeast);
  const hits = battle.stats.wallHits;
  advance(time() + queue.windowMs);
  assert.equal(battle.stats.wallHits - hits, queue.expect.hits);
  assert.equal(rear.filter(({ lastAttackAt }) => lastAttackAt !== undefined).length, queue.expect.rearAttackEvents);
  for (const a of front) {
    for (const b of front) {
      if (a.id >= b.id) continue;
      const gap = Math.hypot(a.point.x - b.point.x, a.point.y - b.point.y) - a.radius - b.radius;
      assert.ok(gap >= setup.minimumBodyGapPx, "Front bodies overlap by more than geometry tolerance");
    }
  }
  const lost = front[1];
  assert.equal(battle.hitEnemy(lost.id, lost.hp, time()), true);
  const replaced = () => attackers(battle).some(({ id }) => !frontIds.has(id));
  wait(replaced, time() + queue.replaceDeadlineMs);
  assert.equal(replaced(), queue.expect.replacement);
});

test(breach.id, () => {
  const { map, battle, wallCell, time, wait } = siegeCase(breach.wallHp, breach.stepMs);
  wait(() => battle.stats.firstBreachAt !== undefined, breach.breachAtMs.max);
  inRange(battle.stats.firstBreachAt, breach.breachAtMs, "Breach at");
  const before = battle.stats.playerHits;
  assert.equal(battle.enemies.length, battle.stats.spawned);
  wait(() => battle.stats.playerHits > before, time() + breach.playerAttackDeadlineMs);
  checkFields({
    wallHits: battle.stats.wallHits, wallHpLost: battle.stats.wallDamage, enemyDeaths: battle.stats.killed,
    walkable: map.isWalkable(wallCell), playerHitsBeforeBreach: before,
    playerAttackedAfterBreach: battle.stats.playerHits > before,
  }, breach.expect, breach.id);
});

test(vectors.killAndReset.id, () => {
  const { seed, stepMs, approachDurationMs, firstEnemyAtMs, secondShotAtMs, secondEnemyAtMs,
    killEnemyInstanceId, expectedHpAfterFirstShot, expect } = vectors.killAndReset;
  const deathIds = [];
  const session = new R1Run(seed, ({ id }) => deathIds.push(id));
  const advance = (untilMs, horizontal = 0) => {
    while (session.time < untilMs && session.phase === "playing") {
      session.step(horizontal, 0, undefined, Math.min(stepMs, untilMs - session.time));
    }
    assert.equal(session.time, untilMs);
  };
  advance(approachDurationMs, 1);
  advance(firstEnemyAtMs);
  assert.deepEqual(session.forces.enemies.map(({ id }) => id), [killEnemyInstanceId]);
  session.shoot(session.forces.enemies[0].point);
  assert.equal(session.forces.enemies[0]?.hp, expectedHpAfterFirstShot);
  advance(secondShotAtMs);
  session.shoot(session.forces.enemies[0].point);
  assert.deepEqual(deathIds, [killEnemyInstanceId]);
  // Replay the verified death at the accounting boundary to exercise deduplication.
  session.armory.creditKill(killEnemyInstanceId);
  advance(secondEnemyAtMs);
  const reset = new R1Run(seed);
  checkFields({
    combatDeathsBeforeDiscard: session.forces.stats.killed, killCoinsBeforeDiscard: session.armory.ledger.kills,
    goldBeforeDiscard: session.armory.gold, livingBeforeDiscard: session.forces.enemies.length,
    goldAfterReset: reset.armory.gold, killCoinsAfterReset: reset.armory.ledger.kills,
    livingAfterReset: reset.forces.enemies.length,
  }, expect, vectors.killAndReset.id);
});

for (const { id, playerHp, campHp, standing, spawned, killed, expect } of vectors.outcomeCases) {
  test(id, () => assert.equal(r1Outcome(playerHp, campHp, standing, spawned, killed), expect));
}
