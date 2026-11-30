import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdtemp, rmdir, unlink, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright-core";
import { build as bundle } from "vite";
import { measureHorde } from "./ai02-load-fixture.mjs";

// A production-bundled fixture with the actual FullRun, enemies, Canvas and construction UI.
// The plateau prebuilds an arena and refills authorized source slots through normal spawn rules.
// The benchmark bypasses acquisition timing and protects the fixture structures/player.
async function measure(mode, durationMs, api) {
  const { FullRun, FullFieldUi, R1, R1View, worldToCell } = api;
  const cell = (col, row) => ({ col, row });
  const stage = mode === "formed";
  const seed = 0x91d00a52;
  const history = { blueprintIds: [], elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [] };
  const view = new R1View(document.getElementById("board"));
  const fieldUi = new FullFieldUi(() => {});
  const run = new FullRun(seed, `run.performance.${mode}`, history, false, "threat.base",
    (death) => view.recordDeath(death), { ai02: false });
  const map = run.field.map;
  const pressure = run.fullWorld.pressure;
  const require = (condition, context) => {
    if (!condition) throw new Error(context);
  };

  run.time = stage ? 720_000 : 59_000;
  run.health = 1_000_000;
  if (stage) {
    for (let row = 116; row <= 126; row += 1) {
      for (let col = 24; col <= 43; col += 1) {
        const target = cell(col, row);
        const tile = map.getCell(target);
        if (tile?.terrain === "dirt") map.applyProjectileDamage(target, tile.hp, "any-tier");
      }
    }
  }
  const base = map.placeBuilding("technology", cell(27, 121), 10_000);
  require(base, "Fixture base placement failed");
  const towerAt = (site) => {
    const tower = map.placeBuilding("tower", cell(...site), 10_000);
    require(tower, `Fixture tower placement failed at ${site}`);
    return tower;
  };
  let nextGrant = 1;
  const issue = (cardId, count) => {
    const grants = [{ cardId, count, sourceId: `perf.${nextGrant++}` }];
    require(run.build.issue(grants, base) === count, `Failed to issue ${cardId}`);
    return run.build.cards.slice(-count).map(({ id, state }) => {
      require(state === "ground" && run.build.beginDrag(id), `Failed to grab ${cardId}`);
      require(run.build.stashDrag(), `Failed to stash ${cardId}`);
      return id;
    });
  };
  const morph = (site, formId) => {
    const tower = towerAt(site);
    const [cardId] = issue(formId, 1);
    require(run.build.beginDrag(cardId), "Failed to start form drag");
    const denial = run.build.dropCard(tower.cell);
    require(!denial, `${formId}: ${denial}`);
    return tower;
  };
  const install = (tower, moduleId, pattern, rotation, at) => {
    issue(moduleId, 4);
    const denial = run.build.placeGroup(tower.id, moduleId, pattern, rotation, cell(...at));
    require(!denial, `${moduleId} at ${at}: ${denial}`);
  };
  const sources = [
    { name: "camp", entries: [[38, 122], [35, 122], [37, 124], [34, 125]] },
    { name: "patrol", entries: [[37, 118], [39, 119], [34, 117]] },
    { name: "event", entries: [[39, 125], [40, 124], [39, 126]] },
    { name: "boss-reinforcement", entries: [[29, 126], [31, 126], [26, 125]] },
  ];
  let flareTowers = [];
  let flareTargets = [];
  let nextRefillAt = run.time;
  let nextFlareAt = run.time;
  let flareTurn = 0;
  let refilled = 0;
  let notInitiallyVisible = false;

  function refill() {
    if (!stage || run.time < nextRefillAt) return;
    nextRefillAt = run.time + 250;
    const active = run.forces.enemies;
    for (const { name, entries } of sources) {
      let present = active.filter(({ source }) => source === name).length;
      for (let attempt = 0; present < pressure.limits[name] && attempt < pressure.limits[name] * entries.length; attempt += 1) {
        if (active.length >= pressure.globalLimit) return;
        const entry = cell(...entries[attempt % entries.length]);
        const route = { id: `perf.${name}`, entry, route: [entry, cell(33, 120), cell(32, 124)], tier: 2 };
        // The private fixture entry bypasses source timing; normal source caps, occupancy and unit rules apply.
        const naturalCampEntry = name === "camp" && entry.col === run.fullWorld.entry.col && entry.row === run.fullWorld.entry.row;
        if (run.forces.spawn(run.time, run.player.position, true, name, naturalCampEntry ? undefined : route)) {
          present += 1;
          refilled += 1;
        }
      }
    }
  }

  if (stage) {
    run.armory.creditSupplies(1_100);
    for (const attribute of ["attack", "speed", "range"]) {
      const target = `research.tower.${attribute}`;
      for (let level = 0; level < 10; level += 1) {
        require(run.buyFullResearch(base.cell, "tower", target), `Could not buy ${target}`);
        require(run.chooseFullResearch(run.buildResearch.offer.id, target), `Could not select ${target}`);
      }
    }
    const vision = "research.player.vision";
    require(run.buyFullResearch(base.cell, "player", vision), "Could not buy fixture vision");
    require(run.chooseFullResearch(run.buildResearch.offer.id, vision), "Could not select fixture vision");
    const shotgun = morph([34, 121], "form.shotgun");
    install(shotgun, "module.gold", "square", 0, [34, 119]);
    install(shotgun, "module.gold", "line", 0, [30, 121]);
    const gatling = morph([35, 124], "form.gatling");
    install(gatling, "module.fire", "square", 0, [33, 124]);
    install(gatling, "module.water", "line", 0, [36, 124]);
    const sniper = morph([29, 117], "form.sniper");
    install(sniper, "module.gold", "line", 0, [25, 117]);
    install(sniper, "module.wood", "square", 0, [29, 115]);
    flareTowers = [morph([30, 119], "form.lookout"), morph([31, 119], "form.lookout")];
    flareTargets = [cell(39, 115), cell(40, 117)];
    notInitiallyVisible = !run.isVisible(flareTargets[0]);
    require(notInitiallyVisible, "First flare target was already in current vision");
    morph([27, 118], "form.extractor");
    towerAt([38, 125]);
    // The camp entrance has rock to either side. Gate the two exits around it
    // so a cohort must contact the low-HP front wall before it can go west.
    for (const [col, row, hp] of [[37, 122, 12], [38, 120, 10_000], [38, 124, 10_000]]) {
      require(map.placeBuilding("wall", cell(col, row), hp), "Fixture wall placement failed");
    }
    refill();
    require(run.combatBodies().length === pressure.globalLimit, `Fixture could not populate cap, got ${run.combatBodies().length}`);
  } else {
    towerAt([34, 120]);
    towerAt([33, 123]);
    run.forces.hitCamp(1, run.time);
  }

  let damageApplied = 0;
  let hitsApplied = 0;
  let hitsAttempted = 0;
  const hit = run.forces.hitEnemy.bind(run.forces);
  run.forces.hitEnemy = (id, damage, at, origin) => {
    const before = run.forces.enemies.find((enemy) => enemy.id === id)?.hp ?? 0;
    const killed = hit(id, damage, at, origin);
    const after = killed ? 0 : (run.forces.enemies.find((enemy) => enemy.id === id)?.hp ?? before);
    hitsAttempted += 1;
    if (before > after) {
      hitsApplied += 1;
      damageApplied += before - after;
    }
    return killed;
  };

  const start = run.time;
  const warmupMs = 2_000;
  const frames = [];
  const simulations = [];
  const renderWork = [];
  const activeSamples = [];
  let framedWithFlares = 0;
  let framedWithFire = 0;
  let framedWithWater = 0;
  let flareVisible = false;
  let peakVisibleEnemies = 0;
  let peakAttackEffects = 0;
  let peakFlareCount = 0;
  let peakFireTargets = 0;
  let snapshot;
  let lastFrame;
  let accumulator = 0;
  let sampleAt;
  run.forces.setTacticsDiagnostics?.(true);
  const snapshotCounters = () => ({
    build: JSON.parse(JSON.stringify(run.build.metrics)), spawned: run.forces.stats.spawned, killed: run.forces.stats.killed,
    pathSearches: run.forces.stats.pathSearches, pathSearchTimeMs: run.forces.navigationTimeMs ?? run.forces.navigation?.searchTimeMs ?? 0,
    wallHits: run.forces.stats.wallHits, breaches: run.forces.stats.firstBreachAt === undefined ? 0 : 1,
    tactics: run.forces.tacticsSnapshot?.()?.stats,
    ledger: { ...run.armory.ledger }, damageApplied, hitsApplied, hitsAttempted,
    refilled, gold: run.armory.gold,
  });

  await new Promise((done, fail) => {
    const frame = (stamp) => {
      try {
        const delta = lastFrame === undefined ? 0 : stamp - lastFrame;
        lastFrame = stamp;
        accumulator += Math.min(100, delta);
        if (!snapshot && run.time >= start + warmupMs) {
          sampleAt = stamp;
          snapshot = snapshotCounters();
        }
        if (snapshot && delta > 0) frames.push(delta);
        view.follow(run);
        while (accumulator >= R1.stepMs) {
          refill();
          if (stage && run.time >= nextFlareAt) {
            const index = flareTurn++ % flareTowers.length;
            const reason = run.build.launchFlare(flareTowers[index].id, flareTargets[index]);
            require(!reason, `Unexpected flare rejection: ${reason}`);
            nextFlareAt += 8_000;
            if (flareTurn % flareTowers.length === 0) nextFlareAt += 14_000;
          }
          const startStep = performance.now();
          run.step(0, 0, undefined, R1.stepMs);
          if (snapshot) simulations.push(performance.now() - startStep);
          accumulator -= R1.stepMs;
        }
        const startDraw = performance.now();
        view.follow(run);
        view.render(run);
        fieldUi.render(run, stage ? cell(34, 121) : cell(34, 120));
        if (snapshot) {
          renderWork.push(performance.now() - startDraw);
          const bodies = run.combatBodies();
          const flares = run.build.activeFlares;
          const visible = bodies.filter(({ point }) => run.isVisible(worldToCell(point.x, point.y))).length;
          const statuses = bodies.map(({ id }) => run.build.enemyStatus(id));
          const burning = statuses.filter(({ burning }) => burning).length;
          activeSamples.push(bodies.length);
          if (flares.length) framedWithFlares += 1;
          if (burning) framedWithFire += 1;
          if (statuses.some(({ slowed }) => slowed)) framedWithWater += 1;
          if (stage) flareVisible ||= run.isVisible(flareTargets[0]);
          peakVisibleEnemies = Math.max(peakVisibleEnemies, visible);
          peakAttackEffects = Math.max(peakAttackEffects, run.build.attackEffects.length);
          peakFlareCount = Math.max(peakFlareCount, flares.length);
          peakFireTargets = Math.max(peakFireTargets, burning);
        }
        require(run.phase === "playing", `Fixture terminated in ${run.phase} phase`);
        if (sampleAt !== undefined && stamp - sampleAt >= durationMs) done();
        else requestAnimationFrame(frame);
      } catch (error) {
        fail(error);
      }
    };
    requestAnimationFrame(frame);
  });

  const end = snapshotCounters();
  const delta = (key) => end[key] - snapshot[key];
  const percent = (values, percentile) => {
    const sorted = [...values].sort((a, b) => a - b);
    return sorted[Math.max(0, Math.ceil(sorted.length * percentile) - 1)];
  };
  const quantiles = (values) => Object.fromEntries([["p50", .5], ["p95", .95], ["p99", .99], ["max", 1]]
    .map(([label, q]) => [label, Number(percent(values, q).toFixed(3))]));
  const forms = Object.fromEntries(Object.entries(end.build.forms).map(([form, counters]) =>
    [form, Object.fromEntries(Object.keys(counters).map((key) => [key, counters[key] - snapshot.build.forms[form][key]]))]));
  const ledger = Object.fromEntries(Object.keys(end.ledger).map((key) => [key, end.ledger[key] - snapshot.ledger[key]]));
  const expectedHits = Object.values(forms).reduce((sum, { hits }) => sum + hits, 0) + end.build.fireTicks - snapshot.build.fireTicks;
  const loss = ledger.mining + ledger.kills + ledger.refunds + ledger.production + ledger.supplies + ledger.extraction - ledger.spending;
  require(Math.abs(loss - delta("gold")) < 1e-7, "Income ledger did not reconcile");
  require(delta("hitsApplied") === expectedHits && delta("hitsAttempted") === expectedHits,
    `Tower and fire counters disagree with actual HP loss: ${expectedHits} expected, ${delta("hitsApplied")} applied`);
  require(frames.length >= durationMs / 100, "Sampling produced too few actual frames");
  require(expectedHits > 0, "Sample did not include real combat");
  if (stage) {
    require(Math.max(...activeSamples) === pressure.globalLimit, "No cap frame in formed sample");
    require(peakVisibleEnemies > 0 && flareVisible && framedWithFlares > 0, "Flares yielded no live remote vision");
    require(forms["form.shotgun"].multiHitAttacks > 0 || forms["form.sniper"].multiHitAttacks > 0, "No actual multiplet hits");
    require(end.build.fireTicks > snapshot.build.fireTicks && framedWithWater > 0, "Fire and slow were not exercised");
  }
  return {
    mode, seed, threat: run.threatId, generator: run.fullWorld.world.generatorVersion, activeLimit: pressure.globalLimit,
    viewport: [window.innerWidth, window.innerHeight], canvas: [view.canvas.width, view.canvas.height],
    wallDurationMs: Number((lastFrame - sampleAt).toFixed(3)), simulatedDurationMs: simulations.length * R1.stepMs,
    frameSamples: frames.length, stepSamples: simulations.length, frameMs: quantiles(frames),
    simulationStepMs: quantiles(simulations), renderAndFieldUiWorkMs: quantiles(renderWork),
    framesOver33Ms: frames.filter((gap) => gap > 33.4).length, framesOver50Ms: frames.filter((gap) => gap > 50).length,
    activeBodies: { min: Math.min(...activeSamples), max: Math.max(...activeSamples), p50: percent(activeSamples, .5),
      framesAtCap: activeSamples.filter((count) => count === pressure.globalLimit).length, peakVisible: peakVisibleEnemies },
    spawned: delta("spawned"), killed: delta("killed"), artificialRefills: delta("refilled"), pathSearches: delta("pathSearches"),
    pathSearchTimeMs: Number(delta("pathSearchTimeMs").toFixed(3)),
    wallHits: delta("wallHits"), totalWallHits: end.wallHits, breached: end.breaches > 0, tactics: end.tactics,
    appliedHits: delta("hitsApplied"), damageApplied: delta("damageApplied"), hitCounterMatches: true,
    forms, groups: run.build.groups.map(({ recipe }) => recipe), peakAttackEffects, peakFireTargets, peakFlareCount,
    fireTicks: end.build.fireTicks - snapshot.build.fireTicks, framedWithFire, framedWithWater, framedWithFlares, flareVisible,
    flaresLaunchedDuringWindow: end.build.launchedFlares - snapshot.build.launchedFlares,
    ledger, goldChange: delta("gold"), ledgerMatches: true,
  };
}

