import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { mkdir, mkdtemp, readFile, realpath, rename, rm, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { build } from "vite";

if (process.platform !== "win32") throw new Error("Package the Windows launcher on Windows.");
const here = dirname(fileURLToPath(import.meta.url));
const root = await realpath(join(here, "../.."));
process.env.NODE_ENV = "production";
const output = join(root, "Play ESTD.exe");
const framework = join(process.env.SystemRoot, "Microsoft.NET/Framework/v4.0.30319");

let sdks;
try {
  sdks = execFileSync("dotnet", ["--list-sdks"], { encoding: "utf8" });
} catch (error) {
  throw new Error("Install a .NET SDK on the packaging machine.", { cause: error });
}
const compiler = sdks.split(/\r?\n/).reverse().map(line => {
  const match = /^(\S+) \[(.+)\]$/.exec(line);
  return match && join(match[2], match[1], "Roslyn/bincore/csc.dll");
}).find(path => path && existsSync(path));
if (!compiler) throw new Error("Packaging requires a .NET SDK with Roslyn. Players only need the executable.");

const cache = join(root, ".estd-private");
await mkdir(cache, { recursive: true });
if ((await realpath(cache)).toLowerCase() !== cache.toLowerCase()) throw new Error("Unexpected packaging cache location.");
const temp = await mkdtemp(join(cache, "windows-package-"));
try {
  // Only embed files emitted by this production build. A developer's dist may also contain old builds.
  const result = await build({ root, mode: "production", envDir: false, publicDir: false, build: { write: false } });
  const resources = [];
  for (const bundle of Array.isArray(result) ? result : [result]) {
    for (const item of bundle.output) {
      if (item.fileName !== "index.html" && !/^assets\/[\w.-]+\.(?:css|js)$/.test(item.fileName)) {
        throw new Error("Review the new production resource type before packaging: " + item.fileName);
      }
      const resource = "site/" + item.fileName;
      const file = join(temp, resource);
      await mkdir(dirname(file), { recursive: true });
      await writeFile(file, item.type === "chunk" ? item.code : item.source);
      resources.push("/resource:" + resource + "," + resource);
    }
  }
  if (!resources.includes("/resource:site/index.html,site/index.html") || resources.length < 2) {
    throw new Error("Production build is missing its HTML entry or assets.");
  }
  for (const name of ["PlaytestLauncher.cs", "THIRD-PARTY-NOTICES.txt"]) {
    const source = await readFile(join(here, name), "utf8");
    await writeFile(join(temp, name), source.replaceAll("\r\n", "\n"));
  }
  const exe = "Play ESTD.exe";
  execFileSync("dotnet", [compiler, "/noconfig", "/nostdlib+", "/nologo", "/langversion:5",
    "/optimize+", "/debug-", "/deterministic+", "/pathmap:" + temp + "=/_/playtest", "/platform:anycpu", "/target:exe", "/out:" + exe,
    ...["mscorlib.dll", "System.dll", "System.Core.dll"].map(name => "/reference:" + join(framework, name)),
    ...resources.sort(), "/resource:THIRD-PARTY-NOTICES.txt,notice.vite.txt", "PlaytestLauncher.cs",
  ], { cwd: temp, stdio: "inherit" });

  const next = join(temp, exe);
  if (existsSync(output) && (await readFile(output)).equals(await readFile(next))) {
    console.log(exe + " already matches this production build.");
  } else {
    await rename(next, output);
    console.log("Packaged " + exe + " with " + resources.length + " production resources.");
  }
} finally {
  const actual = await realpath(temp);
  if (actual.toLowerCase() !== temp.toLowerCase() || dirname(actual).toLowerCase() !== cache.toLowerCase()) {
    throw new Error("Unexpected packaging staging directory.");
  }
  await rm(actual, { recursive: true, force: true });
}
