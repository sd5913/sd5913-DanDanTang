import { cellCenter, PLAYER_HALF_SIZE, TILE_SIZE, worldToCell } from "./player.ts";
import type { Point } from "./player.ts";
import { R1 } from "./r1-config.ts";
import { FullRun } from "./full-run.ts";
import { drawFullField } from "./full-view.ts";
import type { GridPosition } from "./terrain.ts";
import { R2 } from "./r2-config.ts";
import { R2Run } from "./r2-run.ts";
import type { R1EnemyKilled, R1Run } from "./r1-run.ts";
import type { R1Placement } from "./r1-types.ts";

const clamp = (value: number, max: number) => Math.min(Math.max(0, max), Math.max(0, value));

export class R1View {
  readonly canvas: HTMLCanvasElement;
  readonly context: CanvasRenderingContext2D;
  width = 0;
  height = 0;
  cameraX = 0;
  cameraY = 0;
  scale = 1;
  private density = 1;
  private readonly deaths: R1EnemyKilled[] = [];

  constructor(canvas: HTMLCanvasElement) {
    this.canvas = canvas;
    const context = canvas.getContext("2d");
    if (!context) throw new Error("Canvas is unavailable");
    this.context = context;
    new ResizeObserver(() => this.measure()).observe(canvas);
    this.measure();
  }

  private measure(): void {
    const bounds = this.canvas.getBoundingClientRect();
    this.width = bounds.width;
    this.height = bounds.height;
    this.density = Math.min(2, window.devicePixelRatio || 1);
    this.canvas.width = Math.round(this.width * this.density);
    this.canvas.height = Math.round(this.height * this.density);
  }

  follow(run: R1Run): void {
    const { map } = run.field;
    const columns = run instanceof FullRun && run.ai02 ? 9 : 21;
    this.scale = Math.max(this.width / (columns * TILE_SIZE), this.height / (map.rows * TILE_SIZE), 0.1);
    const { x, y } = run.player.position;
    const width = this.width / this.scale;
    const height = this.height / this.scale;
    this.cameraX = clamp(x - width / 2, map.columns * TILE_SIZE - width);
    this.cameraY = clamp(y - height * 0.62, map.rows * TILE_SIZE - height);
  }

  toWorld(clientX: number, clientY: number): Point {
    const bounds = this.canvas.getBoundingClientRect();
    return { x: this.cameraX + (clientX - bounds.left) / this.scale, y: this.cameraY + (clientY - bounds.top) / this.scale };
  }

  recordDeath(result: R1EnemyKilled): void {
    this.deaths.push(result);
  }

