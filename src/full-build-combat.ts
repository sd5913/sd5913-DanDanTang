import { FULL_BUILD } from "./full-build-config.ts";
import type { FullRecipeId, FullTowerFormId } from "./full-build-config.ts";
import type { FullBuildResearch } from "./full-build-research.ts";
import { cellCenter, TILE_SIZE, worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import { circleContact, EPSILON, pointAlong, rayEndpoint, toTiles } from "./r1-armory.ts";
import type { R1Targets } from "./r1-armory.ts";
import type { R1Body } from "./r1-types.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";
import type { TowerFiringOrigin } from "./terrain-tower-attack.ts";
import { traceTowerRay } from "./tower-attack.ts";

const EFFECT_LIFETIME_MS = 170;
const EXTRACTION_RECHECK_MS = 150;

export interface FullTowerStats {
  readonly damage: number;
  readonly intervalMs: number;
  readonly range: number;
  readonly coverage: number;
  readonly flareProjection: number;
  readonly flareRadius: number;
  readonly flareDurationMs: number;
  readonly flareCooldownMs: number;
  readonly acceptsModules: boolean;
}

export interface FullAttackEffect {
  readonly id: number;
  readonly at: number;
  readonly towerId: string;
  readonly formId: FullTowerFormId;
  readonly from: Point;
  readonly to: Point;
  readonly hitIds: readonly number[];
  readonly area?: { readonly center: Point; readonly radius: number };
  readonly pierced?: boolean;
  readonly extractedGold?: number;
}

export type FullExtractionStatus = "idle" | "extracting" | "exhausted";

interface EnemyStatus {
  fire?: { tickAt: number; until: number };
  slowUntil?: number;
  markUntil?: number;
}

interface FormMetrics {
  attacks: number;
  hits: number;
  kills: number;
  multiHitAttacks: number;
}

type ThreatBody = R1Body & { readonly role?: "boss" | "elite"; readonly source?: string; readonly threat?: number };

interface EnemyAim {
  readonly muzzle: TowerFiringOrigin;
  readonly body: R1Body;
  readonly to: Point;
  readonly distance: number;
  readonly gap: number;
}

interface ExtractionAim {
  readonly key: string;
  readonly to: Point;
  readonly from: Point;
  readonly gap: number;
}

function threat(body: ThreatBody): number {
  return body.threat ?? (body.role === "boss" ? 4 : body.role === "elite" ? 3 : body.kind === "heavy" ? 2 : 1);
}

function compareAim(a: EnemyAim, b: EnemyAim, sniper: boolean): number {
  if (sniper && threat(a.body) !== threat(b.body)) return threat(b.body) - threat(a.body);
  const gap = sniper ? b.distance - a.distance : a.gap - b.gap;
  return Math.abs(gap) > EPSILON ? gap : a.body.id - b.body.id;
}

function bodyAim(muzzle: TowerFiringOrigin, point: Point, radius: number, range: number):
  { readonly to: Point; readonly distance: number; readonly gap: number } | undefined {
  const dx = point.x - muzzle.origin.x;
  const dy = point.y - muzzle.origin.y;
  if (muzzle.normal && dx * muzzle.normal.x + dy * muzzle.normal.y <= EPSILON) return;
  const distance = Math.hypot(dx, dy);
  if (distance > range + radius + EPSILON) return;
  const gap = Math.min(range, Math.max(0, distance - radius));
  const to = gap > 0 ? pointAlong(muzzle.origin, point, gap / distance) : muzzle.origin;
  return { to, distance, gap };
}

function formMetrics(): FormMetrics { return { attacks: 0, hits: 0, kills: 0, multiHitAttacks: 0 }; }

export function fullTowerStats(formId: FullTowerFormId, research: FullBuildResearch,
  recipes: ReadonlySet<FullRecipeId>, highland: boolean): FullTowerStats {
  const attack = research.level("research.tower.attack");
  const speed = research.level("research.tower.speed");
  const range = research.level("research.tower.range");
  const forms = FULL_BUILD.forms;
  const highlandBonus = highland ? FULL_BUILD.terrain.highlandAttackRangeBonusTiles * TILE_SIZE : 0;
  const stats = {
    damage: research.effects.towerDamage, intervalMs: research.effects.towerIntervalMs, range: research.effects.towerRange + highlandBonus,
    coverage: recipes.has("recipe.gold.square") ? FULL_BUILD.modules.area.radiusTiles * TILE_SIZE : 0,
    flareProjection: 0, flareRadius: 0, flareCooldownMs: 0, flareDurationMs: 0,
    acceptsModules: forms[formId].modules,
  };
  switch (formId) {
    case "form.basic": return stats;
    case "form.extractor": {
      const form = forms[formId];
      return { ...stats, damage: 0, intervalMs: form.intervalMs - form.intervalPerLevelMs * speed,
        range: (form.rangeTiles + form.rangePerLevelTiles * range) * TILE_SIZE };
    }
    case "form.lookout": {
      const form = forms[formId];
      return { ...stats, damage: 0, intervalMs: 0, range: 0,
        flareProjection: (form.projectionTiles + form.projectionPerLevelTiles * range) * TILE_SIZE,
        flareRadius: (form.radiusTiles + Math.floor(range / form.levelsPerRadiusTile)) * TILE_SIZE,
        flareCooldownMs: form.cooldownMs, flareDurationMs: form.durationMs };
    }
    default: {
      const form = forms[formId];
      const interval = form.intervalMs - form.intervalPerLevelMs * speed;
      const coverage = formId === "form.shotgun"
        ? (recipes.has("recipe.gold.square") ? FULL_BUILD.modules.area.shotgunRadiusTiles : forms[formId].coverageTiles) * TILE_SIZE
        : stats.coverage;
      return { ...stats, damage: form.damage + form.damagePerLevel * attack,
        intervalMs: formId === "form.gatling" ? Math.max(forms[formId].minIntervalMs, interval) : interval,
        range: (form.rangeTiles + form.rangePerLevelTiles * range) * TILE_SIZE + (formId === "form.shotgun" ? 0 : highlandBonus), coverage };
    }
  }
}

export class FullBuildCombat {
  readonly #statuses = new Map<number, EnemyStatus>();
  readonly #enemyShares = new Map<number, number>();
  readonly #soilShares = new Map<number, number>();
  readonly #extractionStatus = new Map<string, FullExtractionStatus>();
  readonly #ready = new Map<number, number>();
  readonly #effects: FullAttackEffect[] = [];
  #nextEffect = 1;

  readonly metrics = {
    forms: {
      "form.basic": formMetrics(), "form.shotgun": formMetrics(), "form.extractor": formMetrics(),
      "form.lookout": formMetrics(), "form.gatling": formMetrics(), "form.sniper": formMetrics(),
    } satisfies Record<FullTowerFormId, FormMetrics>,
    extractedShares: 0, extractedGold: 0, fireTicks: 0, woodHeals: 0,
    firstExtractionAt: undefined as number | undefined,
  };

  private readonly map: TerrainMap;
  private readonly research: FullBuildResearch;

  constructor(map: TerrainMap, research: FullBuildResearch) {
    this.map = map;
    this.research = research;
  }

  get effects(): readonly FullAttackEffect[] { return this.#effects; }

  readyAt(cell: GridPosition): number { return this.#ready.get(this.key(cell)) ?? 0; }

  delayAttack(cell: GridPosition, until: number): void {
    const key = this.key(cell);
    this.#ready.set(key, Math.max(this.#ready.get(key) ?? 0, until));
  }

  extractionStatus(id: string): FullExtractionStatus { return this.#extractionStatus.get(id) ?? "idle"; }

  removeTower(id: string): void { this.#extractionStatus.delete(id); }

  status(id: number, now: number): { readonly burning: boolean; readonly slowed: boolean; readonly marked: boolean } {
    const state = this.#statuses.get(id);
    return {
      burning: (state?.fire?.until ?? -Infinity) > now,
      slowed: (state?.slowUntil ?? -Infinity) > now,
      marked: (state?.markUntil ?? -Infinity) > now,
    };
  }

  movementMultiplier(id: number, now: number): number {
    if ((this.#statuses.get(id)?.slowUntil ?? -Infinity) <= now) return 1;
    const { slow, maxSlow } = FULL_BUILD.modules.water;
    return 1 - Math.min(slow, maxSlow);
  }

  playerKill(id: number, now: number, heal?: (amount: number) => void): void {
    if (heal && (this.#statuses.get(id)?.markUntil ?? -Infinity) > now) {
      heal(FULL_BUILD.modules.wood.heal);
      this.metrics.woodHeals += 1;
    }
    this.#statuses.delete(id);
  }

  advance(now: number, targets: R1Targets): void {
    while (this.#effects.length && now - this.#effects[0].at > EFFECT_LIFETIME_MS) this.#effects.shift();
    for (const [key, deadline] of this.#ready) {
      if (deadline <= now) this.#ready.delete(key);
    }
    if (!this.#statuses.size && !this.#enemyShares.size) return;
    const active = new Map(targets.enemies.filter((body) => this.active(body)).map((body) => [body.id, body]));
    for (const id of this.#enemyShares.keys()) {
      if (!active.has(id)) this.#enemyShares.delete(id);
    }
    for (const [id, state] of this.#statuses) {
      if (!active.has(id)) {
        this.#statuses.delete(id);
        continue;
      }
      const fire = state.fire;
      if (fire) {
        while (fire.tickAt <= now && fire.tickAt <= fire.until) {
          fire.tickAt += FULL_BUILD.modules.fire.periodMs;
          this.metrics.fireTicks += 1;
          if (targets.hitEnemy(id, FULL_BUILD.modules.fire.damage, now, "fire") === true) {
            active.delete(id);
            break;
          }
        }
        if (fire.until <= now) state.fire = undefined;
      }
      if (!active.has(id) || (!state.fire && (state.slowUntil ?? 0) <= now && (state.markUntil ?? 0) <= now)) {
        this.#statuses.delete(id);
      }
    }
  }

  step(id: string, cell: GridPosition, formId: FullTowerFormId, recipes: ReadonlySet<FullRecipeId>,
    muzzles: readonly TowerFiringOrigin[], targets: R1Targets, now: number): FullAttackEffect | undefined {
    if (formId === "form.lookout" || now < this.readyAt(cell) || !muzzles.length) return;
    const stats = fullTowerStats(formId, this.research, recipes, this.map.getBiome(cell) === "highland");
    if (formId === "form.extractor") return this.stepExtraction(id, cell, muzzles, stats, targets.enemies, now);

    const aim = this.selectAim(muzzles, targets.enemies, stats.range, formId === "form.sniper");
    if (!aim) return;
    this.delayAttack(cell, now + stats.intervalMs);

    const { area, damage, visibleEnd, pierced } = this.attack(aim, formId, stats, recipes, targets.enemies);
    const metrics = this.metrics.forms[formId];
    metrics.attacks += 1;
    metrics.hits += damage.size;
    if (damage.size > 1) metrics.multiHitAttacks += 1;
    for (const [bodyId, amount] of damage) {
      if (targets.hitEnemy(bodyId, amount, now, "tower", aim.muzzle.origin) === true) {
        this.#statuses.delete(bodyId);
        metrics.kills += 1;
      } else {
        this.applyStatus(bodyId, recipes, now);
      }
    }
    return this.record({
      at: now, towerId: id, formId, from: aim.muzzle.origin, to: visibleEnd,
      hitIds: [...damage.keys()], ...(area ? { area } : {}), ...(pierced ? { pierced } : {}),
    });
  }

  private selectAim(muzzles: readonly TowerFiringOrigin[], enemies: readonly R1Body[], range: number, sniper: boolean):
    EnemyAim | undefined {
    let best: EnemyAim | undefined;
    for (const muzzle of muzzles) {
      for (const body of enemies) {
        if (!this.active(body) || body.passive) continue;
        const aim = bodyAim(muzzle, body.point, body.radius, range);
        if (!aim) continue;
        const candidate = { ...aim, muzzle, body };
        if (best && compareAim(candidate, best, sniper) >= 0) continue;
        if (this.blocked(muzzle.origin, aim.to)) continue;
        best = candidate;
      }
    }
    return best;
  }

  private attack(aim: EnemyAim, formId: FullTowerFormId, stats: FullTowerStats, recipes: ReadonlySet<FullRecipeId>,
    enemies: readonly R1Body[]) {
    const from = aim.muzzle.origin;
    const damage = new Map([[aim.body.id, stats.damage]]);
    const shotgun = formId === "form.shotgun";
    const areaCenter = shotgun ? from : aim.to;
    const area = stats.coverage > 0 ? { center: areaCenter, radius: stats.coverage } : undefined;
    let visibleEnd = aim.to;
    let pierced = false;

    if (recipes.has("recipe.gold.line")) {
      const end = rayEndpoint(from, aim.body.point, stats.range);
      if (end) {
        const impact = this.blocked(from, end);
        const limit = impact?.progress ?? Infinity;
        const primary = circleContact(from, end, aim.body) ?? 0;
        const contacts = enemies.flatMap((body) => {
          if (body.id === aim.body.id || !this.active(body)) return [];
          const contact = circleContact(from, end, body);
          return contact !== undefined && contact >= primary - EPSILON && contact < limit - EPSILON ? [{ body, contact }] : [];
        }).sort((a, b) => a.contact - b.contact || a.body.id - b.body.id);
        const { targets, damageMultiplier } = FULL_BUILD.modules.piercing;
        for (const { body, contact } of contacts.slice(0, targets - 1)) {
          damage.set(body.id, stats.damage * damageMultiplier);
          visibleEnd = pointAlong(from, end, contact);
          pierced = true;
        }
      }
    }

    if (area) {
      const areaMuzzle = shotgun ? aim.muzzle : { origin: area.center };
      const amount = shotgun ? stats.damage : stats.damage * FULL_BUILD.modules.area.damageMultiplier;
      for (const body of enemies) {
        if (!this.active(body) || (damage.get(body.id) ?? 0) >= amount) continue;
        const areaAim = bodyAim(areaMuzzle, body.point, body.radius, area.radius);
        if (areaAim && !this.blocked(area.center, areaAim.to)) damage.set(body.id, amount);
      }
    }
    return { area, damage, visibleEnd, pierced };
  }

  private applyStatus(id: number, recipes: ReadonlySet<FullRecipeId>, now: number): void {
    const appliedFire = recipes.has("recipe.fire");
    const appliedWater = recipes.has("recipe.water");
    const appliedWood = recipes.has("recipe.wood");
    if (!appliedFire && !appliedWater && !appliedWood) return;
    const state = this.#statuses.get(id) ?? {};
    if (appliedFire) {
      const { periodMs, durationMs } = FULL_BUILD.modules.fire;
      state.fire = { tickAt: state.fire?.tickAt ?? now + periodMs, until: now + durationMs };
    }
    if (appliedWater) state.slowUntil = now + FULL_BUILD.modules.water.durationMs;
    if (appliedWood) state.markUntil = now + FULL_BUILD.modules.wood.durationMs;
    this.#statuses.set(id, state);
  }

  private stepExtraction(id: string, cell: GridPosition, muzzles: readonly TowerFiringOrigin[],
    stats: FullTowerStats, enemies: readonly R1Body[], now: number): FullAttackEffect | undefined {
    const form = FULL_BUILD.forms["form.extractor"];
    let foundExhausted = false;
    let best: ExtractionAim | undefined;
    const consider = (candidate: ExtractionAim, used: number) => {
      if (used >= form.shares) foundExhausted = true;
      else if (!best || candidate.gap < best.gap - EPSILON
        || (Math.abs(candidate.gap - best.gap) <= EPSILON && candidate.key < best.key)) best = candidate;
    };

    for (const muzzle of muzzles) {
      for (const body of enemies as readonly ThreatBody[]) {
        if (!this.active(body) || body.passive || body.role === "boss" || threat(body) >= 4 || body.source === "event") continue;
        const aim = bodyAim(muzzle, body.point, body.radius, stats.range);
        if (!aim || this.blocked(muzzle.origin, aim.to)) continue;
        consider({ key: `e${body.id}`, to: aim.to, from: muzzle.origin, gap: aim.gap }, this.#enemyShares.get(body.id) ?? 0);
      }
      const bounds = Math.ceil(stats.range / TILE_SIZE) + 1;
      for (let row = Math.max(0, cell.row - bounds); row <= Math.min(this.map.rows - 1, cell.row + bounds); row += 1) {
        for (let col = Math.max(0, cell.col - bounds); col <= Math.min(this.map.columns - 1, cell.col + bounds); col += 1) {
          const target = { col, row };
          if (this.map.getProjectileDamageFailure(target, "any-tier")) continue;
          const aim = bodyAim(muzzle, cellCenter(target), 0, stats.range);
          if (!aim) continue;
          const impact = this.blocked(muzzle.origin, aim.to);
          if (impact?.cell.col !== col || impact.cell.row !== row) continue;
          const key = this.key(target);
          consider({ key: `s${key}`, to: pointAlong(muzzle.origin, aim.to, impact.progress), from: muzzle.origin,
            gap: aim.gap * impact.progress }, this.#soilShares.get(key) ?? 0);
        }
      }
    }

    if (!best) {
      this.#extractionStatus.set(id, foundExhausted ? "exhausted" : "idle");
      this.delayAttack(cell, now + EXTRACTION_RECHECK_MS);
      return;
    }
    const shares = best.key.startsWith("e") ? this.#enemyShares : this.#soilShares;
    const key = Number(best.key.slice(1));
    shares.set(key, (shares.get(key) ?? 0) + 1);
    const gold = form.goldPerShare * this.research.extractionMultiplier;
    this.delayAttack(cell, now + stats.intervalMs);
    this.#extractionStatus.set(id, "extracting");
    this.metrics.forms["form.extractor"].attacks += 1;
    this.metrics.extractedShares += 1;
    this.metrics.extractedGold += gold;
    this.metrics.firstExtractionAt ??= now;
    return this.record({ at: now, towerId: id, formId: "form.extractor", from: best.from, to: best.to, hitIds: [], extractedGold: gold });
  }

  private active(body: R1Body): boolean {
    return body.hp > 0 && this.map.getCell(worldToCell(body.point.x, body.point.y)) !== undefined;
  }

  private blocked(from: Point, to: Point) { return traceTowerRay(this.map, toTiles(from), toTiles(to), true, true); }

  private key({ col, row }: GridPosition): number { return row * this.map.columns + col; }

  private record(effect: Omit<FullAttackEffect, "id">): FullAttackEffect {
    const recorded = { ...effect, id: this.#nextEffect++ };
    this.#effects.push(recorded);
    return recorded;
  }
}
