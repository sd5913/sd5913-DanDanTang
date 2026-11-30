import assert from "node:assert/strict";
import { cellCenter, TILE_SIZE } from "../src/player.ts";
import { R1 } from "../src/r1-config.ts";
import { R2 } from "../src/r2-config.ts";
import { R2_ARCHIVE_DB, R2_ARCHIVE_STORE, R2_ARCHIVE_RECORD } from "../src/r2-archive.ts";

const directions = [[0, -1], [-1, 0], [1, 0], [0, 1]];
const buildButtons = { base: "#r1-buy-base", wall: "#r1-buy-wall", tower: "#r1-buy-tower" };
const buildKinds = { base: "technology", wall: "wall", tower: "tower" };
const buildCosts = { base: R2.base.cost, wall: R1.wall.cost, tower: R1.tower.cost };
const jsonFields = ["full", "visibleEnemies", "blueprints", "knownBlueprints", "soilHitsByTier", "soilBreaksByTier"];
const numbers = [
  "elapsedMs", "playerX", "playerY", "playerCol", "playerRow", "cameraX", "cameraY", "scale", "viewWidth", "viewHeight",
  "hoverCol", "hoverRow", "hoverHp", "hoverSoilDamage", "hoverTerrainLevel", "campHp", "campDestroyedAt",
  "firstBaseAt", "firstResearchAt", "firstTowerAt", "firstWallAt", "firstEnemyHitAt", "enemyCount", "peakActive",
  "mining", "production", "kills", "supplies", "refunds", "spending", "baseSpending", "researchSpending",
  "towerHits", "wallHits", "smgFires", "shotsFired", "slot", "magazineAmmo",
];

export const center = cellCenter;
export const position = (state) => ({ col: state.playerCol, row: state.playerRow });
export const same = (left, right) => left.col === right.col && left.row === right.row;
export const cellKey = ({ col, row }) => `${col},${row}`;
export const patrolEngagementDistance = 134;

export async function snapshot(page) {
  return page.evaluate(({ jsonFields, numbers }) => {
    const data = { ...document.querySelector("#r1-status")?.dataset };
    for (const field of numbers) data[field] = Number(data[field] || 0);
    for (const field of jsonFields) data[field] = JSON.parse(data[field] || "null");
    data.phase = document.querySelector("#r1-state")?.dataset.phase;
    data.save = document.querySelector("#r2-save")?.dataset.status;
    for (const name of ["gold", "health"]) {
      data[name] = Number(document.querySelector("#r1-" + name)?.textContent?.trim().split("/")[0] || 0);
    }
    data.feedback = document.querySelector("#r1-feedback")?.textContent?.trim();
    data.bundle = performance.getEntriesByType("resource").map(({ name }) => new URL(name).pathname)
      .find((path) => /^\/assets\/r1-main-[^/]+\.js$/.test(path));
    return data;
  }, { jsonFields, numbers });
}

export async function waitFor(page, description, matches, timeoutMs = 5_000) {
  const deadline = Date.now() + timeoutMs;
  let state;
  do {
    state = await snapshot(page);
    if (matches(state)) return state;
    assert.notEqual(state.phase, "lost", `${description}: ${JSON.stringify(state)}`);
    await page.waitForTimeout(35);
  } while (Date.now() < deadline);
  assert.fail(`${description}: ${JSON.stringify(state)}`);
}

export async function openSetup(page, origin, seed) {
  const url = new URL("/", origin);
  url.searchParams.set("seed", String(seed));
  url.searchParams.set("r1metrics", "1");
  assert.equal((await page.goto(url.href))?.status(), 200);
  await page.locator("#r2-start:enabled").waitFor();
  const state = await snapshot(page);
  assert.ok(state.bundle, "The entry served a hashed production game bundle");
  assert.equal(state.elapsedMs, 0, "The safety house does not advance the expedition clock");
}

export async function selectWithKeys(page, selector, value) {
  const select = page.locator(selector);
  const options = await select.locator("option").evaluateAll((items) =>
    items.filter((item) => !item.disabled && !item.closest("optgroup")?.disabled).map((item) => item.value));
  assert.ok(options.includes(value), `${value} is an enabled choice at ${selector}`);
  if (await select.inputValue() === value) return;
  await select.click();
  await page.keyboard.press("Home");
  for (let index = 0; index < options.indexOf(value); index++) await page.keyboard.press("ArrowDown");
  await page.keyboard.press("Enter");
  assert.equal(await select.inputValue(), value);
}

