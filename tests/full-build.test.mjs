import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { FullBuild } from "../src/full-build.ts";
import { FULL_BUILD, FULL_ELEMENTS } from "../src/full-build-config.ts";
import { FullBuildResearch } from "../src/full-build-research.ts";
import { moduleRecipe } from "../src/full-build-modules.ts";
import { cellCenter, TILE_SIZE } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { R1Armory } from "../src/r1-armory.ts";
import { TerrainMap } from "../src/terrain.ts";

const fixture = JSON.parse(readFileSync(new URL("./fixtures/full-build-v1.json", import.meta.url), "utf8"));
const cell = (col, row) => ({ col, row });
const point = (col, row) => cellCenter(cell(col, row));
const empty = { blueprintIds: [], elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [] };

function makeRules(changes = [], history = empty) {
  const layout = Array.from({ length: 32 }, (_, row) =>
    Array.from({ length: 24 }, (_, col) => row === 0 || row === 31 || col === 0 || col === 23 ? "#" : "."));
  layout[4][4] = "S";
  for (const [col, row, marker] of changes) layout[row][col] = marker;
  const map = new TerrainMap(layout.map((line) => line.join("")), {
    towerPlacement: "dual", autoMerge: false, r2Base: true,
    strataHp: [5, 30, 80, 120],
    biomes: layout.map((line, row) => line.map((_, col) => col === 18 && row === 18 ? "highland" : "ordinary")),
  });
  const research = new FullBuildResearch(fixture.research.seed, history);
  const arms = new R1Armory(map, research);
  const enemies = [];
  const hits = [];
  const hidden = new Set();
  let player = point(4, 4);
  let time = 0;
  let healed = 0;
  const targets = {
    enemies,
    camp: { hp: 0, cell: cell(22, 30) },
    hitEnemy(id, damage, at, source) {
      const body = enemies.find((enemy) => enemy.id === id);
      if (!body || body.hp <= 0) return false;
      body.hp = Math.max(0, body.hp - damage);
      hits.push({ id, damage, at, source });
      return body.hp === 0;
    },
    hitCamp() {},
    healPlayer(amount) { healed += amount; },
  };
  const build = new FullBuild(map, research, {
    isVisible: (target) => map.isActive(target) && !hidden.has(`${target.col},${target.row}`),
    player: () => player, enemies: () => enemies, now: () => time, tierFourReward: 6,
  });
  arms.attachFullBuild(build);
  return {
    map, research, arms, build, enemies, targets, hits, hidden,
    get player() { return player; },
    get now() { return time; },
    get healed() { return healed; },
    move(p) { player = p; },
    time(at) { time = at; arms.advance(at); },
    fire(at) { time = at; arms.advance(at); arms.stepTowers(at, targets); },
    tower(col, row) { return map.placeBuilding("tower", cell(col, row), R1.tower.hp); },
    base(col = 7, row = 7) { return map.placeBuilding("technology", cell(col, row), 30); },
  };
}

function body(id, point, hp = 6, extras = {}) { return { id, point, hp, radius: 2.5, kind: "soldier", ...extras }; }

function buy(research, pool, choice) {
  const purchase = research.buyOffer(pool, 500, choice);
  assert.ok(purchase.ok, purchase.reason);
  const selected = research.chooseOffer(purchase.pending.id, choice);
  assert.ok(selected.ok, selected.reason);
  return { ...selected, cost: purchase.cost };
}

function advanceTowerStat(research, stat) {
  const choice = `research.tower.${stat}`;
  return Array.from({ length: research.cap(choice) }, () => buy(research, "tower", choice));
}

let grantNumber = 1;
function grant(rig, cardId, count = 1, base = rig.base()) {
  assert.ok(base);
  assert.equal(rig.build.issue([{ cardId, count, sourceId: `fixture.grant.${grantNumber++}` }], base), count);
  const added = rig.build.cards.slice(-count);
  for (const { id, state } of added) {
    assert.equal(state, "ground");
    assert.equal(rig.build.beginDrag(id), true);
    assert.equal(rig.build.stashDrag(), true);
  }
  return added.map(({ id }) => id);
}

function morph(rig, tower, cardId, base) {
  const [id] = grant(rig, cardId, 1, base);
  assert.equal(rig.build.beginDrag(id), true);
  assert.equal(rig.build.dropCard(tower.cell), undefined);
  return id;
}

