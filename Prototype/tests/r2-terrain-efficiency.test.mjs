import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { cellCenter } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { BLUEPRINT_IDS, R2 } from "../src/r2-config.ts";
import { R2Run } from "../src/r2-run.ts";
import { createR2World } from "../src/r2-world.ts";

const replay = JSON.parse(readFileSync(new URL("./fixtures/r2-terrain-efficiency-v1.json", import.meta.url)));
const miningResearch = "research.player.mining";
const dxy = [[0, -1], [-1, 0], [1, 0], [0, 1]];
const tiers = replay.strata.map(({ tier }) => tier);

function isolatedRun(seed) {
  const run = new R2Run(seed, "run.terrain-efficiency-replay", [], false);
  // Suppress combat only in this fixture. Route movement, spending, mining and extraction use run actions.
  run.forces.hitCamp(R1.camp.hp, 0);
  assert.equal(run.forces.enemies.length, 0);
  return run;
}

function advance(run, until) {
  while (run.phase === "playing" && run.time < until) run.step(0, 0, undefined);
}

function placeForControlledReplay(run, cell) {
  assert.equal(run.field.map.isWalkable(cell), true);
  run.player.reset(cell);
  run.step(0, 0, undefined);
}

function prepareResearchBase(run, level) {
  const { col, row } = run.field.map.spawn;
  const base = { col: col + 1, row };
  const budget = R2.base.cost + R2.research.prices.slice(0, level).reduce((sum, price) => sum + price, 0) + R1.tower.cost;
  // Credit a fixed setup budget for this isolated comparison. The opening budget uses actual mining instead.
  for (let id = 0; run.armory.gold < budget; id++) run.armory.creditKill(id);
  assert.equal(run.confirm("base", base), undefined);
  return base;
}

function improveMining(run, base) {
  assert.equal(run.buyResearch(base, "player"), true);
  const offer = run.progression.pending;
  assert.ok(offer.choices.includes(miningResearch));
  assert.equal(run.chooseResearch(offer.id, miningResearch), true);
}

function trySmg(run) {
  placeForControlledReplay(run, run.pickups[0].cell);
  assert.equal(run.interact(), true);
  run.switchWeapon(2);
  assert.equal(run.weapons.slot, 2);
  assert.equal(run.weapons.hasUnlimitedSmg, false);
}

function walkOneCell(run, target) {
  const { col, row } = run.player.cell;
  const horizontal = target.col - col;
  const vertical = target.row - row;
  assert.equal(Math.abs(horizontal) + Math.abs(vertical), 1);
  const center = cellCenter(target);
  const elapsedLimit = run.time + 500;
  while (Math.hypot(center.x - run.player.position.x, center.y - run.player.position.y) > 0.01) {
    assert.ok(run.phase === "playing" && run.time < elapsedLimit, `cannot walk to ${target.col},${target.row}`);
    run.step(horizontal, vertical, undefined);
  }
  assert.deepEqual(run.player.cell, target);
}

function excavate(run, cell) {
  const map = run.field.map;
  const tile = map.getCell(cell);
  assert.equal(tile.terrain, "dirt");
  const aim = cellCenter(cell);
  assert.deepEqual(run.armory.aimedSoil(run.player.position, aim, run.forces.enemies), cell);
  const shotsBefore = run.armory.shotsFired;
  const hitsBefore = run.armory.soilHitsByTier[tile.terrainLevel];
  const { intervalMs, reloadMs } = run.weapons.weapon;
  const deadline = run.time + reloadMs + tile.hp * (intervalMs + reloadMs + R1.stepMs);
  let reloads = 0;
  run.shoot(aim);
  if (run.armory.shotsFired > shotsBefore) {
    assert.equal(map.getCell(cell).hp, Math.max(0, tile.hp - run.armory.soilDamage));
  }
  while (map.getCell(cell).terrain === "dirt" && (run.weapons.ammo || run.weapons.reserve !== 0 || run.weapons.reloadUntil)) {
    assert.ok(run.phase === "playing" && run.time < deadline, `excavation stalled at ${cell.col},${cell.row}`);
    const reloadUntil = run.weapons.reloadUntil;
    run.step(0, 0, aim);
    if (reloadUntil && run.time >= reloadUntil) reloads += 1;
  }
  const hits = run.armory.soilHitsByTier[tile.terrainLevel] - hitsBefore;
  assert.equal(run.armory.shotsFired - shotsBefore, hits);
  return { hits, reloads, remainingHp: map.getCell(cell).hp };
}

