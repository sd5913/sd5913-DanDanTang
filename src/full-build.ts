import type { Building } from "./buildings.ts";
import { FullBuildCombat, fullTowerStats } from "./full-build-combat.ts";
import type { FullAttackEffect, FullExtractionStatus, FullTowerStats } from "./full-build-combat.ts";
import { FULL_BUILD, FULL_FORMS, FULL_MODULES } from "./full-build-config.ts";
import type {
  FullCardGrant, FullCardId, FullCardSource, FullFormId, FullModuleId, FullPattern, FullRecipeId, FullRotation, FullTowerFormId,
} from "./full-build-config.ts";
import { adjacentBuildCell, moduleOffsets, moduleRecipe, sameBuildCell } from "./full-build-modules.ts";
import type { FullBuildResearch } from "./full-build-research.ts";
import { cellCenter, TILE_SIZE } from "./player.ts";
import type { Point } from "./player.ts";
import { tileContainsBodies } from "./r1-armory.ts";
import type { R1Targets } from "./r1-armory.ts";
import type { R1Body } from "./r1-types.ts";
import type { GridPosition, TerrainMap } from "./terrain.ts";
import type { TowerFiringOrigin } from "./terrain-tower-attack.ts";

export type FullCardState = "pending" | "ground" | "inventory" | "dragging" | "spent" | "lost";

export interface FullCard {
  readonly id: string;
  readonly cardId: FullCardId;
  readonly sourceId: string;
  readonly state: FullCardState;
  readonly cell?: GridPosition;
}

interface Group {
  readonly id: string;
  readonly ownerId: string;
  readonly ownerCell: GridPosition;
  readonly moduleId: FullModuleId;
  readonly cells: GridPosition[];
  readonly cardIds: string[];
  recipe?: FullRecipeId;
  dismantlesAt?: number;
}

export interface FullModuleGroup {
  readonly id: string;
  readonly ownerId: string;
  readonly ownerCell: GridPosition;
  readonly moduleId: FullModuleId;
  readonly cells: readonly GridPosition[];
  readonly cardIds: readonly string[];
  readonly status: "draft" | "active" | "dismantling";
  readonly recipe?: FullRecipeId;
  readonly dismantlesAt?: number;
}

export interface FullGroupPreview {
  readonly ownerId: string;
  readonly moduleId: FullModuleId;
  readonly cells: readonly GridPosition[];
  readonly recipe?: FullRecipeId;
  readonly reason?: string;
  readonly repeatsEffect?: boolean;
}

export interface FullFlare {
  readonly id: string;
  readonly ownerId: string;
  readonly cell: GridPosition;
  readonly radius: number;
  readonly expiresAt: number;
}

export interface FullTowerState extends FullTowerStats {
  readonly id: string;
  readonly cell: GridPosition;
  readonly formId: FullTowerFormId;
  readonly groupIds: readonly string[];
  readonly attackReadyAt: number;
  readonly flareReadyAt: number;
  readonly extractionStatus: FullExtractionStatus;
}

export interface FullBuildContext {
  isVisible(cell: GridPosition): boolean;
  player(): Point;
  enemies(): readonly R1Body[];
  now(): number;
  readonly tierFourReward?: number;
}

type ModuleDrop =
  | { readonly reason: string; readonly owner?: undefined; readonly group?: undefined }
  | { readonly reason?: undefined; readonly owner: Building; readonly group?: Group };

const isForm = (id: FullCardId): id is FullFormId => FULL_FORMS.some((form) => form === id);
const within = (a: Point, b: Point, range: number): boolean => (a.x - b.x) ** 2 + (a.y - b.y) ** 2 <= range ** 2;
const cellWithin = (a: GridPosition, b: GridPosition, radius: number): boolean =>
  (a.col - b.col) ** 2 + (a.row - b.row) ** 2 <= radius ** 2;
const noRecipes: ReadonlySet<FullRecipeId> = new Set();