export async function deploy(page, { carry = false, threat = "threat.base" } = {}) {
  const carryInput = page.locator("#r2-carry:enabled");
  if (carry && !await carryInput.isChecked()) await carryInput.click();
  if (threat !== "threat.base") await selectWithKeys(page, "#full-threat", threat);
  await page.locator("#r2-start").click();
  const state = await waitFor(page, "The live round starts", (data) => data.runId && data.viewWidth && data.full);
  assert.equal(state.phase, "playing");
  assert.equal(state.gold, 0);
  assert.ok(state.elapsedMs < 3_000);
  if (process.env.ESTD_FULL_EXPECT_BUNDLE) assert.equal(state.bundle, "/assets/" + process.env.ESTD_FULL_EXPECT_BUNDLE);
  return state;
}

export async function readProfile(page) {
  const raw = await page.evaluate(({ database, storeName, record }) => new Promise((resolve, reject) => {
    const request = indexedDB.open(database, 1);
    request.onerror = () => reject(request.error);
    request.onupgradeneeded = () => request.transaction.abort();
    request.onsuccess = () => {
      const db = request.result;
      const transaction = db.transaction(storeName, "readonly");
      const stored = transaction.objectStore(storeName).get(record);
      transaction.onabort = () => { db.close(); reject(transaction.error); };
      transaction.oncomplete = () => { db.close(); resolve(stored.result ?? null); };
    };
  }), { database: R2_ARCHIVE_DB, storeName: R2_ARCHIVE_STORE, record: R2_ARCHIVE_RECORD });
  return raw === null ? null : JSON.parse(raw);
}

export async function aim(page, point) {
  const [{ cameraX, cameraY, scale, viewWidth, viewHeight }, box] = await Promise.all([
    snapshot(page), page.locator("#r1-canvas").boundingBox(),
  ]);
  assert.ok(box && scale > 0 && viewWidth > 0 && viewHeight > 0);
  const x = (point.x - cameraX) * scale * box.width / viewWidth;
  const y = (point.y - cameraY) * scale * box.height / viewHeight;
  assert.ok(x >= 0 && y >= 0 && x < box.width && y < box.height,
    JSON.stringify({ point, cameraX, cameraY, scale, box }));
  await page.mouse.move(box.x + x, box.y + y);
}

export async function hover(page, target) {
  await aim(page, center(target));
  return waitFor(page, "The pointer reaches " + cellKey(target),
    ({ hoverCol, hoverRow }) => hoverCol === target.col && hoverRow === target.row, 3_000);
}

export async function clickCell(page, target) {
  await hover(page, target);
  await page.mouse.down();
  await page.mouse.up();
}

export async function walk(page, target, engage) {
  const destination = center(target);
  const initial = await snapshot(page);
  const axes = [["playerX", destination.x, ["A", "D"]], ["playerY", destination.y, ["W", "S"]]];
  // Center in the corridor's other axis before turning a corner. The player's half-width
  // allows just five world pixels of lateral error in a one-tile corridor.
  if (initial.playerRow === target.row && initial.playerCol !== target.col) axes.reverse();
  for (const [field, value, keys] of axes) {
    let corrections = 0;
    for (;;) {
      const state = await snapshot(page);
      assert.equal(state.phase, "playing", JSON.stringify({ target, phase: state.phase, point: position(state) }));
      const current = state[field];
      if (Math.abs(current - value) <= TILE_SIZE / 6) break;
      assert.ok(corrections < 7, JSON.stringify({ target, field, value, current, corrections }));
      const direction = Math.sign(value - current);
      const movement = keys[direction > 0 ? 1 : 0];
      await page.keyboard.down(movement);
      let stopped;
      try {
        stopped = await page.waitForFunction(({ field, value, direction, alert }) => {
          const data = document.querySelector("#r1-status")?.dataset;
          if (direction * (value - Number(data?.[field])) <= 3
            || document.querySelector("#r1-state")?.dataset.phase !== "playing") return "done";
          if (alert && JSON.parse(data?.visibleEnemies || "[]").some(({ x, y }) =>
            Math.hypot(x - Number(data.playerX), y - Number(data.playerY)) < alert)) return "patrol";
          return false;
        }, { field, value, direction, alert: engage ? patrolEngagementDistance : 0 },
        { timeout: 6_000 + 18 * Math.abs(current - value) });
      } catch (error) {
        const state = await snapshot(page);
        throw new Error(JSON.stringify({ target, field, value, from: position(initial), reached: position(state),
          x: state.playerX, y: state.playerY, phase: state.phase }), { cause: error });
      } finally {
        await page.keyboard.up(movement);
      }
      const outcome = await stopped.jsonValue();
      await stopped.dispose();
      if (outcome === "patrol") await engage();
      else corrections += 1;
    }
  }
  const state = await snapshot(page);
  assert.equal(state.phase, "playing", JSON.stringify(state));
  assert.deepEqual(position(state), target);
}