function group(rig, tower, moduleId, pattern, rotation, anchor, base) {
  const ids = grant(rig, moduleId, 4, base);
  assert.equal(rig.build.placeGroup(tower.id, moduleId, pattern, rotation, anchor), undefined);
  return { ids, group: rig.build.groups.at(-1) };
}

test("versioned full research uses every level, bounded prices, fixed offers and directional guarantees", () => {
  assert.equal(fixture.contentVersion, FULL_BUILD.contentVersion);
  assert.equal(fixture.tileSize, TILE_SIZE);
  assert.equal(fixture.simulationStepMs, R1.stepMs);
  assert.equal(new FullBuildResearch(515).buyOffer("tower", 30).pending.choices.join(), fixture.research.firstPoolChoices.join());
  const run = new FullBuildResearch(fixture.research.seed);
  const reference = new FullBuildResearch(fixture.research.seed);
  assert.equal(run.quote("tower", "module.fire").reason, "invalid-target");
  assert.equal(run.buyOffer("player", 11, "research.player.vision").reason, "insufficient-gold");
  assert.deepEqual(run.buyOffer("player", 12, "research.player.vision"), reference.buyOffer("player", 12, "research.player.vision"));
  const locked = run.offer;
  assert.equal(locked.choices[0], "research.player.vision");
  assert.equal(new Set(locked.choices).size, 3);
  assert.equal(run.buyOffer("tower", 100, "research.tower.attack").reason, "pending");
  assert.equal(run.chooseOffer(locked.id + 1, locked.choices[0]).ok, false);
  assert.equal(run.offer, locked);
  assert.equal(run.chooseOffer(locked.id, locked.choices[0]).ok, true);
  assert.equal(run.chooseOffer(locked.id, locked.choices[0]).ok, false);
  assert.equal(run.price("player"), 18);
  assert.equal(run.price("tower"), 12);

  const attack = advanceTowerStat(run, "attack");
  assert.deepEqual(attack.slice(0, 5).map(({ cost }) => cost), fixture.research.firstPrices);
  const a = attack.reduce((sum, { cost }) => sum + cost, 0);
  assert.equal(a, fixture.research.singleTenCost);
  assert.deepEqual(attack.at(-1).grants.map(({ cardId }) => cardId), ["form.shotgun"]);
  assert.equal(run.quote("tower", "research.tower.attack").reason, "invalid-target");
  assert.equal(run.quote("tower", "form.shotgun").reason, "invalid-target");
  const speed = advanceTowerStat(run, "speed");
  assert.equal(a + speed.reduce((sum, { cost }) => sum + cost, 0), fixture.research.dualTenCost);
  assert.deepEqual(run.forms, fixture.research.dualUnlocks);
  assert.deepEqual(speed.at(-1).grants.map(({ cardId }) => cardId), ["form.extractor", "form.gatling"]);
  assert.deepEqual(run.discoveries.cardPoolEligibilityIds, run.forms);
  const range = advanceTowerStat(run, "range");
  assert.deepEqual(range.at(-1).grants.map(({ cardId }) => cardId), ["form.lookout", "form.sniper"]);
  for (const name of ["attack", "speed", "range"]) {
    const values = Array.from({ length: 11 }, (_, level) => run.value(`research.tower.${name}`, level));
    assert.equal(new Set(values).size, 11);
  }
  assert.equal(run.quote("economy").targets.includes("research.economy.extraction"), false);
  assert.equal(run.price("economy"), 12);
});

test("all five elements retain separate source receipts, first grants and partial archive deltas", () => {
  const run = new FullBuildResearch(4, { ...empty, elementFragments: [{ elementId: "element.earth", count: 2 }],
    cardPoolEligibilityIds: ["form.shotgun"] });
  for (const element of FULL_ELEMENTS) {
    const before = run.elementCount(element);
    const sources = Array.from({ length: 4 - before }, (_, index) => `pickup.${element}.${index}`);
    for (const source of sources) {
      const taken = run.discoverElement(element, source);
      assert.equal(taken.added, true);
      assert.equal(run.discoverElement(element, source).added, false);
      assert.equal(taken.unlocked, source === sources.at(-1));
      assert.equal(taken.grants.length, taken.unlocked ? 1 : 0);
      if (taken.unlocked) assert.equal(taken.grants[0].count, 4);
    }
    assert.equal(run.elementCount(element), 4);
    assert.equal(run.discoverElement(element, `extra.${element}`).added, false);
    const module = element.replace("element.", "module.");
    assert.deepEqual(buy(run, "tower", module).grants.map(({ cardId, count }) => [cardId, count]), [[module, 1]]);
  }
  assert.equal(run.discoveries.elementFragments.find(({ elementId }) => elementId === "element.earth").count, 2);
  assert.deepEqual(run.discoveries.cardPoolEligibilityIds, []);
  assert.deepEqual(advanceTowerStat(run, "attack").at(-1).grants, []);
  assert.ok(run.forms.includes("form.shotgun"));
  const saved = new FullBuildResearch(9, { ...empty, elementFragments: [{ elementId: "element.fire", count: 4 }] });
  assert.equal(saved.quote("tower", "module.fire").reason, undefined);
  assert.equal(saved.discoverElement("element.fire", "duplicate.saved").grants.length, 0);
  assert.equal(saved.level("research.tower.attack"), 0);
});

