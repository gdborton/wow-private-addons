const { app, BrowserWindow, ipcMain } = require("electron");
app.setName("Vendor Arb Remote");
const fs = require("fs");
const http = require("http");
const os = require("os");
const path = require("path");
const { spawn } = require("child_process");
const crypto = require("crypto");
const QRCode = require("qrcode");
const { parseStateLine } = require("../src/remote-log");
const { decodeCells, parseStatus } = require("../src/status-strip");

const PORT = 8787;
const DEFAULT_LOG = "G:\\World of Warcraft\\_forever_\\Logs\\WoWChatLog.txt";
const ADDON_DIR = path.join(__dirname, "..", "addon", "AutoCrafter");
const SAVED_VARS = "G:\\World of Warcraft\\_forever_\\WTF\\Account\\RABIDTATORTOT\\SavedVariables\\AutoCrafter.lua";

const snapshot = {
  eqChat: [],
  logPath: DEFAULT_LOG,
  logFound: false,
  game: null,
  updatedAt: null,
  urls: [],
  qr: "",
  token: "",
  port: PORT,
  lastPress: null,
  pressNote: "",
  captureNote: "Looking for the game window",
  linkHidden: false,
  autoDrive: false,
  autoNote: "",
  error: "",
};

let windowRef = null;
let keyProcess = null;
let captureProcess = null;
let keyReady = false;
let keyQueue = [];
const keyWaiters = [];
let watcher = null;
let addonWatcher = null;
let httpServer = null;
let interfaceTimer = null;
let pollTimer = null;
let readPos = 0;
let reloadTimer = null;
let addonReady = false;
let autoBusy = false;
let lastAfkNudgeAt = 0;
let lastIdleActionAt = 0;
let nextIdleGapMs = 1000;
const AFK_NUDGE_MS = 50000;

function randomIdleGapMs() {
  return 1000 + Math.floor(Math.random() * 1001);
}

function autoArmed(game) {
  if (snapshot.linkHidden || !game) return false;
  if (game.link === false) return false;
  if (game.bindingsOk === false) return false;
  return true;
}

function nonempty(value) {
  return typeof value === "string" && value.trim() !== "";
}

// Only wait while a craft cast/batch is actually in progress, or an in-flight buy.
// A stuck crafting=true with nothing left must NOT count as busy (no AFK spam).
function isCraftBusy(game) {
  if (!game) return false;
  if (game.action === "disenchant") return false;
  if (game.action === "buy" && game.making === "Buying") return true;
  const left = Number(game.left) || 0;
  if (game.live === true) return true;
  if (game.crafting === true && left > 0) return true;
  return false;
}

function dePressGapMs(game) {
  // Disenchant cast is ~3s; leave a little slack between = presses.
  const eta = Math.max(Number(game && game.eta) || 0, Number(game && game.finish) || 0);
  if (eta >= 2) return Math.min(4500, Math.max(3200, eta * 1000 + 400));
  return 1600 + Math.floor(Math.random() * 400);
}

function stepHasRemaining(step) {
  if (!step || typeof step !== "object") return false;
  const kind = step.kind || (step.k === "s" ? "sell" : "craft");
  if (kind === "sell") return Number(step.qty || step.q || 0) > 0;
  const total = Number(step.total || step.t || 0);
  const done = Number(step.done || step.d || 0);
  return total > done;
}

// Keep looping only while there is real craft/sell/buy/open/DE work left.
function hasWork(game) {
  if (!game) return false;
  const left = Number(game.left) || 0;
  const selln = Number(game.selln) || 0;
  const action = game.action || "idle";

  if (isCraftBusy(game)) return true;

  // DE rows still in the queue but not in bags are not pressable work.
  if (action === "disenchant" && !(Number(game.deReady) > 0)) return false;
  if (action === "buy" || action === "open") return true;
  if (action === "disenchant" && Number(game.deReady) > 0) return true;
  if (action === "craft" && left > 0) return true;
  if (action === "sell" && (selln > 0 || nonempty(game.sell))) return true;
  if (left > 0) return true;
  if (selln > 0) return true;

  if (Array.isArray(game.steps) && game.steps.some(stepHasRemaining)) return true;

  // "DE wait N" is informational only — do not keep pressing = for it.
  if (nonempty(game.craft)) {
    const craft = String(game.craft).trim();
    if (!/^DE wait\b/i.test(craft) && left > 0) return true;
  }
  if (nonempty(game.buy)) return true;
  return false;
}

function stopAuto(reason) {
  const wasOn = snapshot.autoDrive || snapshot.autoNote;
  snapshot.autoDrive = false;
  if (reason || snapshot.autoNote) {
    snapshot.autoNote = reason || "";
    if (wasOn) broadcast();
  }
}

