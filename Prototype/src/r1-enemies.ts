import { boxDistance } from "./enemy-contact.ts";
import { AI02_ENEMIES, alternateAttackFace, cardinalCells, gridDistance, gridKey, observedAttackFace, observedPath,
  observedRoutes, TACTICS } from "./enemy-tactics.ts";
import type { DiscoveredStructure, EnemyObservation, EnemyOrder, ObservedRoutes, PlayerSighting, SeenCell } from "./enemy-tactics.ts";
import { EnemyNavigation } from "./enemy-navigation.ts";
import { cellCenter, PLAYER_HALF_SIZE, TILE_SIZE, worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import { hasTowerLineOfSight, traceTowerRay } from "./tower-attack.ts";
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

type VisibleStructure = PassableTarget | (StructureTarget & { readonly kind: "wall" });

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
  readonly tactics?: boolean;
  readonly ai02?: {
    readonly encounters: readonly R1PatrolGroup[];
    readonly rallyCells: readonly GridPosition[];
    readonly exitCells: readonly GridPosition[];
  };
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
  passive?: boolean;
  raidId?: string;
  aggroTargetId?: string;
  aggroAt?: number;
  investigation?: EnemyObservation;
  observedStructure?: { readonly target: VisibleStructure; revision: number };
  nextStructureSenseAt?: number;
  returning?: boolean;
  sensedInRange?: boolean;
  marchTarget?: readonly GridPosition[];
  exitDiversion?: readonly GridPosition[];
  nextDiversionAt?: number;
  scoutIndex?: number;
  scoutRevision?: number;
  scoutReached?: boolean;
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
  waypointAlong?: "x" | "y";
  patrolIndex: number;
  readonly wallDamage: number;
  readonly playerDamage: number;
  readonly home?: R1PatrolRoute;
  homeIndex: number;
  nextPathAt: number;
  readonly bornAt?: number;
  readonly stageAt?: number;
  squadId?: number;
  departedAt?: number;
  squadOrder?: EnemyOrder;
  sensedCell?: GridPosition;
  sensedRevision?: number;
  reservationUntil?: number;
  rejectedSlot?: { readonly id: string; readonly slot: number; readonly until: number };
  waitReason?: string;
  waitSince?: number;
  firstEngagementAt?: number;
  firstContactAt?: number;
  firstDamageAt?: number;
  crossedBreachAt?: number;
  swing?: { readonly resolvesAt: number; readonly from: Point; readonly target: Point };
}

interface SquadPlan {
  readonly order: EnemyOrder;
  readonly route: ObservedRoutes;
  readonly revision: number;
}

interface SquadDetachment extends SquadPlan {
  readonly members: readonly number[];
}

interface SquadFlank extends SquadDetachment {
  readonly path: readonly GridPosition[];
  readonly avoid: ReadonlySet<number>;
}

interface Squad {
  readonly id: number;
  readonly source: R1EnemySource;
  readonly sourceId: string;
  readonly formedAt: number;
  readonly home?: R1PatrolRoute;
  readonly cells: Map<number, { readonly cell: GridPosition; readonly kind: SeenCell }>;
  readonly structures: Map<number, DiscoveredStructure>;
  readonly visited: Map<number, number>;
  revision: number;
  decisionAt: number;
  patrolIndex: number;
  scanIndex: number;
  task?: SquadPlan;
  flank?: SquadFlank;
  regroup?: SquadDetachment;
  flankCheck?: string;
  lastSeen?: PlayerSighting;
  alert?: EnemyObservation;
  breach?: { readonly observation: EnemyObservation; readonly from: GridPosition };
  anchorRoutes?: { readonly cell: GridPosition; readonly revision: number; readonly routes: ObservedRoutes };
  waitingUntil?: number;
  searchVisits: number;
}

interface TacticEvent {
  readonly type: string;
  readonly at: number;
  readonly squadId?: number;
  readonly enemyId?: number;
  readonly source?: R1EnemySource;
  readonly sourceId?: string;
  readonly reason?: string;
  readonly cell?: GridPosition;
  readonly targetId?: string;
  readonly from?: Point;
  readonly to?: Point;
  readonly damage?: number;
  readonly hp?: number;
  readonly stageAt?: number;
  readonly wallDamage?: number;
  readonly playerDamage?: number;
  readonly members?: readonly number[];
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
  lastDepartureAt?: number;
  lastAlarmAt?: number;
  lastRaidAt?: number;
  passive?: boolean;
  productionBlocked?: "active-cap" | "source-cap" | "entry-blocked" | "rally-occupied";
}

