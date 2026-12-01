import type { Point } from "./player.ts";

export type R1EnemySource = "camp" | "patrol" | "event" | "boss-reinforcement";

export interface R1Body {
  readonly id: number;
  readonly point: Point;
  readonly radius: number;
  readonly hp: number;
  readonly kind: "soldier" | "heavy";
  readonly hitAt?: number;
  readonly maxHp?: number;
  readonly source?: R1EnemySource;
  readonly sourceId?: string;
  readonly passive?: boolean;
  readonly aggroTargetId?: string;
  readonly aggroAt?: number;
  readonly role?: "elite" | "boss";
  readonly threat?: 1 | 2 | 3 | 4;
}

export interface R1Shot {
  readonly from: Point;
  readonly to: Point;
  readonly at: number;
  readonly source: "pistol" | "smg" | "tower";
  readonly hit: "soil" | "enemy" | "camp" | "blocked" | "miss";
}

export type R1Placement = "tower" | "wall" | "base" | "salvage";