// Data-link driven: at most one key every 1–2s (random), and only while idle.
async function onLinkGame(game) {
  if (!autoArmed(game) || !hasWork(game)) {
    stopAuto(autoArmed(game) ? "Auto idle: work queue finished." : "");
    return;
  }

  snapshot.autoDrive = true;
  const now = Date.now();
  const crafting = isCraftBusy(game);

  if (autoBusy) return;

  // Never press = while a craft batch/cast is in progress — only AFK left-nudge
  // while there is still craft/sell work remaining.
  if (crafting) {
    if (!hasWork(game)) {
      stopAuto("Auto idle: work queue finished.");
      return;
    }
    if (now - lastAfkNudgeAt >= AFK_NUDGE_MS) {
      autoBusy = true;
      lastAfkNudgeAt = now;
      try {
        await pressLeft();
        snapshot.lastPress = new Date().toISOString();
        snapshot.pressNote = "Auto: pressed left to clear AFK.";
        snapshot.autoNote = "Auto: crafting — nudged left.";
        broadcast();
      } catch (error) {
        snapshot.autoNote = "Auto AFK nudge failed: " + error.message;
        broadcast();
      } finally {
        autoBusy = false;
      }
      return;
    }
    const leftSec = Math.max(Number(game.finish) || 0, Number(game.eta) || 0);
    const note = leftSec > 0
      ? "Auto: crafting — waiting (" + Math.ceil(leftSec / 60) + "m left), no =."
      : "Auto: crafting — waiting, no =.";
    if (snapshot.autoNote !== note) {
      snapshot.autoNote = note;
      broadcast();
    }
    return;
  }

  if (game.afk === true) {
    if (!hasWork(game)) {
      stopAuto("Auto idle: work queue finished.");
      return;
    }
    if (now - lastAfkNudgeAt >= AFK_NUDGE_MS) {
      autoBusy = true;
      lastAfkNudgeAt = now;
      try {
        await pressLeft();
        snapshot.lastPress = new Date().toISOString();
        snapshot.pressNote = "Auto: pressed left to clear AFK.";
        snapshot.autoNote = snapshot.pressNote;
        broadcast();
      } catch (error) {
        snapshot.autoNote = "Auto AFK nudge failed: " + error.message;
        broadcast();
      } finally {
        autoBusy = false;
      }
    } else if (snapshot.autoNote !== "Auto: AFK - waiting to nudge left.") {
      snapshot.autoNote = "Auto: AFK - waiting to nudge left.";
      broadcast();
    }
    return;
  }

  const gapMs = game.action === "disenchant" ? dePressGapMs(game) : nextIdleGapMs;
  if (now - lastIdleActionAt < gapMs) {
    const wait = Math.ceil((gapMs - (now - lastIdleActionAt)) / 1000);
    const note = "Auto: idle, next step in " + wait + "s (" + (game.action || "work")
      + (game.action === "disenchant" ? ", deReady=" + (game.deReady || 0) : "")
      + ").";
    if (snapshot.autoNote !== note) {
      snapshot.autoNote = note;
      broadcast();
    }
    return;
  }

  autoBusy = true;
  lastIdleActionAt = now;
  nextIdleGapMs = game.action === "disenchant" ? dePressGapMs(game) : randomIdleGapMs();
  try {
    const note = await pressNext();
    snapshot.lastPress = new Date().toISOString();
    snapshot.pressNote = note;
    snapshot.autoNote = "Auto: " + note
      + (game.action === "disenchant" ? " [DE " + (game.deReady || 0) + " ready]" : "");
    broadcast();
  } catch (error) {
    snapshot.autoNote = "Auto failed: " + error.message;
    broadcast();
  } finally {
    autoBusy = false;
  }
}

function settingsPath() {
  return path.join(app.getPath("userData"), "remote-settings.json");
}

function loadSettings() {
  try {
    const saved = JSON.parse(fs.readFileSync(settingsPath(), "utf8"));
    if (saved.logPath) snapshot.logPath = saved.logPath;
    if (saved.token) snapshot.token = saved.token;
  } catch {
    snapshot.logPath = DEFAULT_LOG;
  }
  if (!snapshot.token) snapshot.token = crypto.randomBytes(4).toString("hex");
  saveSettings();
}

function saveSettings() {
  fs.mkdirSync(path.dirname(settingsPath()), { recursive: true });
  fs.writeFileSync(
    settingsPath(),
    JSON.stringify({ logPath: snapshot.logPath, token: snapshot.token }, null, 2)
  );
}

function broadcast() {
  if (windowRef && !windowRef.isDestroyed()) {
    windowRef.webContents.send("remote-update", publicState());
  }
}

function publicState() {
  return { ...snapshot, game: snapshot.game ? { ...snapshot.game } : null, urls: snapshot.urls.slice() };
}

function phoneLink() {
  return snapshot.urls.find((url) => !url.includes("127.0.0.1")) || snapshot.urls[0] || "";
}

async function fillQr() {
  const link = phoneLink();
  snapshot.qr = link
    ? await QRCode.toDataURL(link, {
        margin: 2,
        width: 360,
        errorCorrectionLevel: "M",
        color: { dark: "#1a1208", light: "#ffffff" },
      })
    : "";
}

function lanUrls() {
  const urls = [];
  const nets = os.networkInterfaces();
  for (const entries of Object.values(nets)) {
    for (const entry of entries || []) {
      if (entry.family === "IPv4" && !entry.internal) {
        urls.push(`http://${entry.address}:${PORT}/?k=${snapshot.token}`);
      }
    }
  }
  urls.push(`http://127.0.0.1:${PORT}/?k=${snapshot.token}`);
  return urls;
}

function noteEqChat(line) {
  if (!line || typeof line !== "string") return;
  if (!line.includes("Vendor Arb")) return;
  const trimmed = line.replace(/\r/g, "").slice(-240);
  if (!Array.isArray(snapshot.eqChat)) snapshot.eqChat = [];
  if (snapshot.eqChat[snapshot.eqChat.length - 1] === trimmed) return;
  snapshot.eqChat.push(trimmed);
  while (snapshot.eqChat.length > 30) snapshot.eqChat.shift();
}

