import assert from "node:assert/strict";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

// This replay drives the current production rule entry points with a 10 ms simulation step.
// An optional path selects the candidate worktree. Browser and storage acceptance are separate.
const candidate = process.argv[2] ? resolve(process.argv[2]) : fileURLToPath(new URL("..", import.meta.url));
const load = (file) => import(pathToFileURL(resolve(candidate, "src", file)).href);
const [{ FullRun }, { cellCenter, worldToCell, TILE_SIZE }, { traceTowerRay }] = await Promise.all([
  load("full-run.ts"), load("player.ts"), load("tower-attack.ts"),
]);

const noHistory = { blueprintIds: [], elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [] };
const directions = [[0, -1], [-1, 0], [1, 0], [0, 1]];
const southern = {
  base: { col: 31, row: 117 }, service: { col: 31, row: 118 },
  wall: { col: 35, row: 122 }, wallPlacement: { col: 34, row: 122 },
  combat: { col: 34, row: 121 }, support: { col: 33, row: 120 },
  auxiliary: { col: 33, row: 123 }, shape: { col: 32, row: 121 },
};
const southOre = ({ col, row }) => col >= 13 && col <= 34 && row >= 103 && row < 127;
const key = ({ col, row }) => `${col},${row}`;
const sameCell = (a, b) => a.col === b.col && a.row === b.row;
const distance = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
const tiles = ({ x, y }) => ({ x: x / TILE_SIZE, y: y / TILE_SIZE });

function report(run, stage, findings = {}) {
  console.log(JSON.stringify({
    stage, runId: run.runId, seed: run.fullWorld.world.effectiveSeed, fingerprint: run.fullWorld.fingerprint, timeMs: run.time,
    position: run.player.cell, health: run.health, gold: run.armory.gold, ledger: { ...run.armory.ledger },
    campHp: run.forces.camp.hp, peakActive: run.forces.stats.peakActive, workingBases: run.workingBases,
    lostBases: run.forces.stats.basesDestroyed, lostGroundTowers: run.forces.stats.groundTowersDestroyed, ...findings,
  }));
}

class Driver {
  constructor(seed, suffix = "elements") {
    this.run = new FullRun(seed, `run.field-evidence-${seed}-${suffix}`, noHistory, false, "threat.base", undefined, { ai02: false });
    this.map = this.run.field.map;
    assert.equal(this.run.armory.gold, 0);
    assert.equal(this.run.workingBases, 0);
    assert.ok(Object.values(this.run.buildResearch.levels).every((level) => level === 0));
  }

  plan(wanted, tier, inside = () => true) {
    const start = this.run.player.cell;
    const queues = new Map([[0, [start]]]);
    const visited = new Map([[key(start), { cost: 0, cell: start }]]);
    while (queues.size) {
      const cost = Math.min(...queues.keys());
      const nextLayer = queues.get(cost);
      queues.delete(cost);
      for (const cell of nextLayer) {
        let node = visited.get(key(cell));
        if (node.cost !== cost) continue;
        if (wanted(cell, this.map.getCell(cell))) {
          const path = [];
          for (; node.previous; node = node.previous) path.push(node.cell);
          return path.reverse();
        }
        for (const [dx, dy] of directions) {
          const next = { col: cell.col + dx, row: cell.row + dy };
          if (!inside(next)) continue;
          const ground = this.map.getCell(next);
          const open = this.map.isWalkable(next);
          if (!open && (ground?.terrain !== "dirt" || ground.terrainLevel > tier || ground.buildingId)) continue;
          const nextCost = cost + (open ? 1 : 2 + Math.ceil(ground.hp / this.run.armory.soilDamage));
          const id = key(next);
          if ((visited.get(id)?.cost ?? Infinity) <= nextCost) continue;
          const layer = queues.get(nextCost) ?? [];
          layer.push(next);
          queues.set(nextCost, layer);
          visited.set(id, { cost: nextCost, cell: next, previous: node });
        }
      }
    }
  }

  nearbyEnemy(range = 186, prefer = () => true) {
    const { run, map } = this;
    const origin = run.player.position;
    let closest = range;
    let target;
    for (const body of run.forces.enemies) {
      const gap = distance(origin, body.point);
      if (gap >= closest || !prefer(body) || !run.isVisible(worldToCell(body.point.x, body.point.y))) continue;
      if (traceTowerRay(map, tiles(origin), tiles(body.point), false, true, true)) continue;
      closest = gap;
      target = body;
    }
    return target;
  }

