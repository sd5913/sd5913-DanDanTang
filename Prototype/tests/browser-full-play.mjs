import assert from "node:assert/strict";
import { mkdtemp, readFile, realpath, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { chromium } from "playwright-core";
import { R1 } from "../src/r1-config.ts";
import { BLUEPRINT_IDS, R2 } from "../src/r2-config.ts";
import { openBrowserTestServer } from "./browser-regression-server.mjs";
import {
  aim, buildRoute, center, clickCell, deploy, frameSummary, openSetup, position,
  patrolEngagementDistance, readProfile, research, same, selectWithKeys, snapshot, startFrameSample, waitFor, walk,
} from "./browser-full-controls.mjs";

import { createFullWorld, FULL_WORLD } from "../src/full-world.ts";

const attack = "research.tower.attack";
const speed = "research.tower.speed";
const mining = "research.player.mining";
const movement = "research.player.movement";
const health = "research.player.health";
const yieldStudy = "research.economy.mining";
const production = "research.economy.production";
const ordinarySeed = 12;
const challengeSeed = 124;
const south = {
  base: { col: 31, row: 117 }, service: { col: 31, row: 118 },
  wall: { col: 35, row: 122 }, defense: { col: 34, row: 122 },
  tower: { col: 33, row: 121 }, support: { col: 32, row: 123 },
  reinforcement: [{ col: 33, row: 120 }, { col: 33, row: 124 }, { col: 31, row: 119 }, { col: 34, row: 121 }],
  campApproach: { col: 38, row: 122 },
};
const reservedFaces = [south.tower, south.support, ...south.reinforcement];
const southOre = (cell) => cell.col >= 14 && cell.col <= 33 && cell.row >= 104 && cell.row < 127
  && !reservedFaces.some((reserved) => same(cell, reserved));
const distance = (point, x, y) => Math.hypot(point.x - x, point.y - y);

function evidence(stage, state, extra = {}) {
  const { full } = state;
  console.log(JSON.stringify({
    stage, seed: Number(state.seed), tick: state.elapsedMs, position: position(state), health: state.health,
    gold: state.gold, mining: state.mining, kills: state.kills, production: state.production, supplies: state.supplies,
    spending: state.spending, baseSpending: state.baseSpending, researchSpending: state.researchSpending,
    campHp: state.campHp, peakActive: state.peakActive, threat: full.threat, ...extra,
  }));
}

async function legs(page, origin, seed, setup) {
  await openSetup(page, origin, seed);
  const first = await deploy(page, setup);
  const world = createFullWorld(seed, setup?.threat, { legacy: true });
  assert.equal(first.fingerprint, world.fingerprint);
  assert.equal(first.full.threat, setup?.threat ?? "threat.base");
  assert.deepEqual(first.full.groups, []);
  assert.deepEqual(first.full.cards, []);
  assert.ok(Object.values(first.full.levels).every((value) => value === 0));
  return { first, world, route: buildRoute(page, world, () => defendNearPlayer(page)) };
}

async function buy(page, route, base, pool, id, ore = southOre) {
  const before = await snapshot(page);
  const cost = before.full.prices[pool];
  assert.ok(cost > 0, "The research purchase has a real visible price");
  if (before.gold < cost) await route.earn(cost, ore);
  await route.go(base);
  await defendNearPlayer(page);
  const result = await research(page, pool, { target: id });
  assert.equal(result.price, cost);
  if (id.startsWith("research.")) {
    await waitFor(page, id + " has advanced", ({ full }) => full.levels[id] === before.full.levels[id] + 1);
  }
  return result.price;
}

async function buildStation(page, route) {
  await route.earn(35, southOre);
  await route.go(south.service);
  await route.construct("base", south.base);
  await route.construct("tower", south.tower);
  await route.construct("tower", south.support);
  await route.go(south.defense);
  await route.construct("wall", south.wall);
  const after = await snapshot(page);
  assert.equal(after.baseSpending, R2.base.cost);
  assert.ok(after.mining > 0 && after.spending > after.baseSpending);
  evidence("Paid opening", after);
  await route.go(south.service);
}

async function reinforce(page, route) {
  await route.earn(south.reinforcement.length * R1.tower.cost, southOre);
  await route.go(south.service);
  for (const tower of south.reinforcement) await route.construct("tower", tower);
  evidence("Reinforced opening", await snapshot(page));
}

async function grow(page, route, pool, id, level) {
  let spending = 0;
  for (let attained = (await snapshot(page)).full.levels[id]; attained < level; attained += 1) {
    spending += await buy(page, route, south.service, pool, id);
  }
  evidence("Paid research milestone", await snapshot(page), { id, level, paid: spending });
  return spending;
}

async function showConstruction(page) {
  if (!await page.locator("#full-construction[open]").count()) {
    await page.locator("#full-construction > summary").click();
  }
}

async function dragCard(page, card, target, { stash = false } = {}) {
  assert.ok(card.state === "ground" || card.state === "inventory");
  if (stash) await page.locator("#full-stash").scrollIntoViewIfNeeded();
  if (card.state === "ground") await aim(page, center(card.cell));
  else {
    const box = await page.locator(`#full-inventory [data-card-id="${card.id}"]`).boundingBox();
    assert.ok(box);
    await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
  }
  const fires = (await snapshot(page)).shotsFired;
  await page.mouse.down();
  try {
    await waitFor(page, "The exact ground card is held",
      ({ full }) => full.cards.some(({ id, state }) => id === card.id && state === "dragging"), 1_500);
    if (stash) {
      const box = await page.locator("#full-stash").boundingBox();
      assert.ok(box);
      await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2, { steps: 6 });
    } else await aim(page, center(target));
  } finally {
    await page.mouse.up();
  }
  const expected = stash ? "inventory" : "spent";
  const end = await waitFor(page, "The held card becomes " + expected, ({ full }) =>
    full.cards.some(({ id, state }) => id === card.id && state === expected) ||
      (!stash && full.buildings.some(({ cell, formId }) => same(cell, target) && formId === card.cardId)));
  assert.equal(end.shotsFired, fires, "Dragging the physical card never fires the weapon");
  return end;
}

