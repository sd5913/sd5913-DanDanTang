import { R1 } from "./r1-config.ts";

export const BLUEPRINT_IDS = ["blueprint.smg.i", "blueprint.smg.ii", "blueprint.smg.iii"] as const;
export type BlueprintId = typeof BLUEPRINT_IDS[number];
export type Tier = 1 | 2 | 3;

export const RESEARCH_POOLS = {
  tower: ["research.tower.attack", "research.tower.speed", "research.tower.range"],
  player: ["research.player.vision", "research.player.mining", "research.player.movement", "research.player.health"],
  economy: ["research.economy.mining", "research.economy.kills", "research.economy.production"],
} as const;
export type ResearchPool = keyof typeof RESEARCH_POOLS;
export type ResearchId = typeof RESEARCH_POOLS[ResearchPool][number];

const BASE_PRODUCTION_MS = 3_000;

export const R2 = {
  schemaVersion: 1,
  contentVersion: "r2.1",
  base: { id: "building.base", cost: 20, hp: 30, refund: 8, productionMs: BASE_PRODUCTION_MS, groundHalfSize: 8 },
  smg: {
    id: "weapon.smg", damage: 2, soilDamage: 1, range: R1.pistol.range, intervalMs: 90,
    magazine: 24, reloadMs: 1_200, trialReserve: 48,
  },
  tiers: {
    1: { id: "terrain.soil.i", hp: 5, reward: R1.economy.soilGold },
    2: { id: "terrain.soil.ii", hp: 30, reward: 3 },
    3: { id: "terrain.soil.iii", hp: 80, reward: 4 },
  } satisfies Record<Tier, { readonly id: string; readonly hp: number; readonly reward: number }>,
  pickup: { id: "interaction.blueprint", radius: 15, supplyGold: 15 },
  extraction: { id: "interaction.extraction", durationMs: 3_000, radius: 36 },
  research: {
    cap: 3,
    prices: [50, 100, 150],
    randomSalt: 0x52325f52,
    candidates: 3,
    values: {
      "research.tower.attack": [R1.tower.damage, 3, 4, 5],
      "research.tower.speed": [R1.tower.intervalMs, 480, 420, 370],
      "research.tower.range": [R1.tower.range, 156, 168, 180],
      "research.player.vision": [8, 9, 10, 11],
      "research.player.mining": [0, 1, 2, 3],
      "research.player.movement": [1, 1.1, 1.2, 1.3],
      "research.player.health": [R1.player.hp, 14, 16, 18],
      "research.economy.mining": [0, 1, 2, 3],
      "research.economy.kills": [0, 1, 2, 3],
      "research.economy.production": [BASE_PRODUCTION_MS, 2_500, 2_000, 1_500],
    } satisfies Record<ResearchId, readonly number[]>,
  },
} as const;

export function hasCompleteBlueprints(ids: readonly string[]): boolean {
  return BLUEPRINT_IDS.every((id) => ids.includes(id));
}
