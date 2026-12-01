import assert from "node:assert/strict";
import test from "node:test";
import { alternateAttackFace, gridKey, observedRoutes, TACTICS } from "../src/enemy-tactics.ts";
import { createFullWorld, FULL_THREATS } from "../src/full-world.ts";
import { Player, cellCenter, worldToCell } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { TerrainMap } from "../src/terrain.ts";

const stepMs = R1.stepMs;
const pressure = FULL_THREATS["threat.base"];
const camp = { col: 17, row: 15 };
const entry = { col: 13, row: 15 };
const baseCell = { col: 8, row: 15 };
const center = (col, row) => cellCenter({ col, row });

function timeline(map, battle, start = 0, position = cellCenter(map.spawn)) {
  let now = start;
  let player = position;
  const hits = [];
  return {
    map, battle, hits,
    get now() { return now; },
    get snapshot() { return battle.tacticsSnapshot(); },
    get firstSquad() { return battle.tacticsSnapshot()?.squads[0]; },
    moveTo(point) { player = point; },
    advance(at) {
      while (now < at) {
        const step = Math.min(stepMs, at - now);
        now += step;
        battle.update(now, step, player, (damage, time) => hits.push({ damage, at: time }));
      }
    },
    until(predicate, limit) {
      while (!predicate() && now < limit) this.advance(now + stepMs);
      assert.ok(predicate(), "Expected battle condition by " + now + "ms");
    },
  };
}

function corridor({ side = "rock", base = true, wallHp, probe, earlyGuardSize } = {}) {
  const layout = Array.from({ length: 32 }, () => Array(22).fill("#"));
  layout[18][2] = "S";
  for (let col = 2; col <= 16; col += 1) layout[15][col] = ".";
  if (side !== "rock") {
    for (let col = 8; col <= 13; col += 1) layout[16][col] = ".";
    if (side === "soil") layout[16][10] = "+";
  }
  if (probe) {
    layout[16][8] = ".";
    layout[17][8] = ".";
    for (let col = 8; col <= 12; col += 1) layout[18][col] = ".";
  }
  const map = new TerrainMap(layout.map((row) => row.join("")), { autoMerge: false, towerPlacement: "dual", r2Base: true });
  const objective = base ? map.placeBuilding("technology", baseCell, 60) : undefined;
  if (base) assert.ok(objective);
  if (wallHp !== undefined) assert.ok(map.placeBuilding("wall", { col: 9, row: 15 }, wallHp));
  const options = { ...pressure, ...(earlyGuardSize === undefined ? {} : { earlyGuardSize, productionMs: 20_000 }),
    patrols: [], tactics: true };
  const battle = new R1Enemies(map, camp, entry, map.spawn, undefined, options);
  battle.setTacticsDiagnostics(true);
  return Object.assign(timeline(map, battle, 59_990), { objective });
}

test("natural formation takes the existing production slots and releases a short squad after the rally deadline", () => {
  const run = corridor();
  run.advance(R1.camp.sleepMs - stepMs);
  assert.equal(run.battle.camp.phase, "sleeping");
  assert.equal(run.battle.stats.spawned, 0);
  run.advance(R1.camp.sleepMs + pressure.productionMs + TACTICS.rallyWaitMs - stepMs);
  assert.equal(run.battle.camp.rally, 5);
  assert.equal(run.snapshot.squads.length, 0);
  run.advance(run.now + stepMs);
  assert.deepEqual(run.firstSquad.memberIds, [1, 2, 3, 4, 5]);
  assert.equal(run.battle.camp.departed, 5);
  assert.ok(run.snapshot.events.some((event) => event.type === "departed" && event.reason === "rally-timeout"));
  assert.ok(run.snapshot.units.every((entry) => entry.stageAt === 0 && entry.maxHp === R1.enemy.soldier.hp));
});

