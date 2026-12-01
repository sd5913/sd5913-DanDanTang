import type { BiomeId } from "./expedition-biomes.ts";
import { FULL_ENCOUNTERS, generateFullEncounters } from "./full-encounters.ts";
import { EXPEDITION_GENERATOR_ID, EXPEDITION_RANDOM, generateExpeditionWorld, nextExpeditionRandomState } from "./generated-map.ts";
import { BLUEPRINT_IDS, R2 } from "./r2-config.ts";
import type { BlueprintId } from "./r2-config.ts";
import type { R1EnemyPressure, R1PatrolGroup } from "./r1-enemies.ts";
import { TerrainMap } from "./terrain.ts";
import type { GridPosition } from "./terrain.ts";

const columns = 64;
const rows = 128;
const spawn = { col: 31, row: 122 } as const;
const camp = { col: 39, row: 122 } as const;
const entry = { col: 38, row: 122 } as const;
const extraction = { col: 31, row: 5 } as const;
const spawnClearing = { left: 25, right: 41, top: 116, bottom: 126 } as const;
const legacyLayout = { generatorVersion: 4, recipe: { id: "estd.full.strata", version: 1 } } as const;
const tierFour = { id: "terrain.soil.iv", hp: 120, reward: 6 } as const;
const strataHp = [R2.tiers[1].hp, R2.tiers[2].hp, R2.tiers[3].hp, tierFour.hp] as const;
const elementIds = ["element.gold", "element.wood", "element.water", "element.fire", "element.earth"] as const;
const randomSalts = { terrain: 0x4655_4c54, events: 0x4655_4c45, patrols: 0x4655_4c50 } as const;

export const FULL_WORLD = {
  columns, rows, spawn, camp, entry, extraction, tierFour, strataHp,
  generatorVersion: 5, recipe: { id: "estd.full.strata", version: 2 },
  biomesVersion: 1, randomSalts: { ...randomSalts, encounters: FULL_ENCOUNTERS.randomSalt },
} as const;

export type FullThreatId = "threat.base" | "threat.high";
export type FullWorldElementId = typeof elementIds[number];
type RouteSide = "west" | "east";

export const FULL_THREATS = {
  "threat.base": {
    campHp: 72, productionMs: 1_320, earlyGuardSize: 4, globalLimit: 64,
    limits: { camp: 32, patrol: 20, event: 6, "boss-reinforcement": 6 },
    stages: [
      { atMs: 0, hpBonus: 0, wallDamageBonus: 0, playerDamageBonus: 0 },
      { atMs: 120_000, hpBonus: 2, wallDamageBonus: 0, playerDamageBonus: 0, heavyEvery: 5 },
      { atMs: 360_000, hpBonus: 4, wallDamageBonus: 1, playerDamageBonus: 0, heavyEvery: 4, eliteEvery: 16 },
      { atMs: 720_000, hpBonus: 7, wallDamageBonus: 1, playerDamageBonus: 1, heavyEvery: 3, eliteEvery: 12 },
    ],
    eventBonus: 0, collapseRowsPerSecond: 4.25,
  },
  "threat.high": {
    campHp: 104, productionMs: 1_080, earlyGuardSize: 6, globalLimit: 64,
    limits: { camp: 38, patrol: 20, event: 8, "boss-reinforcement": 8 },
    stages: [
      { atMs: 0, hpBonus: 2, wallDamageBonus: 1, playerDamageBonus: 0, heavyEvery: 5 },
      { atMs: 90_000, hpBonus: 4, wallDamageBonus: 1, playerDamageBonus: 0, heavyEvery: 4, eliteEvery: 18 },
      { atMs: 300_000, hpBonus: 7, wallDamageBonus: 2, playerDamageBonus: 1, heavyEvery: 3, eliteEvery: 12 },
      { atMs: 660_000, hpBonus: 10, wallDamageBonus: 2, playerDamageBonus: 1, heavyEvery: 2, eliteEvery: 8 },
    ],
    eventBonus: 12, collapseRowsPerSecond: 4.55,
  },
} as const satisfies Record<FullThreatId, Omit<R1EnemyPressure, "patrols"> & {
  eventBonus: number; collapseRowsPerSecond: number;
}>;

interface Site {
  readonly id: string;
  readonly cell: GridPosition;
}

