const when = document.getElementById("when");
const action = document.getElementById("action");
const interact = document.getElementById("interact");
const detail = document.getElementById("detail");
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
const phone = document.getElementById("phone");
const qr = document.getElementById("qr");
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

function fill(el, text) {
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
  } else if (game.action === "disenchant") {
    activityChip.className = "status-chip activity crafting";
    activityValue.textContent = "DISENCHANT";
    activityDetail.textContent = game.detail || "Disenchanting queued buys…";
    making.textContent = game.making
      ? (game.makingCount > 0 ? game.making + " ×" + game.makingCount : game.making)
      : "Disenchant queue";
    const key = "de:" + game.making + ":" + game.makingCount + ":" + game.eta;
    if (key !== etaKey) {
      etaKey = key;
      deadline = game.eta > 0 ? Date.now() + game.eta * 1000 : 0;
    }
  } else {
    activityChip.className = "status-chip activity idle";
    activityValue.textContent = "IDLE";
    const next = game.action && game.action !== "idle"
      ? "Next: " + game.action + (game.detail ? " — " + game.detail : "")
      : "Standing by — no cast in progress";
    activityDetail.textContent = next;
    making.textContent = "Idle — not crafting";
    etaKey = "";
    deadline = 0;
    eta.textContent = "";
  }
}

function render(state) {
  const game = state.game;
  if (state.error) when.textContent = state.error;
  else if (!game) when.textContent = state.captureNote || "Looking for the game window. Use windowed mode, then /reload.";
  else when.textContent = "Updated " + new Date(state.updatedAt).toLocaleTimeString();
  const linkHidden = !game && state.linkHidden;
  action.textContent = game ? game.action : (linkHidden ? "Hidden" : "—");
  detail.textContent = game ? game.detail : "";
  const nextButton = document.getElementById("next");
  if (nextButton) nextButton.textContent = linkHidden ? "=" : "Next step";
  if (interact) {
    let text = "";
    if (linkHidden) text = "Press = to show the data link";
    else if (game && game.bindingsOk === false) text = "Fix action bar: - = /reload, = = Vendor Arb";
    else if (state.autoNote) text = state.autoNote;
    else if (state.autoDrive) text = "Auto-driving work orders while the data link is on";
    else if (game && game.action === "open" && game.ready) text = "Next step presses F1";
    else if (game && game.action === "open") text = "Next step presses =";
    interact.textContent = text;
  }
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
  fill(craft, game && game.craft);
  fill(sell, game && game.sell);
  fill(buy, game && game.buy);
  buy.className = game && (game.urgent || game.buy) ? (game.urgent ? "buy urgent" : "buy") : "buy";
  if (game && game.alert > lastAlert) pendingAlert = game.alert;
  playPending();
  tickEta();
  note.textContent = state.pressNote || state.autoNote || "";
  const link = state.urls.find((url) => !url.includes("127.0.0.1")) || state.urls[0];
  phone.innerHTML = link ? `<a href="${link}">${link}</a>` : "";
  if (state.qr) qr.src = state.qr;
}

window.remote.onUpdate(render);
window.remote.state().then(render);
document.getElementById("next").onclick = () => window.remote.press().then(render);
document.getElementById("left-turn").onclick = () => window.remote.turnLeft().then(render);
setInterval(tickEta, 1000);
