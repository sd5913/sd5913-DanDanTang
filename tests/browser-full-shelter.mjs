import assert from "node:assert/strict";
import { chromium } from "playwright-core";
import { openBrowserTestServer } from "./browser-regression-server.mjs";

const address=process.env.ESTD_FULL_PLAYTEST_URL;
const server=address ? {url:address,close:async()=>{}} : await openBrowserTestServer({playtest:true});
const browser=await chromium.launch({channel:"msedge",headless:true});
try {
  const page=await browser.newPage({viewport:{width:1280,height:900}});
  const errors=[];
  page.on("pageerror",e=>errors.push(e.message));
  await page.goto(new URL("/?seed=12&r1metrics=1",server.url).href);
  const start=page.locator("#r2-start");
  await start.waitFor();
  await page.waitForFunction(()=>!document.getElementById("r2-start").disabled);
  const house=page.locator("#full-shelter-map");
  assert.equal(await house.isVisible(),true);
  assert.equal(await page.locator("#r1-canvas").isVisible(),false);
  const image=()=>house.evaluate(node=>node.toDataURL());
  const initial=await image();
  await page.keyboard.down("a"); await page.waitForTimeout(1460); await page.keyboard.up("a");
  assert.notEqual(await image(),initial);
  await page.keyboard.press("e");
  assert.match(await page.locator("#full-terminal").textContent(),/归档蓝图.*0\/4/);
  assert.ok(await start.isHidden());
  await page.keyboard.down("s"); await page.waitForTimeout(460); await page.keyboard.up("s");
  await page.keyboard.press("e");
  assert.match(await page.locator("#full-terminal").textContent(),/称号空位/);
  assert.equal(await page.locator("#r1-status").getAttribute("data-elapsed-ms"),null);
  const bounds=await house.boundingBox();
  await page.mouse.click(bounds.x+bounds.width*9.5/12,bounds.y+bounds.height*3.5/8);
  assert.ok(await start.isVisible());
  assert.equal(await page.locator('#full-threat option[value="threat.high"]').isDisabled(),true);
  await start.click(); await page.waitForFunction(()=>!!document.getElementById("r1-status").dataset.full);
  const state=await page.locator("#r1-status").evaluate(n=>({...n.dataset}));
  assert.equal(state.version,"1.2.4");assert.equal(state.playerCol,"31");assert.equal(state.playerRow,"122");
  assert.equal(await page.locator("#r1-gold").textContent(),"0");
  assert.ok(Number(state.elapsedMs)<3000);
  await page.locator(".r1-sidebar details").filter({hasText:"声音"}).locator("summary").click();
  await page.locator("#full-mute").check();
  assert.ok(await page.locator("#full-mute").isChecked());
  await page.locator("#retry-round").click(); await page.locator("#r2-start:enabled").waitFor();
  assert.equal(new URL(page.url()).searchParams.get("seed"),"12");
  await page.locator("#new-round").click(); await page.locator("#r2-start:enabled").waitFor();
  assert.notEqual(new URL(page.url()).searchParams.get("seed"),"12");
  assert.deepEqual(errors,[]);
  console.log(JSON.stringify({browser:browser.version(),walkedToArchive:true,walkedToTrophy:true,shelterClockStopped:true,
    startResources:0,highThreatLocked:true,mute:true,sameSeedRetry:true,newSeed:true,errors}));
} finally {await browser.close();await server.close();}