test("paid selection persists across a lost base and issues each card instance exactly once", () => {
  const rig = makeRules([], { ...empty, cardPoolEligibilityIds: ["element.fire"] });
  const old = rig.base();
  const selected = rig.research.buyOffer("tower", 30, "module.fire", old);
  assert.ok(selected.ok);
  rig.map.removeBuilding(old.cell, old.id);
  const current = rig.base();
  assert.notEqual(current.id, old.id);
  const result = rig.research.chooseOffer(selected.pending.id, "module.fire");
  assert.ok(result.ok);
  assert.equal(rig.build.issue(result.grants, result.base), 1);
  assert.equal(rig.build.issue(result.grants, current), 0);
  assert.equal(rig.build.pendingCount, 1);
  const id = rig.build.cards[0].id;
  assert.equal(rig.build.claim(old), 0);
  assert.equal(rig.build.claim(current), 1);
  assert.equal(rig.build.claim(current), 0);
  assert.equal(rig.build.cards[0].id, id);
  const { cell: source } = rig.build.cards[0];
  rig.hidden.add(`${source.col},${source.row}`);
  assert.equal(rig.build.beginDrag(id), false);
  rig.hidden.clear();
  assert.equal(rig.build.beginDrag(id), true);
  assert.equal(rig.build.beginDrag(id), false);
  assert.equal(rig.build.previewCard(cell(0, 0)), "invalid-terrain");
  rig.arms.fire(0, rig.player, point(6, 4), rig.targets);
  assert.equal(rig.arms.shotsFired, 0);
  assert.equal(rig.arms.placement("tower", cell(8, 8), rig.player, true, []), "dragging-card");
  assert.equal(rig.build.dropCard(cell(0, 0)), "invalid-terrain");
  assert.equal(rig.build.cards[0].id, id);
  assert.equal(rig.build.cards[0].state, "ground");
  assert.equal(rig.build.beginDrag(id), true);
  rig.build.issue([{ cardId: "module.water", count: 1, sourceId: "during-drag" }], current);
  assert.notDeepEqual(rig.build.cards.at(-1).cell, source);
  assert.equal(rig.build.cancelDrag(), true);
  assert.equal(rig.build.cardAt(source).id, id);
});

test("collapse loses untouched physical cards and returns the same held card to inventory", () => {
  const rig = makeRules();
  const base = rig.base(7, 20);
  rig.build.issue([{ cardId: "module.wood", count: 4, sourceId: "fixture.collapse" }], base);
  const before = rig.build.cards;
  assert.equal(rig.build.beginDrag(before[0].id), true);
  assert.equal(rig.map.invalidateRowsFrom(19), true);
  rig.time(100);
  assert.equal(rig.build.dragging?.id, before[0].id);
  assert.equal(rig.build.cancelDrag(), true);
  assert.equal(rig.build.cards[0].state, "inventory");
  assert.equal(rig.build.cards[0].id, before[0].id);
  assert.equal(rig.build.cards.filter(({ state }) => state === "lost").length, 3);
  assert.equal(rig.build.metrics.lostCards, 3);
  assert.equal(rig.build.issue([{ cardId: "module.wood", count: 4, sourceId: "fixture.collapse" }], base), 0);
});

