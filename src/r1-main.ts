import { worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import { R1 } from "./r1-config.ts";
import { R1Run } from "./r1-run.ts";
import type { R1Placement, R1Shot } from "./r1-types.ts";
import { R1View } from "./r1-view.ts";
import { newWorldSeed, selectWorldSeed } from "./world-seed.ts";
import "./r1.css";

function element<T extends HTMLElement = HTMLElement>(id: string): T {
  const node = document.getElementById(id);
  if (!node) throw new Error("Missing game element " + id);
  return node as T;
}

const entries = Object.entries;
const write = (node: HTMLElement, value: string) => {
  if (node.textContent !== value) node.textContent = value;
};

const placementLabels: Record<R1Placement, string> = { tower: "防御塔", wall: "围墙", salvage: "拆卸塔" };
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
document.title = "掘进式生存塔防 · R1 基础攻防试玩";
document.documentElement.classList.add("r1-page");
document.body.innerHTML = `
  <main class="r1-workbench">
    <header class="r1-header">
      <div><h1>掘进式生存塔防</h1><p>R1 基础攻防试玩 · 种子 <span id="r1-seed"></span></p></div>
      <div class="r1-actions">
        <button type="button" id="retry-round">重试当前种子</button>
        <button type="button" id="new-round">新开一局</button>
      </div>
    </header>
    <div class="r1-layout">
      <section class="r1-board" aria-label="战场">
        <canvas id="r1-canvas" aria-label="游戏地图"></canvas>
      </section>
      <aside class="r1-sidebar">
        <div class="r1-state" id="r1-state" data-phase="playing" aria-live="polite">摧毁敌营并清除出征敌人</div>
        <dl class="r1-values">
          <div><dt>生命</dt><dd id="r1-health"></dd></div>
          <div><dt>金币</dt><dd id="r1-gold"></dd></div>
          <div><dt>手枪</dt><dd id="r1-ammo"></dd></div>
        </dl>
        <section class="r1-section">
          <h2>敌营</h2><p id="r1-camp"></p><p id="r1-camp-hint"></p>
        </section>
        <section class="r1-section">
          <h2>建设</h2>
          <div class="r1-actions">
            <button type="button" id="r1-buy-tower" aria-pressed="false">防御塔 ${R1.tower.cost} 金币</button>
            <button type="button" id="r1-buy-wall" aria-pressed="false">围墙 ${R1.wall.cost} 金币</button>
            <button type="button" id="r1-salvage" aria-pressed="false">拆卸塔</button>
          </div>
          <p id="r1-mode">射击模式</p>
          <p id="r1-feedback" aria-live="polite"></p>
        </section>
        <section class="r1-section">
          <h2>操作</h2>
          <p>WASD 移动 · 鼠标瞄准 · 按住左键射击 · F 换弹</p>
          <p>可见土台或空地建塔 · 身边空地筑墙 · Esc 取消</p>
        </section>
        <p id="r1-hover" class="r1-inspect"></p>
        <i id="r1-status" hidden></i>
      </aside>
    </div>
  </main>`;

const canvas = element<HTMLCanvasElement>("r1-canvas");
const view = new R1View(canvas);
const run = new R1Run(selectWorldSeed(url.searchParams.get("seed")), (result) => view.recordDeath(result));
const { field } = run;
const showMetrics = url.searchParams.get("r1metrics") === "1";
url.searchParams.set("seed", String(field.world.requestedSeed));
history.replaceState(history.state, "", url);
const keys = new Set<string>();
const controls: Record<R1Placement, HTMLButtonElement> = {
  tower: element("r1-buy-tower"), wall: element("r1-buy-wall"), salvage: element("r1-salvage"),
};
const status = element("r1-status");
const health = element("r1-health");
const gold = element("r1-gold");
const ammo = element("r1-ammo");
const campStatus = element("r1-camp");
const campHint = element("r1-camp-hint");
const state = element("r1-state");
const mode = element("r1-mode");
const feedback = element("r1-feedback");
const inspect = element("r1-hover");
write(element("r1-seed"), String(field.world.effectiveSeed));

let pointer: Point | undefined;
let firing = false;
let selection: R1Placement | undefined;
let message = "";
let lastFrame: number | undefined;
let elapsed = 0;
let previousPhase = run.phase;
let terminalVisualMs = 0;
let latestTowerShot: R1Shot | undefined;

function selectedAim(): Point | undefined {
  return pointer && view.toWorld(pointer.x, pointer.y);
}

canvas.addEventListener("pointermove", (event) => { pointer = { x: event.clientX, y: event.clientY }; });
canvas.addEventListener("pointerleave", () => { pointer = undefined; firing = false; });
canvas.addEventListener("pointerdown", (event) => {
  if (event.button !== 0 || run.phase !== "playing") return;
  event.preventDefault();
  pointer = { x: event.clientX, y: event.clientY };
  if (selection) {
    const kind = selection;
    const aim = selectedAim()!;
    const error = run.confirm(kind, worldToCell(aim.x, aim.y));
    if (error === undefined || error === "occupied" || error === "not-visible") selection = undefined;
    message = error ? (placementErrors[error] ?? "当前无法执行") : kind === "salvage" ? "拆卸完成后返还 " + R1.salvage.refund + " 金币" : "已建造" + placementLabels[kind];
    firing = false;
    return;
  }
  firing = true;
  run.shoot(selectedAim()!);
});
window.addEventListener("pointerup", () => { firing = false; });
window.addEventListener("pointercancel", () => { firing = false; });
window.addEventListener("blur", () => { keys.clear(); firing = false; });
document.addEventListener("visibilitychange", () => { keys.clear(); firing = false; });

for (const [id, button] of entries(controls)) {
  const kind = id as R1Placement;
  button.addEventListener("click", () => {
    if (run.phase !== "playing") return;
    selection = selection === kind ? undefined : kind;
    firing = false;
    message = "";
  });
}
window.addEventListener("keydown", (event) => {
  if (["KeyW", "KeyA", "KeyS", "KeyD"].includes(event.code)) keys.add(event.code);
  if (event.repeat) return;
  if (event.code === "KeyR") location.reload();
  if (event.code === "KeyF") run.reload();
  if (event.code === "Escape") { selection = undefined; firing = false; message = ""; }
});
window.addEventListener("keyup", (event) => keys.delete(event.code));
element("retry-round").addEventListener("click", () => location.reload());
element("new-round").addEventListener("click", () => {
  url.searchParams.set("seed", String(newWorldSeed(field.world)));
  location.assign(url);
});

function updateHud(aim: Point | undefined): void {
  const { armory, forces } = run;
  const { camp } = forces;
  write(health, String(run.health));
  write(gold, String(armory.gold));
  write(ammo, armory.reloadUntil ? "换弹中" : armory.ammo + "/" + R1.pistol.magazine);
  write(campStatus, camp.phase === "sleeping" ? "沉睡 " + Math.ceil(Math.max(0, camp.wakeAt - run.time) / 1000) + " 秒"
    : camp.phase === "destroyed" ? "已摧毁 · 剩余 " + forces.enemies.length + " 名敌人"
    : (camp.phase === "departing" ? "出征中" : "集结中") + " · 驻军 " + camp.rally + "/" + R1.camp.rallySize + " · 已出征 " + camp.departed);
  const nearest = camp.phase === "destroyed" && forces.enemies.length
    ? forces.enemies.filter((enemy) => run.isVisible(worldToCell(enemy.point.x, enemy.point.y))).sort((a, b) => Math.hypot(a.point.x - run.player.position.x, a.point.y - run.player.position.y)
      - Math.hypot(b.point.x - run.player.position.x, b.point.y - run.player.position.y))[0] : undefined;
  if (nearest) {
    const dx = nearest.point.x - run.player.position.x;
    const dy = nearest.point.y - run.player.position.y;
    write(campHint, "沿既有道路搜索" + (Math.abs(dx) >= Math.abs(dy) ? dx < 0 ? "西侧" : "东侧" : dy < 0 ? "北侧" : "南侧"));
  } else write(campHint, camp.phase === "destroyed" && forces.enemies.length ? "沿出征通道返回敌营附近搜索"
    : camp.hp && camp.phase !== "sleeping" ? "耐久 " + camp.hp + "/" + R1.camp.hp : "");
  write(mode, selection ? "选择" + placementLabels[selection] + "位置" : "射击模式");
  write(feedback, message);
  if (run.phase !== previousPhase) {
    previousPhase = run.phase;
    state.dataset.phase = run.phase;
    write(state, run.phase === "won" ? "本轮攻防演练完成" : "战败 · 生命耗尽");
  } else if (run.phase === "playing" && run.campDestruction) write(state, "敌营已毁 · 清除剩余敌人");
  for (const [id, button] of entries(controls)) {
    const pressed = String(selection === id);
    if (button.getAttribute("aria-pressed") !== pressed) button.setAttribute("aria-pressed", pressed);
    button.disabled = run.phase !== "playing";
  }

  const hover = aim && worldToCell(aim.x, aim.y);
  const visible = Boolean(hover && run.isVisible(hover));
  const tile = visible && hover ? field.map.getCell(hover) : undefined;
  const building = visible && hover ? field.map.getBuilding(hover) : undefined;
  const terrainLabel = tile?.terrain === "dirt" ? "土 " + tile.hp + "/" + tile.maxHp + " HP"
    : tile?.terrain === "rock" ? "岩石" : tile?.terrain === "water" ? "水面" : "空地";
  const support = building?.kind === "tower" && hover ? field.map.towerSupportAt(hover) : undefined;
  const placement = hover && selection ? run.placement(selection, hover) : undefined;
  write(inspect, hover && tile ? "(" + hover.col + ", " + hover.row + ") · "
    + (building?.kind === "wall" ? "围墙 " + building.hp + " HP"
      : support === "ground" && building ? "空地塔 " + building.hp + "/" + building.maxHp + " HP"
      : support === "soil" ? "土台塔 · " + (armory.towerOrigins(hover).length ? terrainLabel : "当前无合法炮口")
      : terrainLabel)
    + (placement ? " · " + (placementErrors[placement] ?? "当前无法执行") : "") : "");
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
    fingerprint: field.fingerprint, version: R1.version,
    ...(showMetrics ? {
      contentVersion: R1.contentVersion, hoverTowerSupport: support,
      hoverTowerHp: building?.kind === "tower" ? building.hp : undefined,
      hoverTowerDismantlesAt: building?.kind === "tower" ? building.dismantlesAt : undefined,
      latestTowerShot: latestTowerShot ? JSON.stringify(latestTowerShot) : undefined,
      ...forces.stats, ...armory.ledger,
      elapsedMs: run.time, endedAt: run.endedAt, shotsFired: armory.pistolFires,
      firstIncomeAt: armory.firstMiningAt, firstTowerAt: armory.firstTowerAt, firstWallAt: armory.firstWallAt,
      towerHits: armory.towerHits, towerFirstHitAt: armory.firstTowerHitAt,
      firstEnemyHitAt: armory.firstEnemyHitAt, firstCampHitAt: armory.firstCampHitAt,
      departed: camp.departed, firstSpawnAt: camp.firstSpawnAt, firstDepartureAt: camp.firstDepartureAt,
      campHp: camp.hp, enemyCount: forces.enemies.length, wallHp: field.map.getBuilding({ col: 23, row: 92 })?.hp ?? 0,
      visibleEnemies: JSON.stringify(forces.enemies.filter((enemy) => run.isVisible(worldToCell(enemy.point.x, enemy.point.y)))
        .map((enemy) => ({ id: enemy.id, x: enemy.point.x, y: enemy.point.y, hp: enemy.hp,
          stance: enemy.stance, towerId: enemy.tower?.id }))),
    } : {}),
  };
  for (const [key, value] of entries(hud)) {
    const next = value === undefined ? "" : String(value);
    if (status.dataset[key] !== next) status.dataset[key] = next;
  }
}

function frame(stamp: number): void {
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
  view.render(run, aim, selection, run.time + terminalVisualMs);
  updateHud(aim);
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