export type FullPickupSite = Site & (
  | { readonly kind: "blueprint"; readonly blueprintId: BlueprintId; readonly bonus: number }
  | { readonly kind: "fragment"; readonly element: FullWorldElementId; readonly count: number; readonly bonus: number }
);

interface Rect {
  readonly left: number;
  readonly right: number;
  readonly top: number;
  readonly bottom: number;
}

export type FullBossSite = Site & {
  readonly id: "event.warden";
  readonly kind: "boss";
  readonly lair: GridPosition;
  readonly arena: Rect;
  readonly reinforcements: readonly GridPosition[];
};

export type FullEventSite = FullBossSite
  | (Site & { readonly id: "event.weapon_cache"; readonly kind: "weapon-cache" })
  | (Site & { readonly id: "event.element_cache"; readonly kind: "element-cache"; readonly element: FullWorldElementId });

const seams = [15, 26, 37, 46, 50, 57, 65, 75, 82, 86, 93, 100, 106, 112];

function markerAt(row: number): "+" | "2" | "3" {
  return row >= 85 ? "+" : row >= 49 ? "2" : "3";
}

function choices(seed: number, salt: number): (limit: number) => number {
  let state = nextExpeditionRandomState((seed ^ salt) >>> 0);
  return (limit) => {
    state = nextExpeditionRandomState(state);
    return Math.floor(state / 0x1_0000_0000 * limit);
  };
}

function fill(grid: string[][], rect: Rect, marker: string): void {
  for (let row = rect.top; row <= rect.bottom; row += 1) {
    for (let col = rect.left; col <= rect.right; col += 1) grid[row][col] = marker;
  }
}

function rectangle(cell: GridPosition, dx: number, dy: number): Rect {
  return { left: cell.col - dx, right: cell.col + dx, top: cell.row - dy, bottom: cell.row + dy };
}

function join(anchors: readonly GridPosition[]): GridPosition[] {
  const cells = [anchors[0]];
  for (const target of anchors.slice(1)) {
    let { col, row } = cells[cells.length - 1];
    while (col !== target.col) {
      col += Math.sign(target.col - col);
      cells.push({ col, row });
    }
    while (row !== target.row) {
      row += Math.sign(target.row - row);
      cells.push({ col, row });
    }
  }
  return cells;
}

function atRow(route: readonly GridPosition[], row: number): GridPosition {
  const cell = route.find((point) => point.row === row);
  if (!cell) throw new RangeError("Route does not cross the target row");
  return cell;
}

function carve(grid: string[][], cells: readonly GridPosition[], width = 0): void {
  for (const cell of cells) fill(grid, rectangle(cell, width, 0), ".");
}

function paintBiome(grid: string[][], biomes: BiomeId[][], center: GridPosition,
  rx: number, ry: number, biome: BiomeId): void {
  const { left, right, top, bottom } = rectangle(center, rx, ry);
  for (let row = top; row <= bottom; row += 1) {
    for (let col = left; col <= right; col += 1) {
      const normalized = ((col - center.col) / rx) ** 2 + ((row - center.row) / ry) ** 2;
      if (normalized > 1) continue;
      biomes[row][col] = biome;
      if (biome === "lake" && normalized < 0.65) grid[row][col] = "~";
      if (biome === "highland" && normalized < 0.7 && (col + row * 2) % 5 < 2) grid[row][col] = "#";
      if (biome === "plain" && grid[row][col] === "#") grid[row][col] = markerAt(row);
    }
  }
}

function makeRoutes(choose: (limit: number) => number): Readonly<Record<RouteSide, readonly GridPosition[]>> {
  const west = 24 + choose(3) - 1;
  const east = 39 + choose(3) - 1;
  const north = { col: 31, row: 10 };
  return {
    west: join([spawn, { col: 31, row: 118 }, { col: west, row: 118 }, { col: west, row: 109 },
      { col: west - 2, row: 109 }, { col: west - 2, row: 97 }, { col: west, row: 97 },
      { col: west, row: 77 }, { col: west - 2, row: 77 }, { col: west - 2, row: 60 },
      { col: west + 1, row: 60 }, { col: west + 1, row: 42 }, { col: west - 1, row: 42 },
      { col: west - 1, row: 19 }, { col: west + 1, row: 19 }, { col: west + 1, row: 10 }, north, extraction]),
    east: join([spawn, { col: 31, row: 118 }, { col: east, row: 118 }, { col: east, row: 108 },
      { col: east + 2, row: 108 }, { col: east + 2, row: 97 }, { col: east - 1, row: 97 },
      { col: east - 1, row: 80 }, { col: east + 1, row: 80 }, { col: east + 1, row: 64 },
      { col: east - 2, row: 64 }, { col: east - 2, row: 51 }, { col: east + 1, row: 51 },
      { col: east + 1, row: 42 }, { col: east - 1, row: 42 }, { col: east - 1, row: 18 },
      { col: east, row: 18 }, { col: east, row: 10 }, north, extraction]),
  };
}

