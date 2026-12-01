import { EXPEDITION_GENERATOR_ID, EXPEDITION_RANDOM, generateExpeditionWorld, GENERATED_SPAWN } from "./generated-map.ts";
import { TerrainMap } from "./terrain.ts";

const R1_LAYOUT_RECIPE = { id: "estd.r1.southern-opening", version: 1 } as const;

export const R1_CAMP = { col: 29, row: 92 } as const;
export const R1_ENTRY = { col: 28, row: 92 } as const;

export function applySouthernOpening(rows: readonly string[]): string[] {
  const layout = rows.map((row) => [...row.replaceAll("G", ".")]);
  const { col, row } = GENERATED_SPAWN;

  // The seeded world surrounds a repeatable southern opening and a wall frontage.
  for (let x = col + 1; x < R1_CAMP.col; x += 1) layout[row][x] = ".";
  for (let x = 21; x <= 28; x += 1) {
    layout[91][x] = "#";
    layout[93][x] = "#";
  }
  for (const x of [21, 23, 27]) {
    layout[91][x] = "+";
    layout[93][x] = "+";
  }
  for (const [x, y] of [[18, 92], [19, 91], [19, 93], [20, 91], [20, 93], [17, 92], [18, 91], [18, 93]]) {
    layout[y][x] = "+";
  }
  layout[R1_CAMP.row][R1_CAMP.col] = "#";
  // The east muster yard has a route to the north through excavatable ground.
  layout[90][27] = ".";
  layout[90][28] = ".";
  layout[89][27] = "+";
  layout[89][28] = "+";

  return layout.map((line) => line.join(""));
}

export function createR1World(seed: number) {
  const world = generateExpeditionWorld(seed);
  const rows = applySouthernOpening(world.layout);
  const map = new TerrainMap(rows, { towerPlacement: "dual", autoMerge: false });
  let fingerprint = 2166136261;
  for (const line of rows) for (const tile of line) fingerprint = Math.imul(fingerprint ^ tile.charCodeAt(0), 16777619);
  const fingerprintHex = (fingerprint >>> 0).toString(16).padStart(8, "0");
  const metadata = {
    schemaVersion: 1,
    seed: { requested: world.requestedSeed, effective: world.effectiveSeed, usedFallback: world.usedFallback },
    generator: { id: EXPEDITION_GENERATOR_ID, version: world.generatorVersion },
    recipe: R1_LAYOUT_RECIPE,
    random: EXPEDITION_RANDOM,
    columns: map.columns,
    rows: map.rows,
    fingerprint: fingerprintHex,
  } as const;
  return { world, map, fingerprint: fingerprintHex, metadata };
}