  tick(horizontal = 0, vertical = 0, aim) {
    const { run } = this;
    run.step(horizontal, vertical, aim, 10);
    if (run.phase === "lost") {
      const latest = run.armory.shots.at(-1);
      throw new Error(`Run lost at ${run.time} ms in ${key(run.player.cell)}, cause ${run.lossCause}, last shot ${latest?.hit}`);
    }
  }

  follow(path) {
    for (const cell of path) {
      const target = cellCenter(cell);
      const began = this.run.time;
      while (distance(this.run.player.position, target) > 0.75) {
        const { x, y } = this.run.player.position;
        if (this.run.time - began > 60_000) throw new Error(`Stalled moving to ${key(cell)} from ${key(this.run.player.cell)}`);
        if (this.map.getCell(cell)?.terrain === "dirt") {
          this.tick(0, 0, this.nearbyEnemy(132)?.point ?? target);
        } else {
          this.tick(target.x - x, target.y - y, this.nearbyEnemy()?.point);
        }
      }
    }
  }

  go(cell, tier = 3) {
    const route = this.plan((point) => sameCell(point, cell), tier);
    assert.ok(route, `No tier-${tier} route from ${key(this.run.player.cell)} to ${key(cell)}`);
    this.follow(route);
    assert.deepEqual(this.run.player.cell, cell);
  }

  earn(cost) {
    const { run } = this;
    const startedAt = run.time;
    while (run.armory.gold < cost) {
      assert.ok(run.time - startedAt < 18 * 60_000, `Could not earn ${cost} within 18 simulation minutes`);
      const mining = this.plan((_cell, ground) => ground?.terrain === "dirt" && ground.terrainLevel === 1, 1, southOre);
      if (mining?.length) this.follow(mining);
      else {
        const waitStart = run.time;
        const waitGold = run.armory.gold;
        while (run.armory.gold < cost && run.time < waitStart + 30_000) {
          this.tick(0, 0, this.nearbyEnemy()?.point);
        }
        assert.ok(run.armory.gold > waitGold, `No income over thirty seconds while saving ${cost}`);
      }
    }
  }

  construct(kind, cell) {
    assert.equal(this.run.confirm(kind, cell), undefined, `Paid ${kind} at ${key(cell)}`);
    const built = this.map.getBuilding(cell);
    assert.ok(built);
    return built;
  }

  open() {
    this.earn(40);
    this.go(southern.service);
    this.construct("base", southern.base);
    this.construct("tower", southern.combat);
    this.construct("tower", southern.support);
    this.construct("tower", southern.auxiliary);
    this.go(southern.wallPlacement);
    this.construct("wall", southern.wall);
    this.go(southern.service);
    assert.ok(this.run.plainProduction);
    report(this.run, "paid-opening");
  }

  study(pool, id, level) {
    const { run } = this;
    while (run.buildResearch.level(id) < level) {
      const before = run.buildResearch.level(id);
      const quote = run.buildResearch.quote(pool, id);
      this.earn(quote.cost);
      this.go(southern.service);
      const gold = run.armory.gold;
      assert.ok(run.buyFullResearch(southern.base, pool, id),
        `${id} level ${before + 1}: price ${quote.cost}, gold ${gold}, base ${run.baseSource(southern.base)?.id ?? "lost"}`);
      const offer = run.buildResearch.offer;
      assert.ok(offer.choices.includes(id) && run.armory.gold === gold - offer.cost);
      assert.ok(run.chooseFullResearch(offer.id, id));
      assert.equal(run.buildResearch.level(id), before + 1);
      if (this.traceTowerResearch && pool === "tower") {
        report(run, "tower-research-payment", { id, level: before + 1, price: offer.cost });
      }
    }
  }

  evolve(form, cell) {
    const { run } = this;
    this.go(southern.service);
    let tower = this.map.getBuilding(cell);
    if (!tower) {
      this.earn(5);
      this.go(southern.service);
      tower = this.construct("tower", cell);
    }
    run.build.claim(run.baseSource(southern.base));
    const physical = run.build.cards.find((card) => card.cardId === form && (card.state === "ground" || card.state === "inventory"));
    assert.ok(physical, `The earned ${form} card exists`);
    assert.ok(run.build.beginDrag(physical.id));
    assert.equal(run.build.dropCard(cell), undefined);
    assert.equal(run.build.towerState(tower.id).formId, form);
    report(run, "paid-form", { form, sourceId: physical.sourceId, towerId: tower.id, levels: run.buildResearch.levels });
    return tower;
  }

