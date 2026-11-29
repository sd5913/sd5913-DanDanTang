import type { Point } from "./player.ts";

export interface R1Body {
  readonly id: number;
  readonly point: Point;
  readonly radius: number;
  readonly hp: number;
  readonly kind: "soldier" | "heavy";
  readonly hitAt?: number;
}

export interface R1Shot {
  readonly from: Point;
  readonly to: Point;
  readonly at: number;
  readonly source: "pistol" | "smg" | "tower";
  readonly hit: "soil" | "enemy" | "camp" | "blocked" | "miss";
}

export type R1Placement = "tower" | "wall" | "base" | "salvage";