async function upgrade(page, route, target, formId) {
  await route.go(south.service);
  let state = await snapshot(page);
  let card = state.full.cards.find(({ cardId, state }) => cardId === formId && state === "ground");
  if (!card) {
    await showConstruction(page);
    await page.locator("#full-claim").click();
    state = await waitFor(page, "Paid base releases the form card", ({ full }) =>
      full.cards.some(({ cardId, state }) => cardId === formId && state === "ground"));
    card = state.full.cards.find(({ cardId, state }) => cardId === formId && state === "ground");
  }
  assert.ok(card, `Research awarded the actual ${formId} card`);
  const before = state.full.buildings.find(({ cell }) => same(cell, target));
  assert.ok(before);
  const end = await dragCard(page, card, target);
  const upgraded = end.full.buildings.find(({ cell }) => same(cell, target));
  assert.equal(upgraded.id, before.id);
  assert.equal(upgraded.formId, formId);
  assert.ok(upgraded.hp <= before.hp, "A live tower refit does not heal");
  evidence("Ground card refit", end, { formId, card: card.id, origin: card.sourceId, tower: target });
  return end;
}

async function stashModules(page, moduleId, count = 4) {
  await showConstruction(page);
  for (let attempt = 0; attempt < count + 3; attempt++) {
    const { full } = await snapshot(page);
    if (full.cards.filter(({ cardId, state }) => cardId === moduleId && state === "inventory").length >= count) return;
    const card = full.cards.find(({ cardId, state }) => cardId === moduleId && state === "ground");
    if (card) await dragCard(page, card, undefined, { stash: true });
    else {
      assert.ok(full.cards.some(({ cardId, state }) => cardId === moduleId && state === "pending"),
        "A module is present as a real reward or in the waiting queue");
      await page.locator("#full-claim").click();
      await waitFor(page, "A waiting card reached the ground",
        ({ full }) => full.cards.some(({ cardId, state }) => cardId === moduleId && state === "ground"));
    }
  }
  assert.fail("Expected four distinct inventory module cards");
}