test("form drop preserves purchase, HP, attack deadline and refunds no consumed form", () => {
  const rig = makeRules();
  const base = rig.base();
  rig.arms.creditProduction(30);
  assert.equal(rig.arms.build("tower", cell(10, 10), rig.player, true, [], 0), undefined);
  const tower = rig.map.getBuilding(cell(10, 10));
  const [cardId] = grant(rig, "form.gatling", 1, base);
  rig.time(100);
  assert.equal(rig.map.damageBuilding(tower.cell, tower.id, 3).hp, 9);
  assert.equal(rig.build.beginDrag(cardId), true);
  rig.hidden.add("10,10");
  assert.equal(rig.build.dropCard(tower.cell), "not-visible");
  assert.equal(rig.build.cards[0].state, "inventory");
  rig.hidden.clear();
  assert.equal(rig.build.beginDrag(cardId), true);
  assert.equal(rig.build.dropCard(tower.cell), undefined);
  assert.equal(rig.map.getBuilding(tower.cell).id, tower.id);
  assert.equal(rig.map.getBuilding(tower.cell).hp, 9);
  assert.equal(rig.build.towerState(tower.id).attackReadyAt, R1.tower.intervalMs);
  assert.equal(rig.build.towerState(tower.id).formId, "form.gatling");
  assert.equal(rig.arms.gold, 25);
  const [replacement] = grant(rig, "form.sniper", 1, base);
  const destroyed = rig.tower(10, 12);
  assert.equal(rig.build.beginDrag(replacement), true);
  assert.equal(rig.map.damageBuilding(destroyed.cell, destroyed.id, destroyed.hp).destroyed, true);
  assert.equal(rig.build.dropCard(destroyed.cell), "no-tower");
  assert.equal(rig.build.cards.at(-1).state, "inventory");
  assert.equal(rig.build.beginDrag(replacement), true);
  assert.equal(rig.build.dropCard(tower.cell), undefined);
  assert.equal(rig.build.towerState(tower.id).attackReadyAt, R1.tower.intervalMs);
  assert.equal(rig.build.cards.find(({ id }) => id === cardId).state, "spent");
});

test("automatic towers hold fire at a passive garrison, but the pistol can provoke one", () => {
  const rig = makeRules();
  rig.tower(7, 4);
  const guard = body(1, point(8, 4), 12, { passive: true, source: "camp" });
  rig.enemies.push(guard);
  rig.fire(10);
  assert.equal(rig.hits.length, 0);
  assert.deepEqual(rig.arms.provocationAt(rig.player, guard.point, rig.enemies, cell(22, 30)), cell(8, 4));
  rig.arms.fire(10, rig.player, guard.point, rig.targets);
  assert.equal(guard.hp, 9);
  assert.equal(rig.hits[0].source, "player");
  guard.passive = false;
  rig.fire(20);
  assert.equal(guard.hp, 7);
  assert.equal(rig.hits.at(-1).source, "tower");
});

test("shotgun splash can damage a passive body when the primary target is hostile", () => {
  const rig = makeRules();
  const tower = rig.tower(10, 10);
  morph(rig, tower, "form.shotgun");
  const open = body(1, point(11, 10), 12);
  const guard = body(2, { x: open.point.x, y: open.point.y + 6 }, 12, { passive: true, source: "camp" });
  rig.enemies.push(open, guard);
  rig.fire(10);
  assert.deepEqual(rig.hits.map(({ id }) => id).sort(), [1, 2]);
  assert.ok(guard.hp < 12);
});

test("an actual shotgun attack kills each body in a dense legal same-cell group", () => {
  const rig = makeRules();
  const { tower: position, attackLevel, sameCellOffsets, enemyHp, singleAttackDamage, hits, kills } = fixture.shotgun;
  for (let level = 0; level < attackLevel; level += 1) buy(rig.research, "tower", "research.tower.attack");
  const tower = rig.tower(position.col, position.row);
  morph(rig, tower, "form.shotgun");
  rig.enemies.push(...sameCellOffsets.map((offset, index) => body(index + 1, {
    x: point(11, 10).x, y: point(11, 10).y + offset,
  }, enemyHp)));
  rig.fire(10);
  assert.deepEqual(rig.hits.map(({ damage }) => damage), [singleAttackDamage, singleAttackDamage, singleAttackDamage, singleAttackDamage]);
  assert.deepEqual(rig.build.metrics.forms["form.shotgun"], { attacks: 1, hits, kills, multiHitAttacks: 1 });
  const effect = rig.build.attackEffects[0];
  assert.deepEqual(effect.hitIds, [2, 1, 3, 4]);
  assert.ok(Math.abs(effect.area.center.x - cellCenter(position).x) <= fixture.shotgun.geometryTolerance);
  assert.equal(rig.arms.shots.length, 1);
  assert.equal(rig.enemies.every(({ hp }) => hp === 0), true);
});

