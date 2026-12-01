import assert from "node:assert/strict";
import { FullRun } from "../src/full-run.ts";
import { cellCenter } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { traceTowerRay } from "../src/tower-attack.ts";

const seed = 12;
const history = { blueprintIds: [], elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [] };
const cell = (col, row) => ({ col, row });
const ore = [[30, 121], [30, 123], [31, 123], [32, 123], [32, 121], [33, 121]];
const wall = cell(27, 121);
const tower = cell(27, 122);
const range = R1.pistol.range;
const tile = (point) => ({ x: point.x / 24, y: point.y / 24 });
const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);

function earn(run, gold) {
  for (const site of ore) {
    if (run.armory.gold >= gold) break;
    const at = cell(...site);
    const aim = cellCenter(at);
    for (let ticks = 0; ticks < 500 && run.field.map.getCell(at)?.terrain === "dirt"; ticks += 1) {
      run.step(0, 0, aim);
    }
  }
  assert.ok(run.armory.gold >= gold, "Could not earn the common budget through real mining");
}

function scenario({ name, count, scale, defenses, open }) {
  const run = new FullRun(seed, "run.ai02.balance." + name, history, false, "threat.base", undefined, { ai02: count === 50 });
  const map = run.field.map;
  const force = run.forces;
  const walkable = (col, row) => map.isWalkable(cell(col, row));

  // Separately controlled arena. No invulnerability or gold credits. Suppress unrelated
  // sources while keeping the real pistol, prices, movement, collision and damage.
  for (const body of [...force.enemies]) force.hitEnemy(body.id, body.hp, 0);
  for (const guard of force.patrols) guard.nextAt = Infinity;
  force.nextProductionAt = Infinity;
  force.camp.wakeAt = Infinity;
  assert.equal(run.armory.gold, 0);
  earn(run, 10);
  const budget = run.armory.gold;
  assert.equal(run.armory.ledger.mining, budget);
  const terrainChanges = [];
  const clearFixture = (at) => {
    const tile = map.getCell(at);
    if (tile?.terrain !== "dirt") return;
    terrainChanges.push(at);
    map.applyProjectileDamage(at, tile.hp, "any-tier");
  };
  for (const at of [cell(27, 120), cell(30, 120)]) clearFixture(at);
  if (open) {
    for (let row = 119; row <= 125; row += 1) {
      for (let col = 26; col <= 35; col += 1) {
        clearFixture(cell(col, row));
      }
    }
  }
  // For the small profile choose the first six ordinary reservists from the same
  // entry. A 50 profile must pass the real eligibility gate before movement.
  const squad = [];
  for (let index = 0; index < count; index += 1) {
    assert.ok(force.spawn(run.time, run.player.position, false), "Fixture reserved only " + index);
    const actor = force.enemies.at(-1);
    assert.equal(actor.kind, "soldier");
    actor.hp = R1.enemy.soldier.hp * scale;
    actor.maxHp = actor.hp;
    squad.push(actor);
  }
  if (count === 6) force.deploy(run.time, squad, false, "rally-complete");

  const withdrawal = [[31, 121], [31, 119], [27, 119], [27, 121], [28, 121]].map(([col, row]) => cell(col, row));
  const trip = [[27, 121], [27, 120], [27, 117], [33, 117], [33, 120], [31, 120]].map(([col, row]) => cell(col, row));
  let nextWaypoint = 0;
  let withdrawn = 0;
  let built = false;
  const startedAt = run.time;
  const initialShots = run.armory.shotsFired;
  const initialHealth = run.health;
  let moved = 0;
  let retreatTicks = 0;
  let combatTicks = 0;
  let rounds = 0;
  let interruptions = 0;
  let reloads = 0;
  let peakWall = 0;
  let firstWallDamage;
  let lastWallDamage;
  const wallEvents = [];
  const hitWall = map.impactWall.bind(map);
  map.impactWall = (at, id, damage) => {
    const hit = hitWall(at, id, damage);
    if (hit) wallEvents.push({ at: run.time, cell: at, damage: hit.damage, destroyed: hit.destroyed });
    return hit;
  };
  let firstAttack;
  let lastAttack;
  while (run.time < startedAt + 100_000 && run.phase === "playing" && force.enemies.length) {
    const from = run.player.position;
    const targets = force.enemies.filter(enemy => !enemy.passive && distance(from, enemy.point) <= range
      && !traceTowerRay(map, tile(from), tile(enemy.point), false, true, true));
    targets.sort((a, b) => distance(from, a.point) - distance(from, b.point) || a.id - b.id);
    const target = targets[0];
    const shouldMove = target && distance(from, target.point) < 65;
    let x = 0;
    let y = 0;
    const withdrawalPoint = withdrawal[withdrawn];
    if (run.time >= startedAt + 2_800 && withdrawalPoint) {
      const dest = cellCenter(withdrawalPoint);
      if (distance(from, dest) <= 2) withdrawn += 1;
      else { x = dest.x - from.x; y = dest.y - from.y; }
    } else if (withdrawn === withdrawal.length && defenses && !built) {
      assert.equal(run.confirm("wall", wall), undefined);
      assert.equal(run.confirm("tower", tower), undefined);
      assert.equal(run.armory.ledger.spending, 10);
      built = true;
    } else if (shouldMove && withdrawn === withdrawal.length && (!built || !map.getBuilding(wall))) {
      retreatTicks += 1;
      // Same visible route and reactive inputs in every profile. Advance toward a
      // legal waypoint away from the nearest enemy, resolving collisions in Player.
      for (let checked = 0; checked < trip.length; checked += 1) {
        const at = trip[nextWaypoint % trip.length];
        const dest = cellCenter(at);
        const d = distance(from, dest);
        if (d <= 10 || !walkable(at.col, at.row)) { nextWaypoint += 1; continue; }
        x = dest.x - from.x;
        y = dest.y - from.y;
        break;
      }
    }
    if (target) combatTicks += 1;
    const reloading = run.armory.reloadUntil > 0;
    const n = run.armory.shotsFired;
    run.step(x, y, target?.point);
    moved += distance(from, run.player.position);
    if (shouldMove && distance(from, run.player.position) === 0) interruptions += 1;
    if (run.armory.shotsFired > n) {
      firstAttack ??= run.time;
      lastAttack = run.time;
      if (run.armory.shots.at(-1)?.hit === "enemy") rounds += 1;
    }
    if (!reloading && run.armory.reloadUntil > 0) reloads += 1;
    if (force.stats.wallAttackers > 0) peakWall = Math.max(peakWall, force.stats.wallAttackers);
    if (wallEvents.length > 0) {
      firstWallDamage ??= wallEvents[0].at;
      lastWallDamage = wallEvents.at(-1).at;
    }
  }
  const raid = force.raidSnapshot().at(0);
  if (count === 50) assert.equal(raid?.memberIds.length, 50);
  return {
    name, seed, count, scale, defenses, open, terrainChanges: terrainChanges.length,
    budget, spent: run.armory.ledger.spending, elapsedMs: run.time - startedAt, phase: run.phase, built, withdrawn,
    barrageMs: firstAttack === undefined ? 0 : lastAttack - firstAttack, shots: run.armory.shotsFired - initialShots,
    pistolHits: rounds, reloads, healthLost: initialHealth - run.health, moved: Number(moved.toFixed(2)),
    retreatMs: retreatTicks * R1.stepMs, combatMs: combatTicks * R1.stepMs,
    blockedRetreatMs: interruptions * R1.stepMs, kills: force.stats.killed - (count === 50 ? run.fullWorld.encounters.reduce((n, group) => n + group.count, 0) : 0),
    remaining: force.enemies.length, towerKept: !!map.getBuilding(tower), wallKept: !!map.getBuilding(wall),
    firstWallDamage, lastWallDamage, wallAttackMs: lastWallDamage === undefined ? 0 : lastWallDamage - firstWallDamage,
    wallHits: force.stats.wallHits, peakWall, exited: raid?.exitedIds.length,
    playerLocks: force.enemies.filter(unit => unit.aggroTargetId).length,
  };
}

const profiles = [
  { name: "ai01-size-and-health", count: 6, scale: 1, defenses: true, open: false },
  { name: "size-only", count: 50, scale: 1, defenses: true, open: false },
  { name: "health-only", count: 6, scale: 2, defenses: true, open: false },
  { name: "combined-with-fortifications", count: 50, scale: 2, defenses: true, open: false },
  { name: "combined-pistol-only", count: 50, scale: 2, defenses: false, open: false },
  { name: "combined-open-with-fortifications", count: 50, scale: 2, defenses: true, open: true },
];
for (const profile of profiles) console.log(JSON.stringify(scenario(profile)));
