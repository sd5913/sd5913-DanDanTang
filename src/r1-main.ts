import { worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import { R1 } from "./r1-config.ts";
import { R1Run } from "./r1-run.ts";
import { R2Run } from "./r2-run.ts";
import { R2 } from "./r2-config.ts";
import { R2Ui } from "./r2-ui.ts";
import type { R1Placement, R1Shot } from "./r1-types.ts";
import { R1View } from "./r1-view.ts";
import { newWorldSeed, selectWorldSeed } from "./world-seed.ts";
import { FULL_PLAYTEST_VERSION, FullRun } from "./full-run.ts";
import { FullFieldUi } from "./full-field-ui.ts";
import { FullAudio } from "./full-audio.ts";
import { fullMetrics } from "./full-metrics.ts";
import "./r1.css";
import "./full.css";

function element<T extends HTMLElement = HTMLElement>(id: string): T {
  const node = document.getElementById(id);
  if (!node) throw new Error("Missing game element " + id);
  return node as T;
}

const entries = Object.entries;
const write = (node: HTMLElement, value: string) => {
  if (node.textContent !== value) node.textContent = value;
};

const placementLabels: Record<R1Placement, string> = { tower: "防御塔", wall: "围墙", base: "基地", salvage: "拆卸塔" };
const strataNames = ["一阶土", "二阶土", "三阶土", "四阶土"];
const placementErrors: Record<string, string> = {
  "not-visible": "目标需要在当前视野内",
  "too-far": "这里超出近身操作距离",
  "out-of-bounds": "这里超出地图边界",
  "no-tower": "请选择已经建好的防御塔",
  "dismantling": "这座塔正在拆卸",
  "occupied": "目标已被占用",
  "invalid-terrain": "这里的地形无法放置该建筑",
  "insufficient-gold": "金币不足",
  "redeploying": "该位置仍在重新部署冷却中",
};

const url = new URL(location.href);
const exploration = import.meta.env.MODE !== "r1-regression";
const fullMode = exploration && import.meta.env.MODE !== "r2-regression";
const ai01Regression = import.meta.env.MODE === "ai01-regression";
const playtestVersion = ai01Regression ? "1.1" : FULL_PLAYTEST_VERSION;
const seed = selectWorldSeed(url.searchParams.get("seed"));
url.searchParams.set("seed", String(seed));
history.replaceState(history.state, "", url);
document.title = fullMode ? "掘进式生存塔防 · 完整原型 v" + playtestVersion : exploration ? "掘进式生存塔防 · R2 探索与撤离" : "掘进式生存塔防 · R1 基础攻防试玩";
document.documentElement.classList.add("r1-page");
document.body.innerHTML = `
  <main class="r1-workbench">
    <header class="r1-header">
      <div><h1>掘进式生存塔防</h1><p>${fullMode ? "完整试玩 v" + playtestVersion : exploration ? "R2 探索与撤离" : "R1 基础攻防试玩"} · 种子 <span id="r1-seed"></span></p></div>
      <div class="r1-actions">
        <button type="button" id="retry-round">重试当前种子</button>
        <button type="button" id="new-round">新开一局</button>
      </div>
    </header>
    ${exploration ? '<section id="r2-loadout" class="r2-panel"></section><section id="r2-save" class="r2-panel" data-status="idle" hidden></section>' : ""}
    <div class="r1-layout" ${exploration ? "hidden" : ""}>
      <section class="r1-board" aria-label="战场">
        <canvas id="r1-canvas" aria-label="游戏地图"></canvas>
      </section>
      <aside class="r1-sidebar">
        <div class="r1-state" id="r1-state" data-phase="playing" aria-live="polite">${exploration ? "向北探索，抵达撤离点" : "摧毁敌营并清除出征敌人"}</div>
        <dl class="r1-values">
          <div><dt>生命</dt><dd id="r1-health"></dd></div>
          <div><dt>金币</dt><dd id="r1-gold"></dd></div>
          <div><dt id="r1-weapon">手枪</dt><dd id="r1-ammo"></dd></div>
        </dl>
        <section class="r1-section">
          <h2>敌营</h2><p id="r1-camp"></p><p id="r1-camp-hint" aria-live="polite"></p>
        </section>
        <section class="r1-section">
          <h2>建设</h2>
          <div class="r1-actions">
            ${exploration ? `<button type="button" id="r1-buy-base" aria-pressed="false">基地 ${R2.base.cost} 金币</button>` : ""}
            <button type="button" id="r1-buy-tower" aria-pressed="false">防御塔 ${R1.tower.cost} 金币</button>
            <button type="button" id="r1-buy-wall" aria-pressed="false">围墙 ${R1.wall.cost} 金币</button>
            <button type="button" id="r1-salvage" aria-pressed="false">${exploration ? "拆卸" : "拆卸塔"}</button>
          </div>
          <p id="r1-mode">射击模式</p>
          <p id="r1-feedback" aria-live="polite"></p>
        </section>
        ${exploration ? '<section id="r2-controls" class="r1-section" aria-label="探索与研究"></section>' : ""}
        <section class="r1-section">
          <h2>操作</h2>
          <p>WASD 移动 · 鼠标瞄准 · 按住左键射击 · ${fullMode && !ai01Regression ? "F 冲锋枪换弹" : "F 换弹"}${exploration ? " · 1/2 切枪 · E 交互" : ""}</p>
          <p>可见土台或空地建塔 · 身边空地筑墙 · Esc 取消</p>
        </section>
        <p id="r1-hover" class="r1-inspect"></p>
        <i id="r1-status" hidden></i>
      </aside>
    </div>
  </main>`;

const canvas = element<HTMLCanvasElement>("r1-canvas");
const view = new R1View(canvas);
let run: R1Run | undefined = exploration ? undefined : new R1Run(seed, (result) => view.recordDeath(result));
const showMetrics = url.searchParams.get("r1metrics") === "1";
const showTactics = showMetrics && url.searchParams.get("tacticsmetrics") === "1";
const keys = new Set<string>();
const controls: Partial<Record<R1Placement, HTMLButtonElement>> = {
  tower: element<HTMLButtonElement>("r1-buy-tower"), wall: element<HTMLButtonElement>("r1-buy-wall"),
  salvage: element<HTMLButtonElement>("r1-salvage"),
  ...(exploration ? { base: element<HTMLButtonElement>("r1-buy-base") } : {}),
};
const status = element("r1-status");
const health = element("r1-health");
const gold = element("r1-gold");
const ammo = element("r1-ammo");
const weaponLabel = element("r1-weapon");
const campStatus = element("r1-camp");
const campHint = element("r1-camp-hint");
const state = element("r1-state");
const mode = element("r1-mode");
const feedback = element("r1-feedback");
const inspect = element("r1-hover");
write(element("r1-seed"), String(run?.field.world.effectiveSeed ?? seed));

let pointer: Point | undefined;
let firing = false;
let selection: R1Placement | undefined;
let message = "";
let lastFrame: number | undefined;
let elapsed = 0;
let previousPhase = run?.phase;
let terminalVisualMs = 0;
let latestTowerShot: R1Shot | undefined;
const stopAction = () => { firing = false; selection = undefined; };
const r2Ui = exploration ? new R2Ui((id, ids, carry, history, threat) => {
  const onKill = (event: Parameters<R1View["recordDeath"]>[0]) => view.recordDeath(event);
  const round = fullMode ? new FullRun(seed,id,history,carry,threat,onKill,{ ai02: !ai01Regression }) : new R2Run(seed,id,ids,carry,onKill);
  run = round;
  if (showTactics && round instanceof FullRun) {
    round.forces.setTacticsDiagnostics(true);
    round.events.enableBossDiagnostics();
  }
  previousPhase = round.phase;
  write(element("r1-seed"), String(round.field.world.effectiveSeed));
  const layout = document.querySelector<HTMLElement>(".r1-layout")!;
  layout.hidden = false;
  requestAnimationFrame(frame);
  return round;
}, stopAction, fullMode) : undefined;
const fieldUi = fullMode ? new FullFieldUi(stopAction) : undefined;
const audio = fullMode ? new FullAudio(element("r1-hover").parentElement!) : undefined;
if (fullMode) element("full-return").addEventListener("click",retry);

function selectedAim(): Point | undefined {
  return pointer && view.toWorld(pointer.x, pointer.y);
}

canvas.addEventListener("pointermove", (event) => { pointer = { x: event.clientX, y: event.clientY }; });
canvas.addEventListener("pointerleave", () => { pointer = undefined; firing = false; });
canvas.addEventListener("pointerdown", (event) => {
  if (event.button !== 0 || run?.phase !== "playing") return;
  event.preventDefault();
  pointer = { x: event.clientX, y: event.clientY };
  if (selection) {
    const kind = selection;
    const aim = selectedAim()!;
    const cell = worldToCell(aim.x, aim.y);
    const target = run.field.map.getBuilding(cell);
    const refund = target && run.field.map.isBase(target) ? R2.base.refund : R1.salvage.refund;
    const error = run.confirm(kind, cell);
    if (error === undefined) selection = undefined;
    message = error ? (placementErrors[error] ?? "当前无法执行") : kind === "salvage" ? "拆卸完成后返还 " + refund + " 金币" : "已建造" + placementLabels[kind];
    firing = false;
    return;
  }
  const aim = selectedAim()!;
  if (run instanceof FullRun && fieldUi?.press(run,worldToCell(aim.x,aim.y))) {
    if (run.build.dragging) canvas.setPointerCapture(event.pointerId);
    return;
  }
  firing = true;
  run.shoot(selectedAim()!);
});
window.addEventListener("pointerup", e => {
  firing = false;
  if (!(run instanceof FullRun) || !run.build.dragging) return;
  const hit = document.elementFromPoint(e.clientX,e.clientY);
  const p = view.toWorld(e.clientX,e.clientY);
  fieldUi?.release(run,hit === canvas ? worldToCell(p.x,p.y) : undefined,!!hit?.closest("#full-stash"));
});
const cancelInput = () => { keys.clear(); firing = false; fieldUi?.reset(); };
window.addEventListener("pointercancel", cancelInput);
window.addEventListener("blur", cancelInput);
document.addEventListener("visibilitychange", cancelInput);

for (const [id, button] of entries(controls)) {
  const kind = id as R1Placement;
  button.addEventListener("click", () => {
    if (run?.phase !== "playing") return;
    fieldUi?.reset();
    selection = selection === kind ? undefined : kind;
    firing = false;
    message = "";
  });
}
window.addEventListener("keydown", (event) => {
  if (fullMode && (!run || event.target instanceof HTMLSelectElement || event.target instanceof HTMLInputElement)) return;
  if (["KeyW", "KeyA", "KeyS", "KeyD"].includes(event.code)) keys.add(event.code);
  if (event.repeat) return;
  if (event.code === "KeyR") retry();
  if (event.code === "KeyF") run?.reload();
  if (run instanceof R2Run) {
    if (event.code === "Digit1" || event.code === "Digit2") {
      firing = false;
      run.switchWeapon(event.code === "Digit1" ? 1 : 2);
    }
    if (event.code === "KeyE") r2Ui?.interact();
  }
  if (event.code === "Escape") { fieldUi?.reset(); selection = undefined; firing = false; message = ""; }
});
window.addEventListener("keyup", (event) => keys.delete(event.code));
function retry(): void {
  if (!r2Ui || r2Ui.allowRestart()) location.reload();
}
element("retry-round").addEventListener("click", retry);
element("new-round").addEventListener("click", () => {
  if (r2Ui && !r2Ui.allowRestart()) return;
  url.searchParams.set("seed", String(newWorldSeed(run?.field.world ?? { requestedSeed: seed, effectiveSeed: seed })));
  location.assign(url);
});

function updateHud(run: R1Run, aim: Point | undefined): void {
  const { armory, field, forces } = run;
  const r2Run = run instanceof R2Run ? run : undefined;
  const { camp } = forces;
  const hordePlaytest = run instanceof FullRun && run.ai02;
  write(health, r2Run ? run.health + "/" + r2Run.progression.effects.maxHp : String(run.health));
  write(gold, String(armory.gold));
  write(weaponLabel, armory.weapons.slot === 2 ? "冲锋枪" : "手枪");
  const magazine = armory.weapons.weapon.magazine;
  const reserve = armory.weapons.reserve;
  write(ammo, armory.weapons.requiresReload
    ? (armory.reloadUntil ? "换弹中" : armory.ammo + "/" + magazine) + (r2Run ? " · " + (reserve ?? "∞") : "")
    : "∞ · 无需换弹");
  const visibleCamp = run.isVisible(camp.cell);
  if (hordePlaytest) {
    const production = camp.productionBlocked === "source-cap" || camp.productionBlocked === "active-cap" ? "容量已满"
      : camp.productionBlocked ? "生产受阻" : "正在生产";
    write(campStatus, camp.hp <= 0 ? "已摧毁" : visibleCamp
      ? "驻军 " + camp.rally + "/50 · " + production + " · 已出征 " + camp.departed
      : "敌营在视野外");
  } else write(campStatus, camp.phase === "sleeping" ? "沉睡 " + Math.ceil(Math.max(0, camp.wakeAt - run.time) / 1000) + " 秒"
    : camp.phase === "destroyed" ? "已摧毁 · 剩余 " + forces.enemies.length + " 名敌人"
    : (camp.phase === "departing" ? "出征中" : "集结中") + " · 驻军 " + camp.rally + "/" + R1.camp.rallySize + " · 已出征 " + camp.departed);
  const nearest = camp.phase === "destroyed" && forces.enemies.length
    ? forces.enemies.filter((enemy) => run.isVisible(worldToCell(enemy.point.x, enemy.point.y))).sort((a, b) => Math.hypot(a.point.x - run.player.position.x, a.point.y - run.player.position.y)
      - Math.hypot(b.point.x - run.player.position.x, b.point.y - run.player.position.y))[0] : undefined;
  const breach = forces.stats.lastBreachCell;
  const freshBreach = breach && forces.stats.lastBreachAt !== undefined && run.time - forces.stats.lastBreachAt < 2500 && run.isVisible(breach);
  const freshAlarm = camp.lastAlarmAt !== undefined && run.time - camp.lastAlarmAt < 2800 && visibleCamp;
  const freshDeparture = camp.lastDepartureAt !== undefined && run.time - camp.lastDepartureAt < 1600 && visibleCamp;
  const recentlyDetected = hordePlaytest && forces.enemies.some(enemy => enemy.aggroAt !== undefined
    && run.time - enemy.aggroAt < 1600 && run.isVisible(worldToCell(enemy.point.x, enemy.point.y)));
  const freshRaid = camp.lastRaidAt !== undefined && run.time - camp.lastRaidAt < 2200 && visibleCamp;
  if (freshBreach) write(campHint, "防线出现缺口");
  else if (freshRaid) write(campHint, "50 名敌军集结 · 正在离营");
  else if (recentlyDetected) write(campHint, "被发现 · 敌人会持续追击");
  else if (freshAlarm) write(campHint, "敌营遇袭 · 守军出动");
  else if (freshDeparture && !hordePlaytest) write(campHint, "敌方小队已出征");
  else if (nearest) {
    const dx = nearest.point.x - run.player.position.x;
    const dy = nearest.point.y - run.player.position.y;
    write(campHint, "沿既有道路搜索" + (Math.abs(dx) >= Math.abs(dy) ? dx < 0 ? "西侧" : "东侧" : dy < 0 ? "北侧" : "南侧"));
  } else write(campHint, !hordePlaytest && camp.phase === "destroyed" && forces.enemies.length ? "沿出征通道返回敌营附近搜索"
    : camp.hp && camp.phase !== "sleeping" && (!hordePlaytest || visibleCamp)
      ? "耐久 " + camp.hp + "/" + (run instanceof FullRun ? run.fullWorld.pressure.campHp : R1.camp.hp) : "");
  write(mode, selection ? "选择" + placementLabels[selection] + "位置" : fieldUi?.actionLabel ?? "射击模式");
  write(feedback, message);
  if (run.phase !== previousPhase) {
    previousPhase = run.phase;
    state.dataset.phase = run.phase;
    write(state, run.phase === "won" ? r2Run ? "撤离完成" : "本轮攻防演练完成"
      : run instanceof FullRun ? (run.lossCause === "collapse" ? "战败 · 地面已崩塌" : "战败 · 生命耗尽") : r2Run ? "战败 · 未归档蓝图已丢弃" : "战败 · 生命耗尽");
  } else if (run.phase === "playing" && run.campDestruction) {
    write(state, r2Run ? "敌军生产已停止 · 仍需撤离" : "敌营已毁 · 清除剩余敌人");
  }
  for (const [id, button] of entries(controls)) {
    const pressed = String(selection === id);
    if (button.getAttribute("aria-pressed") !== pressed) button.setAttribute("aria-pressed", pressed);
    button.disabled = run.phase !== "playing";
  }

  const hover = aim && worldToCell(aim.x, aim.y);
  const visible = Boolean(hover && run.isVisible(hover));
  const tile = visible && hover ? field.map.getCell(hover) : undefined;
  const building = visible && hover ? field.map.getBuilding(hover) : undefined;
  const terrainLabel = tile?.terrain === "dirt" ? (r2Run ? strataNames[tile.terrainLevel - 1] ?? "土" : "土")
    + " " + tile.hp + "/" + tile.maxHp + " HP"
    : tile?.terrain === "rock" ? "岩石" : tile?.terrain === "water" ? "水面" : "空地";
  const support = building?.kind === "tower" && hover ? field.map.towerSupportAt(hover) : undefined;
  const placement = hover && selection ? run.placement(selection, hover) : undefined;
  const targetSoil = r2Run && !selection && tile?.terrain === "dirt" && !building ? tile : undefined;
  const firstSoil = targetSoil && aim && run.phase === "playing"
    ? armory.aimedSoil(run.player.position, aim, run.combatBodies()) : undefined;
  const aimedDamage = firstSoil && hover?.col === firstSoil.col && hover.row === firstSoil.row ? (run instanceof FullRun ? armory.soilDamageAt(firstSoil) : armory.soilDamage) : undefined;
  const provocation = hordePlaytest && !selection && aim && camp.hp > 0
    ? armory.provocationAt(run.player.position, aim, run.combatBodies(), camp.cell) : undefined;
  if (provocation && run.isVisible(provocation)) {
    write(inspect, "攻击会触发自卫");
  } else if (targetSoil) {
    write(inspect, aimedDamage === undefined ? "" : terrainLabel + " · 每发对土伤害 " + aimedDamage
      + " · 预计 " + Math.ceil(targetSoil.hp / aimedDamage) + " 次有效命中");
  } else {
    write(inspect, hover && tile ? "(" + hover.col + ", " + hover.row + ") · "
      + (building?.kind === "wall" ? "围墙 " + building.hp + " HP"
        : support === "ground" && building ? "空地塔 " + building.hp + "/" + building.maxHp + " HP"
        : building && field.map.isBase(building) ? "基地 " + building.hp + "/" + building.maxHp + " HP"
        : support === "soil" ? "土台塔 · " + (armory.towerOrigins(hover).length ? terrainLabel : "当前无合法炮口")
        : terrainLabel)
      + (placement ? " · " + (placementErrors[placement] ?? "当前无法执行") : "") : "");
  }
  const { x, y } = run.player.position;
  const { col, row } = run.player.cell;
  if (showMetrics) {
    for (const shot of armory.shots) if (shot.source === "tower") latestTowerShot = shot;
  }
  const hud = {
    viewWidth: view.width, viewHeight: view.height, cameraX: view.cameraX, cameraY: view.cameraY, scale: view.scale,
    playerX: x, playerY: y, playerCol: col, playerRow: row, hoverCol: hover?.col, hoverRow: hover?.row,
    hoverVisible: visible, hoverTerrain: tile?.terrain, hoverHp: tile?.hp, hoverBuilding: building?.kind,
    hoverWallHp: building?.kind === "wall" ? building.hp : undefined, seed: field.world.effectiveSeed,
    fingerprint: field.fingerprint, version: run instanceof FullRun ? playtestVersion : r2Run ? "R2" : R1.version,
    ...(showMetrics ? {
      contentVersion: run instanceof FullRun ? (run.ai02 ? "full.3" : "full.2") : r2Run ? R2.contentVersion : R1.contentVersion, hoverTowerSupport: support,
      hoverTerrainLevel: tile?.terrainLevel, hoverMaxHp: tile?.maxHp, hoverSoilDamage: aimedDamage,
      hoverTowerHp: building?.kind === "tower" ? building.hp : undefined,
      hoverTowerDismantlesAt: building?.kind === "tower" ? building.dismantlesAt : undefined,
      latestTowerShot: latestTowerShot ? JSON.stringify(latestTowerShot) : undefined,
      ...forces.stats, ...armory.ledger,
      elapsedMs: run.time, endedAt: run.endedAt, shotsFired: armory.shotsFired,
      firstIncomeAt: armory.firstMiningAt, firstTowerAt: armory.firstTowerAt, firstWallAt: armory.firstWallAt,
      towerHits: armory.towerHits, towerFirstHitAt: armory.firstTowerHitAt,
      firstEnemyHitAt: armory.firstEnemyHitAt, firstCampHitAt: armory.firstCampHitAt,
      departed: camp.departed, firstSpawnAt: camp.firstSpawnAt, firstDepartureAt: camp.firstDepartureAt,
      campRally: camp.rally, lastRaidAt: camp.lastRaidAt, campProductionBlocked: camp.productionBlocked,
      campHp: camp.hp, enemyCount: forces.enemies.length, wallHp: field.map.getBuilding({ col: 23, row: 92 })?.hp ?? 0,
      visibleEnemies: JSON.stringify(forces.enemies.filter((enemy) => run.isVisible(worldToCell(enemy.point.x, enemy.point.y)))
        .map((enemy) => ({ id: enemy.id, x: enemy.point.x, y: enemy.point.y, hp: enemy.hp,
          maxHp: enemy.maxHp, source: enemy.source, sourceId: enemy.sourceId,
          passive: enemy.passive, aggroTargetId: enemy.aggroTargetId, aggroAt: enemy.aggroAt,
          stance: enemy.stance, towerId: enemy.tower?.id }))),
      ...(r2Run ? {
        runId: r2Run.runId,
        blueprints: JSON.stringify(r2Run.weapons.discoveredBlueprints),
        knownBlueprints: JSON.stringify(r2Run.weapons.ownedBlueprints),
        smgFires: armory.smgFires, slot: armory.weapons.slot, reserve: reserve ?? "infinite",
        magazineAmmo: armory.weapons.requiresReload ? armory.ammo : undefined,
        soilHitsByTier: JSON.stringify(armory.soilHitsByTier),
        soilBreaksByTier: JSON.stringify(armory.soilBreaksByTier),
        firstSoilBreakAt: JSON.stringify(armory.firstSoilBreakAt),
        firstBaseAt: armory.firstBaseAt, firstSmgAt: armory.firstSmgAt,
        ...r2Run.milestones, workingBases: r2Run.workingBases,
      } : {}),
    } : {}),
  };
  if (r2Run) r2Ui?.render(r2Run);
  if (run instanceof FullRun) {
    fieldUi?.render(run,hover);
    audio?.update(run);
    if (showMetrics && (lastMetricsAt < 0 || run.time-lastMetricsAt >= 100 || run.phase !== "playing")) {
      lastMetricsAt = run.time;
      const snapshot = JSON.stringify(fullMetrics(run, showTactics));
      if (status.dataset.full !== snapshot) status.dataset.full = snapshot;
      if (showTactics) status.dataset.tactics = JSON.stringify({ enemies: forces.tacticsSnapshot(), boss: run.events.bossDiagnostics });
    }
  }
  for (const [key, value] of entries(hud)) {
    const next = value === undefined ? "" : String(value);
    if (status.dataset[key] !== next) status.dataset[key] = next;
  }
}

let lastMetricsAt = -1;
function frame(stamp: number): void {
  if (!run) return;
  const delta = Math.min(100, lastFrame === undefined ? 0 : stamp - lastFrame);
  elapsed += delta;
  lastFrame = stamp;
  view.follow(run);
  while (elapsed >= R1.stepMs) {
    run.step(Number(keys.has("KeyD")) - Number(keys.has("KeyA")),
      Number(keys.has("KeyS")) - Number(keys.has("KeyW")), firing && !selection ? selectedAim() : undefined);
    elapsed -= R1.stepMs;
  }
  view.follow(run);
  const aim = selectedAim();
  if (run.phase !== "playing") {
    selection = undefined;
    terminalVisualMs = Math.min(500, terminalVisualMs + delta);
  }
  const ghost = run instanceof FullRun && aim ? fieldUi?.preview(run,worldToCell(aim.x,aim.y)) : undefined;
  view.render(run, aim, selection, run.time + terminalVisualMs,ghost);
  updateHud(run, aim);
  requestAnimationFrame(frame);
}
if (run) requestAnimationFrame(frame);
