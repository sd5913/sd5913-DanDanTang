import assert from "node:assert/strict";
import test from "node:test";
import { R2Run } from "../src/r2-run.ts";
import { R2 } from "../src/r2-config.ts";
import { R1 } from "../src/r1-config.ts";
import { cellCenter } from "../src/player.ts";
import { R1_CAMP, R1_ENTRY } from "../src/r1-world.ts";

const round = () => new R2Run(12, "run.rules-fixture", [], false);
const step = (run, until) => {
  while (run.time < until) run.step(0, 0, undefined);
};
function stand(run, cell) {
  assert.ok(run.field.map.isWalkable(cell));
  run.player.reset(cell);
  run.step(0, 0, undefined);
}
function fund(run, amount) {
  for (let id = 1; id <= amount; id += 1) run.armory.creditKill(id + 1000);
}

function fireOne(run, cell) {
  const aim = cellCenter(cell);
  const shots = () => run.armory.pistolFires + run.armory.smgFires;
  const before = shots();
  const weapon = run.weapons.weapon;
  const deadline = run.time + Math.max(weapon.intervalMs, weapon.reloadMs) + R1.stepMs;
  do run.step(0, 0, aim);
  while (shots() === before && run.time < deadline);
  assert.equal(shots(), before + 1);
}

test("R2 base spending, shared production, salvage and paid research share one run ledger", () => {
  const run = round();
  const map = run.field.map;
  const first = { col: 20, row: 92 };
  const second = { col: 21, row: 92 };
  fund(run, 120);
  const initialNav = map.navigationRevision;
  assert.equal(run.confirm("base", first), undefined);
  assert.equal(run.confirm("base", second), undefined);
  assert.equal(map.navigationRevision, initialNav);
  assert.equal(run.workingBases, 2);
  assert.equal(run.armory.ledger.baseSpending, 40);
  assert.equal(run.buyResearch(first, "tower"), true);
  const offer = run.progression.pending;
  assert.ok(offer);
  assert.equal(run.armory.ledger.researchSpending, 50);
  assert.equal(run.buyResearch(second, "player"), false);
  const ledger = { ...run.armory.ledger };
  const milestones = { ...run.milestones };
  const gold = run.armory.gold;
  assert.equal(run.buyPermit(first), false, "A funded working base cannot enable the retired purchase");
  assert.equal(run.armory.gold, gold);
  assert.deepEqual(run.armory.ledger, ledger);
  assert.deepEqual(run.milestones, milestones);
  assert.equal("permitSpending" in run.armory.ledger, false);
  step(run, 2_990);
  assert.equal(run.armory.ledger.production, 0);
  step(run, 3_000);
  assert.equal(run.armory.ledger.production, 1);
  const base = map.getBuilding(second);
  assert.ok(map.damageBuilding(second, base.id, R2.base.hp)?.destroyed);
  assert.equal(run.confirm("salvage", first), undefined);
  assert.equal(run.workingBases, 0);
  step(run, 3_000 + R1.salvage.durationMs);
  assert.equal(run.armory.ledger.refunds, 8);
  step(run, 6_000);
  assert.equal(run.armory.ledger.production, 1);
  assert.deepEqual(run.progression.pending, offer);
  assert.equal(run.chooseResearch(offer.id, offer.choices[0]), true);
  assert.equal(run.progression.price("tower"), 100);
  assert.equal(run.buyResearch(first, "tower"), false);
});

for (const { tier, soil, start, hp, reward } of [
  { tier: 1, soil: { col: 18, row: 92 }, start: { col: 19, row: 92 }, hp: 5, reward: 2 },
  { tier: 2, soil: { col: 19, row: 65 }, start: { col: 19, row: 66 }, hp: 30, reward: 3 },
  { tier: 3, soil: { col: 19, row: 33 }, start: { col: 19, row: 34 }, hp: 80, reward: 4 },
]) {
  test("the starting pistol chips and clears R2 soil tier " + tier + " for one payout", () => {
    const run = round();
    const map = run.field.map;
    stand(run, start);
    assert.equal(run.isVisible(soil), true);
    assert.equal(run.armory.soilDamage, 1);
    assert.equal(map.getCell(soil).hp, hp);
    assert.deepEqual(run.armory.aimedSoil(run.player.position, cellCenter(soil), run.forces.enemies), soil);
    for (let shot = 1; shot < hp; shot += 1) {
      fireOne(run, soil);
      assert.equal(map.getCell(soil).hp, hp - shot);
    }
    assert.equal(run.armory.ledger.mining, 0);
    assert.equal(run.armory.soilHitsByTier[tier], hp - 1);
    assert.equal(run.armory.soilBreaksByTier[tier], 0);
    assert.equal(run.armory.firstSoilBreakAt[tier], undefined);
    fireOne(run, soil);
    assert.equal(map.getCell(soil).terrain, "empty");
    assert.equal(run.armory.ledger.mining, reward);
    assert.equal(run.armory.soilHitsByTier[tier], hp);
    assert.equal(run.armory.soilBreaksByTier[tier], 1);
    assert.equal(run.armory.firstSoilBreakAt[tier], run.time);
    fireOne(run, soil);
    assert.equal(run.armory.ledger.mining, reward);
    assert.equal(run.armory.soilBreaksByTier[tier], 1);
    assert.equal(run.workingBases, 0);
    assert.equal(run.weapons.hasSmg, false);
  });
}

