import { execFileSync, spawnSync } from "node:child_process";
import { mkdirSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import http from "node:http";
import { homedir } from "node:os";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { connectControl, familyPids, freePort, seedSession } from "../scripts/verify-packaged-features.mjs";
import { launch } from "../scripts/lib/instance.mjs";
import { encodePng } from "../scripts/linux/smoke-gpui.mjs";

const [side, app] = process.argv.slice(2);
const out = join(process.cwd(), "target/flicker"); mkdirSync(out, { recursive: true });
const root = join(homedir(), `ac-f-${side}`); rmSync(root, { recursive: true, force: true }); mkdirSync(join(root, "tap"), { recursive: true });
let phase = "idle"; let ticks = 0;
const server = http.createServer((req, res) => {
  res.setHeader("Access-Control-Allow-Origin", "*");
  if (req.url === "/phase") return res.end(phase);
  if (req.url === "/tick") { ticks++; return res.end(); }
  res.setHeader("Content-Type", "text/html"); res.end("<title>Page</title><body style='font:20px sans-serif;padding:60px'>Page");
});
await new Promise((done) => server.listen(0, "127.0.0.1", done));
const url = `http://127.0.0.1:${server.address().port}`;
const plate = (r, g, b) => { const pixels = Buffer.alloc(48 * 48 * 3); for (let i = 0; i < pixels.length; i += 3) pixels.set([r, g, b], i); return encodePng({ width: 48, height: 48, pixels }); };
const paint = "const paint=(c)=>{const k=new OffscreenCanvas(32,32),x=k.getContext('2d');x.fillStyle=c;x.fillRect(0,0,32,32);return chrome.action.setIcon({imageData:x.getImageData(0,0,32,32)})};";
function extension(name, colour, code) {
  const dir = join(root, name); mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "manifest.json"), JSON.stringify({ manifest_version: 3, name, version: "1.0", action: { default_icon: { 32: "icon.png" } }, icons: { 48: "icon.png" }, background: { service_worker: "sw.js" }, host_permissions: ["http://127.0.0.1/*"] }));
  writeFileSync(join(dir, "icon.png"), plate(...colour)); writeFileSync(join(dir, "sw.js"), paint + code);
  return dir;
}
const quiet = extension("Quiet", [230, 0, 0], "paint('rgb(0,200,0)');");
const busy = extension("Busy", [120, 120, 120], `let phase='idle',n=0;setInterval(async()=>{phase=await(await fetch('${url}/phase')).text()},1000);
setInterval(()=>{n++;if(phase==='two')paint(n%2?'rgb(0,0,230)':'rgb(230,0,230)');if(phase==='new')paint('rgb('+(n*7%200)+',0,'+(120+n%130)+')');if(phase==='badge')chrome.action.setBadgeText({text:String(n%90)});if(phase!=='idle')fetch('${url}/tick')},200);paint('rgb(0,0,230)');`);
seedSession(root);
const port = await freePort(); const marker = `flicker-${side}`;
await launch(app, { data: root, port, js: "none", ready: false, args: ["--no-onboarding", `--load-extension=${quiet},${busy}`, "--disable-features=DisableLoadExtensionCommandLineSwitch"], env: { ARDIA_FEATURES_RUN_ID: marker, ARDIA_FRAME_TAP: join(root, "tap") } });
const lines = [];
const cpu = () => { const pid = execFileSync("ps", ["-ww", "-ax", "-o", "pid=,command="], { encoding: "utf8", maxBuffer: 64 << 20 }).split("\n").map((l) => /^\s*(\d+)\s+(.*)$/.exec(l)).filter((m) => m && m[2].startsWith(app) && /Contents\/MacOS\/[^/ ]+( |$)/.test(m[2]) && !m[2].includes("--type=")).map((m) => m[1])[0]; const t = execFileSync("ps", ["-o", "time=", "-p", pid], { encoding: "utf8" }).trim().split(":").map(Number); return t.reduce((a, b) => a * 60 + b, 0); };
try {
  let control;
  for (let i = 0; i < 300 && !control; i++) { try { control = await connectControl(join(root, "ArdiaControl.sock")); } catch { await sleep(200); } }
  const ask = async (m, p = {}) => { for (let i = 0; ; i++) try { return await control.call(m, p); } catch (e) { if (i > 25) throw e; await sleep(300); } };
  await ask("hello", { protocol: 4 }); await ask("settings.set", { values: { addressBar: "toolbar", appearance: "light" } });
  await ask("new_tab", { url }); await sleep(3000);
  const listed = await ask("extensions.list"); const rows = listed.extensions ?? listed;
  for (const name of ["Quiet", "Busy"]) { const row = rows.find((r) => r.name === name); if (!row) throw new Error(`no ${name}: ${JSON.stringify(rows).slice(0, 400)}`); await ask("extensions.setPinned", { id: row.id, pinned: true }); }
  await sleep(4000);
  for (const next of ["two", "new"]) {
    phase = next; await sleep(2500); const t0 = Date.now(), c0 = cpu(), k0 = ticks; await sleep(10000);
    const s = (Date.now() - t0) / 1000; lines.push(`${side}, ${next}: ${(100 * (cpu() - c0) / s).toFixed(1)}% CPU in Ardia's main process, ${((ticks - k0) / s).toFixed(1)} changes a second`); console.log(lines.at(-1));
  }
  phase = "idle"; await ask("quit").catch(() => {}); for (let i = 0; i < 100 && (familyPids("macos", marker, root) ?? []).length; i++) await sleep(250);
} catch (e) { lines.push(`${side}: ERROR ${e.message}`); console.log(lines.at(-1)); }
for (const pid of familyPids("macos", marker, root) ?? []) try { process.kill(pid, "SIGKILL"); } catch {}
await sleep(800);
for (const file of readdirSync(join(root, "tap")).filter((f) => f.endsWith(".mp4"))) {
  const path = join(root, "tap", file);
  if (spawnSync("ffprobe", ["-v", "error", path]).status !== 0) { lines.push(`${side}, ${file}: unfinished film`); console.log(lines.at(-1)); continue; }
  const [w, h] = execFileSync("ffprobe", ["-v", "error", "-select_streams", "v", "-show_entries", "stream=width,height", "-of", "csv=p=0", path], { encoding: "utf8" }).trim().split(",").map(Number);
  const top = Math.min(120, h); const raw = spawnSync("ffmpeg", ["-v", "error", "-i", path, "-vf", `crop=${w}:${top}:0:0`, "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], { maxBuffer: 2 ** 32 - 1 }).stdout;
  const size = w * top * 3; let frames = 0, settled = false, blinks = 0, red = 0, was = true;
  for (let at = 0; at + size <= raw.length; at += size) {
    frames++; let green = 0, packaged = 0;
    for (let i = at; i < at + size; i += 3) { const r = raw[i], g = raw[i + 1], b = raw[i + 2]; if (g > 150 && r < 90 && b < 90) green++; if (r > 180 && g < 70 && b < 70) packaged++; }
    const good = green > 40; if (good) settled = true;
    if (settled && !good) { if (was) blinks++; if (packaged > 40) red++; } if (settled) was = good;
  }
  lines.push(`${side}, ${file} ${w}x${h}: ${frames} frames, the quiet icon blinked ${blinks} times, ${red} frames show its packaged icon`); console.log(lines.at(-1));
  spawnSync("cp", [path, join(out, `${side}-${file}`)]);
}
writeFileSync(join(out, `${side}.txt`), `${lines.join("\n")}\n`);
rmSync(root, { recursive: true, force: true });
process.exit(0);
