import assert from "node:assert/strict";
import test from "node:test";
import replay from "./fixtures/full-integration-v1.json" with { type: "json" };
import { FullRun } from "../src/full-run.ts";
import { FULL_BOSS } from "../src/full-events.ts";
import { cellCenter } from "../src/player.ts";

const empty = {blueprintIds:[],elementFragments:[],cardPoolEligibilityIds:[],unlockedContentIds:[]};
const round = (options) => new FullRun(replay.seed,"run.integration",empty,false,"threat.base",undefined,options);

test("opening fog keeps the camp hidden until the player reaches the new vision boundary", () => {
  const run = round();
  const legacy = round({ ai02: false });
  const camp = run.forces.camp.cell;
  const spawn = run.player.cell;
  const offset = (columns, rows = 0) => ({ col: spawn.col + columns, row: spawn.row + rows });
  const vision = "research.player.vision";
  for (const [level, radius] of [3.5, 4.5, 5.5, 6.5].entries()) {
    assert.equal(run.buildResearch.value(vision, level), radius);
    assert.equal(legacy.buildResearch.value(vision, level), 8 + level);
  }
  assert.equal(run.fog.visibility(offset(3)), "visible");
  assert.equal(run.fog.visibility(offset(3, 1)), "visible");
  assert.equal(run.fog.visibility(offset(4)), "unknown");
  assert.equal(run.fog.visibility(offset(3, 2)), "unknown");
  assert.equal(run.fog.visibility(camp), "unknown");
  assert.ok(legacy.isVisible(camp));

  for (let step = 0; step < 80; step++) run.step(1, 0);
  assert.deepEqual(run.player.cell, offset(4));
  assert.equal(run.fog.visibility(camp), "unknown");
  for (let step = 0; step < 20; step++) run.step(1, 0);
  assert.deepEqual(run.player.cell, offset(5));
  assert.equal(run.fog.visibility(camp), "visible");
});

test("each paid vision research level immediately reveals cells one tile farther away", () => {
  const run = round();
  const spawn = run.player.cell;
  const base = { col: spawn.col - 1, row: spawn.row };
  const vision = "research.player.vision";
  assert.ok(run.field.map.placeBuilding("technology", base, 30));
  run.armory.creditSupplies(100);

  for (let distance = 4; distance <= 6; distance++) {
    const boundary = { col: spawn.col + distance, row: spawn.row };
    assert.equal(run.isVisible(boundary), false);
    assert.ok(run.buyFullResearch(base, "player", vision));
    assert.ok(run.chooseFullResearch(run.buildResearch.offer.id, vision));
    assert.equal(run.isVisible(boundary), true);
  }
});

test("the reload shortcut leaves an extraction alone while the continuous-fire pistol is equipped", () => {
  const run = round();
  run.player.reset(run.expedition.extraction);
  run.step(0, 0);
  assert.ok(run.interact());
  assert.equal(run.weapons.requiresReload, false);
  const deadline = run.extractionEndsAt;
  run.reload();
  assert.equal(run.extractionEndsAt, deadline);
  assert.equal(run.armory.reloadUntil, 0);
});

test("full damage endpoints accept the fractional hits used by area and piercing recipes", () => {
  const run = round();
  run.step(0,0);
  const guard = run.forces.enemies.find(e=>e.hp>replay.hpDelta);
  assert.ok(guard);
  const before = guard.hp;
  for (const amount of replay.fractionalHits) assert.equal(run.forces.hitEnemy(guard.id,amount,run.time),false);
  assert.equal(guard.hp, Number((before-replay.hpDelta).toFixed(3)));
  const seal = cellCenter(run.events.boss.site.cell);
  assert.ok(run.events.interact(10,seal,()=>true));
  run.events.step(10+FULL_BOSS.activationMs,seal,()=>{});
  const body = run.events.bossBody;
  assert.ok(body);
  const hp = body.hp;
  for (const amount of replay.fractionalHits) run.events.hitBoss(body.id,amount,1300);
  assert.equal(run.events.boss.hp,hp-replay.hpDelta);
  assert.ok(run.events.hitBoss(body.id,run.events.boss.hp,1400));
  assert.deepEqual(run.discovered.unlockedContentIds,replay.successfulBossRecord);
  assert.equal(run.events.hitBoss(body.id,1,1500),false);
});

