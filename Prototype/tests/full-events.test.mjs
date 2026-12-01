import assert from "node:assert/strict";
import test from "node:test";
import { FullEvents, FULL_BOSS, FULL_BOSS_ID } from "../src/full-events.ts";
import { createFullWorld } from "../src/full-world.ts";
import { Player, cellCenter, TILE_SIZE, worldToCell } from "../src/player.ts";
import { drawFullField } from "../src/full-view.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { BLUEPRINT_IDS } from "../src/r2-config.ts";

const visible = () => true;
const covers = (tell, cell) => tell.cells.some(({ col, row }) => col === cell.col && row === cell.row);

function fixture(threat = "threat.base", known = [], legacy = false) {
  const field = createFullWorld(12, threat, { legacy });
  const map = field.map;
  const spawn = cellCenter(map.spawn);
  const claims = [];
  const campEvents = [];
  const ai02 = legacy ? undefined : { encounters: field.encounters, rallyCells: field.rallyCells, exitCells: field.exitCells };
  const forces = new R1Enemies(map, field.camp, field.entry, map.spawn, (event) => campEvents.push(event), {
    ...field.pressure, ai02,
  });
  const events = new FullEvents(field, forces, { knownBlueprints: () => known, receive: (reward) => claims.push(reward) });
  const sites = Object.fromEntries(field.events.map((site) => [site.kind, site]));
  return { field, map, spawn, forces, events, sites, claims, campEvents };
}

test("seeded cache guards protect one-time rewards and matching scraps assemble one element", () => {
  const fixtureRun = fixture("threat.base", [BLUEPRINT_IDS[0]]);
  const { field, forces, events, sites, claims, spawn } = fixtureRun;
  forces.update(10, 10, spawn, () => {});
  const weapon = sites["weapon-cache"];
  const element = sites["element-cache"];
  for (const site of [weapon, element]) {
    const point = cellCenter(site.cell);
    assert.equal(events.interaction(10, point, visible).reason, "guarded");
    assert.equal(events.interact(10, point, visible), false);
    const guards = forces.enemies.filter(({ sourceId }) => sourceId === site.id);
    assert.equal(guards.length, 3);
    for (const guard of guards) assert.equal(forces.hitEnemy(guard.id, guard.hp, 15), true);
    assert.equal(events.interact(20, point, () => false), false);
    assert.equal(events.interact(20, point, visible), true);
    assert.equal(events.interact(20, point, visible), false);
    assert.ok(events.isClaimed(site.id));
  }
  assert.deepEqual(claims.map(({ kind }) => kind), ["blueprint", "fragment"]);
  assert.equal(claims[0].blueprintId, BLUEPRINT_IDS[1]);
  assert.ok(claims[0].gold > 0 && claims[1].gold > 0);
  for (const pickup of field.pickups.filter(({ kind }) => kind === "fragment")) {
    assert.equal(events.interact(25, cellCenter(pickup.cell), visible), true);
    assert.equal(events.interact(25, cellCenter(pickup.cell), visible), false);
  }
  const scraps = claims.filter(({ kind }) => kind === "fragment");
  assert.ok(scraps.every(({ element: id }) => id === element.element));
  assert.equal(scraps.reduce((sum, { count }) => sum + count, 0), 4);
  assert.deepEqual(events.claims, claims);
});

test("the weapon cache gives fixed one-time supplies when all blueprints are known", () => {
  const { forces, events, sites, claims, spawn } = fixture("threat.high", BLUEPRINT_IDS);
  forces.update(10, 10, spawn, () => {});
  const site = sites["weapon-cache"];
  const guards = forces.enemies.filter(({ sourceId }) => sourceId === site.id);
  assert.equal(guards.length, 4);
  for (const guard of guards) forces.hitEnemy(guard.id, guard.hp, 15);
  assert.equal(events.interact(20, cellCenter(site.cell), visible), true);
  assert.equal(events.interact(20, cellCenter(site.cell), visible), false);
  assert.deepEqual(claims, [{ sourceId: site.id, kind: "supplies", gold: 47 }]);
});