interface Raid {
  readonly id: string;
  readonly formedAt: number;
  readonly memberIds: readonly number[];
  readonly exits: Map<number, number>;
  readonly defeated: Set<number>;
  readonly collapsed: Set<number>;
  firstExitAt?: number;
  lastExitAt?: number;
  firstContactAt?: number;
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
  lastBreachAt?: number;
  lastBreachCell?: GridPosition;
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
  private readonly unitCells = new Map<number, Set<Unit>>();
  private readonly raids = new Map<string, Raid>();
  private readonly navigation: EnemyNavigation;
  private readonly exteriorNavigation?: EnemyNavigation;
  private readonly raidNavigation?: EnemyNavigation;
  private readonly patrols: PatrolState[];
  private modifiers?: R1EnemyModifiers;
  private bossBody?: R1Body;
  private structureCache?: { revision: number; targets: readonly VisibleStructure[] };
  private nextProductionAt = Infinity;
  private departureNoticeUntil = 0;
  private earlyDefenders = 0;
  private readonly squads = new Map<number, Squad>();
  private nextSquadId = 1;
  private firstRallyAt?: number;
  private alarmSquadId?: number;
  private lastCampHitAt?: number;
  private campAlert?: EnemyObservation;
  private diagnosticsEnabled = false;
  private readonly tacticEvents: TacticEvent[] = [];
  private eventStart = 0;
  private blockedProductionLogAt = 0;
  private lastUpdateAt = 0;
  private readonly rallyKeys: ReadonlySet<number>;
  private readonly campScoutTargets: readonly (readonly GridPosition[])[];
  private raidExitAccess?: { readonly revision: number; readonly cells: readonly GridPosition[] };
  private rallyAccess?: { readonly revision: number; readonly cells: readonly GridPosition[] };
  private retryProductionAt = 0;
  private readonly singleTargets = new Map<number, readonly GridPosition[]>();
  private pursuitTargets?: readonly GridPosition[];
  private pursuitAt = 0;
  private readonly decisionStats = { decisions: 0, routes: 0, decisionTimeMs: 0, routeTimeMs: 0, productionBlocked: 0,
    attacksStarted: 0, attacksCancelled: 0, diedWithoutAttack: 0, ralliedWaves: 0, flankAssignments: 0, crossedBreaches: 0 };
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
    const groups = (pressure?.patrols ?? []).filter((group) => !pressure?.ai02 || group.source === "event");
    this.patrols = groups.map((group) => ({ group, initialSpawns: 0, nextAt: 0 }));
    this.navigation = new EnemyNavigation(map);
    const ai02 = pressure?.ai02;
    this.rallyKeys = new Set(ai02?.rallyCells.map((cell) => this.cellKey(cell)));
    if (ai02) {
      const exitKeys = new Set(ai02.exitCells.map((cell) => this.cellKey(cell)));
      const staging = (cell: GridPosition) => this.rallyKeys.has(this.cellKey(cell));
      this.exteriorNavigation = this.restrictNavigation((cell) => !staging(cell));
      this.raidNavigation = this.restrictNavigation((cell) => staging(cell) || exitKeys.has(this.cellKey(cell)));
    }
    const { col, row } = knownActivity;
    const survey = [{ col: col - 8, row: row - 5 }, { col: col - 5, row: row - 5 },
      { col: col - 2, row: row - 5 }, { col: col + 2, row: row - 5 }]
      .filter((cell) => map.isWalkable(cell) && !this.rallyKeys.has(this.cellKey(cell)))
    this.campScoutTargets = ai02 ? (survey.length ? survey : [knownActivity]).map((cell) => [cell]) : [];
    this.camp = { cell: campCell, hp: pressure?.campHp ?? campRules.hp, phase: ai02 ? "rallying" : "sleeping",
      rally: 0, departed: 0, wakeAt: ai02 ? 0 : campRules.sleepMs, passive: ai02 ? true : undefined };
    if (ai02) {
      this.nextProductionAt = pressure.productionMs;
      const player = cellCenter(knownActivity);
      for (const group of ai02.encounters) {
        const legal = new Set([group.entry, ...group.route].map((cell) => this.cellKey(cell)));
        for (let index = 0; index < group.count; index += 1) {
          if (!this.spawn(0, player, true, "patrol", group, (cell) => legal.has(this.cellKey(cell)))) break;
        }
      }
    }
  }

  private readonly map: TerrainMap;
  private readonly entry: GridPosition;
  private readonly knownActivity: GridPosition;
  private readonly onCampDestroyed?: (event: R1CampDestroyed) => void;
  private readonly pressure?: R1EnemyPressure;

  get enemies(): readonly Readonly<Unit>[] {
    return this.units;
  }

  get navigationTimeMs(): number {
    return this.navigation.searchTimeMs + (this.exteriorNavigation?.searchTimeMs ?? 0)
      + (this.raidNavigation?.searchTimeMs ?? 0) + this.decisionStats.routeTimeMs;
  }

  private get navigationSearches(): number {
    return this.navigation.searchCount + (this.exteriorNavigation?.searchCount ?? 0) + (this.raidNavigation?.searchCount ?? 0);
  }

  get firstAggroAt(): number | undefined { return this.firstDiscoveredAt; }

  private firstDiscoveredAt?: number;

  raidSnapshot() {
    const members = new Map(this.units.filter(({ raidId }) => raidId !== undefined).map((enemy) => [enemy.id, enemy]));
    return Array.from(this.raids.values(), (raid) => {
      const inside = raid.memberIds.filter((id) => members.has(id) && !raid.exits.has(id));
      return {
        id: raid.id, formedAt: raid.formedAt, memberIds: raid.memberIds,
        firstExitAt: raid.firstExitAt, lastExitAt: raid.lastExitAt, firstContactAt: raid.firstContactAt,
        exitedIds: Array.from(raid.exits.keys()), exitedAt: Object.fromEntries(raid.exits),
        defeatedIds: Array.from(raid.defeated), collapsedIds: Array.from(raid.collapsed), insideIds: inside,
        insideReasons: inside.map((id) => {
          const unit = members.get(id)!;
          return { id, reason: unit.waitReason ?? unit.stance };
        }),
        blocked: inside.flatMap((id) => {
          const reason = members.get(id)?.waitReason;
          return reason ? [{ id, reason }] : [];
        }),
      };
    });
  }

  capacitySnapshot() {
    return {
      live: this.units.length + Number(!!this.bossBody),
      simulated: this.units.reduce((count, unit) => count + Number(unit.deployed), Number(!!this.bossBody)),
      camp: this.liveSource("camp"), patrol: this.liveSource("patrol"),
      event: this.eventPopulation(), pathSearches: this.navigationSearches,
    };
  }

  setTacticsDiagnostics(enabled: boolean): void {
    this.diagnosticsEnabled = this.pressure?.tactics === true && enabled;
    if (!this.diagnosticsEnabled) {
      this.tacticEvents.length = 0;
      this.eventStart = 0;
    }
  }

  tacticsSnapshot() {
    if (!this.pressure?.tactics) return undefined;
    return {
      stats: { ...this.decisionStats },
      firstRallyAt: this.firstRallyAt,
      nextProductionAt: Number.isFinite(this.nextProductionAt) ? this.nextProductionAt : undefined,
      earlyDefendersRemaining: this.earlyDefenders,
      raids: this.pressure.ai02 ? this.raidSnapshot() : undefined,
      capacity: this.pressure.ai02 ? this.capacitySnapshot() : undefined,
      squads: Array.from(this.squads.values(), (squad) => ({
        id: squad.id, source: squad.source, sourceId: squad.sourceId, formedAt: squad.formedAt,
        memberIds: this.units.filter((enemy) => enemy.squadId === squad.id).map(({ id }) => id),
        task: squad.task?.order,
        path: squad.task && this.snapshotPath(squad.task),
        flank: squad.flank && { task: squad.flank.order, memberIds: squad.flank.members, path: squad.flank.path },
        regroup: squad.regroup && { task: squad.regroup.order, memberIds: squad.regroup.members },
        lastSeen: squad.lastSeen, alert: squad.alert, breach: squad.breach, exploredCount: squad.visited.size,
        discovered: Array.from(squad.structures.values()),
      })),
      units: this.units.map((unit) => ({
        id: unit.id, source: unit.source, sourceId: unit.sourceId, squadId: unit.squadId,
        bornAt: unit.bornAt, departedAt: unit.departedAt, stageAt: unit.stageAt, kind: unit.kind,
        hp: unit.hp, maxHp: unit.maxHp, wallDamage: unit.wallDamage, playerDamage: unit.playerDamage,
        stance: unit.stance, point: unit.point, waitReason: unit.waitReason, waitSince: unit.waitSince,
        passive: unit.passive, raidId: unit.raidId, aggroTargetId: unit.aggroTargetId, aggroAt: unit.aggroAt,
        investigation: unit.investigation,
        currentActionTarget: unit.wall?.id ?? unit.tower?.id ?? unit.observedStructure?.target.id
          ?? (unit.stance === "player" ? unit.aggroTargetId : undefined),
        waypoint: unit.waypoint, wall: unit.wall, firstEngagementAt: unit.firstEngagementAt,
        firstContactAt: unit.firstContactAt, firstDamageAt: unit.firstDamageAt, nextAttackAt: unit.nextAttackAt, swing: unit.swing,
      })),
      events: [...this.tacticEvents.slice(this.eventStart), ...this.tacticEvents.slice(0, this.eventStart)],
    };
  }

  private snapshotPath(plan: SquadPlan): GridPosition[] {
    const unit = this.units.find(({ squadOrder }) => squadOrder === plan.order);
    return unit ? observedPath(plan.route, tileAt(unit.point), this.map.columns).reverse() : [];
  }

  private recordTactic(event: TacticEvent): void {
    if (!this.diagnosticsEnabled) return;
    if (this.tacticEvents.length < 1_000) this.tacticEvents.push(event);
    else {
      this.tacticEvents[this.eventStart] = event;
      this.eventStart = (this.eventStart + 1) % this.tacticEvents.length;
    }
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
    if (this.pressure?.ai02) return this.eventPopulation() < AI02_ENEMIES.eventCapacity
      && this.units.length < AI02_ENEMIES.activeCapacity;
    return this.pressure !== undefined && this.units.length < this.pressure.globalLimit;
  }

  private liveSource(source: R1EnemySource): number {
    const { spawned, killed, collapsed } = this.sources[source];
    return spawned - killed - collapsed;
  }

  private eventPopulation(): number {
    return this.liveSource("event") + this.liveSource("boss-reinforcement") + Number(!!this.bossBody);
  }

  private ai02CapacityBlock(source: R1EnemySource): Camp["productionBlocked"] {
    const limits = AI02_ENEMIES;
    const amount = source === "camp" || source === "patrol" ? this.liveSource(source) : this.eventPopulation();
    const limit = source === "camp" ? limits.campCapacity : source === "patrol" ? limits.encounterCapacity : limits.eventCapacity;
    if (amount >= limit) return "source-cap";
    if (this.units.length + Number(!!this.bossBody) >= limits.activeCapacity) return "active-cap";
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
  discardInvalidTerrain(at?: number): void {
    for (let index = this.units.length - 1; index >= 0; index -= 1) {
      const enemy = this.units[index];
      if (enemy.point.y + enemy.radius <= this.map.firstInvalidRow * TILE_SIZE) continue;
      this.units.splice(index, 1);
      this.removeUnitAt(enemy, tileAt(enemy.point));
      if (enemy.source) this.sources[enemy.source].collapsed += 1;
      if (enemy.raidId) this.raids.get(enemy.raidId)?.collapsed.add(enemy.id);
      if (this.pressure?.tactics) this.tacticalRemoval(enemy, "collapse", at ?? this.lastUpdateAt);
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

  hitCamp(damage: number, at: number, origin?: Point): void {
    if (this.camp.hp === 0 || !Number.isSafeInteger(damage) || damage <= 0) return;
    this.camp.hp = Math.max(0, this.camp.hp - damage);
    if (this.pressure?.ai02) this.alarmAi02(at, cellCenter(this.camp.cell), origin, "camp");
    else if (this.pressure?.tactics) this.soundCampAlarm(at, origin);
    if (this.camp.hp === 0) {
      this.camp.phase = "destroyed";
      this.stats.campDestroyedAt = at;
      this.nextProductionAt = Infinity;
      this.earlyDefenders = 0;
      if (!this.pressure?.ai02) this.deploy(at, this.units.filter(({ deployed }) => !deployed), this.pressure?.tactics === true);
      this.camp.productionBlocked = undefined;
      this.onCampDestroyed?.({ type: "camp-destroyed", at, cell: this.camp.cell });
      return;
    }
    if (!this.pressure?.ai02) this.callDefenders(at);
  }

  hitEnemy(id: number, damage: number, at: number, origin?: Point): boolean {
    if (!Number.isFinite(damage) || damage <= 0 || (!this.pressure && !Number.isSafeInteger(damage))) return false;
    const index = this.units.findIndex((enemy) => enemy.id === id);
    if (index < 0) return false;
    const enemy = this.units[index];
    const previousHp = enemy.hp;
    enemy.hp = Math.max(0, Math.round((enemy.hp - damage) * 1000) / 1000);
    enemy.hitAt = at;
    const killed = enemy.hp === 0;
    if (killed) {
      this.units.splice(index, 1);
      this.removeUnitAt(enemy, tileAt(enemy.point));
      this.stats.killed += 1;
      if (enemy.source) this.sources[enemy.source].killed += 1;
      if (enemy.raidId) this.raids.get(enemy.raidId)?.defeated.add(enemy.id);
      if (this.pressure?.tactics) this.tacticalRemoval(enemy, "killed", at);
      this.countRally();
    }
    if (this.pressure?.ai02 && (enemy.source === "camp" || enemy.source === "patrol")) {
      if (enemy.passive && enemy.hp < previousHp) this.alarmAi02(at, enemy.point, origin, enemy.id);
    } else if (!enemy.deployed) {
      if (this.pressure?.tactics) this.soundCampAlarm(at, origin);
      this.callDefenders(at);
    } else if (this.pressure?.tactics && origin && enemy.squadId !== undefined) {
      const squad = this.squads.get(enemy.squadId);
      if (squad && (!squad.alert || at - squad.alert.at >= TACTICS.commitmentMs)) {
        squad.alert = this.impactBearing(enemy.point, origin, at, enemy.id);
      }
    }
    return killed;
  }

  touchGarrison(player: Point, at: number): boolean {
    if (!this.pressure?.ai02 || !this.camp.rally) return false;
    const reach = PLAYER_HALF_SIZE + rules.heavy.radius;
    const first = tileAt({ x: player.x - reach, y: player.y - reach });
    const last = tileAt({ x: player.x + reach, y: player.y + reach });
    const touched: Unit[] = [];
    for (let row = Math.max(0, first.row); row <= Math.min(last.row, this.map.rows - 1); row += 1) {
      for (let col = Math.max(0, first.col); col <= Math.min(last.col, this.map.columns - 1); col += 1) {
        for (const enemy of this.unitCells.get(this.cellKey({ col, row })) ?? []) {
          if (!enemy.passive || enemy.source !== "camp" || enemy.hp <= 0
            || boxDistance(enemy.point, player, PLAYER_HALF_SIZE) > enemy.radius + EPSILON
            || !this.canSee(enemy.point, player)) continue;
          touched.push(enemy);
        }
      }
    }
    if (!touched.length) return false;

    const playerCell = tileAt(player);
    const wakeRadius = AI02_ENEMIES.garrisonWakeRadiusTiles * TILE_SIZE;
    const members: number[] = [];
    // Measure every local alert from the guards in physical contact.
    for (const enemy of this.units) {
      if (!enemy.passive || enemy.source !== "camp" || enemy.hp <= 0) continue;
      const contact = touched.find((guard) => distance(guard.point, enemy.point) <= wakeRadius);
      if (!contact) continue;
      this.releaseAi02(enemy);
      members.push(enemy.id);
      if (touched.includes(enemy)) {
        this.recordTactic({ type: "garrison-contact", at, enemyId: enemy.id, source: enemy.source,
          cell: playerCell, from: enemy.point, to: player });
        this.discoverAi02(enemy, at, player, playerCell);
      } else enemy.investigation = { at, by: contact.id, source: "contact", cell: playerCell };
    }
    this.recordTactic({ type: "garrison-wake", at, source: "camp", sourceId: campRules.id, cell: playerCell, members });
    this.countRally();
    return true;
  }

  update(now: number, deltaMs: number, player: Point, hitPlayer: (damage: number, at: number) => void,
    isVisible?: (cell: GridPosition) => boolean): void {
    if (!Number.isFinite(now) || !Number.isFinite(deltaMs) || deltaMs <= 0) return;
    this.lastUpdateAt = now;
    let at = now - deltaMs;
    while (at < now - EPSILON) {
      const end = Math.min(now, at + (this.pressure?.ai02 ? R1.stepMs : STEP_MS));
      if (this.pressure?.ai02) {
        this.touchGarrison(player, end);
        this.produceAi02(end, player);
      } else this.produce(end, player);
      this.producePatrols(end, player, isVisible);
      if (this.pressure?.ai02) this.updateAi02(end, end - at, player, hitPlayer);
      if (this.pressure?.tactics) this.updateTacticalSquads(end, end - at, player, hitPlayer);
      else {
        for (const enemy of this.units) {
          if (enemy.deployed && (!this.pressure?.ai02 || (enemy.source !== "camp" && enemy.source !== "patrol"))) {
            this.advance(enemy, end, end - at, player, hitPlayer);
          }
        }
      }
      this.stats.wallAttackers = this.units.filter((enemy) => enemy.stance === "wall" && !!enemy.wall
        && this.map.getBuilding(enemy.wall.cell)?.id === enemy.wall.id).length;
      this.stats.peakWallAttackers = Math.max(this.stats.peakWallAttackers, this.stats.wallAttackers);
      at = end;
    }
    this.stats.pathSearches = this.navigationSearches + this.decisionStats.routes;
  }

  private callDefenders(at: number): void {
    if (this.camp.phase === "destroyed") return;
    if (this.camp.phase === "sleeping") {
      this.wake(at);
      this.earlyDefenders = this.pressure?.earlyGuardSize ?? campRules.earlyGuardSize;
    }
    this.deploy(at, this.units.filter(({ deployed }) => !deployed), this.pressure?.tactics === true);
  }

  private impactBearing(from: Point, to: Point | undefined, at: number, by: EnemyObservation["by"]): EnemyObservation {
    const range = to ? distance(from, to) : 0;
    const probe = range > EPSILON && to
      ? { x: from.x + (to.x - from.x) / range * TILE_SIZE * 4, y: from.y + (to.y - from.y) / range * TILE_SIZE * 4 }
      : cellCenter(this.entry);
    return { at, by, source: "impact-bearing", cell: tileAt(probe) };
  }

  private soundCampAlarm(at: number, origin: Point | undefined): void {
    const newAlarm = this.lastCampHitAt === undefined || at - this.lastCampHitAt >= rules.lastSeenMs;
    this.lastCampHitAt = at;
    if (!newAlarm) return;
    this.camp.lastAlarmAt = at;
    this.campAlert = this.impactBearing(cellCenter(this.camp.cell), origin, at, "camp");
    this.recordTactic({ type: "camp-alarm", source: "camp", sourceId: campRules.id, at, cell: this.campAlert.cell });
    for (const enemy of this.units) {
      if (enemy.source !== "camp" || enemy.squadId === undefined
        || distance(enemy.point, cellCenter(this.camp.cell)) > TILE_SIZE * 7) continue;
      const squad = this.squads.get(enemy.squadId);
      if (squad && squad.alert !== this.campAlert) {
        squad.alert = this.campAlert;
        squad.decisionAt = Math.min(squad.decisionAt, at);
      }
    }
  }

  private tacticalRemoval(enemy: Unit, reason: "killed" | "collapse", at: number): void {
    if (reason === "killed" && enemy.lastAttackAt === undefined) this.decisionStats.diedWithoutAttack += 1;
    this.recordTactic({ type: "removal", at, enemyId: enemy.id, squadId: enemy.squadId, source: enemy.source,
      sourceId: enemy.sourceId, reason, cell: tileAt(enemy.point) });
  }

  private wake(at: number): void {
    this.camp.wakeAt = at;
    this.camp.phase = "rallying";
    this.nextProductionAt = at + (this.pressure?.productionMs ?? campRules.productionMs);
  }

  private connectedRally(): readonly GridPosition[] {
    const revision = this.map.navigationRevision;
    if (this.rallyAccess?.revision === revision) return this.rallyAccess.cells;
    const cells: GridPosition[] = [];
    const entry = this.entry;
    if (this.rallyKeys.has(this.cellKey(entry)) && this.map.isWalkable(entry)) cells.push(entry);
    const visited = new Set(cells.map((cell) => this.cellKey(cell)));
    for (let index = 0; index < cells.length; index += 1) {
      for (const cell of this.map.getWalkableNeighbors(cells[index])) {
        const key = this.cellKey(cell);
        if (!this.rallyKeys.has(key) || visited.has(key)) continue;
        visited.add(key);
        cells.push(cell);
      }
    }
    this.rallyAccess = { revision, cells };
    return cells;
  }

  private ai02SpawnTiles(at: number, kind: Unit["kind"]): readonly GridPosition[] {
    const exits = this.pressure!.ai02!.exitCells;
    const occupiedRoutes = new Set<number>();
    const beyondFirstRaid = this.raids.size > 0;
    if (beyondFirstRaid) {
      for (const exit of exits) {
        for (const cell of cardinalCells(exit)) occupiedRoutes.add(this.cellKey(cell));
      }
      for (const unit of this.units) {
        if (!unit.raidId || this.raids.get(unit.raidId)?.exits.has(unit.id)) continue;
        const from = tileAt(unit.point);
        occupiedRoutes.add(this.cellKey(from));
        for (const cell of cardinalCells(from)) occupiedRoutes.add(this.cellKey(cell));
      }
    }
    const slots = this.connectedRally().filter((cell) => !occupiedRoutes.has(this.cellKey(cell)) && !this.map.getBuilding(cell))
      .map((cell) => ({ cell, occupied: this.occupiedAt(cell, true) }));
    const empty = slots.filter(({ occupied }) => occupied === 0).length;
    const pendingHeavies = kind === "soldier" ? this.upcomingHeavies(at) : 0;
    const reserve = kind === "soldier" && empty <= pendingHeavies;
    const canGroup = !pendingHeavies || empty <= AI02_ENEMIES.heavyWaveParkingRoom;
    const capacity = AI02_ENEMIES.passiveCellCapacity;
    const parkingPriority = ({ cell, occupied }: { cell: GridPosition; occupied: number }) => {
      if (reserve && !occupied) return capacity + 3;
      const nearExit = exits.some((exit) => gridDistance(cell, exit) <= 2);
      if (canGroup && !nearExit && occupied && occupied < AI02_ENEMIES.passiveGroupSize) return 0;
      if (!occupied) return nearExit ? 2 : 1;
      return 3 + occupied;
    };
    return slots.filter(({ occupied }) => occupied <= capacity - (kind === "heavy" ? capacity : 1))
      .sort((a, b) => parkingPriority(a) - parkingPriority(b)).map(({ cell }) => cell);
  }

  private strengthStage(at: number): R1StrengthStage | undefined {
    let stage: R1StrengthStage | undefined;
    for (const candidate of this.pressure?.stages ?? []) {
      if (candidate.atMs > at) break;
      stage = candidate;
    }
    return stage;
  }

  private upcomingHeavies(at: number): number {
    const productionMs = this.pressure!.productionMs;
    const remaining = AI02_ENEMIES.raidSize - this.camp.rally;
    let heavies = 0;
    for (let offset = 1; offset < remaining; offset += 1) {
      const ordinal = this.sources.camp.spawned + 1 + offset;
      const stage = this.strengthStage(at + productionMs * offset);
      if ((stage?.heavyEvery && ordinal % stage.heavyEvery === 0)
        || (stage?.eliteEvery && ordinal % stage.eliteEvery === 0)) heavies += 1;
    }
    return heavies;
  }

  private produceAi02(at: number, player: Point): void {
    if (this.camp.phase === "destroyed") return;
    if (this.camp.phase === "departing" && at >= this.departureNoticeUntil) this.camp.phase = "rallying";
    if (at >= this.nextProductionAt) {
      const capacityBlock = this.ai02CapacityBlock("camp");
      if (capacityBlock) this.camp.productionBlocked = capacityBlock;
      else if (at >= this.retryProductionAt) {
        if (this.spawn(at, player, false)) {
          this.nextProductionAt = at + this.pressure!.productionMs;
          this.camp.productionBlocked = undefined;
        } else {
          this.camp.productionBlocked = this.connectedRally().length ? "rally-occupied" : "entry-blocked";
          this.retryProductionAt = at + TACTICS.decisionMs;
        }
      }
      if (this.camp.productionBlocked && at >= this.blockedProductionLogAt) {
        this.blockedProductionLogAt = at + TACTICS.decisionMs;
        this.decisionStats.productionBlocked += 1;
        this.recordTactic({ type: "production-wait", at, source: "camp", sourceId: campRules.id, reason: this.camp.productionBlocked });
      }
    }
    if (this.camp.rally < AI02_ENEMIES.raidSize) return;
    const members = this.units.filter((unit) => unit.passive && unit.hp > 0
      && this.rallyKeys.has(this.cellKey(tileAt(unit.point)))).slice(0, AI02_ENEMIES.raidSize);
    if (members.length !== AI02_ENEMIES.raidSize) return;
    const id = `raid.${this.raids.size + 1}`;
    const memberIds = members.map((unit) => unit.id);
    this.raids.set(id, { id, formedAt: at, memberIds, exits: new Map(), defeated: new Set(), collapsed: new Set() });
    for (const unit of members) {
      unit.raidId = id;
      this.releaseAi02(unit);
    }
    this.camp.lastRaidAt = at;
    this.camp.phase = "departing";
    this.departureNoticeUntil = at + 1_000;
    this.decisionStats.ralliedWaves += 1;
    this.recordTactic({ type: "raid-formed", at, source: "camp", sourceId: campRules.id, members: memberIds });
    this.countRally();
  }

  private releaseAi02(enemy: Unit): void {
    enemy.passive = false;
    enemy.deployed = true;
    enemy.stance = "moving";
    enemy.nextSenseAt = 0;
    enemy.nextPathAt = 0;
    enemy.waypoint = undefined;
    enemy.sensedInRange = false;
  }

  private alarmAi02(at: number, atPoint: Point, origin: Point | undefined, by: EnemyObservation["by"]): void {
    this.camp.lastAlarmAt = at;
    this.camp.passive = false;
    const bearing = this.impactBearing(atPoint, origin, at, by);
    const members = this.units.filter(({ passive }) => passive);
    for (const unit of members) {
      this.releaseAi02(unit);
      unit.investigation = bearing;
    }
    this.recordTactic({ type: "camp-alarm", at, source: "camp", sourceId: campRules.id, cell: bearing.cell,
      members: members.map(({ id }) => id) });
    this.countRally();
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
    if (at >= this.nextProductionAt) {
      if (this.camp.rally < campRules.reserveLimit && this.spawn(at, player, false)) {
        this.nextProductionAt = at + (this.pressure?.productionMs ?? campRules.productionMs);
      } else if (this.diagnosticsEnabled && at >= this.blockedProductionLogAt) {
        this.blockedProductionLogAt = at + TACTICS.decisionMs;
        this.decisionStats.productionBlocked += 1;
        const active = this.units.length + (this.bossBody ? 1 : 0);
        const reason = this.camp.rally >= campRules.reserveLimit ? "reserve-cap"
          : active >= this.pressure!.globalLimit ? "active-cap"
            : this.units.filter(({ source }) => source === "camp").length >= this.pressure!.limits.camp ? "source-cap"
              : this.map.isWalkable(this.entry) ? "entry-occupied" : "entry-blocked";
        this.recordTactic({ type: "production-wait", at, source: "camp", sourceId: campRules.id, reason });
      }
    }
    const overdue = this.pressure?.tactics && this.firstRallyAt !== undefined && at >= this.firstRallyAt + TACTICS.rallyWaitMs;
    if (this.camp.rally >= campRules.rallySize || overdue) {
      if (this.pressure?.tactics) this.decisionStats.ralliedWaves += 1;
      this.deploy(at, this.units.filter(({ deployed }) => !deployed).slice(0, campRules.rallySize),
        false, overdue ? "rally-timeout" : "rally-complete");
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

  private deploy(at: number, squad: readonly Unit[], defend = false, reason = "released"): void {
    if (!squad.length) return;
    if (this.pressure?.tactics) {
      const previous = defend && this.alarmSquadId !== undefined ? this.squads.get(this.alarmSquadId) : undefined;
      const current = previous || this.createSquad(at, "camp", campRules.id);
      if (defend) {
        current.alert = this.campAlert;
        this.alarmSquadId = current.id;
      }
      this.joinSquad(current, squad, at);
      this.recordTactic({ type: "departed", at, source: "camp", sourceId: campRules.id, squadId: current.id,
        reason: defend ? "camp-alarm" : reason, members: squad.map(({ id }) => id) });
    }
    for (const enemy of squad) {
      enemy.deployed = true;
      enemy.stance = "moving";
    }
    if (this.camp.phase !== "destroyed") {
      this.camp.phase = "departing";
      this.departureNoticeUntil = at + 1_000;
    }
    this.camp.firstDepartureAt ??= at;
    this.camp.lastDepartureAt = at;
    this.camp.departed += squad.length;
    this.countRally();
  }

  private countRally(): void {
    this.camp.rally = this.units.filter((unit) => this.pressure?.ai02
      ? unit.passive && unit.hp > 0 && this.rallyKeys.has(this.cellKey(tileAt(unit.point))) : !unit.deployed).length;
    if (!this.camp.rally) this.firstRallyAt = undefined;
  }

  private spawn(at: number, player: Point, deploy: boolean, source: R1EnemySource = "camp",
    home?: R1PatrolRoute, canSpawn?: (cell: GridPosition) => boolean): boolean {
    const ai02 = this.pressure?.ai02;
    const ai02Regular = ai02 && (source === "camp" || source === "patrol");
    const entry = home?.entry ?? this.entry;
    if (!this.map.isWalkable(entry)) return false;
    if (ai02) {
      if (this.ai02CapacityBlock(source)) return false;
      if (source === "boss-reinforcement" && this.liveSource(source) >= this.pressure!.limits[source]) return false;
    } else if (this.pressure) {
      const active = this.units.length + (this.bossBody ? 1 : 0);
      if (active >= this.pressure.globalLimit
        || this.units.filter((unit) => unit.source === source).length >= this.pressure.limits[source]) return false;
    } else if (this.units.length >= campRules.activeLimit) return false;

    const id = this.stats.spawned + 1;
    const ordinal = this.sources[source].spawned + 1;
    const stage = this.strengthStage(at);
    const elite = !!stage?.eliteEvery && ordinal % stage.eliteEvery === 0;
    const heavy = stage ? ((stage.heavyEvery && ordinal % stage.heavyEvery === 0)
      || (home && home.tier >= 3 && ordinal % 3 === 0))
      : at >= campRules.heavyAfterMs && id % campRules.heavyEvery === 0;
    const kind = elite || heavy ? "heavy" : "soldier";
    const { hp: baseHp, radius, wallDamage, playerDamage } = rules[kind];
    const hp = (baseHp + (stage?.hpBonus ?? 0) + (elite ? 9 : 0)) * (ai02 ? AI02_ENEMIES.hpMultiplier : 1);
    const rallyBirth = ai02 && source === "camp" && !deploy;
    const tiles = rallyBirth ? this.ai02SpawnTiles(at, kind) : this.rallyTiles(entry);
    for (const tile of tiles) {
      if (canSpawn && !canSpawn(tile)) continue;
      if (ai02Regular && this.map.getBuilding(tile)) continue;
      const center = cellCenter(tile);
      const offsets = kind === "heavy" ? [0] : rallyBirth && !this.occupiedAt(tile, true) ? [0, ...POSITION_OFFSETS] : POSITION_OFFSETS;
      for (const y of offsets) {
        for (const x of offsets) {
          const point = { x: center.x + x, y: center.y + y };
          if (!this.canOccupy(point, radius, kind, player, undefined, !!rallyBirth)) continue;
          const enemy: Unit = {
            id, point, hp, radius, kind, home,
            bornAt: this.pressure?.tactics || ai02 ? at : undefined, stageAt: this.pressure?.tactics || ai02 ? stage?.atMs : undefined,
            maxHp: hp, source, sourceId: home?.id ?? campRules.id,
            role: elite ? "elite" : undefined,
            threat: elite ? 3 : kind === "heavy" ? 2 : 1,
            wallDamage: wallDamage + (stage?.wallDamageBonus ?? 0) + (elite ? 2 : 0),
            playerDamage: playerDamage + (stage?.playerDamageBonus ?? 0) + (elite ? 1 : 0),
            passive: ai02Regular ? source === "camp" && !deploy : undefined,
            deployed: source !== "camp" || (!!ai02 && deploy),
            stance: source === "camp" && !(ai02 && deploy) ? "rally" : "moving", nextAttackAt: 0,
            nextSenseAt: at + id % 4 * 24, seesPlayer: false, patrolIndex: id % directions.length,
            homeIndex: home ? id % Math.max(home.route.length, 1) : 0, nextPathAt: 0,
          };
          this.units.push(enemy);
          this.addUnitAt(enemy, tile);
          this.stats.spawned += 1;
          this.sources[source].spawned += 1;
          this.stats.peakActive = Math.max(this.stats.peakActive, this.units.length + (this.bossBody ? 1 : 0));
          if (this.pressure?.tactics) {
            this.recordTactic({ type: "birth", at, enemyId: id, source, sourceId: enemy.sourceId, cell: tile,
              hp, stageAt: stage?.atMs, wallDamage: enemy.wallDamage, playerDamage: enemy.playerDamage });
            if (!ai02Regular && source !== "camp" && home) {
              const existing = Array.from(this.squads.values()).find((squad) => squad.source === source && squad.sourceId === home.id);
              const current = existing ?? this.createSquad(at, source, home.id, home);
              this.joinSquad(current, [enemy], at);
            }
          }
          if (source === "camp") {
            this.camp.firstSpawnAt ??= at;
            if (deploy) {
              if (!ai02) this.deploy(at, [enemy], this.pressure?.tactics === true);
            }
            else {
              if (this.pressure?.tactics && this.firstRallyAt === undefined) {
                this.firstRallyAt = at;
                this.recordTactic({ type: "rallying", at, enemyId: enemy.id, source, sourceId: enemy.sourceId, cell: tile });
              }
              this.countRally();
            }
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

  private createSquad(at: number, source: R1EnemySource, sourceId: string, home?: R1PatrolRoute): Squad {
    const id = this.nextSquadId++;
    const squad: Squad = { id, source, sourceId, formedAt: at, home, cells: new Map(), structures: new Map(),
      visited: new Map(), revision: 0, decisionAt: at + id % 8 * R1.stepMs, patrolIndex: 0, scanIndex: 0, searchVisits: 0 };
    this.squads.set(id, squad);
    return squad;
  }

  private joinSquad(squad: Squad, members: readonly Unit[], at: number): void {
    for (const enemy of members) {
      enemy.squadId = squad.id;
      enemy.departedAt = at;
      this.observeCell(squad, enemy, tileAt(enemy.point), at, "contact");
    }
  }

  private updateAi02(at: number, elapsedMs: number, player: Point, hitPlayer: (damage: number, at: number) => void): void {
    const playerCell = tileAt(player);
    if (!this.pursuitTargets || at >= this.pursuitAt) {
      this.pursuitTargets = this.singleTarget(playerCell);
      this.pursuitAt = at + TACTICS.decisionMs;
    }
    for (const enemy of this.units) {
      if (!enemy.deployed || (enemy.source !== "camp" && enemy.source !== "patrol")) continue;
      this.advanceAi02(enemy, at, elapsedMs, player, playerCell, hitPlayer);
      const raid = enemy.raidId && this.raids.get(enemy.raidId);
      if (!raid || raid.exits.has(enemy.id) || this.rallyKeys.has(this.cellKey(tileAt(enemy.point)))) continue;
      raid.exits.set(enemy.id, at);
      raid.firstExitAt ??= at;
      raid.lastExitAt = at;
      enemy.departedAt = at;
      enemy.exitDiversion = undefined;
      this.camp.firstDepartureAt ??= at;
      this.camp.lastDepartureAt = at;
      this.camp.departed += 1;
      this.recordTactic({ type: "raid-exited", at, enemyId: enemy.id, source: "camp", cell: tileAt(enemy.point) });
    }
  }

  private singleTarget(cell: GridPosition): readonly GridPosition[] {
    const key = this.cellKey(cell);
    let target = this.singleTargets.get(key);
    if (!target) {
      if (this.singleTargets.size >= 32) {
        const oldest = this.singleTargets.keys().next();
        if (!oldest.done) this.singleTargets.delete(oldest.value);
      }
      target = [cell];
      this.singleTargets.set(key, target);
    }
    return target;
  }

  private discoverAi02(enemy: Unit, at: number, player: Point, playerCell: GridPosition): void {
    this.clearObservedStructure(enemy);
    enemy.aggroTargetId = R1.player.id;
    enemy.aggroAt = at;
    enemy.investigation = undefined;
    enemy.returning = undefined;
    enemy.exitDiversion = undefined;
    this.firstDiscoveredAt ??= at;
    this.recordTactic({ type: "permanent-aggro", at, enemyId: enemy.id, source: enemy.source,
      sourceId: enemy.sourceId, targetId: enemy.aggroTargetId, cell: playerCell, from: enemy.point, to: player });
    if (enemy.source !== "patrol") return;
    const observation: EnemyObservation = { at, by: enemy.id, source: "sight", cell: playerCell };
    for (const other of this.units) {
      if (other.sourceId === enemy.sourceId && !other.aggroTargetId && !other.investigation
        && distance(enemy.point, other.point) <= rules.senseRange) other.investigation = observation;
    }
  }

  private advanceAi02(enemy: Unit, at: number, elapsedMs: number, player: Point, playerCell: GridPosition,
    hitPlayer: (damage: number, at: number) => void): void {
    const inRange = (enemy.point.x - player.x) ** 2 + (enemy.point.y - player.y) ** 2 <= rules.senseRange ** 2;
    const gap = boxDistance(enemy.point, player, PLAYER_HALF_SIZE) - enemy.radius;
    const inContact = gap <= rules.attackRange + EPSILON && this.canSee(enemy.point, player);
    if (!enemy.aggroTargetId && inRange && (inContact || !enemy.sensedInRange || at >= enemy.nextSenseAt
      || enemy.sensedRevision !== this.map.navigationRevision)) {
      enemy.nextSenseAt = at + VISION_INTERVAL_MS;
      enemy.sensedRevision = this.map.navigationRevision;
      if (inContact || this.canSee(enemy.point, player)) this.discoverAi02(enemy, at, player, playerCell);
    }
    enemy.sensedInRange = inRange;
    this.updatePlayerSwing(enemy, at, player, hitPlayer, gap, inContact, "occluded");
    if (inContact && enemy.aggroTargetId) {
      this.tacticalContact(enemy, "player", at, playerCell);
      enemy.stance = "player";
      enemy.wall = undefined;
      enemy.tower = undefined;
      enemy.waypoint = undefined;
      this.clearWait(enemy);
      this.startPlayerSwing(enemy, at, player);
      return;
    }

    const from = tileAt(enemy.point);
    const raid = enemy.raidId && !this.raids.get(enemy.raidId)?.exits.has(enemy.id);
    const playerInside = this.rallyKeys.has(this.cellKey(playerCell));
    if (playerInside && enemy.aggroTargetId) enemy.exitDiversion = undefined;
    if (raid && !enemy.exitDiversion && enemy.waitSince !== undefined && !playerInside
      && at - enemy.waitSince >= TACTICS.commitmentMs && at >= (enemy.nextDiversionAt ?? 0)) {
      enemy.nextDiversionAt = at + TACTICS.decisionMs;
      enemy.exitDiversion = this.findRaidDiversion(enemy, from);
    }
    if (enemy.exitDiversion) {
      this.marchAi02(enemy, enemy.exitDiversion, true, at, elapsedMs, player, true, this.raidNavigation);
      return;
    }
    if (enemy.aggroTargetId) {
      this.marchAi02(enemy, this.pursuitTargets!, false, at, elapsedMs, player);
      return;
    }
    if (raid) {
      this.marchAi02(enemy, this.raidExitTargets(), true, at, elapsedMs, player, true, this.raidNavigation);
      return;
    }
    if (enemy.investigation?.source !== "contact" && this.advanceObservedStructure(enemy, from, at, elapsedMs, player)) return;
    if (enemy.investigation && at >= enemy.investigation.at + AI02_ENEMIES.investigateMs) {
      enemy.investigation = undefined;
      enemy.waypoint = undefined;
      enemy.marchTarget = undefined;
      enemy.returning = enemy.source === "camp" && this.camp.phase !== "destroyed";
    }
    if (enemy.investigation) {
      this.marchAi02(enemy, this.singleTarget(enemy.investigation.cell), true, at, elapsedMs, player);
      return;
    }
    if (enemy.returning && this.camp.phase !== "destroyed") {
      if (this.rallyKeys.has(this.cellKey(from)) && !this.map.getBuilding(from)
        && this.canOccupy(enemy.point, enemy.radius, enemy.kind, player, enemy, true)) {
        enemy.passive = true;
        enemy.deployed = false;
        enemy.returning = undefined;
        enemy.stance = "rally";
        enemy.wall = undefined;
        enemy.tower = undefined;
        enemy.waypoint = undefined;
        this.clearWait(enemy);
        this.countRally();
      } else {
        const parking = enemy.marchTarget && at < enemy.nextPathAt ? enemy.marchTarget[0]
          : this.ai02SpawnTiles(at, enemy.kind).find((cell) => !sameCell(cell, from));
        if (parking) this.marchAi02(enemy, this.singleTarget(parking), true, at, elapsedMs, player, false);
        else this.tacticalWait(enemy, "rally-occupied", at);
      }
      return;
    }
    if (enemy.source === "patrol" || enemy.home) this.patrolAi02(enemy, at, elapsedMs, player, from);
    else this.scoutAi02(enemy, from, at, elapsedMs, player);
  }

  private restrictNavigation(inArea: (cell: GridPosition) => boolean): EnemyNavigation {
    const map = this.map;
    return new EnemyNavigation({
      columns: map.columns, rows: map.rows,
      get revision() { return map.navigationRevision; },
      isWalkable: (cell) => inArea(cell) && map.isWalkable(cell),
      getBuilding: (cell) => inArea(cell) ? map.getBuilding(cell) : undefined,
      getAttackableBuilding: (cell) => inArea(cell) ? map.getAttackableBuilding(cell) : undefined,
    });
  }

  private raidExitTargets(): readonly GridPosition[] {
    const revision = this.map.navigationRevision;
    if (this.raidExitAccess?.revision === revision) return this.raidExitAccess.cells;
    const exits = this.pressure!.ai02!.exitCells;
    const exterior = exits.filter((exit) => this.campScoutTargets.some((target) =>
      this.exteriorNavigation!.march(exit, target, true, false).action.kind !== "unreachable"));
    const cells = exterior.length ? exterior : exits;
    this.raidExitAccess = { revision, cells };
    return cells;
  }

  private scoutAi02(enemy: Unit, from: GridPosition, at: number, elapsedMs: number, player: Point): void {
    const outside = this.exteriorNavigation!;
    const survey = this.campScoutTargets;
    const revision = this.map.navigationRevision;
    if (enemy.scoutRevision !== revision) {
      enemy.scoutRevision = revision;
      const index = enemy.id % survey.length;
      const order = [...survey.slice(index), ...survey.slice(0, index)];
      const route = order.find((target) => outside.march(from, target, true, false).action.kind !== "unreachable");
      enemy.scoutIndex = route ? survey.indexOf(route) : undefined;
      enemy.scoutReached = false;
    }
    const target = enemy.scoutIndex === undefined ? undefined : survey[enemy.scoutIndex];
    if (!target) {
      this.roamAi02(enemy, from, from, at, elapsedMs, player);
      return;
    }
    const center = target[0];
    if (gridDistance(from, center) <= 3) enemy.scoutReached = true;
    if (enemy.scoutReached) this.roamAi02(enemy, center, from, at, elapsedMs, player);
    else this.marchAi02(enemy, target, true, at, elapsedMs, player, false, outside);
  }

  private clearObservedStructure(enemy: Unit): void {
    if (!enemy.observedStructure) return;
    enemy.observedStructure = undefined;
    enemy.nextStructureSenseAt = undefined;
    enemy.wall = undefined;
    enemy.reservationUntil = undefined;
    this.releaseTower(enemy);
    if (enemy.stance === "wall") enemy.stance = "moving";
    enemy.waypoint = undefined;
    enemy.marchTarget = undefined;
    enemy.nextPathAt = 0;
    this.clearWait(enemy);
  }

  private canSeeStructure(from: Point, target: VisibleStructure): boolean {
    const center = cellCenter(target.cell);
    if (distance(from, center) > rules.senseRange) return false;
    if (target.kind !== "wall") return this.canSee(from, center);
    const impact = traceTowerRay(this.map, toTiles(from), toTiles(center), false);
    return impact?.blocker === "BLOCKED_BY_FRIENDLY_WALL" && sameCell(impact.cell, target.cell);
  }

  private advanceObservedStructure(enemy: Unit, from: GridPosition, at: number, elapsedMs: number, player: Point): boolean {
    const revision = this.map.navigationRevision;
    const observed = enemy.observedStructure;
    let target = observed?.target;
    if (observed && target) {
      const present = this.map.getAttackableBuilding(target.cell)?.id === target.id;
      if (!present || (observed.revision !== revision && !this.canApproachStructure(from, target))) {
        this.clearObservedStructure(enemy);
        target = undefined;
      } else observed.revision = revision;
    }
    if (!target && at >= (enemy.nextStructureSenseAt ?? 0)) {
      enemy.nextStructureSenseAt = at + VISION_INTERVAL_MS;
      let nearest = Infinity;
      for (const candidate of this.structureTargets()) {
        const gap = distance(enemy.point, cellCenter(candidate.cell));
        if (gap >= nearest || !this.canSeeStructure(enemy.point, candidate) || !this.canApproachStructure(from, candidate)) continue;
        target = candidate;
        nearest = gap;
      }
      if (target) {
        enemy.observedStructure = { target, revision };
        enemy.waypoint = undefined;
        enemy.marchTarget = undefined;
        this.clearWait(enemy);
        this.recordTactic({ type: "target-observed", at, enemyId: enemy.id, source: enemy.source,
          targetId: target.id, cell: target.cell, reason: target.kind, from: enemy.point });
      }
    }
    if (!target) return false;

    const exact = target.kind !== "wall";
    if (target.kind === "wall" && isNeighbor(from, target.cell)) {
      this.advanceWallFront(enemy, target.id, target.cell, at, elapsedMs, player, from);
    } else if (target.kind !== "wall" && this.inStructureContact(enemy, target) && this.canSeeStructure(enemy.point, target)) {
      enemy.tower = target;
      this.tacticalContact(enemy, target.kind, at, target.cell, target.id);
      this.advanceTower(enemy, target, at, elapsedMs, player);
    } else if (target.kind !== "wall" && sameCell(from, target.cell)) {
      this.advanceTower(enemy, target, at, elapsedMs, player);
    } else this.marchAi02(enemy, this.singleTarget(target.cell), exact, at, elapsedMs, player, false);
    return true;
  }

  private canApproachStructure(from: GridPosition, target: VisibleStructure): boolean {
    return this.navigation.march(from, this.singleTarget(target.cell), target.kind !== "wall", false).action.kind !== "unreachable";
  }

  private findRaidDiversion(enemy: Unit, from: GridPosition): readonly GridPosition[] | undefined {
    const exits = this.pressure!.ai02!.exitCells;
    const current = exits.reduce<GridPosition | undefined>((nearest, cell) => !nearest
      || gridDistance(from, cell) < gridDistance(from, nearest) ? cell : nearest, undefined);
    const room = enemy.kind === "heavy" ? rules.cellCapacity : 1;
    for (const cell of exits) {
      if (cell === current || !this.map.isWalkable(cell) || this.occupiedAt(cell) > rules.cellCapacity - room) continue;
      const target = this.singleTarget(cell);
      if (this.raidNavigation!.march(from, target, true, false).action.kind === "move") return target;
    }
  }

  private roamAi02(enemy: Unit, center: GridPosition, from: GridPosition, at: number, elapsedMs: number,
    player: Point): void {
    if (enemy.waypoint && this.shouldFinishTacticalStep(enemy, from, enemy.waypoint)
      && (enemy.waitSince === undefined || at - enemy.waitSince < TACTICS.decisionMs)) {
      this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
      return;
    }
    if (at < enemy.nextPathAt) return;
    enemy.nextPathAt = at + TACTICS.decisionMs;
    const searchRadius = Math.max(3, gridDistance(from, center));
    const lanes = cardinalCells(from).filter((cell) => !this.rallyKeys.has(this.cellKey(cell))
      && this.canStartLane(enemy, from, cell, player, elapsedMs));
    let options = lanes.filter((cell) => gridDistance(cell, center) <= searchRadius);
    if (!options.length && enemy.waitSince !== undefined && at - enemy.waitSince >= TACTICS.commitmentMs) {
      options = lanes.filter((cell) => gridDistance(cell, center) <= 5
        && this.pressure!.ai02!.exitCells.every((exit) => gridDistance(cell, exit) > 2));
    }
    const next = options[enemy.patrolIndex++ % options.length];
    if (!next) {
      this.tacticalWait(enemy, "scout-area-occupied", at);
      enemy.waypoint = undefined;
      return;
    }
    enemy.waypoint = this.laneWaypoint(enemy, from, next);
    this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
  }

  private patrolAi02(enemy: Unit, at: number, elapsedMs: number, player: Point, from: GridPosition): void {
    const route = enemy.home?.route;
    if (!route?.length) return;
    if (enemy.waypoint && this.shouldFinishTacticalStep(enemy, from, enemy.waypoint)
      && (enemy.waitSince === undefined || at - enemy.waitSince < TACTICS.decisionMs)) {
      this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
      return;
    }
    if (at < enemy.nextPathAt) return;
    const target = route[enemy.homeIndex];
    const center = cellCenter(target);
    enemy.homeIndex = (enemy.homeIndex + 1) % route.length;
    enemy.waypoint = this.map.isWalkable(target) && !sameCell(from, target) && this.canSee(enemy.point, center)
      ? center : undefined;
    enemy.nextPathAt = at + TACTICS.decisionMs;
    if (enemy.waypoint) this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
  }

  private marchAi02(enemy: Unit, targets: readonly GridPosition[], exact: boolean, at: number, elapsedMs: number,
    player: Point, allowBreach = true, navigation = this.navigation): void {
    const revision = this.map.navigationRevision;
    const from = tileAt(enemy.point);
    const currentWall = enemy.wall;
    const sameTopology = enemy.waypointRevision === revision;
    const sameTarget = enemy.marchTarget === targets;
    const validWall = currentWall && allowBreach && this.map.getBuilding(currentWall.cell)?.id === currentWall.id;
    if (validWall && sameTopology && sameTarget) {
      this.advanceWallFront(enemy, currentWall.id, currentWall.cell, at, elapsedMs, player, from);
      return;
    }
    if (this.stats.lastBreachCell && sameCell(from, this.stats.lastBreachCell)
      && enemy.crossedBreachAt !== this.stats.lastBreachAt) {
      enemy.crossedBreachAt = this.stats.lastBreachAt;
      this.decisionStats.crossedBreaches += 1;
      this.recordTactic({ type: "entered-breach", at, enemyId: enemy.id, cell: from, targetId: enemy.aggroTargetId });
    }
    if (!validWall) enemy.wall = undefined;
    const blocked = enemy.waitSince !== undefined && at - enemy.waitSince >= TACTICS.decisionMs;
    if (enemy.waypoint && sameTopology && !blocked && this.shouldFinishTacticalStep(enemy, from, enemy.waypoint)) {
      this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
      return;
    }
    enemy.waypoint = undefined;
    if (sameTarget && sameTopology && at < enemy.nextPathAt) return;
    enemy.marchTarget = targets;
    enemy.waypointRevision = revision;
    enemy.nextPathAt = at + TACTICS.decisionMs;
    this.decisionStats.decisions += 1;
    const { action, alternatives } = navigation.march(from, targets, exact, allowBreach);
    if (action.kind === "wall") {
      if (currentWall?.id !== action.wallId) enemy.wall = undefined;
      this.advanceWallFront(enemy, action.wallId, action.cell, at, elapsedMs, player, from);
      return;
    }
    enemy.wall = undefined;
    if (!enemy.swing && allowBreach) {
      const tower = this.findGroundStructure(enemy);
      if (tower && this.inStructureContact(enemy, tower)) {
        enemy.tower = tower;
        this.tacticalContact(enemy, tower.kind, at, tower.cell, tower.id);
        this.advanceTower(enemy, tower, at, elapsedMs, player);
        return;
      }
    }
    this.releaseTower(enemy);
    if (action.kind === "move") {
      let next = blocked ? [action.cell, ...(alternatives ?? [])].find((cell) =>
        this.canStartLane(enemy, from, cell, player, elapsedMs)) : action.cell;
      if (!next && enemy.waitSince !== undefined && at - enemy.waitSince >= TACTICS.commitmentMs) {
        const across = from.row === action.cell.row ? "col" : "row";
        next = cardinalCells(from).find((cell) => from[across] === cell[across]
          && navigation.isWalkable(cell)
          && this.canStartLane(enemy, from, cell, player, elapsedMs));
      }
      next ??= action.cell;
      enemy.waypoint = this.laneWaypoint(enemy, from, next);
    } else if (action.kind === "arrived" && !exact && this.canSee(enemy.point, player)) {
      enemy.waypoint = player;
      enemy.waypointAlong = undefined;
    }
    if (enemy.waypoint) this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
    else this.tacticalWait(enemy, action.kind === "arrived" ? "destination-reached" : "no-reachable-route", at);
  }

  private canStartLane(enemy: Unit, from: GridPosition, next: GridPosition, player: Point, elapsedMs: number): boolean {
    const room = rules.cellCapacity - (enemy.kind === "heavy" ? rules.cellCapacity : 1);
    if (!this.map.isWalkable(next) || this.occupiedAt(next) > room) return false;
    const target = this.laneWaypoint(enemy, from, next);
    const gap = distance(enemy.point, target);
    const step = Math.min(gap, rules[enemy.kind].speed * elapsedMs / 1_000) / gap;
    const test = { x: enemy.point.x + (target.x - enemy.point.x) * step,
      y: enemy.point.y + (target.y - enemy.point.y) * step };
    return this.canOccupy(test, enemy.radius, enemy.kind, player, enemy);
  }

  private updateTacticalSquads(at: number, elapsedMs: number, player: Point,
    hitPlayer: (damage: number, at: number) => void): void {
    const members = new Map<number, Unit[]>();
    for (const enemy of this.units) {
      if (!enemy.deployed || enemy.squadId === undefined) continue;
      const squad = this.squads.get(enemy.squadId);
      if (!squad) continue;
      const mates = members.get(squad.id);
      if (mates) mates.push(enemy);
      else members.set(squad.id, [enemy]);
      if (at < enemy.nextSenseAt) continue;
      enemy.nextSenseAt = at + VISION_INTERVAL_MS;
      const cell = tileAt(enemy.point);
      this.observeCell(squad, enemy, cell, at, "contact");
      squad.visited.set(this.cellKey(cell), at);
      if (this.insideHome(squad, tileAt(player)) && distance(enemy.point, player) <= rules.senseRange
        && this.canSee(enemy.point, player)) this.observePlayer(squad, enemy, player, at);
    }
    for (const [id, squad] of this.squads) {
      const group = members.get(id);
      if (!group?.length) {
        if (this.alarmSquadId !== id || this.earlyDefenders === 0) this.squads.delete(id);
        continue;
      }
      if (at >= squad.decisionAt) {
        squad.decisionAt = at + TACTICS.decisionMs;
        const begin = this.diagnosticsEnabled ? performance.now() : 0;
        this.decisionStats.decisions += 1;
        this.decideSquad(squad, group, at);
        this.updateRegroup(squad, group, at);
        if (this.diagnosticsEnabled) this.decisionStats.decisionTimeMs += performance.now() - begin;
      }
    }
    // A heavy already at the frontage can claim an open contact slot before later troops.
    for (const kind of ["heavy", "soldier"] as const) {
      for (const enemy of this.units) {
        if (enemy.kind !== kind || enemy.squadId === undefined) continue;
        const squad = this.squads.get(enemy.squadId);
        if (squad) this.advanceTactical(squad, enemy, at, elapsedMs, player, hitPlayer);
      }
    }
  }

  private cellKey(cell: GridPosition): number { return gridKey(cell, this.map.columns); }

  private insideHome(squad: Squad, cell: GridPosition): boolean {
    return !squad.home || distance(cellCenter(cell), cellCenter(squad.home.entry)) <= TILE_SIZE * 7;
  }

  private observePlayer(squad: Squad, enemy: Unit, point: Point, at: number): void {
    const cell = tileAt(point);
    const previous = squad.lastSeen;
    this.tacticalEngagement(enemy, at, cell);
    if (previous?.at === at) return;
    squad.lastSeen = { point: { ...point }, cell, at, by: enemy.id, source: "sight" };
    this.observeCell(squad, enemy, cell, at, "sight");
    if (!previous || !sameCell(previous.cell, cell) || at - previous.at > VISION_INTERVAL_MS * 2) {
      squad.searchVisits = 0;
      this.recordTactic({ type: "player-seen", at, enemyId: enemy.id, squadId: squad.id, cell, to: point });
    }
  }

  private observeCell(squad: Squad, enemy: Unit, cell: GridPosition, at: number, source: "sight" | "contact" | "breach"): void {
    if (!this.map.isActive(cell)) return;
    const key = this.cellKey(cell);
    const oldCell = squad.cells.get(key);
    const building = this.map.getAttackableBuilding(cell);
    const current: SeenCell = this.map.isWalkable(cell) ? "open" : building?.kind === "wall" ? "wall" : "closed";
    if (oldCell?.kind !== current) {
      squad.cells.set(key, { cell, kind: current });
      if (oldCell?.kind === "open" || current === "open") squad.revision += 1;
      if (oldCell && oldCell.kind !== "open" && current === "open") {
        this.recordTactic({ type: "opening-discovered", at, enemyId: enemy.id, squadId: squad.id, cell, reason: source });
      }
    }
    const previous = squad.structures.get(key);
    if (previous?.id === building?.id) return;
    if (previous) {
      const objective = squad.task?.order;
      if (current === "open" && previous.kind === "wall" && objective?.objective?.id === previous.id && source !== "breach") {
        squad.breach = { observation: { at, by: enemy.id, source: "breach", cell }, from: objective.destination };
      }
      squad.structures.delete(key);
      this.recordTactic({ type: "target-lost", at, squadId: squad.id, enemyId: enemy.id, targetId: previous.id,
        cell, reason: "confirmed-at-cell" });
    }
    if (!building || (building.kind !== "wall" && !this.map.isPassableStructure(building))) return;
    const kind = building.kind === "wall" ? "wall" : this.map.isBase(building) ? "base" : "tower";
    squad.structures.set(key, { id: building.id, kind, cell, at, by: enemy.id, source });
    this.recordTactic({ type: "target-observed", at, squadId: squad.id, enemyId: enemy.id, targetId: building.id, cell, reason: kind });
  }

  private scanLocalTerrain(squad: Squad, enemy: Unit, at: number): void {
    const from = tileAt(enemy.point);
    if (enemy.sensedCell && sameCell(enemy.sensedCell, from) && enemy.sensedRevision === this.map.revision) return;
    enemy.sensedCell = from;
    enemy.sensedRevision = this.map.revision;
    const origin = toTiles(enemy.point);
    const radius = Math.ceil(rules.senseRange / TILE_SIZE);
    for (let row = from.row - radius; row <= from.row + radius; row += 1) {
      for (let col = from.col - radius; col <= from.col + radius; col += 1) {
        const cell = { col, row };
        if (!this.map.isActive(cell)) continue;
        const point = cellCenter(cell);
        if (distance(enemy.point, point) > rules.senseRange) continue;
        const ray = traceTowerRay(this.map, origin, toTiles(point), false);
        if (!ray || sameCell(ray.cell, cell)) this.observeCell(squad, enemy, cell, at, "sight");
      }
    }
  }

  private knownOpen(squad: Squad, cell: GridPosition): boolean {
    return this.map.isActive(cell) && squad.cells.get(this.cellKey(cell))?.kind === "open" && this.insideHome(squad, cell);
  }

  private tacticalRoutes(squad: Squad, from: GridPosition, avoid?: ReadonlySet<number>): ObservedRoutes {
    const begin = this.diagnosticsEnabled ? performance.now() : 0;
    const result = observedRoutes(from, this.map.columns, (cell) =>
      this.knownOpen(squad, cell) && !avoid?.has(this.cellKey(cell)));
    this.decisionStats.routes += 1;
    if (this.diagnosticsEnabled) this.decisionStats.routeTimeMs += performance.now() - begin;
    return result;
  }

  private scoutDestination(squad: Squad, routes: ObservedRoutes, at: number, toward?: GridPosition, searchRadius?: number): GridPosition | undefined {
    const heading = { col: this.entry.col - this.camp.cell.col, row: this.entry.row - this.camp.cell.row };
    let best: GridPosition | undefined;
    let bestScore = -Infinity;
    for (const { cell, distance: steps } of routes.values()) {
      if (steps === 0 || steps > TACTICS.scoutSteps) continue;
      const remaining = toward ? gridDistance(cell, toward) : 0;
      if (searchRadius !== undefined && remaining > searchRadius) continue;
      const frontier = cardinalCells(cell).filter((side) => this.map.isActive(side) && this.insideHome(squad, side)
        && !squad.cells.has(this.cellKey(side))).length;
      const visitedAt = squad.visited.get(this.cellKey(cell));
      const recently = visitedAt !== undefined && at - visitedAt < 10_000;
      const advance = (cell.col - this.entry.col) * heading.col + (cell.row - this.entry.row) * heading.row;
      const score = steps + frontier * 2 + (toward ? -remaining * 3 : Math.min(2, advance) * 0.25)
        - (recently ? 12 : visitedAt === undefined ? 0 : 4);
      if (score > bestScore) {
        bestScore = score;
        best = cell;
      }
    }
    return best;
  }

  private setSquadTask(squad: Squad, order: Omit<EnemyOrder, "issuedAt" | "commitUntil">, at: number): void {
    const previous = squad.task?.order;
    if (previous?.kind === order.kind && sameCell(previous.destination, order.destination)
      && previous.objective?.id === order.objective?.id && previous.reason === order.reason) return;
    if (previous?.objective?.id !== order.objective?.id || !previous || !sameCell(previous.destination, order.destination)) {
      this.clearFlank(squad, at, "main-route-changed");
    }
    const next = { ...order, issuedAt: at, commitUntil: at + TACTICS.commitmentMs };
    const avoid = order.objective ? new Set([this.cellKey(order.objective.cell)]) : undefined;
    squad.task = { order: next, route: this.tacticalRoutes(squad, order.destination, avoid), revision: squad.revision };
    squad.waitingUntil = undefined;
    this.recordTactic({ type: "task", at, squadId: squad.id, cell: next.destination, targetId: next.objective?.id, reason: next.reason });
  }

  private clearFlank(squad: Squad, at: number, reason: string): void {
    if (!squad.flank) return;
    this.recordTactic({ type: "flank-ended", at, squadId: squad.id, cell: squad.flank.order.destination, reason,
      members: squad.flank.members });
    squad.flank = undefined;
    squad.flankCheck = undefined;
  }

  private decideSquad(squad: Squad, members: readonly Unit[], at: number): void {
    const previous = squad.task?.order;
    const anchor = previous?.destination ?? squad.home?.entry ?? this.entry;
    const main = members.filter(({ id }) => !squad.flank?.members.includes(id));
    const front = main.reduce((closest, member) => distance(member.point, cellCenter(anchor)) < distance(closest.point, cellCenter(anchor))
      ? member : closest, main[0] ?? members[0]);
    const wing = members.find(({ id }) => squad.flank?.members.includes(id));
    this.scanLocalTerrain(squad, front, at);
    if (wing) this.scanLocalTerrain(squad, wing, at);
    const scout = members[squad.scanIndex++ % members.length];
    if (scout !== front && scout !== wing && !sameCell(tileAt(scout.point), tileAt(front.point))) this.scanLocalTerrain(squad, scout, at);

    const from = tileAt(front.point);
    const fromKey = this.cellKey(from);
    const opened = squad.breach;
    const freshBreach = opened && (!previous || (previous.issuedAt <= opened.observation.at && previous.kind !== "cross-breach"));
    const targetStillKnown = !previous?.objective
      || squad.structures.get(this.cellKey(previous.objective.cell))?.id === previous.objective.id;
    const leaderArrived = !!previous && sameCell(from, previous.destination);
    const destinationKnown = !!previous && this.knownOpen(squad, previous.destination);
    const freshSighting = squad.lastSeen && at - squad.lastSeen.at <= rules.lastSeenMs
      && this.map.isActive(squad.lastSeen.cell) ? squad.lastSeen : undefined;
    const freshAlert = squad.alert && at - squad.alert.at <= rules.lastSeenMs ? squad.alert : undefined;
    const liveAlert = freshAlert?.by === "camp" && (!previous || (freshAlert.at >= previous.issuedAt && previous.observation !== freshAlert));
    const staleSearch = previous?.kind === "search" && (previous.observation?.source === "sight"
      ? !freshSighting || !sameCell(freshSighting.cell, previous.observation.cell) : !freshAlert || !!freshSighting);
    const fixedTask = previous?.kind === "siege" || previous?.kind === "approach";
    const hasBreachOrder = previous?.kind === "cross-breach" && at < previous.commitUntil;
    const speculativePursuit = squad.structures.size > 0 && (previous?.reason === "search-toward-last-sighting"
      || (previous?.reason === "investigate-impact-bearing" && previous.observation?.by !== "camp"
        && !sameCell(previous.destination, previous.observation!.cell)));
    const idle = previous?.kind === "scout" || previous?.kind === "regroup";
    const discoverable = idle && (!!freshSighting || !!freshAlert || squad.structures.size > 0);
    const holding = !!previous && previous.kind !== "cross-breach" && !staleSearch
      && (fixedTask || (!leaderArrived && !discoverable) || at < previous.commitUntil);
    const checkBypass = previous?.kind === "siege" && squad.task?.revision !== squad.revision
      && Array.from(squad.structures.values()).some(({ kind }) => kind === "base" || kind === "tower");
    if (destinationKnown && targetStillKnown && !freshBreach && !liveAlert && !checkBypass && !speculativePursuit
      && (hasBreachOrder || holding)) {
      if (squad.task!.revision !== squad.revision && (!leaderArrived || members.some((member) =>
        !squad.task!.route.has(this.cellKey(tileAt(member.point)))))) {
        const avoid = previous.objective ? new Set([this.cellKey(previous.objective.cell)]) : undefined;
        squad.task = { order: previous, route: this.tacticalRoutes(squad, previous.destination, avoid), revision: squad.revision };
      }
      if (squad.task!.route.has(fromKey)) {
        this.updateFlank(squad, members, from, at);
        return;
      }
    }

    let routes = squad.anchorRoutes?.revision === squad.revision && sameCell(squad.anchorRoutes.cell, from)
      ? squad.anchorRoutes.routes : undefined;
    if (!routes) {
      routes = this.tacticalRoutes(squad, from);
      squad.anchorRoutes = { cell: from, revision: squad.revision, routes };
    }
    if (checkBypass && !freshBreach && !liveAlert && destinationKnown && targetStillKnown) {
      if (this.assignStructure(squad, routes, members, from, at, true)) return;
      squad.task = { order: previous, route: this.tacticalRoutes(squad, previous.destination), revision: squad.revision };
      this.updateFlank(squad, members, from, at);
      return;
    }
    if (freshBreach && opened && routes.has(this.cellKey(opened.observation.cell))) {
      const hole = opened.observation.cell;
      const beyond = { col: hole.col * 2 - opened.from.col, row: hole.row * 2 - opened.from.row };
      const destination = this.knownOpen(squad, beyond) ? beyond : hole;
      this.setSquadTask(squad, { kind: "cross-breach", destination, reason: "wall-breached", observation: opened.observation }, at);
      return;
    }
    if (opened && previous?.kind === "cross-breach" && at >= previous.commitUntil) squad.breach = undefined;
    if (freshSighting && (freshAlert?.by === "camp" || staleSearch || !fixedTask)
      && routes.has(this.cellKey(freshSighting.cell)) && this.knownOpen(squad, freshSighting.cell)
      && this.assignSearch(squad, routes, from, freshSighting, at)) return;
    if (freshAlert && (freshAlert.by === "camp" || (!fixedTask && routes.has(this.cellKey(freshAlert.cell))
      && this.knownOpen(squad, freshAlert.cell))) && this.assignSearch(squad, routes, from, freshAlert, at)) return;
    if (this.assignStructure(squad, routes, members, from, at)) return;
    if (freshSighting && this.assignSearch(squad, routes, from, freshSighting, at)) return;
    if (freshAlert && this.assignSearch(squad, routes, from, freshAlert, at)) return;

    if (squad.home) {
      const next = squad.home.route[squad.patrolIndex % Math.max(1, squad.home.route.length)] ?? squad.home.entry;
      if (sameCell(from, next)) squad.patrolIndex += 1;
      const destination = squad.home.route[squad.patrolIndex % Math.max(1, squad.home.route.length)] ?? squad.home.entry;
      if (routes.has(this.cellKey(destination))) {
        this.setSquadTask(squad, { kind: "regroup", destination, reason: "patrol-route",
          observation: { at: squad.formedAt, cell: destination, by: front.id, source: "patrol-route" } }, at);
        return;
      }
    }
    const destination = this.scoutDestination(squad, routes, at);
    if (destination) {
      this.setSquadTask(squad, { kind: "scout", destination, reason: previous && !targetStillKnown
        ? "target-confirmed-gone" : previous && !destinationKnown ? "route-blocked" : "unexplored-branch" }, at);
    } else if (!previous || !sameCell(from, previous.destination) || at >= (squad.waitingUntil ?? 0)) {
      this.setSquadTask(squad, { kind: "regroup", destination: from, reason: "no-connected-observed-route" }, at);
      squad.waitingUntil = at + TACTICS.regroupMs;
    }
  }

  private assignSearch(squad: Squad, routes: ObservedRoutes, from: GridPosition, observation: EnemyObservation, at: number): boolean {
    const exact = routes.has(this.cellKey(observation.cell)) && this.knownOpen(squad, observation.cell);
    const atGoal = exact && sameCell(from, observation.cell);
    const lastSeen = observation.source === "sight";
    const justSeen = lastSeen && at - observation.at < VISION_INTERVAL_MS * 2;
    const searchingNearby = lastSeen && !justSeen && (atGoal || squad.searchVisits > 0);
    if (searchingNearby && squad.searchVisits >= 3) return false;
    const destination = exact && !searchingNearby && (!atGoal || justSeen) ? observation.cell
      : this.scoutDestination(squad, routes, at, observation.cell, searchingNearby ? 3 : undefined);
    if (!destination) return false;
    if (searchingNearby) squad.searchVisits += 1;
    const reason = !lastSeen ? "investigate-impact-bearing" : searchingNearby ? "search-around-last-sighting"
      : exact ? "last-player-sighting" : "search-toward-last-sighting";
    this.setSquadTask(squad, { kind: "search", destination, reason, observation }, at);
    return true;
  }

  private occupiedAt(cell: GridPosition, parking = false): number {
    let count = 0;
    const units = this.pressure?.ai02 ? this.unitCells.get(this.cellKey(cell)) : this.units;
    for (const enemy of units ?? []) {
      if ((parking || !enemy.passive) && sameCell(tileAt(enemy.point), cell)) {
        count += enemy.kind === "heavy" ? (parking ? AI02_ENEMIES.passiveCellCapacity : rules.cellCapacity) : 1;
      }
    }
    return count;
  }

  private assignStructure(squad: Squad, routes: ObservedRoutes, members: readonly Unit[], from: GridPosition, at: number,
    onlyPassable = false): boolean {
    let best: { objective: DiscoveredStructure; face: GridPosition; cost: number } | undefined;
    for (const objective of squad.structures.values()) {
      if (onlyPassable && objective.kind === "wall") continue;
      const face = observedAttackFace(routes, objective.cell, this.map.columns);
      if (!face) continue;
      const cost = face.distance + (objective.kind === "base" ? 0 : objective.kind === "tower" ? 12 : 24)
        + this.occupiedAt(face.cell) * 0.25;
      if (!best || cost < best.cost) best = { objective, face: face.cell, cost };
    }
    if (!best) return false;
    const { objective, face } = best;
    this.setSquadTask(squad, { kind: objective.kind === "wall" ? "siege" : "approach", destination: face, objective,
      observation: objective, reason: objective.kind === "wall" ? "known-wall-front" : "known-structure" }, at);
    this.updateFlank(squad, members, from, at);
    return true;
  }

  private updateFlank(squad: Squad, members: readonly Unit[], from: GridPosition, at: number): void {
    const plan = squad.task;
    const target = plan?.order.objective;
    if (!target || members.length < TACTICS.flankSize * 2) {
      this.clearFlank(squad, at, "too-few-members-or-no-target");
      return;
    }
    const width = this.map.columns;
    if (squad.flank) {
      const flank = squad.flank;
      const living = members.filter(({ id }) => flank.members.includes(id));
      if (living.length < TACTICS.flankSize || !flank.path.every((cell) => this.knownOpen(squad, cell))) {
        this.clearFlank(squad, at, living.length < TACTICS.flankSize ? "lost-wing-members" : "observed-flank-blocked");
      } else {
        if (flank.revision !== squad.revision) squad.flank = { ...flank, revision: squad.revision,
          route: this.tacticalRoutes(squad, flank.order.destination, flank.avoid) };
        return;
      }
    }
    const check = [target.id, this.cellKey(plan.order.destination), squad.revision, members.length].join("/");
    if (check === squad.flankCheck) return;
    squad.flankCheck = check;
    const rear = members.reduce((farthest, member) => gridDistance(tileAt(member.point), plan.order.destination)
      > gridDistance(tileAt(farthest.point), plan.order.destination) ? member : farthest, members[0]);
    const root = tileAt(rear.point);
    const mainPath = observedPath(plan.route, root, width).reverse();
    if (mainPath.length < 3) return;
    const begin = this.diagnosticsEnabled ? performance.now() : 0;
    const alternate = alternateAttackFace(mainPath, target.cell, width, (cell) => this.knownOpen(squad, cell),
      (cell) => this.occupiedAt(cell));
    this.decisionStats.routes += 1;
    if (this.diagnosticsEnabled) this.decisionStats.routeTimeMs += performance.now() - begin;
    if (!alternate) return;
    const route = this.tacticalRoutes(squad, alternate.cell, alternate.avoid);
    const choices = members.filter((member) => member.kind === "soldier" && route.has(this.cellKey(tileAt(member.point))))
      .sort((a, b) => route.get(this.cellKey(tileAt(a.point)))!.distance - route.get(this.cellKey(tileAt(b.point)))!.distance || a.id - b.id)
      .slice(0, TACTICS.flankSize);
    if (choices.length < TACTICS.flankSize || !plan.route.has(this.cellKey(from))) return;
    const memberIds = choices.map(({ id }) => id);
    const order: EnemyOrder = { ...plan.order, destination: alternate.cell, issuedAt: at,
      commitUntil: at + TACTICS.commitmentMs, reason: "observed-distinct-attack-face" };
    squad.flank = { order, route, revision: squad.revision, members: memberIds, path: alternate.path, avoid: alternate.avoid };
    this.decisionStats.flankAssignments += 1;
    this.recordTactic({ type: "flank", at, squadId: squad.id, targetId: target.id, cell: alternate.cell,
      members: memberIds, reason: order.reason });
  }

  private updateRegroup(squad: Squad, members: readonly Unit[], at: number): void {
    if (!squad.task) return;
    const separated = members.filter((member) => {
      const order = squad.flank?.members.includes(member.id) ? squad.flank : squad.task;
      if (order?.route.has(this.cellKey(tileAt(member.point)))) return false;
      return squad.regroup?.members.includes(member.id)
        || (member.waitReason === "awaiting-observed-route" && at - (member.waitSince ?? at) >= TACTICS.regroupMs);
    });
    if (!separated.length) {
      squad.regroup = undefined;
      return;
    }
    if (squad.regroup && at < squad.regroup.order.commitUntil) return;
    const from = tileAt(separated[0].point);
    const routes = this.tacticalRoutes(squad, from);
    const destination = this.scoutDestination(squad, routes, at, squad.task.order.destination) ?? from;
    const group = separated.filter((member) => routes.has(this.cellKey(tileAt(member.point))));
    const membersToRegroup = group.map(({ id }) => id);
    const order: EnemyOrder = { kind: "regroup", destination, issuedAt: at, commitUntil: at + TACTICS.regroupMs,
      reason: "separated-from-squad" };
    squad.regroup = { order, route: this.tacticalRoutes(squad, destination), revision: squad.revision, members: membersToRegroup };
    this.recordTactic({ type: "regroup", at, squadId: squad.id, cell: destination, reason: order.reason, members: membersToRegroup });
  }

  private advanceTactical(squad: Squad, enemy: Unit, at: number, elapsedMs: number, player: Point,
    hitPlayer: (damage: number, at: number) => void): void {
    const gap = boxDistance(enemy.point, player, PLAYER_HALF_SIZE) - enemy.radius;
    const inContact = gap <= rules.attackRange + EPSILON && this.insideHome(squad, tileAt(player)) && this.canSee(enemy.point, player);
    this.updatePlayerSwing(enemy, at, player, hitPlayer, gap, inContact, "occluded-or-away-from-patrol");
    if (inContact) {
      this.observePlayer(squad, enemy, player, at);
      this.tacticalContact(enemy, "player", at, tileAt(player));
      enemy.stance = "player";
      enemy.wall = undefined;
      enemy.tower = undefined;
      enemy.waypoint = undefined;
      this.clearWait(enemy);
      this.startPlayerSwing(enemy, at, player);
      return;
    }

    const from = tileAt(enemy.point);
    const directed = squad.flank?.members.includes(enemy.id) ? squad.flank : squad.task;
    const regroup = squad.regroup?.members.includes(enemy.id) && !directed?.route.has(this.cellKey(from)) ? squad.regroup : undefined;
    const plan = regroup ?? directed;
    if (!plan) {
      this.tacticalWait(enemy, "awaiting-squad-order", at);
      return;
    }
    const order = plan.order;
    if (enemy.squadOrder !== order) {
      enemy.squadOrder = order;
      enemy.waypoint = undefined;
      enemy.wall = undefined;
      enemy.tower = undefined;
      enemy.reservationUntil = undefined;
    }
    const objective = order.objective;
    if (objective && (sameCell(from, order.destination) || sameCell(from, objective.cell))) {
      this.advanceTacticObjective(squad, enemy, objective, at, elapsedMs, player, from);
      return;
    }

    if (order.kind === "cross-breach" && squad.breach) {
      const hole = squad.breach.observation.cell;
      if (sameCell(from, hole) && enemy.crossedBreachAt !== squad.breach.observation.at) {
        enemy.crossedBreachAt = squad.breach.observation.at;
        this.decisionStats.crossedBreaches += 1;
        this.recordTactic({ type: "entered-breach", at, squadId: squad.id, enemyId: enemy.id, cell: hole });
      }
    }
    enemy.wall = undefined;
    enemy.tower = undefined;
    if (enemy.waypoint && this.shouldFinishTacticalStep(enemy, from, enemy.waypoint)) {
      this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
      return;
    }
    enemy.waypoint = undefined;
    if (sameCell(from, order.destination)) {
      const sighting = order.kind === "search" && order.observation?.source === "sight" && squad.lastSeen;
      if (sighting && sameCell(sighting.cell, from) && at - sighting.at <= rules.lastSeenMs
        && distance(enemy.point, sighting.point) > enemy.radius + PLAYER_HALF_SIZE + 0.25) {
        this.followTactical(enemy, sighting.point, elapsedMs, player, at);
      } else this.tacticalWait(enemy, order.kind === "cross-breach" ? "clearing-breach" : "order-destination-reached", at);
      return;
    }
    const current = plan.route.get(this.cellKey(from));
    const next = current?.preceding !== undefined ? plan.route.get(current.preceding)?.cell
      : cardinalCells(from).find((cell) => this.knownOpen(squad, cell) && plan.route.has(this.cellKey(cell)));
    if (!next) {
      this.tacticalWait(enemy, "awaiting-observed-route", at);
      return;
    }
    if (!this.map.isWalkable(next)) {
      this.observeCell(squad, enemy, next, at, "contact");
      squad.decisionAt = Math.min(squad.decisionAt, at + R1.stepMs);
      this.tacticalWait(enemy, "observed-route-blocked", at);
      return;
    }
    enemy.waypoint = this.laneWaypoint(enemy, from, next);
    this.followTactical(enemy, enemy.waypoint, elapsedMs, player, at);
  }

  private laneWaypoint(enemy: Unit, from: GridPosition, next: GridPosition): Point {
    const center = cellCenter(next);
    const room = TILE_SIZE / 2 - enemy.radius - 0.25;
    // Preserve the physical ordering of lanes so adjacent units can turn without crossing.
    const fit = (value: number, midpoint: number) => Math.min(midpoint + room, Math.max(midpoint - room, value));
    enemy.waypointAlong = from.row === next.row ? "x" : "y";
    return { x: from.row === next.row ? center.x : fit(enemy.point.x, center.x),
      y: from.col === next.col ? center.y : fit(enemy.point.y, center.y) };
  }

  private updatePlayerSwing(enemy: Unit, at: number, player: Point, hitPlayer: (damage: number, at: number) => void,
    gap: number, inContact: boolean, obscuredReason: string): void {
    if (!enemy.swing || at < enemy.swing.resolvesAt) return;
    enemy.swing = undefined;
    if (inContact) {
      enemy.lastAttackAt = at;
      enemy.attackPoint = { ...player };
      this.stats.playerHits += 1;
      hitPlayer(enemy.playerDamage, at);
      this.tacticalImpact(enemy, "player", at, enemy.playerDamage, tileAt(player));
    } else {
      this.decisionStats.attacksCancelled += 1;
      this.recordTactic({ type: "player-swing-missed", at, squadId: enemy.squadId, enemyId: enemy.id, from: enemy.point,
        to: player, reason: gap > rules.attackRange + EPSILON ? "out-of-range" : obscuredReason });
    }
  }

  private startPlayerSwing(enemy: Unit, at: number, player: Point): void {
    if (enemy.swing || at < enemy.nextAttackAt) return;
    enemy.swing = { resolvesAt: at + TACTICS.swingMs, from: enemy.point, target: { ...player } };
    enemy.nextAttackAt = at + rules.playerAttackMs;
    this.decisionStats.attacksStarted += 1;
    this.recordTactic({ type: "player-swing-started", at, squadId: enemy.squadId, enemyId: enemy.id, from: enemy.point, to: player });
  }

  private shouldFinishTacticalStep(enemy: Unit, from: GridPosition, waypoint: Point): boolean {
    const destination = tileAt(waypoint);
    if (!this.map.isWalkable(destination) || distance(enemy.point, waypoint) <= EPSILON) return false;
    if (!sameCell(from, destination)) return true;
    const axis = enemy.waypointAlong;
    return axis !== undefined && Math.abs(enemy.point[axis] - waypoint[axis]) > 1.5;
  }

  private advanceTacticObjective(squad: Squad, enemy: Unit, objective: DiscoveredStructure, at: number, elapsedMs: number,
    player: Point, from: GridPosition): void {
    if (this.map.getAttackableBuilding(objective.cell)?.id !== objective.id) {
      this.observeCell(squad, enemy, objective.cell, at, "contact");
      squad.decisionAt = Math.min(squad.decisionAt, at + R1.stepMs);
      enemy.wall = undefined;
      this.releaseTower(enemy);
      this.tacticalWait(enemy, "target-gone", at);
      return;
    }
    if (objective.kind !== "wall") {
      const tower: PassableTarget = { kind: objective.kind, id: objective.id, cell: objective.cell };
      const center = cellCenter(tower.cell);
      const half = tower.kind === "base" ? R2.base.groundHalfSize : R1.tower.groundHalfSize;
      if (!this.canSee(enemy.point, center)) {
        this.tacticalWait(enemy, "target-occluded", at);
        return;
      }
      this.tacticalEngagement(enemy, at, objective.cell);
      if (boxDistance(enemy.point, center, half) <= enemy.radius + rules.attackRange + EPSILON) {
        this.clearWait(enemy);
        this.tacticalContact(enemy, tower.kind, at, objective.cell, objective.id);
        if (!enemy.swing) this.advanceTower(enemy, tower, at, elapsedMs, player);
      } else this.followTactical(enemy, center, elapsedMs, player, at);
      return;
    }

    this.advanceWallFront(enemy, objective.id, objective.cell, at, elapsedMs, player, from);
  }

  private advanceWallFront(enemy: Unit, id: string, cell: GridPosition, at: number, elapsedMs: number, player: Point,
    from: GridPosition): void {
    this.tacticalEngagement(enemy, at, cell);
    const previous = enemy.wall;
    if (previous && enemy.reservationUntil !== undefined && at >= enemy.reservationUntil && enemy.stance !== "wall") {
      enemy.rejectedSlot = { id: previous.id, slot: previous.slot, until: at + TACTICS.wallSlotMs };
      enemy.wall = undefined;
      enemy.reservationUntil = undefined;
      this.recordTactic({ type: "wall-slot-released", at, enemyId: enemy.id, squadId: enemy.squadId, cell: previous.side,
        targetId: previous.id, reason: "contact-slot-timeout" });
    }
    const contact = this.claimWall(enemy, id, cell, from, at);
    enemy.wall = contact;
    if (!contact) {
      this.tacticalWait(enemy, "frontage-full", at);
      return;
    }
    if (contact !== previous) enemy.reservationUntil = at + TACTICS.wallSlotMs;
    if (distance(enemy.point, contact.point) <= 0.7 && this.touchingWall(enemy, contact)) {
      this.tacticalContact(enemy, "wall", at, contact.cell, contact.id);
      if (enemy.stance !== "wall" || previous?.id !== contact.id || previous?.slot !== contact.slot) {
        enemy.nextAttackAt = Math.max(at, enemy.nextAttackAt);
      }
      enemy.stance = "wall";
      this.clearWait(enemy);
      if (!enemy.swing) this.attackWall(enemy, contact, at);
    } else this.followTactical(enemy, contact.point, elapsedMs, player, at);
  }

  private tacticalEngagement(enemy: Unit, at: number, cell: GridPosition): void {
    if (enemy.firstEngagementAt !== undefined) return;
    enemy.firstEngagementAt = at;
    this.recordTactic({ type: "engagement-entered", at, enemyId: enemy.id, squadId: enemy.squadId, cell });
  }

  private tacticalContact(enemy: Unit, reason: string, at: number, cell: GridPosition, targetId?: string): void {
    this.tacticalEngagement(enemy, at, cell);
    const raid = enemy.raidId && this.raids.get(enemy.raidId);
    if (raid) raid.firstContactAt ??= at;
    if (enemy.firstContactAt !== undefined) return;
    enemy.firstContactAt = at;
    this.recordTactic({ type: "legal-contact", at, enemyId: enemy.id, squadId: enemy.squadId, cell, reason, targetId, from: enemy.point });
  }

  private tacticalImpact(enemy: Unit, reason: string, at: number, damage: number, cell: GridPosition, targetId?: string): void {
    enemy.firstDamageAt ??= at;
    this.recordTactic({ type: "attack-hit", at, enemyId: enemy.id, squadId: enemy.squadId, reason, damage, cell, targetId, from: enemy.point });
  }

  private tacticalWait(enemy: Unit, reason: string, at: number): void {
    enemy.stance = "waiting";
    if (enemy.waitReason === reason) return;
    enemy.waitSince = at;
    enemy.waitReason = reason;
  }

  private clearWait(enemy: Unit): void {
    enemy.waitSince = undefined;
    enemy.waitReason = undefined;
  }

  private followTactical(enemy: Unit, point: Point, elapsedMs: number, player: Point, at: number): void {
    this.follow(enemy, point, elapsedMs, player, at);
    if (enemy.stance === "waiting") this.tacticalWait(enemy, "movement-occupied", at);
    else this.clearWait(enemy);
  }

  private noteBreach(enemy: Unit, front: WallTarget, at: number): void {
    if (enemy.squadId === undefined) return;
    const squad = this.squads.get(enemy.squadId);
    if (!squad) return;
    this.stats.lastBreachAt = at;
    this.stats.lastBreachCell = front.cell;
    const observation: EnemyObservation = { at, by: enemy.id, source: "breach", cell: front.cell };
    squad.breach = { observation, from: front.side };
    squad.decisionAt = Math.min(squad.decisionAt, at + R1.stepMs);
    this.observeCell(squad, enemy, front.cell, at, "breach");
    for (const other of this.units) {
      if (other.wall?.id !== front.id) continue;
      other.wall = undefined;
      other.reservationUntil = undefined;
      if (other.stance === "wall") other.stance = "moving";
    }
    this.recordTactic({ type: "wall-breached", at, enemyId: enemy.id, squadId: squad.id, cell: front.cell, targetId: front.id });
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

  private structureTargets(): readonly VisibleStructure[] {
    if (this.structureCache?.revision !== this.map.revision) {
      const targets: VisibleStructure[] = [];
      for (const building of this.map.getBuildings()) {
        const { id, cell } = building;
        if (this.map.isPassableStructure(building)) {
          targets.push({ id, cell, kind: this.map.isBase(building) ? "base" : "tower" });
        } else if (building.kind === "wall" && this.map.getAttackableBuilding(cell)) targets.push({ id, cell, kind: "wall" });
      }
      this.structureCache = { revision: this.map.revision, targets };
    }
    return this.structureCache.targets;
  }

  private findGroundStructure(enemy: Unit): PassableTarget | undefined {
    let closest: PassableTarget | undefined;
    let nearestDistance: number = rules.senseRange;
    for (const tower of this.structureTargets()) {
      if (tower.kind === "wall") continue;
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

  private inStructureContact(enemy: Unit, target: PassableTarget): boolean {
    const halfSize = target.kind === "base" ? R2.base.groundHalfSize : R1.tower.groundHalfSize;
    return boxDistance(enemy.point, cellCenter(target.cell), halfSize) <= enemy.radius + rules.attackRange + EPSILON;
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
      if (this.pressure?.tactics) this.tacticalImpact(enemy, tower.kind, attackAt, impact.damage, tower.cell, tower.id);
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
        const squad = enemy.squadId === undefined ? undefined : this.squads.get(enemy.squadId);
        if (squad) {
          this.observeCell(squad, enemy, tower.cell, attackAt, "contact");
          squad.decisionAt = Math.min(squad.decisionAt, attackAt + R1.stepMs);
        }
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

  private claimWall(enemy: Unit, id: string, tile: GridPosition, side: GridPosition, at?: number): WallTarget | undefined {
    if (!isNeighbor(tile, side)) return;
    const units = this.pressure?.ai02 ? this.unitCells.get(this.cellKey(side)) : this.units;
    const nearby = Array.from(units ?? []).filter((other) => other !== enemy && other.wall?.id === id && sameCell(other.wall.side, side));
    if (nearby.some(({ kind }) => kind === "heavy") || (enemy.kind === "heavy" && nearby.length)) return;
    if (enemy.wall?.id === id && sameCell(enemy.wall.side, side)) return enemy.wall;
    const center = cellCenter(tile);
    const touch = TILE_SIZE / 2 + enemy.radius + 0.25;
    const offsets = enemy.kind === "heavy" ? [0] : POSITION_OFFSETS;
    let nearest: WallTarget | undefined;
    for (const [slot, offset] of offsets.entries()) {
      if (nearby.some((other) => other.wall?.slot === slot) || (at !== undefined
        && enemy.rejectedSlot?.id === id && enemy.rejectedSlot.slot === slot && at < enemy.rejectedSlot.until)) continue;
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
      if (this.pressure?.tactics) this.tacticalImpact(enemy, "wall", attackAt, impact.damage, front.cell, front.id);
      if (impact.destroyed) {
        this.stats.firstBreachAt ??= attackAt;
        if (this.pressure?.ai02 && enemy.squadId === undefined) {
          this.stats.lastBreachAt = attackAt;
          this.stats.lastBreachCell = front.cell;
        } else if (this.pressure?.tactics) this.noteBreach(enemy, front, attackAt);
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
      if (this.pressure?.ai02) {
        const previous = tileAt(origin);
        const next = tileAt(candidate);
        if (!sameCell(previous, next)) {
          this.removeUnitAt(enemy, previous);
          this.addUnitAt(enemy, next);
        }
      }
      enemy.point = candidate;
      enemy.stance = "moving";
    } else enemy.stance = "waiting";
  }

  private addUnitAt(enemy: Unit, cell: GridPosition): void {
    if (!this.pressure?.ai02) return;
    const key = this.cellKey(cell);
    const bucket = this.unitCells.get(key);
    if (bucket) bucket.add(enemy);
    else this.unitCells.set(key, new Set([enemy]));
  }

  private removeUnitAt(enemy: Unit, cell: GridPosition): void {
    if (!this.pressure?.ai02) return;
    const key = this.cellKey(cell);
    const bucket = this.unitCells.get(key);
    bucket?.delete(enemy);
    if (!bucket?.size) this.unitCells.delete(key);
  }

  private canOccupy(point: Point, radius: number, kind: Unit["kind"], player: Point, self?: Unit, parking = false): boolean {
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
    const capacity = parking ? AI02_ENEMIES.passiveCellCapacity : rules.cellCapacity;
    let occupied = kind === "heavy" ? capacity : 1;
    if (this.pressure?.ai02) {
      const reach = radius + rules.heavy.radius;
      const start = worldToCell(point.x - reach, point.y - reach);
      const end = worldToCell(point.x + reach, point.y + reach);
      for (let row = start.row; row <= end.row; row += 1) {
        for (let col = start.col; col <= end.col; col += 1) {
          if (col < 0 || col >= this.map.columns || row < 0 || row >= this.map.rows) continue;
          const units = this.unitCells.get(this.cellKey({ col, row }));
          if (!units) continue;
          for (const other of units) {
            if (other === self || (self && !parking && other.passive)) continue;
            const separation = radius + other.radius - EPSILON;
            const gapSquared = (other.point.x - point.x) ** 2 + (other.point.y - point.y) ** 2;
            if (gapSquared < separation ** 2) {
              // A wake-up may inherit an overlap with a unit that was passing through.
              if (!self || parking || gapSquared + EPSILON < (other.point.x - self.point.x) ** 2
                + (other.point.y - self.point.y) ** 2) return false;
            }
            if (col === cell.col && row === cell.row) occupied += other.kind === "heavy" ? capacity : 1;
          }
        }
      }
      // Let a newly deployed group drain the tile it occupied while asleep.
      return occupied <= capacity || (!!self && !parking && sameCell(tileAt(self.point), cell));
    }
    for (const other of this.units) {
      if (other === self) continue;
      if (distance(other.point, point) < radius + other.radius - EPSILON) return false;
      if (sameCell(tileAt(other.point), cell)) occupied += other.kind === "heavy" ? rules.cellCapacity : 1;
    }
    return occupied <= rules.cellCapacity;
  }
}