test("quick modules validate space and material atomically, retain soil ownership and honor the two-group limit", () => {
  const rig = makeRules([[11, 9, "+"]]);
  const tower = rig.tower(10, 10);
  const base = rig.base();
  const ids = grant(rig, "module.gold", 8, base);
  rig.hidden.add("12,9");
  assert.equal(rig.build.placeGroup(tower.id, "module.gold", "square", 0, cell(11, 9)), "not-visible");
  assert.equal(rig.build.groups.length, 0);
  assert.equal(rig.build.cards.every(({ state }) => state === "inventory"), true);
  rig.hidden.clear();
  rig.enemies.push(body(22, point(12, 9)));
  assert.equal(rig.build.placeGroup(tower.id, "module.gold", "square", 0, cell(11, 9)), "occupied");
  rig.enemies.length = 0;
  assert.equal(rig.build.placeGroup(tower.id, "module.gold", "square", 0, cell(11, 9)), undefined);
  const [square] = rig.build.groups;
  assert.deepEqual(square.cardIds, ids.slice(0, 4));
  assert.equal(rig.build.moduleAt(cell(11, 9)).id, square.id);
  assert.equal(rig.map.getCell(cell(11, 9)).terrain, "dirt");
  assert.equal(rig.map.isWalkable(cell(12, 9)), true);
  assert.equal(rig.arms.placement("tower", cell(12, 9), rig.player, true, []), "occupied");
  assert.equal(rig.map.applyProjectileDamage(cell(11, 9), 10, "any-tier").cleared, true);
  rig.time(50);
  assert.equal(rig.build.moduleAt(cell(11, 9)).id, square.id);
  assert.equal(rig.map.isWalkable(cell(11, 9)), true);
  assert.equal(rig.build.placeGroup(tower.id, "module.gold", "line", 1, cell(10, 6)), undefined);
  assert.deepEqual(rig.build.groups.map(({ recipe }) => recipe), ["recipe.gold.square", "recipe.gold.line"]);
  assert.equal(rig.build.previewGroup(tower.id, "module.gold", "line", 0).reason, "group-limit");
  const [lookout] = grant(rig, "form.lookout", 1, base);
  rig.build.beginDrag(lookout);
  assert.equal(rig.build.dropCard(tower.cell), "remove-modules-first");
  assert.equal(rig.build.cards.at(-1).state, "inventory");
});

test("single-module drafts bind a unique owner and cannot borrow line-of-connection through the owner", () => {
  const rig = makeRules();
  const tower = rig.tower(10, 10);
  const [first, second, third] = grant(rig, "module.wood", 3);
  rig.build.beginDrag(first);
  assert.equal(rig.build.dropCard(cell(11, 10), tower.id), undefined);
  const [draft] = rig.build.groups;
  assert.equal(draft.status, "draft");
  assert.deepEqual(draft.cardIds, [first]);
  rig.build.beginDrag(second);
  assert.equal(rig.build.dropCard(cell(9, 10), tower.id, draft.id), "disconnected");
  rig.build.beginDrag(second);
  assert.equal(rig.build.dropCard(cell(11, 9), tower.id, draft.id), undefined);
  rig.build.beginDrag(third);
  assert.equal(rig.build.dropCard(cell(12, 9), tower.id, draft.id), undefined);
  assert.equal(moduleRecipe("module.wood", tower.cell, [cell(11, 10), cell(12, 10), cell(9, 10), cell(8, 10)]), undefined);
  assert.equal(rig.build.dismantleGroup(draft.id), undefined);
  rig.build.settleGroups(FULL_BUILD.modules.dismantleMs);
  rig.build.settleGroups(FULL_BUILD.modules.dismantleMs + 10);
  assert.equal(rig.build.metrics.returnedModules, 3);
  assert.deepEqual(rig.build.cards.filter(({ state }) => state === "inventory").map(({ id }) => id), [first, second, third]);
});