function stampSeams(grid: string[][]): void {
  // Pocket formations remain intact between seams, but no empty pocket bypasses a complete layer.
  for (const row of seams) {
    for (let col = 1; col < columns - 1; col += 1) {
      if (grid[row][col] === ".") grid[row][col] = markerAt(row);
    }
  }
}

function stampRedRegions(grid: string[][], choose: (limit: number) => number) {
  const left = 14 + choose(3);
  const right = 48 - choose(3);
  const margins: (Readonly<Record<RouteSide, number>> | undefined)[] = [];
  for (let row = 21; row <= 103; row += 1) {
    const reach = Math.min(4, Math.floor(Math.min(row - 21, 103 - row) / 3));
    margins[row] = { west: left + reach, east: right - reach };
    for (let col = 3; col <= left + reach; col += 1) {
      if (grid[row][col] !== "#") grid[row][col] = "4";
    }
    for (let col = right - reach; col <= columns - 2; col += 1) {
      if (grid[row][col] !== "#" && grid[row][col] !== "~") grid[row][col] = "4";
    }
  }
  return margins;
}

function carvePickup(grid: string[][], route: readonly GridPosition[], row: number, direction: number): GridPosition {
  const start = atRow(route, row);
  const cell = { col: start.col + direction * 4, row };
  fill(grid, rectangle(cell, 1, 0), ".");
  carve(grid, join([start, cell]));
  grid[row][start.col + direction * 2] = markerAt(row);
  return cell;
}

function carveCache(grid: string[][], route: readonly GridPosition[], cell: GridPosition): GridPosition {
  const start = atRow(route, cell.row);
  fill(grid, rectangle(cell, 3, 2), ".");
  carve(grid, join([start, cell]));
  const direction = Math.sign(start.col - cell.col);
  grid[cell.row][cell.col + direction * 4] = "4";
  return { col: cell.col - direction, row: cell.row };
}

function patrolInPocket(grid: string[][], entry: GridPosition): readonly GridPosition[] {
  const alternate = { col: entry.col + 1, row: entry.row };
  const far = { col: entry.col + 1, row: entry.row + 1 };
  const corner = { col: entry.col, row: entry.row + 1 };
  for (const { col, row } of [entry, alternate, far, corner]) grid[row][col] = ".";
  return [entry, alternate, far, corner];
}

interface CampStaging {
  readonly rallyCells: readonly GridPosition[];
  readonly exitCells: readonly GridPosition[];
}

function expandCampStaging(grid: string[][]): CampStaging {
  const rally = { left: 36, right: 44, top: 120, bottom: 126 };

  // Keep the camp rocks and main routes, with two connections to the original
  // clearing and enough open room on the east for soldiers and heavy units.
  fill(grid, { ...rally, left: spawnClearing.right + 1, top: rally.top + 1 }, ".");
  fill(grid, { ...rally, right: 40, bottom: rally.top }, "#");
  fill(grid, { ...rally, right: rally.left, top: camp.row + 2 }, "#");
  // A second internal lane leaves the exits connected while a soldier is at the birth position.
  grid[entry.row + 1][entry.col - 1] = ".";

  const rallyCells: GridPosition[] = [];
  for (let row = rally.top; row <= rally.bottom; row += 1) {
    for (let col = rally.left; col <= rally.right; col += 1) {
      if (grid[row][col] === ".") rallyCells.push({ col, row });
    }
  }
  return { rallyCells, exitCells: [{ col: rally.left - 1, row: entry.row }, { col: 41, row: rally.top - 1 }] };
}

