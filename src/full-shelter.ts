import type { Discoveries } from "./progression-records.ts";
import { exportPortableProfile } from "./r2-archive.ts";

const terminals = [
  { id: "sortie", x: 9, y: 3, label: "出击终端", color: "#a3edcb" },
  { id: "archive", x: 3, y: 3, label: "档案终端", color: "#8bbbe1" },
  { id: "trophy", x: 3, y: 6, label: "称号展台", color: "#ddc48a" },
] as const;
type Terminal = typeof terminals[number]["id"];
const names: Record<string, string> = { gold:"金", wood:"木", water:"水", fire:"火", earth:"土", basic:"基础塔",shotgun:"霰弹", extractor:"捞钱", lookout:"瞭望", gatling:"加特林", sniper:"狙击" };
export const fullName = (id: string) => names[id.split(".").at(-1) ?? ""] ?? id;

export class FullShelter {
  private readonly canvas: HTMLCanvasElement;
  private readonly panel: HTMLElement;
  private readonly keys = new Set<string>();
  private at = { x: 9.5, y: 4.5 };
  private selected: Terminal = "sortie";
  private history?: Discoveries;
  private previous = 0;
  private frameId = 0;

  private readonly host: HTMLElement;

  constructor(host: HTMLElement) {
    this.host = host;
    const map = document.createElement("section");
    map.className = "full-shelter";
    map.innerHTML = '<h2>安全屋</h2><canvas id="full-shelter-map" width="540" height="360" aria-label="可行走的安全屋，WASD 移动，E 使用附近终端"></canvas><p>WASD 移动 · E 使用附近终端 · 点击终端也可查看</p><div id="full-terminal"></div>';
    host.prepend(map);
    this.canvas = map.querySelector("canvas")!;
    this.panel = map.querySelector("#full-terminal")!;
    const deployment = document.createElement("section");
    deployment.id = "full-deployment";
    for (const child of Array.from(host.children)) if (child !== map) deployment.append(child);
    host.append(deployment);
    const label = document.createElement("label");
    label.innerHTML = '威胁 <select id="full-threat"><option value="threat.base">基础</option><option value="threat.high" disabled>高威胁 · 毁营撤离后开放</option></select>';
    deployment.querySelector(".r1-actions")!.before(label);
    this.canvas.addEventListener("pointerdown", (event) => {
      const bounds = this.canvas.getBoundingClientRect();
      const x = (event.clientX - bounds.left) * 12 / bounds.width;
      const y = (event.clientY - bounds.top) * 8 / bounds.height;
      const terminal = terminals.find((item) => Math.hypot(item.x + .5 - x, item.y + .5 - y) < 1.25);
      if (terminal) this.select(terminal.id);
    });
    window.addEventListener("keydown", (event) => {
      if (this.host.hidden || event.target instanceof HTMLInputElement || event.target instanceof HTMLSelectElement) return;
      if (["KeyW","KeyA","KeyS","KeyD"].includes(event.code)) this.keys.add(event.code);
      if (!event.repeat && event.code === "KeyE") {
        const item = terminals.find((station) => Math.hypot(this.at.x - station.x - .5, this.at.y - station.y - .5) < 1.8);
        if (item) this.select(item.id);
      }
    });
    window.addEventListener("keyup", e => this.keys.delete(e.code));
    window.addEventListener("blur", () => this.keys.clear());
    this.select("sortie");
    this.frameId = requestAnimationFrame(this.frame);
  }

  get threat(): "threat.base" | "threat.high" {
    return this.history?.unlockedContentIds.includes("threat.high") && this.host.querySelector<HTMLSelectElement>("#full-threat")?.value === "threat.high" ? "threat.high" : "threat.base";
  }

  refresh(history?: Discoveries): void {
    this.history = history;
    const high = this.host.querySelector<HTMLOptionElement>('option[value="threat.high"]')!;
    high.disabled = !history?.unlockedContentIds.includes("threat.high");
    high.textContent = high.disabled ? "高威胁 · 毁营撤离后开放" : "高威胁 · 更强守军和较高物资收益";
    this.select(this.selected);
  }