  render(run: R1Run, aim?: Point, selection?: R1Placement, visualTime = run.time, preview?: {cells: readonly GridPosition[]; reason?: string; radius?: number; repeatsEffect?: boolean}): void {
    const ctx = this.context;
    const { map } = run.field;
    const exploration = run instanceof R2Run;
    const pixelScale = this.density * this.scale;
    ctx.setTransform(this.density, 0, 0, this.density, 0, 0);
    ctx.fillStyle = "#121c20";
    ctx.fillRect(0, 0, this.width, this.height);
    ctx.setTransform(pixelScale, 0, 0, pixelScale, -this.cameraX * pixelScale, -this.cameraY * pixelScale);
    const firstCol = Math.max(0, Math.floor(this.cameraX / TILE_SIZE));
    const firstRow = Math.max(0, Math.floor(this.cameraY / TILE_SIZE));
    const lastCol = Math.min(map.columns - 1, Math.floor((this.cameraX + this.width / this.scale) / TILE_SIZE));
    const lastRow = Math.min(map.rows - 1, Math.floor((this.cameraY + this.height / this.scale) / TILE_SIZE));
    const visible = new Path2D();
    for (let row = firstRow; row <= lastRow; row += 1) for (let col = firstCol; col <= lastCol; col += 1) {
      const at = { col, row };
      const state = run.fog.visibility(at);
      if (state === "unknown") continue;
      const tile = map.getCell(at);
      if (!tile) { ctx.fillStyle = "#241d29"; ctx.fillRect(col*TILE_SIZE,row*TILE_SIZE,TILE_SIZE,TILE_SIZE); continue; }
      const x = col * TILE_SIZE;
      const y = row * TILE_SIZE;
      ctx.fillStyle = tile.terrain === "dirt" ? tile.terrainLevel === 4 ? "#9a4c51" : tile.terrainLevel === 3 ? "#6e597e" : tile.terrainLevel === 2 ? "#8e7147" : "#8d6248" : tile.terrain === "rock" ? "#414850"
        : tile.terrain === "water" ? "#214f61" : "#25352f";
      ctx.fillRect(x, y, TILE_SIZE, TILE_SIZE);
      ctx.strokeStyle = "#ffffff16";
      ctx.lineWidth = 0.65;
      ctx.strokeRect(x + 0.35, y + 0.35, TILE_SIZE - 0.7, TILE_SIZE - 0.7);
      if (tile.terrain === "dirt") {
        ctx.fillStyle = "#d9aa7a80";
        ctx.fillRect(x + 5, y + 6, 5, 2);
        ctx.fillRect(x + 15, y + 15, 3, 2);
        if (tile.hp < tile.maxHp) {
          if (exploration) {
            ctx.beginPath();
            ctx.moveTo(x + 16, y + 5);
            ctx.lineTo(x + 11, y + 9);
            ctx.lineTo(x + 13, y + 12);
            ctx.lineTo(x + 8, y + 16);
            ctx.moveTo(x + 13, y + 12);
            ctx.lineTo(x + 18, y + 12);
            ctx.strokeStyle = "#30282e";
            ctx.lineWidth = 1.5;
            ctx.stroke();
          }
          ctx.fillStyle = "#1f1b17";
          ctx.fillRect(x + 4, y + 18, 16, 3);
          ctx.fillStyle = "#ffcd85";
          ctx.fillRect(x + 4, y + 18, 16 * tile.hp / tile.maxHp, 3);
        }
      }
      if (state === "explored") {
        ctx.fillStyle = "#0d1519b0";
        ctx.fillRect(x, y, TILE_SIZE, TILE_SIZE);
      } else visible.rect(x, y, TILE_SIZE, TILE_SIZE);
    }

    ctx.save();
    ctx.clip(visible);
    for (const building of map.getBuildings()) {
      const { x, y } = cellCenter(building.cell);
      if (building.kind === "wall") {
        ctx.fillStyle = "#ac7652";
        ctx.fillRect(x - 11, y - 11, 22, 22);
        ctx.strokeStyle = "#e4b185";
        ctx.strokeRect(x - 10, y - 10, 20, 20);
        this.label(String(building.hp), x, y + 3);
      } else if (map.isBase(building)) {
        const half = R2.base.groundHalfSize;
        ctx.fillStyle = building.dismantlesAt === undefined ? "#597f9a" : "#ffcd85";
        ctx.fillRect(x - half, y - half, half * 2, half * 2);
        ctx.strokeStyle = "#b4ddf0";
        ctx.strokeRect(x - half + 2, y - half + 2, half * 2 - 4, half * 2 - 4);
        if (building.hp < building.maxHp) this.label(String(building.hp), x, y + 3);
      } else if (building.kind === "tower") {
        const ground = map.isGroundTower(building);
        const halfSize = ground ? R1.tower.groundHalfSize : 6;
        ctx.fillStyle = building.dismantlesAt === undefined ? "#72d1bb" : "#ffcd85";
        ctx.fillRect(x - halfSize, y - halfSize, halfSize * 2, halfSize * 2);
        for (const { origin, normal } of run.armory.towerOrigins(building.cell)) {
          if (normal) this.line({ x, y }, origin, "#a9efda", 2);
          else this.disk(origin, 3, "#1e5b56", false);
        }
        if (ground && building.hp < building.maxHp) {
          ctx.fillStyle = "#1d2421";
          ctx.fillRect(x - halfSize, y + halfSize + 2, halfSize * 2, 2);
          ctx.fillStyle = "#ffb292";
          ctx.fillRect(x - halfSize, y + halfSize + 2, halfSize * 2 * building.hp / building.maxHp, 2);
        }
      }
    }

    if (exploration) {
      for (const { cell, bonus } of run.pickups) {
        const { x, y } = cellCenter(cell);
        ctx.fillStyle = bonus ? "#efbf6e" : "#86c9e8";
        ctx.fillRect(x - 5, y - 5, 10, 10);
        this.label("◇", x, y + 3);
      }
      const { x, y } = cellCenter(run.expedition.extraction);
      this.disk({ x, y }, 10, "#c0efc9", false);
      this.label("E", x, y + 3);
    }

    const { camp } = run.forces;
    const campCenter = cellCenter(camp.cell);
    ctx.fillStyle = camp.hp ? "#703b3b" : "#525053";
    ctx.fillRect(campCenter.x - 12, campCenter.y - 12, 24, 24);
    ctx.strokeStyle = camp.hp ? "#f69f84" : "#88898d";
    ctx.strokeRect(campCenter.x - 10.5, campCenter.y - 10.5, 21, 21);
    this.label(camp.hp ? String(camp.hp) : "×", campCenter.x, campCenter.y + 3);
    if (camp.hp && camp.lastAlarmAt !== undefined && visualTime - camp.lastAlarmAt < 1500) {
      const elapsed = visualTime - camp.lastAlarmAt;
      ctx.globalAlpha = 1 - elapsed / 1500;
      this.disk(campCenter, 16 + 17 * elapsed / 1500, "#ffbe76", false);
      ctx.globalAlpha = 1;
    }
    if (run.forces.stats.lastBreachCell && run.forces.stats.lastBreachAt !== undefined && visualTime - run.forces.stats.lastBreachAt < 1800) {
      const breach = cellCenter(run.forces.stats.lastBreachCell);
      this.disk(breach, 10, "#ffb280", false);
      this.label("!", breach.x, breach.y + 3);
    }

    if (aim) {
      const hover = worldToCell(aim.x, aim.y);
      if (!selection && run.phase === "playing") {
        const end = run.armory.pistolPreview(run.player.position, aim);
        if (end) this.line(run.player.position, end, "#ffe3a530", 0.8);
      }
      const tower = run.isVisible(hover) && map.getBuilding(hover)?.kind === "tower";
      if ((!selection && tower) || (selection === "tower" && run.placement(selection, hover) === undefined)) {
        for (const sector of run.armory.towerPreview(hover)) {
          if (sector.length < 2) continue;
          ctx.beginPath();
          ctx.moveTo(sector[0].x, sector[0].y);
          for (const p of sector.slice(1)) ctx.lineTo(p.x, p.y);
          ctx.closePath();
          ctx.fillStyle = "#68ddbd22";
          ctx.fill();
          ctx.strokeStyle = "#9df6cf64";
          ctx.stroke();
        }
      }
      if (selection) {
        ctx.strokeStyle = run.placement(selection, hover) === undefined ? "#87edd0" : "#f49380";
        ctx.lineWidth = 1.25;
        ctx.strokeRect(hover.col * TILE_SIZE + 1, hover.row * TILE_SIZE + 1, TILE_SIZE - 2, TILE_SIZE - 2);
      }
    }

    while (this.deaths.length && visualTime - this.deaths[0].at > 450) this.deaths.shift();
    for (const death of this.deaths) {
      const age = visualTime - death.at;
      ctx.globalAlpha = Math.max(0, 1 - age / 450);
      this.disk(death.point, 4 + age / 155, "#f5aa8e", false);
      ctx.globalAlpha = 1;
    }
    for (const enemy of run.forces.enemies) {
      const flash = enemy.hitAt !== undefined && visualTime - enemy.hitAt < 95;
      this.disk(enemy.point, enemy.radius, flash ? "#fff9da" : enemy.kind === "heavy" ? "#f0ad58" : "#ee7965");
      if (enemy.passive) this.disk(enemy.point, enemy.radius + 1.5, "#bfc8b1", false);
      if (enemy.aggroTargetId) this.disk(enemy.point, enemy.radius + 1.5, "#ff7958", false);
      if (enemy.kind === "heavy") {
        this.disk(enemy.point, enemy.radius, "#ffdb98", false);
        if (run instanceof FullRun) {
          const { x, y } = enemy.point;
          ctx.beginPath();
          ctx.moveTo(x, y - 4); ctx.lineTo(x + 4, y); ctx.lineTo(x, y + 4); ctx.lineTo(x - 4, y);
          ctx.closePath();
          ctx.strokeStyle = "#4a2925"; ctx.lineWidth = 1.3; ctx.stroke();
        }
      }
      if (enemy.swing) this.disk(enemy.point, enemy.radius + 3, "#ffc67d", false);
      if (enemy.lastAttackAt !== undefined && enemy.attackPoint && visualTime - enemy.lastAttackAt < 140) {
        this.line(enemy.point, enemy.attackPoint, "#ff9660", 1.5);
      }
    }

    for (const shot of run.armory.shots) {
      if (run instanceof FullRun && shot.source === "tower") continue;
      const age = visualTime - shot.at;
      if (age > 145) continue;
      ctx.globalAlpha = Math.max(0, 1 - age / 145);
      const color = shot.source === "tower" ? "#a4f5e0" : shot.source === "smg" ? "#a5ddef" : "#ffe3a5";
      this.line(shot.from, shot.to, color, 1.7);
      if (shot.hit !== "miss") this.disk(shot.to, shot.hit === "soil" ? 3 : 2, color);
      if (exploration && shot.hit === "soil") this.disk(shot.to, 3 + age / 32, "#fff1c1", false);
      ctx.globalAlpha = 1;
    }
    if (run instanceof FullRun) drawFullField(ctx,run,preview);
    ctx.restore();
    if (preview?.radius && preview.cells[0]) {
      // Project only the cursor geometry over fog. World objects stay inside the visibility clip.
      const point = cellCenter(preview.cells[0]);
      ctx.strokeStyle = preview.reason ? "#e39d87" : "#ffe69c";
      ctx.lineWidth = 1.1;
      ctx.setLineDash([3,3]); ctx.beginPath();
      ctx.arc(point.x,point.y,preview.radius,0,Math.PI*2); ctx.stroke(); ctx.setLineDash([]);
      ctx.strokeRect(point.x-3,point.y-3,6,6);
    }

    const player = run.player.position;
    ctx.fillStyle = run.hurtAt !== undefined && visualTime - run.hurtAt < 140 ? "#ffb6a0" : "#a6f1d8";
    ctx.fillRect(player.x - PLAYER_HALF_SIZE, player.y - PLAYER_HALF_SIZE, 2 * PLAYER_HALF_SIZE, 2 * PLAYER_HALF_SIZE);
    if (aim && !selection && run.phase === "playing") {
      const dx = aim.x - player.x;
      const dy = aim.y - player.y;
      const length = Math.hypot(dx, dy);
      if (length > 0) this.line(player, { x: player.x + dx * 12 / length, y: player.y + dy * 12 / length }, "#f7e7b7", 2);
      this.disk(aim, 3, "#f7e7b7", false);
    }
  }

  private label(text: string, x: number, y: number): void {
    const ctx = this.context;
    ctx.fillStyle = "#fff1db";
    ctx.textAlign = "center";
    ctx.font = "bold 9px system-ui";
    ctx.fillText(text, x, y);
  }

  private disk(point: Point, radius: number, color: string, fill = true): void {
    const ctx = this.context;
    ctx.beginPath();
    ctx.arc(point.x, point.y, radius, 0, 2 * Math.PI);
    if (fill) {
      ctx.fillStyle = color;
      ctx.fill();
    } else {
      ctx.strokeStyle = color;
      ctx.lineWidth = 1;
      ctx.stroke();
    }
  }

  private line(from: Point, to: Point, color: string, width: number): void {
    const ctx = this.context;
    ctx.beginPath();
    ctx.moveTo(from.x, from.y);
    ctx.lineTo(to.x, to.y);
    ctx.strokeStyle = color;
    ctx.lineWidth = width;
    ctx.stroke();
  }
}
