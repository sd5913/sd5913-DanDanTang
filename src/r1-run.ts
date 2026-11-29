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
import type { R2World } from "./r2-world.ts";
import type { R2Progression, R2Weapons } from "./r2-progression.ts";

export type R1Phase = "playing" | "won" | "lost";
export type R1EnemyKilled = { readonly id: number; readonly point: Point; readonly at: number };

export function r1Outcome(health: number, campHp: number, standing: number, spawned: number, killed: number): R1Phase {
  if (health <= 0) return "lost";
  return campHp <= 0 && standing === 0 && spawned === killed ? "won" : "playing";
}

interface CombatSetup {
  readonly field: ReturnType<typeof createR1World> | R2World;
  readonly progression: R2Progression;
  readonly weapons: R2Weapons;
}

export class R1Run {
  readonly field: ReturnType<typeof createR1World> | R2World;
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
    this.forces = new R1Enemies(this.field.map, R1_CAMP, R1_ENTRY, this.field.map.spawn, (event) => {
      this.campDestruction = event;
    });
    const run = this;
    this.targets = {
      get enemies() { return run.forces.enemies; },
      get camp() { return run.forces.camp; },
      hitCamp(damage, at) { run.forces.hitCamp(damage, at); },
      hitEnemy(id, damage, at) {
        const body = run.forces.enemies.find((enemy) => enemy.id === id);
        if (body && run.forces.hitEnemy(id, damage, at)) {
          run.armory.creditKill(id);
          onEnemyKilled?.({ id, point: { ...body.point }, at });
        }
      },
    };
    this.reveal();
  }

  isVisible(cell: GridPosition): boolean {
    return this.fog.visibility(cell) === "visible";
  }

  placement(kind: R1Placement, cell: GridPosition): string | undefined {
    if (this.phase !== "playing") return "inactive";
    return this.armory.placement(kind, cell, this.player.position, this.isVisible(cell), this.forces.enemies);
  }

  confirm(kind: R1Placement, cell: GridPosition): string | undefined {
    if (this.phase !== "playing") return "inactive";
    return this.armory.build(kind, cell, this.player.position, this.isVisible(cell), this.forces.enemies, this.time);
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
    this.player.move(horizontal, vertical, dt, this.field.map, this.armory.progression?.effects.moveMultiplier);
    this.reveal();
    this.armory.advance(this.time);
    if (aim) this.shoot(aim);
    this.armory.stepTowers(this.time, this.targets);
    this.forces.update(this.time, dt, this.player.position, (damage, at) => {
      if (this.health <= 0 || (this.hurtAt !== undefined && at - this.hurtAt < R1.player.hurtGraceMs)) return;
      this.hurtAt = at;
      this.health = Math.max(0, this.health - damage);
      this.onHurt();
    });
    this.resolveStep(dt);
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