  leave(): void { cancelAnimationFrame(this.frameId); this.keys.clear(); }

  private select(id: Terminal): void {
    this.selected = id;
    // The deployment form belongs to the sortie terminal.
    this.host.querySelector<HTMLElement>("#full-deployment")!.hidden = id !== "sortie";
    const data = this.history;
    if (id === "trophy") {
      this.panel.textContent = data?.unlockedContentIds.includes("title.warden") ? "已展出称号 · 守望者" + (data.unlockedContentIds.includes("boss.warden") ? " · 已归档守卫击败记录" : "") : "称号空位 · 击败守卫并携带记录撤离";
    } else if (id === "archive") {
      const counts = ["gold","wood","water","fire","earth"].map(e => fullName(e) + " " + (data?.elementFragments.find(f => f.elementId === "element." + e)?.count ?? 0) + "/4");
      const forms = data?.cardPoolEligibilityIds.filter(key => key.startsWith("form.")).map(fullName) ?? [];
      this.panel.textContent = "归档蓝图 " + (data?.blueprintIds.map(key => key.split(".").at(-1)?.toUpperCase()).join(" / ") || "无") + "　元素 " + counts.join(" · ") + "　形态 " + (forms.join("、") || "无");
      const download = document.createElement("button");
      download.textContent = "导出完整档案 JSON";
      download.addEventListener("click", async () => {
        try {
          const copy = await exportPortableProfile();
          const url = URL.createObjectURL(new Blob([JSON.stringify(copy)], { type: "application/json" }));
          const link = document.createElement("a");
          link.href = url;
          link.download = "ESTD-browser-profile.json";
          link.click();
          window.setTimeout(() => URL.revokeObjectURL(url), 1000);
        } catch {
          download.textContent = "档案读取失败 · 重试导出";
        }
      });
      this.panel.append(download);
    } else this.panel.textContent = "";
    this.draw();
  }

  private frame = (stamp: number): void => {
    if (this.host.hidden) return;
    const dt = Math.min(70, stamp - (this.previous || stamp)) / 1000;
    this.previous = stamp;
    const dx = Number(this.keys.has("KeyD")) - Number(this.keys.has("KeyA"));
    const dy = Number(this.keys.has("KeyS")) - Number(this.keys.has("KeyW"));
    if (dx || dy) {
      const speed = 4 * dt / Math.hypot(dx,dy);
      this.at.x = Math.max(1.25, Math.min(10.75, this.at.x + dx * speed));
      this.at.y = Math.max(1.25, Math.min(6.8, this.at.y + dy * speed));
      this.draw();
    }
    this.frameId = requestAnimationFrame(this.frame);
  };

  private draw(): void {
    const c = this.canvas.getContext("2d");
    if (!c) return;
    c.fillStyle = "#101b20"; c.fillRect(0, 0, 540, 360);
    for (let y = 1; y < 7; y++) for (let x = 1; x < 11; x++) {
      c.fillStyle = (x + y) % 2 ? "#273737" : "#293b3b"; c.fillRect(x * 45, y * 45, 44, 44);
    }
    for (const item of terminals) {
      const x = (item.x + .5) * 45, y = (item.y + .5) * 45;
      c.fillStyle = "#17282b"; c.fillRect(x - 18, y - 14, 36, 24);
      c.strokeStyle = item.color; c.lineWidth = item.id === this.selected ? 3 : 1; c.strokeRect(x - 18, y - 14, 36, 24);
      c.fillStyle = item.color; c.fillRect(x - 10, y - 7, 20, 4);
      c.font = "13px sans-serif"; c.textAlign = "center"; c.fillText(item.label, x, y - 23);
    }
    c.fillStyle = "#dcfff0"; c.fillRect(this.at.x * 45 - 6, this.at.y * 45 - 6, 12, 12);
  }
}