test("paid options survive their base and the next purchase needs a live visible base", () => {
  const run = round();
  const cell = {col:run.player.cell.col-1,row:run.player.cell.row};
  const base = run.field.map.placeBuilding("technology",cell,30);
  assert.ok(base);
  run.armory.creditSupplies(100);
  const choice = "research.tower.attack";
  assert.ok(run.buyFullResearch(cell,"tower",choice));
  const offer = run.buildResearch.offer;
  run.field.map.removeBuilding(cell,base.id);
  assert.equal(run.buyFullResearch(cell,"economy"),false);
  assert.ok(run.chooseFullResearch(offer.id,choice));
  assert.equal(run.chooseFullResearch(offer.id,choice),false);
  assert.equal(run.buildResearch.level(choice),1);
  assert.equal(run.armory.gold,88);
});

test("a remote flare expires from real fog and input eligibility at the 10 second boundary", () => {
  const run = round();
  const map=run.field.map;
  const baseCell={col:30,row:122};
  const towerCell={col:33,row:122};
  const target={col:41,row:122};
  const base=map.placeBuilding("technology",baseCell,30);
  const tower=map.placeBuilding("tower",towerCell,12);
  assert.ok(base && tower);
  run.build.issue([{cardId:"form.lookout",count:1,sourceId:"fixture.lookout"}],base);
  assert.ok(run.build.beginDrag(run.build.cards[0].id));
  assert.equal(run.build.dropCard(towerCell),undefined);
  assert.equal(run.isVisible(target),false);
  assert.equal(run.build.launchFlare(tower.id,target),undefined);
  run.step(0,0);
  assert.equal(run.isVisible(target),true);
  for(let i=1;i<replay.flareDurationMs / replay.stepMs;i++)run.step(0,0);
  assert.equal(run.fog.visibility(target),"explored");
  assert.equal(run.isVisible(target),false);
  assert.equal(run.placement("tower",target),"not-visible");
});

test("camp death during the extraction channel preserves the original deadline", () => {
  const run=round();
  run.player.reset(run.expedition.extraction);
  run.step(0,0);
  assert.ok(run.interact());
  const due=run.extractionEndsAt;
  run.forces.hitCamp(run.forces.camp.hp,run.time);
  for(let tick=run.time;tick<due;tick+=replay.stepMs)run.step(0,0);
  assert.equal(run.phase,"won");
  assert.equal(run.endedAt,due);
  assert.deepEqual(run.discovered.unlockedContentIds,["threat.high"]);
});

test("the collapse wins a simultaneous extraction deadline before a shot or payout", () => {
  const run=round();
  run.player.reset(run.expedition.extraction);
  run.forces.hitCamp(run.forces.camp.hp,0);
  run.collapse.start(run.campDestruction);
  assert.equal(run.collapse.startsAt,replay.campWarningMs);
  run.time=Math.ceil(run.collapse.deadlineAt()/replay.stepMs)*replay.stepMs-replay.stepMs;
  run.extractionEndsAt=run.time+replay.stepMs;
  const gold=run.armory.gold;
  run.step(0,0,cellCenter(run.expedition.extraction));
  assert.equal(run.phase,"lost");
  assert.equal(run.lossCause,"collapse");
  assert.equal(run.armory.shotsFired,0);
  assert.equal(run.armory.gold,gold);
  assert.deepEqual(run.discovered.unlockedContentIds,[]);
});

test("high threat requires archived eligibility and does not leak costs or research into the next sortie",()=>{
  const locked=new FullRun(12,"run.locked",empty,false,"threat.high");
  assert.equal(locked.threatId,"threat.base");
  const saved={...empty,unlockedContentIds:["threat.high","boss.warden","title.warden"],cardPoolEligibilityIds:["form.lookout"]};
  const high=new FullRun(12,"run.high",saved,false,"threat.high");
  const low=new FullRun(12,"run.low",saved,false,"threat.base");
  assert.ok(high.forces.camp.hp>low.forces.camp.hp);
  assert.equal(high.armory.gold,0);
  assert.equal(high.build.cards.length,0);
  assert.equal(high.buildResearch.level("research.tower.range"),0);
  assert.deepEqual(high.buildResearch.forms,["form.lookout"]);
});
