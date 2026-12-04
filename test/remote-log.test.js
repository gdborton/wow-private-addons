const test = require("node:test");
const assert = require("node:assert/strict");
const { parseStateLine } = require("../src/remote-log");

test("parses a chat-log status line", () => {
  const line =
    '11/11 17:05:32.123  VENDORARB_STATE {"action":"craft","detail":"Roast Raptor x12","hint":"Stop at Roast Raptor x340 left","urgent":false,"crafting":true,"jobs":"Carrion Surprise x50; Roast Raptor x400"}';
  assert.deepEqual(parseStateLine(line), {
    action: "craft",
    detail: "Roast Raptor x12",
    hint: "Stop at Roast Raptor x340 left",
    urgent: false,
    crafting: true,
    jobs: "Carrion Surprise x50; Roast Raptor x400",
  });
});

test("ignores ordinary chat", () => {
  assert.equal(parseStateLine("11/11 17:05:32.123  You receive loot."), null);
});
