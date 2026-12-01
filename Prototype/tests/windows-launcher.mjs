import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { once } from "node:events";
import { copyFile, mkdir, mkdtemp, readdir, realpath, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { setTimeout as delay } from "node:timers/promises";
import { build } from "vite";
import { chromium } from "playwright-core";

if (process.platform !== "win32") throw new Error("Run this integration test on Windows with Edge.");
const root = fileURLToPath(new URL("../", import.meta.url));
const origin = "http://127.0.0.1:5175";
process.env.NODE_ENV = "production";
const bundle = await build({ root, envDir: false, publicDir: false, build: { write: false }, logLevel: "silent" });
const assets = new Map(bundle.output.map(file =>
  ["/" + file.fileName, Buffer.from(file.type === "asset" ? file.source : file.code)]));
const tempRoot = await realpath(tmpdir());
const directory = await mkdtemp(join(tempRoot, "ESTD 试玩 "));
const executable = join(directory, "Play ESTD.exe");
const work = join(directory, "empty working directory");
const env = { ...process.env };
for (const key of Object.keys(env)) if (key.toLowerCase() === "path") delete env[key];
env.Path = join(env.SystemRoot ?? process.env.SystemRoot, "System32");

function launch(argument) {
  const child = spawn(executable, [argument], { cwd: work, env, windowsHide: true });
  let output = "";
  child.stdout.on("data", bytes => { output += bytes.toString(); });
  child.stderr.on("data", bytes => { output += bytes.toString(); });
  return { child, done: once(child, "exit").then(([code]) => ({ code, output })) };
}

async function local(path, options = {}) {
  return fetch(origin + path, { signal: AbortSignal.timeout(2500), ...options });
}

// An occupied port must remain under its owner's control. Take it only if it is free.
let wrongMime = false;
const other = createServer((request, response) => {
  const path = request.url === "/" ? "/index.html" : request.url;
  const type = path.endsWith(".html") ? "text/html" : path.endsWith(".css") ? "text/css" : "application/javascript";
  response.setHeader("Content-Type", wrongMime && path.endsWith(".js") ? "text/plain" : type);
  response.end(path === "/index.html" || wrongMime ? assets.get(path) : "other build");
});
let server, browser;
try {
  await mkdir(work);
  await copyFile(join(root, "Play ESTD.exe"), executable);
  assert.deepEqual((await readdir(directory)).sort(), ["Play ESTD.exe", "empty working directory"]);
  const notices = await launch("--licenses").done;
  assert.equal(notices.code, 0);
  assert.match(notices.output, /Guy Bedford/);

  await new Promise((resolve, reject) => {
    other.once("error", reject);
    other.listen(5175, "127.0.0.1", resolve);
  });
  const conflict = await launch("--no-browser").done;
  assert.notEqual(conflict.code, 0);
  assert.equal(await (await local("/occupied")).text(), "other build");
  wrongMime = true;
  assert.notEqual((await launch("--no-browser").done).code, 0);
  await new Promise(resolve => other.close(resolve));

  server = launch("--no-browser");
  let ready = false;
  for (let i = 0; i < 60; i++) {
    if (server.child.exitCode !== null) throw new Error((await server.done).output);
    try { ready = (await local("/")).ok; } catch { /* Process is starting. */ }
    if (ready) break;
    await delay(100);
  }
  assert.ok(ready, "The standalone executable serves the game.");
  assert.equal((await launch("--no-browser").done).code, 0);
  for (const [path, bytes] of assets) {
    const res = await local(path);
    assert.equal(res.status, 200);
    const mime = path.endsWith(".js") ? /javascript/ : path.endsWith(".css") ? /text\/css/ : /text\/html/;
    assert.match(res.headers.get("content-type"), mime);
    assert.deepEqual(Buffer.from(await res.arrayBuffer()), bytes);
    const head = await local(path, { method: "HEAD" });
    assert.equal(head.status, 200);
    assert.equal(Number(head.headers.get("content-length")), bytes.length);
    assert.equal((await head.arrayBuffer()).byteLength, 0);
  }
  assert.equal((await local("/unpublished.txt")).status, 404);
  assert.deepEqual(Buffer.from(await (await local("/?seed=12")).arrayBuffer()), assets.get("/index.html"));

  browser = await chromium.launch({ channel: "msedge", headless: true });
  const page = await browser.newPage();
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  page.on("console", message => { if (message.type() === "error") errors.push(message.text()); });
  await page.goto(origin + "/?seed=12");
  const start = page.locator("#r2-start:enabled");
  await start.waitFor();
  assert.ok(await page.locator("#full-shelter-map").isVisible());
  await start.click();
  await page.locator("#r1-canvas:visible").waitFor();
  assert.equal(await page.locator("#r1-gold").innerText(), "0");
  assert.deepEqual(errors, []);
  const browserVersion = browser.version();
  await browser.close();
  browser = undefined;
  server.child.kill();
  await server.done;
  server = launch("--no-browser");
  for (let i = 0; i < 50; i++) {
    try { if ((await local("/")).ok) break; } catch { /* Socket is being reopened. */ }
    await delay(100);
  }
  assert.deepEqual(Buffer.from(await (await local("/")).arrayBuffer()), assets.get("/index.html"));
  console.log(JSON.stringify({ embeddedFiles: assets.size, cleanFolder: true, nodeOnChildPath: false,
    conflictPreserved: true, incorrectMimeRejected: true, sameBuildReused: true, restarted: true,
    shelterAndSortie: true, browser: browserVersion, errors }));
} finally {
  await browser?.close();
  if (server) {
    server.child.kill();
    await server.done;
  }
  if (other.listening) await new Promise(resolve => other.close(resolve));
  const actual = await realpath(directory);
  if (actual.toLowerCase() !== directory.toLowerCase() || dirname(actual).toLowerCase() !== tempRoot.toLowerCase()) {
    throw new Error("Unexpected launcher test directory.");
  }
  await rm(actual, { recursive: true, force: true });
}