test("Warden requires activation, shows exact tells, damages structures, shifts at half HP and rewards once", () => {
  const { map, events, sites, claims, forces, spawn } = fixture();
  const site = sites.boss;
  forces.update(10, 10, spawn, () => {});
  const seal = cellCenter(site.cell);
  const hits = [];
  const hitPlayer = (damage, at) => hits.push({ damage, at });
  events.step(20, seal, hitPlayer);
  assert.equal(events.boss.phase, "dormant");
  assert.equal(events.bossBody, undefined);
  assert.equal(events.hitBoss(FULL_BOSS_ID, 1, 20), false);
  assert.equal(events.interact(20, seal, visible), true);
  assert.equal(events.interact(20, seal, visible), false);
  const activeAt = 20 + FULL_BOSS.activationMs;
  events.step(activeAt - 1, seal, hitPlayer);
  assert.equal(events.boss.phase, "activating");
  events.step(activeAt, seal, hitPlayer);
  assert.equal(events.boss.phase, "fighting");
  assert.equal(events.bossBody.threat, 4);

  const aimedCell = { col: site.lair.col, row: site.lair.row + 4 };
  const aimed = cellCenter(aimedCell);
  const nearTower = map.placeBuilding("tower", { col: site.lair.col, row: site.lair.row + 1 }, R1.tower.hp);
  const cover = map.placeBuilding("wall", { col: site.lair.col, row: site.lair.row + 2 }, R1.wall.hp);
  const protectedTower = map.placeBuilding("tower", { col: site.lair.col, row: site.lair.row + 3 }, R1.tower.hp);
  assert.ok(nearTower && cover && protectedTower);
  events.step(activeAt + 500, aimed, hitPlayer);
  const beam = events.tell;
  assert.equal(beam.kind, "sweep");
  assert.equal(beam.resolvesAt - beam.startsAt, FULL_BOSS.tellMs);
  assert.equal(covers(beam, nearTower.cell), true);
  assert.equal(covers(beam, cover.cell), true);
  assert.equal(covers(beam, protectedTower.cell), false);
  assert.equal(covers(beam, aimedCell), false);
  events.step(beam.resolvesAt, aimed, hitPlayer);
  assert.equal(hits.length, 0);
  assert.equal(map.getBuilding(cover.cell).hp, cover.hp - FULL_BOSS.threats["threat.base"].buildingDamage);
  assert.equal(map.getBuilding(protectedTower.cell).hp, protectedTower.hp);
  assert.equal(events.bossStats.buildingHits, 2);

  const half = Math.ceil(events.boss.maxHp / 2);
  assert.equal(events.hitBoss(FULL_BOSS_ID, half, beam.resolvesAt + 1), false);
  assert.equal(events.boss.stage, 2);
  const persistentHp = events.boss.hp;
  events.step(beam.resolvesAt + 200, spawn, hitPlayer);
  assert.equal(events.boss.hp, persistentHp);
  map.removeBuilding(cover.cell);
  const pulsePoint = cellCenter(protectedTower.cell);
  let now = beam.startsAt + FULL_BOSS.stages[1].intervalMs;
  events.step(now, pulsePoint, hitPlayer);
  assert.equal(events.tell.kind, "pulse");
  assert.ok(covers(events.tell, protectedTower.cell));
  assert.equal(events.tell.gates.length, 2);
  events.step(events.tell.resolvesAt, pulsePoint, hitPlayer);
  assert.equal(hits[0].damage, FULL_BOSS.threats["threat.base"].pulseDamage);
  assert.equal(forces.sources["boss-reinforcement"].spawned, 2);

  for (let index = 0; index < 14; index += 1) {
    now += FULL_BOSS.stages[2].intervalMs;
    events.step(now, pulsePoint, hitPlayer);
    if (events.tell) events.step(events.tell.resolvesAt, pulsePoint, hitPlayer);
  }
  assert.equal(events.boss.reinforcementWaves, FULL_BOSS.threats["threat.base"].waves);
  assert.equal(events.boss.reinforcements, 6);
  assert.equal(events.boss.hp, persistentHp);
  assert.equal(events.hitBoss(FULL_BOSS_ID, events.boss.hp, now + 2_000), true);
  assert.equal(events.boss.phase, "defeated");
  assert.equal(events.bossBody, undefined);
  assert.equal(events.hitBoss(FULL_BOSS_ID, 9, now + 2_001), false);
  assert.deepEqual(claims, [{ sourceId: site.id, kind: "boss", title: "title.warden", bossId: "boss.warden", gold: 85 }]);
});