test("the controlled replay measures mining cadence, movement, and finite SMG ammunition", (t) => {
  const { seed, positions, cases } = replay.controlled;
  assert.equal(R2.contentVersion, replay.contentVersion);
  assert.deepEqual(tiers.map((tier) => ({ tier, hp: R2.tiers[tier].hp, gold: R2.tiers[tier].reward })), replay.strata);
  for (const sample of cases) {
    for (const tier of [2, 3]) {
      for (const [index, size] of [1, 3].entries()) {
        const run = isolatedRun(seed);
        if (sample.miningLevel) {
          const base = prepareResearchBase(run, sample.miningLevel);
          for (let level = 0; level < sample.miningLevel; level++) improveMining(run, base);
        }
        if (sample.weapon === "smg") trySmg(run);
        const start = positions[tier];
        placeForControlledReplay(run, start);
        assert.equal(run.weapons.ammo, sample.magazine);
        assert.equal(run.weapons.reserve, sample.reserve);
        assert.equal(run.armory.soilDamage, sample.damage);
        const cells = Array.from({ length: size }, (_, i) => ({ col: start.col, row: start.row - i - 1 }));
        const startMs = run.time;
        let reloads = 0;
        for (const [step, cell] of cells.entries()) {
          assert.equal(run.field.map.getCell(cell).terrainLevel, tier);
          const result = excavate(run, cell);
          reloads += result.reloads;
          if (result.remainingHp > 0) break;
          if (step + 1 < cells.length) walkOneCell(run, cell);
        }
        const remainingHp = cells.map((cell) => run.field.map.getCell(cell).hp);
        const hits = run.armory.soilHitsByTier[tier];
        const cleared = remainingHp.filter((value) => value === 0).length;
        const elapsedMs = run.time - startMs;
        const expected = sample[tier][index];
        const label = `${sample.weapon} +${sample.miningLevel}, tier ${tier}, ${size} cells`;
        assert.equal(hits, expected.hits, label);
        assert.equal(elapsedMs, expected.clearMs ?? expected.exhaustedMs, label);
        assert.deepEqual(remainingHp, expected.remainingHp ?? cells.map(() => 0), label);
        assert.equal(run.armory.soilBreaksByTier[tier], cleared, label);
        assert.equal(run.armory.ledger.mining, cleared * replay.strata[tier - 1].gold, label);
        if (expected.exhaustedMs !== undefined) {
          assert.equal(run.weapons.ammo, 0);
          assert.equal(run.weapons.reserve, 0);
        }
        t.diagnostic(`${label} ${JSON.stringify({ hits, cleared, reloads, elapsedMs, remainingHp })}`);

        if (sample.weapon === "smg" && tier === 3 && size === 1) {
          run.switchWeapon(1);
          const remainder = excavate(run, cells[0]);
          assert.equal(remainder.hits, 8);
          assert.equal(remainder.remainingHp, 0);
          assert.equal(run.armory.ledger.mining, 4);
          assert.equal(run.armory.soilBreaksByTier[3], 1);
        }
      }
    }
  }
});

