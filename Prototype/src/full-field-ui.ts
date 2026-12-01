import { FULL_MODULES } from "./full-build-config.ts";
import type { FullModuleId, FullPattern, FullRotation } from "./full-build-config.ts";
import type { FullRun } from "./full-run.ts";
import { fullName } from "./full-shelter.ts";
import type { GridPosition } from "./terrain.ts";

const get = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;
const say = (node: HTMLElement, message: string) => { if (node.textContent !== message) node.textContent = message; };
const same = (a: GridPosition | undefined, b: GridPosition) => a?.col === b.col && a.row === b.row;
export const fullSiteNames: Record<string,string> = {
  blueprint:"武器蓝图",fragment:"研究碎片","weapon-cache":"武器库","element-cache":"元素库",boss:"守卫祭坛",
};
type Mode = "group-owner" | "group-place" | "single-owner" | "flare-owner" | "flare-target" | "disassemble";

export class FullFieldUi {
  private run?: FullRun;
  private owner?: string;
  private group?: string;
  private mode?: Mode;
  private rotation: FullRotation = 0;
  private inventoryKey = "";
  private readonly stop: () => void;
  private readonly notice: HTMLElement;
  private get module(): FullModuleId { return get<HTMLSelectElement>("full-module").value as FullModuleId; }
  private get pattern(): FullPattern { return get<HTMLSelectElement>("full-pattern").value as FullPattern; }

  constructor(stop: () => void) {
    this.stop = stop;
    const container = document.createElement("section");
    container.className = "r1-section full-field";
    container.innerHTML = `<p id="full-pressure"></p><p id="full-nearby"></p><p id="full-discovery"></p>
      <details id="full-construction"><summary>卡片与模块</summary>
        <p id="full-growth"></p><p id="full-counts"></p><div class="r1-actions"><button id="full-claim">领取待发卡</button><button id="full-stash">放入库存</button></div>
        <div id="full-inventory" class="r1-actions"></div>
        <label>元素 <select id="full-module">${FULL_MODULES.map(id => '<option value="'+id+'">'+fullName(id)+'</option>').join("")}</select></label>
        <label>形状 <select id="full-pattern"><option value="square">方阵</option><option value="line">直线</option></select></label>
        <div class="r1-actions"><button id="full-rotate">旋转 0°</button><button id="full-group-mode">放置四块</button>
        <button id="full-single-owner">选择单块归属</button><button id="full-remove">拆回模块组</button></div>
      </details>
      <div class="r1-actions"><button id="full-flare">投放照明弹</button><button id="full-return" hidden>返回安全屋</button></div>
      <p id="full-action" role="status"></p><p id="full-tower-stats"></p>`;
    get("r2-controls").after(container);
    this.notice = get("full-action");
    const activate = (mode: Mode, hint: string) => {
      if (!this.run || this.run.phase !== "playing") return;
      stop(); this.run.build.cancelDrag(); this.mode = mode; this.owner = undefined;
      this.group = undefined; say(this.notice,hint);
    };
    get("full-group-mode").onclick = () => activate("group-owner","选择归属塔，再点击四块模块的起点。");
    get("full-single-owner").onclick = () => activate("single-owner","点选归属塔或已有草组，再拖放单块卡。");
    get("full-flare").onclick = () => activate("flare-owner","选择瞭望塔，再点击照明位置。");
    get("full-remove").onclick = () => activate("disassemble","点击要拆回的模块组。");
    get("full-rotate").onclick = () => {
      this.rotation = ((this.rotation + 1) % 4) as FullRotation; say(get("full-rotate"),"旋转 "+this.rotation*90+"°");
    };
    get("full-claim").onclick = () => {
      const run = this.run;
      const base = run?.baseSource();
      if (run && base) say(this.notice,"已发至基地附近 · "+run.build.claim(base)+" 张");
    };
    get("full-stash").onclick = () => {
      if (this.run?.build.dragging) { this.run.build.stashDrag(); say(this.notice,"已放入库存"); }
    };
  }

  get actionLabel(): string | undefined {
    if (this.run?.build.dragging) return "拖放卡片";
    if (!this.mode) return;
    return {"group-owner":"选择模块归属塔","group-place":"放置模块组","single-owner":"选择单块归属",
      "flare-owner":"选择瞭望塔","flare-target":"瞄准照明区域","disassemble":"拆卸模块组"}[this.mode];
  }

  reset(): void {
    this.mode = undefined;
    this.run?.build.cancelDrag();
    say(this.notice,"");
  }

