import { FULL_THREATS, FULL_WORLD } from "./full-world.ts";
import type {
  FullBossSite, FullEventSite, FullPickupSite, FullThreatId, FullWorld, FullWorldElementId,
} from "./full-world.ts";
import { cellCenter, PLAYER_HALF_SIZE, TILE_SIZE, worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import type { BlueprintId } from "./r2-config.ts";
import { BLUEPRINT_IDS, R2 } from "./r2-config.ts";
import type { R1CampDestroyed, R1Enemies } from "./r1-enemies.ts";
import type { R1Body } from "./r1-types.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";
import { traceTowerRay } from "./tower-attack.ts";

export const FULL_BOSS_ID = Number.MAX_SAFE_INTEGER;
export const FULL_BOSS = {
  id: "boss.warden", title: "title.warden", radius: 11, interactionRadius: 36,
  activationMs: 1_200, tellMs: 1_000,
  threats: {
    "threat.base": { hp: 585, sweepDamage: 3, pulseDamage: 2, buildingDamage: 7, gold: 85, waves: 3, perWave: 2 },
    "threat.high": { hp: 790, sweepDamage: 4, pulseDamage: 3, buildingDamage: 9, gold: 125, waves: 4, perWave: 3 },
  },
  stages: {
    1: { intervalMs: 3_600, sweepWidth: 16, sweepReach: 156, pulseRadius: 77 },
    2: { intervalMs: 2_700, sweepWidth: 21, sweepReach: 161, pulseRadius: 96 },
  },
} as const;

const CACHE_REWARDS = { missingBlueprint: 12, blueprintsComplete: 35, elementFragments: 2, elementGold: 45 };

type Visibility = (cell: GridPosition) => boolean;
type HitPlayer = (damage: number, at: number) => void;

export type FullEventReward =
  | { readonly sourceId: string; readonly kind: "blueprint"; readonly blueprintId: BlueprintId; readonly gold: number }
  | { readonly sourceId: string; readonly kind: "fragment"; readonly element: FullWorldElementId;
      readonly count: number; readonly gold: number }
  | { readonly sourceId: string; readonly kind: "supplies"; readonly gold: number }
  | { readonly sourceId: string; readonly kind: "boss"; readonly title: typeof FULL_BOSS.title;
      readonly bossId: typeof FULL_BOSS.id; readonly gold: number };

interface Rewards {
  readonly knownBlueprints: () => readonly BlueprintId[];
  readonly receive: (reward: FullEventReward) => void;
}

export type FullInteraction = (FullPickupSite | FullEventSite) & {
  readonly ready: boolean;
  readonly reason?: "guarded" | "boss-active" | "crowded";
};

type BossPhase = "dormant" | "activating" | "fighting" | "defeated" | "lost";

interface Boss {
  readonly site: FullBossSite;
  readonly point: Point;
  readonly maxHp: number;
  hp: number;
  phase: BossPhase;
  stage: 1 | 2;
  activatesAt?: number;
  fightingAt?: number;
  hitAt?: number;
  stageChangedAt?: number;
  defeatedAt?: number;
  reinforcements: number;
  reinforcementWaves: number;
}

export interface FullBossTell {
  readonly kind: "sweep" | "pulse";
  readonly startsAt: number;
  readonly resolvesAt: number;
  readonly cells: readonly GridPosition[];
  readonly from: Point;
  readonly to?: Point;
  readonly gates: readonly GridPosition[];
}

interface BossAttack {
  readonly tell: FullBossTell;
  readonly stage: Boss["stage"];
  readonly revision: number;
}

interface BossStats {
  sweeps: number;
  pulses: number;
  playerHits: number;
  buildingHits: number;
  buildingDamage: number;
}

function sameCell(a: GridPosition, b: GridPosition): boolean {
  return a.col === b.col && a.row === b.row;
}

function toTiles(point: Point): Point {
  return { x: point.x / TILE_SIZE, y: point.y / TILE_SIZE };
}

function pointDistance(a: Point, b: Point): number {
  return Math.hypot(a.x - b.x, a.y - b.y);
}

/** Run-local, single-claim interactions and Warden combat. */
export class FullEvents {
  private readonly claimed = new Set<string>();
  private readonly earned: FullEventReward[] = [];
  private readonly warden: Boss;
  private readonly rules: typeof FULL_BOSS.threats[FullThreatId];
  private attack?: BossAttack;
  private nextAttackAt = Infinity;
  private nextKind: FullBossTell["kind"] = "sweep";
  readonly bossStats: BossStats = { sweeps: 0, pulses: 0, playerHits: 0, buildingHits: 0, buildingDamage: 0 };

  private readonly field: FullWorld;
  private readonly forces: R1Enemies;
  private readonly rewards: Rewards;

  constructor(field: FullWorld, forces: R1Enemies, rewards: Rewards) {
    this.field = field;
    this.forces = forces;
    this.rewards = rewards;
    const site = field.events.find((event): event is FullBossSite => event.kind === "boss");
    if (!site) throw new Error("The full-layout recipe requires a Warden arena");
    this.rules = FULL_BOSS.threats[field.threat];
    this.warden = {
      site, point: cellCenter(site.lair), maxHp: this.rules.hp, hp: this.rules.hp,
      phase: "dormant", stage: 1, reinforcements: 0, reinforcementWaves: 0,
    };
  }

  get boss(): Readonly<Boss> { return this.warden; }
  get claims(): readonly FullEventReward[] { return this.earned; }
  get tell(): FullBossTell | undefined { return this.attack?.tell; }
  get pickups(): readonly FullPickupSite[] {
    return this.field.pickups.filter(({ id, cell }) => !this.claimed.has(id) && this.field.map.isActive(cell));
  }
  get sites(): readonly FullEventSite[] {
    return this.field.events.filter(({ id, cell, kind }) => this.field.map.isActive(cell)
      && (kind === "boss" ? this.warden.phase !== "lost" : !this.claimed.has(id)));
  }
  get bossBody(): R1Body | undefined {
    const { point, phase, hp, maxHp, hitAt, site } = this.warden;
    if (phase !== "fighting" || !this.field.map.isActive(site.lair)) return;
    return { id: FULL_BOSS_ID, point, hp, maxHp, hitAt, radius: FULL_BOSS.radius, kind: "heavy", role: "boss", threat: 4 };
  }

  isClaimed(sourceId: string): boolean { return this.claimed.has(sourceId); }

  interaction(_now: number, player: Point, isVisible: Visibility): FullInteraction | undefined {
    if (!this.field.map.isActive(worldToCell(player.x, player.y))) return;
    let interaction: FullInteraction | undefined;
    let closest = Infinity;
    for (const site of [...this.pickups, ...this.sites]) {
      if (!isVisible(site.cell)) continue;
      const center = cellCenter(site.cell);
      const gap = pointDistance(player, center);
      if (gap >= closest || gap > (site.kind === "boss" ? FULL_BOSS.interactionRadius : R2.pickup.radius)) continue;
      if (traceTowerRay(this.field.map, toTiles(player), toTiles(center), false)) continue;
      const reason = this.blocker(site);
      closest = gap;
      interaction = { ...site, ready: reason === undefined, reason };
    }
    return interaction;
  }

  interact(now: number, player: Point, isVisible: Visibility): boolean {
    const site = this.interaction(now, player, isVisible);
    if (!site?.ready) return false;
    if (site.kind === "boss") {
      this.warden.phase = "activating";
      this.warden.activatesAt = now + FULL_BOSS.activationMs;
      return true;
    }
    this.grant(this.rewardFor(site));
    return true;
  }

  step(now: number, player: Point, hitPlayer: HitPlayer): void {
    this.discardInvalidTerrain();
    if (this.warden.phase === "activating" && now >= (this.warden.activatesAt ?? Infinity) && this.forces.canDeployBoss()) {
      this.warden.phase = "fighting";
      this.warden.fightingAt = now;
      this.nextAttackAt = now + 450;
      this.forces.setBossBody(this.bossBody);
    }
    if (this.warden.phase !== "fighting") return;

    const attack = this.attack;
    if (attack && attack.revision !== this.field.map.revision) {
      this.attack = this.withCurrentTerrain(attack);
    }
    if (this.attack && now >= this.attack.tell.resolvesAt) {
      this.resolve(this.attack.tell, player, hitPlayer);
      this.attack = undefined;
    }
    if (this.attack || now < this.nextAttackAt) return;
    const target = this.aimAt(player);
    if (target) this.prepareAttack(now, target);
    else this.nextAttackAt = now + 250;
  }

  hitBoss(id: number, damage: number, at: number): boolean {
    if (id !== FULL_BOSS_ID || !this.bossBody || !Number.isFinite(damage) || damage <= 0) return false;
    const boss = this.warden;
    boss.hp = Math.max(0, Math.round((boss.hp - damage) * 1000) / 1000);
    boss.hitAt = at;
    if (boss.hp <= 0) {
      boss.phase = "defeated";
      boss.defeatedAt = at;
      this.attack = undefined;
      this.forces.setBossBody(undefined);
      this.grant({ sourceId: boss.site.id, kind: "boss", title: FULL_BOSS.title, bossId: FULL_BOSS.id, gold: this.rules.gold });
      return true;
    }
    if (boss.stage === 1 && boss.hp <= boss.maxHp / 2) {
      boss.stage = 2;
      boss.stageChangedAt = at;
    }
    return false;
  }

  discardInvalidTerrain(): void {
    const boss = this.warden;
    if (this.field.map.isActive(boss.site.lair)) return;
    if (boss.phase !== "defeated") boss.phase = "lost";
    this.attack = undefined;
    this.forces.setBossBody(undefined);
  }

  private blocker(site: FullPickupSite | FullEventSite): FullInteraction["reason"] {
    if (site.kind === "weapon-cache" || site.kind === "element-cache") {
      return this.forces.siteGuarded(site.id) ? "guarded" : undefined;
    }
    if (site.kind !== "boss") return;
    if (this.warden.phase !== "dormant") return "boss-active";
    if (!this.forces.canDeployBoss()) return "crowded";
  }

  private rewardFor(site: Exclude<FullPickupSite | FullEventSite, FullBossSite>): FullEventReward {
    const sourceId = site.id;
    const eventBonus = FULL_THREATS[this.field.threat].eventBonus;
    if (site.kind === "blueprint") return { sourceId, kind: "blueprint", blueprintId: site.blueprintId, gold: site.bonus };
    if (site.kind === "fragment") {
      return { sourceId, kind: "fragment", element: site.element, count: site.count, gold: site.bonus };
    }
    if (site.kind === "element-cache") {
      return {
        sourceId, kind: "fragment", element: site.element, count: CACHE_REWARDS.elementFragments,
        gold: CACHE_REWARDS.elementGold + eventBonus,
      };
    }
    const known = new Set(this.rewards.knownBlueprints());
    const missing = BLUEPRINT_IDS.find((id) => !known.has(id));
    return missing
      ? { sourceId, kind: "blueprint", blueprintId: missing, gold: CACHE_REWARDS.missingBlueprint + eventBonus }
      : { sourceId, kind: "supplies", gold: CACHE_REWARDS.blueprintsComplete + eventBonus };
  }

  private grant(reward: FullEventReward): void {
    if (this.claimed.has(reward.sourceId)) return;
    this.claimed.add(reward.sourceId);
    this.earned.push(Object.freeze(reward));
    this.rewards.receive(reward);
  }

  private insideArena(cell: GridPosition): boolean {
    const { left, right, top, bottom } = this.warden.site.arena;
    return cell.col >= left && cell.col <= right && cell.row >= top && cell.row <= bottom;
  }

  private exposed(cell: GridPosition): boolean {
    const tile = this.field.map.getCell(cell);
    if (tile?.terrain !== "empty") return false;
    const impact = traceTowerRay(this.field.map, toTiles(this.warden.point), toTiles(cellCenter(cell)), false);
    return !impact || (impact.blocker === "BLOCKED_BY_FRIENDLY_WALL" && sameCell(impact.cell, cell));
  }

  private aimAt(player: Point): Point | undefined {
    const cell = worldToCell(player.x, player.y);
    if (this.insideArena(cell) && this.field.map.isWalkable(cell)) return cellCenter(cell);
    let closest = Infinity;
    let target: Point | undefined;
    for (const building of this.field.map.getBuildings()) {
      if (!this.insideArena(building.cell) || !this.exposed(building.cell)) continue;
      const point = cellCenter(building.cell);
      const gap = pointDistance(point, this.warden.point);
      if (gap >= closest) continue;
      target = point;
      closest = gap;
    }
    return target;
  }

  private prepareAttack(now: number, target: Point): void {
    const { stage, point, site, reinforcementWaves } = this.warden;
    const kind = this.nextKind;
    const rules = FULL_BOSS.stages[stage];
    const dx = target.x - point.x;
    const dy = target.y - point.y;
    const gap = Math.hypot(dx, dy);
    const to = kind === "sweep" ? {
      x: point.x + (gap > 0 ? dx / gap : 0) * rules.sweepReach,
      y: point.y + (gap > 0 ? dy / gap : 1) * rules.sweepReach,
    } : undefined;
    const gates = kind === "pulse" && reinforcementWaves < this.rules.waves ? site.reinforcements : [];
    this.attack = this.withCurrentTerrain({
      tell: { kind, startsAt: now, resolvesAt: now + FULL_BOSS.tellMs, cells: [], from: point, to, gates },
      stage,
      revision: this.field.map.revision,
    });
    this.nextKind = kind === "sweep" ? "pulse" : "sweep";
    this.nextAttackAt = now + rules.intervalMs;
  }

  private withCurrentTerrain(attack: BossAttack): BossAttack {
    const { tell, stage } = attack;
    const { from, to } = tell;
    const { sweepWidth, sweepReach, pulseRadius } = FULL_BOSS.stages[stage];
    const directionX = to ? (to.x - from.x) / sweepReach : 0;
    const directionY = to ? (to.y - from.y) / sweepReach : 0;
    const { left, right, top, bottom } = this.warden.site.arena;
    const cells: GridPosition[] = [];
    for (let row = top; row <= bottom; row += 1) {
      for (let col = left; col <= right; col += 1) {
        const cell = { col, row };
        const center = cellCenter(cell);
        const dx = center.x - from.x;
        const dy = center.y - from.y;
        const forward = dx * directionX + dy * directionY;
        const side = Math.abs(dy * directionX - dx * directionY);
        const inShape = tell.kind === "sweep"
          ? forward >= 0 && forward <= sweepReach && side <= sweepWidth
          : Math.hypot(dx, dy) <= pulseRadius;
        if (inShape && this.exposed(cell)) cells.push(cell);
      }
    }
    return {
      tell: { ...tell, cells, gates: tell.gates.filter((gate) => this.field.map.isWalkable(gate)) },
      stage, revision: this.field.map.revision,
    };
  }

  private resolve(tell: FullBossTell, player: Point, hitPlayer: HitPlayer): void {
    const { kind, cells, resolvesAt, gates } = tell;
    if (kind === "sweep") this.bossStats.sweeps += 1;
    else this.bossStats.pulses += 1;
    const playerCell = worldToCell(player.x, player.y);
    if (cells.some((cell) => sameCell(cell, playerCell))) {
      hitPlayer(kind === "sweep" ? this.rules.sweepDamage : this.rules.pulseDamage, resolvesAt);
      this.bossStats.playerHits += 1;
    }
    for (const cell of cells) {
      const building = this.field.map.getBuilding(cell);
      if (!building) continue;
      const damage = kind === "sweep" ? this.rules.buildingDamage : this.rules.buildingDamage - 2;
      const impact = building.kind === "wall"
        ? this.field.map.impactWall(cell, building.id, this.forces.wallDamageAt(tell.from, resolvesAt, damage))
        : this.field.map.damageBuilding(cell, building.id, damage);
      if (!impact) continue;
      this.bossStats.buildingHits += 1;
      this.bossStats.buildingDamage += impact.damage;
    }
    if (!gates.length) return;
    let spawned = 0;
    for (let index = 0; index < this.rules.perWave; index += 1) {
      const entry = gates[index % gates.length];
      const lair = this.warden.site.lair;
      const route = [entry, { col: entry.col, row: lair.row }, { col: lair.col, row: entry.row }];
      if (this.forces.spawnReinforcement({ id: FULL_BOSS.id, tier: 4, entry, route }, resolvesAt, player)) spawned += 1;
    }
    if (spawned) this.warden.reinforcementWaves += 1;
    this.warden.reinforcements += spawned;
  }
}

export const FULL_COLLAPSE_WARNING_MS = 12_000;

export class FullCollapse {
  readonly rowsPerSecond: number;
  private event?: R1CampDestroyed;
  private readonly map: TerrainMap;

  constructor(map: TerrainMap, threat: FullThreatId) {
    this.map = map;
    this.rowsPerSecond = FULL_THREATS[threat].collapseRowsPerSecond;
  }

  get startedAt(): number | undefined { return this.event?.at; }
  get startsAt(): number | undefined {
    return this.event ? this.event.at + FULL_COLLAPSE_WARNING_MS : undefined;
  }
  get frontier(): number { return this.map.firstInvalidRow; }

  start(event: R1CampDestroyed): boolean {
    if (this.event) return false;
    this.event = event;
    return true;
  }

  advance(now: number): boolean {
    const startsAt = this.startsAt;
    if (startsAt === undefined || !Number.isFinite(now) || now < startsAt) return false;
    const covered = Math.floor((now - startsAt) / 1_000 * this.rowsPerSecond) + 1;
    return this.map.invalidateRowsFrom(Math.max(0, this.map.rows - covered));
  }

  deadlineAt(row = FULL_WORLD.extraction.row): number | undefined {
    const startsAt = this.startsAt;
    if (startsAt === undefined || !Number.isInteger(row) || row < 0 || row >= this.map.rows) return;
    return startsAt + (this.map.rows - 1 - row) / this.rowsPerSecond * 1_000;
  }

  contains(player: Point): boolean {
    return this.event !== undefined && player.y + PLAYER_HALF_SIZE > this.frontier * TILE_SIZE;
  }
}
