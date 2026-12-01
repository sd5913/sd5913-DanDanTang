import type { FullRun } from "./full-run.ts";
import { cellCenter, TILE_SIZE, worldToCell } from "./player.ts";
import type { GridPosition } from "./terrain.ts";

const t = TILE_SIZE;
const colors: Record<string,string> = {gold:"#ffda70",fire:"#ff8357",earth:"#c99b68",water:"#70c6fc",wood:"#a0e289",
  shotgun:"#ffb574",extractor:"#ffdf76",lookout:"#b6e8ed",gatling:"#78ecc7",sniper:"#c1b4ff",basic:"#adf2d7"};
const symbols: Record<string,string> = {gold:"金",fire:"火",earth:"土",water:"水",wood:"木",shotgun:"散",extractor:"采",lookout:"瞭",gatling:"连",sniper:"狙"};
const suffix = (id: string) => id.split(".").at(-1) ?? id;
const color = (id: string) => colors[suffix(id)] ?? "#def7e8";

export function drawFullField(ctx: CanvasRenderingContext2D, run: FullRun, preview?: {cells:readonly GridPosition[];reason?:string; radius?:number; repeatsEffect?:boolean}): void {
  const label = (cell: GridPosition, text: string, ink: string, size=11) => {
    const p = cellCenter(cell); ctx.textAlign="center"; ctx.font="bold "+size+"px system-ui";
    ctx.fillStyle="#101b22"; ctx.fillRect(p.x-8,p.y-8,16,16); ctx.fillStyle=ink; ctx.fillText(text,p.x,p.y+4);
  };
  for (const marker of run.markers) if(run.isVisible(marker.cell)) {
    label(marker.cell,marker.kind==="weapon-cache"?"◀":"▶","#e8d5ad",12);
  }
  for (const pickup of run.events.pickups) {
    if (!run.isVisible(pickup.cell)) continue;
    if (pickup.kind === "blueprint") label(pickup.cell,"◇","#a8dffe",15);
    else label(pickup.cell,symbols[suffix(pickup.element)] ?? "◆",color(pickup.element));
  }
  for (const site of run.events.sites) if (run.isVisible(site.cell)) {
    label(site.cell,site.kind === "weapon-cache" ? "武" : site.kind === "element-cache" ? "元" : "祭","#fff4d8");
    ctx.strokeStyle="#fbf4e2";ctx.lineWidth=1;ctx.strokeRect(site.cell.col*t+2,site.cell.row*t+2,t-4,t-4);
  }
  for (const group of run.build.groups) for (const cell of group.cells) {
    if (!run.isVisible(cell)) continue;
    ctx.fillStyle=color(group.moduleId); ctx.globalAlpha=group.recipe ? .32 : .15;
    ctx.fillRect(cell.col*t+2,cell.row*t+2,t-4,t-4); ctx.globalAlpha=1;
    ctx.strokeStyle=color(group.moduleId); ctx.lineWidth=group.recipe?1.7:.8;
    ctx.strokeRect(cell.col*t+3,cell.row*t+3,t-6,t-6);
  }
  for (const b of run.field.map.getBuildings()) if (b.kind === "tower" && run.isVisible(b.cell)) {
    const tower=run.build.towerState(b.id);
    if (tower && tower.formId !== "form.basic") label(b.cell,symbols[suffix(tower.formId)],color(tower.formId));
  }
  for (const card of run.build.cards) if (card.state==="ground" && card.cell && run.isVisible(card.cell)) {
    const p=cellCenter(card.cell);
    ctx.fillStyle="#172332"; ctx.fillRect(p.x-7,p.y-10,14,19); ctx.strokeStyle=color(card.cardId);ctx.lineWidth=1.8;ctx.strokeRect(p.x-7,p.y-10,14,19);
    ctx.fillStyle=color(card.cardId);ctx.font="bold 10px system-ui";ctx.textAlign="center";ctx.fillText(symbols[suffix(card.cardId)] ?? "卡",p.x,p.y+3);
  }
  for (const flare of run.build.activeFlares) {
    const center=cellCenter(flare.cell);ctx.strokeStyle="#fff1a877";ctx.lineWidth=1.2;
    ctx.beginPath();ctx.arc(center.x,center.y,flare.radius*t,0,Math.PI*2);ctx.stroke();
    label(flare.cell,"✦","#fff1a8");
  }
  drawWarden(ctx, run, label);
  for (const enemy of run.forces.enemies) {
    const s=run.build.enemyStatus(enemy.id,run.time);
    if (!(s.burning || s.slowed || s.marked || enemy.role==="elite")) continue;
    const {x,y}=enemy.point;
    ctx.strokeStyle=s.burning?"#ff8a48":s.slowed?"#75dafa":s.marked?"#a8ec81":"#e6b4ff";
    ctx.beginPath(); ctx.arc(x,y,enemy.radius+2,0,Math.PI*2);ctx.lineWidth=1.4;ctx.stroke();
  }
  for (const fx of run.build.attackEffects) {
    ctx.strokeStyle=color(fx.formId);ctx.lineWidth=fx.formId==="form.sniper"||fx.pierced?2.25:1;
    ctx.globalAlpha=Math.max(0,1-(run.time-fx.at)/180);
    ctx.beginPath();ctx.moveTo(fx.from.x,fx.from.y);ctx.lineTo(fx.to.x,fx.to.y);ctx.stroke();
    if(fx.area){ctx.beginPath();ctx.arc(fx.area.center.x,fx.area.center.y,fx.area.radius,0,Math.PI*2);ctx.stroke();}
    ctx.globalAlpha=1;
  }
  if (run.collapse.startedAt !== undefined) {
    ctx.fillStyle="#ff855b80";ctx.fillRect(0,run.collapse.frontier*t-3,run.field.map.columns*t,3);
  }
  if(preview && !preview.radius) for(const cell of preview.cells) if(run.isVisible(cell)) {
    ctx.lineWidth=2;ctx.strokeStyle=preview.reason?"#ff7f73":preview.repeatsEffect?"#edc679":"#a7efb9";
    ctx.strokeRect(cell.col*t+1,cell.row*t+1,t-2,t-2);
  }
}