test("tower salvage and group salvage return original IDs once and lethal destruction at the same deadline returns none", () => {
  for (const lethal of [false, true]) {
    const rig = makeRules();
    const tower = rig.tower(10, 10);
    const added = group(rig, tower, "module.water", "line", 0, cell(11, 10));
    rig.move(point(9, 10));
    assert.equal(rig.build.dismantleGroup(added.group.id), undefined);
    assert.equal(rig.arms.build("salvage", tower.cell, rig.player, true, [], 0), undefined);
    const due = R1.salvage.durationMs;
    if (lethal) assert.equal(rig.map.damageBuilding(tower.cell, tower.id, R1.tower.hp).destroyed, true);
    rig.arms.settleSalvage(due);
    rig.build.settleGroups(due);
    rig.build.settleGroups(due + 10);
    assert.equal(rig.build.groups.length, 0);
    assert.equal(rig.build.metrics.returnedModules, lethal ? 0 : 4);
    assert.equal(rig.arms.ledger.refunds, lethal ? 0 : R1.salvage.refund);
    assert.deepEqual(rig.build.cards.filter(({ state }) => state === (lethal ? "lost" : "inventory")).map(({ id }) => id), added.ids);
  }
});

test("gold line and square share a hit set, preserve the ray's obstruction and apply no duplicate damage", () => {
  const rig = makeRules([[9, 10, "+"]]);
  const tower = rig.tower(6, 10);
  const base = rig.base();
  group(rig, tower, "module.gold", "square", 0, cell(4, 9), base);
  group(rig, tower, "module.gold", "line", 1, cell(6, 6), base);
  const primary = point(7, 10);
  rig.enemies.push(body(1, primary, 20), body(2, { x: primary.x + 10, y: primary.y }, 20),
    body(3, point(8, 10), 20), body(4, { x: primary.x + 8, y: primary.y + 10 }, 20),
    body(5, point(10, 10), 20));
  rig.fire(0);
  const a = fixture.gold.primaryDamage;
  const b = fixture.gold.secondaryDamage;
  assert.deepEqual(rig.hits.map(({ id, damage }) => [id, damage]), [[1, a], [2, b], [3, b], [4, b]]);
  assert.equal(rig.build.attackEffects[0].pierced, true);
  assert.equal(rig.build.attackEffects[0].hitIds.length, 4);
  assert.equal(rig.enemies[4].hp, 20);
  assert.equal(rig.map.getCell(cell(9, 10)).hp, 5);
});

test("gold square increases shotgun coverage without increasing its independent trigger", () => {
  const rig = makeRules();
  const tower = rig.tower(10, 10);
  const base = rig.base();
  morph(rig, tower, "form.shotgun", base);
  const before = rig.build.towerState(tower.id);
  group(rig, tower, "module.gold", "square", 0, cell(8, 9), base);
  const after = rig.build.towerState(tower.id);
  assert.equal(after.range, before.range);
  assert.equal(after.coverage, 1.5 * TILE_SIZE);
  const origin = cellCenter(tower.cell);
  rig.enemies.push(body(1, { x: origin.x + 35, y: origin.y }, 20));
  rig.fire(0);
  assert.equal(rig.hits.length, 0);
  rig.enemies.push(body(2, point(11, 10), 20));
  rig.fire(10);
  assert.deepEqual(rig.hits.map(({ id }) => id), [2, 1]);
});

test("sniper orders by threat then far distance then ID and drops blocked targets", () => {
  const rig = makeRules([[15, 10, "#"]]);
  const tower = rig.tower(10, 10);
  morph(rig, tower, "form.sniper");
  rig.enemies.push(body(1, point(16, 10), 99, { role: "boss", kind: "heavy", threat: 4 }),
    body(2, point(11, 10)), body(4, point(12, 11), 30, { role: "elite", threat: 3 }),
    body(6, point(10, 15), 30, { role: "elite", threat: 3 }), body(5, point(10, 15), 30, { role: "elite", threat: 3 }));
  rig.fire(0);
  assert.deepEqual(rig.hits.map(({ id }) => id), [5]);
  assert.equal(rig.build.attackEffects[0].formId, "form.sniper");
  assert.equal(rig.enemies[0].hp, 99);
});