async function assemble(page, owner, anchor, moduleId, recipe) {
  await showConstruction(page);
  const previous = await snapshot(page);
  await selectWithKeys(page, "#full-module", moduleId);
  await selectWithKeys(page, "#full-pattern", recipe.endsWith(".line") ? "line" : "square");
  await page.locator("#full-group-mode").click();
  await clickCell(page, owner);
  await clickCell(page, anchor);
  const after = await waitFor(page, `Four physical cards establish ${recipe}`, ({ full }) =>
    full.groups.length > previous.full.groups.length && full.groups.some(({ recipe: id }) => id === recipe));
  const group = after.full.groups.find(({ recipe: id, ownerCell }) => id === recipe && same(ownerCell, owner));
  assert.ok(group);
  assert.equal(new Set(group.cardIds).size, 4);
  assert.equal(new Set(group.cells.map(({ col, row }) => col + "/" + row)).size, 4);
  evidence("Complete physical module group", after, { moduleId, group });
  return group;
}

async function fight(page, label, done, { fixed, fallback, home, evade, fireAtEnemies = true, timeout = 32_000 } = {}) {
  const deadline = Date.now() + timeout;
  let held = false;
  let state;
  try {
    do {
      state = await snapshot(page);
      if (done(state)) return state;
      assert.equal(state.phase, "playing", JSON.stringify({ label, state }));
      const threats = state.visibleEnemies ?? [];
      const near = threats.slice().sort((a, b) =>
        distance(a, state.playerX, state.playerY) - distance(b, state.playerX, state.playerY))[0];
      const gap = near ? distance(near, state.playerX, state.playerY) : Infinity;
      const step = evade?.(state) ?? (gap < 28 ? fallback : gap > 90 ? home : undefined);
      if (step && !same(position(state), step)) {
        if (held) { await page.mouse.up(); held = false; }
        await walk(page, step);
        continue;
      }
      const target = fireAtEnemies && gap < 186 ? near : fixed;
      if (target) {
        await aim(page, target);
        if (!held) { await page.mouse.down(); held = true; }
      } else if (held) {
        await page.mouse.up();
        held = false;
      }
      await page.waitForTimeout(60);
    } while (Date.now() < deadline);
  } finally {
    if (held) await page.mouse.up();
  }
  assert.fail(JSON.stringify({ label, state }));
}

async function defendNearPlayer(page) {
  const clear = (state) => !state.visibleEnemies?.some((enemy) =>
    distance(enemy, state.playerX, state.playerY) < patrolEngagementDistance);
  if (!clear(await snapshot(page))) await fight(page, "Defend the actual working position", clear, { timeout: 16_000 });
}

async function pickup(page, route, site) {
  await route.go(site.cell, { tier: 3 });
  await page.keyboard.press("E");
  const after = await waitFor(page, "Real map pickup " + site.id,
    ({ full }) => full.rewards.some(({ sourceId }) => sourceId === site.id));
  evidence("World pickup", after, { source: site.id, kind: site.kind, known: after.knownBlueprints, reserve: after.reserve });
  return after;
}

async function claimCache(page, route, site) {
  const from = site.kind === "weapon-cache" ? 1 : -1;
  const stop = { col: site.cell.col + from * 5, row: site.cell.row };
  await route.go(stop, { tier: 4 });
  await route.go({ col: site.cell.col + from * 4, row: site.cell.row }, { tier: 4 });
  for (const offset of [5, 3]) {
    const tower = { col: site.cell.col + from * offset, row: site.cell.row };
    await route.construct("tower", tower);
  }
  await route.go(site.cell);
  await fight(page, "Cache guards at " + site.id,
    ({ full }) => full.nearby?.id === site.id && full.nearby?.ready,
    { fallback: { col: site.cell.col + from * 2, row: site.cell.row }, home: site.cell, timeout: 22_000 });
  await route.go(site.cell);
  await page.keyboard.press("E");
  const after = await waitFor(page, "Live reward from " + site.id, ({ full }) =>
    full.rewards.filter(({ sourceId }) => sourceId === site.id).length === 1);
  await page.keyboard.press("E");
  const repeat = await snapshot(page);
  assert.equal(repeat.full.rewards.filter(({ sourceId }) => sourceId === site.id).length, 1);
  assert.equal(repeat.supplies, after.supplies);
  evidence("Cache awarded once", after, { source: site.id });
  return after;
}