function drawWarden(ctx: CanvasRenderingContext2D, run: FullRun,
  label: (cell: GridPosition, text: string, ink: string, size?: number) => void): void {
  const tell = run.events.tell;
  const body = run.events.bossBody;
  if (!tell && !body) return;
  ctx.save();
  if (tell) {
    const progress = Math.min(1, Math.max(0, (run.time - tell.startsAt) / (tell.resolvesAt - tell.startsAt)));
    const sweep = tell.kind === "sweep";
    const ink = sweep ? "#ffa36e" : "#c6a2ff";
    const angle = tell.to ? Math.atan2(tell.to.y - tell.from.y, tell.to.x - tell.from.x) : 0;
    const dx = Math.cos(angle) * 5;
    const dy = Math.sin(angle) * 5;
    ctx.fillStyle = ink;
    ctx.strokeStyle = ink;
    for (const cell of tell.cells) {
      if (!run.isVisible(cell)) continue;
      const { x, y } = cellCenter(cell);
      ctx.globalAlpha = .22 + .26 * progress;
      ctx.fillRect(cell.col * t, cell.row * t, t, t);
      ctx.globalAlpha = .9;
      ctx.lineWidth = 1;
      ctx.strokeRect(cell.col * t + 1, cell.row * t + 1, t - 2, t - 2);
      ctx.beginPath();
      if (sweep) {
        ctx.moveTo(x - dx - dy, y - dy + dx);
        ctx.lineTo(x + dx, y + dy);
        ctx.lineTo(x - dx + dy, y - dy - dx);
      } else {
        ctx.arc(x, y, 3 + 5 * progress, 0, Math.PI * 2);
      }
      ctx.lineWidth = 1.5;
      ctx.stroke();
    }
    ctx.globalAlpha = 1;
    for (const cell of tell.gates) if (run.isVisible(cell)) label(cell, "!", "#ffb394");
  }
  if (body && run.isVisible(worldToCell(body.point.x, body.point.y))) {
    const { x, y } = body.point;
    const { stage, stageChangedAt, maxHp } = run.events.boss;
    const recovering = run.events.bossAction === "recovering";
    const accent = stage === 2 ? "#ffb194" : "#f1c1df";
    ctx.fillStyle = run.time - (body.hitAt ?? -1000) < 100 ? "#fff6e3"
      : recovering ? "#694d74" : stage === 2 ? "#b15d7f" : "#925c99";
    ctx.beginPath();
    ctx.arc(x, y, body.radius, 0, Math.PI * 2);
    ctx.fill();
    ctx.strokeStyle = accent;
    ctx.lineWidth = recovering ? 1 : 2;
    ctx.stroke();
    if (stageChangedAt !== undefined && run.time - stageChangedAt < 650) {
      const progress = (run.time - stageChangedAt) / 650;
      ctx.globalAlpha = 1 - progress;
      ctx.beginPath();
      ctx.arc(x, y, body.radius + 2 + 11 * progress, 0, Math.PI * 2);
      ctx.stroke();
      ctx.globalAlpha = 1;
    }
    ctx.fillStyle = "#362d39";
    ctx.fillRect(x - 14, y - body.radius - 6, 28, 3);
    ctx.fillStyle = accent;
    ctx.fillRect(x - 14, y - body.radius - 6, 28 * body.hp / maxHp, 3);
  }
  ctx.restore();
}
