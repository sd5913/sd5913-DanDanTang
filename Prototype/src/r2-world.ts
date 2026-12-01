import { BIOME_GENERATOR_VERSION, generateExpeditionBiomes } from "./expedition-biomes.ts";
import { EXPEDITION_GENERATOR_ID, EXPEDITION_RANDOM, generateExpeditionWorld, nextExpeditionRandomState } from "./generated-map.ts";
import { applySouthernOpening } from "./r1-world.ts";
import { BLUEPRINT_IDS, R2 } from "./r2-config.ts";
import type { BlueprintId, Tier } from "./r2-config.ts";
import { TerrainMap } from "./terrain.ts";
import type { GridPosition } from "./terrain.ts";

const CURRENT_RECIPE = 2;
const EXPLORATION_SALT = 0x5232_4558;
const MAIN_COL = 19;
const EXTRACTION = { col: MAIN_COL, row: 4 } as const;
const SOUTHERN_CONNECTOR = 90;

interface Region {
  readonly north: number;
  readonly south: number;
  readonly marker: "+" | "2" | "3";
  readonly bridgeRows: readonly number[];
  readonly branchRow: number;
}

const REGIONS = {
  1: { north: 66, south: SOUTHERN_CONNECTOR, marker: "+", bridgeRows: [82, 75, 70], branchRow: 79 },
  2: { north: 34, south: 65, marker: "2", bridgeRows: [65, 64, 63, 47, 40], branchRow: 53 },
  3: { north: 8, south: 33, marker: "3", bridgeRows: [33, 32, 31, 17, 10], branchRow: 22 },
} as const satisfies Record<Tier, Region>;

export interface R2PickupSite {
  readonly id: string;
  readonly blueprintId: BlueprintId;
  readonly cell: GridPosition;
  readonly bonus: number;
}

function chooseExploration(seed: number): (limit: number) => number {
  let state = (seed ^ EXPLORATION_SALT) >>> 0;
  return (limit) => {
    state = nextExpeditionRandomState(state);
    return Math.floor(state / 0x1_0000_0000 * limit);
  };
}

function stampRegion(grid: string[][], region: Region): void {
  const { north, south, marker, bridgeRows } = region;
  for (let row = north; row <= south; row += 1) {
    const band = grid[row];
    const barrier = marker !== "+" && row >= south - 2;
    for (let col = 1; col < band.length - 1; col += 1) {
      if (band[col] === "+" || (barrier && band[col] === ".")) band[col] = marker;
    }
    // Preserve the seeded formations off the spine, but assure a usable path to every band.
    for (let col = MAIN_COL - 1; col <= MAIN_COL + 1; col += 1) {
      band[col] = bridgeRows.includes(row) ? marker : ".";
    }
  }
}

function stampBranch(grid: string[][], region: Region, choose: (limit: number) => number): GridPosition {
  const direction = choose(2) ? 1 : -1;
  const distance = 4 + choose(3);
  const row = region.branchRow + choose(3) - 1;
  const col = MAIN_COL + distance * direction;
  for (let dy = -1; dy <= 1; dy += 1) {
    for (let dx = -1; dx <= 1; dx += 1) grid[row + dy][col + dx] = ".";
  }
  for (let step = 2; step < distance - 1; step += 1) {
    grid[row][MAIN_COL + step * direction] = step === 2 ? region.marker : ".";
  }
  return { col, row };
}

function layoutFingerprint(layout: readonly string[]): string {
  let hash = 2_166_136_261;
  for (const row of layout) {
    for (const marker of row) hash = Math.imul(hash ^ marker.charCodeAt(0), 16_777_619);
  }
  return (hash >>> 0).toString(16).padStart(8, "0");
}

export function createR2World(seed: number, recipeVersion: 1 | 2 = CURRENT_RECIPE) {
  const base = generateExpeditionWorld(seed);
  const { layout: biomeLayout, biomes } = generateExpeditionBiomes(base.layout, base.effectiveSeed);
  const grid = applySouthernOpening(biomeLayout).map((row) => [...row]);
  const choose = chooseExploration(base.effectiveSeed);
  const remainingIds: BlueprintId[] = [...BLUEPRINT_IDS];
  const pickups: R2PickupSite[] = [];
  for (const tier of [1, 2, 3] as const) {
    const region = REGIONS[tier];
    stampRegion(grid, region);
    const [blueprintId] = remainingIds.splice(choose(remainingIds.length), 1);
    pickups.push({ id: `pickup.smg.${tier}`, blueprintId, cell: stampBranch(grid, region, choose),
      bonus: tier === 2 ? R2.pickup.supplyGold : 0 });
  }
  for (let row = EXTRACTION.row; row <= 7; row += 1) {
    for (let col = MAIN_COL - 3; col <= MAIN_COL + 3; col += 1) grid[row][col] = ".";
  }
  // The historical opening is untouched, including the first five ore faces and siege lane.
  grid[SOUTHERN_CONNECTOR + 1][MAIN_COL] = "+";
  if (recipeVersion === 2) {
    // Leave a narrow pocket inside each three-row seam. Both faces still require excavation.
    for (const region of [REGIONS[2], REGIONS[3]]) grid[region.south - 1][MAIN_COL] = ".";
  }
  const layout = grid.map((row) => row.join(""));
  const world = { ...base, layout, generatorVersion: recipeVersion === 1 ? 2 : 3 };
  const fingerprint = layoutFingerprint(layout);
  const map = new TerrainMap(layout, {
    biomes, autoMerge: false, towerPlacement: "dual", r2Base: true,
    strataHp: recipeVersion === 1 ? [5, 8, 12] : [R2.tiers[1].hp, R2.tiers[2].hp, R2.tiers[3].hp],
    reservedBuildingCells: [EXTRACTION, ...pickups.map(({ cell }) => cell)],
  });
  const metadata = {
    schemaVersion: 1,
    seed: { requested: world.requestedSeed, effective: world.effectiveSeed, usedFallback: world.usedFallback },
    generator: { id: EXPEDITION_GENERATOR_ID, version: world.generatorVersion },
    recipe: { id: "estd.r2.strata", version: recipeVersion },
    random: EXPEDITION_RANDOM,
    biomesVersion: BIOME_GENERATOR_VERSION,
    explorationSalt: EXPLORATION_SALT,
    columns: map.columns,
    rows: map.rows,
    fingerprint,
  } as const;
  return { world, map, metadata, fingerprint, extraction: EXTRACTION, pickups: Object.freeze(pickups) };
}

export type R2World = ReturnType<typeof createR2World>;
