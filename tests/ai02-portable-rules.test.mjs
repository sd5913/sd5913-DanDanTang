import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { FULL_THREATS } from "../src/full-world.ts";
import { cellCenter, TILE_SIZE, worldToCell } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Enemies } from "../src/r1-enemies.ts";
import { TerrainMap } from "../src/terrain.ts";

const vectors = JSON.parse(readFileSync(new URL("fixtures/ai02-portable-rules-v1.json", import.meta.url), "utf8"));
const grid = ([col, row]) => ({ col, row });
const center = (pair) => cellCenter(grid(pair));

function rectangle([left, top, right, bottom]) {
  const cells = [];
  for (let row = top; row <= bottom; row += 1) {
    for (let col = left; col <= right; col += 1) cells.push({ col, row });
  }
  return cells;
}

function fixture(mapId, { threat = "threat.base", encounter, blocker, blockerCell } = {}) {
  const setup = vectors.maps[mapId];
  const { columns, rows, fill, border, playerSpawn, camp, entry, exits, rallyRectangle, corridor } = setup;
  const layout = Array.from({ length: rows }, (_, y) => Array.from({ length: columns }, (_, x) =>
    border && (x === 0 || y === 0 || x === columns - 1 || y === rows - 1) ? border : fill));
  for (const { col, row } of corridor ? rectangle(corridor) : []) layout[row][col] = ".";
  if (blocker === "#" || blocker === "+") layout[blockerCell[1]][blockerCell[0]] = blocker;
  layout[camp[1]][camp[0]] = "#";
  layout[playerSpawn[1]][playerSpawn[0]] = "S";
  const map = new TerrainMap(layout.map((row) => row.join("")), { autoMerge: false });
  if (blocker === R1.wall.id) assert.ok(map.placeBuilding("wall", grid(blockerCell), R1.wall.hp));
  const encounters = encounter ? [{
    id: "encounter.test", entry: grid(encounter), route: [grid(encounter)], tier: 1, source: "patrol", count: 1,
  }] : [];
  const battle = new R1Enemies(map, grid(camp), grid(entry), map.spawn, undefined, {
    ...FULL_THREATS[threat], tactics: true, patrols: [],
    ai02: { encounters, rallyCells: rectangle(rallyRectangle), exitCells: exits.map(grid) },
  });
  let at = 0;
  let player = center(playerSpawn);
  return {
    map, battle,
    setPlayer(point) { player = point; },
    advance(until) {
      while (at < until) {
        at += vectors.units.stepMs;
        battle.update(at, vectors.units.stepMs, player, () => {});
      }
    },
    birthAt(time) {
      battle.update(time, vectors.units.stepMs, player, () => {});
    },
  };
}

test("AI02 portable fixture uses the shared simulation and sight units", () => {
  assert.equal(vectors.units.tileSizePx, TILE_SIZE);
  assert.equal(vectors.units.stepMs, R1.stepMs);
  assert.equal(vectors.discovery.targetContentId, R1.player.id);
  assert.equal(vectors.discovery.rangePx, R1.enemy.senseRange);
  assert.equal(vectors.birthStrength.soldierContentId, R1.enemy.soldier.id);
  assert.equal(vectors.birthStrength.heavyContentId, R1.enemy.heavy.id);
});

for (const expected of vectors.production) {
  test(expected.threatId + " produces once per cycle and freezes a 50-member raid", () => {
    const replay = fixture("boxedFloor", { threat: expected.threatId });
    const { battle } = replay;
    assert.equal(battle.enemies.length, 0);
    replay.advance(expected.emptyAtMs);
    assert.equal(battle.enemies.length, 0);
    replay.advance(expected.firstBirthAtMs);
    assert.equal(battle.camp.firstSpawnAt, expected.firstBirthAtMs);
    assert.equal(battle.enemies[0].hp, expected.firstBirthHp);
    assert.equal(battle.enemies[0].passive, true);
    replay.advance(expected.fortyNineAtMs);
    assert.equal(battle.camp.rally, expected.raidSize - 1);
    assert.deepEqual(battle.raidSnapshot(), []);
    assert.ok(battle.enemies.every((unit) => unit.passive && !unit.aggroTargetId));
    replay.advance(expected.raidAtMs - vectors.units.stepMs);
    assert.deepEqual(battle.raidSnapshot(), []);
    replay.advance(expected.raidAtMs);
    const [raid] = battle.raidSnapshot();
    assert.equal(raid.formedAt, expected.raidAtMs);
    assert.equal(raid.memberIds.length, expected.raidSize);
    assert.equal(new Set(raid.memberIds).size, expected.raidSize);
    assert.deepEqual(battle.enemies.filter((unit) => unit.raidId === raid.id).map((unit) => unit.id), raid.memberIds);
    assert.equal(battle.enemies.some((unit) => unit.passive), false);
  });
}