test("a partial break survives leaving sight, research, switching weapons, and a soil tower", () => {
  const { seed, positions } = replay.controlled;
  const { firstRoundHits, remainingBeforeResearch, afterResearchDamage, remainingHits } = replay.continuation;
  const run = isolatedRun(seed);
  const map = run.field.map;
  const base = prepareResearchBase(run, 1);
  trySmg(run);
  run.switchWeapon(1);
  const position = positions[2];
  const soil = { col: position.col, row: position.row - 1 };
  placeForControlledReplay(run, position);
  const aim = cellCenter(soil);
  const behind = { id: 42, point: cellCenter({ col: soil.col, row: soil.row - 1 }), radius: 2.5, hp: 6 };
  run.shoot(aim);
  assert.equal(map.getCell(soil).hp, 29);
  advance(run, run.time + R1.pistol.intervalMs);

  // Feed the real raycast an enemy behind the damaged face without spawning combat in this replay.
  assert.deepEqual(run.armory.aimedSoil(run.player.position, behind.point, [behind]), soil);
  run.armory.fire(run.time, run.player.position, behind.point, {
    enemies: [behind], camp: run.forces.camp,
    hitEnemy() { assert.fail("a bullet passed through unbroken soil"); },
    hitCamp() { assert.fail("an isolated camp cannot be hit"); },
  });
  assert.equal(map.getCell(soil).hp, 28);
  assert.equal(run.armory.shots.at(-1).hit, "soil");
  for (let hit = 2; hit < firstRoundHits; hit++) {
    advance(run, run.time + R1.pistol.intervalMs);
    run.shoot(aim);
  }
  assert.equal(run.armory.soilHitsByTier[2], firstRoundHits);
  assert.equal(run.armory.ledger.mining, 0);
  assert.equal(map.getCell(soil).hp, remainingBeforeResearch);
  assert.equal(map.isWalkable(soil), false);

  const reload = run.weapons.reloadUntil;
  assert.ok(reload > run.time);
  placeForControlledReplay(run, map.spawn);
  assert.equal(run.isVisible(soil), false);
  const ledger = { ...run.armory.ledger };
  assert.equal(run.buyPermit(base), false);
  assert.deepEqual(run.armory.ledger, ledger);
  assert.equal(run.progression.price("player"), 50);
  improveMining(run, base);
  run.switchWeapon(2);
  assert.equal(run.armory.soilDamage, afterResearchDamage);
  run.switchWeapon(1);
  assert.equal(run.weapons.ammo, 0);
  assert.equal(run.weapons.reloadUntil, reload);
  assert.equal(run.armory.soilDamage, afterResearchDamage);
  placeForControlledReplay(run, position);
  assert.equal(map.getCell(soil).hp, remainingBeforeResearch);

  assert.equal(run.confirm("tower", soil), undefined);
  assert.equal(map.towerSupportAt(soil), "soil");
  advance(run, reload);
  assert.equal(run.armory.aimedSoil(run.player.position, aim, []), undefined);
  const shotsBefore = run.armory.shotsFired;
  run.shoot(aim);
  assert.equal(run.armory.shotsFired, shotsBefore + 1);
  assert.equal(run.armory.shots.at(-1).hit, "blocked");
  assert.equal(map.getCell(soil).hp, remainingBeforeResearch);
  assert.equal(run.confirm("salvage", soil), undefined);
  const dismantling = map.getBuilding(soil);
  advance(run, run.time + R1.pistol.intervalMs);
  assert.equal(map.getBuilding(soil).id, dismantling.id);
  run.shoot(aim);
  assert.equal(run.armory.shotsFired, shotsBefore + 2);
  assert.equal(map.getCell(soil).hp, remainingBeforeResearch);
  advance(run, dismantling.dismantlesAt);
  assert.equal(map.getBuilding(soil), undefined);
  assert.equal(map.getCell(soil).hp, remainingBeforeResearch);
  assert.equal(map.getCell(soil).terrainLevel, 2);
  assert.equal(run.armory.ledger.refunds, R1.salvage.refund);
  assert.equal(run.armory.ledger.mining, 0);

  const result = excavate(run, soil);
  assert.equal(result.hits, remainingHits);
  assert.equal(result.remainingHp, 0);
  const firstBreak = run.armory.firstSoilBreakAt[2];
  assert.equal(firstBreak, run.time);
  run.shoot(aim);
  assert.equal(run.armory.soilBreaksByTier[2], 1);
  assert.equal(run.armory.firstSoilBreakAt[2], firstBreak);
  assert.equal(run.armory.ledger.mining, 3);
  assert.equal(map.isWalkable(soil), true);
  const restart = isolatedRun(seed);
  assert.equal(restart.field.map.getCell(soil).hp, 30);
  assert.equal(restart.armory.ledger.mining, 0);
});