  workshopTower() {
    const cells = [southern.combat, southern.support, southern.auxiliary, { col: 33, row: 121 }, { col: 31, row: 123 }];
    const intact = cells.find((cell) => {
      const tower = this.map.getBuilding(cell);
      return tower && this.run.build.towerState(tower.id)?.formId === "form.basic";
    });
    if (intact) return intact;
    const rebuilding = cells.find((cell) => this.run.placement("tower", cell) === undefined);
    assert.ok(rebuilding, "A legal southern workshop position is available");
    return rebuilding;
  }

  restoreSouthernBase() {
    const { run } = this;
    if (run.baseSource(southern.base)) return;
    this.repelFor(() => run.placement("base", southern.base) === undefined, 8_000);
    this.construct("base", southern.base);
    report(run, "replaced-lost-base-with-earned-gold");
  }

  salvageAuxiliaryTowers(retained) {
    const { run } = this;
    for (const cell of [southern.combat, southern.support, southern.auxiliary]) {
      const building = this.map.getBuilding(cell);
      if (!building || building.id === retained) continue;
      const route = this.plan((point) => !sameCell(point, cell)
        && Math.max(Math.abs(point.col - cell.col), Math.abs(point.row - cell.row)) === 1, 1);
      if (!route) continue;
      this.follow(route);
      if (run.placement("salvage", cell) !== undefined) continue;
      assert.equal(run.confirm("salvage", cell), undefined);
      this.repelFor(() => this.map.getBuilding(cell)?.id !== building.id, 1_000, false);
    }
    this.go(southern.service);
  }

  repelFor(predicate, durationMs, aim = true, prefer) {
    const limit = this.run.time + durationMs;
    while (!predicate() && this.run.time < limit) {
      const near = aim && this.nearbyEnemy(186, prefer);
      this.tick(0, 0, near?.point);
    }
    assert.ok(predicate(), `Combat result was not seen by ${key(this.run.player.cell)} at ${this.run.time}ms`);
  }

  claimCache(site) {
    const from = site.kind === "weapon-cache" ? 1 : -1;
    const outer = { col: site.cell.col + from * 5, row: site.cell.row };
    const gate = { col: site.cell.col + from * 4, row: site.cell.row };
    this.go(outer, 4);
    this.go(gate, 4);
    if (this.run.armory.gold >= 10) {
      for (const cell of [outer, { col: site.cell.col + from * 3, row: site.cell.row }]) {
        if (!this.run.placement("tower", cell)) this.construct("tower", cell);
      }
    }
    this.go(site.cell, 4);
    const interacts = () => this.run.nearbyEvent?.id === site.id && this.run.nearbyEvent.ready;
    this.repelFor(interacts, 25_000);
    assert.ok(this.run.interact());
    assert.equal(this.run.interact(), false);
    assert.equal(this.run.events.claims.filter(({ sourceId }) => sourceId === site.id).length, 1);
  }

  collect(site) {
    this.go(site.cell);
    assert.equal(this.run.nearbyEvent?.id, site.id);
    assert.ok(this.run.interact());
  }

  modules(element, forward, towerCell = forward ? { col: forward.col + 2, row: forward.row } : southern.combat) {
    const { run } = this;
    const moduleId = element.replace("element.", "module.");
    const sourceId = "first." + element;
    const base = forward ?? southern.base;
    const owner = this.map.getBuilding(towerCell) ?? this.construct("tower", towerCell);
    run.build.claim(run.baseSource(base));
    const cards = run.build.cards.filter((card) => card.cardId === moduleId && card.sourceId === sourceId);
    assert.equal(cards.length, 4);
    for (const card of cards) {
      assert.ok(run.build.beginDrag(card.id));
      assert.ok(run.build.stashDrag());
    }
    assert.equal(run.build.placeGroup(owner.id, moduleId, "square", 0), undefined);
    const group = run.build.groups.find(({ ownerId }) => ownerId === owner.id);
    assert.equal(group.recipe, "recipe." + element.split(".")[1] + (element === "element.gold" ? ".square" : ""));
    assert.equal(group.cells.length, 4);
    report(run, "earned-element-deployed", { element, group, sources: run.discoveriesAt });
    return owner;
  }

