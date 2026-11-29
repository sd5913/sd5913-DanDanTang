import { FULL_BUILD } from "./full-build-config.ts";
import type { FullModuleId, FullPattern, FullRecipeId, FullRotation } from "./full-build-config.ts";
import type { GridPosition } from "./terrain.ts";

const OFFSETS = {
  square: [{ col: 0, row: 0 }, { col: 1, row: 0 }, { col: 0, row: 1 }, { col: 1, row: 1 }],
  line: [{ col: 0, row: 0 }, { col: 1, row: 0 }, { col: 2, row: 0 }, { col: 3, row: 0 }],
} as const;

export const sameBuildCell = (a: GridPosition, b: GridPosition): boolean => a.col === b.col && a.row === b.row;
export const adjacentBuildCell = (a: GridPosition, b: GridPosition): boolean => Math.abs(a.col - b.col) + Math.abs(a.row - b.row) === 1;

export function moduleOffsets(pattern: FullPattern, rotation: FullRotation): readonly GridPosition[] {
  let positions: GridPosition[] = [...OFFSETS[pattern]];
  for (let turn = 0; turn < rotation; turn += 1) positions = positions.map(({ col, row }) => ({ col: -row, row: col }));
  const left = Math.min(...positions.map(({ col }) => col));
  const top = Math.min(...positions.map(({ row }) => row));
  return positions.map(({ col, row }) => ({ col: col - left, row: row - top }));
}

export function moduleRecipe(moduleId: FullModuleId, owner: GridPosition, cells: readonly GridPosition[]): FullRecipeId | undefined {
  if (cells.length !== FULL_BUILD.modules.size || cells.some((cell) => sameBuildCell(cell, owner))) return;
  const first = cells.find((cell) => adjacentBuildCell(cell, owner));
  if (!first) return;
  const connected = new Set<GridPosition>([first]);
  for (const cell of connected) {
    for (const neighbor of cells) {
      if (adjacentBuildCell(cell, neighbor)) connected.add(neighbor);
    }
  }
  if (connected.size !== cells.length || cells.some((cell, index) => cells.slice(index + 1).some((other) => sameBuildCell(cell, other)))) return;

  const recipes = FULL_BUILD.modules.recipes;
  if (moduleId !== "module.gold") return recipes[moduleId];
  const columns = new Set(cells.map(({ col }) => col)).size;
  const rows = new Set(cells.map(({ row }) => row)).size;
  if (columns === 2 && rows === 2) return recipes[moduleId].square;
  if (columns === 1 || rows === 1) return recipes[moduleId].line;
}
