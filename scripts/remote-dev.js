const { spawn, execFile } = require("child_process");
const fs = require("fs");
const http = require("http");
const os = require("os");
const path = require("path");

const root = path.join(__dirname, "..");
const electron = require("electron");
const entry = path.join(root, "electron", "remote-main.js");
const port = 8787;
const pidFile = path.join(os.tmpdir(), "vendor-arb-remote-dev.pid");

let child = null;
let stopping = false;
let reloading = false;
let restartTimer = null;
const crashes = [];

function alive(pid) {
  if (!pid) return false;
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

function readToken() {
  const bases = ["Vendor Arb Remote", "vendor-arb-remote", "wow-vendor-arb"];
  for (const base of bases) {
    try {
      const saved = JSON.parse(fs.readFileSync(path.join(process.env.APPDATA || "", base, "remote-settings.json"), "utf8"));
      if (saved.token) return saved.token;
    } catch {
      // The next folder name is the one Electron is using.
    }
  }
  return "";
}

function listeningPids() {
  return new Promise((resolve) => {
    execFile("netstat", ["-ano", "-p", "tcp"], { windowsHide: true }, (error, stdout) => {
      if (error) {
        resolve([]);
        return;
      }
      const pids = new Set();
      for (const line of String(stdout).split(/\r?\n/)) {
        if (!line.includes("LISTENING")) continue;
        const parts = line.trim().split(/\s+/);
        const local = parts[1] || "";
        if (!local.endsWith(":" + port)) continue;
        const pid = Number(parts[parts.length - 1]);
        if (pid && pid !== process.pid) pids.add(pid);
      }
      resolve([...pids]);
    });
  });
}

function looksLikeOurs() {
  const token = readToken();
  return new Promise((resolve) => {
    const req = http.get("http://127.0.0.1:" + port + "/?k=" + encodeURIComponent(token), { timeout: 800 }, (response) => {
      const chunks = [];
      response.on("data", (chunk) => chunks.push(chunk));
      response.on("end", () => {
        const body = Buffer.concat(chunks).toString("utf8");
        const header = response.headers["x-vendor-arb"] === "remote";
        const page = response.statusCode === 200 && body.includes("<title>Vendor Arb</title>");
        resolve(header || page);
      });
    });
    req.on("error", () => resolve(false));
    req.on("timeout", () => {
      req.destroy();
      resolve(false);
    });
  });
}

function taskkill(pid) {
  return new Promise((resolve) => {
    const killer = spawn("taskkill", ["/PID", String(pid), "/T", "/F"], { windowsHide: true });
    killer.on("exit", () => resolve());
    killer.on("error", () => resolve());
  });
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function portBusy() {
  return (await listeningPids()).length > 0;
}

async function waitUntilFree() {
  for (let attempt = 0; attempt < 20; attempt++) {
    if (!(await portBusy())) return;
    await sleep(100);
  }
}

async function reclaimOurs() {
  if (!(await looksLikeOurs())) return false;
  const pids = await listeningPids();
  if (pids.length === 0) return false;
  console.log("Replacing the remote already listening on port " + port + ".");
  for (const pid of pids) await taskkill(pid);
  await waitUntilFree();
  return true;
}

function relevant(filename) {
  if (!filename) return false;
  const base = path.basename(filename);
  if (base.startsWith(".")) return false;
  if (base === "main.js" || base === "preload.js" || base === "renderer.js") return false;
  if (base === "index.html" || base === "styles.css") return false;
  if (base === "remote.html" || base === "remote-renderer.js" || base === "remote-preload.js") return false;
  return /\.(js|ps1)$/i.test(base);
}

function scheduleRestart(filename) {
  if (restartTimer) clearTimeout(restartTimer);
  restartTimer = setTimeout(() => {
    restartTimer = null;
    console.log("Restarting remote after " + filename + ".");
    reloading = true;
    if (!child || !child.pid) {
      reloading = false;
      startChild();
      return;
    }
    taskkill(child.pid);
  }, 300);
}

function watchSource() {
  for (const dir of [path.join(root, "electron"), path.join(root, "src")]) {
    fs.watch(dir, { recursive: true }, (_event, filename) => {
      if (relevant(filename)) scheduleRestart(filename);
    });
  }
}

function startChild() {
  child = spawn(electron, [entry], { cwd: root, stdio: "inherit", windowsHide: false });
  child.on("exit", (code) => {
    const wasReload = reloading;
    reloading = false;
    child = null;
    if (stopping) return;
    if (wasReload) {
      waitUntilFree().then(startChild);
      return;
    }
    if (code === 0 || code === null) {
      process.exit(0);
    }
    const now = Date.now();
    crashes.push(now);
    while (crashes.length && now - crashes[0] > 10000) crashes.shift();
    if (code === 98) {
      waitUntilFree().then(async () => {
        if (await portBusy()) {
          const replaced = await reclaimOurs();
          if (!replaced) {
            console.error("Remote stopped because port " + port + " is still in use.");
            process.exit(code);
            return;
          }
          await waitUntilFree();
        }
        startChild();
      });
      return;
    }
    if (crashes.length > 3) {
      console.error("Remote kept exiting. Stopped.");
      process.exit(code || 1);
      return;
    }
    console.error("Remote exited (" + code + "). Starting it again.");
    setTimeout(startChild, 500);
  });
}

function shutdown() {
  if (stopping) return;
  stopping = true;
  try {
    if (Number(fs.readFileSync(pidFile, "utf8")) === process.pid) fs.unlinkSync(pidFile);
  } catch {
    // The pid file was already removed.
  }
  if (child && child.pid) taskkill(child.pid).then(() => process.exit(0));
  else process.exit(0);
}

const existing = (() => {
  try {
    return Number(fs.readFileSync(pidFile, "utf8"));
  } catch {
    return 0;
  }
})();
if (alive(existing)) {
  console.log("Vendor Arb Remote is already running. Saving a remote file reloads it.");
  process.exit(0);
}
fs.writeFileSync(pidFile, String(process.pid));
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);
process.on("exit", () => {
  try {
    if (Number(fs.readFileSync(pidFile, "utf8")) === process.pid) fs.unlinkSync(pidFile);
  } catch {
    // Already gone.
  }
});

reclaimOurs().then(async () => {
  await waitUntilFree();
  startChild();
  watchSource();
  console.log("Watching the remote. Saves restart it without opening a second port.");
});