  extract() {
    this.go(this.run.fullWorld.extraction);
    assert.equal(this.run.interaction(), "extract");
    assert.equal(this.run.interact(), true);
    const start = this.run.time;
    while (this.run.phase === "playing" && this.run.time - start < 3_010) this.tick();
    assert.equal(this.run.phase, "won");
    assert.ok(this.run.forces.camp.hp > 0);
    report(this.run, "ordinary-extraction-rules", { discoveries: this.run.discovered, sourceCounters: this.run.forces.sources });
  }
}

function scenario(seed) {
  const driver = new Driver(seed);
  const { run } = driver;
  driver.open();
  driver.study("player", "research.player.mining", 3);
  driver.study("economy", "research.economy.mining", 3);
  if (seed === 2) {
    driver.study("tower", "research.tower.range", 10);
    const tower = driver.evolve("form.lookout", southern.shape);
    const scout = { col: tower.cell.col + 10, row: tower.cell.row };
    assert.equal(run.isVisible(scout), false);
    assert.equal(run.build.launchFlare(tower.id, scout), undefined);
    driver.tick();
    assert.ok(run.isVisible(scout));
    assert.equal(run.build.launchFlare(tower.id, scout), "cooldown");
    report(run, "lookout-scouted-new-terrain", { scout, flare: run.build.activeFlares[0], metrics: run.build.metrics.launchedFlares });
  } else if (seed === 3) {
    driver.study("tower", "research.tower.speed", 10);
    driver.evolve("form.extractor", southern.shape);
    driver.repelFor(() => run.build.metrics.extractedShares > 0, 30_000, false);
    assert.equal(run.build.metrics.forms["form.extractor"].hits, 0);
    assert.ok(run.armory.ledger.extraction > 0);
    driver.study("economy", "research.economy.extraction", 1);
    assert.ok(run.buildResearch.extractionMultiplier > 1);
    report(run, "extractor-earned-shares-with-zero-damage", { metrics: run.build.metrics.forms["form.extractor"],
      shares: run.build.metrics.extractedShares, extractionResearch: run.buildResearch.extractionMultiplier });
  }

  const cache = run.fullWorld.events.find(({ kind }) => kind === "element-cache");
  const crumbs = run.fullWorld.pickups.filter(({ kind }) => kind === "fragment");
  driver.collect(crumbs[0]);
  driver.claimCache(cache);
  driver.collect(crumbs[1]);
  assert.equal(run.buildResearch.elementCount(cache.element), 4);
  assert.equal(run.discovered.elementFragments.find(({ elementId }) => elementId === cache.element)?.count, 4);
  const throughSouthern = cache.element !== "element.earth";
  const baseCell = { col: cache.cell.col - 2, row: cache.cell.row + 2 };
  const towerCell = { col: cache.cell.col, row: cache.cell.row + 2 };
  if (throughSouthern) {
    driver.go(southern.service);
    driver.restoreSouthernBase();
  }
  else {
    driver.go(cache.cell);
    driver.construct("base", baseCell);
    driver.construct("tower", towerCell);
  }
  const workshop = throughSouthern ? driver.workshopTower() : towerCell;
  const owner = driver.modules(cache.element, throughSouthern ? undefined : baseCell, workshop);
  if (cache.element === "element.gold") {
    const multiHit = () => run.build.attackEffects.find((effect) => effect.towerId === owner.id && effect.hitIds.length > 1);
    driver.repelFor(multiHit, 25_000, false);
    report(run, "gold-area-hit-live-cohort", { attack: multiHit() });
    const square = run.build.groups.find(({ ownerId }) => ownerId === owner.id);
    const materials = [...square.cardIds].sort();
    assert.equal(run.build.dismantleGroup(square.id), undefined);
    driver.repelFor(() => !run.build.groups.some(({ id }) => id === square.id), 1_000, false);
    assert.ok(run.build.cards.filter(({ id }) => materials.includes(id)).every(({ state }) => state === "inventory"));
    // The line uses a tower aligned with the one-cell siege lane, where an actual front-and-rear pair can be pierced.
    const lineCell = southern.wallPlacement;
    driver.repelFor(() => !run.placement("tower", lineCell), 8_000);
    const lineOwner = driver.construct("tower", lineCell);
    const rotation = [0, 1, 2, 3].find((index) => !run.build.previewGroup(lineOwner.id, "module.gold", "line", index).reason);
    assert.ok(rotation !== undefined, "The live workshop accepts an orthogonal four-card line");
    assert.equal(run.build.placeGroup(lineOwner.id, "module.gold", "line", rotation), undefined);
    const line = run.build.groups.find(({ ownerId }) => ownerId === lineOwner.id);
    assert.equal(line.recipe, "recipe.gold.line");
    assert.deepEqual([...line.cardIds].sort(), materials);
    const penetration = () => run.build.attackEffects.find((effect) =>
      effect.towerId === lineOwner.id && effect.pierced && effect.hitIds.length > 1);
    driver.repelFor(penetration, 25_000, false);
    report(run, "gold-line-pierced-live-cohort", { group: line, attack: penetration() });
  }
  if (cache.element === "element.fire") {
    const before = run.build.metrics.fireTicks;
    driver.salvageAuxiliaryTowers(owner.id);
    driver.repelFor(() => run.build.metrics.fireTicks > before, 25_000, false);
    report(run, "fire-ticked-on-live-enemy", { ticks: run.build.metrics.fireTicks - before });
  }
  if (cache.element === "element.water") {
    const slowed = () => run.forces.enemies.find(({ id }) => run.build.enemyStatus(id).slowed);
    driver.repelFor(slowed, 30_000, false);
    report(run, "water-slowed-live-enemy", { enemy: slowed().id,
      movementMultiplier: run.build.movementMultiplier(slowed().id, run.time) });
  }
  if (cache.element === "element.wood") {
    // Give the wood-equipped tower time to mark an enemy before another tower kills it.
    driver.salvageAuxiliaryTowers(owner.id);
    driver.go(driver.map.isWalkable(workshop) ? workshop : southern.wallPlacement);
    driver.repelFor(() => run.build.metrics.woodHeals > 0, 30_000, true,
      ({ id }) => run.build.enemyStatus(id).marked);
    report(run, "wood-mark-consumed-by-player-kill", { healTriggers: run.build.metrics.woodHeals });
  }
  if (cache.element === "element.earth") {
    const adjacent = { col: towerCell.col, row: towerCell.row + 1 };
    const initialHp = driver.map.getCell(adjacent).hp;
    driver.go(towerCell);
    assert.ok(initialHp > 0);
    const aimed = cellCenter(adjacent);
    const start = run.time;
    while (driver.map.getCell(adjacent).hp === initialHp && run.time - start < 3_000) driver.tick(0, 0, aimed);
    assert.equal(initialHp - driver.map.getCell(adjacent).hp, run.armory.soilDamage + 1);
    report(run, "earth-boosted-real-projectile-mining", { owner: owner.id, cell: adjacent,
      addedDamage: initialHp - driver.map.getCell(adjacent).hp - run.armory.soilDamage });
    const moduleId = "module.earth";
    const goldBefore = run.armory.gold;
    assert.ok(run.buyFullResearch(baseCell, "tower", moduleId));
    const offer = run.buildResearch.offer;
    assert.ok(run.chooseFullResearch(offer.id, moduleId));
    const card = run.build.cards.find(({ sourceId, cardId }) => sourceId === `research.${offer.id}` && cardId === moduleId);
    assert.ok(card);
    assert.equal(goldBefore - run.armory.gold, offer.cost);
    report(run, "paid-eligible-module", { sourceId: card.sourceId, price: offer.cost, cardState: card.state });
  }
  driver.extract();
}

