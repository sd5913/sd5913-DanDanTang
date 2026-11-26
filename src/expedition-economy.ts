import type { Building } from "./buildings.ts";
import { CONTROL_BUILDING_HP, PRODUCTION_LEVEL_ONE, productionAttributes } from "./building-balance.ts";
import { DIFFICULTY_PROFILES } from "./expedition-difficulty.ts";
import type { DifficultyEconomy, DifficultyId } from "./expedition-difficulty.ts";
import type { DefenseEvent } from "./defense-simulation.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";

export const CARD_KINDS = Object.freeze(["wall", "tower", "economy"] as const);
export type CardKind = typeof CARD_KINDS[number];
export type CardDrawFailure = "technology-missing" | "technology-destroyed" | "insufficient-funds";
export type TechnologyBuildFailure = "already-built" | "insufficient-funds";
type CardCounts = Readonly<Record<CardKind, number>>;

export interface EconomyExperiment {
  readonly tieredCraft?: boolean;
  readonly killDecay?: boolean;
}

export interface EconomyTotals {
  readonly balance: number;
  readonly killIncome: number;
  readonly productionIncome: number;
  readonly cardsMade: number;
  readonly cardSpend: number;
  readonly researchSpend: number;
  readonly miningIncome?: number;
  readonly technologySpend?: number;
  readonly towerCardsRecovered?: number;
  readonly towerDismantles?: number;
}

function newTotals() {
  return {
    killIncomeTenths: 0, productionIncomeTenths: 0, cardsMade: 0,
    towerCardsRecovered: 0, towerDismantles: 0,
    cardSpendTenths: 0, researchSpendTenths: 0, miningIncomeTenths: 0, technologySpendTenths: 0,
  };
}

const TENTHS_PER_COIN = 10;

export function toEconomyTenths(coins: number): number {
  return Math.round(coins * TENTHS_PER_COIN);
}

export function fromEconomyTenths(tenths: number): number {
  return tenths / TENTHS_PER_COIN;
}

export const ECONOMY_PROTOTYPE = Object.freeze({
  initialBalance: DIFFICULTY_PROFILES.baseline.economy.initialBalance,
  initialCards: DIFFICULTY_PROFILES.baseline.economy.initialCards,
  productionIntervalMs: PRODUCTION_LEVEL_ONE.intervalMs,
  productionAmount: PRODUCTION_LEVEL_ONE.amount,
  towerKillReward: 2,
  drawCost: 3,
  drawWeights: Object.freeze({ wall: 1, tower: 1, economy: 1 }),
  buildingHp: CONTROL_BUILDING_HP,
  technologyCell: Object.freeze({ col: 17, row: 90 }),
});

export const TECHNOLOGY_PROTOTYPE = Object.freeze({ researchCost: DIFFICULTY_PROFILES.baseline.economy.researchCost });

const DRAW_SALT = 0x9e37_79b9;
const DEFENSE_DRAW_SALT = 0xa511_e9b3;
const DRAW_WEIGHT = CARD_KINDS.reduce((total, kind) => total + ECONOMY_PROTOTYPE.drawWeights[kind], 0);
const CRAFT_TIERS = Object.freeze({ middleAfter: 3, middleCost: 6, highestAfter: 8, highestCost: 9 });
const KILL_DECAY = Object.freeze({ fullRewardKills: 8, reducedReward: 1 });

function nextDrawState(state: number): number {
  return (Math.imul(state, 1_664_525) + 1_013_904_223) >>> 0;
}

export class ExpeditionEconomy {
  readonly #map: TerrainMap;
  readonly #initialDrawState: number;
  readonly #initialDefenseDrawState: number;
  readonly #fixedTechnologyCell: GridPosition;
  readonly #rules: DifficultyEconomy;
  readonly #experiment: EconomyExperiment;
  #builtTechnology?: Building;
  #toolLevel: 1 | 2 = 1;
  #balanceTenths = 0;
  #cards: CardCounts = ECONOMY_PROTOTYPE.initialCards;
  #drawState = 0;
  #hasDrawnDefense = false;
  #productionMs = new WeakMap<GridPosition, number>();
  readonly #rewardedKills = new Set<number>();
  readonly #rewardedKillsByWave = new Map<number, number>();
  #totals = newTotals();

  constructor(
    map: TerrainMap, seed: number, technologyCell: GridPosition = ECONOMY_PROTOTYPE.technologyCell,
    difficulty: DifficultyId = "baseline", experiment: EconomyExperiment = {},
  ) {
    this.#map = map;
    this.#rules = DIFFICULTY_PROFILES[difficulty].economy;
    this.#experiment = difficulty === "challenge" ? { ...experiment } : {};
    this.#initialDrawState = (seed ^ DRAW_SALT) >>> 0;
    this.#initialDefenseDrawState = (seed ^ DEFENSE_DRAW_SALT) >>> 0;
    this.#fixedTechnologyCell = Object.freeze({ ...technologyCell });
    this.reset();
  }