export class FullBuild {
  readonly #cards = new Map<string, FullCard>();
  readonly #ground = new Map<number, string>();
  readonly #pending = new Set<string>();
  readonly #receipts = new Set<string>();
  readonly #forms = new Map<string, FullFormId>();
  readonly #towerCells = new Map<string, GridPosition>();
  readonly #groups = new Map<string, Group>();
  readonly #byOwner = new Map<string, Group[]>();
  readonly #bySlot = new Map<number, Group>();
  readonly #flareReady = new Map<number, number>();
  readonly #flares: FullFlare[] = [];
  readonly #combat: FullBuildCombat;
  readonly #milestones = {
    issuedCards: 0, lostCards: 0, builtGroups: 0, returnedModules: 0, launchedFlares: 0,
    firstCompleteGroupAt: undefined as number | undefined, firstFlareAt: undefined as number | undefined,
    firstBuiltAt: {} as Partial<Record<FullFormId, number>>,
  };
  #dragging?: string;
  #lastRevision = -1;
  #nextCard = 1;
  #nextGroup = 1;
  #nextFlare = 1;

  private readonly map: TerrainMap;
  private readonly research: FullBuildResearch;
  private readonly context: FullBuildContext;

  constructor(map: TerrainMap, research: FullBuildResearch, context: FullBuildContext) {
    this.map = map;
    this.research = research;
    this.context = context;
    this.#combat = new FullBuildCombat(map, research);
  }

  get cards(): readonly FullCard[] { return [...this.#cards.values()]; }
  get groups(): readonly FullModuleGroup[] { return [...this.#groups.values()].map((group) => this.snapshot(group)); }
  get dragging(): FullCard | undefined { return this.#dragging ? this.#cards.get(this.#dragging) : undefined; }
  get pendingCount(): number { return this.#pending.size; }
  get activeFlares(): readonly FullFlare[] { return this.#flares.filter(({ expiresAt }) => expiresAt > this.context.now()); }
  get attackEffects(): readonly FullAttackEffect[] { return this.#combat.effects; }
  get metrics() { return { ...this.#milestones, ...this.#combat.metrics }; }
  get tierFourReward(): number { return this.context.tierFourReward ?? 0; }

  cardAt(cell: GridPosition): FullCard | undefined {
    const id = this.map.isInside(cell) ? this.#ground.get(this.key(cell)) : undefined;
    return id ? this.#cards.get(id) : undefined;
  }

  moduleAt(cell: GridPosition): FullModuleGroup | undefined {
    const group = this.map.isInside(cell) ? this.#bySlot.get(this.key(cell)) : undefined;
    return group && this.snapshot(group);
  }

  issue(grants: readonly FullCardGrant[], source?: FullCardSource): number {
    this.syncLosses();
    const base = source && this.usableBase(source);
    let issued = 0;
    for (const { cardId, sourceId, count } of grants) {
      const receipt = `${cardId}:${sourceId}`;
      if (!sourceId || this.#receipts.has(receipt) || !Number.isSafeInteger(count) || count < 1) continue;
      if (!isForm(cardId) && !FULL_MODULES.includes(cardId)) continue;
      this.#receipts.add(receipt);
      for (let index = 0; index < count; index += 1) {
        const id = `card.${this.#nextCard++}`;
        this.#cards.set(id, { id, cardId, sourceId, state: "pending" });
        this.#pending.add(id);
        if (base) this.land(id, base.cell);
        issued += 1;
      }
    }
    this.#milestones.issuedCards += issued;
    return issued;
  }

  claim(source: FullCardSource): number {
    this.syncLosses();
    const base = this.usableBase(source);
    if (!base) return 0;
    let claimed = 0;
    for (const id of this.#pending) {
      if (!this.land(id, base.cell)) break;
      claimed += 1;
    }
    return claimed;
  }

  beginDrag(cardInstanceId: string): boolean {
    this.syncLosses();
    if (this.#dragging) return false;
    const card = this.#cards.get(cardInstanceId);
    if (!card || (card.state !== "inventory" && (card.state !== "ground" || !card.cell || !this.context.isVisible(card.cell)))) return false;
    if (card.cell) this.#ground.delete(this.key(card.cell));
    this.#cards.set(card.id, { ...card, state: "dragging" });
    this.#dragging = card.id;
    return true;
  }

  cancelDrag(): boolean {
    const card = this.dragging;
    if (!card) return false;
    if (card.cell && this.map.getCell(card.cell) && !this.#ground.has(this.key(card.cell))) {
      this.moveCard(card, "ground", card.cell);
      this.#ground.set(this.key(card.cell), card.id);
    } else {
      this.moveCard(card, "inventory");
    }
    this.#dragging = undefined;
    return true;
  }

  stashDrag(): boolean {
    const card = this.dragging;
    if (!card) return false;
    this.moveCard(card, "inventory");
    this.#dragging = undefined;
    return true;
  }

  previewCard(cell: GridPosition, ownerId?: string, groupId?: string): string | undefined {
    this.syncLosses();
    const card = this.dragging;
    if (!card) return "no-card";
    if (isForm(card.cardId)) return this.formDrop(card.cardId, cell).reason;
    return this.moduleDrop(card.cardId, cell, ownerId, groupId).reason;
  }

  dropCard(cell: GridPosition, ownerId?: string, groupId?: string): string | undefined {
    this.syncLosses();
    const card = this.dragging;
    if (!card) return "no-card";
    if (isForm(card.cardId)) {
      const drop = this.formDrop(card.cardId, cell);
      if (!drop.owner) {
        this.cancelDrag();
        return drop.reason;
      }
      this.remember(drop.owner);
      this.#combat.removeTower(drop.owner.id);
      this.#forms.set(drop.owner.id, card.cardId);
      this.#milestones.firstBuiltAt[card.cardId] ??= this.context.now();
      if (card.cardId === "form.extractor") this.research.registerExtractor();
    } else {
      const drop = this.moduleDrop(card.cardId, cell, ownerId, groupId);
      if (!drop.owner) {
        this.cancelDrag();
        return drop.reason;
      }
      const group = drop.group ?? this.createGroup(drop.owner, card.cardId);
      this.addModule(group, cell, card);
      this.resolveRecipe(group);
    }
    this.moveCard(card, "spent");
    this.#dragging = undefined;
  }

  previewGroup(ownerId: string, moduleId: FullModuleId, pattern: FullPattern, rotation: FullRotation,
    anchor?: GridPosition): FullGroupPreview {
    this.syncLosses();
    const owner = this.findTower(ownerId);
    if (!owner) return { ownerId, moduleId, cells: [], reason: "no-tower" };
    const offsets = moduleOffsets(pattern, rotation);
    const anchors = anchor ? [anchor] : this.groupAnchors(owner.cell, offsets);
    let first: FullGroupPreview | undefined;
    for (const origin of anchors) {
      const cells = offsets.map(({ col, row }) => ({ col: origin.col + col, row: origin.row + row }));
      const recipe = moduleRecipe(moduleId, owner.cell, cells);
      const reason = !recipe ? "invalid-recipe" : cells.map((cell) => this.slotDenial(cell)).find(Boolean);
      const result = { ownerId, moduleId, cells, recipe, reason };
      first ??= result;
      if (!reason) {
        first = result;
        break;
      }
    }
    if (!first) return { ownerId, moduleId, cells: [], reason: "invalid-recipe" };
    const ownerDenial = this.ownerDenial(owner, true);
    const materialsDenial = this.inventory(moduleId).length < FULL_BUILD.modules.size ? "not-enough-cards" : undefined;
    return { ...first, reason: ownerDenial ?? first.reason ?? materialsDenial,
      repeatsEffect: first.recipe !== undefined && this.recipes(owner).has(first.recipe) };
  }

  placeGroup(ownerId: string, moduleId: FullModuleId, pattern: FullPattern, rotation: FullRotation,
    anchor?: GridPosition): string | undefined {
    if (this.#dragging) return "dragging-card";
    const preview = this.previewGroup(ownerId, moduleId, pattern, rotation, anchor);
    if (preview.reason) return preview.reason;
    const owner = this.findTower(ownerId);
    if (!owner) return "no-tower";
    const materials = this.inventory(moduleId).slice(0, FULL_BUILD.modules.size);
    const group = this.createGroup(owner, moduleId);
    for (const [index, cell] of preview.cells.entries()) {
      this.addModule(group, cell, materials[index]);
      this.moveCard(materials[index], "spent");
    }
    this.resolveRecipe(group);
  }

  dismantleGroup(groupId: string): string | undefined {
    this.syncLosses();
    if (this.#dragging) return "dragging-card";
    const group = this.#groups.get(groupId);
    if (!group) return "no-group";
    const owner = this.findTower(group.ownerId);
    if (!owner) return "no-tower";
    if (!this.context.isVisible(owner.cell) && !group.cells.some((cell) => this.context.isVisible(cell))) return "not-visible";
    if (group.dismantlesAt !== undefined || owner.dismantlesAt !== undefined) return "dismantling";
    group.dismantlesAt = this.context.now() + FULL_BUILD.modules.dismantleMs;
  }

  settleGroups(now: number): void {
    this.syncLosses();
    for (const group of this.#groups.values()) {
      if (group.dismantlesAt !== undefined && group.dismantlesAt <= now) this.endGroup(group, true);
    }
  }

  cancelGroupSalvage(): void {
    for (const group of this.#groups.values()) group.dismantlesAt = undefined;
  }

  towerState(id: string): FullTowerState | undefined {
    this.syncLosses();
    const tower = this.findTower(id);
    if (!tower) return;
    const formId = this.form(id);
    return {
      id, cell: tower.cell, formId, groupIds: (this.#byOwner.get(id) ?? []).map((group) => group.id),
      ...this.stats(tower), attackReadyAt: this.#combat.readyAt(tower.cell),
      flareReadyAt: this.#flareReady.get(this.key(tower.cell)) ?? 0, extractionStatus: this.#combat.extractionStatus(id),
    };
  }

  towerRangeAt(cell: GridPosition): number | undefined {
    const tower = this.map.getBuilding(cell);
    return tower && this.isTower(tower) ? this.stats(tower).range : undefined;
  }

  launchFlare(ownerId: string, cell: GridPosition): string | undefined {
    this.syncLosses();
    if (this.#dragging) return "dragging-card";
    const tower = this.findTower(ownerId);
    if (!tower || this.form(ownerId) !== "form.lookout") return "no-lookout";
    if (tower.dismantlesAt !== undefined) return "dismantling";
    if (!this.context.isVisible(tower.cell)) return "not-visible";
    if (!this.map.getCell(cell)) return "invalid-terrain";
    const stats = this.stats(tower);
    if (!within(cellCenter(tower.cell), cellCenter(cell), stats.flareProjection)) return "too-far";
    const now = this.context.now();
    const key = this.key(tower.cell);
    if (now < (this.#flareReady.get(key) ?? 0)) return "cooldown";
    this.#flareReady.set(key, now + stats.flareCooldownMs);
    this.#flares.push({
      id: `flare.${this.#nextFlare++}`, ownerId, cell: { ...cell },
      radius: stats.flareRadius / TILE_SIZE, expiresAt: now + stats.flareDurationMs,
    });
    this.#milestones.launchedFlares += 1;
    this.#milestones.firstFlareAt ??= now;
  }

  movementMultiplier(id: number, now: number): number { return this.#combat.movementMultiplier(id, now); }

  wallDamageMultiplier(point: Point, now: number): number {
    return this.#flares.some(({ cell, radius, expiresAt }) => now < expiresAt && within(point, cellCenter(cell), radius * TILE_SIZE))
      ? FULL_BUILD.forms["form.lookout"].wallDamageMultiplier : 1;
  }

  enemyStatus(id: number, now = this.context.now()) { return this.#combat.status(id, now); }

  miningBonus(cell: GridPosition): number {
    if (this.map.getProjectileDamageFailure(cell, "any-tier")) return 0;
    this.syncLosses();
    const { radiusTiles, miningDamage } = FULL_BUILD.modules.earth;
    for (const group of this.#groups.values()) {
      if (group.recipe !== "recipe.earth" || group.dismantlesAt !== undefined || !cellWithin(cell, group.ownerCell, radiusTiles)) continue;
      const owner = this.map.getBuilding(group.ownerCell);
      if (owner?.id === group.ownerId && owner.dismantlesAt === undefined) return miningDamage;
    }
    return 0;
  }

  advance(now: number): void {
    this.syncLosses();
    for (let index = this.#flares.length - 1; index >= 0; index -= 1) {
      if (this.#flares[index].expiresAt <= now) this.#flares.splice(index, 1);
    }
    for (const [key, due] of this.#flareReady) {
      if (due <= now) this.#flareReady.delete(key);
    }
  }

  onBuilt(tower: Building, readyAt: number): void {
    this.remember(tower);
    this.#combat.delayAttack(tower.cell, readyAt);
  }

  onSalvaged(id: string, cell: GridPosition, redeployAt: number): void {
    this.removeTower(id, true);
    this.#combat.delayAttack(cell, redeployAt);
  }

  advanceCombat(now: number, targets: R1Targets): void { this.#combat.advance(now, targets); }

  stepTower(tower: Building, muzzles: readonly TowerFiringOrigin[], targets: R1Targets, now: number): FullAttackEffect | undefined {
    if (tower.dismantlesAt !== undefined) return;
    return this.#combat.step(tower.id, tower.cell, this.form(tower.id), this.recipes(tower), muzzles, targets, now);
  }

  playerKill(id: number, now: number, heal?: (amount: number) => void): void { this.#combat.playerKill(id, now, heal); }

  private usableBase(source: FullCardSource): Building | undefined {
    const base = this.map.getBuilding(source.cell);
    return base?.id === source.id && this.map.isBase(base) && base.dismantlesAt === undefined && this.context.isVisible(base.cell)
      ? base : undefined;
  }

  private land(id: string, origin: GridPosition): boolean {
    const card = this.#cards.get(id);
    if (card?.state !== "pending") return false;
    const radius = FULL_BUILD.cards.landingRadiusTiles;
    let cell: GridPosition | undefined;
    let distance = Infinity;
    for (let row = origin.row - radius; row <= origin.row + radius; row += 1) {
      for (let col = origin.col - radius; col <= origin.col + radius; col += 1) {
        const candidate = { col, row };
        const gap = (origin.col - col) ** 2 + (origin.row - row) ** 2;
        if (gap > radius ** 2 || gap >= distance || !this.map.isWalkable(candidate)
          || !this.context.isVisible(candidate) || this.map.getBuilding(candidate)) continue;
        const key = this.key(candidate);
        if (this.#ground.has(key) || this.#bySlot.has(key) || (this.dragging?.cell && sameBuildCell(candidate, this.dragging.cell))) continue;
        if (tileContainsBodies(candidate, this.context.player(), this.context.enemies())) continue;
        cell = candidate;
        distance = gap;
      }
    }
    if (!cell) return false;
    this.#pending.delete(id);
    this.#ground.set(this.key(cell), id);
    this.moveCard(card, "ground", cell);
    return true;
  }

  private moveCard(card: FullCard, state: FullCardState, cell?: GridPosition): void {
    this.#cards.set(card.id, { id: card.id, cardId: card.cardId, sourceId: card.sourceId, state, ...(cell ? { cell } : {}) });
  }

  private inventory(moduleId: FullModuleId): FullCard[] {
    return [...this.#cards.values()].filter((card) => card.state === "inventory" && card.cardId === moduleId);
  }

  private formDrop(formId: FullFormId, cell: GridPosition): ModuleDrop {
    if (!this.context.isVisible(cell)) return { reason: "not-visible" };
    const tower = this.map.getBuilding(cell);
    if (!tower || !this.isTower(tower)) return { reason: "no-tower" };
    if (tower.dismantlesAt !== undefined) return { reason: "dismantling" };
    if (this.form(tower.id) === formId) return { reason: "same-form" };
    if (!FULL_BUILD.forms[formId].modules && this.#byOwner.has(tower.id)) return { reason: "remove-modules-first" };
    return { owner: tower };
  }

  private moduleDrop(moduleId: FullModuleId, cell: GridPosition, ownerId?: string, groupId?: string): ModuleDrop {
    const slot = this.slotDenial(cell);
    if (slot) return { reason: slot };
    const requested = groupId === undefined ? undefined : this.#groups.get(groupId);
    if (groupId !== undefined && (!requested || (ownerId && ownerId !== requested.ownerId) || requested.moduleId !== moduleId)) {
      return { reason: "no-group" };
    }
    const owner = this.dropOwner(cell, moduleId, ownerId ?? requested?.ownerId);
    if (!owner) return { reason: "choose-tower" };
    const groups = this.#byOwner.get(owner.id) ?? [];
    const extendable = groups.filter((group) => group.moduleId === moduleId && group.dismantlesAt === undefined
      && group.cells.length < FULL_BUILD.modules.size && group.cells.some((part) => adjacentBuildCell(part, cell)));
    if (!requested && extendable.length > 1) return { reason: "choose-group" };
    const group = requested ?? extendable[0];
    const ownerDenial = this.ownerDenial(owner, !group);
    if (ownerDenial) return { reason: ownerDenial };
    if (group?.dismantlesAt !== undefined) return { reason: "dismantling" };
    if (group && group.cells.length >= FULL_BUILD.modules.size) return { reason: "group-full" };
    const touches = (group?.cells ?? [owner.cell]).some((part) => adjacentBuildCell(part, cell));
    if (!touches) return { reason: "disconnected" };
    return { owner, group };
  }

  private dropOwner(cell: GridPosition, moduleId: FullModuleId, requested?: string): Building | undefined {
    if (requested !== undefined) return this.findTower(requested);
    const owners = new Map<string, Building>();
    for (const { col, row } of [{ col: 1, row: 0 }, { col: -1, row: 0 }, { col: 0, row: 1 }, { col: 0, row: -1 }]) {
      const neighbor = { col: cell.col + col, row: cell.row + row };
      if (!this.map.isInside(neighbor)) continue;
      const group = this.#bySlot.get(this.key(neighbor));
      const tower = group?.moduleId === moduleId && group.cells.length < FULL_BUILD.modules.size
        ? this.findTower(group.ownerId) : this.map.getBuilding(neighbor);
      if (tower && this.isTower(tower)) owners.set(tower.id, tower);
    }
    if (owners.size === 1) return owners.values().next().value;
  }

  private ownerDenial(tower: Building, newGroup: boolean): string | undefined {
    if (!this.context.isVisible(tower.cell)) return "not-visible";
    if (tower.dismantlesAt !== undefined) return "dismantling";
    if (!FULL_BUILD.forms[this.form(tower.id)].modules) return "incompatible-form";
    if (newGroup && (this.#byOwner.get(tower.id)?.length ?? 0) >= FULL_BUILD.modules.capacity) return "group-limit";
  }

  private slotDenial(cell: GridPosition): string | undefined {
    if (!this.map.getCell(cell)) return "invalid-terrain";
    if (!this.context.isVisible(cell)) return "not-visible";
    if (this.map.getBuilding(cell) || this.#bySlot.has(this.key(cell))
      || tileContainsBodies(cell, this.context.player(), this.context.enemies())) return "occupied";
    if (!this.map.canPlaceBuilding("tower", cell)) return "invalid-terrain";
  }

  private groupAnchors(owner: GridPosition, offsets: readonly GridPosition[]): GridPosition[] {
    const width = Math.max(...offsets.map(({ col }) => col)) + 1;
    const height = Math.max(...offsets.map(({ row }) => row)) + 1;
    const anchors: GridPosition[] = [];
    for (let row = owner.row - height; row <= owner.row + 1; row += 1) {
      for (let col = owner.col - width; col <= owner.col + 1; col += 1) {
        const cells = offsets.map((offset) => ({ col: col + offset.col, row: row + offset.row }));
        if (!cells.some((cell) => sameBuildCell(cell, owner)) && cells.some((cell) => adjacentBuildCell(cell, owner))) {
          anchors.push({ col, row });
        }
      }
    }
    return anchors.sort((a, b) => (a.col + (width - 1) / 2 - owner.col) ** 2 + (a.row + (height - 1) / 2 - owner.row) ** 2
      - ((b.col + (width - 1) / 2 - owner.col) ** 2 + (b.row + (height - 1) / 2 - owner.row) ** 2));
  }

  private createGroup(owner: Building, moduleId: FullModuleId): Group {
    this.remember(owner);
    const group: Group = { id: `group.${this.#nextGroup++}`, ownerId: owner.id, ownerCell: owner.cell,
      moduleId, cells: [], cardIds: [] };
    this.#groups.set(group.id, group);
    const groups = this.#byOwner.get(owner.id) ?? [];
    groups.push(group);
    this.#byOwner.set(owner.id, groups);
    return group;
  }

  private addModule(group: Group, cell: GridPosition, card: FullCard): void {
    group.cells.push({ ...cell });
    group.cardIds.push(card.id);
    this.#bySlot.set(this.key(cell), group);
  }

  private resolveRecipe(group: Group): void {
    group.recipe = moduleRecipe(group.moduleId, group.ownerCell, group.cells);
    if (!group.recipe) return;
    this.#milestones.builtGroups += 1;
    this.#milestones.firstCompleteGroupAt ??= this.context.now();
  }

  private endGroup(group: Group, returned: boolean): void {
    if (!this.#groups.delete(group.id)) return;
    const neighbors = this.#byOwner.get(group.ownerId)?.filter(({ id }) => id !== group.id);
    if (neighbors?.length) this.#byOwner.set(group.ownerId, neighbors);
    else this.#byOwner.delete(group.ownerId);
    for (const cell of group.cells) this.#bySlot.delete(this.key(cell));
    for (const id of group.cardIds) {
      const card = this.#cards.get(id);
      if (card?.state !== "spent") continue;
      this.moveCard(card, returned ? "inventory" : "lost");
      if (returned) this.#milestones.returnedModules += 1;
      else this.#milestones.lostCards += 1;
    }
  }

  private snapshot(group: Group): FullModuleGroup {
    const owner = this.map.getBuilding(group.ownerCell);
    const dismantlesAt = group.dismantlesAt ?? owner?.dismantlesAt;
    const status = dismantlesAt !== undefined ? "dismantling" : group.recipe ? "active" : "draft";
    return { ...group, status, dismantlesAt, cells: [...group.cells], cardIds: [...group.cardIds] };
  }

  private stats(tower: Building): FullTowerStats {
    return fullTowerStats(this.form(tower.id), this.research, this.recipes(tower), this.map.getBiome(tower.cell) === "highland");
  }

  private recipes(tower: Building): ReadonlySet<FullRecipeId> {
    const groups = this.#byOwner.get(tower.id);
    if (!groups || tower.dismantlesAt !== undefined) return noRecipes;
    return new Set(groups.flatMap((group) => group.recipe && group.dismantlesAt === undefined ? [group.recipe] : []));
  }

  private form(id: string): FullTowerFormId { return this.#forms.get(id) ?? "form.basic"; }

  private findTower(id: string): Building | undefined {
    const cell = this.#towerCells.get(id);
    if (cell) {
      const tower = this.map.getBuilding(cell);
      return tower?.id === id && this.isTower(tower) ? tower : undefined;
    }
    for (const building of this.map.getBuildings()) {
      if (building.id === id && this.isTower(building)) return building;
    }
  }

  private isTower(building: Building): boolean { return this.map.isMountedTower(building) || this.map.isGroundTower(building); }

  private remember(tower: Building): void { this.#towerCells.set(tower.id, tower.cell); }

  private removeTower(id: string, returned: boolean): void {
    for (const group of this.#byOwner.get(id) ?? []) this.endGroup(group, returned);
    this.#forms.delete(id);
    this.#towerCells.delete(id);
    this.#combat.removeTower(id);
  }

  private syncLosses(): void {
    if (this.#lastRevision === this.map.revision) return;
    this.#lastRevision = this.map.revision;
    for (const [id, cell] of this.#towerCells) {
      const tower = this.map.getBuilding(cell);
      if (tower?.id !== id || !this.isTower(tower)) this.removeTower(id, false);
    }
    for (const group of this.#groups.values()) {
      if (group.cells.some((cell) => !this.map.getCell(cell))) this.endGroup(group, false);
    }
    for (const [key, id] of this.#ground) {
      const card = this.#cards.get(id);
      if (card?.cell && !this.map.getCell(card.cell)) {
        this.#ground.delete(key);
        this.moveCard(card, "lost");
        this.#milestones.lostCards += 1;
      }
    }
  }

  private key({ col, row }: GridPosition): number { return row * this.map.columns + col; }
}
