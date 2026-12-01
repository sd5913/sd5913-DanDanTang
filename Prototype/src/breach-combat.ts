export const BREACH_CHARGE_MS = 900;
export const BREACH_WALL_DAMAGE_MULTIPLIER = 2;

export type BreachMode = "legacy" | "threat" | "charge";

export function maximumBreachDamage(baseDamage: number): number {
  return Math.ceil(baseDamage * BREACH_WALL_DAMAGE_MULTIPLIER);
}

export function currentBreachDamage(maxDamage: number, hp: number, maxHp: number): number {
  return Math.max(1, Math.ceil(maxDamage * hp / maxHp));
}
