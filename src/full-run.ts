import { R2Run } from "./r2-run.ts";
import { R2Weapons } from "./r2-progression.ts";
import { BLUEPRINT_IDS } from "./r2-config.ts";
import type { ResearchPool } from "./r2-config.ts";
import type { Discoveries, RunId } from "./progression-records.ts";
import type { R1Body } from "./r1-types.ts";
import type { R1EnemyKilled } from "./r1-run.ts";
import type { GridPosition } from "./terrain.ts";
import { FullBuildResearch } from "./full-build-research.ts";
import type { FullCardGrant, FullChoiceId, FullElementId } from "./full-build-config.ts";
import { FullBuild } from "./full-build.ts";
import type { FullThreatId } from "./full-world.ts";
import { createFullWorld, FULL_WORLD } from "./full-world.ts";
import { FULL_BOSS_ID, FullEvents } from "./full-events.ts";
import type { FullEventReward } from "./full-events.ts";
import { FullCollapse } from "./full-events.ts";

export const FULL_PLAYTEST_VERSION = "1.2.4";

export class FullRun extends R2Run {
  readonly ai02: boolean;
  readonly fullWorld: ReturnType<typeof createFullWorld>;
  readonly buildResearch: FullBuildResearch;
  readonly build: FullBuild;
  readonly events: FullEvents;
  readonly collapse: FullCollapse;
  readonly threatId: FullThreatId;
  readonly markers: readonly {cell: GridPosition; kind: string; element?: FullElementId}[];
  readonly discoveriesAt: { sourceId: string; at: number; kind: string }[] = [];
  latestDiscovery?: {reward?: FullEventReward; grants: readonly FullCardGrant[]};
  lossCause?: "collapse" | "combat";
  private bossTitle = false;
  private fogKey = "";

  constructor(seed: number, runId: RunId, history: Discoveries, carry: boolean, requestedThreat: FullThreatId,
    onKill?: (event: R1EnemyKilled) => void, options?: { readonly tactics?: boolean; readonly ai02?: boolean }) {
    const threat = requestedThreat === "threat.high" && history.unlockedContentIds.includes(requestedThreat)
      ? requestedThreat : "threat.base";
    const ai02 = options?.ai02 ?? true;
    const field = createFullWorld(seed, threat, { legacy: !ai02 });
    const research = new FullBuildResearch(field.world.effectiveSeed, history, { legacy: !ai02 });
    const known = BLUEPRINT_IDS.filter(id => history.blueprintIds.includes(id));
    const weapons = new R2Weapons(known, carry, { pistolNeedsReload: !ai02 });
    super(seed, runId, known, carry, onKill, {
      field: { ...field, pickups: [] }, weapons, progression: research,
      camp: field.camp, entry: field.entry,
      pressure: { ...field.pressure, tactics: options?.tactics ?? true,
        ai02: ai02 ? { encounters: field.encounters, rallyCells: field.rallyCells, exitCells: field.exitCells } : undefined },
    });
    this.ai02 = ai02;
    this.fullWorld = field;
    this.threatId = threat;
    this.markers = field.events.map(site => {
      if (site.kind === "boss") return {cell:{col:site.arena.left-2,row:site.lair.row},kind:site.kind};
      const weapon = site.kind === "weapon-cache";
      return {cell:{col:site.cell.col+(weapon?5:-5),row:site.cell.row},kind:site.kind,
        element:site.kind === "element-cache" ? site.element : undefined};
    });
    this.buildResearch = research;
    this.build = new FullBuild(field.map, research, {
      isVisible: cell => this.isVisible(cell), player: () => this.player.position,
      enemies: () => this.combatBodies(), now: () => this.time, tierFourReward: FULL_WORLD.tierFour.reward,
    });
    this.armory.attachFullBuild(this.build);
    this.forces.setModifiers({
      movementMultiplier: (id, at) => this.build.movementMultiplier(id, at),
      wallDamageMultiplier: (point, at) => this.build.wallDamageMultiplier(point, at),
    });
    this.events = new FullEvents(field, this.forces, {
      knownBlueprints: () => this.weapons.ownedBlueprints, receive: reward => this.receiveReward(reward),
    });
    this.collapse = new FullCollapse(field.map, threat);
    this.reveal(true);
  }

  get discovered(): Discoveries {
    const delta = this.buildResearch.discoveries;
    return { ...delta, blueprintIds: this.weapons.discoveredBlueprints,
      unlockedContentIds: [...delta.unlockedContentIds, ...(this.bossTitle ? ["boss.warden" as const, "title.warden" as const] : []),
        ...(this.phase === "won" && this.campDestruction ? ["threat.high" as const] : [])] };
  }

  override combatBodies(): readonly R1Body[] {
    const boss = this.events?.bossBody;
    return boss ? [...this.forces.enemies, boss] : this.forces.enemies;
  }

  protected override hitSpecial(id: number, damage: number, at: number): boolean | undefined {
    if (this.events?.bossBody?.id !== id) return;
    return this.events.hitBoss(id, damage, at);
  }

