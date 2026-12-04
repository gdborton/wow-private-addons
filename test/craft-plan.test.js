const test = require("node:test");
const assert = require("node:assert/strict");
const { buildCraftPlan, estimatePlan, formatEta } = require("../src/craft-plan");

// Classic engineering ids: stone / powder / wool / dynamite
const HEAVY_STONE = 2838;
const HEAVY_POWDER = 4377;
const WOOL_CLOTH = 2592;
const HEAVY_DYNAMITE = 4378;
const SPELL_POWDER = 3945;
const SPELL_DYNAMITE = 3946;

const ITEM_NAMES = {
  [HEAVY_STONE]: "Heavy Stone",
  [HEAVY_POWDER]: "Heavy Blasting Powder",
  [WOOL_CLOTH]: "Wool Cloth",
  [HEAVY_DYNAMITE]: "Heavy Dynamite",
};

function powderRecipe(overrides = {}) {
  return {
    spell: SPELL_POWDER,
    name: "Heavy Blasting Powder",
    itemId: HEAVY_POWDER,
    reagents: [[HEAVY_STONE, 1]],
    outputQty: 1,
    ...overrides,
  };
}

function dynamiteRecipe(overrides = {}) {
  return {
    spell: SPELL_DYNAMITE,
    name: "Heavy Dynamite",
    itemId: HEAVY_DYNAMITE,
    reagents: [
      [HEAVY_POWDER, 2],
      [WOOL_CLOTH, 1],
    ],
    outputQty: 1,
    ...overrides,
  };
}

test("plans heavy blasting powder before heavy dynamite from stone + wool", () => {
  const steps = buildCraftPlan({
    bags: { [HEAVY_STONE]: 10, [WOOL_CLOTH]: 5 },
    recipes: [powderRecipe(), dynamiteRecipe()],
    itemNames: ITEM_NAMES,
  });
  assert.deepEqual(
    steps.map((s) => [s.spell, s.count]),
    [
      [SPELL_POWDER, 10],
      [SPELL_DYNAMITE, 5],
    ]
  );
});

test("with stacked powder + leftover stone, still queues powder then dynamite", () => {
  // Live bug report: 780 powder, 8 stone, 418 wool — only dynamite was shown.
  const steps = buildCraftPlan({
    bags: { [HEAVY_STONE]: 8, [HEAVY_POWDER]: 780, [WOOL_CLOTH]: 418 },
    recipes: [dynamiteRecipe(), powderRecipe()],
    itemNames: ITEM_NAMES,
  });
  assert.deepEqual(
    steps.map((s) => [s.spell, s.name, s.count]),
    [
      [SPELL_POWDER, "Heavy Blasting Powder", 8],
      [SPELL_DYNAMITE, "Heavy Dynamite", 394],
    ]
  );
});

test("crafts extra powder from leftover stone when some powder is already bagged", () => {
  const steps = buildCraftPlan({
    bags: { [HEAVY_STONE]: 4, [HEAVY_POWDER]: 2, [WOOL_CLOTH]: 5 },
    recipes: [powderRecipe(), dynamiteRecipe()],
    itemNames: ITEM_NAMES,
  });
  assert.deepEqual(
    steps.map((s) => [s.spell, s.count]),
    [
      [SPELL_POWDER, 4],
      [SPELL_DYNAMITE, 3],
    ]
  );
});

test("still queues powder first when powder recipe is missing itemId", () => {
  const steps = buildCraftPlan({
    bags: { [HEAVY_STONE]: 6, [WOOL_CLOTH]: 3 },
    recipes: [powderRecipe({ itemId: undefined }), dynamiteRecipe()],
    itemNames: ITEM_NAMES,
  });
  assert.deepEqual(
    steps.map((s) => [s.spell, s.name, s.count]),
    [
      [SPELL_POWDER, "Heavy Blasting Powder", 6],
      [SPELL_DYNAMITE, "Heavy Dynamite", 3],
    ]
  );
});

test("whitelisted powder still crafts from leftover stone even if wool is the bottleneck", () => {
  const steps = buildCraftPlan({
    bags: { [HEAVY_STONE]: 10, [HEAVY_POWDER]: 2, [WOOL_CLOTH]: 1 },
    recipes: [powderRecipe(), dynamiteRecipe()],
    itemNames: ITEM_NAMES,
  });
  assert.deepEqual(
    steps.map((s) => [s.spell, s.count]),
    [
      [SPELL_POWDER, 10],
      [SPELL_DYNAMITE, 1],
    ]
  );
});

test("overall ETA includes intermediate powder and downstream dynamite", () => {
  const steps = buildCraftPlan({
    bags: { [HEAVY_STONE]: 8, [HEAVY_POWDER]: 780, [WOOL_CLOTH]: 418 },
    recipes: [powderRecipe(), dynamiteRecipe()],
    itemNames: ITEM_NAMES,
  });
  const estimate = estimatePlan(steps, {
    [SPELL_POWDER]: 1.5,
    [SPELL_DYNAMITE]: 5.0,
  });
  assert.equal(estimate.totalCrafts, 8 + 394);
  assert.equal(estimate.items[0].seconds, 8 * 1.5);
  assert.equal(estimate.items[1].seconds, 394 * 5);
  assert.equal(estimate.totalSec, 8 * 1.5 + 394 * 5);
  assert.equal(formatEta(estimate.totalSec), "33m 2s");
});

test("formatEta covers seconds minutes and hours", () => {
  assert.equal(formatEta(9), "9s");
  assert.equal(formatEta(60), "1m");
  assert.equal(formatEta(75), "1m 15s");
  assert.equal(formatEta(3600), "1h");
  assert.equal(formatEta(3660), "1h 1m");
});