export async function dig(page, target) {
  const prior = await hover(page, target);
  if (prior.hoverTerrain === "empty") return prior;
  assert.equal(prior.hoverTerrain, "dirt", JSON.stringify({ target, prior }));
  assert.ok(prior.hoverSoilDamage > 0, "Soil is in range and is the first real impact");
  await page.mouse.down();
  try {
    const after = await waitFor(page, "Live excavation opens " + cellKey(target),
      ({ hoverCol, hoverRow, hoverTerrain }) =>
        hoverCol === target.col && hoverRow === target.row && hoverTerrain === "empty", 55_000);
    assert.ok(after.mining > prior.mining, "Real excavation credited mining income");
    return after;
  } finally {
    await page.mouse.up();
  }
}

export async function place(page, kind, cell) {
  const before = await snapshot(page);
  await page.locator(buildButtons[kind]).click();
  await clickCell(page, cell);
  const after = await waitFor(page, `Place paid ${kind} at ${cellKey(cell)}`,
    (state) => state.spending >= before.spending + buildCosts[kind] && state.hoverBuilding === buildKinds[kind]);
  assert.equal(after.spending - before.spending, buildCosts[kind]);
  return after;
}

export async function research(page, pool, { target, preferred = [] } = {}) {
  const before = await snapshot(page);
  const menu = page.locator("#r2-research");
  const poolButton = page.locator("#r2-research-" + pool);
  if (!await poolButton.isVisible()) await menu.click();
  if (target) await selectWithKeys(page, "#full-target", target);
  await poolButton.click({ timeout: 4_000 });
  const choices = page.locator("[data-research-id]:visible");
  await choices.first().waitFor();
  const offered = await choices.evaluateAll((buttons) => buttons.map((button) => button.dataset.researchId));
  assert.equal(new Set(offered).size, offered.length);
  if (target) assert.ok(offered.includes(target), `${target} is a candidate after payment`);
  const wanted = [target, ...preferred].find((id) => offered.includes(id)) ?? offered[0];
  const paid = await snapshot(page);
  assert.ok(paid.researchSpending > before.researchSpending, "Research options follow real payment");
  await page.locator(`[data-research-id="${wanted}"]:visible`).click();
  if (await poolButton.isVisible()) await menu.click();
  return { id: wanted, price: paid.researchSpending - before.researchSpending, offered };
}

