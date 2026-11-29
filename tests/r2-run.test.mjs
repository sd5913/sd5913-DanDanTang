import assert from "node:assert/strict";
import test from "node:test";
import { R2Run } from "../src/r2-run.ts";
import { R2 } from "../src/r2-config.ts";
import { R1 } from "../src/r1-config.ts";
import { cellCenter } from "../src/player.ts";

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
  assert.equal(run.buyPermit(first), true);
  assert.equal(run.progression.permit, 2);
  assert.equal(run.armory.ledger.permitSpending, 20);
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
  assert.equal(run.progression.permit, 2);
  assert.equal(run.buyResearch(first, "tower"), false);
});

test("the pistol stops at locked strata and clears the same soil after deterministic permit purchase", () => {
  const run = round();
  const map = run.field.map;
  const base = { col: 20, row: 92 };
  const soil = { col: 19, row: 65 };
  fund(run, 40);
  assert.equal(run.confirm("base", base), undefined);
  stand(run, { col: 19, row: 66 });
  run.shoot(cellCenter(soil));
  assert.equal(run.armory.blockedTier?.tier, 2);
  assert.equal(map.getCell(soil).hp, 8);
  assert.equal(run.armory.ledger.mining, 0);
  stand(run, map.spawn);
  assert.equal(run.buyPermit(base), true);
  stand(run, { col: 19, row: 66 });
  for (let index = 0; index < 8; index += 1) {
    step(run, run.time + 200);
    run.shoot(cellCenter(soil));
  }
  assert.equal(map.getCell(soil).terrain, "empty");
  assert.equal(run.armory.ledger.mining, 3);
  assert.equal(run.weapons.hasSmg, false);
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
