import { FullRun } from "./full-run.ts";
import type { FullThreatId } from "./full-world.ts";
import { FullResearchUi } from "./full-research-ui.ts";
import { FullShelter } from "./full-shelter.ts";
import type { Discoveries } from "./progression-records.ts";
import type { R2Run } from "./r2-run.ts";
import { BLUEPRINT_IDS, hasCompleteBlueprints, R2, RESEARCH_POOLS } from "./r2-config.ts";
import type { BlueprintId, ResearchId, ResearchPool } from "./r2-config.ts";
import {
  createR2RunId, decodeR2Pending, ensureR2Profile, makeFullSettlement, makeR2Settlement, readR2Pending, readR2Profile, saveR2Settlement,
} from "./r2-archive.ts";
import type { R2PendingSettlement, R2Profile } from "./r2-archive.ts";
import type { RunId } from "./progression-records.ts";
import type { GridPosition } from "./terrain.ts";

const poolLabels = { tower: "防御塔", player: "玩家", economy: "经济" } as const;
const pools = Object.keys(RESEARCH_POOLS) as ResearchPool[];
const blueprintLabels = ["I", "II", "III"];
const researchLabels: Record<ResearchId, string> = {
  "research.tower.attack": "塔伤害", "research.tower.speed": "塔攻击间隔", "research.tower.range": "塔射程",
  "research.player.vision": "视野", "research.player.mining": "挖掘伤害", "research.player.movement": "移速",
  "research.player.health": "生命上限", "research.economy.mining": "开采额外金币",
  "research.economy.kills": "击杀额外金币", "research.economy.production": "基地生产间隔",
};
const archiveErrors: Record<string, string> = {
  "corrupt": "档案或恢复包损坏，原数据已保留。",
  "unsupported-version": "档案或恢复包版本不受支持，原数据已保留。",
  "unavailable": "浏览器无法访问档案，请检查存储权限。",
  "different-profile": "恢复包属于另一个档案，当前档案已保留。",
  "missing-profile": "当前来源没有档案。可导出结果，再通过恢复入口建立原档案。",
  "conflict": "同一局的结算内容冲突，原档案已保留。",
  "pending-recovery": "有待保存的结算。请先完成恢复。",
};
const cancels = { left: "离开撤离区域", damage: "受到伤害", action: "执行了其他操作" } as const;

function get<T extends HTMLElement = HTMLElement>(id: string): T {
  return document.getElementById(id) as T;
}

function write(node: HTMLElement, text: string): void {
  if (node.textContent !== text) node.textContent = text;
}

function archived(profile?: R2Profile): BlueprintId[] {
  const ids = profile?.archive.profile.progress.blueprintIds ?? [];
  return BLUEPRINT_IDS.filter((id) => ids.includes(id));
}

function describeBlueprints(ids: readonly BlueprintId[]): string {
  const labels = BLUEPRINT_IDS.flatMap((id, index) => ids.includes(id) ? [blueprintLabels[index]] : []);
  return labels.join(" / ") || "无";
}

function researchValue(id: ResearchId, value: number): string {
  if (id.endsWith(".movement")) return Math.round(120 * value) + " 像素/秒";
  if (id.endsWith(".speed") || id.endsWith(".production")) return value + " ms";
  if (id.endsWith(".vision")) return value + " 格";
  if (id.endsWith(".range")) return value + " 像素";
  return String(value);
}

type StartSortie = (id: RunId, ids: readonly BlueprintId[], carry: boolean, history: Discoveries, threat: FullThreatId) => R2Run;

export class R2Ui {
  private readonly shelter?: FullShelter;
  private readonly fullResearch?: FullResearchUi;
  private recoverable = false;
  private exported = false;
  private profile?: R2Profile;
  private packet?: R2PendingSettlement;
  private archiveAllowed = false;
  private initialized = false;
  private starting = false;
  private importing = false;
  private saving = false;
  private allowCreate = false;
  private exitConfirmed = false;
  private run?: R2Run;
  private selectedBase?: GridPosition;
  private renderedResearch = "";
  private saveState = "idle";
  private readonly onStart: StartSortie;
  private readonly consumeInput: () => void;