function sniperScenario(priceProbe = false, attackFirst = false) {
  const driver = new Driver(2, attackFirst ? "sniper-attack-first" : "sniper");
  const { run } = driver;
  driver.traceTowerResearch = priceProbe;
  try {
    driver.open();
    driver.study("player", "research.player.mining", 3);
    driver.study("economy", "research.economy.mining", 3);
    driver.study("tower", attackFirst ? "research.tower.attack" : "research.tower.range", 10);
    driver.evolve(attackFirst ? "form.shotgun" : "form.lookout", southern.shape);
    driver.study("tower", attackFirst ? "research.tower.range" : "research.tower.attack", 10);
    driver.evolve("form.sniper", driver.workshopTower());
    driver.repelFor(() => run.build.metrics.forms["form.sniper"].kills > 0, 30_000, false);
    report(run, "sniper-killed-live-enemy", { metrics: run.build.metrics.forms["form.sniper"] });
    driver.extract();
  } catch (error) {
    if (priceProbe) report(run, "price-probe-stalled", { reason: error.message, levels: run.buildResearch.levels });
    throw error;
  }
}

const options = process.argv.slice(3);
if (options.includes("--price-probe")) sniperScenario(true, options.includes("--attack-first"));
else {
  const seeds = options.length ? options.map(Number) : [1, 2, 3, 4, 5];
  for (const seed of seeds) scenario(seed);
  if (seeds.includes(2)) sniperScenario();
}
