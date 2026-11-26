import assert from 'node:assert/strict';
import { GENERATED_GOAL } from '../src/generated-map.ts';
import { MINING_CONFIG } from '../src/mining-config.ts';
import { advanceUntil, openChallenge, readRound } from './browser-challenge.mjs';
import { replayEndgame } from './endgame-replay.mjs';
import { readCardInventory } from './browser-card-feedback.mjs';

const elapsed = async (page, run) => Math.round(await page.evaluate(() => performance.now()) - run.start);
const pathSearches = async (page) => Number(await page.locator('#defense-stats').getAttribute('data-searches'));

async function readEvacuation(page) {
  const data = await page.locator('#evacuation').evaluate((panel) => ({ ...panel.dataset }));
  return Object.fromEntries(Object.entries(data).map(([key, value]) => [key, key === 'outcome' ? value : Number(value)]));
}

async function dig(page, run, target) {
  await run.game.inspect(target, '可挖地形');
  const label = await page.locator('#hover-cell').textContent();
  const hp = Number(label.match(/HP (\d+)\//)?.[1]);
  assert.ok(hp > 0, label);
  await page.mouse.down({ button: 'left' });
  try {
    await page.clock.runFor(16);
    for (let strikes = 0; strikes < hp + 2; strikes += 1) {
      if ((await page.locator('#hover-cell').textContent()).includes('空地')) break;
      await page.clock.runFor(MINING_CONFIG.attackIntervalMs);
    }
  } finally {
    await page.mouse.up({ button: 'left' });
  }
  await run.game.inspect(target, '空地');
}

const label = ({ col, row }) => '(' + col + ', ' + row + ')';

async function inspectSoil(page, run, target) {
  await run.game.inspect(target, '可挖地形');
  const details = await page.locator('#hover-cell').textContent();
  const hp = details.match(/HP (\d+\/\d+)/)?.[1];
  assert.ok(hp, details);
  return hp;
}

async function runEndgame(page, url, seed, strategy, { soil = false, win = strategy === 'B3', southernDefense = false } = {}) {
  const plan = replayEndgame(seed, strategy, { breachMode: 'charge', towerWallSynergy: true,
    towerPlacement: soil ? 'soil' : 'empty', southernDefense });
  assert.equal(plan.outcome, win ? 'won' : 'lost');
  await page.addInitScript(() => {
    const observed = new Set();
    const original = CanvasRenderingContext2D.prototype.fillText;
    CanvasRenderingContext2D.prototype.fillText = function (text, ...args) {
      if (/^(?:≈\d+|\d+→\d+)$/.test(text)) observed.add(text);
      return original.call(this, text, ...args);
    };
    window.readArmoredChargeLabels = () => [...observed];
  });
  const run = await openChallenge(page, url, seed, 'w25', 'combined', { playtestUrl: '/' });
  const start = page.locator('#evacuation-start');
  assert.ok(await start.isHidden());
  await page.keyboard.press('KeyE');
  await page.clock.runFor(16);
  assert.equal((await readEvacuation(page)).planned, 0, 'E cannot activate from the southern start');

  let arrivalMs;
  let activationMs;
  let activeWave;
  let searchesAtActivation;
  const construction = { wall: 0, tower: 0, economy: 0 };
  const paidCards = [];
  let completedMerges = 0;
  const plantedTerrain = new Map();
  const mergeEvidence = [];
  let southernDeploymentAtMs;
  let interruptedAction;
  for (const [index, action] of plan.actions.entries()) {
    if (southernDefense && (await readRound(page)).phase === 'lost') break;
    try {
      const { target } = action;
      switch (action.type) {
        case 'walk':
          await run.game.walkTo(target, true);
          if (arrivalMs === undefined && target.col === GENERATED_GOAL.col && target.row === GENERATED_GOAL.row) {
            arrivalMs = await elapsed(page, run);
            assert.notEqual((await readRound(page)).phase, 'won', 'Northern arrival must never grant victory');
            assert.equal((await readEvacuation(page)).planned, 0);
            assert.ok(await start.isVisible());
          }
          break;
        case 'dig':
          await dig(page, run, target);
          break;
        case 'technology':
          await run.buildTechnology(target);
          break;
        case 'research':
          await run.researchTool();
          break;
        case 'draw':
          paidCards.push(await run.draw(action.card));
          break;
        case 'place':
          if (soil && action.kind === 'tower') {
            const before = await readCardInventory(page);
            await run.select('tower');
            plantedTerrain.set(label(target), await inspectSoil(page, run, target));
            await run.clickBoard();
            assert.match(await page.locator('#expedition-feedback').textContent(), /^已建造/);
            assert.deepEqual(await readCardInventory(page), { ...before, tower: before.tower - 1 });
          } else await run.place(action.kind, target);
          construction[action.kind] += 1;
          break;
        case 'merge': {
          const planned = plan.merges[completedMerges];
          assert.ok(planned);
          await run.game.inspect(target, soil ? '可挖地形' : '空地');
          await run.clickBoard();
          const merge = page.locator('#merge-confirm');
          assert.ok(await merge.isEnabled());
          if (soil) {
            assert.match(await page.locator('#merge-tiles').textContent(), /腾出塔位/);
            assert.equal((await page.locator('#merge-risk').textContent()).trim(), '');
          }
          await merge.click();
          await page.clock.runFor(32);
          if (await merge.isVisible()) {
            await merge.click();
            await page.clock.runFor(32);
          }
          const expected = planned.building.evolution.kind === 'burst' ? 'Burst' : 'Piercing';
          assert.match(await page.locator('#expedition-feedback').textContent(), new RegExp('^已合成 ' + expected));
          for (const tile of planned.released) run.occupied.delete(label(tile));
          if (soil) {
            const foundations = [];
            for (const tile of [target, ...planned.released]) {
              const hp = await inspectSoil(page, run, tile);
              assert.equal(hp, plantedTerrain.get(label(tile)), label(tile));
              foundations.push({ tile, hp });
            }
            mergeEvidence.push({ retained: target, kind: planned.building.evolution.kind, foundations });
          }
          completedMerges += 1;
          if (southernDefense) southernDeploymentAtMs = await elapsed(page, run);
          break;
        }
        case 'evacuate':
          assert.ok(arrivalMs > 0);
          activeWave = (await readRound(page)).wave;
          searchesAtActivation = await pathSearches(page);
          if (strategy === 'B1') await page.keyboard.press('KeyE');
          else await start.click();
          await page.clock.runFor(16);
          activationMs = await elapsed(page, run);
          assert.equal((await readRound(page)).phase, 'evacuating');
          assert.match(await page.locator('#goal-status').textContent(), /守住装置/);
          assert.equal((await readEvacuation(page)).hp, 6);
          await page.keyboard.press('KeyE');
          await page.clock.runFor(16);
          assert.equal((await readEvacuation(page)).planned, 32, 'Repeated interaction cannot duplicate a batch');
          break;
        default:
          assert.fail('Unexpected browser route action ' + action.type);
      }
    } catch (error) {
      const current = { index, action, cell: await run.game.position(), time: await elapsed(page, run),
        phase: (await readRound(page)).phase, cash: await run.cash() };
      if (southernDefense && completedMerges === 1 && current.phase === 'lost'
        && (action.type === 'walk' || action.type === 'dig')) {
        interruptedAction = current;
        break;
      }
      throw new Error('Paid evacuation replay stopped: ' + JSON.stringify(current), { cause: error });
    }
  }

  const terminal = await advanceUntil(page, ({ phase }) => phase === 'won' || phase === 'lost',
    'Evacuation must reach its actual combat outcome', 75_000, 1_024);
  const result = await readEvacuation(page);
  const report = await page.locator('#round-combat-report').textContent();
  assert.match(report, /塔击杀 \d+ · 撞墙阻断 \d+ · 重装撞击削弱 \d+/);
  const nominalWeakening = Number(report.match(/重装撞击削弱 (\d+)/)[1]);
  const chargeLabels = await page.evaluate(() => window.readArmoredChargeLabels());
  const terminalState = { seed, strategy, arrivalMs, activationMs, endedMs: await elapsed(page, run), construction, paidCards,
    completedMerges, nominalWeakening, chargeLabels, mergeEvidence,
    mountedDeploymentPlan: plan.mountedDeployments, southernPressurePlan: plan.southernPressure,
    playerHp: terminal.hp,
    newPathFields: searchesAtActivation === undefined ? undefined : await pathSearches(page) - searchesAtActivation, ...result };
  if (southernDefense && activationMs === undefined) {
    assert.equal(terminal.phase, 'lost');
    assert.equal(terminal.hp, 0);
    assert.deepEqual(construction, { wall: 0, tower: 4, economy: 0 }, 'The southern array is the only defense deployed');
    assert.equal(paidCards.filter((card) => card === 'tower').length, 4);
    assert.equal(completedMerges, 1);
    assert.equal(mergeEvidence[0]?.kind, 'piercing');
    assert.ok(mergeEvidence[0].retained.row >= 90 && southernDeploymentAtMs > 0);
    assert.equal(result.planned, 0, 'The sample ends before the player can activate evacuation');
    const lastCell = await run.game.position();
    assert.ok(lastCell.row < 80, 'The player must advance substantially north of the southern array');
    const stratum = (await page.locator('#round-stage').textContent()).trim();
    const totalSpawned = Number(await page.locator('#defense-stats').getAttribute('data-spawned'));
    assert.ok(totalSpawned >= terminal.towerKills && totalSpawned > 0);
    return { ...terminalState, outcome: 'player-loss', lastCell, stratum, totalSpawned,
      wavesStarted: terminal.wave, southTowerKills: terminal.towerKills,
      southKillShare: terminal.towerKills / totalSpawned, southernDeploymentAtMs,
      autonomousAfterPlacementMs: terminalState.endedMs - southernDeploymentAtMs, interruptedAction };
  }
  assert.equal(terminal.wave, activeWave, 'Evacuation must suppress new ordinary waves');
  assert.ok(terminal.hp > 0, JSON.stringify(terminalState));
  assert.equal(result.pending, 0);
  if (!win) {
    assert.equal(terminal.phase, 'lost', JSON.stringify(terminalState));
    assert.equal(result.outcome, 'evacuation');
    assert.equal(result.hp, 0);
    assert.ok(result.contacts >= 3);
    assert.equal(result.damage, 6);
    assert.match(await page.locator('#goal-status').textContent(), /战败.*装置已摧毁/);
  } else {
    assert.equal(terminal.phase, 'won', JSON.stringify(terminalState));
    assert.equal(result.outcome, 'won');
    assert.deepEqual([result.firstSpawned, result.secondSpawned, result.spawned, result.resolved, result.active], [12, 20, 32, 32, 0]);
    assert.ok(result.hp > 0 && construction.wall > 0 && construction.tower > 0);
    assert.ok(nominalWeakening > 0, JSON.stringify(terminalState));
    assert.match(await page.locator('#goal-status').textContent(), /撤离成功.*已清场/);
  }
  if (soil) assert.ok(completedMerges > 0);
  else if (strategy === 'B4') assert.equal(completedMerges, 1);
  return terminalState;
}

export const runPlaytestEvacuationLossSmoke = (page, url) => runEndgame(page, url, 12, 'B1');
export const runPlaytestEvacuationVictorySmoke = (page, url) => runEndgame(page, url, 12, 'B3');
export const runPlaytestChargedEvacuationBurstSmoke = (page, url) => runEndgame(page, url, 60, 'B4');
export const runPlaytestSoilVictorySmoke = (page, url) => runEndgame(page, url, 60, 'B3', { soil: true });
export const runPlaytestSoilLossSmoke = (page, url) => runEndgame(page, url, 12, 'B3', { soil: true, win: false });
export const runPlaytestSoilSouthernPressureSmoke = (page, url) => runEndgame(page, url, 38, 'B1',
  { soil: true, win: false, southernDefense: true });
