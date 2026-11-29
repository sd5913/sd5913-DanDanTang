export const R1 = {
  schemaVersion: 1,
  contentVersion: "r1.1",
  version: "R1",
  stepMs: 10,
  pistol: { id: "weapon.pistol", damage: 3, soilDamage: 1, terrainLevel: 1, range: 192, intervalMs: 185, magazine: 10, reloadMs: 1_000 },
  player: { id: "actor.player", hp: 12, hurtGraceMs: 450 },
  economy: { soilGold: 2, killGold: 1 },
  tower: { id: "building.basic_tower", hp: 12, groundHalfSize: 7, cost: 5, damage: 2, range: 144, intervalMs: 550 },
  wall: { id: "building.basic_wall", cost: 5, hp: 60 },
  salvage: { refund: 2, reach: 1, durationMs: 350, redeployMs: 800 },
  camp: {
    id: "camp.southern",
    hp: 39, radius: 12, sleepMs: 60_000, productionMs: 850, rallySize: 6,
    reserveLimit: 12, activeLimit: 32, earlyGuardSize: 2, heavyAfterMs: 100_000, heavyEvery: 5,
  },
  enemy: {
    cellCapacity: 4, senseRange: 120, lastSeenMs: 8_000, attackRange: 2.5,
    wallAttackMs: 650, playerAttackMs: 850,
    soldier: { id: "enemy.soldier", hp: 6, radius: 2.5, speed: 48, wallDamage: 2, playerDamage: 2 },
    heavy: { id: "enemy.heavy", hp: 12, radius: 7, speed: 34, wallDamage: 4, playerDamage: 3 },
  },
} as const;
