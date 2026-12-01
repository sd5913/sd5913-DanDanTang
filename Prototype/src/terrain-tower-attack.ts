import type { Point } from "./player.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";
import { PIERCING_BEAM_HALF_WIDTH, TARGET_DISTANCE_EPSILON, TOWER_ENEMY_RADIUS, traceTowerRay } from "./tower-attack.ts";

type RayMap = Pick<TerrainMap, "getCell" | "getBuilding"> & Partial<Pick<TerrainMap, "isGroundTower" | "isPassableStructure">>;
type AttackKind = "standard" | "piercing" | "burst";

export interface TowerFiringOrigin {
  readonly origin: Point;
  readonly normal?: Point;
}

export interface TerrainTowerMuzzle extends TowerFiringOrigin {
  readonly normal: Point;
  readonly index: number;
}

interface Candidate {
  readonly id: number;
  readonly point: Point;
}

interface TerrainTowerAttack {
  readonly from: Point;
  readonly to: Point;
  readonly ids: number[];
  readonly primaryId: number;
}

interface Aim {
  readonly shot: TerrainTowerAttack;
  readonly distanceSquared: number;
  readonly targetId: number;
  readonly muzzleIndex: number;
}

const SIDES = [{ x: 0, y: -1 }, { x: 1, y: 0 }, { x: 0, y: 1 }, { x: -1, y: 0 }] as const;
const EDGE_OFFSET = 1e-6;
const COVERAGE_SAMPLES = 40;
const ANGLE_EPSILON = 1e-5;
const PIERCING_TARGET_LIMIT = 4;

function openForRay(map: RayMap, cell: GridPosition): boolean {
  const center = { x: cell.col + 0.5, y: cell.row + 0.5 };
  return traceTowerRay(map, center, center, true, true) === undefined;
}

/** One edge-center barrel per passable terrain face, independent of movement. */
export function terrainTowerMuzzles(map: RayMap, cell: GridPosition): readonly TerrainTowerMuzzle[] {
  return SIDES.flatMap((normal, index) => {
    const neighbor = map.getCell({ col: cell.col + normal.x, row: cell.row + normal.y });
    if (neighbor?.terrain !== "empty" && neighbor?.terrain !== "water") return [];
    return [{
      origin: {
        x: cell.col + 0.5 + (0.5 + EDGE_OFFSET) * normal.x,
        y: cell.row + 0.5 + (0.5 + EDGE_OFFSET) * normal.y,
      },
      normal,
      index,
    }];
  });
}

/** Soil, stone, other structures, and boundaries block the entire centerline, including its starting cell. */
export function terrainTowerRayClear(map: RayMap, from: Point, to: Point): boolean {
  return traceTowerRay(map, from, to, true, true) === undefined;
}

/** Clip just before the first grid boundary that the centerline cannot cross. */
export function terrainTowerRayEnd(map: RayMap, from: Point, to: Point): Point {
  const impact = traceTowerRay(map, from, to, true, true);
  if (!impact) return to;
  const travel = Math.hypot(to.x - from.x, to.y - from.y);
  if (impact.progress <= 0 || travel === 0) return from;
  const progress = Math.max(0, impact.progress - EDGE_OFFSET / travel);
  return { x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress };
}

/**
 * Preview an outward sector or a full circle from a ground tower's center. Rays sampled about
 * obstructing grid corners prevent filling behind a nearby obstacle.
 */
export function terrainTowerCoverage(map: RayMap, firingPoint: TowerFiringOrigin, range: number): readonly Point[] {
  const { origin, normal } = firingPoint;
  if (!openForRay(map, { col: Math.floor(origin.x), row: Math.floor(origin.y) })) return [];
  const axis = normal ?? { x: 1, y: 0 };
  const half = normal ? Math.PI / 2 - ANGLE_EPSILON : Math.PI;
  const angles = new Set(Array.from({ length: COVERAGE_SAMPLES + 1 }, (_, i) =>
    -half + (2 * half * i) / COVERAGE_SAMPLES));

  for (let row = Math.ceil(origin.y - range); row <= origin.y + range; row += 1) {
    for (let col = Math.ceil(origin.x - range); col <= origin.x + range; col += 1) {
      const dx = col - origin.x;
      const dy = row - origin.y;
      const forward = dx * axis.x + dy * axis.y;
      if ((normal && forward <= 0) || dx ** 2 + dy ** 2 > range ** 2) continue;
      if ([{ col, row }, { col: col - 1, row }, { col, row: row - 1 }, { col: col - 1, row: row - 1 }]
        .every((cell) => openForRay(map, cell))) continue;
      const angle = Math.atan2(dy * axis.x - dx * axis.y, forward);
      for (const sample of [angle - ANGLE_EPSILON, angle, angle + ANGLE_EPSILON]) {
        if (sample > -half && sample < half) angles.add(sample);
      }
    }
  }

  const outline = [...angles].sort((a, b) => a - b).map((angle) => {
    const cos = Math.cos(angle);
    const sin = Math.sin(angle);
    return terrainTowerRayEnd(map, origin, {
      x: origin.x + range * (axis.x * cos - axis.y * sin),
      y: origin.y + range * (axis.y * cos + axis.x * sin),
    });
  });
  return [origin, ...outline];
}