async function smgShot(page, target) {
  const before = await snapshot(page);
  await page.keyboard.press("2");
  await waitFor(page, "Slot 2 is usable", ({ slot }) => slot === 2);
  await aim(page, center(target));
  await page.mouse.down();
  try {
    return await waitFor(page, "Live SMG fired", ({ smgFires }) => smgFires > before.smgFires);
  } finally {
    await page.mouse.up();
  }
}

async function extract(page, route, world) {
  await route.go(world.extraction, { tier: 3 });
  const before = await snapshot(page);
  await page.keyboard.press("E");
  await page.locator("#r2-save[data-status=saved]").waitFor({ timeout: 15_000 });
  const terminal = await snapshot(page);
  assert.equal(terminal.phase, "won");
  assert.ok(terminal.elapsedMs >= before.elapsedMs + R2.extraction.durationMs - 100);
  const archive = await readProfile(page);
  assert.equal(archive.receipts.at(-1).runId, terminal.runId);
  evidence("Successful real extraction", terminal, { bundle: terminal.bundle, profileId: archive.profileId, runId: terminal.runId,
    collapse: terminal.full.collapse, discoveries: archive.receipts.at(-1).discovered });
  return { terminal, archive };
}

async function ordinary(page, origin, openingOnly) {
  const { world, route, first } = await legs(page, origin, ordinarySeed);
  assert.deepEqual(first.knownBlueprints, []);
  assert.ok(await page.locator("#r2-carry").isDisabled());
  await startFrameSample(page);
  await buildStation(page, route);
  await grow(page, route, "player", mining, 1);
  if (openingOnly) return;
  await reinforce(page, route);
  await grow(page, route, "player", mining, 3);
  await grow(page, route, "economy", yieldStudy, 3);
  await grow(page, route, "tower", attack, 10);
  await upgrade(page, route, south.tower, "form.shotgun");
  await grow(page, route, "player", health, 2);
  await grow(page, route, "player", movement, 1);
  await page.keyboard.press("F");
  const points = world.pickups;
  const blueprintSites = points.filter(({ kind }) => kind === "blueprint");
  const fragments = points.filter(({ kind }) => kind === "fragment");
  await pickup(page, route, blueprintSites[0]);
  const trial = await smgShot(page, { col: blueprintSites[0].cell.col, row: blueprintSites[0].cell.row - 1 });
  assert.notEqual(trial.reserve, "infinite");
  evidence("Finite SMG trial actually fired", trial, { reserve: trial.reserve, smgFires: trial.smgFires });
  await page.keyboard.press("1");
  await pickup(page, route, fragments[0]);
  await pickup(page, route, blueprintSites[1]);
  const elementCache = world.events.find(({ kind }) => kind === "element-cache");
  await claimCache(page, route, elementCache);
  const fourth = await pickup(page, route, fragments[1]);
  const moduleId = elementCache.element.replace("element.", "module.");
  assert.equal(fourth.full.discovered.elementFragments.find(({ elementId }) => elementId === elementCache.element).count, 4);
  const station = { col: elementCache.cell.col - 2, row: elementCache.cell.row + 2 };
  const tower = { col: elementCache.cell.col, row: elementCache.cell.row + 2 };
  await route.go(elementCache.cell);
  await route.construct("base", station);
  await route.construct("tower", tower);
  await stashModules(page, moduleId);
  await assemble(page, tower, { col: tower.col + 1, row: tower.row - 1 }, moduleId, "recipe.fire");
  await pickup(page, route, blueprintSites[2]);
  const unlimited = await smgShot(page, { col: blueprintSites[2].cell.col, row: blueprintSites[2].cell.row - 1 });
  assert.equal(unlimited.reserve, "infinite");
  assert.deepEqual([...unlimited.knownBlueprints].sort(), BLUEPRINT_IDS);
  const result = await extract(page, route, world);
  assert.ok(result.terminal.campHp > 0, "The first extraction leaves the camp intact");
  const progress = result.archive.archive.profile.progress;
  assert.deepEqual(progress.blueprintIds, BLUEPRINT_IDS);
  assert.ok(progress.cardPoolEligibilityIds.includes("form.shotgun") && progress.cardPoolEligibilityIds.includes(elementCache.element));
  assert.deepEqual(progress.unlockedContentIds, ["weapon.smg"]);
  evidence("Ordinary performance", result.terminal, { frames: await frameSummary(page) });
  return result.archive;
}