function cellKey(map, { col, row }) { return row * map.columns + col; }
function cellFromKey(map, id) { return { col: id % map.columns, row: Math.floor(id / map.columns) }; }
function neighbors(map, { col, row }) {
  return dxy.map(([dx, dy]) => ({ col: col + dx, row: row + dy })).filter((cell) => map.isInside(cell));
}

// Minimize unmined HP first and distance second. Run this again after each waypoint so
// areas opened on the previous leg are free to cross. Each leg is optimal given its starting map.
function leastWorkRoute(map, startCell, endCell) {
  const start = cellKey(map, startCell);
  const goal = cellKey(map, endCell);
  const size = map.rows * map.columns;
  const cost = Array(size).fill(Infinity);
  const previous = new Int32Array(size).fill(-1);
  const frontier = new Set([start]);
  cost[start] = 0;
  while (frontier.size) {
    let next = -1;
    for (const id of frontier) if (next === -1 || cost[id] < cost[next]) next = id;
    if (next === goal) break;
    frontier.delete(next);
    for (const cell of neighbors(map, cellFromKey(map, next))) {
      const tile = map.getCell(cell);
      if (tile.terrain !== "empty" && tile.terrain !== "dirt") continue;
      const id = cellKey(map, cell);
      const candidate = cost[next] + tile.hp * (size + 1) + 1;
      if (candidate >= cost[id]) continue;
      cost[id] = candidate;
      previous[id] = next;
      frontier.add(id);
    }
  }
  assert.ok(Number.isFinite(cost[goal]), `no path to ${endCell.col},${endCell.row}`);
  const path = [];
  for (let id = goal; id !== start; id = previous[id]) path.push(cellFromKey(map, id));
  return path.reverse();
}

function walkPath(run, route) {
  const longestByTier = [0, 0, 0];
  let previousTier = 0;
  let streak = 0;
  for (const cell of route) {
    const tile = run.field.map.getCell(cell);
    if (tile.terrain === "dirt") {
      assert.equal(excavate(run, cell).remainingHp, 0);
      streak = tile.terrainLevel === previousTier ? streak + 1 : 1;
      longestByTier[tile.terrainLevel - 1] = Math.max(longestByTier[tile.terrainLevel - 1], streak);
    }
    previousTier = tile.terrainLevel;
    walkOneCell(run, cell);
  }
  return longestByTier;
}

function openingPocket(map, start) {
  const cells = [start];
  const seen = new Set([cellKey(map, start)]);
  const faces = [];
  for (const approach of cells) {
    for (const cell of neighbors(map, approach)) {
      const id = cellKey(map, cell);
      if (seen.has(id)) continue;
      seen.add(id);
      const tile = map.getCell(cell);
      if (map.isWalkable(cell)) cells.push(cell);
      else if (tile.terrain === "dirt") faces.push({ cell, approach, tier: tile.terrainLevel });
    }
  }
  return { cells, faces };
}

function availableBuildCells(run, kind, denial) {
  const map = run.field.map;
  const cells = [];
  for (let row = 0; row < map.rows; row++) {
    for (let col = 0; col < map.columns; col++) {
      const cell = { col, row };
      if (run.placement(kind, cell) === denial) cells.push(cell);
    }
  }
  return cells;
}