test("AI02 birth HP uses the historical stage and does not advance with the campaign clock", () => {
  const { stageMilliseconds, baseSoldierHp, highFirstHeavyBirth } = vectors.birthStrength;
  for (const [ordinal, atMs] of stageMilliseconds.entries()) {
    const replay = fixture("boxedFloor");
    replay.birthAt(Math.max(vectors.production[0].firstBirthAtMs, atMs));
    const [unit] = replay.battle.enemies;
    assert.equal(unit.kind, "soldier");
    assert.equal(unit.maxHp, baseSoldierHp[ordinal]);
    replay.birthAt(stageMilliseconds.at(-1) + 10);
    assert.equal(unit.maxHp, baseSoldierHp[ordinal]);
    assert.equal(unit.hp, baseSoldierHp[ordinal]);
  }
  const high = fixture("boxedFloor", { threat: "threat.high" });
  high.advance(highFirstHeavyBirth.atMs);
  const unit = high.battle.enemies[highFirstHeavyBirth.ordinal - 1];
  assert.equal(unit.kind, "heavy");
  assert.equal(unit.hp, highFirstHeavyBirth.hp);
  assert.equal(unit.bornAt, highFirstHeavyBirth.atMs);
});

for (const [index, expected] of vectors.discovery.cases.entries()) {
  test("AI02 discovery circle and material case " + (index + 1), () => {
    const { encounterEntry, blockerCell, targetContentId } = vectors.discovery;
    const replay = fixture("boxedFloor", { encounter: encounterEntry, blockerCell, blocker: expected.blocker });
    const [unit] = replay.battle.enemies;
    const [dx, dy] = expected.playerOffsetFromBirthPx;
    replay.setPlayer({ x: unit.point.x + dx, y: unit.point.y + dy });
    replay.advance(vectors.units.stepMs);
    assert.equal(unit.aggroTargetId, expected.lockOnFirstStep ? targetContentId : undefined);
    assert.equal(unit.aggroAt, expected.lockOnFirstStep ? vectors.units.stepMs : undefined);
  });
}

function pursueThroughWall() {
  const setup = vectors.pursuit;
  const replay = fixture("singleLane", { encounter: setup.encounterEntry });
  const [unit] = replay.battle.enemies;
  replay.setPlayer(center(setup.initialPlayerCell));
  replay.advance(vectors.units.stepMs);
  assert.equal(unit.aggroTargetId, R1.player.id);
  const wall = replay.map.placeBuilding("wall", grid(setup.wallCell), setup.wallHp);
  assert.ok(wall);
  replay.setPlayer(center(setup.separatedPlayerCell));
  replay.advance(setup.holdUntilMs);
  assert.equal(unit.aggroTargetId, R1.player.id);
  assert.equal(unit.wall?.id, wall.id);
  assert.ok(replay.battle.stats.wallHits > 0);
  return { ...replay, unit, wall, setup };
}

test("AI02 chases the same live target through a legal breach after prolonged occlusion", () => {
  const { battle, unit, wall, setup, map, advance } = pursueThroughWall();
  advance(setup.breachDeadlineMs);
  assert.equal(map.getBuilding(wall.cell), undefined);
  assert.equal(unit.aggroTargetId, R1.player.id);
  assert.ok(worldToCell(unit.point.x, unit.point.y).col > wall.cell.col);
  assert.equal(battle.stats.lastBreachCell.col, wall.cell.col);
});

test("AI02 abandons a wall when the same player reaches the open side", () => {
  const { unit, wall, setup, map, setPlayer, advance } = pursueThroughWall();
  const hp = map.getBuilding(wall.cell).hp;
  setPlayer(center(setup.initialPlayerCell));
  advance(setup.returnToOpenSideDeadlineMs);
  assert.equal(map.getBuilding(wall.cell).hp, hp);
  assert.equal(unit.aggroTargetId, R1.player.id);
  assert.equal(unit.wall, undefined);
  assert.ok(worldToCell(unit.point.x, unit.point.y).col < wall.cell.col - 1);
});