async function verifyReopened(page, origin, previous) {
  await openSetup(page, origin, ordinarySeed);
  assert.deepEqual(await readProfile(page), previous);
  await page.locator("#r2-carry:enabled").waitFor();
  const { runId } = await deploy(page, { carry: true });
  const priorRunId = previous.receipts.at(-1).runId;
  assert.notEqual(runId, priorRunId);
  const fired = await smgShot(page, { col: 30, row: 121 });
  assert.equal(fired.reserve, "infinite");
  assert.deepEqual(fired.full.cards, []);
  assert.deepEqual(await readProfile(page), previous);
  evidence("Reopened Edge and fired the carried archived SMG", fired, { priorRunId, runId, bundle: fired.bundle });
}

async function challenge(page, origin, previous) {
  const { world, route, first } = await legs(page, origin, challengeSeed, { carry: true });
  assert.deepEqual(first.knownBlueprints, BLUEPRINT_IDS);
  await startFrameSample(page);
  await buildStation(page, route);
  await grow(page, route, "player", mining, 1);
  await reinforce(page, route);
  await grow(page, route, "player", mining, 3);
  await grow(page, route, "player", movement, 3);
  await grow(page, route, "player", health, 2);
  await grow(page, route, "economy", production, 3);
  await grow(page, route, "economy", yieldStudy, 3);
  const attackExpenses = await grow(page, route, "tower", attack, 10);
  const speedExpenses = await grow(page, route, "tower", speed, 10);
  for (let index = 0; index < 4; index++) await buy(page, route, south.service, "tower", "module.fire");
  await stashModules(page, "module.fire");
  const researched = await snapshot(page);
  const gatling = researched.full.cards.find(({ cardId, state }) => cardId === "form.gatling" && state === "ground");
  assert.ok(gatling, "Double ten earned a ground Gatling card");
  await dragCard(page, gatling, undefined, { stash: true });
  evidence("Paid dual ten challenge", researched, { attackExpenses, speedExpenses, card: gatling.id });

  await page.keyboard.press("2");
  await claimCache(page, route, world.events.find(({ kind }) => kind === "weapon-cache"));
  const element = world.events.find(({ kind }) => kind === "element-cache");
  assert.equal(element.element, "element.gold");
  for (const fragment of world.pickups.filter(({ kind }) => kind === "fragment")) await pickup(page, route, fragment);
  await claimCache(page, route, element);
  await route.go(element.cell);
  await route.construct("base", { col: element.cell.col - 2, row: element.cell.row + 2 });
  await stashModules(page, "module.gold");

  const boss = world.events.find(({ kind }) => kind === "boss");
  const door = { col: boss.arena.left, row: boss.lair.row };
  await route.go(door, { tier: 4 });
  const tower = { col: boss.lair.col - 3, row: boss.lair.row };
  await route.construct("tower", tower);
  const stored = (await snapshot(page)).full.cards.find(({ id }) => id === gatling.id);
  const constructed = await dragCard(page, stored, tower);
  assert.ok(constructed.full.buildings.some(({ cell, formId }) => same(cell, tower) && formId === "form.gatling"));
  const gold = await assemble(page, tower, { col: tower.col - 1, row: tower.row - 2 }, "module.gold", "recipe.gold.square");
  const fire = await assemble(page, tower, { col: tower.col + 1, row: tower.row - 1 }, "module.fire", "recipe.fire");
  assert.equal(fire.ownerId, gold.ownerId);
  assert.equal(new Set([...fire.cardIds, ...gold.cardIds]).size, 8);
  const formed = await snapshot(page);
  const formedAt = formed.elapsedMs;
  const formedHits = formed.full.metrics.forms["form.gatling"].multiHitAttacks;
  evidence("Live dual group ready for the Warden", formed, {
    owner: fire.ownerId, multiHitAttacks: formedHits, fireTicks: formed.full.metrics.fireTicks,
  });

  await route.go(boss.cell);
  assert.equal((await snapshot(page)).full.boss.phase, "dormant");
  await page.keyboard.press("E");
  const active = await waitFor(page, "Boss activated by the player", ({ full }) => full.boss.phase === "fighting", 6_000);
  const evade = (state) => {
    const current = position(state);
    const cells = state.full.bossTell?.cells ?? [];
    if (!cells.some((cell) => same(cell, current))) return;
    const away = current.row < tower.row ? -1 : 1;
    for (const offset of [away, 2 * away, -away, -2 * away]) {
      const next = { col: current.col, row: current.row + offset };
      if (next.row >= boss.arena.top && next.row <= boss.arena.bottom
        && route.isOpen(next) && !cells.some((cell) => same(cell, next))) return next;
    }
  };
  await fight(page, "Let the tower engage the Warden and its first reinforcement wave", (state) => {
    const { metrics, bossStats, boss } = state.full;
    return boss.phase === "defeated" || state.elapsedMs >= active.elapsedMs + 7_000
      || (bossStats.pulses > active.full.bossStats.pulses && metrics.fireTicks > formed.full.metrics.fireTicks
        && metrics.forms["form.gatling"].multiHitAttacks > formedHits);
  }, { timeout: 12_000, evade, fireAtEnemies: false });
  const down = await fight(page, "Real Boss defeat", ({ full }) =>
    full.rewards.some(({ sourceId, kind }) => sourceId === boss.id && kind === "boss"),
    { fixed: center(boss.lair), timeout: 75_000, evade });
  assert.equal(down.full.boss.phase, "defeated");
  assert.ok(down.full.discovered.unlockedContentIds.includes("title.warden"));
  assert.ok(down.full.metrics.forms["form.gatling"].attacks > formed.full.metrics.forms["form.gatling"].attacks);
  const fireTicks = down.full.metrics.fireTicks - formed.full.metrics.fireTicks;
  const multiHitAttacks = down.full.metrics.forms["form.gatling"].multiHitAttacks - formedHits;
  evidence("Dual-group Gatling and real Boss title", down, { boss: down.full.boss, bossStats: down.full.bossStats,
    fightMs: down.elapsedMs - active.elapsedMs, fireTicks, multiHitAttacks, metrics: down.full.metrics });

  // Open the authored west route before triggering the irreversible in-match collapse.
  await route.go(FULL_WORLD.spawn, { tier: 3 });
  await route.follow(world.routes.west);
  await route.go(south.campApproach);
  const started = await fight(page, "Core actually destroyed", ({ campHp, full }) => campHp === 0 && full.collapse?.startedAt,
    { fixed: center(world.camp), timeout: 30_000 });
  evidence("Destroyed southern core after opening route", started, { collapse: started.full.collapse });
  await route.go(FULL_WORLD.spawn, { protect: false });
  const cross = world.routes.west.findIndex(({ row }) => row <= 66);
  await route.follow(world.routes.west.slice(0, cross + 1), { protect: false });
  const midpoint = await snapshot(page);
  evidence("Entered cleared northbound passage", midpoint, { collapse: midpoint.full.collapse });
  await route.follow(world.routes.west.slice(cross + 1), { protect: false });
  const result = await extract(page, route, world);
  assert.equal(result.terminal.campHp, 0);
  assert.equal(result.archive.profileId, previous.profileId);
  assert.deepEqual(result.archive.receipts.slice(0, -1), previous.receipts);
  const progress = result.archive.archive.profile.progress;
  assert.ok(progress.unlockedContentIds.includes("threat.high") && progress.unlockedContentIds.includes("title.warden"));
  assert.ok(progress.cardPoolEligibilityIds.includes("form.gatling") && progress.cardPoolEligibilityIds.includes("element.gold"));
  const collapse = result.terminal.full.collapse;
  const remainingMs = collapse.startedAt + 12_000 +
    (world.map.rows - 1 - world.extraction.row) / createFullWorld(challengeSeed).pressure.collapseRowsPerSecond * 1_000
    - result.terminal.elapsedMs;
  assert.ok(collapse.frontier < world.map.rows && remainingMs > 0);
  evidence("Collapse and formed performance", result.terminal, {
    collapse, remainingMs, frames: await frameSummary(page, formedAt),
    gatling: result.terminal.full.metrics.forms["form.gatling"], fireTicks: result.terminal.full.metrics.fireTicks,
    activeGroupsAtExit: result.terminal.full.groups.filter(({ ownerId, status }) => ownerId === fire.ownerId && status === "active").length,
  });
  return { archive: result.archive, fireTicks, bossStats: down.full.bossStats };
}