function readSavedDebug() {
  try {
    const text = fs.readFileSync(SAVED_VARS, "utf8");
    const marker = '["debugEq"]';
    const at = text.lastIndexOf(marker);
    if (at < 0) return null;
    const brace = text.indexOf("{", at + marker.length);
    if (brace < 0) return null;
    let depth = 0;
    let end = -1;
    for (let i = brace; i < text.length && i < brace + 8000; i++) {
      const ch = text[i];
      if (ch === "{") depth += 1;
      else if (ch === "}") {
        depth -= 1;
        if (depth === 0) {
          end = i;
          break;
        }
      }
    }
    if (end < 0) return null;
    return parseLuaDebug(text.slice(brace + 1, end));
  } catch {
    return null;
  }
}

function parseLuaDebug(body) {
  const out = {};
  const num = (key) => {
    const m = body.match(new RegExp('\\["' + key + '"\\]\\s*=\\s*(-?\\d+)'));
    if (m) out[key] = Number(m[1]);
  };
  const bool = (key) => {
    const m = body.match(new RegExp('\\["' + key + '"\\]\\s*=\\s*(true|false)'));
    if (m) out[key] = m[1] === "true";
  };
  const str = (key) => {
    const m = body.match(new RegExp('\\["' + key + '"\\]\\s*=\\s*"([^"]*)"'));
    if (m) out[key] = m[1];
  };
  num("t");
  num("deTotal");
  num("deReady");
  num("clicks");
  bool("boot");
  bool("bound");
  bool("link");
  bool("strip");
  str("eq");
  str("click");
  str("armed");
  str("macro");
  str("stepAttr");
  str("linkAttr");
  str("deSlot");
  str("action");
  return out;
}

function refreshSavedDebug() {
  const saved = readSavedDebug();
  if (!saved) return null;
  snapshot.savedDebug = saved;
  snapshot.savedDebugAt = new Date().toISOString();
  return saved;
}

function applyLine(line) {
  noteEqChat(line);
  const game = parseStateLine(line);
  if (!game) return;
  snapshot.game = game;
  snapshot.updatedAt = new Date().toISOString();
  snapshot.error = "";
  broadcast();
}

function readChunk(from, to) {
  const length = to - from;
  if (length <= 0) return;
  const buffer = Buffer.alloc(length);
  const fd = fs.openSync(snapshot.logPath, "r");
  try {
    fs.readSync(fd, buffer, 0, length, from);
  } finally {
    fs.closeSync(fd);
  }
  const text = buffer.toString("utf8");
  for (const line of text.split(/\r?\n/)) applyLine(line);
}

function syncLog() {
  let stat;
  try {
    stat = fs.statSync(snapshot.logPath);
  } catch {
    snapshot.logFound = false;
    return;
  }
  snapshot.logFound = true;
  if (readPos === 0) {
    const start = Math.max(0, stat.size - 256 * 1024);
    readPos = stat.size;
    readChunk(start, stat.size);
    return;
  }
  if (stat.size < readPos) readPos = 0;
  if (stat.size === readPos) return;
  const from = readPos;
  readPos = stat.size;
  readChunk(from, stat.size);
}

function watchLog() {
  if (watcher) watcher.close();
  watcher = null;
  readPos = 0;
  syncLog();
  const dir = path.dirname(snapshot.logPath);
  try {
    watcher = fs.watch(dir, () => syncLog());
  } catch {
    snapshot.error = "Chat log folder is not there yet. Turn on /chatlog in game.";
  }
  if (pollTimer) clearInterval(pollTimer);
  pollTimer = setInterval(syncLog, 1000);
  broadcast();
}

function startKeyer() {
  const script = path.join(__dirname, "press-session.ps1");
  keyProcess = spawn("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script], {
    stdio: ["pipe", "pipe", "pipe"],
    windowsHide: true,
  });
  let buffer = "";
  keyProcess.stdout.on("data", (chunk) => {
    buffer += chunk.toString("utf8");
    let end;
    while ((end = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, end).trim();
      buffer = buffer.slice(end + 1);
      if (!line) continue;
      if (line === "ready") {
        keyReady = true;
        const waiting = keyWaiters.splice(0);
        for (const start of waiting) start();
        continue;
      }
      const pending = keyQueue.shift();
      if (!pending) continue;
      if (line === "ready") {
        pending.resolve("ready");
      } else if (line.startsWith("pressed")) {
        pending.resolve(line);
      } else if (line.startsWith("error")) {
        pending.reject(new Error(line.slice(6)));
      }
    }
  });
  keyProcess.on("exit", () => {
    keyProcess = null;
    keyReady = false;
    for (const pending of keyQueue) pending.reject(new Error("key helper stopped"));
    keyQueue = [];
  });
}

function pressCommand(command) {
  return new Promise((resolve, reject) => {
    const start = () => {
      if (!keyProcess || !keyProcess.stdin.writable) {
        reject(new Error("key helper is not running"));
        return;
      }
      keyQueue.push({ resolve, reject });
      keyProcess.stdin.write(command + "\n");
      setTimeout(() => {
        const index = keyQueue.findIndex((item) => item.resolve === resolve);
        if (index >= 0) {
          keyQueue.splice(index, 1);
          reject(new Error("key press timed out"));
        }
      }, 4000);
    };
    if (keyReady) start();
    else keyWaiters.push(start);
  });
}

function pressEquals() {
  return pressCommand("press");
}

function pressLeft() {
  return pressCommand("left");
}