  constructor(onStart: StartSortie, consumeInput: () => void, full = false) {
    this.onStart = onStart;
    this.consumeInput = consumeInput;
    get("r2-loadout").innerHTML = `
      <h2>出击准备</h2>
      <p id="r2-profile-status" aria-live="polite"></p>
      <p id="r2-archive-ids"></p>
      <label><input id="r2-carry" type="checkbox" disabled> 携带已归档冲锋枪</label>
      <div class="r1-actions">
        <button id="r2-start" type="button" disabled>开始探索</button>
        <label class="r2-import">恢复撤离结算包 <input id="r2-import" type="file" accept=".json,application/json" disabled></label>
      </div>
      <p>成功撤离并保存后保留蓝图。中途离开会放弃本局。</p>`;
    get("r2-save").innerHTML = `
      <p id="r2-save-text" role="status"></p>
      <div class="r1-actions">
        <button id="r2-retry-save" type="button">重新保存</button>
        <button id="r2-export" type="button">导出待提交结算</button>
      </div>`;
    get("r2-controls").innerHTML = `
      <p id="r2-collection"></p>
      <p id="r2-production"></p>
      <div class="r1-actions">
        <button id="r2-research" type="button">基地研究</button>
        <button id="r2-interact" type="button" disabled>交互 (E)</button>
      </div>
      <p id="r2-activity" aria-live="polite"></p>
      <div id="r2-research-panel" hidden>
        <p>${full ? "防御塔属性上限 Lv.10 · 其余研究见候选" : "属性上限 Lv." + R2.research.cap}</p>
        <div class="r1-actions">
          ${pools.map((pool) => `<button id="r2-research-${pool}" type="button"></button>`).join("")}
        </div>
        <p id="r2-research-feedback" aria-live="polite"></p>
        <div id="r2-options"></div>
      </div>`;
    if (full) {
      this.shelter = new FullShelter(get("r2-loadout"));
      this.fullResearch = new FullResearchUi(get("r2-research-panel"));
    }
    get("r2-start").addEventListener("click", () => { void this.start(); });
    get("r2-retry-save").addEventListener("click", () => { void this.save(); });
    get("r2-export").addEventListener("click", () => this.exportPacket());
    get<HTMLInputElement>("r2-import").addEventListener("change", (event) => {
      const input = event.currentTarget as HTMLInputElement;
      const file = input.files?.[0];
      if (file) void this.importPacket(file);
      input.value = "";
    });
    get("r2-interact").addEventListener("click", () => this.interact());
    get("r2-research").addEventListener("click", () => this.toggleResearch());
    for (const pool of pools) get("r2-research-" + pool).addEventListener("click", () => {
      this.consumeInput();
      const ok = this.run instanceof FullRun ? this.run.buyFullResearch(this.selectedBase, pool, this.fullResearch?.target(this.run,pool)) : this.run?.buyResearch(this.selectedBase, pool);
      this.researchFeedback(ok ? "研究已付费，选择一项即可应用。"
        : "当前无法购买研究。请检查基地、金币和待领取选项。");
    });

    write(get("r2-profile-status"), "正在读取本地档案");
    void this.initialize();
    window.addEventListener("beforeunload", (event) => {
      if (this.exitConfirmed || ((!this.packet || this.recoverable || this.exported) && !this.hasUnsavedFinds())) return;
      event.preventDefault();
      event.returnValue = "";
    });
  }

  private async initialize(): Promise<void> {
    const result = await this.refreshProfile();
    const pending = await readR2Pending();
    if (pending.status === "ok" && pending.packets.length) {
      this.packet = pending.packets[0];
      this.recoverable = true;
      this.allowCreate = result.status === "missing";
      this.setSave("failed", "检测到待保存的撤离结果。可重试保存或导出。");
    } else if (pending.status !== "ok") {
      this.archiveAllowed = false;
      write(get("r2-profile-status"), archiveErrors[pending.status]);
    }
    this.initialized = true;
    get<HTMLInputElement>("r2-import").disabled = false;
    this.syncStartButton();
  }

  private hasUnsavedFinds(): boolean {
    if (this.run?.phase !== "playing") return false;
    if (this.run instanceof FullRun) return Object.values(this.run.discovered).some(entries => entries.length > 0);
    return this.run.weapons.discoveredBlueprints.length > 0;
  }

  allowRestart(): boolean {
    if ((this.packet && (!this.shelter || (!this.recoverable && !this.exported))) || this.saving) {
      write(get("r2-save-text"), "先保存撤离结果，或导出待提交结算。");
      return false;
    }
    if (this.hasUnsavedFinds() && !window.confirm("放弃本局尚未归档的发现并返回？")) return false;
    this.exitConfirmed = true;
    return true;
  }

  interact(): void {
    this.consumeInput();
    if (this.run?.interact()) this.clearResearchFeedback();
  }

