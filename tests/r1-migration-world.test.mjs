import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { nextExpeditionRandomState } from "../src/generated-map.ts";
import { cellCenter, TILE_SIZE, worldToCell } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { createR1World, R1_CAMP, R1_ENTRY } from "../src/r1-world.ts";

const readFixture = (name) => JSON.parse(readFileSync(new URL("./fixtures/" + name, import.meta.url), "utf8"));
const fixture = readFixture("r1-world-v1.json");

for (const { seed, states } of fixture.randomVectors) {
  test("expedition random sequence v1 matches the portable vector for " + seed, () => {
    let state = seed;
    for (const expected of states) {
      state = nextExpeditionRandomState(state);
      assert.equal(state, expected);
    }
  });
}

for (const { seed, fingerprint, tiles } of fixture.maps) {
  test("R1 world keeps its versioned metadata, fingerprint and selected tiles for " + seed.requested, () => {
    const { metadata, map } = createR1World(seed.requested);
    const { schemaVersion, columns, rows, generator, recipe, random } = fixture;
    assert.deepEqual(JSON.parse(JSON.stringify(metadata)), {
      schemaVersion, columns, rows, generator, recipe, random, seed, fingerprint,
    });
    assert.deepEqual(map.spawn, fixture.spawn);
    assert.deepEqual(R1_CAMP, fixture.camp);
    assert.deepEqual(R1_ENTRY, fixture.entry);
    for (const { col, row, ...expected } of [...fixture.expectedCommonTiles, ...tiles]) {
      const { terrain, terrainLevel, hp } = map.getCell({ col, row });
      assert.deepEqual({ terrain, terrainLevel, hp }, expected, "tile " + col + "," + row);
    }
  });
}

test("R1 content and portable behavior use the same stable IDs, units and version", () => {
  const rules = readFixture("r1-portable-rules-v1.json");
  const content = JSON.parse(JSON.stringify(R1));
  assert.deepEqual(content, R1);
  assert.equal(content.schemaVersion, 1);
  assert.equal(content.contentVersion, rules.contentVersion);
  const ids = [content.player, content.pistol, content.tower, content.wall, content.enemy.soldier,
    content.enemy.heavy, content.camp].map(({ id }) => id);
  assert.deepEqual(ids, ["actor.player", "weapon.pistol", "building.basic_tower", "building.basic_wall",
    "enemy.soldier", "enemy.heavy", "camp.southern"]);
  assert.equal(rules.units.tileSizePx, TILE_SIZE);
  assert.deepEqual(cellCenter({ col: 19, row: 92 }), { x: 468, y: 2220 });
  assert.deepEqual(worldToCell(24, 23.999), { col: 1, row: 0 });
});