function pressReload() {
  return pressCommand("reload");
}

async function pressNext() {
  const game = snapshot.game;
  if (!game) {
    await pressEquals();
    return snapshot.linkHidden
      ? "Focused the game and pressed = to show the data link."
      : "Focused the game and pressed =.";
  }
  if (game && game.action === "open" && game.ready) {
    await pressCommand("f1");
    return "Focused the game and pressed F1.";
  }
  await pressEquals();
  return "Focused the game and pressed =.";
}

function addonFile(filename) {
  if (!filename) return false;
  const base = path.basename(filename);
  if (base.startsWith(".")) return false;
  return /\.(lua|toc|xml)$/i.test(base);
}

function scheduleReload() {
  if (!addonReady) return;
  if (reloadTimer) clearTimeout(reloadTimer);
  snapshot.pressNote = "Addon changed. Reloading the game in a moment.";
  broadcast();
  reloadTimer = setTimeout(() => {
    reloadTimer = null;
    pressReload()
      .then(() => {
        snapshot.lastPress = new Date().toISOString();
        snapshot.pressNote = "Focused the game and pressed - to reload.";
        broadcast();
      })
      .catch((error) => {
        snapshot.pressNote = error.message;
        broadcast();
      });
  }, 1500);
}

function watchAddon() {
  if (addonWatcher) addonWatcher.close();
  addonWatcher = null;
  try {
    addonWatcher = fs.watch(ADDON_DIR, { recursive: true }, (_event, filename) => {
      if (addonFile(filename)) scheduleReload();
    });
    setTimeout(() => {
      addonReady = true;
    }, 2000);
  } catch (error) {
    snapshot.pressNote = "Could not watch the addon folder: " + error.message;
  }
}