async function highThreatAndLoss(page, origin, previous) {
  await openSetup(page, origin, 38);
  for (const [key, duration] of [["A", 1_500], ["S", 500]]) {
    await page.keyboard.down(key);
    try { await page.waitForTimeout(duration); } finally { await page.keyboard.up(key); }
  }
  await page.keyboard.press("E");
  await page.waitForFunction(() => document.querySelector("#full-terminal")?.textContent?.includes("已展出称号"), undefined,
    { timeout: 3_000 });
  assert.equal((await snapshot(page)).elapsedMs, 0);

  const { first: high } = await legs(page, origin, 38, { threat: "threat.high", carry: true });
  assert.equal(high.campHp, createFullWorld(38, "threat.high").pressure.campHp);
  await page.locator("#retry-round").click();
  await page.locator("#r2-start:enabled").waitFor();
  assert.equal(new URL(page.url()).searchParams.get("seed"), "38");
  assert.equal((await snapshot(page)).elapsedMs, 0);
  const first = await deploy(page, { carry: true });
  const world = createFullWorld(38, undefined, { legacy: true });
  const route = buildRoute(page, world, () => defendNearPlayer(page));
  assert.notEqual(first.runId, high.runId);
  assert.equal(first.full.threat, "threat.base");
  assert.deepEqual(first.full.cards, []);
  assert.deepEqual(first.full.groups, []);
  assert.ok(Object.values(first.full.levels).every((value) => value === 0));
  assert.equal(first.campHp, world.pressure.campHp);
  const branch = world.pickups.find(({ kind }) => kind === "fragment");
  assert.ok(!previous.archive.profile.progress.elementFragments.some(({ elementId }) => elementId === branch.element));
  await pickup(page, route, branch);
  await route.go(south.defense, { tier: 1 });
  await page.keyboard.press("2");
  await fight(page, "Destroy camp on an unprepared return", ({ campHp, phase }) => campHp === 0 || phase === "lost",
    { fixed: center(world.camp), timeout: 25_000 });
  const lost = await waitFor(page, "A live loss with newly found progress", ({ phase }) => phase === "lost", 50_000);
  assert.deepEqual(await readProfile(page), previous);
  assert.ok(lost.full.discovered.elementFragments.some(({ elementId }) => elementId === branch.element));
  evidence("Archived title, high threat, reset and actual loss preserve archive", lost, {
    newFragment: branch.element, collapse: lost.full.collapse, lossCause: lost.full.lossCause,
    highId: high.runId, highCampHp: high.campHp, baseId: first.runId, baseCampHp: first.campHp, receipts: previous.receipts.length,
  });
}

