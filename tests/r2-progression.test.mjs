import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { R1 } from "../src/r1-config.ts";
import { BLUEPRINT_IDS, R2, RESEARCH_POOLS } from "../src/r2-config.ts";
import { R2Progression, R2Weapons } from "../src/r2-progression.ts";

const fixture = JSON.parse(readFileSync(new URL("./fixtures/r2-progression-v1.json", import.meta.url), "utf8"));

test("portable research records a single successful debit per selection and independent counts", () => {
  const { research } = fixture;
  const run = new R2Progression(research.seed);
  assert.equal(run.effects.towerDamage, research.startingDamage);
  for (const step of research.purchases) {
    const result = run.buyResearch(research.pool, step.availableGold);
    if (step.denied) {
      assert.deepEqual(result, { ok: false, reason: step.denied });
      continue;
    }
    assert.equal(result.ok, true);
    assert.equal(result.cost, step.cost);
    const offer = run.pending;
    assert.equal(run.pending, result.pending);
    assert.deepEqual(run.buyResearch(research.alternativePool, 500), { ok: false, reason: "pending" });
    assert.equal(run.pending, offer);
    assert.equal(run.chooseResearch(offer.id + 1, research.choice), false);
    assert.equal(run.chooseResearch(offer.id, research.choice), true);
    assert.equal(run.chooseResearch(offer.id, research.choice), false);
    assert.equal(run.effects.towerDamage, step.damage);
  }
  assert.equal(run.price(research.alternativePool), research.alternativePrice);
  assert.equal(run.purchases[research.alternativePool], 0);
});

test("a capped stat drops out, and a capped pool stops offering choices and charging", () => {
  const run = new R2Progression(12);
  for (const choice of RESEARCH_POOLS.tower) {
    for (let count = 0; count < R2.research.cap; count += 1) {
      const result = run.buyResearch("tower", 150);
      assert.equal(result.ok, true);
      assert.deepEqual(result.pending.choices, RESEARCH_POOLS.tower.filter((id) => run.levels[id] < R2.research.cap));
      assert.equal(run.chooseResearch(result.pending.id, choice), true);
    }
  }
  assert.equal(run.price("tower"), undefined);
  assert.deepEqual(run.buyResearch("tower", 500), { ok: false, reason: "exhausted" });
  assert.equal(run.purchases.tower, 9);
  assert.equal(run.effects.towerIntervalMs, 370);
  assert.equal(run.effects.towerRange, 180);
});

test("failed research buys leave the random stream and pending offer untouched", () => {
  const first = new R2Progression(515);
  const second = new R2Progression(515);
  assert.equal(first.buyResearch("player", 49).ok, false);
  const a = first.buyResearch("player", 50);
  const b = second.buyResearch("player", 50);
  assert.deepEqual(a, b);
  assert.equal(a.pending.choices.length, 3);
  assert.equal(new Set(a.pending.choices).size, 3);
  assert.equal(first.buyResearch("economy", 500).ok, false);
  assert.equal(first.buyResearch("player", 500).ok, false);
  assert.equal(first.chooseResearch(a.pending.id, a.pending.choices[0]), true);
  assert.equal(second.chooseResearch(b.pending.id, b.pending.choices[0]), true);
  assert.deepEqual(first.buyResearch("player", 100), second.buyResearch("player", 100));
});

test("portable production shares one clock and resumes a paused balance without back pay", () => {
  const run = new R2Progression(12);
  assert.equal(run.productionRemainingMs, fixture.production.initialPeriodMs);
  for (const step of fixture.production.steps) {
    assert.equal(run.advanceProduction(step.deltaMs, step.workingBase), step.income);
    assert.equal(run.productionRemainingMs, step.remainingMs);
  }
});

test("production speed research preserves the scheduled coin and changes later periods", () => {
  const run = new R2Progression(12);
  assert.equal(run.advanceProduction(600, true), 0);
  const offer = run.buyResearch("economy", 50);
  assert.equal(run.chooseResearch(offer.pending.id, "research.economy.production"), true);
  assert.equal(run.effects.productionMs, 2500);
  assert.equal(run.productionRemainingMs, 2400);
  assert.equal(run.advanceProduction(2400 + 2500, true), 2);
  assert.equal(run.productionRemainingMs, 2500);
});

