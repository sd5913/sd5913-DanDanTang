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
import { boxDistance } from "./enemy-contact.ts";

export const FULL_BOSS_ID = Number.MAX_SAFE_INTEGER;
export const FULL_BOSS = {
  id: "boss.warden", title: "title.warden", radius: 11, interactionRadius: 36,
  activationMs: 1_200, firstAttackMs: 450, tellMs: 1_000,
  position: { noticeRadius: 192, memoryMs: 4_000, thinkMs: 250, blockedMs: 650, steps: 3, speed: 72 },
  threats: {
    "threat.base": { hp: 585, sweepDamage: 3, pulseDamage: 2, buildingDamage: 7, gold: 85, waves: 3, perWave: 2 },
    "threat.high": { hp: 790, sweepDamage: 4, pulseDamage: 3, buildingDamage: 9, gold: 125, waves: 4, perWave: 3 },
  },
  stages: {
    1: { intervalMs: 3_600, sweepWidth: 16, sweepReach: 156, pulseRadius: 77 },
    2: { intervalMs: 2_700, sweepWidth: 21, sweepReach: 161, pulseRadius: 96 },
  },
} as const;

const BOSS_GEOMETRY_EPSILON = 1e-7;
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
  point: Point;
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

type BossTarget = { readonly kind: "player"; readonly cell: GridPosition }
  | { readonly kind: "building"; readonly cell: GridPosition; readonly id: string };

interface BossMove {
  readonly kind: "repositioning";
  readonly route: readonly GridPosition[];
  index: number;
  lastAt: number;
}

type BossAction = { readonly kind: "seeking" | "recovering"; readonly readyAt: number }
  | BossMove
  | { readonly kind: "warning"; tell: FullBossTell; revision: number; readonly readyAt: number };

