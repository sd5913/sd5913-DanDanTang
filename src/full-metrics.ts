import type { FullRun } from "./full-run.ts";
import { worldToCell } from "./player.ts";

export function fullMetrics(run: FullRun, tactics = false) {
  const visible = (p: {cell:{col:number;row:number}}) => run.isVisible(p.cell);
  const boss = run.events.boss;
  const showBoss = run.isVisible(worldToCell(boss.point.x,boss.point.y));
  return {
    threat:run.threatId,generator:run.field.world.generatorVersion,levels:run.buildResearch.levels,
    prices:{tower:run.buildResearch.price("tower"),player:run.buildResearch.price("player"),economy:run.buildResearch.price("economy")},
    offer:run.buildResearch.offer,cards:run.build.cards.filter(c=>c.state!=="ground" || (c.cell && run.isVisible(c.cell))),
    groups:run.build.groups,metrics:run.build.metrics,buildings:Array.from(run.field.map.getBuildings()).map(b=>({
      id:b.id,kind:b.kind,cell:b.cell,hp:b.hp,formId:b.kind==="tower"?run.build.towerState(b.id)?.formId:undefined})),
    rewards:run.discoveriesAt,discovered:run.discovered,nearby:run.nearbyEvent,
    boss:showBoss?{phase:boss.phase,point:boss.point,hp:boss.hp,maxHp:boss.maxHp,stage:boss.stage}:{phase:boss.phase},
    bossTell:showBoss ? run.events.tell : undefined,bossStats:run.events.bossStats,collapse:{startedAt:run.collapse.startedAt,frontier:run.collapse.frontier},
    ...(tactics && run.ai02 ? { raid: run.forces.raidSnapshot() } : {}),
    activeFlares:run.build.activeFlares,
    sites:run.events.sites.filter(visible).map(({id,kind,cell})=>({id,kind,cell})),
    pickups:run.events.pickups.filter(visible),sources:run.forces.sources,lossCause:run.lossCause,
  };
}