  press(run: FullRun, cell: GridPosition): boolean {
    if (run.phase !== "playing") return false;
    const tower = run.field.map.getBuilding(cell);
    const validTower = run.isVisible(cell) && tower?.kind === "tower";
    const module = run.isVisible(cell) ? run.build.moduleAt(cell) : undefined;
    if (this.mode === "group-owner" || this.mode === "single-owner" || this.mode === "flare-owner") {
      if (this.mode === "single-owner" && module) {
        this.group = module.id; this.owner = module.ownerId; this.mode = undefined;
        say(this.notice,"已选模块组，拖入下一块。");
      } else if (validTower) {
        this.owner = tower.id; this.group = undefined;
        this.mode = this.mode === "group-owner" ? "group-place" : this.mode === "flare-owner" ? "flare-target" : undefined;
        say(this.notice,this.mode ? "点击目标位置 · Esc 取消" : "已选归属塔，拖放单块模块。");
      } else say(this.notice,"请选择可见的己方防御塔。");
      return true;
    }
    if (this.mode === "group-place" && this.owner) {
      this.action(run.build.placeGroup(this.owner,this.module,this.pattern,this.rotation,cell),"四块模块已安装");
      return true;
    }
    if (this.mode === "flare-target" && this.owner) {
      this.action(run.build.launchFlare(this.owner,cell),"照明弹已投放");
      return true;
    }
    if (this.mode === "disassemble") {
      if (!module) say(this.notice,"这里没有可拆的模块组。");
      else this.action(run.build.dismantleGroup(module.id),"开始拆回模块");
      return true;
    }
    if (run.build.dragging) return true;
    const card = run.build.cards.find(c => c.state === "ground" && same(c.cell,cell));
    if (!card || !run.isVisible(cell) || !run.build.beginDrag(card.id)) return false;
    this.stop(); say(this.notice,"拖到目标释放 · 可拖入库存或按 Esc 放回"); return true;
  }

  release(run: FullRun, cell?: GridPosition, stash = false): void {
    if (!run.build.dragging) return;
    if (stash) { run.build.stashDrag(); say(this.notice,"已放入库存"); return; }
    if (!cell || run.phase !== "playing") { run.build.cancelDrag(); return; }
    const result = run.build.dropCard(cell,this.owner,this.group);
    if (result) run.build.cancelDrag();
    this.action(result,"卡片已安装");
    if (!result) {
      const placed = run.build.moduleAt(cell);
      if (placed) { this.owner = placed.ownerId; this.group = placed.status === "draft" ? placed.id : undefined; }
    }
  }

  private action(error: string | undefined, ok: string): void {
    if (error) {
      const reasons: Record<string,string> = { "not-visible":"位置不在视野内","occupied":"格子已被占用","invalid-terrain":"地面无法安装",
        "incompatible":"此形态不兼容","insufficient-cards":"材料不足","too-far":"超出作用距离","cooldown":"照明弹冷却中",
        "remove-modules-first":"先拆回已装模块，再改造为此形态","disconnected":"模块须正交贴塔或接入所选草组","same-form":"这座塔已经是此形态","no-tower":"请选择可见的己方防御塔","not-enough-cards":"先把四张同元素材料拖入库存","group-limit":"此塔的两个组槽已用完","invalid-recipe":"围绕归属塔摆放，四块必须正交相连","choose-tower":"请先选定归属塔","choose-group":"请选择要扩展的草组","no-lookout":"需要一座瞭望塔","incompatible-form":"此形态无法安装元素","not-connected":"四块模块须正交连通并直接接塔" };
      say(this.notice,reasons[error] ?? "无法放置 · "+error);
    } else { this.mode = undefined; say(this.notice,ok); }
  }

  preview(run: FullRun, cell?: GridPosition): {cells: readonly GridPosition[]; reason?: string; radius?: number; repeatsEffect?: boolean} | undefined {
    if (!cell || run.phase !== "playing") return;
    if (this.mode === "group-place" && this.owner) {
      const group=run.build.previewGroup(this.owner,this.module,this.pattern,this.rotation,cell);
      say(this.notice,group.repeatsEffect?"同类效果取最高或刷新 · 点击确认":"点击目标位置 · Esc 取消");
      return group;
    }
    if (this.mode === "flare-target" && this.owner) {
      const tower = run.build.towerState(this.owner);
      if (tower) {
        const inRange = Math.hypot(cell.col-tower.cell.col,cell.row-tower.cell.row)*24 <= tower.flareProjection;
        return {cells:[cell],radius:tower.flareRadius,reason:!inRange || tower.flareReadyAt>run.time?"unavailable":undefined};
      }
    }
    if (run.build.dragging) return {cells:[cell],reason:run.build.previewCard(cell,this.owner,this.group)};
  }