test("a single seed 1 east-side camp impact sends the existing guards around cover and yields contact after sight", () => {
  function replay(tactics) {
    const { map, camp, entry, pressure } = createFullWorld(1, undefined, { legacy: true });
    const battle = new R1Enemies(map, camp, entry, map.spawn, undefined, { ...pressure, tactics });
    battle.setTacticsDiagnostics(true);
    const player = new Player(map.spawn);
    const run = timeline(map, battle);
    for (const [dx, dy, count] of [[0, -1, 80], [1, 0, 200], [0, 1, 80], [-1, 0, 20]]) {
      for (let step = 0; step < count; step += 1) {
        player.move(dx, dy, stepMs, map);
        run.moveTo(player.position);
        run.advance(run.now + stepMs);
      }
    }
    assert.deepEqual(player.cell, { col: 40, row: 122 });
    run.advance(5_500);
    battle.hitCamp(3, 5_510, player.position);
    run.advance(15_000);
    return run;
  }
  const baseline = replay(false);
  const candidate = replay(true);
  const { events } = candidate.snapshot;
  const alarm = events.find(({ type }) => type === "camp-alarm");
  const departures = events.filter(({ type, reason }) => type === "departed" && reason === "camp-alarm");
  const guards = candidate.snapshot.units.filter((unit) => departures.some(({ members }) => members.includes(unit.id)));
  assert.equal(alarm.at, 5_510);
  assert.equal(events.filter(({ type }) => type === "camp-alarm").length, 1);
  assert.equal(departures.length, pressure.earlyGuardSize);
  assert.ok(guards[0].id > 20, "natural patrols establish the nontrivial guard lane order");
  assert.ok(departures.every((record) => record.at <= alarm.at + pressure.earlyGuardSize * stepMs));
  assert.deepEqual(candidate.battle.sources, baseline.battle.sources);
  assert.deepEqual(baseline.hits, []);
  const seen = events.find(({ type, squadId }) => type === "player-seen" && squadId === departures[0].squadId);
  assert.ok(seen && seen.at > alarm.at);
  assert.deepEqual(seen.cell, { col: 40, row: 122 });
  assert.ok(candidate.hits[0].at > seen.at && candidate.hits[0].at - alarm.at < 7_000);
});

test("flank requires two observed approaches without a shared final throat", () => {
  const width = 12;
  const root = { col: 1, row: 3 };
  const target = { col: 7, row: 3 };
  const main = Array.from({ length: 6 }, (_, col) => ({ col: col + 1, row: 3 }));
  const across = Array.from({ length: 7 }, (_, col) => ({ col: col + 1, row: 4 }));
  const observed = new Set([...main, ...across.slice(3)].map((cell) => gridKey(cell, width)));
  const walkable = (cell) => observed.has(gridKey(cell, width));
  assert.ok(observedRoutes(root, width, walkable).has(gridKey(across[6], width)), "both faces can be reached through the throat");
  assert.equal(alternateAttackFace(main, target, width, walkable, () => 0), undefined);
  for (const cell of across.slice(0, 3)) observed.add(gridKey(cell, width));
  const flank = alternateAttackFace(main, target, width, walkable, () => 0);
  assert.deepEqual(flank?.cell, across[6]);
  assert.deepEqual(flank?.path, [root, ...across]);
  assert.ok(flank.path.length - 1 <= (main.length - 1) * TACTICS.flankRatio);
});