function outward(muzzle: TerrainTowerMuzzle, position: Point): boolean {
  return (position.x - muzzle.origin.x) * muzzle.normal.x
    + (position.y - muzzle.origin.y) * muzzle.normal.y > TARGET_DISTANCE_EPSILON;
}

function piercingHits(origin: Point, direction: Point, reach: number, candidates: readonly Candidate[]): number[] {
  const hits: { id: number; progress: number }[] = [];
  for (const { id, point } of candidates) {
    const dx = point.x - origin.x;
    const dy = point.y - origin.y;
    const forward = dx * direction.x + dy * direction.y;
    const cross = Math.abs(dy * direction.x - dx * direction.y);
    const alongGap = Math.max(-forward, forward - reach, 0);
    const crossGap = Math.max(0, cross - PIERCING_BEAM_HALF_WIDTH);
    if (alongGap ** 2 + crossGap ** 2 > TOWER_ENEMY_RADIUS ** 2 + TARGET_DISTANCE_EPSILON) continue;
    const bodyReach = Math.sqrt(Math.max(0, TOWER_ENEMY_RADIUS ** 2 - crossGap ** 2));
    hits.push({ id, progress: Math.max(0, forward - bodyReach) });
  }
  hits.sort((a, b) => a.progress - b.progress || a.id - b.id);
  return hits.slice(0, PIERCING_TARGET_LIMIT).map(({ id }) => id);
}

function aimBetter(candidate: Aim, best: Aim | undefined): boolean {
  if (!best) return true;
  const hitDifference = candidate.shot.ids.length - best.shot.ids.length;
  if (hitDifference !== 0) return hitDifference > 0;
  const distanceDifference = candidate.distanceSquared - best.distanceSquared;
  if (Math.abs(distanceDifference) > TARGET_DISTANCE_EPSILON) return distanceDifference < 0;
  return candidate.targetId < best.targetId
    || (candidate.targetId === best.targetId && candidate.muzzleIndex < best.muzzleIndex);
}

export function selectTerrainTowerAttack(map: RayMap, muzzles: readonly TerrainTowerMuzzle[], kind: AttackKind,
  range: number, candidates: readonly Candidate[]): TerrainTowerAttack | undefined {
  const radiusSquared = (range + TOWER_ENEMY_RADIUS) ** 2 + TARGET_DISTANCE_EPSILON;
  let best: Aim | undefined;
  for (const muzzle of muzzles) {
    const { origin, index } = muzzle;
    if (!openForRay(map, { col: Math.floor(origin.x), row: Math.floor(origin.y) })) continue;
    const forwardCandidates = candidates.filter(({ point }) => outward(muzzle, point));
    for (const candidate of forwardCandidates) {
      const dx = candidate.point.x - origin.x;
      const dy = candidate.point.y - origin.y;
      const distanceSquared = dx ** 2 + dy ** 2;
      if (distanceSquared > radiusSquared) continue;
      if (kind !== "piercing" && !terrainTowerRayClear(map, origin, candidate.point)) continue;

      let to = candidate.point;
      let ids = [candidate.id];
      let primaryId = candidate.id;
      if (kind === "piercing") {
        const distance = Math.sqrt(distanceSquared);
        const direction = { x: dx / distance, y: dy / distance };
        to = terrainTowerRayEnd(map, origin, { x: origin.x + direction.x * range, y: origin.y + direction.y * range });
        const reach = Math.hypot(to.x - origin.x, to.y - origin.y);
        if (reach <= EDGE_OFFSET || distance > reach + TOWER_ENEMY_RADIUS + TARGET_DISTANCE_EPSILON) continue;
        ids = piercingHits(origin, direction, reach, forwardCandidates);
        if (!ids.length) continue;
        if (!ids.includes(primaryId)) primaryId = ids[0];
      }

      const aim = { shot: { from: origin, to, ids, primaryId }, distanceSquared,
        targetId: candidate.id, muzzleIndex: index };
      if (aimBetter(aim, best)) best = aim;
    }
  }
  return best?.shot;
}