  render(run: FullRun, hover?: GridPosition): void {
    this.run = run;
    const state = run.collapse;
    const pressure = run.campDestruction
      ? (state.startsAt !== undefined && state.startsAt > run.time ? "崩塌预警 · "+Math.ceil((state.startsAt-run.time)/1000)+" 秒" : "向北撤离 ↑ · 崩塌前沿第 "+state.frontier+" 行")
      : "毁营将触发由南向北的崩塌";
    say(get("full-pressure"),pressure);
    const nearby = run.nearbyEvent;
    const region = run.field.map.getBiome(run.player.cell);
    const regions = {plain:"平原 · 基地共享产线 +20%",highland:"高地 · 常规攻击塔射程 +1 格",lake:"湖畔",ordinary:"普通地貌"};
    const clue = run.markers.find(mark => run.isVisible(mark.cell)
      && (hover ? same(mark.cell,hover) : false));
    const boss = run.events.boss;
    const bossText = nearby?.kind === "boss" ? {dormant:"按 E 激活",activating:"正在苏醒",fighting:"交战中 · 阶段 "+boss.stage,defeated:"已击败",lost:"已崩塌"}[boss.phase] : undefined;
    const markerText = clue?.kind==="boss" ? "警戒标记 · 守卫需主动激活"
      : clue?.kind==="weapon-cache" ? "武器库路标 · 有守军，含蓝图或补给" : clue?.element ? fullName(clue.element)+"元素库路标 · 有守军，含两枚碎片" : undefined;
    say(get("full-nearby"),markerText ?? (nearby ? (fullSiteNames[nearby.kind] ?? "物资") +
      (nearby.kind === "element-cache" ? " · "+fullName(nearby.element) : "") + " · " +
      (bossText ?? (nearby.ready ? "按 E" : "仍有守卫")) : regions[region ?? "ordinary"]) + " · " + (run.threatId==="threat.high"?"高威胁":"基础威胁"));
    const research = run.buildResearch;
    say(get("full-growth"),"塔伤害 "+research.level("research.tower.attack")+"/10 · 攻速 "+research.level("research.tower.speed")+"/10 · 射程 "+research.level("research.tower.range")+"/10");
    const last=run.latestDiscovery;
    const reward=last?.reward;
    const pickupText=reward?.kind==="boss" ? "守卫已击败 · 携带称号撤离以归档"
      : reward?.kind==="fragment" ? fullName(reward.element)+"碎片 ×"+reward.count
      : reward?.kind==="supplies" ? "物资 +"+reward.gold
      : reward?.kind==="blueprint" ? (run.lastPickup?.unlocked?"三片齐全 · 冲锋枪无限储备":"取得蓝图 · 按 2 切换武器") : "";
    const cardText=last?.grants.map(g=>fullName(g.cardId)+(g.cardId.startsWith("module.")?"模块":"形态卡")+" ×"+g.count).join("、") ?? "";
    say(get("full-discovery"),[pickupText,cardText].filter(Boolean).join(" · "));
    const cards = run.build.cards;
    const inventory = cards.filter(c=>c.state==="inventory");
    const pending = cards.filter(c=>c.state==="pending").length;
    say(get("full-counts"),"待领取 "+pending+" · 地面 "+cards.filter(c=>c.state==="ground").length+" · 库存 "+inventory.length);
    get<HTMLButtonElement>("full-claim").disabled = !pending || !run.baseSource() || run.phase !== "playing";
    get("full-return").hidden = run.phase === "playing";
    get("full-flare").hidden = !Array.from(run.field.map.getBuildings()).some(b=>b.kind==="tower" && run.build.towerState(b.id)?.formId === "form.lookout");
    const key = inventory.map(c=>c.id).join("/");
    if (key !== this.inventoryKey) {
      this.inventoryKey = key;
      const area = get("full-inventory"); area.replaceChildren();
      for (const card of inventory) {
        const button = document.createElement("button");
        button.textContent = fullName(card.cardId); button.dataset.cardId = card.id;
        button.onpointerdown = e => {
          if (e.button !== 0 || run.phase !== "playing" || !run.build.beginDrag(card.id)) return;
          this.stop(); e.preventDefault(); say(this.notice,"拖到目标释放");
        };
        area.append(button);
      }
    }
    const building = hover && run.isVisible(hover) ? run.field.map.getBuilding(hover) : undefined;
    const tower = building?.kind === "tower" ? run.build.towerState(building.id) : undefined;
    const group = hover && run.isVisible(hover) ? run.build.moduleAt(hover) : undefined;
    const stats = tower?.formId === "form.lookout" ? "投射 "+tower.flareProjection/24+" 格 · 照明半径 "+tower.flareRadius/24+
      " 格 · 冷却 "+Math.ceil(Math.max(0,tower.flareReadyAt-run.time)/1000)+" 秒"
      : tower?.formId === "form.extractor" ? "非攻击塔 · 提取半径 "+(tower.range/24).toFixed(1)+" 格 · "+
        ({idle:"等待目标",extracting:"正在提取",exhausted:"范围内份额已用尽"}[tower.extractionStatus])
      : tower ? "伤害 "+tower.damage+" · 间隔 "+tower.intervalMs+" ms · 射程 "+(tower.range/24).toFixed(1)+" 格"+
        (tower.coverage ? " · 群攻半径 "+(tower.coverage/24).toFixed(1)+" 格" : "") : "";
    say(get("full-tower-stats"),tower ? fullName(tower.formId)+" · "+stats
      : group ? fullName(group.moduleId)+" · "+group.cells.length+"/4 · "+(group.recipe ?? "未形成配方")+" · 同类效果取最高或刷新" : "");
  }
}