  render(run: R2Run): void {
    const { weapons, progression } = run;
    write(get("r2-collection"), "蓝图 " + weapons.ownedBlueprints.length + "/3 · 已归档 "
      + describeBlueprints(weapons.archivedBlueprints) + " · 未归档 " + describeBlueprints(weapons.discoveredBlueprints));
    write(get("r2-production"), run.workingBases > 0
      ? (run instanceof FullRun && run.plainProduction ? "共享生产 · 平原基地 +20% · " : "共享生产 · ") + (progression.productionRemainingMs / (run instanceof FullRun ? run.productionRate : 1) / 1_000).toFixed(1) + " 秒后到账"
      : "共享生产 · 暂停");
    const interaction = run.interaction();
    const interactButton = get<HTMLButtonElement>("r2-interact");
    const channeling = run.extractionEndsAt !== undefined;
    interactButton.disabled = !interaction || channeling || (run instanceof FullRun && interaction === "event" && !run.nearbyEvent?.ready);
    write(interactButton, interaction === "pickup" ? "拾取 (E)" : interaction === "extract" ? "撤离 (E)" : "交互 (E)");
    const pickup = run.lastPickup;
    write(get("r2-activity"), channeling
      ? "正在撤离 · " + Math.max(0, (run.extractionEndsAt! - run.time) / 1_000).toFixed(1) + " 秒"
      : run.extractionCancellation ? "撤离取消 · " + cancels[run.extractionCancellation]
      : pickup ? "蓝图 " + describeBlueprints([pickup.id]) + (pickup.added ? " 已取得" : " 已拥有")
        + (pickup.unlocked ? " · 无限储备已解锁" : pickup.granted ? " · 按 2 试用冲锋枪" : "")
        + (pickup.bonus ? " · 物资 +" + pickup.bonus : "") : "");
    get<HTMLButtonElement>("r2-research").disabled = run.phase !== "playing";
    const panel = get("r2-research-panel");
    if (run.phase !== "playing") panel.hidden = true;
    if (!panel.hidden) this.renderResearch(run);

    if (run.phase === "won" && this.saveState === "idle" && this.profile) {
      this.packet = run instanceof FullRun ? makeFullSettlement(this.profile, run.runId,run.discovered)
        : makeR2Settlement(this.profile, run.runId, weapons.discoveredBlueprints);
      void this.save();
    }
  }

  private async refreshProfile() {
    const result = await readR2Profile();
    this.profile = result.status === "ok" ? result.profile : undefined;
    this.archiveAllowed = result.status === "ok" || result.status === "missing";
    write(get("r2-profile-status"), result.status === "ok" ? "本地档案已读取"
      : result.status === "missing" ? "未创建本地档案" : archiveErrors[result.status]);
    this.shelter?.refresh(this.profile?.archive.profile.progress);
    const ids = archived(this.profile);
    write(get("r2-archive-ids"), "已归档蓝图 " + ids.length + "/3 · " + describeBlueprints(ids));
    const carry = get<HTMLInputElement>("r2-carry");
    carry.disabled = !hasCompleteBlueprints(ids);
    if (carry.disabled) carry.checked = false;
    this.syncStartButton();
    return result;
  }

  private syncStartButton(): void {
    get<HTMLButtonElement>("r2-start").disabled = !this.initialized || !this.archiveAllowed || Boolean(this.packet)
      || this.starting || this.importing || this.saving;
  }

  private async start(): Promise<void> {
    if (!this.initialized || this.run || this.starting || this.importing || this.saving || this.packet || !this.archiveAllowed) return;
    this.starting = true;
    this.syncStartButton();
    try {
      const ready = await ensureR2Profile();
      if (ready.status !== "ok" && ready.status !== "write-failed") {
        write(get("r2-profile-status"), archiveErrors[ready.status]);
        return;
      }
      this.profile = ready.profile;
      this.allowCreate = ready.status === "write-failed";
      if (this.allowCreate && !window.confirm("本地档案暂时写入失败。仍要开始吗？撤离后可重试或先导出结算。")) return;
      const ids = archived(this.profile);
      this.saveState = "idle";
      const save = get("r2-save");
      save.dataset.status = "idle";
      save.hidden = true;
      this.run = this.onStart(createR2RunId(), ids, get<HTMLInputElement>("r2-carry").checked && hasCompleteBlueprints(ids),
        this.profile.archive.profile.progress, this.shelter?.threat ?? "threat.base");
      this.shelter?.leave();
      get("r2-loadout").hidden = true;
    } finally {
      this.starting = false;
      this.syncStartButton();
    }
  }

  private toggleResearch(): void {
    if (this.run?.phase !== "playing") return;
    this.consumeInput();
    const panel = get("r2-research-panel");
    panel.hidden = !panel.hidden;
    if (panel.hidden) return;
    this.selectedBase = this.run.closestVisibleBase();
    this.clearResearchFeedback();
  }