test("historical r2.0 permit requests are refused without changing the research stream in r2.1", () => {
  assert.equal(fixture.contentVersion, "r2.0");
  assert.equal(R2.contentVersion, "r2.1");
  const run = new R2Progression(12);
  const reference = new R2Progression(12);
  assert.equal("permit" in run, false);
  for (const { availableGold } of fixture.permit.purchases) {
    assert.deepEqual(run.buyPermit(availableGold), { ok: false, reason: "removed" });
  }
  assert.equal(run.productionRemainingMs, reference.productionRemainingMs);
  assert.deepEqual(run.effects, reference.effects);
  assert.deepEqual(run.purchases, reference.purchases);
  assert.deepEqual(run.buyResearch("player", 50), reference.buyResearch("player", 50));
});

test("a historical duplicate grants the one trial and completing the set preserves the planned reload", () => {
  const data = fixture.weapon;
  const arms = new R2Weapons(data.archive);
  assert.equal(arms.hasSmg, false);
  assert.equal(arms.switch(2), false);
  const first = arms.discover(data.firstPickup);
  assert.deepEqual(first, { added: false, granted: data.triggersTrial, unlocked: false });
  assert.equal(arms.weapon.id, R1.pistol.id, "pickup does not interrupt the active weapon");
  assert.equal(arms.switch(2), true);
  assert.equal(arms.ammo, data.startMagazine);
  assert.equal(arms.reserve, data.trialReserve);
  assert.equal(arms.fire(data.shotAtMs), true);
  assert.deepEqual(arms.discover(data.firstPickup), { added: false, granted: false, unlocked: false });
  assert.equal(arms.ammo, data.expectedAmmoDuringReload);
  assert.equal(arms.reload(data.reloadAtMs), true);
  for (const id of data.pickupsDuringReload) assert.equal(arms.discover(id).added, true);
  assert.equal(arms.hasUnlimitedSmg, true);
  assert.equal(arms.reserve, data.expectedReserveAfterCompletion);
  assert.deepEqual(arms.discoveredBlueprints, data.pickupsDuringReload);
  assert.deepEqual(arms.ownedBlueprints, BLUEPRINT_IDS);
  assert.equal(arms.reloadUntil, data.expectedReloadAtMs);
  arms.advance(data.expectedReloadAtMs - 1);
  assert.equal(arms.ammo, data.expectedAmmoDuringReload);
  arms.advance(data.expectedReloadAtMs);
  assert.equal(arms.ammo, data.startMagazine);
});

test("the trial consumes exactly its stock, including a partial final refill", () => {
  const arms = new R2Weapons();
  arms.discover(BLUEPRINT_IDS[0]);
  arms.switch(2);
  assert.equal(arms.fire(0), true);
  arms.reload(1);
  let now = 1 + R2.smg.reloadMs;
  arms.advance(now);
  assert.equal(arms.reserve, 47);
  let shots = 1;
  while (arms.ammo) {
    assert.equal(arms.fire(now), true);
    shots += 1;
    now += R2.smg.intervalMs;
    if (arms.reloadUntil) {
      now = arms.reloadUntil;
      arms.advance(now);
    }
  }
  assert.equal(shots, 72);
  assert.equal(arms.reserve, 0);
  assert.equal(arms.reload(now), false);
  assert.equal(arms.fire(now), false);
  assert.equal(arms.switch(1), true);
  assert.equal(arms.fire(now), true);
});

test("switching cannot bypass the firing deadline or restart a reload", () => {
  const arms = new R2Weapons(BLUEPRINT_IDS, true);
  assert.equal(arms.requiresReload, true);
  assert.equal(arms.fire(0), true);
  assert.equal(arms.reload(1), true);
  assert.equal(arms.switch(2), true);
  assert.equal(arms.fire(R1.pistol.intervalMs - 1), false);
  assert.equal(arms.fire(R1.pistol.intervalMs), true);
  assert.equal(arms.switch(1), true);
  assert.equal(arms.reloadUntil, 1 + R1.pistol.reloadMs);
  assert.equal(arms.fire(R1.pistol.intervalMs), false);
  assert.equal(arms.switch(2), true);
  assert.equal(arms.fire(R1.pistol.intervalMs + R2.smg.intervalMs - 1), false);
  arms.advance(1 + R1.pistol.reloadMs);
  assert.equal(arms.switch(1), true);
  assert.equal(arms.ammo, R1.pistol.magazine);
  assert.equal(arms.reloadUntil, 0);
});