export function buildRoute(page, world, engage) {
  const opened = new Set();
  const blocked = new Set();
  const isOpen = (cell) => opened.has(cellKey(cell)) || world.map.getCell(cell)?.terrain === "empty";

  // Search authored terrain only. Browser state changes exclusively through the input helpers.
  function plan(start, destination, { tier = 0, inside = () => true } = {}) {
    const queues = new Map([[0, [start]]]);
    const visited = new Map([[cellKey(start), { cost: 0, cell: start, previous: undefined }]]);
    while (queues.size) {
      const cost = Math.min(...queues.keys());
      const layer = queues.get(cost);
      queues.delete(cost);
      for (const cell of layer) {
        let node = visited.get(cellKey(cell));
        if (node.cost !== cost) continue;
        const terrain = world.map.getCell(cell);
        if (destination(cell, isOpen(cell), terrain)) {
          const route = [];
          for (; node.previous; node = node.previous) route.push(node.cell);
          return route.reverse();
        }
        for (const [dx, dy] of directions) {
          const next = { col: cell.col + dx, row: cell.row + dy };
          const id = cellKey(next);
          if (!inside(next) || blocked.has(id)) continue;
          const tile = world.map.getCell(next);
          if (!tile) continue;
          const open = isOpen(next);
          if (!open && (tile.terrain !== "dirt" || tile.terrainLevel > tier)) continue;
          const nextCost = cost + (open ? 1 : 2 + Math.ceil(tile.hp / 3));
          if ((visited.get(id)?.cost ?? Infinity) <= nextCost) continue;
          const queued = queues.get(nextCost) ?? [];
          queued.push(next);
          queues.set(nextCost, queued);
          visited.set(id, { cost: nextCost, cell: next, previous: node });
        }
      }
    }
  }

  async function follow(cells, { protect = true } = {}) {
    let anchor = position(await snapshot(page));
    for (let index = 0; index < cells.length;) {
      const first = cells[index];
      if (same(anchor, first)) { index += 1; continue; }
      const dc = first.col - anchor.col;
      const dr = first.row - anchor.row;
      assert.equal(Math.abs(dc) + Math.abs(dr), 1, JSON.stringify({ anchor, first }));
      assert.equal(blocked.has(cellKey(first)), false, "Route cannot cross a placed wall");
      if (!isOpen(first)) {
        if (protect) await engage?.();
        await dig(page, first);
        opened.add(cellKey(first));
      }
      let end = first;
      index += 1;
      while (index < cells.length && cells[index].col - end.col === dc && cells[index].row - end.row === dr
        && isOpen(cells[index]) && !blocked.has(cellKey(cells[index]))) {
        end = cells[index];
        index += 1;
      }
      await walk(page, end, protect ? engage : undefined);
      anchor = end;
    }
  }

  async function go(target, options = {}) {
    const start = position(await snapshot(page));
    const cells = plan(start, (point) => same(target, point), options);
    assert.ok(cells, `A route exists from ${cellKey(start)} to ${cellKey(target)}`);
    await follow(cells, options);
  }

  async function earn(target, inside) {
    for (let attempt = 0; attempt < 140; attempt += 1) {
      const state = await snapshot(page);
      assert.equal(state.phase, "playing", JSON.stringify(state));
      if (state.gold >= target) return state;
      const cells = plan(position(state), (_cell, open, tile) => !open && tile?.terrain === "dirt" && tile.terrainLevel === 1,
        { tier: 1, inside });
      assert.ok(cells?.length, "Tier I income remains available near the working base");
      await follow(cells);
    }
    assert.fail("The legitimate mining budget was not reached");
  }

  async function construct(kind, cell) {
    const result = await place(page, kind, cell);
    if (kind === "wall" || !isOpen(cell)) blocked.add(cellKey(cell));
    return result;
  }

  return { go, follow, earn, construct, isOpen };
}

export async function startFrameSample(page) {
  await page.evaluate(() => {
    const intervals = [];
    let last;
    window.fullBrowserFrameSample = intervals;
    function sample(stamp) {
      const status = document.querySelector("#r1-status")?.dataset;
      if (last !== undefined && document.querySelector("#r1-state")?.dataset.phase === "playing") {
        const live = Number(status?.enemyCount || 0);
        if (intervals.length < 160_000) intervals.push({ ms: stamp - last, live, tick: Number(status?.elapsedMs || 0) });
      }
      last = stamp;
      requestAnimationFrame(sample);
    }
    requestAnimationFrame(sample);
  });
}

export async function frameSummary(page, formedAt = Infinity) {
  const frames = await page.evaluate(() => window.fullBrowserFrameSample ?? []);
  const describe = (intervals) => {
    const sorted = intervals.map(({ ms }) => ms).sort((a, b) => a - b);
    return { samples: sorted.length, p95: sorted[Math.ceil(sorted.length * 0.95) - 1],
      p99: sorted[Math.ceil(sorted.length * 0.99) - 1], max: sorted.at(-1),
      peakEnemies: intervals.reduce((peak, { live }) => Math.max(peak, live), 0) };
  };
  return {
    enemies: describe(frames.filter(({ live }) => live > 0)),
    formed: describe(frames.filter(({ tick, live }) => tick >= formedAt && live > 0)),
  };
}
