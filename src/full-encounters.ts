import { nextExpeditionRandomState } from "./generated-map.ts";
import { TILE_SIZE } from "./player.ts";
import { R1 } from "./r1-config.ts";
import type { R1PatrolGroup } from "./r1-enemies.ts";
import { R2 } from "./r2-config.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";
import { hasTowerLineOfSight } from "./tower-attack.ts";

const sightTiles = R1.enemy.senseRange / TILE_SIZE;
export const FULL_ENCOUNTERS = {
  id: "estd.full.encounters", version: 1, randomSalt: 0x4655_4c57,
  minimum: 32, maximum: 36, minimumSpacing: 12,
  safetyRadius: Math.max(sightTiles, R2.research.values["research.player.vision"][0]) + 2,
  redFringe: 2,
  groupSize: { 1: [2, 3], 2: [3, 4], 3: [4, 6], 4: [5, 8] },
} as const;

type Side = "west" | "east";
type Tier = R1PatrolGroup["tier"];
type Rect = { readonly left: number; readonly right: number; readonly top: number; readonly bottom: number };
type SideRoutes = Readonly<Record<Side, readonly GridPosition[]>>;
type RedMargins = readonly (Readonly<Record<Side, number>> | undefined)[];

interface EncounterTerrain {
  readonly map: TerrainMap;
  readonly routes: SideRoutes;
  readonly redMargins: RedMargins;
  readonly spawnClearing: Rect;
  readonly extraction: GridPosition;
  readonly pickups: readonly GridPosition[];
  readonly eventAreas: readonly Rect[];
}

interface Clearing {
  readonly entry: GridPosition;
  readonly route: readonly GridPosition[];
}

interface Site {
  readonly id: string;
  readonly tier: Tier;
  readonly candidates: Clearing[];
}

const tiers = [1, 2, 3, 4] as const;
const sides = ["west", "east"] as const;

function distanceSquared(a: GridPosition, b: GridPosition): number {
  return (a.col - b.col) ** 2 + (a.row - b.row) ** 2;
}

function distanceToRectSquared(cell: GridPosition, rect: Rect): number {
  return Math.max(rect.left - cell.col, cell.col - rect.right, 0) ** 2
    + Math.max(rect.top - cell.row, cell.row - rect.bottom, 0) ** 2;
}

function randomValue(seed: number, generatorVersion: number, key: string): number {
  let state = seed ^ FULL_ENCOUNTERS.randomSalt;
  for (const character of `${generatorVersion}/${FULL_ENCOUNTERS.version}/${key}`) {
    state = Math.imul(state ^ character.charCodeAt(0), 16_777_619);
  }
  return nextExpeditionRandomState(state) / 0x1_0000_0000;
}

function inSightOfRoute(map: TerrainMap, entry: GridPosition, trail: readonly GridPosition[]): boolean {
  const enemy = { x: entry.col + 0.5, y: entry.row + 0.5 };
  return trail.some(cell => distanceSquared(entry, cell) <= sightTiles ** 2 && map.isWalkable(cell)
    && hasTowerLineOfSight(map, enemy, { x: cell.col + 0.5, y: cell.row + 0.5 }));
}

function chooseClearings(sites: readonly Site[], chosen: Clearing[]): boolean {
  const site = sites[chosen.length];
  if (!site) return true;
  for (const clearing of site.candidates) {
    if (chosen.some(other => distanceSquared(other.entry, clearing.entry) < FULL_ENCOUNTERS.minimumSpacing ** 2)) continue;
    chosen.push(clearing);
    if (chooseClearings(sites, chosen)) return true;
    chosen.pop();
  }
  return false;
}

export function generateFullEncounters(seed: number, generatorVersion: number,
  { map, routes, redMargins, spawnClearing, extraction, pickups, eventAreas }: EncounterTerrain): readonly R1PatrolGroup[] {
  const choose = (key: string) => randomValue(seed, generatorVersion, key);
  const sites = tiers.map(tier => sides.map(side => ({
    id: `patrol.wild.${tier}.${side}`, tier, candidates: [] as Clearing[],
  })));
  const clear = (cell: GridPosition) => map.getCell(cell)?.terrain === "empty" && map.isWalkable(cell)
    && distanceToRectSquared(cell, spawnClearing) >= FULL_ENCOUNTERS.safetyRadius ** 2
    && distanceSquared(cell, extraction) >= FULL_ENCOUNTERS.safetyRadius ** 2
    && pickups.every(pickup => distanceSquared(cell, pickup) >= 2 ** 2)
    && eventAreas.every(area => distanceToRectSquared(cell, area) >= (sightTiles + 1) ** 2);

  for (let row = extraction.row + FULL_ENCOUNTERS.safetyRadius; row <= spawnClearing.top; row += 1) {
    const band = row >= 85 ? 1 : row >= 49 ? 2 : 3;
    const margin = redMargins[row];
    for (let col = 1; col < map.columns - 2; col += 1) {
      const entry = { col, row };
      const route = [entry, { col: col + 1, row }, { col: col + 1, row: row + 1 }, { col, row: row + 1 }];
      const side = col < map.columns / 2 ? "west" : "east";
      const red = margin && (side === "west" ? col <= margin.west + FULL_ENCOUNTERS.redFringe
        : col + 1 >= margin.east - FULL_ENCOUNTERS.redFringe);
      if (route.every(clear) && inSightOfRoute(map, entry, routes[side])) {
        sites[(red ? 4 : band) - 1][sides.indexOf(side)].candidates.push({ entry, route });
      }
    }
  }

  const ranked = sites.flat().filter(site => site.candidates.length)
    .sort((first, second) => first.candidates.length - second.candidates.length);
  for (const site of ranked) {
    const priority = ({ entry }: Clearing) => choose(`location/${site.id}/${entry.col}/${entry.row}`);
    site.candidates.sort((first, second) => priority(first) - priority(second));
  }
  const chosen: Clearing[] = [];
  if (!chooseClearings(ranked, chosen)) throw new Error("Full world encounter clearings cannot be spaced safely");

  const minimum = ranked.reduce((total, { tier }) => total + FULL_ENCOUNTERS.groupSize[tier][0], 0);
  const maximum = ranked.reduce((total, { tier }) => total + FULL_ENCOUNTERS.groupSize[tier][1], 0);
  const { minimum: minTotal, maximum: maxTotal } = FULL_ENCOUNTERS;
  const budget = Math.min(maximum, minTotal + Math.floor(choose("budget") * (maxTotal - minTotal + 1)));
  const extra = ranked.flatMap(({ id, tier, candidates }) => {
    const [min, max] = FULL_ENCOUNTERS.groupSize[tier];
    return Array.from({ length: max - min }, (_, index) => ({
      id, priority: choose(`members/${id}/${index}`) / Math.sqrt(candidates.length),
    }));
  }).sort((first, second) => first.priority - second.priority).slice(0, budget - minimum);
  return ranked.map<R1PatrolGroup>(({ id, tier }, index) => ({
    id, tier, source: "patrol", ...chosen[index],
    count: FULL_ENCOUNTERS.groupSize[tier][0] + extra.filter(member => member.id === id).length,
  })).sort((first, second) => first.id < second.id ? -1 : first.id > second.id ? 1 : 0);
}
