import { Player } from "./player.ts";
import type { Point } from "./player.ts";
import type { GridPosition } from "./terrain.ts";
import { R1Armory } from "./r1-armory.ts";
import type { R1Targets } from "./r1-armory.ts";
import { R1Enemies } from "./r1-enemies.ts";
import type { R1CampDestroyed } from "./r1-enemies.ts";
import { R1 } from "./r1-config.ts";
import type { R1Placement } from "./r1-types.ts";
import { ExplorationFog } from "./fog.ts";
import { createR1World, R1_CAMP, R1_ENTRY } from "./r1-world.ts";
import type { TerrainMap } from "./terrain.ts";
import type { R1Body } from "./r1-types.ts";
import type { R2Progression, R2Weapons } from "./r2-progression.ts";

export type R1Phase = "playing" | "won" | "lost";
export type R1EnemyKilled = { readonly id: number; readonly point: Point; readonly at: number };

export function r1Outcome(health: number, campHp: number, standing: number, spawned: number, killed: number): R1Phase {
  if (health <= 0) return "lost";
  return campHp <= 0 && standing === 0 && spawned === killed ? "won" : "playing";
}

export interface CombatField {
  readonly world: { readonly requestedSeed: number; readonly effectiveSeed: number; readonly usedFallback: boolean; readonly generatorVersion: number; readonly layout: readonly string[] };
  readonly map: TerrainMap;
  readonly fingerprint: string;
}

export interface CombatSetup {
  readonly field: CombatField;
  readonly camp?: GridPosition;
  readonly entry?: GridPosition;
  readonly pressure?: ConstructorParameters<typeof R1Enemies>[5];
  readonly progression: R2Progression;
  readonly weapons: R2Weapons;
}

export class R1Run {
  readonly field: CombatField;
  readonly player: Player;
  readonly fog: ExplorationFog;
  readonly armory: R1Armory;
  readonly forces: R1Enemies;
  private readonly targets: R1Targets;
  phase: R1Phase = "playing";
  time = 0;
  health: number = R1.player.hp;
  hurtAt?: number;
  endedAt?: number;
  campDestruction?: R1CampDestroyed;
  private lastFogCell?: GridPosition;

  constructor(seed: number, onEnemyKilled?: (result: R1EnemyKilled) => void, setup?: CombatSetup) {
    this.field = setup?.field ?? createR1World(seed);
    this.player = new Player(this.field.map.spawn);
    this.fog = new ExplorationFog(this.field.map.columns, this.field.map.rows);
    this.armory = new R1Armory(this.field.map, setup?.progression, setup?.weapons);
    this.forces = new R1Enemies(this.field.map, setup?.camp ?? R1_CAMP, setup?.entry ?? R1_ENTRY, this.field.map.spawn, (event) => {
      this.campDestruction = event;
    }, setup?.pressure);
    const run = this;
    this.targets = {
      get enemies() { return run.combatBodies(); },
      get camp() { return run.forces.camp; },
      hitCamp(damage, at, origin) { run.forces.hitCamp(damage, at, origin); },
      healPlayer(amount) { run.health = Math.min(run.armory.progression?.effects.maxHp ?? R1.player.hp, run.health + amount); },
      hitEnemy(id, damage, at, _source, origin) {
        const special = run.hitSpecial(id, damage, at);
        if (special !== undefined) return special;
        const body = run.forces.enemies.find((enemy) => enemy.id === id);
        if (body && run.forces.hitEnemy(id, damage, at, origin)) {
          run.armory.creditKill(id);
          onEnemyKilled?.({ id, point: { ...body.point }, at });
          return true;
        }
        return false;
      },
    };
    this.reveal();
  }

  combatBodies(): readonly R1Body[] { return this.forces.enemies; }
  protected hitSpecial(_id: number, _damage: number, _at: number): boolean | undefined { return undefined; }

  isVisible(cell: GridPosition): boolean {
    return this.fog.visibility(cell) === "visible";
  }

  placement(kind: R1Placement, cell: GridPosition): string | undefined {
    if (this.phase !== "playing") return "inactive";
    return this.armory.placement(kind, cell, this.player.position, this.isVisible(cell), this.combatBodies());
  }

  confirm(kind: R1Placement, cell: GridPosition): string | undefined {
    if (this.phase !== "playing") return "inactive";
    return this.armory.build(kind, cell, this.player.position, this.isVisible(cell), this.combatBodies(), this.time);
  }

  shoot(aim: Point): void {
    if (this.phase === "playing") this.armory.fire(this.time, this.player.position, aim, this.targets);
  }

  reload(): void {
    if (this.phase === "playing") this.armory.reload(this.time);
  }

  step(horizontal: number, vertical: number, aim: Point | undefined, dt = R1.stepMs): void {
    if (this.phase !== "playing") return;
    this.time += dt;
    this.beforeActions();
    if (this.phase !== "playing") return;
    const camp = this.forces.camp;
    const acceptStep = camp.passive !== undefined && camp.rally > 0
      ? (point: Point) => !this.forces.touchGarrison(point, this.time) : undefined;
    this.player.move(horizontal, vertical, dt, this.field.map, this.armory.progression?.effects.moveMultiplier, acceptStep);
    this.reveal();
    this.armory.advance(this.time);
    if (aim) this.shoot(aim);
    this.armory.stepTowers(this.time, this.targets);
    this.forces.update(this.time, dt, this.player.position, (damage, at) => this.receiveDamage(damage, at), (cell) => this.isVisible(cell));
    this.resolveStep(dt);
  }

  protected beforeActions(): void {}

  protected receiveDamage(damage: number, at: number): void {
    if (this.health <= 0 || damage <= 0 || (this.hurtAt !== undefined && at - this.hurtAt < R1.player.hurtGraceMs)) return;
    this.hurtAt = at;
    this.health = Math.max(0, this.health - damage);
    this.onHurt();
  }
  protected onHurt(): void {}

  protected resolveStep(_dt: number): void {
    const { spawned, killed } = this.forces.stats;
    const outcome = r1Outcome(this.health, this.forces.camp.hp, this.forces.enemies.length, spawned, killed);
    if (outcome === "playing") this.settleConstruction();
    else this.finish(outcome);
  }

  protected settleConstruction(): void {
    this.armory.settleSalvage(this.time, (id) => this.forces.clearGroundTowerTargets(id));
  }

  protected finish(outcome: Exclude<R1Phase, "playing">): void {
    this.phase = outcome;
    this.endedAt = this.time;
    this.armory.cancelSalvage();
    this.forces.clearGroundTowerTargets();
  }

  protected reveal(force = false): void {
    const cell = this.player.cell;
    if (!force && this.lastFogCell?.col === cell.col && this.lastFogCell.row === cell.row) return;
    this.lastFogCell = cell;
    this.fog.reveal(cell, undefined, this.armory.progression?.effects.visionRadius);
  }
}
