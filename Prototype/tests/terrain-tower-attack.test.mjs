import assert from "node:assert/strict";
import test from "node:test";
import {
  selectTerrainTowerAttack, terrainTowerCoverage, terrainTowerMuzzles, terrainTowerRayClear, terrainTowerRayEnd,
} from "../src/terrain-tower-attack.ts";
import { hasTowerLineOfSight } from "../src/tower-attack.ts";
import { TerrainMap } from "../src/terrain.ts";

const cell = (col, row) => ({ col, row });
const center = ({ col, row }) => ({ x: col + 0.5, y: row + 0.5 });

function terrain(make) {
  const layout = Array.from({ length: 32 }, (_, row) =>
    Array.from({ length: 18 }, (_, col) => row === 30 && col === 1 ? "S" : row === 30 && col === 2 ? "G" : make(col, row)).join(""));
  return new TerrainMap(layout, { autoMerge: false });
}

test("edge-center barrels use exposed terrain rather than walkability, including water and friendly walls", () => {
  const tower = cell(4, 5);
  const map = terrain((x, y) => x === 5 && y === 5 ? "." : x === 4 && y === 6 ? "~"
    : x === 4 && y === 4 ? "+" : "#");
  assert.ok(map.placeBuilding("wall", cell(5, 5)));
  const muzzles = terrainTowerMuzzles(map, tower);
  assert.deepEqual(muzzles.map(({ index, normal }) => [index, normal]), [[1, { x: 1, y: 0 }], [2, { x: 0, y: 1 }]]);
  const [east, south] = muzzles;
  assert.ok(east.origin.x > 5 && east.origin.x - 5 < 1e-4);
  assert.equal(east.origin.y, 5.5);
  assert.equal(south.origin.x, 4.5);
  assert.ok(south.origin.y > 6 && south.origin.y - 6 < 1e-4);
  assert.ok(terrainTowerRayClear(map, east.origin, center(cell(5, 5))));
  assert.ok(terrainTowerRayClear(map, south.origin, center(cell(4, 6))));
});

test("one narrow corridor accepts a long shot from the visible side instead of the blocked tile center", () => {
  const tower = cell(4, 5);
  const map = terrain((col, row) => col === 5 && row > 0 && row < 13 ? "." : "+");
  const [muzzle] = terrainTowerMuzzles(map, tower);
  assert.ok(muzzle);
  const point = center(cell(5, 9));
  assert.equal(hasTowerLineOfSight(map, center(tower), point, true), false);
  for (const kind of ["standard", "burst", "piercing"]) {
    const attack = selectTerrainTowerAttack(map, [muzzle], kind, 5, [{ id: 1, point }]);
    assert.ok(attack, kind);
    assert.deepEqual([attack.from, attack.ids], [muzzle.origin, [1]], kind);
    assert.ok(terrainTowerRayClear(map, attack.from, attack.to), kind);
  }
  const coverage = terrainTowerCoverage(map, muzzle, 5);
  assert.deepEqual(coverage[0], muzzle.origin);
  assert.ok(coverage.some(({ y }) => y > point.y));
  assert.ok(coverage.every((p) => p.x >= muzzle.origin.x));
  assert.ok(coverage.every((p) => terrainTowerRayClear(map, muzzle.origin, p)));
});

test("muzzles cannot shoot behind their outward face or select opponents in blocked terrain", () => {
  const map = terrain((col, row) => col === 4 && row === 5 ? "+" : col === 7 ? "#" : ".");
  const [east] = terrainTowerMuzzles(map, cell(4, 5)).filter(({ index }) => index === 1);
  const candidates = [{ id: 1, point: center(cell(3, 5)) }, { id: 2, point: center(cell(8, 5)) }];
  for (const kind of ["standard", "piercing", "burst"]) {
    assert.equal(selectTerrainTowerAttack(map, [east], kind, 7, candidates), undefined);
  }
  const from = east.origin;
  const to = terrainTowerRayEnd(map, from, center(cell(8, 5)));
  assert.ok(to.x >= 6.999 && to.x < 7);
  assert.ok(terrainTowerRayClear(map, from, to));
});

test("an obstruction in the muzzle cell clips the path at zero, while the underlying open tile remains exposed", () => {
  const map = terrain((col, row) => col === 4 && row === 5 ? "+" : ".");
  assert.ok(map.placeBuilding("economy", cell(5, 5)));
  const [east] = terrainTowerMuzzles(map, cell(4, 5)).filter(({ index }) => index === 1);
  assert.ok(east);
  assert.deepEqual(terrainTowerCoverage(map, east, 5), []);
  const target = center(cell(6, 5));
  assert.equal(terrainTowerRayClear(map, east.origin, target), false);
  assert.deepEqual(terrainTowerRayEnd(map, east.origin, target), east.origin);
});

test("piercing prefers one angled trajectory reaching four bodies and excludes a fifth", () => {
  const map = terrain((col, row) => col === 4 && row === 5 ? "+" : ".");
  const [east] = terrainTowerMuzzles(map, cell(4, 5)).filter(({ index }) => index === 1);
  const foes = [1, 2, 3, 4, 5].map((id) => ({
    id, point: { x: east.origin.x + id, y: east.origin.y + 0.45 * id },
  }));
  const distractor = { id: 10, point: { x: east.origin.x + 0.6, y: east.origin.y - 0.2 } };
  const selected = selectTerrainTowerAttack(map, [east], "piercing", 7, [...foes.toReversed(), distractor]);
  assert.ok(selected);
  assert.deepEqual(selected.ids, [1, 2, 3, 4]);
  assert.equal(selected.primaryId, 1);
  assert.ok(Math.abs((selected.to.y - selected.from.y) / (selected.to.x - selected.from.x) - 0.45) < 1e-8);
  assert.ok(Math.abs(Math.hypot(selected.to.x - selected.from.x, selected.to.y - selected.from.y) - 7) < 1e-8);
});

test("piercing applies body and beam width only inside its clipped centerline", () => {
  const map = terrain((col, row) => col === 4 && row === 5 ? "+" : col === 8 ? "#" : ".");
  const [east] = terrainTowerMuzzles(map, cell(4, 5)).filter(({ index }) => index === 1);
  const candidates = [
    { id: 1, point: { x: 6, y: east.origin.y } },
    { id: 2, point: { x: 7.5, y: east.origin.y + 0.245 } },
    { id: 3, point: { x: 8.6, y: east.origin.y } },
  ];
  const shot = selectTerrainTowerAttack(map, [east], "piercing", 7, candidates);
  assert.ok(shot);
  assert.deepEqual(shot.ids, [1, 2]);
  assert.ok(shot.to.x < 8);
});

test("burst starts splash rays at the actual hit point and still stops at solid cells", () => {
  const map = terrain((col, row) => col === 7 && row === 6 ? "+" : ".");
  assert.ok(map.placeBuilding("wall", cell(8, 5)));
  const impactPoint = center(cell(7, 5));
  assert.equal(terrainTowerRayClear(map, impactPoint, center(cell(7, 7))), false);
  assert.equal(terrainTowerRayClear(map, impactPoint, center(cell(9, 5))), true);
});
