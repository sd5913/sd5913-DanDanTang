import { buildingMaxHp } from "./building-balance.ts";
import type { BuildingBalanceId } from "./building-balance.ts";
import { BUILDING_SYNTHESIS_CONFIG, BuildingStore } from "./buildings.ts";
import type {
  Building, BuildingImpact, BuildingKind, BuildingSynthesisPreview, BuildingSynthesisResult, ReadyBuildingSynthesis, WallImpact,
} from "./buildings.ts";
import type { BiomeId } from "./expedition-biomes.ts";
import { TERRAIN_HP_BY_LEVEL } from "./mining-config.ts";
import { TEST_MAP_LAYOUT } from "./test-map.ts";

export const MAP_COLUMNS = 24;
export const MAP_ROWS = 32;
export const CHUNK_ROWS = MAP_ROWS;

export interface GridPosition {
  readonly col: number;
  readonly row: number;
}

export interface ChunkId {
  readonly chunkCol: number;
  readonly chunkRow: number;
}

export type TerrainType = "empty" | "dirt" | "rock" | "water";
export type TowerPlacement = "empty" | "soil" | "dual";
export type TowerSupport = "soil" | "ground";

interface TerrainCellFields {
  readonly terrainLevel: number;
  readonly buildingId: string | null;
}

export type TerrainCell = TerrainCellFields & (
  | { readonly terrain: "dirt"; readonly hp: number; readonly maxHp: number }
  | { readonly terrain: "empty"; readonly hp: 0; readonly maxHp: 0 }
  | { readonly terrain: "rock"; readonly hp: null; readonly maxHp: null }
  | { readonly terrain: "water"; readonly hp: null; readonly maxHp: null }
);

export interface TerrainReader {
  readonly columns: number;
  readonly rows: number;
  /** Changes when a cell becomes passable, building occupancy or configuration changes, or the map resets. */
  readonly revision: number;
  isInside(position: GridPosition): boolean;
  getCell(position: GridPosition): TerrainCell | undefined;
  isWalkable(position: GridPosition): boolean;
  getWalkableNeighbors(position: GridPosition): GridPosition[];
}

export type DigFailure =
  | "out-of-bounds"
  | "invalid-origin"
  | "out-of-reach"
  | "rock"
  | "water"
  | "empty"
  | "tool-level"
  | "tower-foundation"
  | "invalid-damage";

export type DigResult =
  | { readonly effective: true; readonly damage: number; readonly hp: number; readonly cleared: boolean }
  | { readonly effective: false; readonly damage: 0; readonly hp: number | null; readonly cleared: false; readonly reason: DigFailure };

const EMPTY: TerrainCell = Object.freeze({
  terrain: "empty", terrainLevel: 0, buildingId: null, hp: 0, maxHp: 0,
});
function dirt(level: number, maxHp: number): TerrainCell {
  return Object.freeze({ terrain: "dirt", terrainLevel: level, buildingId: null, hp: maxHp, maxHp });
}

const ROCK: TerrainCell = Object.freeze({
  terrain: "rock", terrainLevel: 1, buildingId: null, hp: null, maxHp: null,
});
const WATER: TerrainCell = Object.freeze({
  terrain: "water", terrainLevel: 0, buildingId: null, hp: null, maxHp: null,
});
const MARKER_CELLS = new Map<string, TerrainCell>([
  [".", EMPTY],
  ["G", EMPTY],
  ["S", EMPTY],
  ["+", dirt(1, TERRAIN_HP_BY_LEVEL[1])],
  ["2", dirt(2, TERRAIN_HP_BY_LEVEL[2])],
  ["#", ROCK],
  ["~", WATER],
]);

type TerrainChunk = TerrainCell[][];

export interface TerrainOptions {
  readonly autoMerge?: boolean;
  readonly biomes?: readonly (readonly BiomeId[])[];
  readonly buildingBalance?: BuildingBalanceId;
  readonly towerEvolution?: boolean;
  readonly towerPlacement?: TowerPlacement;
  readonly r2Base?: boolean;
  readonly strataHp?: readonly [number, number, number, number?];
  readonly reservedBuildingCells?: readonly GridPosition[];
}