test("a locally discovered opening sends two soldiers through the other face and closes off again when observed sealed", () => {
  const closed = corridor({ side: "soil" });
  closed.advance(70_000);
  assert.equal(closed.firstSquad.flank, undefined);

  const cut = { col: 10, row: 16 };
  function reveal() {
    const run = corridor({ side: "soil" });
    run.advance(67_400);
    assert.equal(run.firstSquad.flank, undefined);
    assert.equal(run.map.applyProjectileDamage(cut, 5, "any-tier").effective, true);
    assert.equal(run.firstSquad.flank, undefined, "a topology event alone supplies no observations");
    run.until(() => !!run.firstSquad.flank, 67_800);
    const { task, flank, memberIds } = run.firstSquad;
    assert.deepEqual(task.destination, { col: 9, row: 15 });
    assert.deepEqual(flank.task.destination, { col: 8, row: 16 });
    assert.equal(flank.memberIds.length, 2);
    assert.ok(memberIds.length - flank.memberIds.length >= 2);
    const discovery = run.snapshot.events.find(({ type, cell }) => type === "opening-discovered" && cell.col === cut.col && cell.row === cut.row);
    assert.ok(discovery.at > 67_400 && discovery.at <= flank.task.issuedAt);
    return run;
  }

  const open = reveal();
  const wing = open.firstSquad.flank.memberIds;
  const team = open.firstSquad.id;
  open.advance(73_000);
  const contacts = open.snapshot.events.filter(({ type, squadId, targetId }) =>
    type === "attack-hit" && squadId === team && targetId === open.objective.id);
  assert.ok(contacts.some(({ enemyId, from }) => wing.includes(enemyId) && from.y > center(8, 15).y));
  assert.ok(contacts.some(({ enemyId, from }) => !wing.includes(enemyId) && from.x > center(8, 15).x));

  const sealed = reveal();
  sealed.advance(67_800);
  assert.ok(sealed.map.placeBuilding("wall", cut, 120));
  assert.ok(sealed.firstSquad.flank, "an unseen wall does not teleport members or remove their observations");
  sealed.until(() => !sealed.firstSquad.flank, 68_200);
  assert.ok(sealed.snapshot.events.some(({ type, reason }) => type === "flank-ended" && reason === "observed-flank-blocked"));
});

test("the front alone impacts a known wall; capacity and contact hold as the squad enters a breach", () => {
  const run = corridor({ wallHp: 40 });
  const wallCell = { col: 9, row: 15 };
  const wall = run.map.getBuilding(wallCell);
  run.until(() => run.battle.stats.wallAttackers === R1.enemy.cellCapacity, 71_000);
  assert.equal(run.firstSquad.flank, undefined);
  const attackers = run.battle.enemies.filter(({ stance }) => stance === "wall");
  assert.equal(attackers.length, R1.enemy.cellCapacity);
  assert.ok(attackers.every(({ wall, point }) => {
    const cell = worldToCell(point.x, point.y);
    return cell.col === wall.side.col && cell.row === wall.side.row && wall.side.col === wallCell.col + 1;
  }));
  const firstWave = run.firstSquad.memberIds;
  const rear = firstWave.find((id) => !attackers.some((unit) => unit.id === id));
  assert.equal(run.battle.enemies.find(({ id }) => id === rear).lastAttackAt, undefined);
  run.until(() => !!run.battle.stats.firstBreachAt, 75_000);
  assert.equal(run.battle.stats.wallHits, 40 / R1.enemy.soldier.wallDamage);
  assert.equal(run.map.getBuilding(wallCell), undefined);
  assert.ok(run.battle.enemies.every((unit) => unit.wall?.id !== wall.id));
  run.advance(run.now + 1_900);
  const crossings = run.snapshot.events.filter(({ type, enemyId }) => type === "entered-breach" && firstWave.includes(enemyId));
  assert.equal(crossings.length, firstWave.length);
  assert.ok(crossings.find(({ enemyId }) => enemyId === rear).at > crossings[0].at);
  run.until(() => run.battle.stats.baseHits > 0, run.battle.stats.firstBreachAt + 3_500);
});

test("an imprecise damage bearing cannot starve a reachable wall frontage", () => {
  const run = corridor({ wallHp: 20 });
  run.until(() => run.battle.camp.departed > 0, 67_900);
  const first = run.battle.enemies[0];
  const wall = run.map.getBuilding({ col: 9, row: 15 });
  run.battle.hitEnemy(first.id, 1, run.now, center(7, 15));
  run.until(() => run.firstSquad.task?.objective?.id === wall.id, 68_300);
  assert.equal(run.firstSquad.alert.source, "impact-bearing");
  assert.ok(run.firstSquad.alert.by === first.id);
  run.until(() => run.battle.stats.wallHits > 0, 71_000);
});