test("extractors open their value research only after construction and share finite live target and soil shares", () => {
  const rig = makeRules([[18, 10, "+"], [19, 10, "+"]]);
  const base = rig.base();
  const tower = rig.tower(8, 10);
  assert.equal(rig.research.quote("economy").targets.includes("research.economy.extraction"), false);
  const [cardId] = grant(rig, "form.extractor", 1, base);
  rig.build.beginDrag(cardId);
  assert.equal(rig.build.previewCard(tower.cell), undefined);
  assert.equal(rig.research.extractorBuilt, false);
  rig.build.dropCard(tower.cell);
  assert.equal(rig.research.extractorBuilt, true);
  rig.enemies.push(body(1, point(9, 10), 20), body(2, point(8, 11), 500, { role: "boss", kind: "heavy" }));
  rig.fire(0);
  assert.equal(rig.arms.ledger.extraction, 1);
  buy(rig.research, "economy", "research.economy.extraction");
  const second = rig.tower(10, 10);
  morph(rig, second, "form.extractor", base);
  rig.fire(10);
  assert.equal(rig.arms.ledger.extraction, 2.25);
  rig.fire(1_700);
  assert.equal(rig.build.towerState(tower.id).extractionStatus, "exhausted");
  assert.equal(rig.build.towerState(second.id).extractionStatus, "exhausted");
  assert.deepEqual(rig.enemies.map(({ hp }) => hp), [20, 500]);
  assert.equal(rig.hits.length, 0);
  assert.equal(rig.build.towerState(tower.id).damage, 0);
  const geological = rig.tower(17, 10);
  const protectedFound = rig.tower(19, 10);
  morph(rig, geological, "form.extractor", base);
  rig.fire(2_000);
  rig.fire(3_600);
  rig.fire(5_200);
  assert.equal(rig.arms.ledger.extraction, 4.75);
  assert.equal(rig.build.metrics.extractedShares, 4);
  assert.equal(rig.map.getCell(cell(18, 10)).hp, 5);
  assert.equal(rig.map.getBuilding(protectedFound.cell).id, protectedFound.id);
  assert.equal(rig.map.getCell(cell(19, 10)).hp, 5);
});

test("lookout permits unseen targets, merges overlapping panic and retains a cell's full cooldown after redeployment", () => {
  const rig = makeRules();
  const base = rig.base();
  const a = rig.tower(10, 10);
  const b = rig.tower(12, 10);
  advanceTowerStat(rig.research, "range");
  advanceTowerStat(rig.research, "speed");
  morph(rig, a, "form.lookout", base);
  morph(rig, b, "form.lookout", base);
  const stats = rig.build.towerState(a.id);
  assert.equal(stats.flareRadius / TILE_SIZE, fixture.flare.radiusTiles);
  assert.equal(stats.flareProjection / TILE_SIZE, fixture.flare.projectionTiles);
  assert.equal(stats.flareCooldownMs, fixture.flare.cooldownMs);
  const hidden = cell(14, 10);
  rig.hidden.add("14,10");
  assert.equal(rig.build.launchFlare(a.id, hidden), undefined);
  assert.equal(rig.build.launchFlare(b.id, hidden), undefined);
  assert.equal(rig.build.wallDamageMultiplier(cellCenter(hidden), 0), fixture.flare.wallDamageMultiplier);
  assert.equal(rig.build.wallDamageMultiplier(point(20, 10), 0), 1);
  assert.equal(rig.build.activeFlares.length, 2);
  rig.time(fixture.flare.durationMs);
  assert.equal(rig.build.activeFlares.length, 0);
  assert.equal(rig.build.wallDamageMultiplier(cellCenter(hidden), rig.now), 1);
  assert.equal(rig.build.launchFlare(a.id, hidden), "cooldown");
  rig.map.removeBuilding(a.cell, a.id);
  rig.time(11_000);
  const replacement = rig.tower(10, 10);
  morph(rig, replacement, "form.lookout", base);
  assert.equal(rig.build.launchFlare(replacement.id, hidden), "cooldown");
  rig.time(30_000);
  assert.equal(rig.build.launchFlare(replacement.id, hidden), undefined);
});

test("wood only rewards a real player-weapon kill and repeated water does not stack", () => {
  const rig = makeRules();
  const tower = rig.tower(10, 10);
  const base = rig.base();
  group(rig, tower, "module.water", "line", 1, cell(10, 6), base);
  group(rig, tower, "module.wood", "square", 0, cell(8, 9), base);
  rig.enemies.push(body(1, point(11, 10), 7));
  rig.fire(0);
  rig.fire(550);
  assert.deepEqual(rig.build.enemyStatus(1), { burning: false, slowed: true, marked: true });
  assert.equal(rig.build.movementMultiplier(1, 600), 0.75);
  rig.arms.fire(600, point(12, 10), point(11, 10), rig.targets);
  assert.equal(rig.enemies[0].hp, 0);
  assert.equal(rig.healed, 1);
  rig.enemies.push(body(2, point(11, 10), 3));
  rig.fire(1_100);
  assert.equal(rig.build.enemyStatus(2).marked, true);
  rig.fire(1_650);
  assert.equal(rig.enemies[1].hp, 0);
  assert.equal(rig.healed, 1);
  assert.equal(rig.build.metrics.woodHeals, 1);
});