function checkResumeProfile(profile, expected, scenario) {
  assert.equal(profile.profileId, expected.profileId, "Resume uses the original isolated IndexedDB profile");
  const progress = profile.archive.profile.progress;
  const ordinaryReceipt = profile.receipts.find(({ runId }) => runId === expected.ordinaryRunId);
  assert.deepEqual(ordinaryReceipt?.discovered.blueprintIds.slice().sort(), BLUEPRINT_IDS);
  assert.ok(ordinaryReceipt.discovered.cardPoolEligibilityIds.includes("form.shotgun"));
  assert.ok(progress.cardPoolEligibilityIds.includes("element.fire"));
  if (scenario === "defeat") {
    assert.equal(profile.receipts.at(-1).runId, expected.challengeRunId);
    assert.ok(progress.unlockedContentIds.includes("threat.high") && progress.unlockedContentIds.includes("title.warden"));
  } else assert.equal(profile.receipts.at(-1).runId, expected.ordinaryRunId);
}

const scenario = process.argv[2] ?? "full";
assert.ok(["opening", "ordinary", "challenge", "defeat", "full"].includes(scenario));
const resume = scenario === "challenge" || scenario === "defeat";
const playtestUrl = process.env.ESTD_FULL_PLAYTEST_URL;
assert.ok(!resume || playtestUrl, "A resumed Edge profile must use the exact same test origin");
const service = playtestUrl ? { url: playtestUrl, close: async () => {} } : await openBrowserTestServer({ playtest: true, ai01Playtest: true });
const origin = new URL(service.url).origin;
const tempRoot = await realpath(tmpdir());
const tempPrefix = "estd-full-edge-";
const resumeDirectory = process.env.ESTD_FULL_EDGE_PROFILE;
assert.equal(Boolean(resumeDirectory), resume, "Resume a challenge or defeat using ESTD_FULL_EDGE_PROFILE");
const directory = resume ? await realpath(resumeDirectory) : await mkdtemp(join(tempRoot, tempPrefix));
assert.equal(dirname(directory), tempRoot);
assert.ok(basename(directory).startsWith(tempPrefix));
const markerFile = join(directory, "estd-full-test-profile.json");
const marker = resume ? JSON.parse(await readFile(markerFile, "utf8")) : { kind: "estd-full-real-play", origin };
assert.equal(marker.kind, "estd-full-real-play");
assert.equal(marker.origin, origin, "Archived browser evidence remains associated with its exact origin");
const saveMarker = () => writeFile(markerFile, JSON.stringify(marker), "utf8");
let context;
let page;
let passed = false;
const errors = [];
async function launchEdge() {
  context = await chromium.launchPersistentContext(directory, {
    channel: "msedge", headless: true, viewport: { width: 1600, height: 1100 },
  });
  page = context.pages()[0] ?? await context.newPage();
  page.on("pageerror", (error) => errors.push(error.message));
}