  private renderResearch(run: R2Run): void {
    if (run instanceof FullRun && this.fullResearch) {
      this.fullResearch.render(run,run.usableBase(this.selectedBase),(id,choice) => {
        this.consumeInput();
        if (run.chooseFullResearch(id,choice)) this.researchFeedback("研究已应用。");
      });
      return;
    }
    const { progression } = run;
    const pending = progression.pending;
    const usable = run.usableBase(this.selectedBase);
    for (const pool of pools) {
      const button = get<HTMLButtonElement>("r2-research-" + pool);
      const cost = progression.price(pool);
      button.disabled = !usable || Boolean(pending) || cost === undefined || run.armory.gold < cost;
      write(button, poolLabels[pool] + " · " + (cost === undefined ? "已封顶" : cost + " 金币"));
    }
    const key = String(pending?.id ?? "") + (usable ? "Y" : "N");
    if (key === this.renderedResearch) return;
    this.renderedResearch = key;
    const options = get("r2-options");
    options.replaceChildren();
    if (!usable && !pending) write(options, "选择研究时需要一座当前可见且正常工作的基地。");
    pending?.choices.forEach((id, index) => {
      const level = progression.levels[id];
      const before = researchValue(id, progression.value(id));
      const after = researchValue(id, progression.value(id, level + 1));
      const button = document.createElement("button");
      button.type = "button";
      button.id = "r2-choice-" + index;
      button.dataset.researchId = id;
      button.textContent = researchLabels[id] + " Lv." + level + " → " + (level + 1) + " · " + before + " → " + after;
      button.addEventListener("click", () => {
        this.consumeInput();
        if (run.chooseResearch(pending.id, id)) this.researchFeedback("研究已应用。");
      });
      options.append(button);
    });
  }

  private clearResearchFeedback(): void { this.researchFeedback(""); }
  private researchFeedback(message: string): void { write(get("r2-research-feedback"), message); }

  private setSave(status: string, message: string): void {
    const save = get("r2-save");
    save.hidden = false;
    save.dataset.status = status;
    this.saveState = status;
    write(get("r2-save-text"), message);
    this.syncStartButton();
    get<HTMLButtonElement>("r2-retry-save").hidden = status !== "failed";
    get<HTMLButtonElement>("r2-export").hidden = status !== "failed" || !this.packet;
  }

  private async save(): Promise<void> {
    if (!this.packet || this.saving) return;
    this.saving = true;
    this.setSave("saving", "撤离完成，正在保存。");
    try {
      const result = await saveR2Settlement(this.packet, { allowCreate: this.allowCreate });
      if (result.status === "saved" || result.status === "already-saved") {
        await this.refreshProfile();
        this.packet = undefined;
        this.setSave("saved", "撤离完成 · 已永久保存");
        if (!this.run) {
          const pending = await readR2Pending();
          if (pending.status === "ok" && pending.packets.length) {
            this.packet = pending.packets[0];
            this.setSave("failed", "仍有待保存的撤离结果。");
          }
        }
        return;
      }
      if (result.status === "write-failed") this.recoverable = result.pendingRetained;
      this.setSave("failed", result.status === "write-failed"
        ? result.pendingRetained ? "档案写入失败。结算暂存成功，可重新保存或导出。"
          : "档案和暂存均写入失败。此页仍可重试，关闭前请导出结算。"
        : (archiveErrors[result.status] ?? "保存失败。") + " 可导出结算。");
    } finally {
      this.saving = false;
      this.syncStartButton();
    }
  }

  private exportPacket(): void {
    if (!this.packet) return;
    const url = URL.createObjectURL(new Blob([JSON.stringify(this.packet)], { type: "application/json" }));
    const link = document.createElement("a");
    link.href = url;
    link.download = "estd-" + this.packet.increment.runId + ".json";
    link.click();
    if (this.shelter) this.exported = window.confirm("请核对下载的恢复包。已保存文件，可安全返回？");
    window.setTimeout(() => URL.revokeObjectURL(url), 1_000);
  }

  private async importPacket(file: File): Promise<void> {
    if (!this.initialized || this.starting || this.importing || this.saving || this.packet || this.run) return;
    this.importing = true;
    this.syncStartButton();
    try {
      const decoded = decodeR2Pending(await file.text());
      if (decoded.status !== "ok") {
        write(get("r2-profile-status"), archiveErrors[decoded.status]);
        return;
      }
      const current = await readR2Profile();
      if (current.status === "ok" && current.profile.profileId !== decoded.packet.profileId) {
        write(get("r2-profile-status"), archiveErrors["different-profile"]);
        return;
      }
      if (current.status !== "ok" && current.status !== "missing") {
        write(get("r2-profile-status"), archiveErrors[current.status]);
        return;
      }
      if (!window.confirm("恢复此撤离结算？已有档案只会合并同一身份的新发现。")) return;
      this.packet = decoded.packet;
      this.allowCreate = true;
      await this.save();
    } catch {
      write(get("r2-profile-status"), "无法读取结算文件。");
    } finally {
      this.importing = false;
      this.syncStartButton();
    }
  }
}
