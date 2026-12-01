import { R2 } from "./r2-config.ts";
import type { ResearchId } from "./r2-config.ts";
import type { GridPosition } from "./terrain.ts";

export const FULL_FORMS = ["form.shotgun", "form.extractor", "form.lookout", "form.gatling", "form.sniper"] as const;
export const FULL_ELEMENTS = ["element.gold", "element.wood", "element.water", "element.fire", "element.earth"] as const;
export const FULL_MODULES = ["module.gold", "module.wood", "module.water", "module.fire", "module.earth"] as const;

export type FullFormId = typeof FULL_FORMS[number];
export type FullTowerFormId = "form.basic" | FullFormId;
export type FullElementId = typeof FULL_ELEMENTS[number];
export type FullModuleId = typeof FULL_MODULES[number];
export type FullCardId = FullFormId | FullModuleId;
export type FullResearchId = ResearchId | "research.economy.extraction";
export type FullChoiceId = FullResearchId | FullCardId;
export type FullPattern = "square" | "line";
export type FullRotation = 0 | 1 | 2 | 3;
export type FullRecipeId = "recipe.gold.square" | "recipe.gold.line" | "recipe.wood" | "recipe.water" | "recipe.fire" | "recipe.earth";

export interface FullCardSource {
  readonly id: string;
  readonly cell: GridPosition;
}

export interface FullCardGrant {
  readonly cardId: FullCardId;
  readonly count: number;
  readonly sourceId: string;
}

export const FULL_BUILD = {
  schemaVersion: 1,
  contentVersion: "full-build.1",
  research: {
    prices: [12, 18, 24, 30],
    weights: { attribute: 3, module: 2, form: 1 },
    extraction: [1, 1.25, 1.5, 1.75],
    values: {
      ...R2.research.values,
      "research.player.vision": [3.5, 4.5, 5.5, 6.5],
      "research.tower.attack": [...R2.research.values["research.tower.attack"], 6, 7, 8, 9, 10, 11, 12],
      "research.tower.speed": [...R2.research.values["research.tower.speed"], 335, 305, 280, 255, 235, 215, 200],
      "research.tower.range": [...R2.research.values["research.tower.range"], 190, 200, 210, 220, 230, 240, 252],
    },
    unlocks: {
      "form.shotgun": ["research.tower.attack"],
      "form.extractor": ["research.tower.speed"],
      "form.lookout": ["research.tower.range"],
      "form.gatling": ["research.tower.attack", "research.tower.speed"],
      "form.sniper": ["research.tower.attack", "research.tower.range"],
    } satisfies Record<FullFormId, readonly ResearchId[]>,
  },
  cards: { landingRadiusTiles: 5 },
  terrain: { highlandAttackRangeBonusTiles: 1 },
  modules: {
    capacity: 2, size: 4, dismantleMs: 350,
    recipes: {
      "module.gold": { square: "recipe.gold.square", line: "recipe.gold.line" },
      "module.wood": "recipe.wood",
      "module.water": "recipe.water",
      "module.fire": "recipe.fire",
      "module.earth": "recipe.earth",
    },
    area: { radiusTiles: 0.8, damageMultiplier: 0.5, shotgunRadiusTiles: 1.5 },
    piercing: { targets: 3, damageMultiplier: 0.5 },
    fire: { damage: 1, periodMs: 1_000, durationMs: 3_000 },
    water: { slow: 0.25, maxSlow: 0.5, durationMs: 2_000 },
    wood: { heal: 1, durationMs: 5_000 },
    earth: { radiusTiles: 2, miningDamage: 1 },
  },
  forms: {
    "form.basic": { modules: true },
    "form.shotgun": {
      modules: true, damage: 3, damagePerLevel: 0.7, intervalMs: 2_500, intervalPerLevelMs: 65,
      rangeTiles: 1, rangePerLevelTiles: 0.025, coverageTiles: 1.25,
    },
    "form.extractor": {
      modules: false, rangeTiles: 4, rangePerLevelTiles: 0.15, intervalMs: 1_600, intervalPerLevelMs: 100,
      shares: 2, goldPerShare: 1,
    },
    "form.lookout": {
      modules: false, projectionTiles: 8, projectionPerLevelTiles: 0.2,
      radiusTiles: 3, levelsPerRadiusTile: 5, durationMs: 10_000, cooldownMs: 30_000, wallDamageMultiplier: 0.5,
    },
    "form.gatling": {
      modules: true, damage: 1, damagePerLevel: 0.3, intervalMs: 280, intervalPerLevelMs: 18, minIntervalMs: 100,
      rangeTiles: 3, rangePerLevelTiles: 0.12,
    },
    "form.sniper": {
      modules: true, damage: 5, damagePerLevel: 0.8, intervalMs: 1_600, intervalPerLevelMs: 45,
      rangeTiles: 8, rangePerLevelTiles: 0.4,
    },
  },
} as const;

export function moduleForElement(elementId: FullElementId): FullModuleId {
  return FULL_MODULES[FULL_ELEMENTS.indexOf(elementId)];
}