test("soil aim respects enemy bodies, existing foundations, the camp and the first impact", () => {
  const run = round();
  const map = run.field.map;
  const soil = { col: 19, row: 65 };
  const aim = cellCenter(soil);
  stand(run, { col: 19, row: 66 });
  const origin = run.player.position;
  const enemy = { id: 1, kind: "soldier", point: { x: origin.x, y: origin.y - 6 }, hp: 3, radius: 3 };
  assert.equal(run.armory.aimedSoil(origin, aim, [enemy]), undefined);
  assert.deepEqual(run.armory.aimedSoil(origin, aim, [{ ...enemy, hp: 0 }]), soil);
  assert.deepEqual(run.armory.aimedSoil(origin, cellCenter({ col: 19, row: 63 }), []), soil);
  fund(run, R1.tower.cost);
  assert.equal(run.confirm("tower", soil), undefined);
  assert.equal(run.armory.aimedSoil(origin, aim, []), undefined);
  fireOne(run, soil);
  assert.equal(run.armory.shots.at(-1).hit, "blocked");
  assert.equal(map.getCell(soil).hp, 30);
  assert.deepEqual(run.armory.soilHitsByTier, { 1: 0, 2: 0, 3: 0 });

  stand(run, R1_ENTRY);
  assert.equal(run.armory.aimedSoil(run.player.position, cellCenter(R1_CAMP), []), undefined);
  fireOne(run, R1_CAMP);
  assert.equal(run.armory.shots.at(-1).hit, "camp");
  assert.equal(run.forces.camp.hp, R1.camp.hp - R1.pistol.damage);
});

test("paid mining research boosts soil damage from the active pistol and the trial SMG", () => {
  const run = new R2Run(515, "run.mining-research-fixture", [], false);
  const map = run.field.map;
  const base = { col: 20, row: 92 };
  fund(run, R2.base.cost + R2.research.prices[0]);
  assert.equal(run.confirm("base", base), undefined);
  assert.equal(run.armory.soilDamage, R1.pistol.soilDamage);
  assert.equal(run.buyResearch(base, "player"), true);
  assert.equal(run.chooseResearch(run.progression.pending.id, "research.player.mining"), true);
  assert.equal(run.armory.soilDamage, R1.pistol.soilDamage + 1);
  const soil = { col: 19, row: 33 };
  stand(run, { col: 19, row: 34 });
  fireOne(run, soil);
  assert.equal(map.getCell(soil).hp, R2.tiers[3].hp - 2);

  stand(run, run.pickups[0].cell);
  assert.equal(run.interact(), true);
  run.switchWeapon(2);
  assert.equal(run.weapons.reserve, R2.smg.trialReserve);
  assert.equal(run.armory.soilDamage, R2.smg.soilDamage + 1);
  stand(run, { col: 19, row: 34 });
  fireOne(run, soil);
  assert.equal(run.armory.shots.at(-1).source, "smg");
  assert.equal(map.getCell(soil).hp, R2.tiers[3].hp - 4);
});

test("destroying the camp cannot end R2 and an interrupted extraction can be restarted", () => {
  const run = round();
  run.forces.hitCamp(R1.camp.hp, run.time);
  run.step(0, 0, undefined);
  assert.equal(run.phase, "playing");
  assert.equal(run.interact(), false);
  stand(run, run.expedition.extraction);
  assert.equal(run.interact(), true);
  assert.equal(run.interact(), false, "An active extraction keeps its deadline");
  run.reload();
  assert.equal(run.extractionCancellation, "action");
  assert.equal(run.extractionEndsAt, undefined);
  run.interact();
  run.step(0, 0, undefined);
  run.forces.update = (_now, _dt, _player, hurt) => hurt(2, run.time);
  run.step(0, 0, undefined);
  assert.equal(run.extractionCancellation, "damage");
  run.forces.update = () => {};
  assert.equal(run.interact(), true);
  step(run, run.extractionEndsAt);
  assert.equal(run.phase, "won");
  const ledger = { ...run.armory.ledger };
  run.interact();
  run.step(0, 0, undefined);
  run.shoot(cellCenter(run.expedition.extraction));
  assert.deepEqual(run.armory.ledger, ledger);
  assert.equal(run.time, run.endedAt);
});

test("a lethal hit on the extraction deadline prevents a successful outcome", () => {
  const run = round();
  stand(run, run.expedition.extraction);
  assert.equal(run.interact(), true);
  step(run, run.extractionEndsAt - R1.stepMs);
  run.forces.update = (now, _dt, _player, hurt) => hurt(run.health, now);
  run.step(0, 0, undefined);
  assert.equal(run.phase, "lost");
  assert.equal(run.extractionCancellation, "damage");
  assert.equal(run.extractionEndsAt, undefined);
});
