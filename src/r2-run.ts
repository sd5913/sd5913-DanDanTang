import { cellCenter, TILE_SIZE } from "./player.ts";
import type { Point } from "./player.ts";
import type { RunId } from "./progression-records.ts";
import { R1Run } from "./r1-run.ts";
import type { CombatField, CombatSetup, R1EnemyKilled } from "./r1-run.ts";
import type { R1Placement } from "./r1-types.ts";
import { R2 } from "./r2-config.ts";
import type { BlueprintId, ResearchId, ResearchPool } from "./r2-config.ts";
import { R2Progression, R2Weapons } from "./r2-progression.ts";
import { createR2World } from "./r2-world.ts";
import type { GridPosition } from "./terrain.ts";
import { hasTowerLineOfSight } from "./tower-attack.ts";

type ExtractionCancellation = "left" | "damage" | "action";
type Pickup = ReturnType<typeof createR2World>["pickups"][number];

export interface ExpeditionField extends CombatField {
  readonly extraction: GridPosition;
  readonly pickups: readonly Pickup[];
}
export interface ExpeditionSetup extends CombatSetup { readonly field: ExpeditionField; }

export class R2Run extends R1Run {
  readonly runId: RunId;
  readonly expedition: ExpeditionField;
  readonly progression: R2Progression;
  readonly weapons: R2Weapons;
  readonly milestones = { firstBlueprintAt: undefined as number | undefined, firstResearchAt: undefined as number | undefined };
  extractionEndsAt?: number;
  extractionCancellation?: ExtractionCancellation;
  lastPickup?: { readonly id: BlueprintId; readonly added: boolean; readonly granted: boolean; readonly unlocked: boolean; readonly bonus: number };
  private readonly claimed = new Set<string>();

  constructor(seed: number, runId: RunId, archived: readonly BlueprintId[], carrySmg: boolean,
    onEnemyKilled?: (result: R1EnemyKilled) => void, setup?: ExpeditionSetup) {
    const field = setup?.field ?? createR2World(seed);
    const progression = setup?.progression ?? new R2Progression(field.world.effectiveSeed);
    const weapons = setup?.weapons ?? new R2Weapons(archived, carrySmg);
    super(seed, onEnemyKilled, { ...setup, field, progression, weapons });
    this.runId = runId;
    this.expedition = field;
    this.progression = progression;
    this.weapons = weapons;
  }

  get pickups(): readonly Pickup[] { return this.expedition.pickups.filter(({ id }) => !this.claimed.has(id)); }
  get workingBases(): number {
    let count = 0;
    for (const building of this.field.map.getBuildings()) {
      if (this.field.map.isBase(building) && building.dismantlesAt === undefined) count += 1;
    }
    return count;
  }

  closestVisibleBase(): GridPosition | undefined {
    const player = this.player.position;
    let best: GridPosition | undefined;
    let closest = Infinity;
    for (const building of this.field.map.getBuildings()) {
      if (!this.usableBase(building.cell)) continue;
      const point = cellCenter(building.cell);
      const distance = Math.hypot(point.x - player.x, point.y - player.y);
      if (distance >= closest) continue;
      best = building.cell;
      closest = distance;
    }
    return best;
  }

  usableBase(cell: GridPosition | undefined): boolean {
    if (this.phase !== "playing" || !cell || !this.isVisible(cell)) return false;
    const building = this.field.map.getBuilding(cell);
    return building !== undefined && this.field.map.isBase(building) && building.dismantlesAt === undefined;
  }

  buyResearch(cell: GridPosition | undefined, pool: ResearchPool): boolean {
    if (!this.usableBase(cell)) return false;
    const result = this.progression.buyResearch(pool, this.armory.gold);
    if (!result.ok) return false;
    this.armory.payResearch(result.cost);
    this.milestones.firstResearchAt ??= this.time;
    return true;
  }

  chooseResearch(pendingId: number, choice: ResearchId): boolean {
    if (this.phase !== "playing") return false;
    if (!this.progression.chooseResearch(pendingId, choice)) return false;
    if (choice === "research.player.vision") this.reveal(true);
    if (choice === "research.player.health") this.health = Math.min(this.health + 2, this.progression.effects.maxHp);
    return true;
  }

  buyPermit(_cell: GridPosition | undefined): false {
    return false;
  }

  switchWeapon(slot: 1 | 2): void {
    if (this.phase === "playing") this.weapons.switch(slot);
  }

  override confirm(kind: R1Placement, cell: GridPosition): string | undefined {
    this.cancelExtraction("action");
    return super.confirm(kind, cell);
  }

  override shoot(aim: Point): void {
    this.cancelExtraction("action");
    super.shoot(aim);
  }

  override reload(): void {
    if (!this.weapons.requiresReload) return;
    this.cancelExtraction("action");
    super.reload();
  }

  interaction(): "extract" | "pickup" | "event" | undefined {
    if (this.phase !== "playing") return;
    if (this.canReach(this.expedition.extraction, R2.extraction.radius)) return "extract";
    return this.reachablePickup() ? "pickup" : undefined;
  }

  interact(): boolean {
    if (this.phase !== "playing") return false;
    if (this.canReach(this.expedition.extraction, R2.extraction.radius)) {
      if (this.extractionEndsAt !== undefined) return false;
      this.extractionCancellation = undefined;
      this.extractionEndsAt = this.time + R2.extraction.durationMs;
      return true;
    }
    const pickup = this.reachablePickup();
    if (!pickup) return false;
    this.claimed.add(pickup.id);
    const result = this.weapons.discover(pickup.blueprintId);
    this.armory.creditSupplies(pickup.bonus);
    this.milestones.firstBlueprintAt ??= this.time;
    this.lastPickup = { id: pickup.blueprintId, ...result, bonus: pickup.bonus };
    return true;
  }

  protected override onHurt(): void { this.cancelExtraction("damage"); }

  protected override resolveStep(dt: number): void {
    if (this.health <= 0) {
      this.finish("lost");
      return;
    }
    this.settleConstruction();
    this.armory.creditProduction(this.progression.advanceProduction(this.productionTime(dt), this.workingBases > 0));
    if (this.extractionEndsAt === undefined) return;
    if (!this.canReach(this.expedition.extraction, R2.extraction.radius)) {
      this.cancelExtraction("left");
    } else if (this.time >= this.extractionEndsAt) {
      this.extractionEndsAt = undefined;
      this.finish("won");
    }
  }

  protected productionTime(dt: number): number { return dt; }

  protected cancelExtraction(reason: ExtractionCancellation): void {
    if (this.extractionEndsAt === undefined) return;
    this.extractionEndsAt = undefined;
    this.extractionCancellation = reason;
  }

  private reachablePickup(): Pickup | undefined {
    return this.expedition.pickups.find((pickup) => !this.claimed.has(pickup.id) && this.canReach(pickup.cell, R2.pickup.radius));
  }

  protected canReach(cell: GridPosition, radius: number): boolean {
    if (!this.isVisible(cell)) return false;
    const player = this.player.position;
    const target = cellCenter(cell);
    return Math.hypot(player.x - target.x, player.y - target.y) <= radius
      && hasTowerLineOfSight(this.field.map, { x: player.x / TILE_SIZE, y: player.y / TILE_SIZE },
        { x: target.x / TILE_SIZE, y: target.y / TILE_SIZE }, false);
  }
}
