import { nextExpeditionRandomState } from "./generated-map.ts";
import { R1 } from "./r1-config.ts";
import { BLUEPRINT_IDS, hasCompleteBlueprints, R2, RESEARCH_POOLS } from "./r2-config.ts";
import type { BlueprintId, ResearchId, ResearchPool } from "./r2-config.ts";

export interface ResearchOffer {
  readonly id: number;
  readonly pool: ResearchPool;
  readonly choices: readonly ResearchId[];
}

type Denied = { readonly ok: false; readonly reason: "pending" | "exhausted" | "insufficient-gold" | "advanced-research" };
type ResearchPurchase = Denied | { readonly ok: true; readonly cost: number; readonly pending: ResearchOffer };

type ResearchEffects = Readonly<{
  towerDamage: number;
  towerIntervalMs: number;
  towerRange: number;
  visionRadius: number;
  soilDamageBonus: number;
  moveMultiplier: number;
  maxHp: number;
  miningBonus: number;
  killBonus: number;
  productionMs: number;
}>;

const randomRange = 0x1_0000_0000;

export class R2Progression {
  #levels = Object.fromEntries(Object.keys(R2.research.values).map((id) => [id, 0])) as Record<ResearchId, number>;
  #purchases: Record<ResearchPool, number> = { tower: 0, player: 0, economy: 0 };
  #pending?: ResearchOffer;
  #nextResearchId = 1;
  #productionRemainingMs: number = R2.base.productionMs;
  #random: number;
  #effects: ResearchEffects;
  readonly #values: Readonly<Record<ResearchId, readonly number[]>>;
  readonly #advanced: boolean;

  constructor(seed: number, values = R2.research.values as Readonly<Record<ResearchId, readonly number[]>>,
    advanced = false) {
    // Keep the exploration, base-map and research streams independent.
    this.#random = ((seed >>> 0) ^ R2.research.randomSalt) >>> 0;
    this.#values = values;
    this.#advanced = advanced;
    this.#effects = this.makeEffects();
  }