function fingerprintOf(layout: readonly string[], biomes: readonly (readonly BiomeId[])[],
  pickups: readonly FullPickupSite[], events: readonly FullEventSite[], patrols: readonly R1PatrolGroup[],
  worldFeatures?: CampStaging & { readonly encounters: readonly R1PatrolGroup[] }): string {
  let hash = 2_166_136_261;
  const patrolLocations = patrols.map(({ id, entry, route, tier }) => ({ id, entry, route, tier }));
  const content = [JSON.stringify(pickups), JSON.stringify(events), JSON.stringify(patrolLocations)];
  if (worldFeatures) content.push(JSON.stringify(worldFeatures));
  for (const value of [...layout, ...biomes.map((row) => row.map((id) => id[0]).join("")), ...content]) {
    for (const marker of value) hash = Math.imul(hash ^ marker.charCodeAt(0), 16_777_619);
  }
  return (hash >>> 0).toString(16).padStart(8, "0");
}

export function createFullWorld(seed: number, threat: FullThreatId = "threat.base",
  { legacy = false }: { readonly legacy?: boolean } = {}) {
  const generated = generateExpeditionWorld(seed);
  const { effectiveSeed } = generated;
  const terrainChoice = choices(effectiveSeed, randomSalts.terrain);
  const eventChoice = choices(effectiveSeed, randomSalts.events);
  const patrolChoice = choices(effectiveSeed, randomSalts.patrols);
  const grid = Array.from({ length: rows }, (_, row) => Array.from({ length: columns }, (_, col): string => {
    if (row === 0 || row === rows - 1 || col === 0 || col === columns - 1) return "#";
    const inherited = generated.layout[row - 16]?.[col - 12];
    if (inherited === "." || inherited === "#") return inherited;
    return markerAt(row);
  }));
  const biomes: BiomeId[][] = grid.map((line) => line.map(() => "ordinary"));
  paintBiome(grid, biomes, { col: 31, row: 115 }, 18, 11, "plain");
  paintBiome(grid, biomes, { col: 23 + terrainChoice(3), row: 52 }, 8, 12, "highland");
  paintBiome(grid, biomes, { col: 49 + terrainChoice(2), row: 70 }, 7, 8, "lake");
  paintBiome(grid, biomes, { col: 36, row: 19 + terrainChoice(4) }, 12, 8, "plain");
  const redMargins = stampRedRegions(grid, terrainChoice);

  const routes = makeRoutes(terrainChoice);
  for (const route of Object.values(routes)) carve(grid, route, 1);
  for (const row of [97, 74, 42]) carve(grid, join([atRow(routes.west, row), atRow(routes.east, row)]));
  fill(grid, spawnClearing, ".");
  // Workable soil in the open spawn area makes the first base, wall and towers a choice from zero gold.
  for (const [col, row] of [[29, 121], [30, 121], [28, 122], [29, 123], [30, 123], [31, 123], [32, 123],
    [30, 124], [31, 124], [32, 124], [33, 124], [32, 121], [33, 121], [27, 120], [28, 120]]) {
    grid[row][col] = "+";
  }
  for (const row of [121, 123]) {
    for (const col of [36, 37, 39, 40]) grid[row][col] = "#";
  }
  grid[spawn.row][spawn.col] = "S";
  grid[camp.row][camp.col] = "#";
  const staging: CampStaging = legacy ? { rallyCells: [], exitCells: [] } : expandCampStaging(grid);
  fill(grid, { left: 22, right: 42, top: 2, bottom: 11 }, ".");
  grid[extraction.row][extraction.col] = "G";
  stampSeams(grid);

  const remaining: BlueprintId[] = [...BLUEPRINT_IDS];
  const pickups: FullPickupSite[] = [];
  const element = elementIds[eventChoice(elementIds.length)];
  for (const [index, row] of [102, 71, 23].entries()) {
    const side = eventChoice(2) === 0 ? "west" : "east";
    const cell = carvePickup(grid, routes[side], row, side === "west" ? -1 : 1);
    const [blueprintId] = remaining.splice(eventChoice(remaining.length), 1);
    pickups.push({ id: `pickup.smg.${index + 1}`, kind: "blueprint", cell, blueprintId,
      bonus: index === 1 ? R2.pickup.supplyGold : 0 });
  }
  for (const [index, row] of [95, 54].entries()) {
    const side = index === 0 ? "west" : "east";
    const cell = carvePickup(grid, routes[side], row, side === "west" ? -1 : 1);
    pickups.push({ id: `pickup.element.${index + 1}`, kind: "fragment", cell, element, count: 1, bonus: 0 });
  }

  const weaponCell = { col: 10 + eventChoice(2), row: 88 + eventChoice(2) };
  const elementCell = { col: 55 - eventChoice(2), row: 61 + eventChoice(2) };
  const bossLair = { col: 54 + eventChoice(2), row: 31 + eventChoice(2) };
  const bossArena = rectangle(bossLair, 6, 6);
  fill(grid, bossArena, ".");
  const bossApproach = atRow(routes.east, bossLair.row);
  const bossEntry = { col: bossArena.left, row: bossLair.row };
  carve(grid, join([bossApproach, bossEntry]));
  grid[bossLair.row][bossArena.left - 1] = "4";
  const bossSite: FullBossSite = {
    id: "event.warden", kind: "boss", cell: { col: bossLair.col - 4, row: bossLair.row + 2 },
    lair: bossLair, arena: bossArena, reinforcements: [
      { col: bossLair.col - 3, row: bossLair.row - 3 }, { col: bossLair.col + 3, row: bossLair.row + 3 },
    ],
  };
  const events: readonly FullEventSite[] = [
    { id: "event.weapon_cache", kind: "weapon-cache", cell: weaponCell },
    { id: "event.element_cache", kind: "element-cache", cell: elementCell, element },
    bossSite,
  ];
  const weaponGuard = carveCache(grid, routes.west, weaponCell);
  const elementGuard = carveCache(grid, routes.east, elementCell);
  const guardsPerSite = threat === "threat.high" ? 4 : 3;
  const patrols: R1PatrolGroup[] = [
    { id: "event.weapon_cache", source: "event", entry: weaponGuard, route: patrolInPocket(grid, weaponGuard),
      tier: 4, count: guardsPerSite },
    { id: "event.element_cache", source: "event", entry: elementGuard, route: patrolInPocket(grid, elementGuard),
      tier: 4, count: guardsPerSite },
  ];
  for (const [index, fixedRow] of [103, 68, 21].entries()) {
    const tier = ([1, 2, 3] as const)[index];
    for (const side of ["west", "east"] as const) {
      const row = fixedRow + patrolChoice(2);
      const onRoute = atRow(routes[side], row);
      const position = { col: onRoute.col + (side === "west" ? -2 : 1), row };
      // Preserve the openings in the original main routes across profiles.
      const route = patrolInPocket(grid, position);
      if (legacy) patrols.push({ id: `patrol.${tier}.${side}`, source: "patrol", entry: position,
        route, tier, count: tier === 1 ? 2 : 3, refillMs: 180_000 });
    }
  }
  const layout = grid.map((line) => line.join(""));
  const { generatorVersion, recipe } = legacy ? legacyLayout : FULL_WORLD;
  const world = { ...generated, layout, generatorVersion };
  const map = new TerrainMap(layout, {
    biomes, autoMerge: false, towerPlacement: "dual", r2Base: true, strataHp,
    reservedBuildingCells: [extraction, ...pickups.map(({ cell }) => cell), ...events.map(({ cell }) => cell),
      bossLair, ...bossSite.reinforcements],
  });
  const encounters = legacy ? [] : generateFullEncounters(effectiveSeed, generatorVersion, {
    map, routes, redMargins, spawnClearing, extraction, pickups: pickups.map(({ cell }) => cell),
    eventAreas: [rectangle(weaponCell, 3, 2), rectangle(elementCell, 3, 2), bossArena],
  });
  const features = { ...staging, encounters };
  const fingerprint = fingerprintOf(layout, biomes, pickups, events, patrols, legacy ? undefined : features);
  const metadata = {
    schemaVersion: 1, seed: { requested: world.requestedSeed, effective: effectiveSeed, usedFallback: world.usedFallback },
    generator: { id: EXPEDITION_GENERATOR_ID, version: world.generatorVersion },
    recipe, random: EXPEDITION_RANDOM, randomSalts: legacy ? randomSalts : FULL_WORLD.randomSalts,
    ...(legacy ? {} : { encounters: { id: FULL_ENCOUNTERS.id, version: FULL_ENCOUNTERS.version } }),
    biomesVersion: FULL_WORLD.biomesVersion, columns, rows, fingerprint,
  } as const;
  const pressure: R1EnemyPressure = { ...FULL_THREATS[threat], patrols };
  return { world, map, metadata, fingerprint, camp, entry, extraction, pickups, events, patrols, threat, pressure, routes,
    ...features };
}

export type FullWorld = ReturnType<typeof createFullWorld>;