const defaultProject = fileURLToPath(new URL("../", import.meta.url));
const argumentsMap = new Map(process.argv.slice(2).map((argument) => argument.split(/=(.*)/s).slice(0, 2)));
const project = resolve(argumentsMap.get("--project") ?? defaultProject);
const durationMs = Number(argumentsMap.get("--duration-ms") ?? 12_000);
const channel = argumentsMap.get("--browser") ?? "msedge";
const scenario = argumentsMap.get("--scenario");
const horde = argumentsMap.get("--horde");
assert.ok(horde === undefined || (!scenario && ["50", "100", "160", "all"].includes(horde)),
  "Use --horde=50, --horde=100, --horde=160 or --horde=all without --scenario");
assert.ok(Number.isInteger(durationMs) && durationMs >= 5_000 && durationMs <= 60_000,
  "Use --duration-ms between 5000 and 60000");
assert.ok(!scenario || scenario === "normal" || scenario === "formed", "Use --scenario=normal or --scenario=formed");

const probe = await mkdtemp(join(tmpdir(), "estd-performance-"));
const html = join(probe, "index.html");
const entry = join(probe, "probe.mjs");
let server;
let browser;

try {
  await Promise.all([
    writeFile(html, `<!doctype html><meta charset="utf-8"><style>
      body{margin:0;display:grid;grid-template-columns:minmax(0,1fr) 300px;gap:12px;color:#e8efed;background:#151f23}
      canvas{width:100%;height:740px;display:block}aside{padding:8px}
    </style><canvas id="board"></canvas><aside><div id="r2-controls"></div></aside><script type="module" src="/probe.mjs"></script>`),
    writeFile(entry, `import { FullRun } from "@game/src/full-run.ts";
      import { FullFieldUi } from "@game/src/full-field-ui.ts";
      import { R1 } from "@game/src/r1-config.ts";
      import { R1View } from "@game/src/r1-view.ts";
      import { worldToCell } from "@game/src/player.ts";
      globalThis.measure = (mode, durationMs) => (typeof mode === "number"
        ? (${measureHorde.toString()}) : (${measure.toString()}))(mode, durationMs, {
        FullRun, FullFieldUi, R1, R1View, worldToCell,
      });
    `),
  ]);
  const pack = await bundle({
    root: probe, configFile: false, logLevel: "silent",
    resolve: { alias: { "@game": project.replaceAll("\\", "/") } },
    build: { write: false, minify: true },
  });
  const files = new Map(pack.output.map((file) => [`/${file.fileName}`, file.type === "chunk" ? file.code : file.source]));
  server = createServer((request, response) => {
    const url = new URL(request.url, "http://127.0.0.1");
    const path = url.pathname === "/" ? "/index.html" : url.pathname;
    const contents = files.get(path);
    if (contents === undefined) {
      response.writeHead(404).end();
      return;
    }
    response.writeHead(200, { "Content-Type": path.endsWith(".html") ? "text/html; charset=utf-8" : "text/javascript; charset=utf-8" });
    response.end(contents);
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  const url = `http://127.0.0.1:${server.address().port}`;
  browser = await chromium.launch({ channel, headless: true, args: ["--disable-background-timer-throttling",
    "--disable-backgrounding-occluded-windows", "--disable-renderer-backgrounding"] });
  const measurements = [];
  const modes = horde === "all" ? [50, 100, 160] : horde ? [Number(horde)] : scenario ? [scenario] : ["normal", "formed"];
  for (const mode of modes) {
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, deviceScaleFactor: 1 });
    await page.goto(url);
    await page.waitForFunction(() => typeof globalThis.measure === "function");
    const measurement = await page.evaluate(({ mode, durationMs }) => globalThis.measure(mode, durationMs), { mode, durationMs });
    measurements.push(measurement);
    if (typeof mode === "number") console.error(JSON.stringify({ mode, frameMs: measurement.frameMs, stats: measurement.stats }));
    await page.close();
  }
  const report = JSON.stringify({
    browser: channel, version: browser.version(), actualBrowserFrames: true, audioEnabled: false,
    renderer: "production-bundled R1View and FullFieldUi benchmark", fixtures: true, durationMs, measurements,
  }, null, 2);
  if (argumentsMap.has("--output")) await writeFile(resolve(argumentsMap.get("--output")), report + "\n");
  console.log(report);
} finally {
  await browser?.close();
  if (server) await new Promise((done) => server.close(done));
  await Promise.allSettled([unlink(html), unlink(entry)]);
  await rmdir(probe).catch(() => {});
}