try {
  await launchEdge();
  let previous;
  if (resume) {
    await openSetup(page, origin, ordinarySeed);
    previous = await readProfile(page);
    checkResumeProfile(previous, marker, scenario);
    assert.equal(marker.reopenedAndFired, true);
  } else {
    previous = await ordinary(page, origin, scenario === "opening");
    if (previous) {
      marker.profileId = previous.profileId;
      marker.ordinaryRunId = previous.receipts.at(-1).runId;
      await saveMarker();
      await context.close();
      await launchEdge();
      await verifyReopened(page, origin, previous);
      if (process.env.ESTD_TEST_EXPORT_PATH) {
        await openSetup(page, origin, ordinarySeed);
        const map = await page.locator("#full-shelter-map").boundingBox();
        assert.ok(map);
        await page.mouse.click(map.x + 3.5 / 12 * map.width, map.y + 3.5 / 8 * map.height);
        const download = page.waitForEvent("download");
        await page.getByRole("button", { name: "导出完整档案 JSON" }).click();
        await (await download).saveAs(process.env.ESTD_TEST_EXPORT_PATH);
        const exported = JSON.parse(await readFile(process.env.ESTD_TEST_EXPORT_PATH, "utf8"));
        assert.equal(exported.profile.profileId, previous.profileId);
        assert.deepEqual(exported.profile.receipts, previous.receipts);
      }
      marker.reopenedAndFired = true;
      await saveMarker();
    }
  }
  if (scenario === "full" || scenario === "challenge") {
    const result = await challenge(page, origin, previous);
    previous = result.archive;
    marker.challengeRunId = previous.receipts.at(-1).runId;
    await saveMarker();
    assert.ok(result.fireTicks > 0, "The real dual-group Gatling fires at least one damage-over-time tick");
    assert.ok(result.bossStats.sweeps > 0 && result.bossStats.pulses > 0, "Both live Warden attacks resolve");
  }
  if (scenario === "full" || scenario === "defeat") await highThreatAndLoss(page, origin, previous);
  assert.deepEqual(errors, []);
  const browser = context.browser()?.version();
  assert.ok(browser);
  passed = true;
  console.log(JSON.stringify({ browser, scenario, humanInputApi: "keyboard and pointer", normalClock: true,
    isolatedProfile: true, origin, reopenedAndFired: marker.reopenedAndFired }));
} catch (failure) {
  console.error("Full browser last state", JSON.stringify(await snapshot(page).catch(() => ({}))));
  throw failure;
} finally {
  try {
    await context?.close();
  } finally {
    await service.close();
    const keep = marker.ordinaryRunId && (!passed || scenario === "ordinary" || scenario === "challenge");
    if (keep) console.log(JSON.stringify({ isolatedEdgeProfile: directory, ...marker }));
    else {
      const target = await realpath(directory);
      assert.equal(dirname(target), tempRoot);
      assert.ok(basename(target).startsWith(tempPrefix));
      await rm(target, { recursive: true, maxRetries: 3 });
    }
  }
}
