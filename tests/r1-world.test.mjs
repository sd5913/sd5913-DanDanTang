import assert from "node:assert/strict";
import test from "node:test";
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

test("same-seed retry creates fresh weapon, economy, terrain, camp, input and spawn state", () => {
  const attempt = new R1Run(38);
  const point = { x: 18.5 * 24, y: 92.5 * 24 };
  attempt.step(0, 0, point);
  assert.equal(attempt.field.map.getCell({ col: 18, row: 92 }).hp, 4);
  attempt.selected = "wall";
  const next = new R1Run(38);
  assert.equal(next.field.fingerprint, attempt.field.fingerprint);
  assert.equal(next.field.map.getCell({ col: 18, row: 92 }).hp, 5);
  assert.equal(next.armory.ammo, R1.pistol.magazine);
  assert.equal(next.armory.gold, 0);
  assert.equal(next.forces.camp.hp, R1.camp.hp);
  assert.equal(next.forces.enemies.length, 0);
  assert.equal(next.selected, undefined);
  assert.equal(next.time, 0);
});