export type FullBossDiagnostic =
  | { readonly kind: "warning"; readonly at: number; readonly stage: Boss["stage"];
      readonly target: BossTarget; readonly tell: FullBossTell }
  | { readonly kind: "impact"; readonly at: number; readonly attack: FullBossTell["kind"];
      readonly playerCell: GridPosition; readonly playerHit: boolean; readonly buildingHits: number;
      readonly buildingDamage: number; readonly spawned: number }
  | { readonly kind: "reposition"; readonly at: number; readonly from: Point; readonly route: readonly GridPosition[];
      readonly reason: "range" | "cover" | "last-observation" | "return" }
  | { readonly kind: "move-end"; readonly at: number; readonly point: Point; readonly outcome: "arrived" | "blocked" }
  | { readonly kind: "wait"; readonly at: number; readonly reason: "no-target" | "no-position" };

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
  private action: BossAction = { kind: "seeking", readyAt: Infinity };
  private nextKind: FullBossTell["kind"] = "sweep";
  private lastObservation?: { readonly cell: GridPosition; readonly at: number };
  private diagnostics?: FullBossDiagnostic[];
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
  get bossAction(): BossAction["kind"] | undefined {
    return this.warden.phase === "fighting" ? this.action.kind : undefined;
  }
  get tell(): FullBossTell | undefined { return this.action.kind === "warning" ? this.action.tell : undefined; }
  get bossDiagnostics(): readonly FullBossDiagnostic[] | undefined { return this.diagnostics; }

  enableBossDiagnostics(): void { this.diagnostics ??= []; }

  get pickups(): readonly FullPickupSite[] {
    return this.field.pickups.filter(({ id, cell }) => !this.claimed.has(id) && this.field.map.isActive(cell));
  }
  get sites(): readonly FullEventSite[] {
    return this.field.events.filter(({ id, cell, kind }) => this.field.map.isActive(cell)
      && (kind === "boss" ? this.warden.phase !== "lost" : !this.claimed.has(id)));
  }
  get bossBody(): R1Body | undefined {
    const { point, phase, hp, maxHp, hitAt } = this.warden;
    if (phase !== "fighting" || !this.bossTerrainActive()) return;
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

  step(now: number, player: Point, hitPlayer: HitPlayer, movementMultiplier = 1): void {
    this.discardInvalidTerrain();
    if (this.warden.phase === "activating" && now >= (this.warden.activatesAt ?? Infinity) && this.forces.canDeployBoss()) {
      this.warden.phase = "fighting";
      this.warden.fightingAt = now;
      this.action = { kind: "seeking", readyAt: now + FULL_BOSS.firstAttackMs };
      this.forces.setBossBody(this.bossBody);
    }
    if (this.warden.phase !== "fighting") return;

    const action = this.action;
    if (action.kind === "warning") {
      if (action.revision !== this.field.map.revision) {
        action.tell = this.withCurrentTerrain(action.tell);
        action.revision = this.field.map.revision;
      }
      if (now < action.tell.resolvesAt) return;
      this.action = { kind: "recovering", readyAt: action.readyAt };
      this.resolve(action.tell, player, hitPlayer);
    } else if (action.kind === "repositioning") {
      this.advancePosition(action, now, player, movementMultiplier);
      return;
    }
    if (now >= action.readyAt) this.selectAction(now, player);
  }

  hitBoss(id: number, damage: number, at: number): boolean {
    if (id !== FULL_BOSS_ID || !this.bossBody || !Number.isFinite(damage) || damage <= 0) return false;
    const boss = this.warden;
    boss.hp = Math.max(0, Math.round((boss.hp - damage) * 1000) / 1000);
    boss.hitAt = at;
    if (boss.hp <= 0) {
      boss.phase = "defeated";
      boss.defeatedAt = at;
      this.action = { kind: "seeking", readyAt: Infinity };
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
    if (this.bossTerrainActive() || boss.phase === "lost" || boss.phase === "defeated") return;
    boss.phase = "lost";
    this.action = { kind: "seeking", readyAt: Infinity };
    this.forces.setBossBody(undefined);
  }

  private bossTerrainActive(): boolean {
    const { map } = this.field;
    const { site, point } = this.warden;
    return map.isActive(site.lair) && point.y + FULL_BOSS.radius <= map.firstInvalidRow * TILE_SIZE;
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

  private exposed(from: Point, cell: GridPosition): boolean {
    const tile = this.field.map.getCell(cell);
    if (tile?.terrain !== "empty") return false;
    const impact = traceTowerRay(this.field.map, toTiles(from), toTiles(cellCenter(cell)), false);
    return !impact || (impact.blocker === "BLOCKED_BY_FRIENDLY_WALL" && sameCell(impact.cell, cell));
  }

  private inAttackRange(from: Point, cell: GridPosition): boolean {
    const rules = FULL_BOSS.stages[this.warden.stage];
    const reach = this.nextKind === "sweep" ? rules.sweepReach : rules.pulseRadius;
    return pointDistance(from, cellCenter(cell)) <= reach;
  }

  private canStrike(from: Point, cell: GridPosition): boolean {
    return this.inAttackRange(from, cell) && this.exposed(from, cell);
  }

  private observePlayer(player: Point): GridPosition | undefined {
    const cell = worldToCell(player.x, player.y);
    const from = this.warden.point;
    if (!this.insideArena(cell) || !this.field.map.isWalkable(cell)
      || pointDistance(from, player) > FULL_BOSS.position.noticeRadius
      || traceTowerRay(this.field.map, toTiles(from), toTiles(player), false)) return;
    return cell;
  }

  private exposedBuilding(from: Point): BossTarget | undefined {
    const { left, right, top, bottom } = this.warden.site.arena;
    let closest = Infinity;
    let target: BossTarget | undefined;
    for (let row = top; row <= bottom; row += 1) {
      for (let col = left; col <= right; col += 1) {
        const cell = { col, row };
        const building = this.field.map.getAttackableBuilding(cell);
        if (!building) continue;
        const gap = pointDistance(cellCenter(cell), from);
        if (gap >= closest || !this.canStrike(from, cell)) continue;
        target = { kind: "building", cell, id: building.id };
        closest = gap;
      }
    }
    return target;
  }

  private selectAction(now: number, player: Point): void {
    const { point, site } = this.warden;
    const { position } = FULL_BOSS;
    const current = this.observePlayer(player);
    if (current) this.lastObservation = { cell: current, at: now };

    const target: BossTarget | undefined = current && this.canStrike(point, current)
      ? { kind: "player", cell: current }
      : this.exposedBuilding(point);
    if (target) {
      this.prepareAttack(now, target);
      return;
    }

    const observation = this.lastObservation;
    const known = observation && now - observation.at <= position.memoryMs ? observation.cell : undefined;
    const toward = known && !this.canStrike(point, known) ? known : undefined;
    const awayFromLair = pointDistance(point, cellCenter(site.lair)) > BOSS_GEOMETRY_EPSILON;
    const route = toward || (!current && awayFromLair) ? this.localRoute(player, toward) : undefined;
    if (route?.length) {
      this.action = { kind: "repositioning", route, index: 0, lastAt: now };
      if (this.diagnostics) {
        const reason = !toward ? "return" : !current ? "last-observation"
          : this.inAttackRange(point, current) ? "cover" : "range";
        this.record({ kind: "reposition", at: now, from: point, route, reason });
      }
      return;
    }
    const hasDestination = toward !== undefined || awayFromLair;
    this.action = { kind: "seeking", readyAt: now + (hasDestination ? position.blockedMs : position.thinkMs) };
    if (this.diagnostics) this.record({ kind: "wait", at: now, reason: hasDestination ? "no-position" : "no-target" });
  }

  /** Search the nearby walkable arena in stable order with at most three steps per move. */
  private localRoute(player: Point, toward?: GridPosition): readonly GridPosition[] | undefined {
    const { map } = this.field;
    const { point, site } = this.warden;
    const start = worldToCell(point.x, point.y);
    const key = ({ col, row }: GridPosition) => row * map.columns + col;
    const visited = new Set([key(start)]);
    const queue: { cell: GridPosition; path: readonly GridPosition[] }[] = [{ cell: start, path: [] }];
    const from = cellCenter(start);
    const destination = cellCenter(toward ?? site.lair);
    const align = pointDistance(point, from) > BOSS_GEOMETRY_EPSILON ? [start] : [];
    if (align.length && !this.canOccupy(from, player)) return;
    if (align.length && toward && this.canStrike(from, toward)) return align;
    let bestGap = pointDistance(point, destination);
    let bestRoute: readonly GridPosition[] | undefined;
    if (align.length && pointDistance(from, destination) < bestGap) {
      bestGap = pointDistance(from, destination);
      bestRoute = align;
    }
    for (const { cell, path } of queue) {
      if (path.length + align.length >= FULL_BOSS.position.steps) continue;
      for (const next of map.getWalkableNeighbors(cell)) {
        if (visited.has(key(next)) || !this.insideArena(next)) continue;
        visited.add(key(next));
        const candidate = cellCenter(next);
        if (!this.canOccupy(candidate, player)) continue;
        const nextPath = [...path, next];
        if (toward && this.canStrike(candidate, toward)) return [...align, ...nextPath];
        const gap = pointDistance(candidate, destination);
        if (gap < bestGap) {
          bestGap = gap;
          bestRoute = [...align, ...nextPath];
        }
        queue.push({ cell: next, path: nextPath });
      }
    }
    return bestRoute;
  }

  private canOccupy(point: Point, player: Point): boolean {
    const { radius } = FULL_BOSS;
    const cell = worldToCell(point.x, point.y);
    const first = worldToCell(point.x - radius, point.y - radius);
    const last = worldToCell(point.x + radius, point.y + radius);
    for (let row = first.row; row <= last.row; row += 1) {
      for (let col = first.col; col <= last.col; col += 1) {
        const tile = { col, row };
        if ((!this.insideArena(tile) || !this.field.map.isWalkable(tile))
          && boxDistance(point, cellCenter(tile), TILE_SIZE / 2) < radius) return false;
      }
    }
    return boxDistance(point, player, PLAYER_HALF_SIZE) >= radius
      && !this.forces.enemies.some((other) => sameCell(cell, worldToCell(other.point.x, other.point.y))
        || pointDistance(other.point, point) < other.radius + radius);
  }

  private advancePosition(move: BossMove, now: number, player: Point, movementMultiplier: number): void {
    const from = this.warden.point;
    const to = cellCenter(move.route[move.index]);
    const gap = pointDistance(from, to);
    const elapsed = Math.max(0, Math.min(50, now - move.lastAt));
    const stride = Math.min(gap, FULL_BOSS.position.speed * movementMultiplier * elapsed / 1_000);
    move.lastAt = now;
    const point = stride < gap
      ? { x: from.x + (to.x - from.x) * stride / gap, y: from.y + (to.y - from.y) * stride / gap }
      : to;
    const clear = this.canOccupy(point, player);
    if (clear) {
      this.warden.point = point;
      this.forces.setBossBody(this.bossBody);
      if (stride === gap) move.index += 1;
      if (move.index < move.route.length) return;
    }
    this.action = { kind: "seeking", readyAt: now + (clear ? 0 : FULL_BOSS.position.blockedMs) };
    if (this.diagnostics) this.record({ kind: "move-end", at: now, point: this.warden.point, outcome: clear ? "arrived" : "blocked" });
  }

  private prepareAttack(now: number, target: BossTarget): void {
    const { stage, point: from, site, reinforcementWaves } = this.warden;
    const kind = this.nextKind;
    const { intervalMs, sweepReach, sweepWidth, pulseRadius } = FULL_BOSS.stages[stage];
    const aim = cellCenter(target.cell);
    const gap = pointDistance(aim, from);
    const directionX = gap ? (aim.x - from.x) / gap : 0;
    const directionY = gap ? (aim.y - from.y) / gap : 1;
    const to = kind === "sweep" ? { x: from.x + directionX * sweepReach, y: from.y + directionY * sweepReach } : undefined;
    const gates = kind === "pulse" && reinforcementWaves < this.rules.waves ? site.reinforcements : [];
    const { left, right, top, bottom } = site.arena;
    const cells: GridPosition[] = [];
    for (let row = top; row <= bottom; row += 1) {
      for (let col = left; col <= right; col += 1) {
        const cell = { col, row };
        const center = cellCenter(cell);
        const dx = center.x - from.x;
        const dy = center.y - from.y;
        const forward = dx * directionX + dy * directionY;
        const side = Math.abs(dy * directionX - dx * directionY);
        const inShape = kind === "sweep"
          ? forward >= -BOSS_GEOMETRY_EPSILON && forward <= sweepReach + BOSS_GEOMETRY_EPSILON && side <= sweepWidth
          : Math.hypot(dx, dy) <= pulseRadius;
        if (inShape) cells.push(cell);
      }
    }
    const tell = this.withCurrentTerrain({ kind, startsAt: now, resolvesAt: now + FULL_BOSS.tellMs, cells, from, to, gates });
    this.action = { kind: "warning", tell, revision: this.field.map.revision, readyAt: now + intervalMs };
    this.nextKind = kind === "sweep" ? "pulse" : "sweep";
    if (this.diagnostics) this.record({ kind: "warning", at: now, stage, target, tell });
  }

  private withCurrentTerrain(tell: FullBossTell): FullBossTell {
    // Fresh cover can shield a warned cell. Breaking cover cannot add unannounced danger to this attack.
    return { ...tell, cells: tell.cells.filter((cell) => this.exposed(tell.from, cell)),
      gates: tell.gates.filter((gate) => this.field.map.isWalkable(gate)) };
  }

  private resolve(tell: FullBossTell, player: Point, hitPlayer: HitPlayer): void {
    const { kind, cells, resolvesAt, gates } = tell;
    if (kind === "sweep") this.bossStats.sweeps += 1;
    else this.bossStats.pulses += 1;
    const playerCell = worldToCell(player.x, player.y);
    const playerHit = cells.some((cell) => sameCell(cell, playerCell));
    if (playerHit) {
      hitPlayer(kind === "sweep" ? this.rules.sweepDamage : this.rules.pulseDamage, resolvesAt);
      this.bossStats.playerHits += 1;
    }
    let buildingHits = 0;
    let buildingDamage = 0;
    for (const cell of cells) {
      const building = this.field.map.getAttackableBuilding(cell);
      if (!building) continue;
      const damage = kind === "sweep" ? this.rules.buildingDamage : this.rules.buildingDamage - 2;
      const impact = building.kind === "wall"
        ? this.field.map.impactWall(cell, building.id, this.forces.wallDamageAt(tell.from, resolvesAt, damage))
        : this.field.map.damageBuilding(cell, building.id, damage);
      if (!impact) continue;
      buildingHits += 1;
      buildingDamage += impact.damage;
    }
    this.bossStats.buildingHits += buildingHits;
    this.bossStats.buildingDamage += buildingDamage;
    let spawned = 0;
    for (let index = 0; gates.length && index < this.rules.perWave; index += 1) {
      const entry = gates[index % gates.length];
      const lair = this.warden.site.lair;
      const route = [entry, { col: entry.col, row: lair.row }, { col: lair.col, row: entry.row }];
      if (this.forces.spawnReinforcement({ id: FULL_BOSS.id, tier: 4, entry, route }, resolvesAt, player)) spawned += 1;
    }
    if (spawned) this.warden.reinforcementWaves += 1;
    this.warden.reinforcements += spawned;
    if (this.diagnostics) this.record({ kind: "impact", at: resolvesAt, attack: kind, playerCell,
      playerHit, buildingHits, buildingDamage, spawned });
  }

  private record(event: FullBossDiagnostic): void {
    if (!this.diagnostics) return;
    if (this.diagnostics.length >= 128) this.diagnostics.shift();
    this.diagnostics.push(event);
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
