import assert from "node:assert/strict";
import test from "node:test";
import { cellCenter } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { createR1World, R1_CAMP, R1_ENTRY } from "../src/r1-world.ts";
import { R1Run, r1Outcome } from "../src/r1-run.ts";

test("R1 seeds reproduce the map and each supplies real ore, a chokepoint and a reachable camp edge", () => {
  const distinct = new Set();
  for (const seed of [12, 38, 515]) {
    const { map, fingerprint } = createR1World(seed);
    assert.equal(createR1World(seed).fingerprint, fingerprint);
    distinct.add(fingerprint);
    assert.deepEqual(map.spawn, { col: 19, row: 92 });
    assert.equal(map.isWalkable(R1_CAMP), false);
    assert.equal(map.isWalkable(R1_ENTRY), true);
    for (let col = map.spawn.col; col <= R1_ENTRY.col; col += 1) {
      assert.ok(map.isWalkable({ col, row: 92 }));
    }
    for (const [col, row] of [[18, 92], [19, 91], [19, 93], [20, 91], [20, 93], [23, 91]]) {
      assert.equal(map.getCell({ col, row }).hp, 5);
    }
    assert.equal([...map.getBuildings()].length, 0);
  }
  assert.equal(distinct.size, 3);
});

test("terminal outcome requires every real spawned enemy to be killed and death takes priority", () => {
  assert.equal(r1Outcome(0, 0, 0, 9, 9), "lost");
  assert.equal(r1Outcome(3, 0, 0, 9, 8), "playing");
  assert.equal(r1Outcome(3, 0, 1, 9, 8), "playing");
  assert.equal(r1Outcome(3, 0, 0, 9, 9), "won");
});

test("same-seed retry creates fresh weapon, economy, terrain, camp and spawn state", () => {
  const attempt = new R1Run(38);
  const point = cellCenter({ col: 18, row: 92 });
  attempt.step(0, 0, point);
  assert.equal(attempt.field.map.getCell({ col: 18, row: 92 }).hp, 4);
  const next = new R1Run(38);
  assert.equal(next.field.fingerprint, attempt.field.fingerprint);
  assert.equal(next.field.map.getCell({ col: 18, row: 92 }).hp, 5);
  assert.equal(next.armory.ammo, R1.pistol.magazine);
  assert.equal(next.armory.gold, 0);
  assert.equal(next.forces.camp.hp, R1.camp.hp);
  assert.equal(next.forces.enemies.length, 0);
  assert.equal(next.time, 0);
});

test("terminal R1 rule actions leave the run unchanged", () => {
  const run = new R1Run(38);
  const soil = { col: 18, row: 92 };
  run.shoot(cellCenter(soil));
  while (run.time < R1.pistol.intervalMs) run.step(0, 0, undefined);
  const neighbor = { col: 20, row: 92 };
  for (let id = 100; id < 100 + R1.tower.cost; id += 1) run.armory.creditKill(id);
  assert.equal(run.confirm("tower", neighbor), undefined);
  assert.equal(run.confirm("salvage", neighbor), undefined);
  run.health = 0;
  run.step(0, 0, undefined);
  assert.equal(run.phase, "lost");
  const ammo = run.armory.ammo;
  run.shoot(cellCenter(soil));
  run.reload();
  assert.equal(run.placement("tower", soil), "inactive");
  assert.equal(run.confirm("tower", soil), "inactive");
  assert.equal(run.armory.ammo, ammo);
  assert.equal(run.armory.reloadUntil, 0);
  assert.equal(run.field.map.getCell(soil).hp, 4);
  assert.equal(run.field.map.getBuilding(neighbor)?.hp, R1.tower.hp);
  assert.equal(run.field.map.getBuilding(neighbor)?.dismantlesAt, undefined);
  assert.equal(run.armory.ledger.refunds, 0);
});

for (const lethal of [false, true]) {
  test("R1 settles " + (lethal ? "tower destruction before a due refund" : "a due refund and releases the enemy target") + " in one step", () => {
    const run = new R1Run(38);
    const { map } = run.field;
    const cell = { col: 27, row: 92 };
    const nearby = { col: 26, row: 92 };
    const step = () => run.step(0, 0, undefined);

    // Isolate the lifecycle race with a funded build and one genuine camp-spawned soldier.
    run.player.reset(nearby);
    step();
    for (let id = 100; id < 100 + R1.tower.cost; id += 1) run.armory.creditKill(id);
    assert.equal(run.confirm("tower", cell), undefined);
    const tower = map.getBuilding(cell);
    assert.ok(tower);

    run.player.reset(map.spawn);
    run.forces.hitCamp(R1.pistol.damage, run.time);
    step();
    run.forces.hitCamp(R1.camp.hp, run.time);
    while (run.forces.stats.groundTowerHits === 0 && run.time < 500) step();
    const soldier = run.forces.enemies[0];
    assert.equal(run.forces.stats.groundTowerHits, 1);
    assert.equal(soldier.tower?.id, tower.id);
    if (lethal) {
      const hp = map.getBuilding(cell).hp;
      assert.equal(map.damageBuilding(cell, tower.id, hp - R1.enemy.soldier.wallDamage)?.destroyed, false);
    }

    const due = run.forces.stats.firstGroundTowerHitAt + R1.enemy.wallAttackMs;
    const beforeMark = due - R1.salvage.durationMs - R1.stepMs;
    while (run.time < beforeMark) step();
    run.player.reset(nearby);
    step();
    assert.equal(run.confirm("salvage", cell), undefined);
    assert.equal(map.getBuilding(cell)?.dismantlesAt, due);
    while (run.time < due - R1.stepMs) step();
    assert.equal(run.armory.ledger.refunds, 0);
    assert.equal(soldier.tower?.id, tower.id);

    step();
    const refund = lethal ? 0 : R1.salvage.refund;
    assert.equal(run.time, due);
    assert.equal(run.forces.stats.lastGroundTowerHitAt, due);
    assert.equal(run.forces.stats.groundTowersDestroyed, lethal ? 1 : 0);
    assert.equal(run.armory.ledger.refunds, refund);
    assert.equal(run.armory.ledger.kills, R1.tower.cost);
    assert.equal(map.getBuilding(cell), undefined);
    assert.equal(map.isWalkable(cell), true);
    assert.equal(soldier.tower, undefined);
    assert.equal(run.forces.enemies[0], soldier);
    step();
    assert.equal(run.armory.ledger.refunds, refund);
  });
}
