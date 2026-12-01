import { FULL_BUILD, FULL_ELEMENTS, FULL_FORMS, FULL_MODULES, moduleForElement } from "./full-build-config.ts";
import type {
  FullCardGrant, FullCardSource, FullChoiceId, FullElementId, FullFormId, FullModuleId, FullResearchId,
} from "./full-build-config.ts";
import { ELEMENT_FRAGMENT_REQUIREMENT } from "./progression-records.ts";
import type { Discoveries } from "./progression-records.ts";
import { R2, RESEARCH_POOLS } from "./r2-config.ts";
import type { ResearchPool } from "./r2-config.ts";
import { R2Progression } from "./r2-progression.ts";

const EXTRACTION_RESEARCH = "research.economy.extraction";

export interface FullResearchOffer {
  readonly id: number;
  readonly pool: ResearchPool;
  readonly choices: readonly FullChoiceId[];
  readonly cost: number;
  readonly target?: FullChoiceId;
  readonly base?: FullCardSource;
}

type ResearchDenial = "pending" | "exhausted" | "insufficient-gold" | "invalid-target";
type Purchase =
  | { readonly ok: false; readonly reason: ResearchDenial }
  | { readonly ok: true; readonly cost: number; readonly pending: FullResearchOffer };
type Selection =
  | { readonly ok: false; readonly reason: "invalid-choice" }
  | { readonly ok: true; readonly choice: FullChoiceId; readonly grants: readonly FullCardGrant[]; readonly base?: FullCardSource };

export interface FullResearchQuote {
  readonly cost?: number;
  readonly targets: readonly FullChoiceId[];
  readonly reason?: ResearchDenial;
}

export interface FullElementDiscovery {
  readonly added: boolean;
  readonly unlocked: boolean;
  readonly count: number;
  readonly grants: readonly FullCardGrant[];
}

const isForm = (id: FullChoiceId): id is FullFormId => FULL_FORMS.some((form) => form === id);
const isModule = (id: FullChoiceId): id is FullModuleId => FULL_MODULES.some((module) => module === id);

function candidateWeight(id: FullChoiceId): number {
  const { weights } = FULL_BUILD.research;
  return isForm(id) ? weights.form : isModule(id) ? weights.module : weights.attribute;
}

export class FullBuildResearch extends R2Progression {
  readonly #forms = new Set<FullFormId>();
  readonly #newForms = new Set<FullFormId>();
  readonly #archivedModuleEligibility = new Set<FullElementId>();
  readonly #savedFragments = new Map<FullElementId, number>();
  readonly #fragments = new Map<FullElementId, number>();
  readonly #fragmentReceipts = new Set<string>();
  #offer?: FullResearchOffer;
  #extractorBuilt = false;
  #extractionLevel = 0;

  constructor(seed: number, archived?: Discoveries, options?: { readonly legacy?: boolean }) {
    const values = FULL_BUILD.research.values;
    super(seed, options?.legacy ? {
      ...values, "research.player.vision": R2.research.values["research.player.vision"],
    } : values, true);
    for (const id of FULL_FORMS) {
      if (archived?.cardPoolEligibilityIds.includes(id)) this.#forms.add(id);
    }
    for (const id of FULL_ELEMENTS) {
      const count = archived?.elementFragments.find(({ elementId }) => elementId === id)?.count ?? 0;
      this.#savedFragments.set(id, Math.max(0, Math.min(ELEMENT_FRAGMENT_REQUIREMENT, count)));
      if (archived?.cardPoolEligibilityIds.includes(id)) this.#archivedModuleEligibility.add(id);
    }
  }