  get levels(): Readonly<Record<ResearchId, number>> { return this.#levels; }
  get purchases(): Readonly<Record<ResearchPool, number>> { return this.#purchases; }
  get pending(): ResearchOffer | undefined { return this.#pending; }
  get effects(): ResearchEffects { return this.#effects; }
  get productionRemainingMs(): number { return this.#productionRemainingMs; }

  cap(id: ResearchId): number { return this.#values[id].length - 1; }

  value(id: ResearchId, level = this.#levels[id]): number {
    return this.#values[id][Math.min(this.cap(id), level)];
  }

  price(pool: ResearchPool): number | undefined {
    if (!RESEARCH_POOLS[pool].some((id) => this.#levels[id] < this.cap(id))) return undefined;
    return this.researchPrice(pool, R2.research.prices);
  }

  buyResearch(pool: ResearchPool, availableGold: number): ResearchPurchase {
    if (this.#advanced) return { ok: false, reason: "advanced-research" };
    if (this.#pending) return { ok: false, reason: "pending" };
    const cost = this.price(pool);
    if (cost === undefined) return { ok: false, reason: "exhausted" };
    if (!(availableGold >= cost)) return { ok: false, reason: "insufficient-gold" };
    const choices = RESEARCH_POOLS[pool].filter((id) => this.#levels[id] < this.cap(id));
    if (choices.length > R2.research.candidates) {
      for (let index = 0; index < R2.research.candidates; index += 1) {
        const other = index + Math.floor(this.nextResearchRandom() * (choices.length - index));
        [choices[index], choices[other]] = [choices[other], choices[index]];
      }
    }
    this.#pending = Object.freeze({
      id: this.commitPurchase(pool),
      pool,
      choices: Object.freeze(choices.slice(0, R2.research.candidates)),
    });
    return { ok: true, cost, pending: this.#pending };
  }

  chooseResearch(id: number, choice: ResearchId): boolean {
    if (this.#pending?.id !== id || !this.#pending.choices.includes(choice)) return false;
    this.#pending = undefined;
    this.advanceLevel(choice);
    return true;
  }

  buyPermit(_availableGold: number): { readonly ok: false; readonly reason: "removed" } {
    return { ok: false, reason: "removed" };
  }

  advanceProduction(deltaMs: number, workingBase: boolean): number {
    if (!workingBase || !Number.isFinite(deltaMs) || deltaMs <= 0) return 0;
    if (deltaMs < this.#productionRemainingMs) {
      this.#productionRemainingMs -= deltaMs;
      return 0;
    }
    const elapsedAfterFirstCoin = deltaMs - this.#productionRemainingMs;
    const interval = this.#effects.productionMs;
    this.#productionRemainingMs = interval - elapsedAfterFirstCoin % interval;
    return 1 + Math.floor(elapsedAfterFirstCoin / interval);
  }

  protected researchPrice(pool: ResearchPool, prices: readonly number[]): number {
    return prices[Math.min(this.#purchases[pool], prices.length - 1)];
  }

  protected commitPurchase(pool: ResearchPool): number {
    this.#purchases[pool] += 1;
    return this.#nextResearchId++;
  }

  protected nextResearchRandom(): number {
    this.#random = nextExpeditionRandomState(this.#random);
    return this.#random / randomRange;
  }

  protected advanceLevel(id: ResearchId): void {
    this.#levels[id] += 1;
    this.#effects = this.makeEffects();
  }

  private makeEffects(): ResearchEffects {
    return {
      towerDamage: this.value("research.tower.attack"),
      towerIntervalMs: this.value("research.tower.speed"),
      towerRange: this.value("research.tower.range"),
      visionRadius: this.value("research.player.vision"),
      soilDamageBonus: this.value("research.player.mining"),
      moveMultiplier: this.value("research.player.movement"),
      maxHp: this.value("research.player.health"),
      miningBonus: this.value("research.economy.mining"),
      killBonus: this.value("research.economy.kills"),
      productionMs: this.value("research.economy.production"),
    };
  }
}

export type WeaponSlot = 1 | 2;
type Weapon = typeof R1.pistol | typeof R2.smg;
interface WeaponState {
  readonly definition: Weapon;
  readonly requiresReload: boolean;
  ammo: number;
  reserve: number | null;
  reloadUntil: number;
  nextShotAt: number;
}

function createWeapon(definition: Weapon, reserve: number | null, requiresReload = true): WeaponState {
  return { definition, requiresReload, ammo: definition.magazine, reserve, reloadUntil: 0, nextShotAt: 0 };
}

export interface BlueprintPickup {
  readonly added: boolean;
  readonly granted: boolean;
  readonly unlocked: boolean;
}

export class R2Weapons {
  #slot: WeaponSlot = 1;
  readonly #pistol: WeaponState;
  #smg?: WeaponState;
  #discovered = new Set<BlueprintId>();
  #archived: readonly BlueprintId[];
  #triggerReadyAt = 0;

  constructor(
    archivedBlueprints: readonly string[] = [],
    carrySmg = false,
    { pistolNeedsReload = true }: { readonly pistolNeedsReload?: boolean } = {},
  ) {
    this.#pistol = createWeapon(R1.pistol, null, pistolNeedsReload);
    this.#archived = Object.freeze(BLUEPRINT_IDS.filter((id) => archivedBlueprints.includes(id)));
    if (carrySmg && hasCompleteBlueprints(this.#archived)) this.#smg = createWeapon(R2.smg, null);
  }

  get slot(): WeaponSlot { return this.#slot; }
  get weapon(): Weapon { return this.current.definition; }
  get requiresReload(): boolean { return this.current.requiresReload; }
  get ammo(): number { return this.current.ammo; }
  get reserve(): number | null { return this.current.reserve; }
  get reloadUntil(): number { return this.current.reloadUntil; }
  get hasSmg(): boolean { return this.#smg !== undefined; }
  get hasUnlimitedSmg(): boolean { return this.#smg?.reserve === null; }
  get archivedBlueprints(): readonly BlueprintId[] { return this.#archived; }
  get discoveredBlueprints(): readonly BlueprintId[] { return BLUEPRINT_IDS.filter((id) => this.#discovered.has(id)); }
  get ownedBlueprints(): readonly BlueprintId[] {
    return BLUEPRINT_IDS.filter((id) => this.#archived.includes(id) || this.#discovered.has(id));
  }

  private get current(): WeaponState {
    return this.#slot === 2 && this.#smg ? this.#smg : this.#pistol;
  }

  switch(slot: WeaponSlot): boolean {
    if (slot === 2 && !this.#smg) return false;
    this.#slot = slot;
    return true;
  }

  discover(id: BlueprintId): BlueprintPickup {
    const added = !this.#archived.includes(id) && !this.#discovered.has(id);
    const granted = !this.#smg;
    const hadUnlimited = this.hasUnlimitedSmg;
    if (added) this.#discovered.add(id);
    const complete = hasCompleteBlueprints(this.ownedBlueprints);
    if (!this.#smg) this.#smg = createWeapon(R2.smg, complete ? null : R2.smg.trialReserve);
    else if (complete) this.#smg.reserve = null;
    return { added, granted, unlocked: !hadUnlimited && complete };
  }

  advance(now: number): void {
    this.finishReload(this.#pistol, now);
    if (this.#smg) this.finishReload(this.#smg, now);
  }

  fire(now: number): boolean {
    this.advance(now);
    const state = this.current;
    if (state.requiresReload && (!state.ammo || state.reloadUntil)) return false;
    if (now < state.nextShotAt || now < this.#triggerReadyAt) return false;
    state.nextShotAt = now + state.definition.intervalMs;
    this.#triggerReadyAt = state.nextShotAt;
    if (state.requiresReload) {
      state.ammo -= 1;
      if (state.ammo === 0) this.reload(now);
    }
    return true;
  }

  reload(now: number): boolean {
    const state = this.current;
    if (!state.requiresReload || state.reloadUntil || state.ammo >= state.definition.magazine || state.reserve === 0) return false;
    state.reloadUntil = now + state.definition.reloadMs;
    return true;
  }

  private finishReload(state: WeaponState, now: number): void {
    if (!state.reloadUntil || now < state.reloadUntil) return;
    const missing = state.definition.magazine - state.ammo;
    const reload = state.reserve === null ? missing : Math.min(state.reserve, missing);
    state.ammo += reload;
    if (state.reserve !== null) state.reserve -= reload;
    state.reloadUntil = 0;
  }
}
