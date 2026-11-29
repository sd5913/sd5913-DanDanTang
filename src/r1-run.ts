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

export type R1Phase = "playing" | "won" | "lost";

export function r1Outcome(health: number, campHp: number, standing: number, spawned: number, killed: number): R1Phase {
  if (health <= 0) return "lost";
  return campHp <= 0 && standing === 0 && spawned === killed ? "won" : "playing";
}

export class R1Run {
  readonly field: ReturnType<typeof createR1World>;
  readonly player: Player;
  readonly fog: ExplorationFog;
  readonly armory: R1Armory;
  readonly forces: R1Enemies;
  readonly deaths: { point: Point; at: number }[] = [];
  readonly targets: R1Targets;
  phase: R1Phase = "playing";
  time = 0;
  health: number = R1.player.hp;
  hurtAt = -Infinity;
  endedAt?: number;
  campDestruction?: R1CampDestroyed;
  selected?: R1Placement;
  private lastFogCell?: GridPosition;

  constructor(seed: number) {
    this.field = createR1World(seed);
    this.player = new Player(this.field.map.spawn);
    this.fog = new ExplorationFog(this.field.map.columns, this.field.map.rows);
    this.armory = new R1Armory(this.field.map);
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
          run.deaths.push({ point: body.point, at });
        }
      },
    };
    this.reveal();
  }

  isVisible(cell: GridPosition): boolean {
    return this.fog.visibility(cell) === "visible";
  }

  placement(cell: GridPosition): string | undefined {
    return this.selected && this.armory.placement(this.selected, cell, this.player.position,
      this.isVisible(cell), this.forces.enemies);
  }

  confirm(cell: GridPosition): string | undefined {
    if (!this.selected || this.phase !== "playing") return "inactive";
    const error = this.armory.build(this.selected, cell, this.player.position,
      this.isVisible(cell), this.forces.enemies, this.time);
    if (error === undefined) this.selected = undefined;
    return error;
  }

  step(horizontal: number, vertical: number, aim: Point | undefined, dt = R1.stepMs): void {
    if (this.phase !== "playing") return;
    this.time += dt;
    this.player.move(horizontal, vertical, dt, this.field.map);
    this.reveal();
    this.armory.advance(this.time);
    if (aim && !this.selected) this.armory.fire(this.time, this.player.position, aim, this.targets);
    this.armory.stepTowers(this.time, this.targets);
    this.forces.update(this.time, dt, this.player.position, (damage, at) => {
      if (at - this.hurtAt < R1.player.hurtGraceMs || this.health <= 0) return;
      this.hurtAt = at;
      this.health = Math.max(0, this.health - damage);
    });
    while (this.deaths.length && this.time - this.deaths[0].at > 450) this.deaths.shift();
    const { spawned, killed } = this.forces.stats;
    this.phase = r1Outcome(this.health, this.forces.camp.hp, this.forces.enemies.length, spawned, killed);
    if (this.phase !== "playing") {
      this.endedAt = this.time;
      this.selected = undefined;
    }
  }

  private reveal(): void {
    const cell = this.player.cell;
    if (this.lastFogCell?.col === cell.col && this.lastFogCell.row === cell.row) return;
    this.lastFogCell = cell;
    this.fog.reveal(cell);
  }
}