  get balance(): number {
    return fromEconomyTenths(this.#balanceTenths);
  }

  get totals(): EconomyTotals {
    return {
      balance: this.balance,
      killIncome: fromEconomyTenths(this.#totals.killIncomeTenths),
      productionIncome: fromEconomyTenths(this.#totals.productionIncomeTenths),
      cardsMade: this.#totals.cardsMade,
      cardSpend: fromEconomyTenths(this.#totals.cardSpendTenths),
      researchSpend: fromEconomyTenths(this.#totals.researchSpendTenths),
      ...(this.#map.towerPlacement === "soil" ? {
        towerCardsRecovered: this.#totals.towerCardsRecovered,
        towerDismantles: this.#totals.towerDismantles,
      } : {}),
      ...(this.#rules.miningIncomeTenthsPerHp > 0
        ? { miningIncome: fromEconomyTenths(this.#totals.miningIncomeTenths) } : {}),
      ...(this.technologyBuildCost === undefined
        ? {} : { technologySpend: fromEconomyTenths(this.#totals.technologySpendTenths) }),
    };
  }

  get cards(): CardCounts {
    return this.#cards;
  }

  get drawCost(): number {
    if (this.#experiment.tieredCraft) {
      const { cardsMade } = this.#totals;
      if (cardsMade >= CRAFT_TIERS.highestAfter) return CRAFT_TIERS.highestCost;
      if (cardsMade >= CRAFT_TIERS.middleAfter) return CRAFT_TIERS.middleCost;
    }
    return ECONOMY_PROTOTYPE.drawCost;
  }

  get technologyBuildCost(): number | undefined { return this.#rules.technologyBuildCost; }

  get researchCost(): number { return this.#rules.researchCost; }

  get technologyCell(): GridPosition | undefined {
    if (this.technologyBuildCost === undefined) return this.#fixedTechnologyCell;
    const building = this.#builtTechnology;
    return building && this.#map.getBuilding(building.cell)?.id === building.id ? building.cell : undefined;
  }

  get toolLevel(): 1 | 2 {
    return this.#toolLevel;
  }

  get hasTechnology(): boolean {
    const cell = this.technologyCell;
    return cell !== undefined && this.#map.getBuilding(cell)?.kind === "technology";
  }

  handleEvent(event: DefenseEvent, waveId?: number): number {
    if (event.type !== "towerKill" || this.#rewardedKills.has(event.enemyId)) return 0;
    this.#rewardedKills.add(event.enemyId);
    let credit: number = ECONOMY_PROTOTYPE.towerKillReward;
    if (this.#experiment.killDecay && waveId !== undefined) {
      // Late kills consume the allowance of the wave that spawned the enemy.
      const rewarded = this.#rewardedKillsByWave.get(waveId) ?? 0;
      this.#rewardedKillsByWave.set(waveId, rewarded + 1);
      if (rewarded >= KILL_DECAY.fullRewardKills) credit = KILL_DECAY.reducedReward;
    }
    const creditTenths = toEconomyTenths(credit);
    this.#balanceTenths += creditTenths;
    this.#totals.killIncomeTenths += creditTenths;
    return credit;
  }

  creditMiningDamage(actualDamage: number): number {
    if (!Number.isSafeInteger(actualDamage) || actualDamage <= 0) return 0;
    const creditTenths = actualDamage * this.#rules.miningIncomeTenthsPerHp;
    if (!Number.isSafeInteger(creditTenths) || creditTenths <= 0) return 0;
    this.#balanceTenths += creditTenths;
    this.#totals.miningIncomeTenths += creditTenths;
    return fromEconomyTenths(creditTenths);
  }

  advance(deltaMs: number): void {
    if (!Number.isFinite(deltaMs) || deltaMs <= 0) return;
    for (const building of this.#map.getBuildings()) {
      if (building.kind !== "economy") continue;
      const { amount, intervalMs } = productionAttributes(this.#map.buildingBalance, building.level, this.#map.getBiome(building.cell));
      const elapsed = (this.#productionMs.get(building.cell) ?? 0) + deltaMs;
      const creditTenths = Math.floor(elapsed / intervalMs) * toEconomyTenths(amount);
      this.#balanceTenths += creditTenths;
      this.#totals.productionIncomeTenths += creditTenths;
      this.#productionMs.set(building.cell, elapsed % intervalMs);
    }
  }

  get drawFailure(): CardDrawFailure | undefined {
    if (!this.hasTechnology) {
      return this.technologyBuildCost !== undefined && !this.#builtTechnology ? "technology-missing" : "technology-destroyed";
    }
    return this.#balanceTenths < toEconomyTenths(this.drawCost) ? "insufficient-funds" : undefined;
  }

  drawCard(): CardKind | undefined {
    if (this.drawFailure) return undefined;
    const cost = toEconomyTenths(this.drawCost);
    // Each paid draw advances the regular stream, including a guaranteed result.
    this.#drawState = nextDrawState(this.#drawState);
    let ticket = Math.floor(this.#drawState / 0x1_0000_0000 * DRAW_WEIGHT);
    for (const kind of CARD_KINDS) {
      ticket -= ECONOMY_PROTOTYPE.drawWeights[kind];
      if (ticket >= 0) continue;
      const guarantee = this.#totals.cardsMade + 1 === this.#rules.guaranteedDefenseDraw && !this.#hasDrawnDefense;
      const granted = guarantee
        ? (nextDrawState(this.#initialDefenseDrawState) < 0x8000_0000 ? "wall" : "tower")
        : kind;
      this.#balanceTenths -= cost;
      this.#totals.cardsMade += 1;
      this.#totals.cardSpendTenths += cost;
      this.#hasDrawnDefense ||= granted === "wall" || granted === "tower";
      this.updateCards(granted, 1);
      return granted;
    }
    return undefined;
  }

  placeCard(kind: CardKind, cell: GridPosition): Building | undefined {
    if (!CARD_KINDS.includes(kind) || this.#cards[kind] <= 0) return undefined;
    const technology = this.technologyCell;
    if (technology && cell.col === technology.col && cell.row === technology.row) return undefined;
    const building = this.#map.placeBuilding(kind, cell);
    if (building) this.updateCards(kind, -1);
    return building;
  }

  recoverTowerCards(count: number): boolean {
    if (this.#map.towerPlacement !== "soil" || (count !== 1 && count !== 4)) return false;
    this.updateCards("tower", count);
    this.#totals.towerCardsRecovered += count;
    this.#totals.towerDismantles += 1;
    return true;
  }

  researchTool(): boolean {
    const cost = toEconomyTenths(this.researchCost);
    if (this.#toolLevel === 2 || !this.hasTechnology || this.#balanceTenths < cost) return false;
    this.#balanceTenths -= cost;
    this.#totals.researchSpendTenths += cost;
    this.#toolLevel = 2;
    return true;
  }

  get technologyFailure(): TechnologyBuildFailure | undefined {
    const cost = this.technologyBuildCost;
    if (cost === undefined) return undefined;
    if (this.hasTechnology) return "already-built";
    return this.#balanceTenths < toEconomyTenths(cost) ? "insufficient-funds" : undefined;
  }

  buildTechnology(cell: GridPosition): Building | undefined {
    const cost = this.technologyBuildCost;
    if (cost === undefined || this.technologyFailure) return undefined;
    const building = this.#map.placeBuilding("technology", cell);
    if (!building) return undefined;
    this.#builtTechnology = building;
    const costTenths = toEconomyTenths(cost);
    this.#balanceTenths -= costTenths;
    this.#totals.technologySpendTenths += costTenths;
    return building;
  }

  rebuildTechnology(): Building | undefined {
    if (this.technologyBuildCost !== undefined) return undefined;
    return this.#map.placeBuilding("technology", this.#fixedTechnologyCell);
  }

  reset(): void {
    const built = this.#builtTechnology;
    if (built) {
      this.#map.removeBuilding(built.cell, built.id);
      this.#builtTechnology = undefined;
    }
    if (this.technologyBuildCost === undefined && !this.rebuildTechnology()) {
      const cell = this.#fixedTechnologyCell;
      throw new Error(`Cannot place the technology facility at (${cell.col}, ${cell.row})`);
    }
    this.#toolLevel = 1;
    this.#balanceTenths = toEconomyTenths(this.#rules.initialBalance);
    this.#cards = this.#rules.initialCards;
    this.#drawState = this.#initialDrawState;
    this.#hasDrawnDefense = false;
    this.#productionMs = new WeakMap();
    this.#rewardedKills.clear();
    this.#rewardedKillsByWave.clear();
    this.#totals = newTotals();
  }

  private updateCards(kind: CardKind, change: number): void {
    this.#cards = Object.freeze({ ...this.#cards, [kind]: this.#cards[kind] + change });
  }
}