function towerSupport(cell: TerrainCell | undefined, placement: TowerPlacement): TowerSupport | undefined {
  if (cell?.terrain === "dirt" && cell.hp > 0 && placement !== "empty") return "soil";
  if (cell?.terrain === "empty" && placement !== "soil") return "ground";
}

export function supportsBuildingTerrain(cell: TerrainCell | undefined, kind: BuildingKind,
  towerPlacement: TowerPlacement = "empty"): boolean {
  return kind === "tower" ? towerSupport(cell, towerPlacement) !== undefined : cell?.terrain === "empty";
}

function chunkRowFor(row: number): number {
  return Math.floor(row / CHUNK_ROWS);
}

export class TerrainMap implements TerrainReader {
  readonly columns: number;
  readonly rows: number;
  readonly spawn: GridPosition;
  readonly buildingBalance: BuildingBalanceId;
  readonly towerPlacement: TowerPlacement;

  readonly #layout: readonly string[];
  readonly #initialChunks: readonly TerrainChunk[];
  readonly #biomes?: readonly (readonly BiomeId[])[];
  readonly #buildings: BuildingStore;
  readonly #autoMerge: boolean;
  readonly #allowsPassableBase: boolean;
  readonly #reservedBuildingCells: ReadonlySet<number>;
  #chunks: TerrainChunk[];
  #firstInvalidRow: number;
  #revision = 0;
  #navigationRevision = 0;

