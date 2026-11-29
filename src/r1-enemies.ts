import { boxDistance } from "./enemy-contact.ts";
import { EnemyNavigation } from "./enemy-navigation.ts";
import { cellCenter, PLAYER_HALF_SIZE, TILE_SIZE, worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import { hasTowerLineOfSight } from "./tower-attack.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";
import { R1 } from "./r1-config.ts";
import { R2 } from "./r2-config.ts";
import type { R1Body, R1EnemySource } from "./r1-types.ts";

const STEP_MS = 25;
const VISION_INTERVAL_MS = 125;
const EPSILON = 0.0001;
const POSITION_OFFSETS = [-8, -8 / 3, 8 / 3, 8] as const;
const directions = [[0, -1], [1, 0], [0, 1], [-1, 0]] as const;
const { camp: campRules, enemy: rules } = R1;

interface StructureTarget {
  readonly id: string;
  readonly cell: GridPosition;
}

interface PassableTarget extends StructureTarget {
  readonly kind: "tower" | "base";
}

interface WallTarget extends StructureTarget {
  readonly side: GridPosition;
  readonly slot: number;
  readonly point: Point;
}

export interface R1PatrolRoute {
  readonly id: string;
  readonly entry: GridPosition;
  readonly route: readonly GridPosition[];
  readonly tier: 1 | 2 | 3 | 4;
}

export interface R1PatrolGroup extends R1PatrolRoute {
  readonly source: "patrol" | "event";
  readonly count: number;
  readonly refillMs?: number;
}

interface R1StrengthStage {
  readonly atMs: number;
  readonly hpBonus: number;
  readonly wallDamageBonus: number;
  readonly playerDamageBonus: number;
  readonly heavyEvery?: number;
  readonly eliteEvery?: number;
}

export interface R1EnemyPressure {
  readonly campHp: number;
  readonly productionMs: number;
  readonly earlyGuardSize: number;
  readonly globalLimit: number;
  readonly limits: Readonly<Record<R1EnemySource, number>>;
  readonly stages: readonly R1StrengthStage[];
  readonly patrols: readonly R1PatrolGroup[];
}

export interface R1EnemyModifiers {
  readonly movementMultiplier: (id: number, at: number) => number;
  readonly wallDamageMultiplier: (point: Point, at: number) => number;
}

interface PatrolState {
  readonly group: R1PatrolGroup;
  initialSpawns: number;
  nextAt: number;
}

interface Unit extends R1Body {
  point: Point;
  hp: number;
  readonly kind: "soldier" | "heavy";
  deployed: boolean;
  stance: "rally" | "moving" | "waiting" | "wall" | "tower" | "base" | "player";
  lastAttackAt?: number;
  hitAt?: number;
  attackPoint?: Point;
  wall?: WallTarget;
  tower?: PassableTarget;
  nextAttackAt: number;
  nextSenseAt: number;
  seesPlayer: boolean;
  lastSeen?: Point;
  lastSeenAt?: number;
  waypoint?: Point;
  waypointRevision?: number;
  patrolIndex: number;
  readonly wallDamage: number;
  readonly playerDamage: number;
  readonly home?: R1PatrolRoute;
  homeIndex: number;
  nextPathAt: number;
}

type CampPhase = "sleeping" | "rallying" | "departing" | "destroyed";

export interface R1CampDestroyed {
  readonly type: "camp-destroyed";
  readonly at: number;
  readonly cell: GridPosition;
}

interface Camp {
  readonly cell: GridPosition;
  hp: number;
  phase: CampPhase;
  rally: number;
  departed: number;
  wakeAt: number;
  firstSpawnAt?: number;
  firstDepartureAt?: number;
}

interface CombatStats {
  spawned: number;
  killed: number;
  peakActive: number;
  peakWallAttackers: number;
  wallAttackers: number;
  wallHits: number;
  wallDamage: number;
  groundTowerHits: number;
  groundTowerDamage: number;
  groundTowersDestroyed: number;
  baseHits: number;
  baseDamage: number;
  basesDestroyed: number;
  firstBaseHitAt?: number;
  lastBaseDestroyedAt?: number;
  firstGroundTowerHitAt?: number;
  lastGroundTowerHitAt?: number;
  lastGroundTowerHitEnemyId?: number;
  lastGroundTowerHitTowerId?: string;
  lastGroundTowerDestroyedAt?: number;
  firstWallHitAt?: number;
  firstArrivalAt?: number;
  firstBreachAt?: number;
  playerHits: number;
  campDestroyedAt?: number;
  pathSearches: number;
}

function sameCell(a: GridPosition, b: GridPosition): boolean {
  return a.col === b.col && a.row === b.row;
}

function tileAt(point: Point): GridPosition {
  return worldToCell(point.x, point.y);
}

function toTiles({ x, y }: Point): Point {
  return { x: x / TILE_SIZE, y: y / TILE_SIZE };
}

function distance(a: Point, b: Point): number {
  return Math.hypot(a.x - b.x, a.y - b.y);
}

function isNeighbor(a: GridPosition, b: GridPosition): boolean {
  return Math.abs(a.col - b.col) + Math.abs(a.row - b.row) === 1;
}

function structureContactPoint(point: Point, center: Point, half: number): Point {
  return {
    x: Math.min(center.x + half, Math.max(center.x - half, point.x)),
    y: Math.min(center.y + half, Math.max(center.y - half, point.y)),
  };
}

export class R1Enemies {
  readonly camp: Camp;
  readonly stats: CombatStats = {
    spawned: 0, killed: 0, peakActive: 0, peakWallAttackers: 0, wallAttackers: 0,
    wallHits: 0, wallDamage: 0, groundTowerHits: 0, groundTowerDamage: 0, groundTowersDestroyed: 0,
    baseHits: 0, baseDamage: 0, basesDestroyed: 0, playerHits: 0, pathSearches: 0,
  };
  private readonly units: Unit[] = [];
  private readonly navigation: EnemyNavigation;
  private readonly patrols: PatrolState[];
  private modifiers?: R1EnemyModifiers;
  private bossBody?: R1Body;
  private groundStructureCache?: { revision: number; targets: readonly PassableTarget[] };
  private nextProductionAt = Infinity;
  private departureNoticeUntil = 0;
  private earlyDefenders = 0;
  readonly sources: Record<R1EnemySource, { spawned: number; killed: number; collapsed: number }> = {
    camp: { spawned: 0, killed: 0, collapsed: 0 },
    patrol: { spawned: 0, killed: 0, collapsed: 0 },
    event: { spawned: 0, killed: 0, collapsed: 0 },
    "boss-reinforcement": { spawned: 0, killed: 0, collapsed: 0 },
  };

  constructor(
    map: TerrainMap,
    campCell: GridPosition,
    entry: GridPosition,
    knownActivity: GridPosition,
    onCampDestroyed?: (event: R1CampDestroyed) => void,
    pressure?: R1EnemyPressure,
  ) {
    this.map = map;
    this.entry = entry;
    this.knownActivity = knownActivity;
    this.onCampDestroyed = onCampDestroyed;
    this.pressure = pressure;
    this.patrols = (pressure?.patrols ?? []).map((group) => ({ group, initialSpawns: 0, nextAt: 0 }));
    this.navigation = new EnemyNavigation(map);
    this.camp = { cell: campCell, hp: pressure?.campHp ?? campRules.hp, phase: "sleeping",
      rally: 0, departed: 0, wakeAt: campRules.sleepMs };
  }

  private readonly map: TerrainMap;
  private readonly entry: GridPosition;
  private readonly knownActivity: GridPosition;
  private readonly onCampDestroyed?: (event: R1CampDestroyed) => void;
  private readonly pressure?: R1EnemyPressure;

  get enemies(): readonly Readonly<Unit>[] {
    return this.units;
  }

  setModifiers(modifiers: R1EnemyModifiers): void {
    this.modifiers = modifiers;
  }

  setBossBody(body: R1Body | undefined): void {
    this.bossBody = body;
    if (body) this.stats.peakActive = Math.max(this.stats.peakActive, this.units.length + 1);
  }

  wallDamageAt(point: Point, at: number, damage: number): number {
    const multiplier = this.modifiers?.wallDamageMultiplier(point, at) ?? 1;
    return Math.max(1, Math.floor(damage * multiplier));
  }

  canDeployBoss(): boolean {
    return this.pressure !== undefined && this.units.length < this.pressure.globalLimit;
  }

  spawnReinforcement(route: R1PatrolRoute, at: number, player: Point): boolean {
    return this.pressure !== undefined
      && this.spawn(at, player, true, "boss-reinforcement", route);
  }

  siteGuarded(sourceId: string): boolean {
    const state = this.patrols.find(({ group }) => group.id === sourceId);
    if (this.camp.phase !== "destroyed" && state && state.initialSpawns < state.group.count) return true;
    return this.units.some((unit) => unit.sourceId === sourceId);
  }

  /** A collapse removes actors without invoking the combat kill path. */
  discardInvalidTerrain(): void {
    for (let index = this.units.length - 1; index >= 0; index -= 1) {
      const enemy = this.units[index];
      if (enemy.point.y + enemy.radius <= this.map.firstInvalidRow * TILE_SIZE) continue;
      this.units.splice(index, 1);
      if (enemy.source) this.sources[enemy.source].collapsed += 1;
    }
    for (const enemy of this.units) {
      if (enemy.wall && !this.map.getBuilding(enemy.wall.cell)) enemy.wall = undefined;
      if (enemy.tower && !this.map.getBuilding(enemy.tower.cell)) this.releaseTower(enemy);
      if (enemy.waypoint && !this.map.isActive(tileAt(enemy.waypoint))) enemy.waypoint = undefined;
    }
    this.countRally();
  }

  clearGroundTowerTargets(id?: string): void {
    for (const enemy of this.units) {
      if (id === undefined || enemy.tower?.id === id) this.releaseTower(enemy);
    }
  }

  hitCamp(damage: number, at: number): void {
    if (this.camp.hp === 0 || !Number.isSafeInteger(damage) || damage <= 0) return;
    this.camp.hp = Math.max(0, this.camp.hp - damage);
    if (this.camp.hp === 0) {
      this.camp.phase = "destroyed";
      this.stats.campDestroyedAt = at;
      this.nextProductionAt = Infinity;
      this.earlyDefenders = 0;
      this.deploy(at, this.units.filter(({ deployed }) => !deployed));
      this.onCampDestroyed?.({ type: "camp-destroyed", at, cell: this.camp.cell });
      return;
    }
    this.callDefenders(at);
  }

  hitEnemy(id: number, damage: number, at: number): boolean {
    if (!Number.isFinite(damage) || damage <= 0 || (!this.pressure && !Number.isSafeInteger(damage))) return false;
    const index = this.units.findIndex((enemy) => enemy.id === id);
    if (index < 0) return false;
    const enemy = this.units[index];
    enemy.hp = Math.max(0, Math.round((enemy.hp - damage) * 1000) / 1000);
    enemy.hitAt = at;
    const killed = enemy.hp === 0;
    if (killed) {
      this.units.splice(index, 1);
      this.stats.killed += 1;
      if (enemy.source) this.sources[enemy.source].killed += 1;
      this.countRally();
    }
    if (!enemy.deployed) this.callDefenders(at);
    return killed;
  }

  update(now: number, deltaMs: number, player: Point, hitPlayer: (damage: number, at: number) => void,
    isVisible?: (cell: GridPosition) => boolean): void {
    if (!Number.isFinite(now) || !Number.isFinite(deltaMs) || deltaMs <= 0) return;
    let at = now - deltaMs;
    while (at < now - EPSILON) {
      const end = Math.min(now, at + STEP_MS);
      this.produce(end, player);
      this.producePatrols(end, player, isVisible);
      for (const enemy of this.units) {
        if (enemy.deployed) this.advance(enemy, end, end - at, player, hitPlayer);
      }
      this.stats.wallAttackers = this.units.filter((enemy) => enemy.stance === "wall" && !!enemy.wall
        && this.map.getBuilding(enemy.wall.cell)?.id === enemy.wall.id).length;
      this.stats.peakWallAttackers = Math.max(this.stats.peakWallAttackers, this.stats.wallAttackers);
      at = end;
    }
    this.stats.pathSearches = this.navigation.searchCount;
  }

  private callDefenders(at: number): void {
    if (this.camp.phase === "destroyed") return;
    if (this.camp.phase === "sleeping") {
      this.wake(at);
      this.earlyDefenders = this.pressure?.earlyGuardSize ?? campRules.earlyGuardSize;
    }
    this.deploy(at, this.units.filter(({ deployed }) => !deployed));
  }

  private wake(at: number): void {
    this.camp.wakeAt = at;
    this.camp.phase = "rallying";
    this.nextProductionAt = at + (this.pressure?.productionMs ?? campRules.productionMs);
  }

  private produce(at: number, player: Point): void {
    if (this.camp.phase === "destroyed") return;
    if (this.camp.phase === "sleeping") {
      if (at < this.camp.wakeAt) return;
      this.wake(this.camp.wakeAt);
    }
    if (this.camp.phase === "departing" && at >= this.departureNoticeUntil) this.camp.phase = "rallying";

    // A blocked spawn leaves one overdue production slot. It cannot accumulate a burst.
    if (this.earlyDefenders > 0 && this.spawn(at, player, true)) {
      this.earlyDefenders -= 1;
    }
    if (at >= this.nextProductionAt && this.camp.rally < campRules.reserveLimit && this.spawn(at, player, false)) {
      this.nextProductionAt = at + (this.pressure?.productionMs ?? campRules.productionMs);
    }
    if (this.camp.rally >= campRules.rallySize) {
      this.deploy(at, this.units.filter(({ deployed }) => !deployed).slice(0, campRules.rallySize));
    }
  }

  private producePatrols(at: number, player: Point, isVisible?: (cell: GridPosition) => boolean): void {
    if (this.camp.phase === "destroyed") return;
    for (const state of this.patrols) {
      const { group } = state;
      if (at < state.nextAt) continue;
      state.nextAt = at + 250;
      const remaining = state.initialSpawns < group.count
        ? group.count - state.initialSpawns
        : group.refillMs ? group.count - this.units.filter(({ sourceId }) => sourceId === group.id).length : 0;
      if (!remaining) state.nextAt = at + 1_000;
      for (let index = 0; index < remaining; index += 1) {
        if (!this.spawn(at, player, true, group.source, group, (cell) =>
          !isVisible?.(cell) && distance(cellCenter(cell), player) >= 8 * TILE_SIZE)) break;
        state.initialSpawns = Math.min(state.initialSpawns + 1, group.count);
        if (state.initialSpawns === group.count) state.nextAt = group.refillMs ? at + group.refillMs : Infinity;
      }
    }
  }

  private deploy(at: number, squad: readonly Unit[]): void {
    if (!squad.length) return;
    for (const enemy of squad) {
      enemy.deployed = true;
      enemy.stance = "moving";
    }
    if (this.camp.phase !== "destroyed") {
      this.camp.phase = "departing";
      this.departureNoticeUntil = at + 1_000;
    }
    this.camp.firstDepartureAt ??= at;
    this.camp.departed += squad.length;
    this.countRally();
  }

  private countRally(): void {
    this.camp.rally = this.units.filter(({ deployed }) => !deployed).length;
  }

  private spawn(at: number, player: Point, deploy: boolean, source: R1EnemySource = "camp",
    home?: R1PatrolRoute, canSpawn?: (cell: GridPosition) => boolean): boolean {
    const entry = home?.entry ?? this.entry;
    if (!this.map.isWalkable(entry)) return false;
    if (this.pressure) {
      const active = this.units.length + (this.bossBody ? 1 : 0);
      if (active >= this.pressure.globalLimit
        || this.units.filter((unit) => unit.source === source).length >= this.pressure.limits[source]) return false;
    } else if (this.units.length >= campRules.activeLimit) return false;

    const id = this.stats.spawned + 1;
    const ordinal = this.sources[source].spawned + 1;
    let stage: R1StrengthStage | undefined;
    for (const candidate of this.pressure?.stages ?? []) {
      if (candidate.atMs > at) break;
      stage = candidate;
    }
    const elite = !!stage?.eliteEvery && ordinal % stage.eliteEvery === 0;
    const heavy = stage ? ((stage.heavyEvery && ordinal % stage.heavyEvery === 0)
      || (home && home.tier >= 3 && ordinal % 3 === 0))
      : at >= campRules.heavyAfterMs && id % campRules.heavyEvery === 0;
    const kind = elite || heavy ? "heavy" : "soldier";
    const { hp: baseHp, radius, wallDamage, playerDamage } = rules[kind];
    const hp = baseHp + (stage?.hpBonus ?? 0) + (elite ? 9 : 0);
    for (const tile of this.rallyTiles(entry)) {
      if (canSpawn && !canSpawn(tile)) continue;
      const center = cellCenter(tile);
      const offsets = kind === "heavy" ? [0] : POSITION_OFFSETS;
      for (const y of offsets) {
        for (const x of offsets) {
          const point = { x: center.x + x, y: center.y + y };
          if (!this.canOccupy(point, radius, kind, player)) continue;
          const enemy: Unit = {
            id, point, hp, radius, kind, home,
            maxHp: hp, source, sourceId: home?.id ?? campRules.id,
            role: elite ? "elite" : undefined,
            threat: elite ? 3 : kind === "heavy" ? 2 : 1,
            wallDamage: wallDamage + (stage?.wallDamageBonus ?? 0) + (elite ? 2 : 0),
            playerDamage: playerDamage + (stage?.playerDamageBonus ?? 0) + (elite ? 1 : 0),
            deployed: source !== "camp", stance: source === "camp" ? "rally" : "moving", nextAttackAt: 0,
            nextSenseAt: at + id % 4 * 24, seesPlayer: false, patrolIndex: id % directions.length,
            homeIndex: home ? id % Math.max(home.route.length, 1) : 0, nextPathAt: 0,
          };
          this.units.push(enemy);
          this.stats.spawned += 1;
          this.sources[source].spawned += 1;
          this.stats.peakActive = Math.max(this.stats.peakActive, this.units.length + (this.bossBody ? 1 : 0));
          if (source === "camp") {
            this.camp.firstSpawnAt ??= at;
            if (deploy) this.deploy(at, [enemy]);
            else this.countRally();
          }
          return true;
        }
      }
    }
    return false;
  }

  private rallyTiles(entry: GridPosition): GridPosition[] {
    const queue = [entry];
    for (let index = 0; index < queue.length; index += 1) {
      for (const neighbor of this.map.getWalkableNeighbors(queue[index])) {
        if (Math.abs(neighbor.col - entry.col) + Math.abs(neighbor.row - entry.row) > 2
          || queue.some((tile) => sameCell(neighbor, tile))) continue;
        queue.push(neighbor);
      }
    }
    return queue;
  }

  private advance(enemy: Unit, at: number, elapsedMs: number, player: Point,
    hitPlayer: (damage: number, at: number) => void): void {
    const sensing = at >= enemy.nextSenseAt;
    const insideLeash = !enemy.home || distance(player, cellCenter(enemy.home.entry)) <= TILE_SIZE * 7;
    if (sensing) {
      enemy.nextSenseAt = at + VISION_INTERVAL_MS;
      enemy.seesPlayer = insideLeash && distance(enemy.point, player) <= rules.senseRange && this.canSee(enemy.point, player);
      if (enemy.seesPlayer) {
        if (this.pressure && (!enemy.lastSeen || !sameCell(tileAt(enemy.lastSeen), tileAt(player)))) {
          enemy.waypoint = undefined;
        }
        enemy.lastSeen = { ...player };
        enemy.lastSeenAt = at;
      }
    }
    const bodyGap = boxDistance(enemy.point, player, PLAYER_HALF_SIZE) - enemy.radius;
    if (insideLeash && bodyGap <= rules.attackRange + EPSILON && this.canSee(enemy.point, player)) {
      const newlyEngaged = enemy.stance !== "player";
      enemy.stance = "player";
      enemy.wall = undefined;
      enemy.tower = undefined;
      enemy.waypoint = undefined;
      if (newlyEngaged) enemy.nextAttackAt = Math.max(at, enemy.nextAttackAt);
      this.attackPlayer(enemy, at, player, hitPlayer);
      return;
    }

    if (enemy.tower && !this.canTargetTower(enemy, enemy.tower)) this.releaseTower(enemy);
    const hasWall = enemy.wall && this.map.getBuilding(enemy.wall.cell)?.id === enemy.wall.id;
    if (!enemy.tower && sensing && !enemy.seesPlayer && !hasWall) {
      const tower = this.findGroundStructure(enemy);
      if (tower) {
        enemy.tower = tower;
        enemy.wall = undefined;
        enemy.waypoint = undefined;
      }
    }
    if (enemy.tower) {
      this.advanceTower(enemy, enemy.tower, at, elapsedMs, player);
      return;
    }

    const from = tileAt(enemy.point);
    const lastSeen = enemy.lastSeen;
    const searching = lastSeen && at - (enemy.lastSeenAt ?? 0) <= rules.lastSeenMs && this.map.isActive(tileAt(lastSeen));
    if (enemy.home && !searching) {
      this.patrol(enemy, at, elapsedMs, player, from);
      return;
    }
    const target = searching ? tileAt(lastSeen) : this.map.isActive(this.knownActivity) ? this.knownActivity : from;
    if (enemy.waypoint && enemy.waypointRevision === this.map.navigationRevision
      && distance(enemy.point, enemy.waypoint) > EPSILON) {
      enemy.wall = undefined;
      this.follow(enemy, enemy.waypoint, elapsedMs, player, at);
      return;
    }

    const action = sameCell(from, target) ? undefined : this.navigation.next(from, target);
    if (action?.kind === "wall") {
      const previous = enemy.wall;
      const front = this.claimWall(enemy, action.wallId, action.cell, from);
      enemy.waypoint = undefined;
      enemy.wall = front;
      if (!front) {
        enemy.stance = "waiting";
        return;
      }
      const reached = distance(enemy.point, front.point) <= 0.7;
      if (reached && this.touchingWall(enemy, front)) {
        const newlyEngaged = enemy.stance !== "wall" || previous?.id !== front.id || previous?.slot !== front.slot;
        enemy.stance = "wall";
        if (newlyEngaged) enemy.nextAttackAt = Math.max(at, enemy.nextAttackAt);
        this.attackWall(enemy, front, at);
      } else {
        this.follow(enemy, front.point, elapsedMs, player, at);
      }
      return;
    }

    enemy.wall = undefined;
    if (action?.kind === "move") {
      const center = cellCenter(action.cell);
      const shift = enemy.kind === "heavy" ? 0 : POSITION_OFFSETS[(enemy.id - 1) % POSITION_OFFSETS.length];
      enemy.waypoint = { x: center.x + (from.row === action.cell.row ? 0 : shift),
        y: center.y + (from.col === action.cell.col ? 0 : shift) };
    } else if (lastSeen && (!this.pressure || searching) && (enemy.seesPlayer || sameCell(from, target))
      && this.canSee(enemy.point, lastSeen)
      && distance(lastSeen, enemy.point) > enemy.radius + PLAYER_HALF_SIZE) {
      enemy.waypoint = lastSeen;
    } else {
      enemy.waypoint = this.searchPoint(enemy, from, target);
    }
    enemy.waypointRevision = this.map.navigationRevision;
    if (enemy.waypoint) this.follow(enemy, enemy.waypoint, elapsedMs, player, at);
    else enemy.stance = "waiting";
  }

  private patrol(enemy: Unit, at: number, elapsedMs: number, player: Point, from: GridPosition): void {
    const route = enemy.home?.route;
    if (!route?.length) return;
    enemy.wall = undefined;
    if (enemy.lastSeen) {
      enemy.lastSeen = undefined;
      enemy.waypoint = undefined;
    }
    if (enemy.waypoint && enemy.waypointRevision === this.map.navigationRevision
      && (enemy.stance !== "waiting" || at < enemy.nextPathAt) && distance(enemy.point, enemy.waypoint) > EPSILON) {
      this.follow(enemy, enemy.waypoint, elapsedMs, player, at);
      return;
    }
    if (at < enemy.nextPathAt) return;
    let target = route[enemy.homeIndex];
    if (sameCell(from, target) || !this.map.isWalkable(target)) {
      enemy.homeIndex = (enemy.homeIndex + 1) % route.length;
      target = route[enemy.homeIndex];
    }
    const center = cellCenter(target);
    const action = this.canSee(enemy.point, center) ? undefined : this.navigation.next(from, target, false);
    enemy.waypoint = action?.kind === "move" ? cellCenter(action.cell)
      : !action || action.kind === "arrived" ? center : undefined;
    enemy.waypointRevision = this.map.navigationRevision;
    enemy.nextPathAt = at + 250;
    if (enemy.waypoint && this.map.isActive(target)) this.follow(enemy, enemy.waypoint, elapsedMs, player, at);
    else enemy.stance = "waiting";
  }

  /** Building changes can update local targets without invalidating the route fields. */
  private findGroundStructure(enemy: Unit): PassableTarget | undefined {
    if (this.groundStructureCache?.revision !== this.map.revision) {
      const targets: PassableTarget[] = [];
      for (const building of this.map.getBuildings()) {
        if (!this.map.isPassableStructure(building)) continue;
        targets.push({ id: building.id, cell: building.cell, kind: this.map.isBase(building) ? "base" : "tower" });
      }
      this.groundStructureCache = { revision: this.map.revision, targets };
    }
    let closest: PassableTarget | undefined;
    let nearestDistance: number = rules.senseRange;
    for (const tower of this.groundStructureCache.targets) {
      const center = cellCenter(tower.cell);
      const gap = distance(enemy.point, center);
      if (gap > nearestDistance || (closest && gap === nearestDistance) || !this.canSee(enemy.point, center)) continue;
      closest = tower;
      nearestDistance = gap;
    }
    return closest;
  }

  private canTargetTower(enemy: Unit, tower: PassableTarget): boolean {
    const building = this.map.getBuilding(tower.cell);
    const center = cellCenter(tower.cell);
    return building?.id === tower.id && this.map.isPassableStructure(building)
      && distance(enemy.point, center) <= rules.senseRange && this.canSee(enemy.point, center);
  }

  private releaseTower(enemy: Unit): void {
    if (!enemy.tower) return;
    enemy.tower = undefined;
    enemy.waypoint = undefined;
    if (enemy.stance === "tower" || enemy.stance === "base") enemy.stance = "moving";
  }

  private advanceTower(enemy: Unit, tower: PassableTarget, at: number, elapsedMs: number, player: Point): void {
    const center = cellCenter(tower.cell);
    const halfSize = tower.kind === "base" ? R2.base.groundHalfSize : R1.tower.groundHalfSize;
    if (boxDistance(enemy.point, center, halfSize) > enemy.radius + rules.attackRange + EPSILON) {
      this.follow(enemy, center, elapsedMs, player, at);
      return;
    }

    if (enemy.stance !== tower.kind) enemy.nextAttackAt = Math.max(at, enemy.nextAttackAt);
    enemy.stance = tower.kind;
    while (enemy.nextAttackAt <= at + EPSILON) {
      const impact = this.map.damageBuilding(tower.cell, tower.id, enemy.wallDamage);
      if (!impact) {
        this.releaseTower(enemy);
        return;
      }
      const attackAt = enemy.nextAttackAt;
      enemy.lastAttackAt = attackAt;
      enemy.attackPoint = structureContactPoint(enemy.point, center, halfSize);
      enemy.nextAttackAt += rules.wallAttackMs;
      if (tower.kind === "base") {
        this.stats.firstBaseHitAt ??= attackAt;
        this.stats.baseHits += 1;
        this.stats.baseDamage += impact.damage;
        if (impact.destroyed) {
          this.stats.basesDestroyed += 1;
          this.stats.lastBaseDestroyedAt = attackAt;
        }
      } else {
        this.stats.firstGroundTowerHitAt ??= attackAt;
        this.stats.lastGroundTowerHitAt = attackAt;
        this.stats.lastGroundTowerHitEnemyId = enemy.id;
        this.stats.lastGroundTowerHitTowerId = tower.id;
        this.stats.groundTowerHits += 1;
        this.stats.groundTowerDamage += impact.damage;
        if (impact.destroyed) {
          this.stats.groundTowersDestroyed += 1;
          this.stats.lastGroundTowerDestroyedAt = attackAt;
        }
      }
      if (impact.destroyed) {
        this.clearGroundTowerTargets(tower.id);
        return;
      }
    }
  }

  private searchPoint(enemy: Unit, from: GridPosition, target: GridPosition): Point | undefined {
    const center = cellCenter(from);
    const anchor = cellCenter(target);
    for (let index = 0; index < directions.length; index += 1) {
      const [dx, dy] = directions[enemy.patrolIndex++ % directions.length];
      const next = { col: from.col + dx, row: from.row + dy };
      if (this.map.isWalkable(next) && distance(cellCenter(next), anchor) <= Math.max(distance(center, anchor), TILE_SIZE * 3)) {
        return cellCenter(next);
      }
    }
  }

  private claimWall(enemy: Unit, id: string, tile: GridPosition, side: GridPosition): WallTarget | undefined {
    if (!isNeighbor(tile, side)) return;
    const nearby = this.units.filter((other) => other !== enemy && other.wall?.id === id && sameCell(other.wall.side, side));
    if (nearby.some(({ kind }) => kind === "heavy") || (enemy.kind === "heavy" && nearby.length)) return;
    if (enemy.wall?.id === id && sameCell(enemy.wall.side, side)) return enemy.wall;
    const center = cellCenter(tile);
    const touch = TILE_SIZE / 2 + enemy.radius + 0.25;
    const offsets = enemy.kind === "heavy" ? [0] : POSITION_OFFSETS;
    let nearest: WallTarget | undefined;
    for (const [slot, offset] of offsets.entries()) {
      if (nearby.some((other) => other.wall?.slot === slot)) continue;
      const xDirection = side.col - tile.col;
      const yDirection = side.row - tile.row;
      const point = { x: center.x + xDirection * touch + Math.abs(yDirection) * offset,
        y: center.y + yDirection * touch + Math.abs(xDirection) * offset };
      if (!nearest || distance(enemy.point, point) < distance(enemy.point, nearest.point)) {
        nearest = { id, cell: tile, side, slot, point };
      }
    }
    return nearest;
  }

  private touchingWall(enemy: Unit, front: WallTarget): boolean {
    return this.map.getBuilding(front.cell)?.id === front.id && sameCell(tileAt(enemy.point), front.side)
      && boxDistance(enemy.point, cellCenter(front.cell), TILE_SIZE / 2) <= enemy.radius + rules.attackRange + EPSILON;
  }

  private attackWall(enemy: Unit, front: WallTarget, at: number): void {
    this.stats.firstArrivalAt ??= at;
    while (enemy.nextAttackAt <= at + EPSILON && this.touchingWall(enemy, front)) {
      const damage = this.wallDamageAt(enemy.point, enemy.nextAttackAt, enemy.wallDamage);
      const impact = this.map.impactWall(front.cell, front.id, damage);
      if (!impact) return;
      const attackAt = enemy.nextAttackAt;
      enemy.lastAttackAt = attackAt;
      enemy.attackPoint = structureContactPoint(enemy.point, cellCenter(front.cell), TILE_SIZE / 2);
      enemy.nextAttackAt += rules.wallAttackMs;
      this.stats.firstWallHitAt ??= attackAt;
      this.stats.wallHits += 1;
      this.stats.wallDamage += impact.damage;
      if (impact.destroyed) {
        this.stats.firstBreachAt ??= attackAt;
        enemy.wall = undefined;
        enemy.stance = "moving";
      }
    }
  }

  private attackPlayer(enemy: Unit, at: number, player: Point,
    hitPlayer: (damage: number, at: number) => void): void {
    while (enemy.nextAttackAt <= at + EPSILON) {
      enemy.lastAttackAt = enemy.nextAttackAt;
      enemy.attackPoint = { ...player };
      hitPlayer(enemy.playerDamage, enemy.nextAttackAt);
      enemy.nextAttackAt += rules.playerAttackMs;
      this.stats.playerHits += 1;
    }
  }

  private canSee(from: Point, to: Point): boolean {
    return hasTowerLineOfSight(this.map, toTiles(from), toTiles(to));
  }

  private follow(enemy: Unit, target: Point, elapsedMs: number, player: Point, at: number): void {
    const origin = enemy.point;
    const gap = distance(origin, target);
    if (gap <= EPSILON) {
      enemy.stance = "waiting";
      return;
    }
    const speedMultiplier = this.modifiers?.movementMultiplier(enemy.id, at) ?? 1;
    const movement = Math.min(gap, rules[enemy.kind].speed * speedMultiplier * elapsedMs / 1_000) / gap;
    const dx = (target.x - origin.x) * movement;
    const dy = (target.y - origin.y) * movement;
    const direct = { x: origin.x + dx, y: origin.y + dy };
    const slides = [direct, { x: direct.x, y: origin.y }, { x: origin.x, y: direct.y }];
    const step = Math.hypot(dx, dy);
    if (Math.abs(dx) >= Math.abs(dy)) {
      slides.push({ x: origin.x + dx * 0.5, y: origin.y + step * 0.75 },
        { x: origin.x + dx * 0.5, y: origin.y - step * 0.75 });
    } else {
      slides.push({ x: origin.x + step * 0.75, y: origin.y + dy * 0.5 },
        { x: origin.x - step * 0.75, y: origin.y + dy * 0.5 });
    }
    const candidate = slides.find((point) => distance(point, origin) > EPSILON
      && this.canOccupy(point, enemy.radius, enemy.kind, player, enemy));
    if (candidate) {
      enemy.point = candidate;
      enemy.stance = "moving";
    } else enemy.stance = "waiting";
  }

  private canOccupy(point: Point, radius: number, kind: Unit["kind"], player: Point, self?: Unit): boolean {
    const first = worldToCell(point.x - radius, point.y - radius);
    const last = worldToCell(point.x + radius, point.y + radius);
    for (let row = first.row; row <= last.row; row += 1) {
      for (let col = first.col; col <= last.col; col += 1) {
        const tile = { col, row };
        if (!this.map.isWalkable(tile) && boxDistance(point, cellCenter(tile), TILE_SIZE / 2) < radius - EPSILON) return false;
      }
    }
    if (boxDistance(point, player, PLAYER_HALF_SIZE) < radius - EPSILON) return false;
    const cell = tileAt(point);
    const boss = this.bossBody;
    if (boss && (sameCell(tileAt(boss.point), cell) || distance(boss.point, point) < boss.radius + radius - EPSILON)) {
      return false;
    }
    let occupied = kind === "heavy" ? rules.cellCapacity : 1;
    for (const other of this.units) {
      if (other === self) continue;
      if (distance(other.point, point) < radius + other.radius - EPSILON) return false;
      if (sameCell(tileAt(other.point), cell)) occupied += other.kind === "heavy" ? rules.cellCapacity : 1;
    }
    return occupied <= rules.cellCapacity;
  }
}
