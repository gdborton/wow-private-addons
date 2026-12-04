"use strict";

function outputQty(recipe) {
  const qty = Number(recipe && recipe.outputQty);
  return qty >= 1 ? Math.floor(qty) : 1;
}

function recipeCanCraft(entry) {
  return !!(entry && entry.reagents && entry.reagents.length > 0);
}

function copyCounts(src) {
  const out = {};
  for (const [key, value] of Object.entries(src || {})) {
    out[Number(key) || key] = value;
  }
  return out;
}

/** Link whitelist recipes to the item ids they produce (name match when itemId missing). */
function resolveProducers(recipes, itemNames = {}) {
  const list = (recipes || []).map((recipe) => ({
    ...recipe,
    reagents: (recipe.reagents || []).map((pair) => [pair[0], pair[1] || 1]),
    outputQty: outputQty(recipe),
  }));
  const byItem = {};
  for (const entry of list) {
    if (entry.itemId) byItem[entry.itemId] = entry;
  }
  const reagentIds = new Set();
  for (const entry of list) {
    for (const [itemId] of entry.reagents) reagentIds.add(itemId);
  }
  for (const itemId of reagentIds) {
    if (byItem[itemId]) continue;
    const name = itemNames[itemId] || itemNames[String(itemId)];
    if (!name) continue;
    const needle = String(name).toLowerCase();
    for (const entry of list) {
      if (entry.itemId) continue;
      if (String(entry.name || "").toLowerCase() !== needle) continue;
      entry.itemId = itemId;
      byItem[itemId] = entry;
      break;
    }
  }
  return { recipes: list, byItem };
}

function craftableFromVirtual(recipe, virtual) {
  if (!recipeCanCraft(recipe)) return 0;
  let crafts = Infinity;
  for (const [itemId, needEachRaw] of recipe.reagents) {
    const needEach = needEachRaw < 1 ? 1 : needEachRaw;
    crafts = Math.min(crafts, Math.floor((virtual[itemId] || 0) / needEach));
  }
  if (!Number.isFinite(crafts) || crafts < 1) return 0;
  return crafts;
}

function applyCraft(recipe, count, virtual) {
  for (const [itemId, needEachRaw] of recipe.reagents) {
    const needEach = needEachRaw < 1 ? 1 : needEachRaw;
    virtual[itemId] = (virtual[itemId] || 0) - needEach * count;
  }
  if (recipe.itemId) {
    virtual[recipe.itemId] = (virtual[recipe.itemId] || 0) + outputQty(recipe) * count;
  }
}

/** Ingredient-first order: producers before consumers; unresolved ties by name. */
function orderRecipes(recipes, byItem) {
  const remaining = new Map(recipes.map((r) => [r.spell, r]));
  const ordered = [];
  const blocked = new Set();

  while (remaining.size > 0) {
    const ready = [];
    for (const entry of remaining.values()) {
      let waiting = false;
      for (const [itemId] of entry.reagents || []) {
        const producer = byItem[itemId];
        if (producer && remaining.has(producer.spell) && producer.spell !== entry.spell) {
          waiting = true;
          break;
        }
      }
      if (!waiting) ready.push(entry);
    }
    ready.sort((a, b) => String(a.name || "").localeCompare(String(b.name || "")));
    if (ready.length === 0) {
      const rest = [...remaining.values()].sort((a, b) =>
        String(a.name || "").localeCompare(String(b.name || ""))
      );
      for (const entry of rest) ordered.push(entry);
      break;
    }
    for (const entry of ready) {
      ordered.push(entry);
      remaining.delete(entry.spell);
      blocked.add(entry.spell);
    }
  }
  return ordered;
}

/**
 * Build ingredient-first craft steps for every craftable whitelist recipe.
 * Walks recipes in dependency order and crafts as many as virtual bags allow
 * at each step (so leftover stone becomes powder before dynamite runs).
 *
 * @param {{ bags: Record<number,number>, recipes: object[], itemNames?: Record<number,string> }} input
 */
function buildCraftPlan(input) {
  const bags = copyCounts(input.bags || {});
  const { recipes, byItem } = resolveProducers(input.recipes || [], input.itemNames || {});
  if (recipes.length === 0) return [];

  const virtual = copyCounts(bags);
  const steps = [];
  for (const recipe of orderRecipes(recipes, byItem)) {
    const count = craftableFromVirtual(recipe, virtual);
    if (count < 1) continue;
    applyCraft(recipe, count, virtual);
    steps.push({
      spell: recipe.spell,
      name: recipe.name || `Spell ${recipe.spell}`,
      count,
      itemId: recipe.itemId,
      recipe,
    });
  }
  return steps;
}

function formatEta(seconds) {
  seconds = Math.max(0, Math.floor((Number(seconds) || 0) + 0.5));
  if (seconds < 60) return `${seconds}s`;
  const mins = Math.floor(seconds / 60);
  const secs = seconds % 60;
  if (mins < 60) return secs === 0 ? `${mins}m` : `${mins}m ${secs}s`;
  const hours = Math.floor(mins / 60);
  const remMins = mins % 60;
  return remMins === 0 ? `${hours}h` : `${hours}h ${remMins}m`;
}

/**
 * Estimate wall time for a craft plan, including intermediate crafts.
 * @param {Array<{spell:number,count:number,name?:string}>} steps
 * @param {Record<number,number>} castSecBySpell seconds per craft
 * @param {number} defaultCast
 */
function estimatePlan(steps, castSecBySpell = {}, defaultCast = 2) {
  let totalSec = 0;
  let totalCrafts = 0;
  const items = (steps || []).map((step) => {
    const cast = Number(castSecBySpell[step.spell]) > 0
      ? Number(castSecBySpell[step.spell])
      : defaultCast;
    const count = Number(step.count) || 0;
    const seconds = count * cast;
    totalSec += seconds;
    totalCrafts += count;
    return {
      spell: step.spell,
      name: step.name,
      count,
      castSec: cast,
      seconds,
    };
  });
  return { totalSec, totalCrafts, items };
}

module.exports = {
  buildCraftPlan,
  resolveProducers,
  orderRecipes,
  craftableFromVirtual,
  formatEta,
  estimatePlan,
};
