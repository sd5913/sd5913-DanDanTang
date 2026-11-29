import type { FullRun } from "./full-run.ts";
import { fullName } from "./full-shelter.ts";
import type { FullChoiceId, FullResearchId } from "./full-build-config.ts";
import type { ResearchPool } from "./r2-config.ts";

const pools = ["tower", "player", "economy"] as const;
const poolsZh = {tower:"防御塔",player:"玩家",economy:"经济"};
const attributes: Record<FullResearchId,string> = {
  "research.tower.attack":"塔伤害","research.tower.speed":"塔攻击间隔","research.tower.range":"塔射程",
  "research.player.health":"生命上限","research.player.mining":"开路伤害","research.player.vision":"视野",
  "research.player.movement":"移速","research.economy.mining":"开采收益","research.economy.kills":"击杀收益",
  "research.economy.production":"基地生产间隔","research.economy.extraction":"捞钱效率",
};
const name = (id: FullChoiceId) => attributes[id as FullResearchId] ?? fullName(id) + (id.startsWith("module.") ? "模块" : "形态卡");

export class FullResearchUi {
  private readonly select: HTMLSelectElement;
  private optionsKey = "";
  private offerKey = "";

  constructor(panel: HTMLElement) {
    const label = document.createElement("label");
    label.textContent = "定向研究 ";
    this.select = document.createElement("select");
    this.select.id = "full-target";
    label.append(this.select);
    panel.prepend(label);
  }

  target(run: FullRun, pool: ResearchPool): FullChoiceId | undefined {
    const id = this.select.value as FullChoiceId;
    return run.buildResearch.quote(pool).targets.includes(id) ? id : undefined;
  }

  render(run: FullRun, baseUsable: boolean, onChoice: (id: number, choice: FullChoiceId) => void): void {
    const research = run.buildResearch;
    const all = pools.map(pool => [pool,research.quote(pool)] as const);
    const key = all.map(([,q]) => q.targets.join("|")).join("/");
    if (this.optionsKey !== key) {
      const old = this.select.value;
      this.optionsKey = key;
      this.select.replaceChildren(new Option("不指定", ""));
      for (const [pool,q] of all) {
        const section = document.createElement("optgroup");
        section.label = poolsZh[pool];
        for (const id of q.targets) section.append(new Option(name(id),id));
        this.select.append(section);
      }
      if (Array.from(this.select.options).some(option => option.value === old)) this.select.value = old;
    }
    const offer = research.offer;
    this.select.disabled = !!offer;
    for (const [pool,q] of all) {
      const btn = document.getElementById("r2-research-"+pool) as HTMLButtonElement;
      btn.disabled = !baseUsable || !!offer || q.cost === undefined || run.armory.gold < q.cost;
      const text = poolsZh[pool] + (q.cost === undefined ? " · 已封顶" : " · " + q.cost + " 金币");
      if (btn.textContent !== text) btn.textContent = text;
    }
    const display = (offer?.id ?? "-") + "/" + baseUsable;
    if (this.offerKey === display) return;
    this.offerKey = display;
    const box = document.getElementById("r2-options")!;
    box.replaceChildren();
    if (!baseUsable && !offer) box.textContent = "在一座可见且正常工作的基地购买研究。";
    offer?.choices.forEach((choice,i) => {
      const btn = document.createElement("button");
      btn.type = "button"; btn.id = "r2-choice-" + i; btn.dataset.researchId = choice;
      let text = name(choice);
      if (choice.startsWith("research.")) {
        const attr = choice as FullResearchId;
        const level = research.level(attr);
        text += " Lv." + level + " → " + (level+1) + " · " + research.value(attr) + " → " + research.value(attr,level+1);
      }
      btn.textContent = text; btn.onclick = () => onChoice(offer.id,choice); box.append(btn);
    });
  }
}