test("the continuous pistol fires across its former magazines at its original interval", () => {
  const arms = new R2Weapons([], false, { pistolNeedsReload: false });
  assert.equal(arms.requiresReload, false);
  assert.equal(arms.weapon, R1.pistol);
  for (let shot = 0; shot < 26; shot += 1) {
    const shotAt = shot * R1.pistol.intervalMs;
    if (shot > 0) assert.equal(arms.fire(shotAt - 1), false);
    assert.equal(arms.fire(shotAt), true, `shot ${shot + 1}`);
    assert.equal(arms.reload(shotAt + 1), false);
    assert.equal(arms.reloadUntil, 0);
  }
  assert.equal(arms.ammo, R1.pistol.magazine);
  assert.equal(arms.reserve, null);
});

test("the continuous pistol shares firing cooldowns with an SMG that still reloads", () => {
  const arms = new R2Weapons([], false, { pistolNeedsReload: false });
  arms.discover(BLUEPRINT_IDS[0]);
  assert.equal(arms.fire(0), true);
  assert.equal(arms.switch(2), true);
  assert.equal(arms.requiresReload, true);
  const firstSmgShotAt = R1.pistol.intervalMs;
  assert.equal(arms.fire(firstSmgShotAt - 1), false);
  assert.equal(arms.fire(firstSmgShotAt), true);
  assert.equal(arms.ammo, R2.smg.magazine - 1);
  assert.equal(arms.reload(firstSmgShotAt + 1), true);
  const manualReloadAt = firstSmgShotAt + 1 + R2.smg.reloadMs;
  assert.equal(arms.reloadUntil, manualReloadAt);

  assert.equal(arms.switch(1), true);
  assert.equal(arms.requiresReload, false);
  assert.equal(arms.reloadUntil, 0);
  const pistolShotAt = firstSmgShotAt + R2.smg.intervalMs;
  assert.equal(arms.fire(pistolShotAt - 1), false);
  assert.equal(arms.fire(pistolShotAt), true);

  assert.equal(arms.switch(2), true);
  assert.equal(arms.fire(manualReloadAt - 1), false);
  arms.advance(manualReloadAt);
  assert.equal(arms.ammo, R2.smg.magazine);
  assert.equal(arms.reserve, R2.smg.trialReserve - 1);
  for (let shot = 0; shot < R2.smg.magazine; shot += 1) {
    assert.equal(arms.fire(manualReloadAt + shot * R2.smg.intervalMs), true);
  }
  const lastShotAt = manualReloadAt + (R2.smg.magazine - 1) * R2.smg.intervalMs;
  assert.equal(arms.ammo, 0);
  assert.equal(arms.reloadUntil, lastShotAt + R2.smg.reloadMs);
  assert.equal(arms.fire(lastShotAt + R2.smg.intervalMs), false);
  arms.advance(lastShotAt + R2.smg.reloadMs);
  assert.equal(arms.ammo, R2.smg.magazine);
  assert.equal(arms.reserve, R2.smg.trialReserve - 1 - R2.smg.magazine);
});

test("carrying the archived weapon is optional and requires all three distinct IDs", () => {
  const partial = new R2Weapons([BLUEPRINT_IDS[0], BLUEPRINT_IDS[0]], true);
  assert.equal(partial.hasSmg, false);
  assert.deepEqual(partial.archivedBlueprints, [BLUEPRINT_IDS[0]]);
  const notCarried = new R2Weapons(BLUEPRINT_IDS, false);
  assert.equal(notCarried.hasSmg, false);
  const carried = new R2Weapons(BLUEPRINT_IDS, true);
  assert.equal(carried.hasUnlimitedSmg, true);
  assert.equal(carried.switch(2), true);
  assert.equal(carried.fire(0), true);
  assert.deepEqual(carried.discover(BLUEPRINT_IDS[1]), { added: false, granted: false, unlocked: false });
  assert.equal(carried.ammo, R2.smg.magazine - 1);
  assert.equal(carried.reserve, null);
});