  get offer(): FullResearchOffer | undefined { return this.#offer; }
  get extractorBuilt(): boolean { return this.#extractorBuilt; }
  get extractionMultiplier(): number { return this.value(EXTRACTION_RESEARCH); }
  get forms(): readonly FullFormId[] { return FULL_FORMS.filter((id) => this.#forms.has(id)); }

  override get levels(): Readonly<Record<FullResearchId, number>> {
    return { ...super.levels, [EXTRACTION_RESEARCH]: this.#extractionLevel };
  }

  override cap(id: FullResearchId): number {
    return id === EXTRACTION_RESEARCH ? FULL_BUILD.research.extraction.length - 1 : super.cap(id);
  }

  level(id: FullResearchId): number {
    return id === EXTRACTION_RESEARCH ? this.#extractionLevel : super.levels[id];
  }

  override value(id: FullResearchId, level?: number): number {
    if (id !== EXTRACTION_RESEARCH) return super.value(id, level);
    return FULL_BUILD.research.extraction[Math.min(this.cap(id), level ?? this.#extractionLevel)];
  }

  get discoveries(): Discoveries {
    return {
      blueprintIds: [],
      elementFragments: FULL_ELEMENTS.filter((id) => this.#fragments.has(id))
        .map((elementId) => ({ elementId, count: this.#fragments.get(elementId)! })),
      cardPoolEligibilityIds: FULL_FORMS.filter((id) => this.#newForms.has(id)),
      unlockedContentIds: [],
    };
  }

  elementCount(id: FullElementId): number {
    return (this.#savedFragments.get(id) ?? 0) + (this.#fragments.get(id) ?? 0);
  }

  hasElement(id: FullElementId): boolean {
    return this.#archivedModuleEligibility.has(id) || this.elementCount(id) >= ELEMENT_FRAGMENT_REQUIREMENT;
  }

  discoverElement(elementId: FullElementId, sourceId: string): FullElementDiscovery {
    const before = this.elementCount(elementId);
    if (!FULL_ELEMENTS.includes(elementId) || !sourceId || this.#fragmentReceipts.has(sourceId)) {
      return { added: false, unlocked: false, count: before, grants: [] };
    }
    this.#fragmentReceipts.add(sourceId);
    if (before >= ELEMENT_FRAGMENT_REQUIREMENT) return { added: false, unlocked: false, count: before, grants: [] };

    const previouslyEligible = this.hasElement(elementId);
    this.#fragments.set(elementId, (this.#fragments.get(elementId) ?? 0) + 1);
    const count = before + 1;
    const unlocked = !previouslyEligible && this.hasElement(elementId);
    const grants = unlocked ? [{
      cardId: moduleForElement(elementId), count: FULL_BUILD.modules.size, sourceId: `first.${elementId}`,
    }] : [];
    return { added: true, unlocked, count, grants };
  }

  registerExtractor(): void { this.#extractorBuilt = true; }

  override price(pool: ResearchPool): number | undefined {
    return this.quote(pool).cost;
  }

  quote(pool: ResearchPool, target?: FullChoiceId): FullResearchQuote {
    const legal = this.legalChoices(pool);
    const targets = legal.filter((id) => !isForm(id));
    if (!legal.length) return { targets, reason: "exhausted" };
    const cost = this.researchPrice(pool, FULL_BUILD.research.prices);
    if (target !== undefined && !targets.some((id) => id === target)) return { targets, cost, reason: "invalid-target" };
    return { cost, targets, ...(this.#offer ? { reason: "pending" } as const : {}) };
  }

  buyOffer(pool: ResearchPool, availableGold: number, target?: FullChoiceId, base?: FullCardSource): Purchase {
    if (this.#offer) return { ok: false, reason: "pending" };
    const quote = this.quote(pool, target);
    if (quote.reason) return { ok: false, reason: quote.reason };
    if (quote.cost === undefined || !(availableGold >= quote.cost)) return { ok: false, reason: "insufficient-gold" };

    const choices = this.drawChoices(this.legalChoices(pool), target);
    this.#offer = Object.freeze({
      id: this.commitPurchase(pool), pool, choices: Object.freeze(choices), cost: quote.cost,
      ...(target ? { target } : {}), ...(base ? { base: Object.freeze({ id: base.id, cell: Object.freeze({ ...base.cell }) }) } : {}),
    });
    return { ok: true, cost: quote.cost, pending: this.#offer };
  }

  chooseOffer(id: number, choice: FullChoiceId): Selection {
    const offer = this.#offer;
    if (!offer || offer.id !== id || !offer.choices.includes(choice)) return { ok: false, reason: "invalid-choice" };
    this.#offer = undefined;
    const grants: FullCardGrant[] = [];

    if (choice === EXTRACTION_RESEARCH) this.#extractionLevel += 1;
    else if (isForm(choice) || isModule(choice)) grants.push({ cardId: choice, count: 1, sourceId: `research.${id}` });
    else {
      this.advanceLevel(choice);
      for (const form of FULL_FORMS) {
        if (this.#forms.has(form) || !FULL_BUILD.research.unlocks[form].every((attribute) => this.level(attribute) >= this.cap(attribute))) continue;
        this.#forms.add(form);
        this.#newForms.add(form);
        grants.push({ cardId: form, count: 1, sourceId: `first.${form}` });
      }
    }
    return { ok: true, choice, grants, base: offer.base };
  }

  private legalChoices(pool: ResearchPool): FullChoiceId[] {
    const choices: FullChoiceId[] = RESEARCH_POOLS[pool].filter((id) => this.level(id) < this.cap(id));
    if (pool === "tower") {
      choices.push(...FULL_ELEMENTS.filter((id) => this.hasElement(id)).map(moduleForElement), ...this.forms);
    } else if (pool === "economy" && this.#extractorBuilt && this.#extractionLevel < this.cap(EXTRACTION_RESEARCH)) {
      choices.push(EXTRACTION_RESEARCH);
    }
    return choices;
  }

  private drawChoices(legal: FullChoiceId[], target?: FullChoiceId): FullChoiceId[] {
    if (!target && legal.length <= R2.research.candidates) return legal;
    const choices = target ? [target] : [];
    const remaining = legal.filter((id) => id !== target);
    while (choices.length < R2.research.candidates && remaining.length) {
      const weights = remaining.map(candidateWeight);
      const total = weights.reduce((sum, weight) => sum + weight, 0);
      let draw = this.nextResearchRandom() * total;
      const index = weights.findIndex((weight) => (draw -= weight) < 0);
      choices.push(remaining.splice(index, 1)[0]);
    }
    return choices;
  }
}
