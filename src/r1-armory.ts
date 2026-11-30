import type { FullBuild } from "./full-build.ts";
import { cellCenter, PLAYER_HALF_SIZE, TILE_SIZE, worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import { R1 } from "./r1-config.ts";
import { R2 } from "./r2-config.ts";
import type { Tier } from "./r2-config.ts";
import { R2Weapons } from "./r2-progression.ts";
import type { R2Progression } from "./r2-progression.ts";
import type { R1Body, R1Placement, R1Shot } from "./r1-types.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";
import { terrainTowerCoverage, terrainTowerMuzzles } from "./terrain-tower-attack.ts";
import type { TowerFiringOrigin } from "./terrain-tower-attack.ts";
import { traceTowerRay } from "./tower-attack.ts";

const SHOT_LIFETIME_MS = 170;
export const EPSILON = 1e-7;

export type R1HitSource = "player" | "tower" | "fire";

export interface R1Targets {
  readonly enemies: readonly R1Body[];
  readonly camp: { readonly cell: GridPosition; readonly hp: number };
  hitEnemy(id: number, damage: number, at: number, source?: R1HitSource, origin?: Point): boolean | void;
  hitCamp(damage: number, at: number, origin?: Point): void;
  healPlayer?(amount: number): void;
}

export const toTiles = ({ x, y }: Point): Point => ({ x: x / TILE_SIZE, y: y / TILE_SIZE });
const toWorld = ({ x, y }: Point): Point => ({ x: x * TILE_SIZE, y: y * TILE_SIZE });
const sameCell = (a: GridPosition, b: GridPosition): boolean => a.col === b.col && a.row === b.row;

export function pointAlong(from: Point, to: Point, progress: number): Point {
  return { x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress };
}

export function rayEndpoint(from: Point, aim: Point, range: number): Point | undefined {
  const dx = aim.x - from.x;
  const dy = aim.y - from.y;
  const length = Math.hypot(dx, dy);
  if (!Number.isFinite(length) || length <= EPSILON) return undefined;
  return { x: from.x + dx * range / length, y: from.y + dy * range / length };
}

/** Analytic segment/circle contact, including a muzzle which already overlaps a body. */
export function circleContact(from: Point, to: Point, body: R1Body): number | undefined {
  const dx = to.x - from.x;
  const dy = to.y - from.y;
  const x = from.x - body.point.x;
  const y = from.y - body.point.y;
  const a = dx ** 2 + dy ** 2;
  const c = x ** 2 + y ** 2 - body.radius ** 2;
  if (c <= EPSILON) return 0;
  if (a <= EPSILON) return undefined;
  const b = x * dx + y * dy;
  const discriminant = b ** 2 - a * c;
  if (discriminant < -EPSILON) return undefined;
  const t = (-b - Math.sqrt(Math.max(0, discriminant))) / a;
  return t >= 0 && t <= 1 + EPSILON ? Math.min(t, 1) : undefined;
}

function firstEnemy(from: Point, to: Point, enemies: readonly R1Body[], before: number) {
  let best: { body: R1Body; progress: number } | undefined;
  for (const body of enemies) {
    if (body.hp <= 0) continue;
    const progress = circleContact(from, to, body);
    if (progress === undefined || progress >= before - EPSILON) continue;
    if (!best || progress < best.progress - EPSILON
      || (Math.abs(progress - best.progress) <= EPSILON && body.id < best.body.id)) {
      best = { body, progress };
    }
  }
  return best;
}

export function tileContainsBodies(target: GridPosition, player: Point, enemies: readonly R1Body[]): boolean {
  const left = target.col * TILE_SIZE;
  const top = target.row * TILE_SIZE;
  const right = left + TILE_SIZE;
  const bottom = top + TILE_SIZE;
  if (player.x + PLAYER_HALF_SIZE > left && player.x - PLAYER_HALF_SIZE < right
    && player.y + PLAYER_HALF_SIZE > top && player.y - PLAYER_HALF_SIZE < bottom) return true;
  return enemies.some(({ point, radius, hp }) => {
    const dx = Math.max(left - point.x, 0, point.x - right);
    const dy = Math.max(top - point.y, 0, point.y - bottom);
    return hp > 0 && dx ** 2 + dy ** 2 < radius ** 2;
  });
}

type TowerShot = { from: Point; to: Point; id: number; distanceSquared: number };

export class R1Armory {
  private readonly transactions = {
    mining: 0, kills: 0, refunds: 0, spending: 0, production: 0, supplies: 0,
    baseSpending: 0, researchSpending: 0,
  };
  private readonly soilHits = { 1: 0, 2: 0, 3: 0 };
  private readonly soilBreaks = { 1: 0, 2: 0, 3: 0 };
  private readonly soilBreakTimes: Partial<Record<Tier, number>> = {};
  private readonly tierFour = { hits: 0, breaks: 0, firstBreakAt: undefined as number | undefined };
  private readonly rewarded = new Set<number>();
  private readonly readyAt = new Map<number, number>();
  private readonly redeployAt = new Map<number, number>();
  private readonly pendingSalvage = new Map<string, GridPosition>();
  private readonly traces: R1Shot[] = [];
  private towerCoverage?: { key: number; revision: number; range: number; sectors: readonly (readonly Point[])[] };
  private fullBuild?: FullBuild;
  private extraction = 0;

  pistolFires = 0;
  smgFires = 0;
  firstSmgAt?: number;
  firstBaseAt?: number;
  towerHits = 0;
  firstTowerHitAt?: number;
  firstMiningAt?: number;
  firstTowerAt?: number;
  firstWallAt?: number;
  firstEnemyHitAt?: number;
  firstCampHitAt?: number;

  private readonly map: TerrainMap;

  readonly progression?: R2Progression;
  readonly weapons: R2Weapons;

  constructor(map: TerrainMap, progression?: R2Progression, weapons = new R2Weapons()) {
    this.map = map;
    this.progression = progression;
    this.weapons = weapons;
  }

  attachFullBuild(build: FullBuild): void { this.fullBuild = build; }

  get ammo(): number { return this.weapons.ammo; }
  get reloadUntil(): number { return this.weapons.reloadUntil; }
  get shotsFired(): number { return this.pistolFires + this.smgFires; }

  creditProduction(amount: number): void { this.transactions.production += amount; }
  creditSupplies(amount: number): void { this.transactions.supplies += amount; }
  payResearch(amount: number): void {
    this.transactions.researchSpending += amount;
    this.transactions.spending += amount;
  }

  get gold(): number {
    const { mining, kills, refunds, spending, production, supplies } = this.transactions;
    return mining + kills + refunds + production + supplies + this.extraction - spending;
  }

  get ledger(): Readonly<typeof this.transactions & { extraction?: number }> {
    return this.fullBuild ? { ...this.transactions, extraction: this.extraction } : this.transactions;
  }

  get shots(): readonly R1Shot[] { return this.traces; }
  get soilDamage(): number { return this.weapons.weapon.soilDamage + (this.progression?.effects.soilDamageBonus ?? 0); }
  soilDamageAt(cell?: GridPosition): number { return this.soilDamage + (cell ? this.fullBuild?.miningBonus(cell) ?? 0 : 0); }
  get soilHitsByTier(): Readonly<Record<Tier, number> & Partial<Record<4, number>>> {
    return this.fullBuild ? { ...this.soilHits, 4: this.tierFour.hits } : { ...this.soilHits };
  }
  get soilBreaksByTier(): Readonly<Record<Tier, number> & Partial<Record<4, number>>> {
    return this.fullBuild ? { ...this.soilBreaks, 4: this.tierFour.breaks } : { ...this.soilBreaks };
  }
  get firstSoilBreakAt(): Readonly<Partial<Record<Tier | 4, number>>> {
    return this.tierFour.firstBreakAt === undefined ? { ...this.soilBreakTimes }
      : { ...this.soilBreakTimes, 4: this.tierFour.firstBreakAt };
  }

  placement(kind: R1Placement, target: GridPosition, player: Point, visible: boolean,
    enemies: readonly R1Body[]): string | undefined {
    if (this.fullBuild?.dragging) return "dragging-card";
    if (!this.map.isInside(target)) return "out-of-bounds";
    if (!visible) return "not-visible";
    const current = worldToCell(player.x, player.y);
    const distance = Math.max(Math.abs(current.col - target.col), Math.abs(current.row - target.row));
    if (kind === "salvage") {
      const tower = this.map.getBuilding(target);
      if (!tower || (!this.map.isMountedTower(tower) && !this.map.isGroundTower(tower) && !this.map.isBase(tower))) return "no-tower";
      if (tower.dismantlesAt !== undefined) return "dismantling";
      return distance < 1 || distance > R1.salvage.reach ? "too-far" : undefined;
    }
    if (kind === "base" && !this.progression) return "invalid-terrain";
    if (kind === "wall" && distance !== 1) return "too-far";
    const buildingKind = kind === "base" ? "technology" : kind;
    if (this.map.getBuilding(target) || this.fullBuild?.moduleAt(target)) return "occupied";
    if (!this.map.canPlaceBuilding(buildingKind, target)) return "invalid-terrain";
    if (kind !== "wall" && this.redeployAt.has(this.cellKey(target))) return "redeploying";
    if (tileContainsBodies(target, player, enemies)) return "occupied";
    return this.gold < (kind === "base" ? R2.base.cost : R1[kind].cost) ? "insufficient-gold" : undefined;
  }

  build(kind: R1Placement, target: GridPosition, player: Point, visible: boolean,
    enemies: readonly R1Body[], now: number): string | undefined {
    const denial = this.placement(kind, target, player, visible, enemies);
    if (denial) return denial;

    if (kind === "salvage") {
      const tower = this.map.getBuilding(target);
      if (!tower) return "no-tower";
      const due = now + R1.salvage.durationMs;
      const marked = this.map.isBase(tower)
        ? this.map.markBaseDismantling(target, tower.id, due)
        : this.map.markTowerDismantling(target, tower.id, due);
      if (!marked) return "invalid-terrain";
      this.pendingSalvage.set(marked.id, marked.cell);
      return;
    }

    const definition = kind === "base" ? R2.base : R1[kind];
    const building = this.map.placeBuilding(kind === "base" ? "technology" : kind, target, definition.hp);
    if (!building) return "invalid-terrain";
    this.transactions.spending += definition.cost;
    if (kind === "tower") {
      const due = now + (this.progression?.effects.towerIntervalMs ?? R1.tower.intervalMs);
      if (this.fullBuild) this.fullBuild.onBuilt(building, due);
      else {
        const key = this.cellKey(target);
        this.readyAt.set(key, Math.max(this.readyAt.get(key) ?? 0, due));
      }
      this.firstTowerAt ??= now;
    } else if (kind === "base") {
      this.transactions.baseSpending += definition.cost;
      this.firstBaseAt ??= now;
    } else {
      this.firstWallAt ??= now;
    }
  }

  advance(now: number): void {
    this.weapons.advance(now);
    this.fullBuild?.advance(now);
    while (this.traces.length && now - this.traces[0].at > SHOT_LIFETIME_MS) this.traces.shift();

    for (const [key, due] of this.redeployAt) {
      if (due <= now) this.redeployAt.delete(key);
    }
  }

  /** Resolve refunds after enemy contact in the same simulation step. */
  settleSalvage(now: number, onRemoved?: (id: string) => void): void {
    for (const [id, cell] of this.pendingSalvage) {
      const tower = this.map.getBuilding(cell);
      const due = tower?.id === id ? tower.dismantlesAt : undefined;
      if (due !== undefined && now < due) continue;
      this.pendingSalvage.delete(id);
      if (!tower || due === undefined || !this.map.removeBuilding(cell, id)) continue;
      this.transactions.refunds += this.map.isBase(tower) ? R2.base.refund : R1.salvage.refund;
      const key = this.cellKey(cell);
      const redeploy = due + R1.salvage.redeployMs;
      if (redeploy > now) this.redeployAt.set(key, redeploy);
      if (this.fullBuild) this.fullBuild.onSalvaged(id, cell, redeploy);
      else this.readyAt.set(key, Math.max(this.readyAt.get(key) ?? 0, redeploy));
      onRemoved?.(id);
    }
  }

  cancelSalvage(): void {
    for (const [id, cell] of this.pendingSalvage) {
      const building = this.map.getBuilding(cell);
      if (building && this.map.isBase(building)) this.map.cancelBaseDismantling(cell, id);
      else this.map.cancelTowerDismantling(cell, id);
    }
    this.pendingSalvage.clear();
  }

  reload(now: number): void {
    this.weapons.reload(now);
  }

  creditKill(id: number): void {
    if (this.rewarded.has(id)) return;
    this.rewarded.add(id);
    this.transactions.kills += R1.economy.killGold + (this.progression?.effects.killBonus ?? 0);
  }

  pistolPreview(origin: Point, aim: Point): Point | undefined {
    const end = rayEndpoint(origin, aim, this.weapons.weapon.range);
    if (!end) return;
    const { impact } = this.tracePlayerShot(origin, end, []);
    return impact ? pointAlong(origin, end, impact.progress) : end;
  }

  aimedSoil(origin: Point, aim: Point, enemies: readonly R1Body[]): GridPosition | undefined {
    const end = rayEndpoint(origin, aim, this.weapons.weapon.range);
    if (!end) return;
    const { impact, enemy } = this.tracePlayerShot(origin, end, enemies);
    if (enemy || !impact || this.map.getProjectileDamageFailure(impact.cell, this.projectileSoilLevel)) return;
    return impact.cell;
  }

  private get projectileSoilLevel(): number | "any-tier" {
    return this.progression ? "any-tier" : R1.pistol.terrainLevel;
  }

  private tracePlayerShot(origin: Point, end: Point, enemies: readonly R1Body[]) {
    const impact = traceTowerRay(this.map, toTiles(origin), toTiles(end), false, true, true);
    return { impact, enemy: firstEnemy(origin, end, enemies, impact?.progress ?? Infinity) };
  }

  provocationAt(origin: Point, aim: Point, bodies: readonly R1Body[], camp: GridPosition): GridPosition | undefined {
    const end = rayEndpoint(origin, aim, this.weapons.weapon.range);
    if (!end) return;
    const { impact, enemy } = this.tracePlayerShot(origin, end, bodies);
    if (enemy) return enemy.body.passive ? worldToCell(enemy.body.point.x, enemy.body.point.y) : undefined;
    if (impact && sameCell(impact.cell, camp)) return camp;
  }

  fire(now: number, origin: Point, aim: Point, targets: R1Targets): void {
    if (this.fullBuild?.dragging) return;
    this.advance(now);
    const weapon = this.weapons.weapon;
    const end = rayEndpoint(origin, aim, weapon.range);
    if (!end || !this.weapons.fire(now)) return;
    const source = this.weapons.slot === 2 ? "smg" : "pistol";
    if (source === "smg") {
      this.smgFires += 1;
      this.firstSmgAt ??= now;
    } else this.pistolFires += 1;

    const { impact, enemy } = this.tracePlayerShot(origin, end, targets.enemies);
    if (enemy) {
      this.record(source, "enemy", origin, pointAlong(origin, end, enemy.progress), now);
      this.firstEnemyHitAt ??= now;
      const killed = targets.hitEnemy(enemy.body.id, weapon.damage, now, "player", origin);
      if (killed === true) this.fullBuild?.playerKill(enemy.body.id, now, targets.healPlayer?.bind(targets));
      return;
    }
    if (!impact) {
      this.record(source, "miss", origin, end, now);
      return;
    }

    const contact = pointAlong(origin, end, impact.progress);
    if (targets.camp.hp > 0 && sameCell(impact.cell, targets.camp.cell)) {
      this.record(source, "camp", origin, contact, now);
      this.firstCampHitAt ??= now;
      targets.hitCamp(weapon.damage, now, origin);
      return;
    }

    const tier = this.map.getCell(impact.cell)?.terrainLevel;
    const soil = this.map.applyProjectileDamage(impact.cell, this.soilDamageAt(impact.cell), this.projectileSoilLevel);
    if (soil.effective && (tier === 1 || tier === 2 || tier === 3)) {
      this.soilHits[tier] += 1;
      if (soil.cleared) {
        this.soilBreaks[tier] += 1;
        this.soilBreakTimes[tier] ??= now;
        const reward = this.progression ? R2.tiers[tier].reward : R1.economy.soilGold;
        this.transactions.mining += reward + (this.progression?.effects.miningBonus ?? 0);
        this.firstMiningAt ??= now;
      }
    }
    if (this.fullBuild && soil.effective && tier === 4) {
      this.tierFour.hits += 1;
      if (soil.cleared) {
        this.tierFour.breaks += 1;
        this.tierFour.firstBreakAt ??= now;
        this.transactions.mining += this.fullBuild.tierFourReward + (this.progression?.effects.miningBonus ?? 0);
        this.firstMiningAt ??= now;
      }
    }
    this.record(source, soil.effective ? "soil" : "blocked", origin, contact, now);
  }

  towerOrigins(cell: GridPosition): readonly TowerFiringOrigin[] {
    return this.firingPoints(cell).map(({ origin, normal }) => ({ origin: toWorld(origin), normal }));
  }

  towerPreview(cell: GridPosition): readonly (readonly Point[])[] {
    const key = this.cellKey(cell);
    const range = this.fullBuild?.towerRangeAt(cell) ?? this.progression?.effects.towerRange ?? R1.tower.range;
    if (range === 0) return [];
    if (this.towerCoverage?.key === key && this.towerCoverage.revision === this.map.revision && this.towerCoverage.range === range) {
      return this.towerCoverage.sectors;
    }
    const sectors = this.firingPoints(cell).map((muzzle) =>
      terrainTowerCoverage(this.map, muzzle, range / TILE_SIZE).map(toWorld)).filter((sector) => sector.length > 1);
    this.towerCoverage = { key, revision: this.map.revision, range, sectors };
    return sectors;
  }

  stepTowers(now: number, targets: R1Targets): void {
    if (this.fullBuild) {
      const build = this.fullBuild;
      build.advanceCombat(now, targets);
      for (const tower of this.map.getBuildings()) {
        if ((!this.map.isMountedTower(tower) && !this.map.isGroundTower(tower)) || tower.dismantlesAt !== undefined) continue;
        const effect = build.stepTower(tower, this.towerOrigins(tower.cell), targets, now);
        if (!effect) continue;
        if (effect.extractedGold !== undefined) {
          this.extraction += effect.extractedGold;
          continue;
        }
        this.towerHits += effect.hitIds.length;
        this.firstTowerHitAt ??= now;
        this.record("tower", "enemy", effect.from, effect.to, now);
      }
      return;
    }
    const effects = this.progression?.effects;
    for (const tower of this.map.getBuildings()) {
      if ((!this.map.isMountedTower(tower) && !this.map.isGroundTower(tower)) || tower.dismantlesAt !== undefined) continue;
      const key = this.cellKey(tower.cell);
      if (now < (this.readyAt.get(key) ?? 0)) continue;
      const shot = this.aimTower(tower.cell, targets.enemies.filter(body => !body.passive), effects?.towerRange ?? R1.tower.range);
      if (!shot) continue;
      this.readyAt.set(key, now + (effects?.towerIntervalMs ?? R1.tower.intervalMs));
      this.towerHits += 1;
      this.firstTowerHitAt ??= now;
      this.record("tower", "enemy", shot.from, shot.to, now);
      targets.hitEnemy(shot.id, effects?.towerDamage ?? R1.tower.damage, now, "tower", shot.from);
    }
  }

  private firingPoints(cell: GridPosition): readonly TowerFiringOrigin[] {
    const support = this.map.towerSupportAt(cell);
    if (support === "soil") return terrainTowerMuzzles(this.map, cell);
    if (support === "ground" && this.map.towerPlacement === "dual") {
      return [{ origin: toTiles(cellCenter(cell)) }];
    }
    return [];
  }

  private aimTower(cell: GridPosition, enemies: readonly R1Body[], range: number): TowerShot | undefined {
    let nearest: TowerShot | undefined;
    const muzzles = this.firingPoints(cell);
    for (const muzzle of muzzles) {
      const from = toWorld(muzzle.origin);
      for (const target of enemies) {
        if (target.hp <= 0) continue;
        const dx = target.point.x - from.x;
        const dy = target.point.y - from.y;
        if (muzzle.normal && dx * muzzle.normal.x + dy * muzzle.normal.y <= EPSILON) continue;
        const distance = Math.hypot(dx, dy);
        if (distance > range + target.radius + EPSILON) continue;
        const reach = Math.min(range, Math.max(0, distance - target.radius));
        const distanceSquared = reach ** 2;
        if (nearest && (distanceSquared > nearest.distanceSquared + EPSILON
          || (Math.abs(distanceSquared - nearest.distanceSquared) <= EPSILON && target.id >= nearest.id))) continue;
        const to = reach === 0 ? from : { x: from.x + dx * reach / distance, y: from.y + dy * reach / distance };
        if (traceTowerRay(this.map, muzzle.origin, toTiles(to), true, true)) continue;
        // The nearest unobstructed body entry across the legal barrels is the first hit.
        nearest = { from, to, id: target.id, distanceSquared };
      }
    }
    if (!nearest) return;
    const first = firstEnemy(nearest.from, nearest.to, enemies, Infinity);
    return first ? { ...nearest, id: first.body.id, to: pointAlong(nearest.from, nearest.to, first.progress) } : nearest;
  }

  private cellKey({ col, row }: GridPosition): number { return row * this.map.columns + col; }

  private record(source: R1Shot["source"], hit: R1Shot["hit"], from: Point, to: Point, now: number): void {
    this.traces.push({ from, to, source, hit, at: now });
  }
}