test("the same Warden warnings punish standing still and permit real sidesteps", () => {
  function replay(kind, dodge) {
    const { events, sites, map } = fixture();
    const { cell, lair, arena } = sites.boss;
    const player = new Player({ col: lair.col, row: lair.row + (kind === "sweep" ? 3 : 5) });
    assert.equal(events.bossDiagnostics, undefined);
    events.enableBossDiagnostics();
    assert.ok(events.interact(0, cellCenter(cell), visible));
    let warning;
    let previous = cellCenter(lair);
    const hits = [];
    for (let now = 10; now <= 10_000; now += 10) {
      const tell = events.tell;
      if (tell?.kind === kind) {
        warning ??= tell;
        // Move only after seeing and standing inside the warning, using real terrain collision.
        if (dodge && covers(tell, player.cell)) {
          player.move(kind === "sweep" ? 1 : 0, kind === "pulse" ? 1 : 0, 10, map);
        }
      }
      events.step(now, player.position, (damage, at) => hits.push({ damage, at }));
      const point = events.boss.point;
      const here = worldToCell(point.x, point.y);
      assert.ok(Math.hypot(point.x - previous.x, point.y - previous.y) <= FULL_BOSS.position.speed / 100 + 1e-7);
      assert.ok(here.col >= arena.left && here.col <= arena.right && here.row >= arena.top && here.row <= arena.bottom);
      assert.ok(map.isWalkable(here));
      previous = point;
      if (warning && now === warning.resolvesAt) {
        assert.equal(events.bossAction, "recovering");
        assert.equal(events.tell, undefined);
        break;
      }
    }
    assert.ok(warning);
    assert.equal(warning.resolvesAt - warning.startsAt, FULL_BOSS.tellMs);
    return { warning, playerCell: player.cell, hits, diagnostics: events.bossDiagnostics, lair };
  }

  for (const kind of ["sweep", "pulse"]) {
    const standing = replay(kind, false);
    const dodging = replay(kind, true);
    assert.deepEqual(standing.warning, dodging.warning);
    assert.equal(covers(standing.warning, standing.playerCell), true);
    assert.equal(covers(dodging.warning, dodging.playerCell), false);
    assert.equal(standing.hits.find(({ at }) => at === standing.warning.resolvesAt)?.damage,
      kind === "sweep" ? FULL_BOSS.threats["threat.base"].sweepDamage : FULL_BOSS.threats["threat.base"].pulseDamage);
    assert.ok(!dodging.hits.some(({ at }) => at === dodging.warning.resolvesAt));
    if (kind === "pulse") {
      const move = standing.diagnostics.find(({ kind: eventKind }) => eventKind === "reposition");
      assert.equal(move.reason, "range");
      assert.equal(move.route.length, 2);
      assert.deepEqual(standing.warning.from, cellCenter({ col: standing.lair.col, row: standing.lair.row + 2 }));
    }
  }
});

test("new cover can protect the warned area, while removing cover cannot add an unwarned hit", () => {
  for (const placedBeforeWarning of [false, true]) {
    const { map, events, sites } = fixture();
    const { cell, lair } = sites.boss;
    const playerCell = { col: lair.col, row: lair.row + 3 };
    const wallCell = { col: lair.col, row: lair.row + 2 };
    const player = cellCenter(playerCell);
    const towerCell = { col: lair.col, row: lair.row + 1 };
    const hits = [];
    const hitPlayer = (damage, at) => hits.push({ damage, at });
    const buildWall = () => map.placeBuilding("wall", wallCell, R1.wall.hp);
    const tower = map.placeBuilding("tower", towerCell, R1.tower.hp);
    assert.ok(tower);
    if (placedBeforeWarning) assert.ok(buildWall());
    assert.ok(events.interact(0, cellCenter(cell), visible));
    events.step(FULL_BOSS.activationMs, player, hitPlayer);
    const startsAt = FULL_BOSS.activationMs + FULL_BOSS.firstAttackMs;
    events.step(startsAt, player, hitPlayer);
    const tell = events.tell;
    assert.ok(tell);
    assert.equal(covers(tell, playerCell), !placedBeforeWarning);
    const wall = placedBeforeWarning ? map.removeBuilding(wallCell) : buildWall();
    assert.ok(wall);
    assert.ok(map.removeBuilding(towerCell));
    const newTower = map.placeBuilding("tower", towerCell, R1.tower.hp);
    assert.notEqual(tower.id, newTower.id);
    events.step(startsAt + 10, player, hitPlayer);
    assert.deepEqual(events.tell.from, tell.from);
    assert.deepEqual(events.tell.to, tell.to);
    assert.equal(events.tell.resolvesAt, tell.resolvesAt);
    assert.equal(covers(events.tell, playerCell), false);
    events.step(tell.resolvesAt, player, hitPlayer);
    assert.deepEqual(hits, []);
    assert.equal(map.getBuilding(towerCell).hp, newTower.hp - FULL_BOSS.threats["threat.base"].buildingDamage);
    if (!placedBeforeWarning) {
      assert.equal(map.getBuilding(wallCell).hp, wall.hp - FULL_BOSS.threats["threat.base"].buildingDamage);
    }
  }
});