test("firing and duplicate fire recipes refresh one bounded chain that finishes after dismantling", () => {
  const rig = makeRules();
  const tower = rig.tower(10, 10);
  const base = rig.base();
  morph(rig, tower, "form.gatling", base);
  const a = group(rig, tower, "module.fire", "square", 0, cell(8, 9), base);
  const b = group(rig, tower, "module.fire", "line", 1, cell(10, 6), base);
  rig.enemies.push(body(1, point(11, 10), 50));
  for (let time = 0; time <= 1_000; time += 10) rig.fire(time);
  assert.equal(rig.build.metrics.fireTicks, 1);
  assert.equal(rig.build.dismantleGroup(a.group.id), undefined);
  assert.equal(rig.build.dismantleGroup(b.group.id), undefined);
  for (let time = 1_010; time <= 4_000; time += 10) rig.fire(time);
  assert.deepEqual(rig.hits.filter(({ source }) => source === "fire").map(({ at }) => at), [1_000, 2_000, 3_000]);
  assert.equal(rig.build.enemyStatus(1).burning, false);
  assert.equal(rig.build.metrics.forms["form.gatling"].multiHitAttacks, 0);
});

test("earth augments only valid shots and stops contributing immediately during teardown", () => {
  const rig = makeRules([[11, 10, "+"], [10, 11, "+"], [16, 10, "+"]]);
  const tower = rig.tower(10, 10);
  const protectedSoil = rig.tower(10, 11);
  const id = group(rig, tower, "module.earth", "line", 1, cell(10, 6)).group.id;
  const tile = cell(11, 10);
  assert.equal(rig.arms.soilDamageAt(tile), 2);
  assert.equal(rig.arms.soilDamageAt(protectedSoil.cell), 1);
  assert.equal(rig.arms.soilDamageAt(cell(16, 10)), 1);
  rig.arms.fire(0, point(12, 10), point(11, 10), rig.targets);
  assert.equal(rig.map.getCell(tile).hp, 3);
  assert.equal(rig.build.dismantleGroup(id), undefined);
  assert.equal(rig.arms.soilDamageAt(tile), 1);
  rig.arms.fire(200, point(12, 10), point(11, 10), rig.targets);
  assert.equal(rig.map.getCell(tile).hp, 2);
  assert.equal(rig.arms.ledger.mining, 0);
});

test("highland bonus improves attack range without modifying short shotgun and lookout curves", () => {
  const rig = makeRules();
  const base = rig.base();
  const tower = rig.tower(18, 18);
  assert.equal(rig.build.towerState(tower.id).range, R1.tower.range + TILE_SIZE);
  morph(rig, tower, "form.shotgun", base);
  assert.equal(rig.build.towerState(tower.id).range, TILE_SIZE);
  morph(rig, tower, "form.lookout", base);
  assert.equal(rig.build.towerState(tower.id).flareRadius, 3 * TILE_SIZE);
});

test("normal weapon damage clears tier IV and counts its configured income once", () => {
  const rig = makeRules([[8, 8, "4"]]);
  const tierFour = cell(8, 8);
  for (let count = 0; count < 3; count += 1) buy(rig.research, "player", "research.player.mining");
  assert.equal(rig.arms.soilDamageAt(tierFour), 4);
  for (let shot = 0; shot < 30; shot += 1) rig.arms.fire(shot * 1_250, point(5, 8), point(8, 8), rig.targets);
  assert.equal(rig.map.getCell(tierFour).terrain, "empty");
  assert.equal(rig.arms.ledger.mining, 6);
  assert.equal(rig.arms.soilHitsByTier[4], 30);
  assert.equal(rig.arms.soilBreaksByTier[4], 1);
  assert.equal(rig.arms.firstSoilBreakAt[4], 29 * 1_250);
  rig.arms.fire(40_000, point(5, 8), point(8, 8), rig.targets);
  assert.equal(rig.arms.ledger.mining, 6);
});