test("fixed base observations survive occlusion and disappear on local confirmation", () => {
  const run = corridor();
  run.until(() => run.firstSquad?.task?.objective?.id === run.objective.id, 68_000);
  const known = run.firstSquad.discovered.find(({ id }) => id === run.objective.id);
  const barrier = { col: 11, row: 15 };
  const wall = run.map.placeBuilding("wall", barrier, 80);
  assert.ok(wall);
  run.until(() => run.firstSquad?.task?.objective?.id === wall.id, 68_400);
  assert.deepEqual(run.firstSquad.discovered.find(({ id }) => id === run.objective.id), known);
  assert.ok(run.map.removeBuilding(baseCell, run.objective.id));
  run.advance(run.now + 400);
  assert.deepEqual(run.firstSquad.discovered.find(({ id }) => id === run.objective.id), known);
  assert.ok(run.map.removeBuilding(barrier, wall.id));
  run.until(() => !run.firstSquad.discovered.some(({ id }) => id === run.objective.id), 72_000);
  assert.ok(run.snapshot.events.some(({ type, targetId, reason }) =>
    type === "target-lost" && targetId === run.objective.id && reason === "confirmed-at-cell"));
});

test("moving targets retain the last real position when contact is lost behind a bend", () => {
  const run = corridor({ base: false, probe: true });
  run.moveTo(center(9, 15));
  run.until(() => run.firstSquad?.lastSeen?.cell.col === 9, 67_900);
  for (let n = 1; n <= 20; n += 1) {
    run.moveTo({ x: center(9, 15).x - n * 1.2, y: center(9, 15).y });
    run.advance(run.now + stepMs);
  }
  for (let n = 1; n <= 60; n += 1) {
    run.moveTo({ x: center(8, 15).x, y: center(8, 15).y + n * 1.2 });
    run.advance(run.now + stepMs);
  }
  for (let n = 1; n <= 60; n += 1) {
    run.moveTo({ x: center(8, 18).x + n * 1.2, y: center(8, 18).y });
    run.advance(run.now + stepMs);
  }
  const hidden = run.firstSquad.lastSeen;
  assert.notDeepEqual(hidden.cell, { col: 11, row: 18 });
  assert.equal(hidden.source, "sight");
  run.advance(run.now + 800);
  assert.deepEqual(run.firstSquad.lastSeen, hidden);
  assert.equal(run.firstSquad.task.kind, "search");
  assert.deepEqual(run.firstSquad.task.observation.cell, hidden.cell);
});

test("a committed contact swing keeps its deadline through small movement and misses a genuine retreat", () => {
  function fight(retreat) {
    const run = corridor({ base: false, earlyGuardSize: 1 });
    let point = center(10, 15);
    run.moveTo(point);
    run.battle.hitCamp(3, run.now, point);
    run.until(() => !!run.battle.enemies[0]?.swing, 64_000);
    const member = run.battle.enemies[0];
    const { resolvesAt } = member.swing;
    const next = member.nextAttackAt;
    for (let tick = 0; run.now < resolvesAt; tick += 1) {
      point = { x: point.x + (retreat ? -1.2 : tick % 2 === 0 ? 0.05 : -0.05), y: point.y };
      run.moveTo(point);
      run.advance(run.now + stepMs);
      assert.equal(member.nextAttackAt, next);
    }
    const log = run.snapshot.events.filter(({ type }) => type.startsWith("player-swing-"));
    assert.equal(log.filter(({ type }) => type === "player-swing-started").length, 1);
    assert.equal(log[0].at, resolvesAt - TACTICS.swingMs);
    assert.equal(next, log[0].at + R1.enemy.playerAttackMs);
    return { run, log, resolvesAt };
  }

  const standing = fight(false);
  assert.equal(standing.run.hits.length, 1);
  assert.equal(standing.run.hits[0].at, standing.resolvesAt);
  const dodging = fight(true);
  assert.deepEqual(dodging.run.hits, []);
  assert.ok(dodging.log.some(({ type, reason, at }) => type === "player-swing-missed" && reason === "out-of-range" && at === dodging.resolvesAt));
});
