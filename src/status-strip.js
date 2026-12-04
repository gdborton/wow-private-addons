const MAGIC1 = 0xc7;
const MAGIC2 = 0x1a;

function encodeCells(id, payload) {
  const body = Buffer.from(payload, "utf8");
  const bytes = [
    MAGIC1,
    MAGIC2,
    Math.floor(id / 256) % 256,
    id % 256,
    Math.floor(body.length / 256) % 256,
    body.length % 256,
  ];
  for (const byte of body) bytes.push(byte);
  let s1 = 0;
  let s2 = 0;
  for (let i = 2; i < 6 + body.length; i++) {
    s1 = (s1 + bytes[i]) % 255;
    s2 = (s2 + s1) % 255;
  }
  bytes.push(s1, s2);
  const cells = [];
  let acc = 0;
  let nbits = 0;
  for (const byte of bytes) {
    acc = acc * 256 + byte;
    nbits += 8;
    while (nbits >= 3) {
      const shift = nbits - 3;
      cells.push(Math.floor(acc / 2 ** shift) % 8);
      nbits = shift;
      acc %= 2 ** nbits;
    }
  }
  if (nbits > 0) cells.push(Math.floor(acc * 2 ** (3 - nbits)) % 8);
  return cells;
}

function decodeCells(cells) {
  let acc = 0;
  let nbits = 0;
  const bytes = [];
  let needed = 6;
  for (const value of cells) {
    acc = acc * 8 + (value & 7);
    nbits += 3;
    while (nbits >= 8) {
      bytes.push(Math.floor(acc / 2 ** (nbits - 8)) % 256);
      nbits -= 8;
      acc %= 2 ** nbits;
      if (bytes.length === 2 && (bytes[0] !== MAGIC1 || bytes[1] !== MAGIC2)) return null;
      if (bytes.length === 6) {
        const len = bytes[4] * 256 + bytes[5];
        needed = 8 + len;
        if (needed > 4000) return null;
      }
      if (bytes.length >= needed) break;
    }
    if (bytes.length >= needed) break;
  }
  if (bytes.length < needed) return null;
  const len = bytes[4] * 256 + bytes[5];
  let s1 = 0;
  let s2 = 0;
  for (let i = 2; i < 6 + len; i++) {
    s1 = (s1 + bytes[i]) % 255;
    s2 = (s2 + s1) % 255;
  }
  if (bytes[6 + len] !== s1 || bytes[7 + len] !== s2) return null;
  return Buffer.from(bytes.slice(6, 6 + len)).toString("utf8");
}

function parseStatus(payload) {
  if (!payload) return null;
  let data;
  try {
    data = JSON.parse(payload);
  } catch {
    return null;
  }
  if (!data || typeof data.action !== "string") return null;
  const text = (value) => (typeof value === "string" ? value : "");
  const steps = [];
  if (Array.isArray(data.steps)) {
    for (const step of data.steps) {
      if (!step || typeof step !== "object") continue;
      const kind = step.k === "s" || step.kind === "sell" ? "sell" : "craft";
      steps.push({
        kind,
        name: text(step.n || step.name),
        done: Number.isFinite(step.d) ? step.d : Number.isFinite(step.done) ? step.done : 0,
        total: Number.isFinite(step.t) ? step.t : Number.isFinite(step.total) ? step.total : 0,
        qty: Number.isFinite(step.q) ? step.q : Number.isFinite(step.qty) ? step.qty : 0,
        active: step.a === true || step.active === true,
        frac: Number.isFinite(step.f) ? step.f : Number.isFinite(step.frac) ? step.frac : 0,
      });
    }
  }
  return {
    action: data.action,
    detail: text(data.detail),
    hint: text(data.hint),
    urgent: data.urgent === true,
    crafting: data.crafting === true,
    live: data.live === true,
    left: Number.isFinite(data.left) ? data.left : 0,
    total: Number.isFinite(data.total) ? data.total : 0,
    selln: Number.isFinite(data.selln) ? data.selln : 0,
    finish: Number.isFinite(data.finish) ? data.finish : 0,
    afk: data.afk === true,
    sell: text(data.sell),
    craft: text(data.craft),
    buy: text(data.buy),
    making: text(data.making),
    makingCount: Number.isFinite(data.makingCount) ? data.makingCount : 0,
    eta: Number.isFinite(data.eta) ? data.eta : 0,
    alert: Number.isFinite(data.alert) ? data.alert : 0,
    open: text(data.open),
    interact: text(data.interact),
    ready: data.ready === true || data.ready === "1" || data.ready === 1,
    bindingsOk: data.bindingsOk !== false,
    link: data.link === true,
    deReady: Number.isFinite(data.deReady) ? data.deReady : 0,
    deTotal: Number.isFinite(data.deTotal) ? data.deTotal : 0,
    deSlot: text(data.deSlot),
    boot: data.boot === true,
    eq: text(data.eq),
    steps,
  };
}

module.exports = { encodeCells, decodeCells, parseStatus };
