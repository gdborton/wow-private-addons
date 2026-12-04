const test = require("node:test");
const assert = require("node:assert/strict");
const { encodeCells, decodeCells, parseStatus } = require("../src/status-strip");

test("round-trips a craft status through the pixel cells", () => {
  const payload =
    '{"action":"craft","detail":"Roast Raptor x12","hint":"Stop at Roast Raptor x340 left","urgent":false,"crafting":true,"left":450,"sell":"Roast Raptor x20","craft":"Carrion Surprise x50; Roast Raptor x400","buy":"Hot Spices x10"}';
  const back = decodeCells(encodeCells(7, payload));
  assert.equal(back, payload);
  assert.deepEqual(parseStatus(back), {
    action: "craft",
    detail: "Roast Raptor x12",
    hint: "Stop at Roast Raptor x340 left",
    urgent: false,
    crafting: true,
    left: 450,
    finish: 0,
    afk: false,
    sell: "Roast Raptor x20",
    craft: "Carrion Surprise x50; Roast Raptor x400",
    buy: "Hot Spices x10",
    making: "",
    makingCount: 0,
    eta: 0,
    alert: 0,
    open: "",
    interact: "",
    ready: false,
    bindingsOk: true,
    link: false,
    deReady: 0,
    deTotal: 0,
    deSlot: "",
    boot: false,
    eq: "",
  });
});

test("reads a ready interact state as F1", () => {
  const game = parseStatus(
    '{"action":"open","detail":"Interact with Ronald Burch","hint":"","urgent":false,"crafting":false,"afk":false,"left":0,"finish":0,"sell":"","craft":"","buy":"","making":"","makingCount":0,"eta":0,"alert":0,"open":"Ronald Burch","interact":"F1","ready":"1"}'
  );
  assert.equal(game.action, "open");
  assert.equal(game.open, "Ronald Burch");
  assert.equal(game.interact, "F1");
  assert.equal(game.ready, true);
});

test("rejects a strip that does not start with the magic colors", () => {
  assert.equal(decodeCells([0, 1, 2, 3, 4, 5, 6, 7]), null);
});