  constructor(layout: readonly string[] = TEST_MAP_LAYOUT, options: TerrainOptions = {}) {
    this.#layout = [...layout];
    this.buildingBalance = options.buildingBalance ?? "control";
    this.towerPlacement = options.towerPlacement ?? "empty";
    this.#autoMerge = options.autoMerge ?? BUILDING_SYNTHESIS_CONFIG.autoMerge;
    this.#allowsPassableBase = options.r2Base ?? false;
    this.rows = this.#layout.length;
    this.#firstInvalidRow = this.rows;
    this.columns = this.#layout[0]?.length ?? 0;
    if (this.columns === 0 || this.rows % CHUNK_ROWS !== 0 || this.#layout.some((row) => row.length !== this.columns)) {
      throw new RangeError(`Terrain layout must have a common positive width and complete ${CHUNK_ROWS}-row chunks`);
    }
    if (options.biomes && (options.biomes.length !== this.rows || options.biomes.some((row) => row.length !== this.columns))) {
      throw new RangeError("Biome metadata must match the terrain dimensions");
    }
    this.#biomes = options.biomes?.map((row) => [...row]);
    const reserved = options.reservedBuildingCells ?? [];
    if (reserved.some((cell) => !this.isInside(cell))) throw new RangeError("Reserved building cells must be inside the map");
    this.#reservedBuildingCells = new Set(reserved.map(({ col, row }) => row * this.columns + col));
    this.#buildings = new BuildingStore(this.columns, this.buildingBalance, options.towerEvolution);
    const spawnRow = this.#layout.findIndex((row) => row.includes("S"));
    const spawnCol = this.#layout[spawnRow]?.indexOf("S") ?? -1;
    if (spawnRow < 0
      || this.#layout[spawnRow].includes("S", spawnCol + 1)
      || this.#layout.slice(spawnRow + 1).some((row) => row.includes("S"))) {
      throw new Error("Terrain layout must contain exactly one spawn");
    }
    this.spawn = Object.freeze({ col: spawnCol, row: spawnRow });

    const markers = new Map(MARKER_CELLS);
    if (options.strataHp) {
      options.strataHp.forEach((hp, index) => {
        if (hp === undefined || !Number.isSafeInteger(hp) || hp <= 0) {
          throw new RangeError("Strata HP must be a positive integer");
        }
        markers.set(["+", "2", "3", "4"][index], dirt(index + 1, hp));
      });
    }
    this.#initialChunks = Array.from({ length: this.rows / CHUNK_ROWS }, (_, chunkRow) => {
      const firstRow = chunkRow * CHUNK_ROWS;
      return this.#layout.slice(firstRow, firstRow + CHUNK_ROWS).map((row) => Array.from(row, (marker) => {
        const cell = markers.get(marker);
        if (!cell) throw new Error(`Invalid test map marker: ${marker}`);
        return cell;
      }));
    });
    this.#chunks = this.copyInitialChunks();
  }

  get revision(): number {
    return this.#revision;
  }

  /** Only changes to movement blockers invalidate enemy route fields. */
  get navigationRevision(): number {
    return this.#navigationRevision;
  }

  private advanceRevision(navigationChanged: boolean): void {
    this.#revision += 1;
    if (navigationChanged) this.#navigationRevision += 1;
  }

  isInside({ col, row }: GridPosition): boolean {
    return Number.isInteger(col) && Number.isInteger(row)
      && col >= 0 && col < this.columns && row >= 0 && row < this.rows;
  }

  isActive(position: GridPosition): boolean {
    return position.row < this.#firstInvalidRow && this.isInside(position);
  }

  get firstInvalidRow(): number {
    return this.#firstInvalidRow;
  }

  /** Invalidate the given row and all rows south of it in one topology change. */
  invalidateRowsFrom(row: number): boolean {
    if (!Number.isInteger(row) || row < 0 || row >= this.#firstInvalidRow) return false;
    this.#firstInvalidRow = row;
    for (const building of this.#buildings.values()) {
      if (building.cell.row >= row) this.#buildings.remove(building.cell, building.id);
    }
    this.advanceRevision(true);
    return true;
  }

  worldToChunk(position: GridPosition): { readonly chunk: ChunkId; readonly local: GridPosition } | undefined {
    if (!this.isInside(position)) return undefined;
    return {
      chunk: { chunkCol: 0, chunkRow: chunkRowFor(position.row) },
      local: { col: position.col, row: position.row % CHUNK_ROWS },
    };
  }

  chunkToWorld({ chunkCol, chunkRow }: ChunkId, { col, row }: GridPosition): GridPosition | undefined {
    if (chunkCol !== 0 || !Number.isInteger(chunkRow) || !Number.isInteger(row) || row < 0 || row >= CHUNK_ROWS) {
      return undefined;
    }
    const position = { col, row: chunkRow * CHUNK_ROWS + row };
    return this.isInside(position) ? position : undefined;
  }

  getCell(position: GridPosition): TerrainCell | undefined {
    if (!this.isActive(position)) return undefined;
    const cell = this.cellRow(position.row)[position.col];
    const building = this.#buildings.get(position);
    return building ? Object.freeze({ ...cell, buildingId: building.id }) : cell;
  }

  isWalkable(position: GridPosition): boolean {
    if (!this.isActive(position) || this.cellRow(position.row)[position.col].terrain !== "empty") return false;
    const building = this.#buildings.get(position);
    return !building || this.isPassableStructure(building);
  }

  getWalkableNeighbors({ col, row }: GridPosition): GridPosition[] {
    if (!this.isActive({ col, row })) return [];

    return [
      { col, row: row - 1 },
      { col: col + 1, row },
      { col, row: row + 1 },
      { col: col - 1, row },
    ].filter((neighbor) => this.isWalkable(neighbor));
  }

  isGoal(position: GridPosition): boolean {
    return this.isActive(position) && this.#layout[position.row][position.col] === "G";
  }

  getBiome(position: GridPosition): BiomeId | undefined {
    if (!this.isActive(position)) return undefined;
    return this.#biomes?.[position.row][position.col] ?? "ordinary";
  }

  getBuilding(position: GridPosition): Building | undefined {
    return this.isActive(position) ? this.#buildings.get(position) : undefined;
  }

  getBuildings(): Iterable<Building> {
    return this.#buildings.values();
  }

  /** The tile determines support. A construction mode cannot turn empty ground into soil. */
  towerSupportAt(cell: GridPosition): TowerSupport | undefined {
    if (!this.isActive(cell)) return;
    return towerSupport(this.cellRow(cell.row)[cell.col], this.towerPlacement);
  }

  isMountedTower(building: Building): boolean {
    return building.kind === "tower" && this.towerSupportAt(building.cell) === "soil";
  }

  isGroundTower(building: Building): boolean {
    return building.kind === "tower" && this.towerPlacement === "dual" && this.towerSupportAt(building.cell) === "ground";
  }

  isBase(building: Building): boolean {
    return this.#allowsPassableBase && building.kind === "technology"
      && this.isActive(building.cell) && this.cellRow(building.cell.row)[building.cell.col].terrain === "empty";
  }

  isPassableStructure(building: Building): boolean {
    return this.isGroundTower(building) || this.isBase(building);
  }

  private changesMovementBlocker(building: Building): boolean {
    return !this.isMountedTower(building) && !this.isPassableStructure(building);
  }

  getAttackableBuilding(position: GridPosition): Building | undefined {
    const building = this.getBuilding(position);
    if (!building || this.isMountedTower(building)) return;
    if (building.dismantlesAt === undefined || this.isPassableStructure(building)) return building;
  }

  canPlaceBuilding(kind: BuildingKind, position: GridPosition): boolean {
    const cell = this.getCell(position);
    return cell !== undefined && cell.buildingId === null
      && !this.#reservedBuildingCells.has(position.row * this.columns + position.col)
      && supportsBuildingTerrain(cell, kind, this.towerPlacement);
  }

  markTowerDismantling(cell: GridPosition, expectedId: string, endsAtMs: number): Building | undefined {
    const tower = this.getBuilding(cell);
    if (!tower || (!this.isMountedTower(tower) && !this.isGroundTower(tower))) return undefined;
    const marked = this.#buildings.markDismantling(cell, "tower", expectedId, endsAtMs);
    if (marked) this.advanceRevision(false);
    return marked;
  }

  cancelTowerDismantling(cell: GridPosition, expectedId: string): Building | undefined {
    if (!this.isInside(cell)) return undefined;
    const restored = this.#buildings.cancelDismantling(cell, "tower", expectedId);
    if (restored) this.advanceRevision(false);
    return restored;
  }

  markBaseDismantling(cell: GridPosition, expectedId: string, endsAtMs: number): Building | undefined {
    const building = this.getBuilding(cell);
    if (!building || !this.isBase(building)) return;
    const marked = this.#buildings.markDismantling(cell, "technology", expectedId, endsAtMs);
    if (marked) this.advanceRevision(false);
    return marked;
  }

  cancelBaseDismantling(cell: GridPosition, expectedId: string): Building | undefined {
    const building = this.getBuilding(cell);
    if (!building || !this.isBase(building)) return;
    const restored = this.#buildings.cancelDismantling(cell, "technology", expectedId);
    if (restored) this.advanceRevision(false);
    return restored;
  }

  previewBuildingSynthesis(kind: BuildingKind, position: GridPosition): BuildingSynthesisPreview | undefined {
    if (!this.#autoMerge || !this.canPlaceBuilding(kind, position)) return undefined;
    return this.#buildings.previewSynthesis(kind, position, buildingMaxHp(kind, this.buildingBalance));
  }

  previewReadySynthesis(position: GridPosition): ReadyBuildingSynthesis | undefined {
    return !this.#autoMerge && this.isInside(position) ? this.#buildings.previewReadySynthesis(position) : undefined;
  }

  executeBuildingSynthesis(expected: ReadyBuildingSynthesis, player: GridPosition): BuildingSynthesisResult {
    if (this.#autoMerge || !this.isInside(expected.retained)) return { success: false, reason: "invalid" };
    if (!this.isWalkable(player)) return { success: false, reason: "out-of-range" };
    const result = this.#buildings.executeReadySynthesis(expected, player);
    if (result.success) this.advanceRevision(this.changesMovementBlocker(result.building));
    return result;
  }

  placeBuilding(kind: BuildingKind, position: GridPosition, hp = buildingMaxHp(kind, this.buildingBalance)): Building | undefined {
    if (!this.canPlaceBuilding(kind, position)) return undefined;
    const building = this.#buildings.place(kind, position, hp);
    if (!building) return undefined;
    const merged = this.#autoMerge ? this.#buildings.synthesize(position) : undefined;
    this.advanceRevision(this.changesMovementBlocker(building));
    return merged ?? building;
  }

  synthesizeBuilding(position: GridPosition): Building | undefined {
    if (!this.isInside(position)) return undefined;
    const merged = this.#buildings.synthesize(position);
    if (merged) this.advanceRevision(this.changesMovementBlocker(merged));
    return merged;
  }

  removeBuilding(position: GridPosition, expectedId?: string): Building | undefined {
    if (!this.isInside(position)) return undefined;
    const building = this.#buildings.remove(position, expectedId);
    if (building) this.advanceRevision(this.changesMovementBlocker(building));
    return building;
  }

  impactWall(position: GridPosition, wallId: string, damage: number): WallImpact | undefined {
    if (!this.isInside(position)) return undefined;
    const impact = this.#buildings.impactWall(position, wallId, damage);
    if (impact?.destroyed) this.advanceRevision(true);
    return impact;
  }

  damageBuilding(position: GridPosition, buildingId: string, damage: number): BuildingImpact | undefined {
    const building = this.getAttackableBuilding(position);
    if (building?.id !== buildingId) return undefined;
    const impact = this.#buildings.damageBuilding(position, buildingId, damage);
    if (impact?.destroyed) this.advanceRevision(this.changesMovementBlocker(building));
    return impact;
  }

  getDigFailure(from: GridPosition, target: GridPosition, toolLevel = 1): DigFailure | undefined {
    const cell = this.getDigTarget(from, target, toolLevel);
    return typeof cell === "string" ? cell : undefined;
  }

  applyDigDamage(from: GridPosition, target: GridPosition, damage: number, toolLevel = 1): DigResult {
    return this.damageSoil(target, this.getDigTarget(from, target, toolLevel), damage);
  }

  /** The caller's projectile trace provides reach and verifies that this is the first impact. */
  applyProjectileDamage(target: GridPosition, damage: number, toolLevel: number | "any-tier" = 1): DigResult {
    return this.damageSoil(target, this.getProjectileTarget(target, toolLevel), damage);
  }

  getProjectileDamageFailure(target: GridPosition, toolLevel: number | "any-tier" = 1): DigFailure | undefined {
    const soil = this.getProjectileTarget(target, toolLevel);
    return typeof soil === "string" ? soil : undefined;
  }

  private getProjectileTarget(target: GridPosition, toolLevel: number | "any-tier") {
    return this.getSoilTarget(this.getCell(target), toolLevel === "any-tier" ? undefined : toolLevel);
  }

  private damageSoil(target: GridPosition, cell: Extract<TerrainCell, { terrain: "dirt" }> | DigFailure,
    damage: number): DigResult {
    if (typeof cell === "string") {
      return { effective: false, damage: 0, hp: this.getCell(target)?.hp ?? null, cleared: false, reason: cell };
    }

    const hp = Number.isFinite(damage) && damage > 0 ? Math.max(0, cell.hp - damage) : cell.hp;
    if (hp === cell.hp) {
      return { effective: false, damage: 0, hp: cell.hp, cleared: false, reason: "invalid-damage" };
    }

    const cleared = hp === 0;
    this.cellRow(target.row)[target.col] = cleared ? EMPTY : Object.freeze({ ...cell, hp });
    if (cleared) this.advanceRevision(true);
    return { effective: true, damage: cell.hp - hp, hp, cleared };
  }

  private getDigTarget(
    from: GridPosition, target: GridPosition, toolLevel: number,
  ): Extract<TerrainCell, { terrain: "dirt" }> | DigFailure {
    const cell = this.getCell(target);
    if (!cell) return "out-of-bounds";
    if (!this.isWalkable(from)) return "invalid-origin";

    const distance = Math.abs(from.col - target.col) + Math.abs(from.row - target.row);
    if (distance !== 1) return "out-of-reach";
    return this.getSoilTarget(cell, toolLevel);
  }

  private getSoilTarget(cell: TerrainCell | undefined, toolLevel?: number):
  Extract<TerrainCell, { terrain: "dirt" }> | DigFailure {
    if (!cell) return "out-of-bounds";
    if (cell.terrain === "rock") return "rock";
    if (cell.terrain === "water") return "water";
    if (cell.terrain === "empty") return "empty";
    if (cell.buildingId !== null) return "tower-foundation";
    if (toolLevel !== undefined && (!Number.isInteger(toolLevel) || toolLevel < cell.terrainLevel)) return "tool-level";
    return cell;
  }

  reset(): void {
    this.#chunks = this.copyInitialChunks();
    this.#firstInvalidRow = this.rows;
    this.#buildings.clear();
    this.advanceRevision(true);
  }

  private cellRow(row: number): TerrainCell[] {
    return this.#chunks[chunkRowFor(row)][row % CHUNK_ROWS];
  }

  private copyInitialChunks(): TerrainChunk[] {
    return this.#initialChunks.map((chunk) => chunk.map((row) => row.slice()));
  }
}
