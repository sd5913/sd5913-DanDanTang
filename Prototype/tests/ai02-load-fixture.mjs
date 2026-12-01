// Controlled rendering load. Populate live actors through normal placement/capacity
// checks. The fixture overrides source scheduling, not physical movement or damage.
export async function measureHorde(target, durationMs, { FullRun, FullFieldUi, R1, R1View, worldToCell }) {
  const cell = (col, row) => ({ col, row });
  const seed = 12;
  const history = { blueprintIds: [], elementFragments: [], cardPoolEligibilityIds: [], unlockedContentIds: [] };
  const view = new R1View(document.getElementById("board"));
  const fieldUi = new FullFieldUi(() => {});
  const run = new FullRun(seed, "run.ai02.load." + target, history, false, "threat.base",
    (death) => view.recordDeath(death));
  const map = run.field.map;
  const force = run.forces;
  const require = (condition, message) => {
    if (!condition) throw new Error(message);
  };
  const allocations = {
    50: { camp: 50, patrol: 0, event: 0 },
    100: { camp: 70, patrol: 20, event: 10 },
    160: { camp: 100, patrol: 36, event: 24 },
  }[target];

  // Fortress layout is identical for every load. Construction and player health
  // are protected so the measurement cannot end before the transition.
  function carve(col, row) {
    const at = cell(col, row);
    const tile = map.getCell(at);
    if (tile?.terrain === "dirt") map.applyProjectileDamage(at, tile.hp, "any-tier");
  }
  for (let row = 117; row <= 126; row += 1) {
    for (let col = 25; col <= 44; col += 1) carve(col, row);
  }
  for (const [col, row] of [[31, 121], [31, 123], [30, 122]]) {
    require(map.placeBuilding("wall", cell(col, row), 2_000), "Fixture pocket perimeter was invalid");
  }
  const gate = cell(32, 122);
  const base = map.placeBuilding("technology", cell(28, 122), 2_000);
  const shotgun = map.placeBuilding("tower", cell(32, 121), 2_000);
  require(base && shotgun, "Fixture positions were blocked");
  require(run.build.issue([{ cardId: "form.shotgun", count: 1, sourceId: "perf.horde.shotgun" }], base) === 1,
    "Could not obtain fixture shotgun");
  const card = run.build.cards.at(-1);
  require(run.build.beginDrag(card.id) && !run.build.dropCard(shotgun.cell), "Could not equip fixture shotgun");
  run.health = 1_000_000;
  run.time = target === 160 ? 119_000 : 0;

  // Replace the native encounter placement only in this controlled arena.
  // Normal spawn, capacity and movement rules continue to govern every fixture body.
  for (const guard of force.patrols) guard.initialSpawns = guard.group.count;
  for (const body of [...force.enemies]) force.hitEnemy(body.id, body.hp, run.time);
  force.nextProductionAt = Infinity;
  for (let count = 0; count < 50; count += 1) {
    require(force.spawn(run.time, run.player.position, false), "Fixture could not reserve " + count);
  }
  require(force.camp.rally === 50, "Fixture did not reach the real rally gate");
  const sites = {
    camp: [[37, 118], [35, 125], [43, 119], [42, 124], [35, 116]],
    patrol: [[29, 118], [27, 123], [29, 125], [34, 114], [28, 113], [24, 121], [25, 126], [39, 113]],
    event: [[41, 117], [44, 121], [44, 125], [38, 125], [40, 126], [42, 118]],
  };
  const refills = { camp: 0, patrol: 0, event: 0 };
  const activeCount = (source) => force.enemies.reduce((n, body) => n + Number(body.source === source), 0);
  function fill(maintenance) {
    for (const [source, quota] of Object.entries(allocations)) {
      let live = activeCount(source);
      const entries = sites[source];
      for (let tries = 0; live < quota && tries < entries.length * 16; tries += 1) {
        const entry = cell(...entries[tries % entries.length]);
        const route = { id: "perf.horde." + source + "." + tries % entries.length, entry, route: [entry], tier: 1 };
        if (force.spawn(run.time, run.player.position, true, source, route,
          (at) => !(at.row === 122 && at.col >= 31 && at.col <= 33))) {
          live += 1;
          if (maintenance) refills[source] += 1;
        }
      }
    }
  }
  fill(false);
  require(run.combatBodies().length === target, "Could not populate target " + target + ": "
    + JSON.stringify(force.capacitySnapshot()));
  const start = run.time;
  const statsAtWall = () => force.stats.firstBreachAt !== undefined;
  const measureCounter = () => ({
    ...force.stats, pathTimeMs: force.navigationTimeMs,
    decisions: force.tacticsSnapshot().stats.decisions,
  });
  const initial = measureCounter();
  const frames = [];
  const simulations = [];
  const draws = [];
  const live = [];
  const simulated = [];
  const waits = {};
  let last;
  let first;
  let accumulator = 0;
  let nextFill = start + 300;
  let nextProbe = start;
  let placedPocket = false;
  let peakRendered = 0;
  let peakSingleWall = 0;
  let moved = 0;
  const initialPositions = new Map(force.enemies.map(body => [body.id, { ...body.point }]));
  let longest = { intervalMs: 0 };
  await new Promise((done, fail) => {
    function frame(stamp) {
      try {
        if (first === undefined) first = stamp;
        const interval = last === undefined ? 0 : stamp - last;
        last = stamp;
        if (interval) frames.push(interval);
        accumulator += Math.min(100, interval);
        while (accumulator >= R1.stepMs) {
          if (run.time >= nextFill) {
            fill(true);
            nextFill += 300;
          }
          if (!placedPocket && run.time >= start + 300 && !force.enemies.some(({point}) => {
            const at = worldToCell(point.x, point.y);
            return at.col === gate.col && at.row === gate.row;
          })) {
            require(map.placeBuilding("wall", gate, 32), "Fixture pocket gate was invalid");
            placedPocket = true;
          }
          const stepAt = performance.now();
          const cycle = (run.time - start) % 4_000;
          const moving = placedPocket && statsAtWall();
          run.step(0, moving ? cycle < 1_500 ? -1 : cycle < 3_000 ? 1 : 0 : 0, undefined, R1.stepMs);
          simulations.push(performance.now() - stepAt);
          accumulator -= R1.stepMs;
        }
        const drawAt = performance.now();
        view.follow(run);
        view.render(run);
        fieldUi.render(run, cell(32, 121));
        draws.push(performance.now() - drawAt);
        if (run.time >= nextProbe) {
          const capacity = force.capacitySnapshot();
          live.push(capacity.live);
          simulated.push(capacity.simulated);
          const bodies = run.combatBodies();
          const visible = bodies.reduce((n, {point}) => n + Number(run.isVisible(worldToCell(point.x, point.y))
            && point.x >= view.cameraX && point.x <= view.cameraX + view.width / view.scale
            && point.y >= view.cameraY && point.y <= view.cameraY + view.height / view.scale), 0);
          peakRendered = Math.max(peakRendered, visible);
          const singleWall = new Map();
          for (const body of force.enemies) {
            if (body.wall && body.stance === "wall") {
              singleWall.set(body.wall.id, (singleWall.get(body.wall.id) ?? 0) + 1);
            }
            if (body.waitReason) waits[body.waitReason] = (waits[body.waitReason] ?? 0) + 1;
          }
          peakSingleWall = Math.max(peakSingleWall, ...singleWall.values());
          nextProbe = run.time + 100;
        }
        if (interval > longest.intervalMs) longest = { intervalMs: interval, at: run.time,
          lastStepMs: simulations.at(-1), drawMs: draws.at(-1) };
        require(run.phase === "playing", "Fixture terminated in " + run.phase);
        if (stamp - first >= durationMs) done();
        else requestAnimationFrame(frame);
      } catch (error) { fail(error); }
    }
    requestAnimationFrame(frame);
  });

  const raided = force.raidSnapshot()[0];
  for (const body of force.enemies) {
    const original = initialPositions.get(body.id);
    if (original && Math.hypot(original.x - body.point.x, original.y - body.point.y) >= 24) moved += 1;
  }
  const multiHits = run.build.metrics.forms["form.shotgun"].multiHitAttacks;
  const ending = measureCounter();
  const stats = Object.fromEntries(["wallHits", "wallDamage", "groundTowerHits", "pathSearches", "pathTimeMs",
    "spawned", "killed", "decisions"].map((key) => [key, (ending[key] ?? 0) - (initial[key] ?? 0)]));
  const quantiles = (series) => {
    const sorted = [...series].sort((a, b) => a - b);
    return Object.fromEntries([["min", 0], ["p50", 0.5], ["p95", 0.95], ["p99", 0.99], ["max", 1]]
      .map(([name, q]) => [name, Number(sorted[Math.max(0, Math.ceil(q * sorted.length) - 1)].toFixed(3))]));
  };
  require(live.includes(target) && frames.length >= durationMs / 100, "Load or sample count was insufficient");
  require(raided?.memberIds.length === 50, "Real 50-member task was not formed");
  require(stats.wallHits > 0 && raided.exitedIds.length > 0 && (target === 50 || multiHits > 0),
    "Missing combat evidence: " + JSON.stringify({ wallHits: stats.wallHits, multiHits,
      exited: raided.exitedIds.length, peakRendered, waits, placedPocket, stats }));
  if (target === 160) require(run.time >= 120_000, "Highest-load sample did not cover the 120 s strength transition");
  return {
    target, seed, allocations, start, end: run.time, wallDurationMs: last - first, frameSamples: frames.length,
    frameMs: quantiles(frames), simStepMs: quantiles(simulations), renderAndFieldUiMs: quantiles(draws), longest,
    framesOver33Ms: frames.filter((frame) => frame > 33.4).length,
    framesOver50Ms: frames.filter((frame) => frame > 50).length,
    live: quantiles(live), simulated: quantiles(simulated), peakRendered, waits, stats, peakSingleWall,
    peakWallAttackers: force.stats.peakWallAttackers, multiHits, moved, refills, raided,
  };
}