function phonePage() {
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>Vendor Arb</title>
  <style>
    :root { color-scheme: dark; }
    body { margin: 0; font-family: Georgia, serif; background: #140e0a; color: #f3e6c8; }
    main { max-width: 32rem; margin: 0 auto; padding: 1.25rem; }
    h1 { font-size: 1.4rem; margin: 0 0 0.25rem; }
    .muted { color: #b7a88a; }
    .action { font-size: 2.2rem; margin: 0.4rem 0 0; text-transform: capitalize; }
    .making { font-size: 1.15rem; margin: 0.35rem 0 0; }
    .eta { font-size: 1.5rem; }
    button.sound { margin-top: 0.8rem; background: #3a2412; color: #f3e6c8; font-size: 1rem; }
    button.sound.stop { background: #8d1d1d; color: #fff; }
    .detail { font-size: 1.15rem; }
    h2 { margin: 1rem 0 0.3rem; font-size: 0.95rem; color: #b7a88a; font-weight: normal; }
    .list div { padding: 0.15rem 0; }
    .buy { padding: 0.7rem 0.8rem; background: #3a2412; border-radius: 0.6rem; }
    .buy.urgent { background: #5a1616; }
    .hint { margin-top: 1rem; padding: 0.75rem 0.9rem; background: #3a2412; border-radius: 0.6rem; }
    .hint.urgent { background: #5a1616; color: #ffd0d0; }
    button { padding: 1.1rem; font-size: 1.15rem; border: 0; border-radius: 0.8rem; background: #e0a84a; color: #1a1208; font-weight: 700; }
    .status-row { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; margin: 0.9rem 0 0.4rem; }
    .status-chip {
      border-radius: 0.8rem;
      padding: 0.8rem 0.85rem;
      border: 1px solid #3a2a1c;
      background: #1d1510;
    }
    .status-chip .status-label {
      display: block;
      font-size: 0.75rem;
      letter-spacing: 0.08em;
      text-transform: uppercase;
      color: #b7a88a;
      margin-bottom: 0.25rem;
    }
    .status-chip .status-value {
      display: block;
      font-size: 1.7rem;
      font-weight: 700;
      letter-spacing: 0.04em;
      line-height: 1.1;
    }
    .status-chip.presence.here { background: #1d2a16; border-color: #3d5a2a; }
    .status-chip.presence.here .status-value { color: #b6e08a; }
    .status-chip.presence.afk { background: #3a1414; border-color: #7a2a2a; }
    .status-chip.presence.afk .status-value { color: #ffb0b0; }
    .status-chip.presence.unknown { background: #1d1510; }
    .status-chip.presence.unknown .status-value { color: #b7a88a; }
    .status-chip.activity.idle { background: #1a2030; border-color: #3a4a68; }
    .status-chip.activity.idle .status-value { color: #9ec0ff; }
    .status-chip.activity.crafting { background: #2a2210; border-color: #8a6a20; }
    .status-chip.activity.crafting .status-value { color: #f0c45a; }
    .status-chip.activity.unknown { background: #1d1510; }
    .status-chip.activity.unknown .status-value { color: #b7a88a; }
    .status-sub { min-height: 1.4rem; color: #d7c7a4; font-size: 1.1rem; }
    .finish { font-size: 1.7rem; margin: 0.15rem 0 0.4rem; }
    .left { font-size: 2.6rem; margin: 0.2rem 0; }
    .actions { display: flex; gap: 0.6rem; }
    .actions button { flex: 1; margin-top: 1.5rem; }
    button:active { background: #c48a2e; }
    .note { margin-top: 0.8rem; min-height: 1.2rem; }
  </style>
</head>
<body>
  <main>
    <h1>Vendor Arb</h1>
    <p class="muted" id="when">Looking for the game window…</p>
    <div class="status-row">
      <div class="status-chip presence unknown" id="presenceChip">
        <span class="status-label">Presence</span>
        <span class="status-value" id="afk">—</span>
      </div>
      <div class="status-chip activity unknown" id="activityChip">
        <span class="status-label">Activity</span>
        <span class="status-value" id="activityValue">—</span>
      </div>
    </div>
    <div class="status-sub" id="activityDetail">Waiting for the data link…</div>
    <h2>Next step</h2>
    <div class="action" id="action">—</div>
    <div class="detail" id="detail"></div>
    <div class="muted" id="interact"></div>
    <div id="hint"></div>
    <h2>Craft detail</h2>
    <div class="making" id="making">Idle — not crafting</div>
    <div class="eta" id="eta"></div>
    <button id="sound" class="sound" type="button">Turn on alert sound</button>
    <h2>Crafts left</h2>
    <div class="left" id="left">—</div>
    <div class="finish" id="finish"></div>
    <div class="list" id="craft"></div>
    <h2>Can sell</h2>
    <div class="list" id="sell"></div>
    <h2>Should buy</h2>
    <div class="buy" id="buy"></div>
    <div class="actions">
      <button id="next" type="button">Next step</button>
      <button id="left-turn" type="button">Turn left</button>
    </div>
    <p class="note" id="note"></p>
    <p class="note"><a id="apk" href="#">Install Android app</a> for screen-off alerts</p>
  </main>
  <script>
    const key = new URLSearchParams(location.search).get("k");
    const apk = document.getElementById("apk");
    if (apk && key) apk.href = "/app.apk?k=" + encodeURIComponent(key);
    const when = document.getElementById("when");
    const action = document.getElementById("action");
    const detail = document.getElementById("detail");
    const interact = document.getElementById("interact");
    const hint = document.getElementById("hint");
    const left = document.getElementById("left");
    const craft = document.getElementById("craft");
    const sell = document.getElementById("sell");
    const buy = document.getElementById("buy");
    const making = document.getElementById("making");
    const eta = document.getElementById("eta");
    const finish = document.getElementById("finish");
    const afk = document.getElementById("afk");
    const presenceChip = document.getElementById("presenceChip");
    const activityChip = document.getElementById("activityChip");
    const activityValue = document.getElementById("activityValue");
    const activityDetail = document.getElementById("activityDetail");
    const soundButton = document.getElementById("sound");
    const note = document.getElementById("note");
    let audioCtx = null;
    let deadline = 0;
    let etaKey = "";
    let finishDeadline = 0;
    let finishKey = "";
    let lastAlert = Number(sessionStorage.getItem("varb-alert") || 0);
    let pendingAlert = 0;
    let alarmTimer = null;
    let alarmUntil = 0;
    let alarmNodes = [];
    function formatEta(seconds) {
      seconds = Math.max(0, Math.round(seconds));
      const minutes = Math.floor(seconds / 60);
      const rest = seconds % 60;
      if (minutes <= 0) return rest + "s";
      return minutes + ":" + String(rest).padStart(2, "0");
    }
    function tone(freq, start, duration) {
      const osc = audioCtx.createOscillator();
      const gain = audioCtx.createGain();
      osc.type = "square";
      osc.frequency.value = freq;
      gain.gain.setValueAtTime(0.0001, start);
      gain.gain.exponentialRampToValueAtTime(0.28, start + 0.015);
      gain.gain.setValueAtTime(0.28, start + Math.max(0.02, duration - 0.03));
      gain.gain.exponentialRampToValueAtTime(0.0001, start + duration);
      osc.connect(gain);
      gain.connect(audioCtx.destination);
      osc.start(start);
      osc.stop(start + duration + 0.02);
      osc.onended = () => {
        const index = alarmNodes.indexOf(osc);
        if (index >= 0) alarmNodes.splice(index, 1);
      };
      alarmNodes.push(osc);
    }
    function extendAlarm() {
      if (!audioCtx || audioCtx.state !== "running") return false;
      const now = audioCtx.currentTime;
      let t = Math.max(now, alarmUntil);
      const end = now + 6;
      while (t < end) {
        tone(960, t, 0.15);
        tone(680, t + 0.17, 0.15);
        tone(960, t + 0.34, 0.15);
        tone(680, t + 0.51, 0.15);
        t += 0.82;
      }
      alarmUntil = end;
      if (navigator.vibrate) navigator.vibrate([300, 120, 300, 120, 300, 240]);
      return true;
    }
    function stopAlarm() {
      if (alarmTimer) {
        clearInterval(alarmTimer);
        alarmTimer = null;
      }
      alarmUntil = 0;
      for (const node of alarmNodes) {
        try { node.stop(); } catch (error) {}
      }
      alarmNodes = [];
      if (navigator.vibrate) navigator.vibrate(0);
    }
    function acknowledge() {
      if (pendingAlert > lastAlert) lastAlert = pendingAlert;
      sessionStorage.setItem("varb-alert", String(lastAlert));
      pendingAlert = 0;
      stopAlarm();
      soundButton.classList.remove("stop");
      soundButton.textContent = "Turn on alert sound";
      soundButton.onclick = () => unlock();
      soundButton.hidden = audioCtx && audioCtx.state === "running";
    }
    function startAlarm() {
      if (alarmTimer) return true;
      alarmUntil = 0;
      if (!extendAlarm()) return false;
      alarmTimer = setInterval(extendAlarm, 2500);
      soundButton.hidden = false;
      soundButton.classList.add("stop");
      soundButton.textContent = "Stop alarm";
      soundButton.onclick = acknowledge;
      return true;
    }
    function playPending() {
      if (alarmTimer) return;
      if (!pendingAlert || pendingAlert <= lastAlert) return;
      startAlarm();
    }
    async function unlock() {
      audioCtx = audioCtx || new AudioContext();
      await audioCtx.resume();
      if (!alarmTimer) soundButton.hidden = audioCtx.state === "running";
      playPending();
    }
    soundButton.onclick = () => unlock();
    document.addEventListener("pointerdown", () => unlock());
    function list(el, text) {
      el.textContent = "";
      const items = text ? text.split("; ").filter(Boolean) : [];
      if (items.length === 0) {
        const empty = document.createElement("div");
        empty.className = "muted";
        empty.textContent = "None";
        el.appendChild(empty);
        return;
      }
      for (const item of items) {
        const row = document.createElement("div");
        row.textContent = item;
        el.appendChild(row);
      }
    }
    function setPresence(game) {
      if (!game) {
        presenceChip.className = "status-chip presence unknown";
        afk.textContent = "—";
        return;
      }
      if (game.afk) {
        presenceChip.className = "status-chip presence afk";
        afk.textContent = "AFK";
      } else {
        presenceChip.className = "status-chip presence here";
        afk.textContent = "HERE";
      }
    }
    function setActivity(game, state) {
      if (!game) {
        activityChip.className = "status-chip activity unknown";
        activityValue.textContent = "—";
        activityDetail.textContent = state.linkHidden
          ? "Data link hidden — press = in game"
          : (state.captureNote || "Waiting for the data link…");
        making.textContent = "Idle — not crafting";
        etaKey = "";
        deadline = 0;
        eta.textContent = "";
        return;
      }
      if (game.crafting) {
        activityChip.className = "status-chip activity crafting";
        activityValue.textContent = "CRAFTING";
        const what = game.makingCount > 0
          ? (game.making || "Craft") + " ×" + game.makingCount
          : (game.making || game.detail || "In progress");
        activityDetail.textContent = "Crafting now · " + what;
        making.textContent = what;
        const key = game.making + ":" + game.makingCount + ":" + game.eta;
        if (key !== etaKey) {
          etaKey = key;
          deadline = game.eta > 0 ? Date.now() + game.eta * 1000 : 0;
        }
      } else if (game.action === "buy" && game.making === "Buying") {
        activityChip.className = "status-chip activity crafting";
        activityValue.textContent = "BUYING";
        activityDetail.textContent = game.detail || "Buying vendor mats…";
        making.textContent = "Buying vendor mats";
        etaKey = "";
        deadline = 0;
        eta.textContent = "";
      } else {
        activityChip.className = "status-chip activity idle";
        activityValue.textContent = "IDLE";
        activityDetail.textContent = game.action && game.action !== "idle"
          ? "Next: " + game.action + (game.detail ? " — " + game.detail : "")
          : "Standing by — no cast in progress";
        making.textContent = "Idle — not crafting";
        etaKey = "";
        deadline = 0;
        eta.textContent = "";
      }
    }
    function show(state) {
      const game = state.game;
      if (state.error) when.textContent = state.error;
      else if (!game) when.textContent = state.captureNote || "Looking for the game window. Use windowed mode, then /reload.";
      else when.textContent = "Updated " + new Date(state.updatedAt).toLocaleTimeString();
      action.textContent = game ? game.action : (state.linkHidden ? "Hidden" : "—");
      detail.textContent = game ? game.detail : "";
      const nextButton = document.getElementById("next");
      if (nextButton) nextButton.textContent = !game && state.linkHidden ? "=" : "Next step";
      if (!game && state.linkHidden) interact.textContent = "Press = to show the data link";
      else if (game && game.bindingsOk === false) interact.textContent = "Fix action bar: - = /reload, = = Vendor Arb";
      else if (state.autoNote) interact.textContent = state.autoNote;
      else if (state.autoDrive) interact.textContent = "Auto-driving work orders while the data link is on";
      else if (game && game.action === "open" && game.ready) interact.textContent = "Next step presses F1";
      else if (game && game.action === "open") interact.textContent = "Next step presses =";
      else interact.textContent = "";
      hint.className = game && game.hint ? (game.urgent ? "hint urgent" : "hint") : "";
      hint.textContent = game && game.hint ? game.hint : "";
      left.textContent = game ? String(game.left) : "—";
      setPresence(game);
      setActivity(game, state);
      if (game && game.finish > 0) {
        const key = game.left + ":" + game.finish;
        if (key !== finishKey) {
          finishKey = key;
          finishDeadline = Date.now() + game.finish * 1000;
        }
      } else {
        finishKey = "";
        finishDeadline = 0;
        finish.textContent = "";
      }
      list(craft, game && game.craft);
      list(sell, game && game.sell);
      list(buy, game && game.buy);
      buy.className = game && (game.urgent || game.buy) ? (game.urgent ? "buy urgent" : "buy") : "buy";
      if (game && game.alert > lastAlert) pendingAlert = game.alert;
      playPending();
      tickEta();
      note.textContent = state.pressNote || state.autoNote || "";
    }
    function tickEta() {
      if (deadline) {
        const seconds = Math.max(0, Math.round((deadline - Date.now()) / 1000));
        eta.textContent = formatEta(seconds) + " left";
      }
      if (!finishDeadline) {
        if (!finishKey) finish.textContent = "";
        return;
      }
      const seconds = Math.max(0, Math.round((finishDeadline - Date.now()) / 1000));
      finish.textContent = "Finishes in " + formatEta(seconds);
    }
    async function refresh() {
      const response = await fetch("/api/status?k=" + encodeURIComponent(key));
      if (!response.ok) { when.textContent = "This link is not valid."; return; }
      show(await response.json());
    }
    document.getElementById("left-turn").onclick = async () => {
      note.textContent = "Turning left…";
      const response = await fetch("/api/left?k=" + encodeURIComponent(key), { method: "POST" });
      const body = await response.json();
      note.textContent = body.ok ? "Focused the game and pressed the left arrow." : body.error;
    };
    document.getElementById("next").onclick = async () => {
      note.textContent = "Pressing = …";
      const response = await fetch("/api/next?k=" + encodeURIComponent(key), { method: "POST" });
      const body = await response.json();
      note.textContent = body.ok ? (body.note || "Focused the game and pressed =.") : body.error;
      refresh();
    };
    refresh();
    setInterval(refresh, 1000);
    setInterval(tickEta, 1000);
  </script>
</body>
</html>`;
}

function tokenOk(requestUrl) {
  const given = new URL(requestUrl, "http://localhost").searchParams.get("k") || "";
  const left = Buffer.from(given);
  const right = Buffer.from(snapshot.token);
  if (left.length !== right.length) return false;
  return crypto.timingSafeEqual(left, right);
}

function startCapture() {
  if (captureProcess) return;
  const script = path.join(__dirname, "capture-status.ps1");
  captureProcess = spawn("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script], {
    stdio: ["ignore", "pipe", "pipe"],
    windowsHide: true,
  });
  let buffer = "";
  let linkMisses = 0;
  captureProcess.stdout.on("data", (chunk) => {
    buffer += chunk.toString("utf8");
    let end;
    while ((end = buffer.indexOf("\n")) >= 0) {
      const line = buffer.slice(0, end).trim();
      buffer = buffer.slice(end + 1);
      if (!line) continue;
      if (line.startsWith("info ")) {
        snapshot.captureNote = line.slice(5);
        if (!snapshot.game) broadcast();
        continue;
      }
      if (!line.startsWith("cells ")) continue;
      const cells = [];
      const digits = line.slice(6);
      let bad = false;
      for (const ch of digits) {
        const value = ch.charCodeAt(0) - 48;
        if (value < 0 || value > 7) {
          bad = true;
          break;
        }
        cells.push(value);
      }
      if (bad) continue;
      const payload = decodeCells(cells);
      if (!payload) {
        linkMisses += 1;
        if (snapshot.game && linkMisses >= 4) {
          snapshot.game = null;
          snapshot.linkHidden = true;
          snapshot.captureNote = "Data link is hidden. Press = to show it.";
          stopAuto("");
          broadcast();
        } else if (!snapshot.game && !snapshot.linkHidden && snapshot.captureNote !== "Watching the game. /reload so the status strip appears.") {
          snapshot.captureNote = "Watching the game. /reload so the status strip appears.";
          broadcast();
        }
        continue;
      }
      const game = parseStatus(payload);
      if (!game) {
        snapshot.captureNote = "Strip decoded but JSON parse failed (" + Math.min(80, payload.length) + "b): " + payload.slice(0, 80);
        snapshot.updatedAt = new Date().toISOString();
        linkMisses += 1;
        broadcast();
        continue;
      }
      linkMisses = 0;
      snapshot.linkHidden = false;
      snapshot.game = game;
      snapshot.updatedAt = new Date().toISOString();
      snapshot.captureNote = "Seeing the game";
      snapshot.error = "";
      broadcast();
      onLinkGame(game);
    }
  });
  captureProcess.on("exit", () => {
    captureProcess = null;
  });
}

function startServer() {
  httpServer = http.createServer((request, response) => {
    response.setHeader("X-Vendor-Arb", "remote");
    const url = new URL(request.url, "http://localhost");
    if (!tokenOk(request.url)) {
      response.writeHead(401, { "Content-Type": "text/plain" });
      response.end("Unauthorized");
      return;
    }
    if (url.pathname === "/api/status") {
      response.writeHead(200, { "Content-Type": "application/json" });
      response.end(JSON.stringify(publicState()));
      return;
    }
    if (url.pathname === "/api/left" && request.method === "POST") {
      pressLeft()
        .then(() => {
          snapshot.lastPress = new Date().toISOString();
          snapshot.pressNote = "Focused the game and pressed the left arrow.";
          broadcast();
          response.writeHead(200, { "Content-Type": "application/json" });
          response.end(JSON.stringify({ ok: true, note: snapshot.pressNote }));
        })
        .catch((error) => {
          response.writeHead(500, { "Content-Type": "application/json" });
          response.end(JSON.stringify({ ok: false, error: error.message }));
        });
      return;
    }
    if (url.pathname === "/api/next" && request.method === "POST") {
      pressNext()
        .then((note) => {
          snapshot.lastPress = new Date().toISOString();
          snapshot.pressNote = note;
          broadcast();
          response.writeHead(200, { "Content-Type": "application/json" });
          response.end(JSON.stringify({ ok: true, note: snapshot.pressNote }));
        })
        .catch((error) => {
          response.writeHead(500, { "Content-Type": "application/json" });
          response.end(JSON.stringify({ ok: false, error: error.message }));
        });
      return;
    }
    if (url.pathname === "/api/reload" && request.method === "POST") {
      pressReload()
        .then(() => {
          snapshot.lastPress = new Date().toISOString();
          snapshot.pressNote = "Focused the game and pressed - to reload.";
          broadcast();
          response.writeHead(200, { "Content-Type": "application/json" });
          response.end(JSON.stringify({ ok: true, note: snapshot.pressNote }));
        })
        .catch((error) => {
          response.writeHead(500, { "Content-Type": "application/json" });
          response.end(JSON.stringify({ ok: false, error: error.message }));
        });
      return;
    }
    if (url.pathname === "/api/debug") {
      const game = snapshot.game;
      const saved = refreshSavedDebug();
      response.writeHead(200, { "Content-Type": "application/json" });
      response.end(JSON.stringify({
        ok: true,
        updatedAt: snapshot.updatedAt,
        autoDrive: snapshot.autoDrive,
        autoNote: snapshot.autoNote,
        pressNote: snapshot.pressNote,
        lastPress: snapshot.lastPress,
        linkHidden: snapshot.linkHidden,
        captureNote: snapshot.captureNote,
        logFound: snapshot.logFound,
        game: game && {
          action: game.action,
          detail: game.detail,
          crafting: game.crafting,
          making: game.making,
          makingCount: game.makingCount,
          left: game.left,
          eta: game.eta,
          finish: game.finish,
          deReady: game.deReady,
          deTotal: game.deTotal,
          deSlot: game.deSlot,
          boot: game.boot,
          eq: game.eq,
          sell: game.sell,
          craft: game.craft,
        },
        saved,
        savedDebugAt: snapshot.savedDebugAt || null,
        eqChat: (snapshot.eqChat || []).slice(-20),
      }, null, 2));
      return;
    }
    if (url.pathname === "/") {
      response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
      response.end(phonePage());
      return;
    }
    if (url.pathname === "/app.apk" || url.pathname === "/AutoCrafterRemote.apk") {
      const apkPath = path.join(__dirname, "..", "dist", "AutoCrafterRemote-debug.apk");
      if (!fs.existsSync(apkPath)) {
        response.writeHead(404, { "Content-Type": "text/plain; charset=utf-8" });
        response.end("APK not built yet. On the PC run: npm run android:apk");
        return;
      }
      const data = fs.readFileSync(apkPath);
      response.writeHead(200, {
        "Content-Type": "application/vnd.android.package-archive",
        "Content-Length": data.length,
        "Content-Disposition": 'attachment; filename="AutoCrafterRemote.apk"',
      });
      response.end(data);
      return;
    }
    response.writeHead(404);
    response.end();
  });
  httpServer.on("error", (error) => {
    if (error.code === "EADDRINUSE") {
      console.error("Vendor Arb Remote: port " + PORT + " is already in use.");
      app.exit(98);
      return;
    }
    console.error(error);
    app.exit(1);
  });
  httpServer.listen(PORT, "0.0.0.0");
}

function watchInterface() {
  const files = ["remote.html", "remote-renderer.js", "remote-preload.js"];
  for (const file of files) {
    try {
      fs.watch(path.join(__dirname, file), () => {
        if (interfaceTimer) clearTimeout(interfaceTimer);
        interfaceTimer = setTimeout(() => {
          interfaceTimer = null;
          if (!windowRef || windowRef.isDestroyed()) return;
          if (file === "remote-preload.js") {
            const bounds = windowRef.getBounds();
            windowRef.destroy();
            createWindow();
            windowRef.setBounds(bounds);
            console.log("Reloaded the remote window.");
            return;
          }
          windowRef.webContents.reloadIgnoringCache();
          console.log("Reloaded the remote window.");
        }, 150);
      });
    } catch (error) {
      console.error("Could not watch " + file + ": " + error.message);
    }
  }
}

function createWindow() {
  windowRef = new BrowserWindow({
    width: 420,
    height: 860,
    backgroundColor: "#140e0a",
    title: "Vendor Arb Remote",
    webPreferences: {
      preload: path.join(__dirname, "remote-preload.js"),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  });
  windowRef.loadFile(path.join(__dirname, "remote.html"));
}

app.whenReady().then(async () => {
  loadSettings();
  snapshot.urls = lanUrls();
  await fillQr();
  for (const url of snapshot.urls) console.log(url);
  startKeyer();
  startServer();
  startCapture();
  watchAddon();
  watchInterface();
  ipcMain.handle("remote-state", () => publicState());
  ipcMain.handle("remote-press", async () => {
    const note = await pressNext();
    snapshot.lastPress = new Date().toISOString();
    snapshot.pressNote = note;
    broadcast();
    return publicState();
  });
  ipcMain.handle("remote-left", async () => {
    await pressLeft();
    snapshot.lastPress = new Date().toISOString();
    snapshot.pressNote = "Focused the game and pressed the left arrow.";
    broadcast();
    return publicState();
  });
  ipcMain.handle("remote-log", () => publicState());
  createWindow();
});

function stopSideProcesses() {
  if (httpServer) httpServer.close();
  if (addonWatcher) addonWatcher.close();
  if (keyProcess) {
    try {
      keyProcess.stdin.write("quit\n");
    } catch {
      keyProcess.kill();
    }
  }
  if (captureProcess) captureProcess.kill();
}

app.on("before-quit", stopSideProcesses);

app.on("window-all-closed", () => {
  app.quit();
});