test("obscured players cannot steer the Warden through walls", () => {
  function warningBehindCover(dx, dy) {
    const { map, sites, events } = fixture();
    const { lair, cell } = sites.boss;
    const eastWall = map.placeBuilding("wall", { col: lair.col + 2, row: lair.row }, R1.wall.hp);
    assert.ok(eastWall);
    assert.ok(map.placeBuilding("wall", { col: lair.col, row: lair.row + 2 }, R1.wall.hp));
    const hidden = { col: lair.col + dx, row: lair.row + dy };
    const player = cellCenter(hidden);
    assert.ok(events.interact(0, cellCenter(cell), visible));
    events.enableBossDiagnostics();
    events.step(FULL_BOSS.activationMs, player, () => {});
    events.step(FULL_BOSS.activationMs + FULL_BOSS.firstAttackMs, player, () => {});
    const warning = events.bossDiagnostics.find(({ kind }) => kind === "warning");
    assert.deepEqual(warning.target, { kind: "building", cell: eastWall.cell, id: eastWall.id });
    assert.equal(covers(warning.tell, hidden), false);
    return warning.tell;
  }
  assert.deepEqual(warningBehindCover(4, 0), warningBehindCover(0, 4));
});

test("the Warden closes a longer gap in short arena moves and returns when the player leaves", () => {
  const { sites, events, map } = fixture();
  const { lair, cell, arena } = sites.boss;
  const player = new Player({ col: lair.col + 3, row: lair.row + 3 });
  const home = cellCenter(lair);
  events.enableBossDiagnostics();
  assert.ok(events.interact(0, cellCenter(cell), visible));
  let pulse;
  let firstTellAt;
  let departed;
  for (let now = 10; now <= 16_000; now += 10) {
    if (events.tell?.kind === "sweep") firstTellAt ??= events.tell.startsAt;
    if (firstTellAt !== undefined && now >= firstTellAt + 1_200 && now < firstTellAt + 1_800) {
      player.move(1, 1, 10, map);
    }
    pulse ??= events.tell?.kind === "pulse" ? events.tell : undefined;
    if (pulse && !departed) {
      // The player leaves the arena in this fixture after the locked warning. Continued pursuit is invalid.
      player.reset({ col: arena.left - 2, row: lair.row });
      departed = true;
    }
    events.step(now, player.position, () => {});
    if (departed && events.boss.point.x === home.x && events.boss.point.y === home.y) break;
  }
  assert.ok(pulse);
  const moves = events.bossDiagnostics.filter(({ kind }) => kind === "reposition");
  assert.ok(moves.filter(({ reason }) => reason === "range").length > 1);
  assert.ok(moves.some(({ reason }) => reason === "return"));
  assert.ok(moves.every(({ route }) => route.length <= FULL_BOSS.position.steps));
  assert.deepEqual(events.boss.point, home);
});

test("a wall across the path interrupts a committed Warden move before overlap", () => {
  const { map, sites, events } = fixture();
  const { lair, cell } = sites.boss;
  const player = cellCenter({ col: lair.col, row: lair.row + 5 });
  events.enableBossDiagnostics();
  assert.ok(events.interact(0, cellCenter(cell), visible));
  const firstAttackAt = FULL_BOSS.activationMs + FULL_BOSS.firstAttackMs;
  const pulseReadyAt = firstAttackAt + FULL_BOSS.stages[1].intervalMs;
  for (let now = 10; now <= pulseReadyAt; now += 10) events.step(now, player, () => {});
  assert.equal(events.bossAction, "repositioning");
  const { route } = events.bossDiagnostics.find(({ kind }) => kind === "reposition");
  const wall = map.placeBuilding("wall", route[0], R1.wall.hp);
  assert.ok(wall);
  for (let now = pulseReadyAt + 10; now <= pulseReadyAt + 100; now += 10) events.step(now, player, () => {});
  assert.equal(events.bossAction, "seeking");
  assert.equal(events.bossDiagnostics.at(-1).outcome, "blocked");
  assert.ok(events.boss.point.y + FULL_BOSS.radius <= route[0].row * TILE_SIZE);
  assert.equal(events.tell, undefined);
});