for (const routeCase of replay.routes) {
  const { seed } = routeCase;
  test(`seed ${seed} funds tower, wall, or base from reachable tier-I faces at zero opening balance`, (t) => {
    for (const { kind, cost, tierOneClears } of replay.openings.builds) {
      const run = isolatedRun(seed);
      const map = run.field.map;
      const start = openingPocket(map, map.spawn);
      assert.equal(run.armory.gold, 0);
      assert.equal(start.cells.length, replay.openings.connectedEmptyCells);
      assert.deepEqual(tiers.map((tier) => start.faces.filter((face) => face.tier === tier).length), replay.openings.adjacentSoilByTier);
      const openSites = availableBuildCells(run, kind, "insufficient-gold");
      assert.ok(openSites.length > 0);
      assert.equal(availableBuildCells(run, kind, undefined).length, 0);
      while (run.armory.gold < cost) {
        const { faces } = openingPocket(map, run.player.cell);
        const ore = faces.find(({ tier }) => tier === 1);
        assert.ok(ore, "starting budget must come from connected tier-I soil");
        walkPath(run, leastWorkRoute(map, run.player.cell, ore.approach));
        assert.equal(excavate(run, ore.cell).remainingHp, 0);
      }
      assert.equal(run.armory.soilBreaksByTier[1], tierOneClears);
      assert.deepEqual(tiers.slice(1).map((tier) => run.armory.soilHitsByTier[tier]), [0, 0]);
      const choices = availableBuildCells(run, kind, undefined);
      const connected = new Set(openingPocket(map, run.player.cell).cells.map((cell) => cellKey(map, cell)));
      const reachableChoices = choices.filter((cell) => connected.has(cellKey(map, cell)));
      const target = reachableChoices[0];
      assert.ok(target, `${kind} needs a legal visible placement when paid for`);
      const gold = run.armory.gold;
      assert.equal(run.confirm(kind, target), undefined);
      assert.equal(run.armory.gold, gold - cost);
      assert.equal(run.armory.ledger.spending, cost);
      assert.equal(map.isWalkable(target), kind !== "wall");
      t.diagnostic(`${kind} ${JSON.stringify({ startSites: openSites.length, paidSites: choices.length,
        connectedPaidSites: reachableChoices.length, target, gold, atMs: run.time })}`);
    }
  });

  test(`seed ${seed} replays real pistol-only movement to extraction and through all pickups`, (t) => {
    const historic = createR2World(seed, 1);
    const current = createR2World(seed);
    assert.equal(current.metadata.recipe.version, replay.layoutRecipeVersion);
    const adjusted = [...historic.world.layout];
    for (const { col, row, tier } of replay.gateOpenings) {
      const band = adjusted[row];
      assert.equal(band[col], String(tier));
      adjusted[row] = band.slice(0, col) + "." + band.slice(col + 1);
    }
    assert.deepEqual(current.world.layout, adjusted);

    for (const routeType of ["direct", "allPickups"]) {
      const run = isolatedRun(seed);
      const discovers = routeType === "allPickups";
      const waypoints = discovers ? run.pickups.map(({ cell }) => cell) : [];
      let steps = 0;
      let longestSeries = [0, 0, 0];
      for (const cell of [...waypoints, run.expedition.extraction]) {
        const route = leastWorkRoute(run.field.map, run.player.cell, cell);
        steps += route.length;
        const series = walkPath(run, route);
        longestSeries = longestSeries.map((length, index) => Math.max(length, series[index]));
        assert.equal(run.interact(), true);
      }
      const routeMs = run.time;
      assert.equal(run.extractionEndsAt, routeMs + R2.extraction.durationMs);
      advance(run, run.extractionEndsAt);
      assert.equal(run.phase, "won");
      assert.equal(run.forces.stats.spawned, 0);
      assert.equal(run.armory.ledger.spending, 0);
      assert.deepEqual(run.weapons.discoveredBlueprints, discovers ? BLUEPRINT_IDS : []);
      const soilByTier = tiers.map((tier) => run.armory.soilBreaksByTier[tier]);
      const hitsByTier = tiers.map((tier) => run.armory.soilHitsByTier[tier]);
      assert.deepEqual({ steps, soilByTier }, routeCase[routeType]);
      assert.deepEqual(longestSeries, replay.longestSeriesByTier);
      assert.deepEqual(hitsByTier, replay.strata.map(({ hp }, index) => soilByTier[index] * hp));
      assert.equal(run.armory.shotsFired, hitsByTier.reduce((sum, hits) => sum + hits, 0));
      assert.equal(run.armory.ledger.mining, replay.strata.reduce((sum, { gold }, index) => sum + gold * soilByTier[index], 0));
      assert.equal(run.armory.ledger.supplies, discovers ? R2.pickup.supplyGold : 0);
      const firstBreakMs = tiers.map((tier) => run.armory.firstSoilBreakAt[tier]);
      assert.ok(firstBreakMs.every(Number.isFinite));
      t.diagnostic(`${routeType} ${JSON.stringify({ steps, soilByTier, longestSeries, hitsByTier, firstBreakMs, routeMs,
        extractionMs: run.time, ledger: run.armory.ledger, gold: run.armory.gold })}`);
    }
  });
}
