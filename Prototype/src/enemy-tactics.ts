import type { Point } from "./player.ts";
import type { GridPosition } from "./terrain.ts";

export const TACTICS = {
  decisionMs: 200,
  commitmentMs: 2_000,
  rallyWaitMs: 6_000,
  regroupMs: 1_500,
  swingMs: 160,
  wallSlotMs: 1_200,
  flankSize: 2,
  flankRatio: 1.5,
  scoutSteps: 5,
  routeSteps: 64,
  routeCells: 640,
} as const;

export const AI02_ENEMIES = {
  raidSize: 50,
  hpMultiplier: 2,
  campCapacity: 100,
  encounterCapacity: 36,
  eventCapacity: 24,
  activeCapacity: 160,
  passiveCellCapacity: 8,
  passiveGroupSize: 2,
  heavyWaveParkingRoom: 7,
  garrisonWakeRadiusTiles: 2,
  investigateMs: 6_000,
} as const;

export type TaskKind = "scout" | "approach" | "siege" | "cross-breach" | "search" | "regroup";
export type ObservationSource = "sight" | "contact" | "impact-bearing" | "breach" | "patrol-route";

export interface EnemyObservation {
  readonly at: number;
  readonly by: number | "camp";
  readonly source: ObservationSource;
  readonly cell: GridPosition;
}

export interface DiscoveredStructure extends EnemyObservation {
  readonly id: string;
  readonly kind: "base" | "tower" | "wall";
}

export interface EnemyOrder {
  readonly kind: TaskKind;
  readonly destination: GridPosition;
  readonly issuedAt: number;
  readonly commitUntil: number;
  readonly reason: string;
  readonly objective?: DiscoveredStructure;
  readonly observation?: EnemyObservation;
}

export interface PlayerSighting extends EnemyObservation {
  readonly point: Point;
}

export type SeenCell = "open" | "closed" | "wall";

export interface RouteNode {
  readonly cell: GridPosition;
  readonly distance: number;
  readonly preceding?: number;
}

export type ObservedRoutes = ReadonlyMap<number, RouteNode>;

export function gridKey({ col, row }: GridPosition, columns: number): number {
  return row * columns + col;
}

export function cardinalCells({ col, row }: GridPosition): readonly GridPosition[] {
  return [{ col, row: row - 1 }, { col: col + 1, row }, { col, row: row + 1 }, { col: col - 1, row }];
}

export function gridDistance(a: GridPosition, b: GridPosition): number {
  return Math.abs(a.col - b.col) + Math.abs(a.row - b.row);
}

/** Flood only the supplied observed component. The root is already known to be reachable. */
export function observedRoutes(root: GridPosition, columns: number, walkable: (cell: GridPosition) => boolean,
  maxSteps: number = TACTICS.routeSteps): ObservedRoutes {
  const rootIndex = gridKey(root, columns);
  const routes = new Map<number, RouteNode>([[rootIndex, { cell: root, distance: 0 }]]);
  const queue = [rootIndex];
  for (let head = 0; head < queue.length && queue.length < TACTICS.routeCells; head += 1) {
    const current = queue[head];
    const from = routes.get(current)!;
    if (from.distance >= maxSteps) continue;
    for (const cell of cardinalCells(from.cell)) {
      if (cell.col < 0 || cell.col >= columns || cell.row < 0) continue;
      const index = gridKey(cell, columns);
      if (routes.has(index) || !walkable(cell)) continue;
      routes.set(index, { cell, distance: from.distance + 1, preceding: current });
      queue.push(index);
      if (queue.length >= TACTICS.routeCells) break;
    }
  }
  return routes;
}

export function observedPath(routes: ObservedRoutes, target: GridPosition, columns: number): GridPosition[] {
  const path: GridPosition[] = [];
  let node = routes.get(gridKey(target, columns));
  while (node) {
    path.push(node.cell);
    node = node.preceding === undefined ? undefined : routes.get(node.preceding);
  }
  return path.reverse();
}

export function observedAttackFace(routes: ObservedRoutes, target: GridPosition, columns: number,
  occupied: (cell: GridPosition) => number = () => 0): RouteNode | undefined {
  let best: RouteNode | undefined;
  let cost = Infinity;
  for (const face of cardinalCells(target)) {
    if (face.col < 0 || face.col >= columns) continue;
    const node = routes.get(gridKey(face, columns));
    if (!node) continue;
    const nextCost = node.distance + occupied(face) * 0.25;
    if (nextCost < cost) {
      best = node;
      cost = nextCost;
    }
  }
  return best;
}

export interface AlternateApproach {
  readonly cell: GridPosition;
  readonly path: readonly GridPosition[];
  readonly avoid: ReadonlySet<number>;
}

/**
 * An alternate face needs a second observed route from the junction. Removing the
 * main route after its root excludes paths that only branch after the same throat.
 */
export function alternateAttackFace(mainPath: readonly GridPosition[], target: GridPosition,
  columns: number, walkable: (cell: GridPosition) => boolean, occupied: (cell: GridPosition) => number): AlternateApproach | undefined {
  if (mainPath.length < 3) return undefined;
  const length = Math.floor((mainPath.length - 1) * TACTICS.flankRatio);
  const avoid = new Set(mainPath.slice(1).map((cell) => gridKey(cell, columns)));
  avoid.add(gridKey(target, columns));
  const routes = observedRoutes(mainPath[0], columns,
    (cell) => !avoid.has(gridKey(cell, columns)) && walkable(cell), length);
  const alternate = observedAttackFace(routes, target, columns, occupied);
  if (!alternate || alternate.distance < 1) return undefined;
  return { cell: alternate.cell, path: observedPath(routes, alternate.cell, columns), avoid };
}
