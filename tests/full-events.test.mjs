import assert from "node:assert/strict";
import test from "node:test";
import { FullEvents, FULL_BOSS, FULL_BOSS_ID } from "../src/full-events.ts";
import { createFullWorld } from "../src/full-world.ts";
import { cellCenter } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { BLUEPRINT_IDS } from "../src/r2-config.ts";

const visible = () => true;
const covers = (tell, cell) => tell.cells.some(({ col, row }) => col === cell.col && row === cell.row);

function fixture(threat = "threat.base", known = []) {
  const field = createFullWorld(12, threat);
  const map = field.map;
  const spawn = cellCenter(map.spawn);
  const claims = [];
  const campEvents = [];
  const forces = new R1Enemies(map, field.camp, field.entry, map.spawn, (event) => campEvents.push(event), field.pressure);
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

test("finite pressure scales newborns, keeps authentic survivors and never rewards a collapsed Warden", () => {
  const { field, map, spawn, forces, events, sites, claims, campEvents } = fixture("threat.high");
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