  override isVisible(cell: GridPosition): boolean {
    return this.field.map.isActive(cell) && super.isVisible(cell);
  }

  protected override reveal(force = false): void {
    if (!this.build) { super.reveal(force); return; }
    const cell = this.player.cell;
    const flares = this.build.activeFlares;
    const radius = this.buildResearch.effects.visionRadius;
    const key = [cell.col, cell.row, radius, ...flares.map(flare => flare.id)].join("/");
    if (force || this.fogKey !== key) {
      this.fogKey = key;
      this.fog.reveal(cell, flares, radius);
    }
  }

  baseSource(cell = this.closestVisibleBase()) {
    if (!cell || !this.usableBase(cell)) return;
    const base = this.field.map.getBuilding(cell)!;
    return { id: base.id, cell: base.cell };
  }

  buyFullResearch(cell: GridPosition | undefined, pool: ResearchPool, target?: FullChoiceId): boolean {
    const base = cell && this.baseSource(cell);
    if (!base) return false;
    const result = this.buildResearch.buyOffer(pool, this.armory.gold, target, base);
    if (!result.ok) return false;
    this.armory.payResearch(result.cost);
    this.milestones.firstResearchAt ??= this.time;
    return true;
  }

  chooseFullResearch(id: number, choice: FullChoiceId): boolean {
    if (this.phase !== "playing") return false;
    const selected = this.buildResearch.chooseOffer(id, choice);
    if (!selected.ok) return false;
    this.build.issue(selected.grants, selected.base);
    if (selected.grants.length) this.latestDiscovery = {grants:selected.grants};
    if (choice === "research.player.vision") this.reveal(true);
    if (choice === "research.player.health") this.health = Math.min(this.health + 2, this.buildResearch.effects.maxHp);
    return true;
  }

  get nearbyEvent() {
    return this.phase === "playing" ? this.events.interaction(this.time, this.player.position, cell => this.isVisible(cell)) : undefined;
  }

  override interaction(): "extract" | "event" | undefined {
    if (super.interaction() === "extract") return "extract";
    return this.nearbyEvent ? "event" : undefined;
  }

  override interact(): boolean {
    if (this.phase !== "playing") return false;
    if (super.interaction() === "extract") return super.interact();
    return this.events.interact(this.time, this.player.position, cell => this.isVisible(cell));
  }

  private receiveReward(reward: FullEventReward): void {
    this.discoveriesAt.push({ sourceId: reward.sourceId, kind: reward.kind, at: this.time });
    this.armory.creditSupplies(reward.gold);
    const grants: FullCardGrant[] = [];
    if (reward.kind === "blueprint") {
      const result = this.weapons.discover(reward.blueprintId);
      this.milestones.firstBlueprintAt ??= this.time;
      this.lastPickup = { id: reward.blueprintId, ...result, bonus: reward.gold };
    } else if (reward.kind === "fragment") {
      for (let i = 0; i < reward.count; i++) {
        const found = this.buildResearch.discoverElement(reward.element, reward.sourceId + "." + i);
        this.build.issue(found.grants, this.baseSource());
        grants.push(...found.grants);
      }
    } else if (reward.kind === "boss") {
      this.bossTitle = true;
    }
    this.latestDiscovery = {reward,grants};
  }

  get plainProduction(): boolean {
    for (const b of this.field.map.getBuildings()) {
      if (this.field.map.isBase(b) && b.dismantlesAt === undefined && this.field.map.getBiome(b.cell) === "plain") return true;
    }
    return false;
  }

  get productionRate(): number { return this.plainProduction ? 1.2 : 1; }

  protected override productionTime(dt: number): number {
    return dt * this.productionRate;
  }

  protected override beforeActions(): void {
    if (!this.campDestruction) return;
    this.collapse.start(this.campDestruction);
    if (this.collapse.advance(this.time)) {
      this.forces.discardInvalidTerrain();
      this.events.discardInvalidTerrain();
      this.build.advance(this.time);
    }
    if (this.collapse.contains(this.player.position)) {
      this.lossCause = "collapse";
      this.finish("lost");
    }
  }

  protected override resolveStep(dt: number): void {
    if (this.campDestruction) this.collapse.start(this.campDestruction);
    this.build.advance(this.time);
    this.events.step(this.time, this.player.position, (damage, at) => this.receiveDamage(damage, at),
      this.build.movementMultiplier(FULL_BOSS_ID, this.time));
    this.reveal();
    if (this.collapse.contains(this.player.position)) {
      this.lossCause = "collapse";
      this.finish("lost");
      return;
    }
    if (this.health <= 0) this.lossCause = "combat";
    super.resolveStep(dt);
    if (this.phase === "playing") this.build.settleGroups(this.time);
  }

  protected override finish(outcome: "won" | "lost"): void {
    super.finish(outcome);
    this.build.cancelDrag();
    this.build.cancelGroupSalvage();
  }
}