test("Warden canvas cues use only currently visible warning cells, entrances and body", () => {
  const here = { col: 3, row: 4 };
  const hidden = { col: 7, row: 8 };
  const from = cellCenter(hidden);
  for (const kind of ["sweep", "pulse"]) {
    const run = {
      time: 500, markers: [], forces: { enemies: [] }, collapse: {},
      build: { groups: [], cards: [], activeFlares: [], attackEffects: [] },
      field: { map: { getBuildings: () => [] } },
      events: {
        sites: [], pickups: [],
        tell: { kind, startsAt: 0, resolvesAt: 1_000, from, to: cellCenter(here), cells: [here, hidden], gates: [here, hidden] },
        bossBody: { point: from, radius: FULL_BOSS.radius, hp: 585 },
        boss: { maxHp: 585, stage: 1 },
      },
      isVisible: ({ col, row }) => col === here.col && row === here.row,
    };
    const calls = [];
    const ctx = Object.fromEntries(["save", "restore", "beginPath", "fill", "stroke", "fillRect", "strokeRect",
      "moveTo", "lineTo", "arc", "fillText"].map((name) => [name, (...args) => calls.push([name, ...args])]));
    drawFullField(ctx, run);
    assert.deepEqual(calls.filter(([name]) => name === "fillRect"), [
      ["fillRect", here.col * TILE_SIZE, here.row * TILE_SIZE, TILE_SIZE, TILE_SIZE],
      ["fillRect", cellCenter(here).x - 8, cellCenter(here).y - 8, 16, 16],
    ]);
    assert.deepEqual(calls.filter(([name]) => name === "fillText"), [["fillText", "!", cellCenter(here).x, cellCenter(here).y + 4]]);
    assert.equal(calls.filter(([name]) => name === "arc").length, kind === "pulse" ? 1 : 0);
    assert.equal(calls.filter(([name]) => name === "moveTo").length, kind === "sweep" ? 1 : 0);
  }
});

test("finite pressure scales newborns, keeps authentic survivors and never rewards a collapsed Warden", () => {
  const { field, map, spawn, forces, events, sites, claims, campEvents } = fixture("threat.high", [], true);
  const noHit = () => {};
  const noFog = () => false;
  const initial = field.pressure.patrols.reduce((total, patrol) => total + patrol.count, 0);
  forces.update(10, 10, spawn, noHit, noFog);
  assert.equal(forces.enemies.length, initial);
  assert.equal(forces.camp.wakeAt, 60_000);
  const original = forces.enemies.find(({ source }) => source === "patrol");
  const initialHp = original.hp;
  const before = { col: Math.floor(original.point.x / 24), row: Math.floor(original.point.y / 24) };
  forces.update(2_010, 2_000, spawn, noHit, noFog);
  assert.ok(forces.enemies.some(({ point, source }) => source === "patrol"
    && (Math.floor(point.x / 24) !== before.col || Math.floor(point.y / 24) !== before.row)));
  assert.equal(original.lastSeen, undefined);
  forces.hitCamp(1, 2_020);
  forces.update(2_030, 10, spawn, noHit, noFog);
  const earlyCamp = forces.enemies.find(({ source }) => source === "camp");
  assert.ok(earlyCamp && earlyCamp.deployed);
  const earlyHp = earlyCamp.hp;
  forces.update(730_000, 100, spawn, noHit, noFog);
  const newEnemy = forces.enemies.filter(({ source }) => source === "camp").at(-1);
  assert.ok(newEnemy.maxHp > earlyHp);
  assert.equal(original.hp, initialHp);
  assert.equal(earlyCamp.hp, earlyHp);
  const beacon = cellCenter(sites.boss.cell);
  assert.ok(events.interact(730_000, beacon, visible));
  events.step(730_000 + FULL_BOSS.activationMs, beacon, noHit);
  assert.equal(events.boss.maxHp, FULL_BOSS.threats["threat.high"].hp);
  for (let index = 1; index <= 130; index += 1) {
    forces.update(731_200 + index * 1_100, 10, beacon, noHit, noFog);
  }
  assert.ok(forces.enemies.length + 1 <= field.pressure.globalLimit);
  assert.ok(forces.enemies.filter(({ source }) => source === "camp").length <= field.pressure.limits.camp);
  const spawned = forces.stats.spawned;
  const survivors = forces.enemies.length;
  const campAt = 875_000;
  forces.hitCamp(forces.camp.hp, campAt);
  forces.update(campAt + 100_000, 10, beacon, noHit, noFog);
  assert.equal(forces.stats.spawned, spawned);
  assert.equal(forces.enemies.length, survivors);
  assert.equal(campEvents.length, 1);
  assert.equal(map.invalidateRowsFrom(sites.boss.lair.row), true);
  events.discardInvalidTerrain();
  assert.equal(events.boss.phase, "lost");
  assert.equal(events.bossBody, undefined);
  assert.equal(events.hitBoss(FULL_BOSS_ID, events.boss.hp, campAt + 100_010), false);
  assert.deepEqual(claims, []);
});
