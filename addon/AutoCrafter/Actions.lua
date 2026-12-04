-- Whitelist craft queue + vendor sell. Frame names stay VendorArb* so the
-- account macro is unchanged: /click VendorArbStepButton LeftButton

AutoCrafter = AutoCrafter or {}
VendorArb = AutoCrafter

local function EnsureDB()
  AutoCrafterDB = AutoCrafterDB or {}
  if not AutoCrafterDB._migrated and type(VendorArbDB) == "table" then
    for _, key in ipairs({ "craftWhitelist", "sellWhitelist", "suggestPoint", "showLink", "debugLog", "knownRecipes" }) do
      if AutoCrafterDB[key] == nil and VendorArbDB[key] ~= nil then
        AutoCrafterDB[key] = VendorArbDB[key]
      end
    end
    AutoCrafterDB._migrated = true
  end
  if type(AutoCrafterDB.knownRecipes) ~= "table" then
    AutoCrafterDB.knownRecipes = {}
  end
  return AutoCrafterDB
end

function VendorArb.LogClick() end

function VendorArb.KeepOffscreen(frame)
  if not frame then return end
  frame:SetSize(1, 1)
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -8, 8)
  frame:EnableMouse(false)
  if frame.SetMouseClickEnabled then frame:SetMouseClickEnabled(false) end
  if frame.SetMouseMotionEnabled then frame:SetMouseMotionEnabled(false) end
  if frame.SetPropagateMouseClicks then frame:SetPropagateMouseClicks(false) end
  if frame.SetHitRectInsets then frame:SetHitRectInsets(100000, 100000, 100000, 100000) end
  frame:SetFrameStrata("BACKGROUND")
  frame:SetFrameLevel(0)
  if frame.SetToplevel then frame:SetToplevel(false) end
end

local COL = {
  bg = { 0.06, 0.07, 0.09, 0.96 },
  border = { 0.35, 0.37, 0.42, 1 },
  accent = { 1.00, 0.68, 0.26, 1 },
  title = { 1.00, 0.92, 0.55, 1 },
  body = { 0.78, 0.84, 0.88, 1 },
  dim = { 0.50, 0.53, 0.58, 1 },
  sky = { 0.075, 0.106, 0.2, 1 },
  urgent = { 0.92, 0.38, 0.38, 1 },
  tabOnBg = { 0.18, 0.14, 0.08, 1 },
  tabOffBg = { 0.12, 0.13, 0.16, 1 },
  tabOn = { 1.00, 0.78, 0.35, 1 },
  tabOff = { 0.62, 0.65, 0.70, 1 },
  rowA = { 1, 1, 1, 0.03 },
  rowB = { 1, 1, 1, 0.055 },
  rowHover = { 1.00, 0.68, 0.26, 0.14 },
  ready = { 0.40, 0.88, 0.50, 1 },
  progress = { 0.52, 0.34, 0.12, 0.92 },
  progressActive = { 0.22, 0.48, 0.30, 0.92 },
  progressDone = { 0.22, 0.36, 0.26, 0.9 },
}

local CRAFT_IDLE_TIMEOUT = 2.5
-- Keep "crafting" true briefly between sequential casts so Stop / remote live
-- do not flicker off in the gap before the next DoTradeSkill starts.
local CRAFT_END_GRACE = 1.0
local DEFAULT_CAST_SEC = 2.0
local CAST_GAP_SEC = 0.15
local crafting = false
local craftQueue = {}
local craftProgress = nil
local craftPulse = { active = false, spell = nil, lastActivity = 0, castStarted = nil }
local lastCraftEndAt = 0
local craftTickFrame
local craftTickAccum = 0
local merchantOpen = false
local bagCounts
local actionButtons
local actionFrame
local queuePane
local settingsPane
local settingsContent
local vendorFrame
local listPanes = {}
local activeTab = "queue"
local settingsKind = "craft"
local frameStayOpen = false
local TAB_ORDER = { "queue", "settings" }
local TAB_LABEL = { queue = "Queue", settings = "Settings" }
local SETTINGS_ORDER = { "craft", "sell" }
local SETTINGS_LABEL = { craft = "Crafting", sell = "Selling" }
local LIST_VISIBLE = 12
local LIST_ROW_H = 22
local FRAME_W = 360
-- List pane: whitelist/search + note + rows. Settings adds section tabs + dump button.
local LIST_H = 24 + 28 + 26 + LIST_VISIBLE * LIST_ROW_H + 16
local SETTINGS_CHROME_H = 24 + 32
local BODY_H = SETTINGS_CHROME_H + LIST_H
local FRAME_H = 60 + BODY_H
local SUBTAB_ORDER = { "whitelist", "search" }
local SUBTAB_LABEL = { whitelist = "Whitelist", search = "Search" }
local debugDumpFrame
local shownSell = {}
local shownCraft = {}
local craftStepsFrame
local paintingActions = false
local repaintActions = false

local function CraftWhitelist()
  local db = EnsureDB()
  if type(db.craftWhitelist) ~= "table" then db.craftWhitelist = {} end
  return db.craftWhitelist
end

local function SellWhitelist()
  local db = EnsureDB()
  if type(db.sellWhitelist) ~= "table" then db.sellWhitelist = {} end
  return db.sellWhitelist
end

local function CraftWhitelisted(spell)
  return spell and CraftWhitelist()[tostring(spell)] and true or false
end

local function SellWhitelisted(itemId)
  return itemId and SellWhitelist()[tostring(itemId)] and true or false
end

local function SetCraftWhitelisted(spell, name, on)
  if not spell then return end
  local list = CraftWhitelist()
  local key = tostring(spell)
  if on then list[key] = name or true else list[key] = nil end
end

local function SetSellWhitelisted(itemId, name, on)
  if not itemId then return end
  local list = SellWhitelist()
  local key = tostring(itemId)
  if on then list[key] = name or true else list[key] = nil end
end

local function SpellKnown(spell)
  if not spell then return false end
  if IsPlayerSpell and IsPlayerSpell(spell) then return true end
  if IsSpellKnown and IsSpellKnown(spell) then return true end
  -- Profession recipes often are not player spells; trust a scanned knownRecipes entry.
  local known = EnsureDB().knownRecipes[tostring(spell)]
  if type(known) == "table" and (known.name or (known.reagents and #known.reagents > 0)) then
    return true
  end
  return false
end

local function ItemName(itemId)
  if not itemId then return "?" end
  if C_Item and C_Item.GetItemNameByID then
    local name = C_Item.GetItemNameByID(itemId)
    if name and name ~= "" then return name end
  end
  if GetItemInfo then
    local name = GetItemInfo(itemId)
    if name and name ~= "" then return name end
  end
  local listed = SellWhitelist()[tostring(itemId)]
  if type(listed) == "string" then return listed end
  return "Item " .. tostring(itemId)
end

local function BagSlotCount(bag)
  local slotsFn = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  if not slotsFn then return 0 end
  local ok, n = pcall(slotsFn, bag)
  if not ok then return 0 end
  return tonumber(n) or 0
end

-- Backpack + equipped bags + reagent bag (Forever/retail). Never walk bank bags.
local function PlayerBagIds()
  local bags, seen = {}, {}
  local function add(bag)
    bag = tonumber(bag)
    if bag == nil or seen[bag] then return end
    if BagSlotCount(bag) < 1 then return end
    seen[bag] = true
    bags[#bags + 1] = bag
  end

  local numBags = NUM_BAG_SLOTS or 4
  if Constants and Constants.InventoryConstants and Constants.InventoryConstants.NumBagSlots then
    numBags = Constants.InventoryConstants.NumBagSlots
  end
  for bag = 0, numBags do add(bag) end

  local reagentSlots = NUM_REAGENTBAG_SLOTS or 0
  if Constants and Constants.InventoryConstants and Constants.InventoryConstants.NumReagentBagSlots then
    reagentSlots = Constants.InventoryConstants.NumReagentBagSlots
  end
  if reagentSlots > 0 then
    for i = 1, reagentSlots do add(numBags + i) end
  end

  if Enum and Enum.BagIndex then
    if Enum.BagIndex.ReagentBag ~= nil then add(Enum.BagIndex.ReagentBag) end
    if Enum.BagIndex.Bag_5 ~= nil then add(Enum.BagIndex.Bag_5) end
  end
  if REAGENTBAG_CONTAINER ~= nil then add(REAGENTBAG_CONTAINER) end

  -- Forever may expose a reagent bag with slots even when the constants are 0.
  if reagentSlots < 1 then
    for bag = numBags + 1, numBags + 2 do
      if BagSlotCount(bag) > 0 then add(bag) end
    end
  end

  table.sort(bags)
  return bags
end

local function EachBag(fn)
  for _, bag in ipairs(PlayerBagIds()) do fn(bag) end
end

local function SlotInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local results = { pcall(C_Container.GetContainerItemInfo, bag, slot) }
    if results[1] then
      local info = results[2]
      if type(info) == "table" then
        local itemId = info.itemID or info.itemId
        if not itemId and type(info.hyperlink) == "string" then
          itemId = tonumber(info.hyperlink:match("item:(%d+)"))
        end
        return tonumber(itemId) or itemId, info.stackCount or info.stack or 1, info.isLocked
      end
      -- Some clients return classic-style multiple values after the ok flag.
      local icon, qty, locked, _, _, _, link, _, _, itemId = results[2], results[3], results[4], results[5], results[6], results[7], results[8], results[9], results[10], results[11]
      if not itemId and type(link) == "string" then
        itemId = tonumber(link:match("item:(%d+)"))
      end
      if itemId then return tonumber(itemId) or itemId, qty or 1, locked end
    end
  end
  if GetContainerItemInfo then
    local icon, qty, locked, _, _, _, link, _, _, itemId = GetContainerItemInfo(bag, slot)
    if not itemId and type(link) == "string" then
      itemId = tonumber(link:match("item:(%d+)"))
    end
    if not itemId and GetContainerItemID then
      itemId = GetContainerItemID(bag, slot)
    end
    if not itemId and C_Container and C_Container.GetContainerItemID then
      local ok, id = pcall(C_Container.GetContainerItemID, bag, slot)
      if ok then itemId = id end
    end
    if itemId then return tonumber(itemId) or itemId, qty or 1, locked end
  end
  if C_Container and C_Container.GetContainerItemID then
    local ok, itemId = pcall(C_Container.GetContainerItemID, bag, slot)
    if ok and itemId then
      local qty = 1
      if C_Container.GetContainerItemStackCount then
        local qok, stack = pcall(C_Container.GetContainerItemStackCount, bag, slot)
        if qok and tonumber(stack) then qty = tonumber(stack) end
      end
      return tonumber(itemId) or itemId, qty, false
    end
  end
end

local function ApiItemCount(itemId)
  if C_Item and C_Item.GetItemCount then
    local ok, count = pcall(C_Item.GetItemCount, itemId, false, false, false)
    if ok and type(count) == "number" then return count end
    ok, count = pcall(C_Item.GetItemCount, itemId)
    if ok and type(count) == "number" then return count end
  end
  if GetItemCount then
    local ok, count = pcall(GetItemCount, itemId)
    if ok and type(count) == "number" then return count end
  end
  return nil
end

local function RefreshBags()
  bagCounts = {}
  EachBag(function(bag)
    for slot = 1, BagSlotCount(bag) do
      local id, qty = SlotInfo(bag, slot)
      id = tonumber(id) or id
      if id then bagCounts[id] = (bagCounts[id] or 0) + (tonumber(qty) or 0) end
    end
  end)
  return bagCounts
end

local function ItemCount(itemId)
  itemId = tonumber(itemId) or itemId
  if not itemId then return 0 end
  local apiCount = ApiItemCount(itemId)
  if not bagCounts then RefreshBags() end
  local scanned = bagCounts[itemId] or bagCounts[tostring(itemId)] or 0
  -- Prefer the larger of scan vs API so reagent-bag items are not missed.
  if apiCount and apiCount > scanned then return apiCount end
  return scanned
end

local function MerchantShown()
  if merchantOpen then return true end
  if MerchantFrame and (MerchantFrame:IsShown() or (MerchantFrame.IsVisible and MerchantFrame:IsVisible())) then
    return true
  end
  -- Forever sometimes misses MERCHANT_SHOW after reload / UI quirks.
  if GetMerchantNumItems then
    local n = GetMerchantNumItems()
    if type(n) == "number" and n > 0 then return true end
  end
  return false
end

local function SpellCastSeconds(spell)
  if not spell then return DEFAULT_CAST_SEC end
  if C_Spell and C_Spell.GetSpellInfo then
    local ok, info = pcall(C_Spell.GetSpellInfo, spell)
    if ok and type(info) == "table" then
      local ms = tonumber(info.castTime or info.castingTime)
      if ms and ms > 0 then return ms / 1000 end
    end
  end
  if GetSpellInfo then
    -- Classic: name, rank, icon, castTime(ms), minRange, maxRange
    local _, _, _, castTime = GetSpellInfo(spell)
    castTime = tonumber(castTime)
    if castTime and castTime > 0 then return castTime / 1000 end
  end
  return DEFAULT_CAST_SEC
end

local function NormalizeReagents(reagents)
  local out = {}
  if type(reagents) ~= "table" then return out end
  local function push(itemId, need)
    itemId = tonumber(itemId)
    need = tonumber(need) or 1
    if not itemId then return end
    if need < 1 then need = 1 end
    out[#out + 1] = { itemId, need }
  end
  if reagents[1] ~= nil or reagents["1"] ~= nil then
    local i = 1
    while true do
      local reagent = reagents[i] or reagents[tostring(i)]
      if type(reagent) ~= "table" then break end
      push(
        reagent[1] or reagent["1"] or reagent.itemId or reagent.itemID or reagent.id,
        reagent[2] or reagent["2"] or reagent.count or reagent.quantity or reagent.num or 1
      )
      i = i + 1
    end
  end
  if #out == 0 then
    for key, value in pairs(reagents) do
      local itemId = tonumber(key)
      if itemId and (type(value) == "number" or tonumber(value)) then
        push(itemId, value)
      end
    end
  end
  return out
end

local function RememberRecipe(entry)
  if not entry or not entry.spell then return end
  local db = EnsureDB()
  local outputQty = tonumber(entry.outputQty) or 1
  if outputQty < 1 then outputQty = 1 end
  local castSec = tonumber(entry.castSec)
  if not castSec or castSec <= 0 then
    castSec = SpellCastSeconds(entry.spell)
  end
  local reagents = NormalizeReagents(entry.reagents)
  local prev = db.knownRecipes[tostring(entry.spell)]
  local prevReagents = NormalizeReagents(prev and prev.reagents)
  -- Keep prior reagents if this write would blank a known recipe.
  if #reagents == 0 and #prevReagents > 0 then
    reagents = prevReagents
  end
  db.knownRecipes[tostring(entry.spell)] = {
    spell = entry.spell,
    name = entry.name or (prev and prev.name),
    itemId = entry.itemId or (prev and prev.itemId),
    reagents = reagents,
    outputQty = outputQty,
    castSec = castSec,
    profession = entry.profession or (prev and prev.profession),
  }
end

local function RecipeCastSeconds(recipeOrSpell)
  local spell = recipeOrSpell
  local recipe = nil
  if type(recipeOrSpell) == "table" then
    recipe = recipeOrSpell
    spell = recipe.spell
    if tonumber(recipe.castSec) and recipe.castSec > 0 then
      return recipe.castSec + CAST_GAP_SEC
    end
  end
  local known = spell and EnsureDB().knownRecipes[tostring(spell)]
  if known and tonumber(known.castSec) and known.castSec > 0 then
    return known.castSec + CAST_GAP_SEC
  end
  return SpellCastSeconds(spell) + CAST_GAP_SEC
end

local function FormatEta(seconds)
  seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
  if seconds < 60 then return seconds .. "s" end
  local mins = math.floor(seconds / 60)
  local secs = seconds % 60
  if mins < 60 then
    if secs == 0 then return mins .. "m" end
    return mins .. "m " .. secs .. "s"
  end
  local hours = math.floor(mins / 60)
  mins = mins % 60
  if mins == 0 then return hours .. "h" end
  return hours .. "h " .. mins .. "m"
end

local function LearnCastSeconds(spell, seconds)
  seconds = tonumber(seconds)
  if not spell or not seconds or seconds <= 0.05 or seconds > 60 then return end
  local known = EnsureDB().knownRecipes[tostring(spell)]
  if type(known) ~= "table" then return end
  -- Prefer measured cast times; smooth slightly if we already have one.
  if known.castSec and known.castSec > 0 then
    known.castSec = (known.castSec * 0.7) + (seconds * 0.3)
  else
    known.castSec = seconds
  end
end

local function RecipeSchematicParts(recipeId)
  local reagents = {}
  local outputQty, outputItemId = 1, nil
  if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then
    return reagents, outputQty, outputItemId
  end
  local ok, schematic = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeId, false)
  if not ok or type(schematic) ~= "table" then return reagents, outputQty, outputItemId end
  outputItemId = schematic.outputItemID or schematic.outputItemId
  local qMin = tonumber(schematic.quantityMin) or 1
  local qMax = tonumber(schematic.quantityMax) or qMin
  outputQty = math.max(1, math.floor((qMin + qMax) / 2))
  local slots = schematic.reagentSlotSchematics or {}
  local function takeSlot(slot)
    local need = tonumber(slot.quantityRequired or slot.numRequired or 1) or 1
    if need <= 0 then return end
    local choice = slot.reagents and slot.reagents[1]
    local itemId = choice and (choice.itemID or choice.itemId)
    if not itemId and slot.reagentItemID then itemId = slot.reagentItemID end
    if not itemId and slot.itemID then itemId = slot.itemID end
    itemId = tonumber(itemId)
    if itemId then reagents[#reagents + 1] = { itemId, need } end
  end
  local basicEnum = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
  local slotted = 0
  for _, slot in ipairs(slots) do
    local need = tonumber(slot.quantityRequired or slot.numRequired or 1) or 1
    if need > 0 then slotted = slotted + 1 end
    local basic = slot.reagentType == 1
      or slot.reagentType == 0
      or (basicEnum ~= nil and slot.reagentType == basicEnum)
      or slot.dataSlotType == 1
      or slot.reagentType == nil
    if basic then takeSlot(slot) end
  end
  -- Forever / clients may tag basic mats differently — take any item slot.
  -- Clear in place: takeSlot closes over `reagents`, so `reagents = {}` would
  -- leave writes on the old table and return an empty list.
  if #reagents == 0 or (#slots > 0 and #reagents < slotted) then
    for i = #reagents, 1, -1 do reagents[i] = nil end
    for _, slot in ipairs(slots) do takeSlot(slot) end
  end
  return reagents, outputQty, outputItemId
end

local function ScanOpenProfession()
  local profession
  if C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo then
    local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
    if ok and type(info) == "table" then profession = info.professionName or info.name end
  end
  if C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs then
    local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if ok and type(ids) == "table" then
      for _, recipeId in ipairs(ids) do
        local info
        if C_TradeSkillUI.GetRecipeInfo then
          local iok, value = pcall(C_TradeSkillUI.GetRecipeInfo, recipeId)
          if iok then info = value end
        end
        local name = info and (info.name or info.recipeName)
        local learned = not info or info.learned ~= false
        if learned and name then
          local reagents, outputQty, schematicItemId = RecipeSchematicParts(recipeId)
          local itemId = schematicItemId
          if not itemId and C_TradeSkillUI.GetRecipeItemLink then
            local lok, link = pcall(C_TradeSkillUI.GetRecipeItemLink, recipeId)
            if lok and type(link) == "string" then
              itemId = tonumber(link:match("item:(%d+)"))
            end
          end
          RememberRecipe({
            spell = recipeId,
            name = name,
            itemId = itemId,
            reagents = reagents,
            outputQty = outputQty,
            castSec = SpellCastSeconds(recipeId),
            profession = profession,
          })
        end
      end
      return
    end
  end
  if GetNumTradeSkills and GetTradeSkillInfo then
    for index = 1, GetNumTradeSkills() or 0 do
      local name, kind = GetTradeSkillInfo(index)
      if kind ~= "header" and name then
        local spell
        if GetTradeSkillRecipeLink then
          local link = GetTradeSkillRecipeLink(index)
          spell = link and (tonumber(link:match("spell:(%d+)")) or tonumber(link:match("enchant:(%d+)")))
        end
        local itemId
        if GetTradeSkillItemLink then
          local link = GetTradeSkillItemLink(index)
          itemId = link and tonumber(link:match("item:(%d+)"))
        end
        local reagents = {}
        if GetTradeSkillNumReagents then
          for r = 1, GetTradeSkillNumReagents(index) or 0 do
            local _, _, count = GetTradeSkillReagentInfo(index, r)
            local link = GetTradeSkillReagentItemLink and GetTradeSkillReagentItemLink(index, r)
            local id = link and tonumber(link:match("item:(%d+)"))
            if id and (count or 0) > 0 then reagents[#reagents + 1] = { id, count } end
          end
        end
        local outputQty = 1
        if GetTradeSkillNumMade then
          local lo, hi = GetTradeSkillNumMade(index)
          lo = tonumber(lo) or 1
          hi = tonumber(hi) or lo
          outputQty = math.max(1, math.floor((lo + hi) / 2))
        end
        if spell then
          RememberRecipe({
            spell = spell,
            name = name,
            itemId = itemId,
            reagents = reagents,
            outputQty = outputQty,
            castSec = SpellCastSeconds(spell),
            profession = profession or GetTradeSkillLine and GetTradeSkillLine() or nil,
          })
        end
      end
    end
  end
end

local function KnownRecipes()
  local list = {}
  for _, entry in pairs(EnsureDB().knownRecipes) do
    list[#list + 1] = entry
  end
  table.sort(list, function(a, b) return (a.name or "") < (b.name or "") end)
  return list
end

local function CraftCatalog()
  local list = {}
  local seen = {}
  for _, entry in ipairs(KnownRecipes()) do
    seen[entry.spell] = true
    list[#list + 1] = {
      spell = entry.spell,
      name = entry.name,
      profession = entry.profession,
      itemId = entry.itemId,
      known = SpellKnown(entry.spell),
    }
  end
  for key, name in pairs(CraftWhitelist()) do
    local spell = tonumber(key)
    if spell and not seen[spell] then
      list[#list + 1] = {
        spell = spell,
        name = type(name) == "string" and name or ("Spell " .. key),
        known = SpellKnown(spell),
      }
    end
  end
  table.sort(list, function(a, b) return (a.name or "") < (b.name or "") end)
  return list
end

local function SellCatalog()
  local list = {}
  local seen = {}
  RefreshBags()
  for itemId, qty in pairs(bagCounts or {}) do
    if qty > 0 then
      seen[itemId] = true
      list[#list + 1] = { itemId = itemId, name = ItemName(itemId), qty = qty }
    end
  end
  for key, name in pairs(SellWhitelist()) do
    local itemId = tonumber(key)
    if itemId and not seen[itemId] then
      list[#list + 1] = {
        itemId = itemId,
        name = type(name) == "string" and name or ItemName(itemId),
        qty = 0,
      }
    end
  end
  table.sort(list, function(a, b) return (a.name or "") < (b.name or "") end)
  return list
end

local function OutputQty(recipe)
  local qty = recipe and tonumber(recipe.outputQty) or 1
  if not qty or qty < 1 then return 1 end
  return qty
end

local function CraftableCount(recipe)
  if not recipe or not recipe.spell then return 0 end
  local reagents = NormalizeReagents(recipe.reagents)
  if #reagents == 0 then
    -- Open the profession so reagents get scanned before auto-crafting.
    return 0
  end
  local crafts = math.huge
  for _, reagent in ipairs(reagents) do
    local itemId, need = reagent[1], reagent[2] or 1
    if need < 1 then need = 1 end
    crafts = math.min(crafts, math.floor(ItemCount(itemId) / need))
  end
  if crafts == math.huge or crafts < 1 then return 0 end
  return crafts
end

local function CopyCounts(src)
  local out = {}
  for key, value in pairs(src or {}) do
    local id = tonumber(key) or key
    out[id] = (out[id] or 0) + (tonumber(value) or 0)
  end
  return out
end

local function FreeBagSlots()
  local free = 0
  local freeFn = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
  local slotsFn = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  EachBag(function(bag)
    if freeFn then
      local ok, slots = pcall(freeFn, bag)
      if ok and type(slots) == "number" then
        free = free + slots
      elseif ok and type(slots) == "table" then
        free = free + (tonumber(slots.freeSlots or slots[1]) or 0)
      end
    elseif slotsFn then
      for slot = 1, slotsFn(bag) or 0 do
        local itemId = SlotInfo(bag, slot)
        if not itemId then free = free + 1 end
      end
    end
  end)
  return free
end

local function BagsFull()
  return FreeBagSlots() < 1
end

local function RecipeCanCraft(entry)
  return entry and #NormalizeReagents(entry.reagents) > 0
end

-- When a scanned recipe is missing itemId, match its name to a reagent used by
-- another whitelist recipe (e.g. "Heavy Blasting Powder" → item 4377).
local function ResolveProducerIndex(recipes)
  local byItem = {}
  for _, entry in ipairs(recipes) do
    if entry.itemId then byItem[entry.itemId] = entry end
  end
  local reagentIds = {}
  for _, entry in ipairs(recipes) do
    for _, reagent in ipairs(NormalizeReagents(entry.reagents)) do
      reagentIds[reagent[1]] = true
    end
  end
  for itemId in pairs(reagentIds) do
    if not byItem[itemId] then
      local name = ItemName(itemId)
      local needle = name and tostring(name):lower() or ""
      if needle ~= "" and needle ~= ("item " .. tostring(itemId)) then
        for _, entry in ipairs(recipes) do
          if not entry.itemId and entry.name and tostring(entry.name):lower() == needle then
            entry.itemId = itemId
            byItem[itemId] = entry
            local known = EnsureDB().knownRecipes[tostring(entry.spell)]
            if type(known) == "table" then known.itemId = itemId end
            break
          end
        end
      end
    end
  end
  return byItem
end

-- Classic trade-skill window fallback when schematic APIs return nothing.
local function ClassicRecipeParts(spell)
  local reagents, outputQty, itemId = {}, 1, nil
  if not (GetNumTradeSkills and GetTradeSkillRecipeLink) then
    return reagents, outputQty, itemId
  end
  for index = 1, GetNumTradeSkills() or 0 do
    local link = GetTradeSkillRecipeLink(index)
    local id = link and (tonumber(link:match("spell:(%d+)")) or tonumber(link:match("enchant:(%d+)")))
    if id == spell then
      if GetTradeSkillItemLink then
        local itemLink = GetTradeSkillItemLink(index)
        itemId = itemLink and tonumber(itemLink:match("item:(%d+)"))
      end
      if GetTradeSkillNumMade then
        local lo, hi = GetTradeSkillNumMade(index)
        lo = tonumber(lo) or 1
        hi = tonumber(hi) or lo
        outputQty = math.max(1, math.floor((lo + hi) / 2))
      end
      if GetTradeSkillNumReagents then
        for r = 1, GetTradeSkillNumReagents(index) or 0 do
          local _, _, count = GetTradeSkillReagentInfo(index, r)
          local rlink = GetTradeSkillReagentItemLink and GetTradeSkillReagentItemLink(index, r)
          local rid = rlink and tonumber(rlink:match("item:(%d+)"))
          if rid and (count or 0) > 0 then reagents[#reagents + 1] = { rid, count } end
        end
      end
      break
    end
  end
  return reagents, outputQty, itemId
end

-- Seed reagents when SavedVariables / client scan left a whitelist recipe empty.
local CLASSIC_RECIPE_FALLBACK = {
  [3945] = {
    name = "Heavy Blasting Powder",
    itemId = 4377,
    reagents = { { 2838, 1 } },
    outputQty = 1,
  },
  [3946] = {
    name = "Heavy Dynamite",
    itemId = 4378,
    reagents = { { 4377, 2 }, { 2592, 1 } },
    outputQty = 1,
  },
}

local function ApplyClassicFallback(entry)
  if not entry or not entry.spell then return entry end
  if #NormalizeReagents(entry.reagents) > 0 then return entry end
  local fallback = CLASSIC_RECIPE_FALLBACK[tonumber(entry.spell) or entry.spell]
  if not fallback then return entry end
  entry.reagents = NormalizeReagents(fallback.reagents)
  entry.itemId = entry.itemId or fallback.itemId
  entry.outputQty = entry.outputQty or fallback.outputQty or 1
  if not entry.name or entry.name == ("Spell " .. tostring(entry.spell)) then
    entry.name = fallback.name
  end
  return entry
end

local function RefreshRecipeFromClient(entry)
  if not entry or not entry.spell then return entry end
  entry.reagents = NormalizeReagents(entry.reagents)
  local reagents, outputQty, itemId = RecipeSchematicParts(entry.spell)
  reagents = NormalizeReagents(reagents)
  if #reagents == 0 then
    local creagents, cqty, citem = ClassicRecipeParts(entry.spell)
    reagents = NormalizeReagents(creagents)
    outputQty = cqty or outputQty
    itemId = itemId or citem
  end
  if #reagents == 0 and C_TradeSkillUI and C_TradeSkillUI.GetRecipeItemLink then
    local ok, link = pcall(C_TradeSkillUI.GetRecipeItemLink, entry.spell)
    if ok and type(link) == "string" then
      itemId = itemId or tonumber(link:match("item:(%d+)"))
    end
  end
  -- Never replace a good reagent list with an empty client miss.
  if #reagents > 0 then
    entry.reagents = reagents
    entry.outputQty = outputQty or entry.outputQty or 1
  end
  if itemId then entry.itemId = tonumber(itemId) or itemId end
  ApplyClassicFallback(entry)
  if RecipeCanCraft(entry) then
    RememberRecipe({
      spell = entry.spell,
      name = entry.name,
      itemId = entry.itemId,
      reagents = entry.reagents,
      outputQty = entry.outputQty or 1,
      castSec = entry.castSec,
      profession = entry.profession,
    })
  end
  return entry
end

local function RecipeEntryFromKnown(spell, recipe, listedName)
  local entry = {
    spell = (recipe and recipe.spell) or spell,
    name = (recipe and recipe.name)
      or listedName
      or ("Spell " .. tostring(spell)),
    itemId = recipe and recipe.itemId,
    reagents = NormalizeReagents(recipe and recipe.reagents),
    outputQty = OutputQty(recipe),
    castSec = (recipe and tonumber(recipe.castSec)) or SpellCastSeconds(spell),
    profession = recipe and recipe.profession,
  }
  RefreshRecipeFromClient(entry)
  return entry
end

local function WhitelistRecipeIndex()
  local known = EnsureDB().knownRecipes
  local recipes = {}
  local seen = {}
  for key, listed in pairs(CraftWhitelist()) do
    local spell = tonumber(key)
    if spell and not seen[spell] then
      local recipe = known[tostring(spell)] or known[spell]
      local listedName = type(listed) == "string" and listed or nil
      recipes[#recipes + 1] = RecipeEntryFromKnown(spell, recipe, listedName)
      seen[spell] = true
    end
  end
  -- Also queue known producers for reagents of whitelist crafts (stone → powder → dynamite).
  local changed = true
  while changed do
    changed = false
    local needItems = {}
    for _, entry in ipairs(recipes) do
      for _, reagent in ipairs(entry.reagents or {}) do
        local itemId = tonumber(reagent[1]) or reagent[1]
        if itemId then needItems[itemId] = true end
      end
    end
    for key, recipe in pairs(known) do
      local spell = tonumber(key) or (type(recipe) == "table" and tonumber(recipe.spell))
      local itemId = type(recipe) == "table" and (tonumber(recipe.itemId) or recipe.itemId)
      if spell and not seen[spell] and itemId and needItems[itemId] then
        local entry = RecipeEntryFromKnown(spell, recipe)
        if RecipeCanCraft(entry) then
          recipes[#recipes + 1] = entry
          seen[spell] = true
          changed = true
        end
      end
    end
    -- Seed powder when dynamite is whitelisted but powder was never scanned.
    for itemId in pairs(needItems) do
      for spell, fallback in pairs(CLASSIC_RECIPE_FALLBACK) do
        if fallback.itemId == itemId and not seen[spell] then
          local entry = RecipeEntryFromKnown(spell, known[tostring(spell)] or known[spell], fallback.name)
          if RecipeCanCraft(entry) then
            recipes[#recipes + 1] = entry
            seen[spell] = true
            changed = true
          end
        end
      end
    end
  end
  local byItem = ResolveProducerIndex(recipes)
  return recipes, byItem
end

local function BagQty(virtual, itemId)
  itemId = tonumber(itemId) or itemId
  if not itemId or not virtual then return 0 end
  return virtual[itemId] or virtual[tostring(itemId)] or 0
end

local function CraftableFromVirtual(recipe, virtual)
  local reagents = NormalizeReagents(recipe and recipe.reagents)
  if #reagents == 0 then return 0 end
  local crafts = math.huge
  for _, reagent in ipairs(reagents) do
    local itemId, need = reagent[1], reagent[2] or 1
    if need < 1 then need = 1 end
    crafts = math.min(crafts, math.floor(BagQty(virtual, itemId) / need))
  end
  if crafts == math.huge or crafts < 1 then return 0 end
  return crafts
end

local function ApplyCraftToVirtual(recipe, count, virtual)
  for _, reagent in ipairs(NormalizeReagents(recipe and recipe.reagents)) do
    local itemId, need = reagent[1], reagent[2] or 1
    if need < 1 then need = 1 end
    virtual[itemId] = BagQty(virtual, itemId) - need * count
  end
  if recipe.itemId then
    local itemId = tonumber(recipe.itemId) or recipe.itemId
    virtual[itemId] = BagQty(virtual, itemId) + OutputQty(recipe) * count
  end
end

-- Producers before consumers; unresolved ties keep name order.
local function OrderRecipes(recipes, byItem)
  local remaining = {}
  for _, entry in ipairs(recipes) do
    remaining[entry.spell] = entry
  end
  local ordered = {}
  while next(remaining) do
    local ready = {}
    for _, entry in pairs(remaining) do
      local waiting = false
      for _, reagent in ipairs(entry.reagents or {}) do
        local producer = byItem[reagent[1]]
        if producer and remaining[producer.spell] and producer.spell ~= entry.spell then
          waiting = true
          break
        end
      end
      if not waiting then ready[#ready + 1] = entry end
    end
    table.sort(ready, function(a, b) return (a.name or "") < (b.name or "") end)
    if #ready == 0 then
      local rest = {}
      for _, entry in pairs(remaining) do rest[#rest + 1] = entry end
      table.sort(rest, function(a, b) return (a.name or "") < (b.name or "") end)
      for _, entry in ipairs(rest) do ordered[#ordered + 1] = entry end
      break
    end
    for _, entry in ipairs(ready) do
      ordered[#ordered + 1] = entry
      remaining[entry.spell] = nil
    end
  end
  return ordered
end

local function TopUpBagCounts(itemIds)
  if not bagCounts then bagCounts = {} end
  for itemId in pairs(itemIds or {}) do
    itemId = tonumber(itemId) or itemId
    if itemId then
      local api = ApiItemCount(itemId)
      local cur = bagCounts[itemId] or bagCounts[tostring(itemId)] or 0
      if api and api > cur then bagCounts[itemId] = api end
    end
  end
end

local function TopUpBagCountsForRecipes(recipes)
  local ids = {}
  for _, recipe in ipairs(recipes or {}) do
    if recipe.itemId then ids[tonumber(recipe.itemId) or recipe.itemId] = true end
    for _, reagent in ipairs(NormalizeReagents(recipe and recipe.reagents)) do
      ids[reagent[1]] = true
    end
  end
  for key in pairs(SellWhitelist()) do
    local itemId = tonumber(key)
    if itemId then ids[itemId] = true end
  end
  TopUpBagCounts(ids)
end

-- Every craftable whitelist recipe, ingredients first. Leftover stone becomes
-- powder before dynamite spends the powder stack.
local function BuildCraftPlan()
  bagCounts = nil
  RefreshBags()
  local recipes, byItem = WhitelistRecipeIndex()
  if #recipes == 0 then return {} end
  TopUpBagCountsForRecipes(recipes)

  local virtual = CopyCounts(bagCounts)
  local jobs = {}
  for _, recipe in ipairs(OrderRecipes(recipes, byItem)) do
    if RecipeCanCraft(recipe) then
      local count = CraftableFromVirtual(recipe, virtual)
      if count > 0 then
        ApplyCraftToVirtual(recipe, count, virtual)
        jobs[#jobs + 1] = {
          spell = recipe.spell,
          name = recipe.name or ("Spell " .. tostring(recipe.spell)),
          recipe = recipe,
          count = count,
        }
      end
    end
  end
  -- Fallback: independent craftable counts (ignores intermediate ordering).
  if #jobs == 0 then
    virtual = CopyCounts(bagCounts)
    for _, recipe in ipairs(recipes) do
      if RecipeCanCraft(recipe) then
        local count = CraftableFromVirtual(recipe, virtual)
        if count < 1 then count = CraftableCount(recipe) end
        if count > 0 then
          jobs[#jobs + 1] = {
            spell = recipe.spell,
            name = recipe.name or ("Spell " .. tostring(recipe.spell)),
            recipe = recipe,
            count = count,
          }
        end
      end
    end
    table.sort(jobs, function(a, b) return (a.name or "") < (b.name or "") end)
  end
  return jobs
end

local function KnownRecipe(spell)
  if not spell then return nil end
  return EnsureDB().knownRecipes[tostring(spell)]
end

local function JobsFromCraftProgress()
  if not craftProgress or not craftProgress.order then return {} end
  local jobs = {}
  for _, spell in ipairs(craftProgress.order) do
    local total = craftProgress.totals[spell] or 0
    local done = craftProgress.done[spell] or 0
    local left = math.max(0, total - done)
    local live = craftPulse.spell and craftPulse.spell == spell
    if left > 0 or live then
      jobs[#jobs + 1] = {
        spell = spell,
        name = craftProgress.names and craftProgress.names[spell],
        recipe = KnownRecipe(spell),
        count = left > 0 and left or 1,
      }
    end
  end
  return jobs
end

local function CraftJobs()
  if crafting then
    if #craftQueue > 0 then return craftQueue end
    -- Between jobs / after last SUCCEEDED the queue can be empty for a tick.
    -- Prefer the progress snapshot over a flaky bag plan mid-craft.
    local fromProgress = JobsFromCraftProgress()
    if #fromProgress > 0 then return fromProgress end
    local plan = BuildCraftPlan()
    if #plan > 0 then return plan end
    return craftQueue
  end
  craftQueue = {}
  craftProgress = nil
  local plan = BuildCraftPlan()
  -- Bag scans can briefly read empty mid-BAG_UPDATE; retry once.
  if #plan == 0 then
    bagCounts = nil
    plan = BuildCraftPlan()
  end
  return plan
end

-- Current bag sells only (used for actually clicking merchant slots).
local function SellablesInBags()
  local plan = {}
  RefreshBags()
  local ids = {}
  for key in pairs(SellWhitelist()) do
    local itemId = tonumber(key)
    if itemId then ids[itemId] = true end
  end
  TopUpBagCounts(ids)
  for itemId in pairs(ids) do
    local qty = ItemCount(itemId)
    if qty > 0 then
      local listed = SellWhitelist()[tostring(itemId)]
      plan[#plan + 1] = {
        itemId = itemId,
        name = (type(listed) == "string" and listed) or ItemName(itemId),
        qty = qty,
      }
    end
  end
  table.sort(plan, function(a, b) return a.name < b.name end)
  return plan
end

-- Sells after remaining crafts finish (bags + upcoming craft outputs).
-- Accepts progress rows (`left`) or plan jobs (`count`).
local function ProjectedSellPlan(craftRows)
  RefreshBags()
  local virtual = CopyCounts(bagCounts)
  for _, row in ipairs(craftRows or {}) do
    local left = tonumber(row.left)
    if left == nil then left = tonumber(row.count) or 0 end
    left = math.ceil(left - 1e-9)
    if left < 0 then left = 0 end
    if left > 0 then
      local recipe = row.recipe or KnownRecipe(row.spell)
      if recipe and RecipeCanCraft(recipe) then
        ApplyCraftToVirtual(recipe, left, virtual)
      elseif recipe and recipe.itemId then
        local itemId = tonumber(recipe.itemId) or recipe.itemId
        virtual[itemId] = (virtual[itemId] or 0) + OutputQty(recipe) * left
      elseif row.itemId then
        local out = tonumber(row.outputQty) or 1
        if out < 1 then out = 1 end
        local itemId = tonumber(row.itemId) or row.itemId
        virtual[itemId] = (virtual[itemId] or 0) + out * left
      end
    end
  end
  local plan = {}
  for key, listed in pairs(SellWhitelist()) do
    local itemId = tonumber(key)
    local qty = itemId and math.floor(virtual[itemId] or virtual[tostring(itemId)] or 0) or 0
    if itemId and qty > 0 then
      plan[#plan + 1] = {
        itemId = itemId,
        name = (type(listed) == "string" and listed) or ItemName(itemId),
        qty = qty,
      }
    end
  end
  table.sort(plan, function(a, b) return a.name < b.name end)
  return plan
end

-- Actionable sells at the open merchant only (what is actually in bags now).
local function SellPlan()
  if not MerchantShown() then return {} end
  return SellablesInBags()
end

local function SellOutputs()
  if InCombatLockdown and InCombatLockdown() then return end
  if not MerchantShown() then return end
  local sell = SellablesInBags()
  if #sell == 0 then return end
  local wanted = {}
  for _, line in ipairs(sell) do wanted[line.itemId] = true end
  local slotsFn = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  local useFn = (C_Container and C_Container.UseContainerItem) or UseContainerItem
  if not slotsFn or not useFn then return end
  local sold = 0
  EachBag(function(bag)
    for slot = 1, slotsFn(bag) or 0 do
      local itemId, _, locked = SlotInfo(bag, slot)
      if itemId and wanted[itemId] and not locked then
        local ok = pcall(useFn, bag, slot)
        if ok then sold = sold + 1 end
      end
    end
  end)
  if sold < 1 then
    print("|cffff4040Auto Crafter:|r found "
      .. tostring(sell[1].name) .. " x" .. tostring(sell[1].qty)
      .. " but could not sell from bags — reopen the vendor.")
  else
    print("|cff33ff99Auto Crafter:|r selling " .. tostring(sell[1].name) .. " (" .. tostring(#sell) .. " whitelist stack(s)).")
  end
  bagCounts = nil
  if C_Timer and C_Timer.After then
    C_Timer.After(0.3, function()
      if VendorArb.RefreshActions then VendorArb.RefreshActions() end
    end)
  end
end

local function PlayerCasting()
  if UnitCastingInfo and UnitCastingInfo("player") then return true end
  if UnitChannelInfo and UnitChannelInfo("player") then return true end
  return false
end

local function NoteCraftActivity(spellId)
  craftPulse.active = true
  if spellId then craftPulse.spell = spellId end
  craftPulse.lastActivity = (GetTime and GetTime()) or time()
end

local function ClearCraftPulse()
  craftPulse.active = false
  craftPulse.spell = nil
  craftPulse.castStarted = nil
end

local function MarkCraftEnded()
  lastCraftEndAt = (GetTime and GetTime()) or time()
end

local function CraftBatchLive()
  if not craftPulse.active then return false end
  if PlayerCasting() then
    NoteCraftActivity(craftPulse.spell)
    return true
  end
  local now = (GetTime and GetTime()) or time()
  return (now - (craftPulse.lastActivity or 0)) < CRAFT_IDLE_TIMEOUT
end

-- Stop / live: cast bar, or within grace after a craft finishes (sequential gap).
local function IsActivelyCrafting()
  if PlayerCasting() then return true end
  if lastCraftEndAt > 0 then
    local now = (GetTime and GetTime()) or time()
    if (now - lastCraftEndAt) < CRAFT_END_GRACE then
      return true
    end
  end
  return false
end

local PaintContinueButton

-- 0..1 how far through the current cast for this recipe (live cast bar).
local function CurrentCastFraction(spell)
  local now = (GetTime and GetTime()) or 0
  if UnitCastingInfo then
    local _, _, _, startMS, endMS, _, _, _, spellId = UnitCastingInfo("player")
    startMS = tonumber(startMS)
    endMS = tonumber(endMS)
    if startMS and endMS and endMS > startMS then
      if spell and spellId and tonumber(spellId) ~= tonumber(spell) then
        return 0
      end
      local frac = ((now * 1000) - startMS) / (endMS - startMS)
      if frac < 0 then frac = 0 end
      if frac > 0.999 then frac = 0.999 end
      return frac
    end
  end
  if UnitChannelInfo then
    local _, _, _, startMS, endMS, _, _, spellId = UnitChannelInfo("player")
    startMS = tonumber(startMS)
    endMS = tonumber(endMS)
    if startMS and endMS and endMS > startMS then
      if spell and spellId and tonumber(spellId) ~= tonumber(spell) then
        return 0
      end
      local frac = ((now * 1000) - startMS) / (endMS - startMS)
      if frac < 0 then frac = 0 end
      if frac > 0.999 then frac = 0.999 end
      return frac
    end
  end
  if craftPulse.castStarted and (not spell or craftPulse.spell == spell) then
    local castSec = RecipeCastSeconds(spell or craftPulse.spell)
    if castSec > 0 then
      local frac = (now - craftPulse.castStarted) / castSec
      if frac < 0 then frac = 0 end
      if frac > 0.999 then frac = 0.999 end
      return frac
    end
  end
  return 0
end

local function FormatProgressCount(done, total)
  total = tonumber(total) or 0
  done = math.floor(tonumber(done) or 0)
  return string.format("%d/%d", done, total)
end

local CRAFT_UI_TICK = 0.05
local craftRemoteAccum = 0
-- Forward-declared: bodies assigned after ProgressBar / PaintQueueEta / PublishRemote.
local PaintCraftProgressOnly
local EnsureCraftProgressTicker

local PumpCraft

local function RemainingBySpell()
  local left = {}
  for _, job in ipairs(craftQueue) do
    local spell = job.spell
    left[spell] = (left[spell] or 0) + (tonumber(job.count) or 0)
  end
  return left
end

local function SnapshotCraftProgress(jobs)
  local progress = {
    startedAt = (GetTime and GetTime()) or time(),
    order = {},
    totals = {},
    done = {},
    names = {},
    castSec = {},
  }
  for _, job in ipairs(jobs or {}) do
    local spell = job.spell
    if spell then
      if not progress.totals[spell] then
        progress.order[#progress.order + 1] = spell
        progress.names[spell] = job.name or ("Spell " .. tostring(spell))
        progress.castSec[spell] = RecipeCastSeconds(job.recipe or spell)
        progress.done[spell] = 0
      end
      progress.totals[spell] = (progress.totals[spell] or 0) + (tonumber(job.count) or 0)
      progress.names[spell] = job.name or progress.names[spell]
    end
  end
  return progress
end

-- If progress was rebuilt from a partial craftQueue (e.g. only Dynamite left),
-- merge any earlier plan steps back in so the UI keeps powder → dynamite order.
local function ExpandCraftProgress(jobs)
  if not craftProgress then
    craftProgress = SnapshotCraftProgress(jobs)
    return craftProgress
  end
  local have = {}
  for _, spell in ipairs(craftProgress.order) do
    have[spell] = true
  end
  local prepend = {}
  for _, job in ipairs(jobs or {}) do
    local spell = job.spell
    if spell and not have[spell] then
      have[spell] = true
      prepend[#prepend + 1] = spell
      craftProgress.names[spell] = job.name or ("Spell " .. tostring(spell))
      craftProgress.castSec[spell] = RecipeCastSeconds(job.recipe or spell)
      craftProgress.done[spell] = craftProgress.done[spell] or 0
      craftProgress.totals[spell] = math.max(
        tonumber(job.count) or 0,
        craftProgress.totals[spell] or 0
      )
    elseif spell then
      local total = craftProgress.totals[spell] or 0
      local count = tonumber(job.count) or 0
      local done = craftProgress.done[spell] or 0
      if total < done + count then
        craftProgress.totals[spell] = done + count
      end
      if job.name then craftProgress.names[spell] = job.name end
    end
  end
  if #prepend > 0 then
    for index = #prepend, 1, -1 do
      table.insert(craftProgress.order, 1, prepend[index])
    end
  end
  return craftProgress
end

-- Count one finished craft toward the active job so bars move mid-batch.
local function NoteCraftSuccess(spell)
  if not crafting then return false end
  local job = craftQueue[1]
  if not job or not job.spell then return false end
  spell = tonumber(spell) or craftPulse.spell
  if spell and spell ~= job.spell then return false end
  spell = job.spell
  if craftProgress then
    local total = craftProgress.totals[spell] or 0
    local done = craftProgress.done[spell] or 0
    if done < total then
      craftProgress.done[spell] = done + 1
    end
  end
  if (job.issued or 0) > 0 then
    job.issued = job.issued - 1
  end
  job.count = math.max(0, (tonumber(job.count) or 0) - 1)
  if (job.issued or 0) < 1 then
    job.waiting = nil
    job.issued = nil
  end
  if job.count < 1 then
    table.remove(craftQueue, 1)
  end
  return true
end

local function StopCrafting(refresh)
  local was = crafting or #craftQueue > 0 or craftProgress ~= nil
  crafting = false
  craftQueue = {}
  craftProgress = nil
  lastCraftEndAt = 0
  ClearCraftPulse()
  if refresh ~= false and was and VendorArb.RefreshActions then
    VendorArb.RefreshActions()
  end
end

local function ResetIdleCraftProgress()
  if crafting then return end
  craftQueue = {}
  craftProgress = nil
  lastCraftEndAt = 0
  ClearCraftPulse()
end

local function StartCrafting(jobs)
  if not jobs or #jobs == 0 then return false end
  craftQueue = jobs
  craftProgress = SnapshotCraftProgress(jobs)
  crafting = true
  lastCraftEndAt = 0
  ClearCraftPulse()
  craftTickAccum = 0
  EnsureCraftProgressTicker()
  if VendorArb.RefreshActions then VendorArb.RefreshActions() end
  PumpCraft()
  return true
end

local function ProfessionWindowOpen()
  if GetNumTradeSkills and (GetNumTradeSkills() or 0) > 0 then return true end
  if C_TradeSkillUI then
    if C_TradeSkillUI.IsTradeSkillReady then
      local ok, ready = pcall(C_TradeSkillUI.IsTradeSkillReady)
      if ok and ready then return true end
    end
    if C_TradeSkillUI.GetAllRecipeIDs then
      local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
      if ok and type(ids) == "table" and #ids > 0 then return true end
    end
  end
  return false
end

-- Returns true if already open; false if a cast/open was requested (caller should wait).
local function EnsureProfessionOpen(recipe)
  if ProfessionWindowOpen() then return true end
  local name = recipe and recipe.profession
  if (not name or name == "") and recipe and recipe.spell then
    local known = KnownRecipe(recipe.spell)
    name = known and known.profession
  end
  if name and name ~= "" and CastSpellByName then
    pcall(CastSpellByName, name)
    return false
  end
  return false
end

local function StartCraftJob(job, left)
  if not job or not job.spell or not left or left < 1 then return false end
  if not EnsureProfessionOpen(job.recipe or job) then
    return false, "open"
  end
  if C_TradeSkillUI then
    if C_TradeSkillUI.OpenRecipe then pcall(C_TradeSkillUI.OpenRecipe, job.spell) end
    if C_TradeSkillUI.SelectRecipe then pcall(C_TradeSkillUI.SelectRecipe, job.spell) end
    if C_TradeSkillUI.CraftRecipe then
      local ok, result = pcall(C_TradeSkillUI.CraftRecipe, job.spell, left)
      if ok and result ~= false then return true end
      if left > 1 then
        ok, result = pcall(C_TradeSkillUI.CraftRecipe, job.spell, 1)
        if ok and result ~= false then return true, 1 end
      end
    end
  end
  if DoTradeSkill and GetNumTradeSkills and GetTradeSkillRecipeLink then
    for index = 1, GetNumTradeSkills() do
      local link = GetTradeSkillRecipeLink(index)
      local spell = link and (tonumber(link:match("spell:(%d+)")) or tonumber(link:match("enchant:(%d+)")))
      if spell == job.spell then
        if SelectTradeSkill then pcall(SelectTradeSkill, index) end
        local ok = pcall(DoTradeSkill, index, left)
        if ok then return true end
        if left > 1 then
          ok = pcall(DoTradeSkill, index, 1)
          if ok then return true, 1 end
        end
      end
    end
  end
  return false
end

PumpCraft = function()
  if not crafting then return end
  local function again(delay)
    if C_Timer and C_Timer.After then C_Timer.After(delay or 0.5, PumpCraft) end
  end
  local function refreshSoon()
    if VendorArb.RefreshActions then
      if C_Timer and C_Timer.After then
        C_Timer.After(0, VendorArb.RefreshActions)
      else
        VendorArb.RefreshActions()
      end
    end
  end
  local job = craftQueue[1]
  if not job then
    if PlayerCasting() then again(0.5) return end
    StopCrafting()
    return
  end
  -- Only block on a real cast. Never refresh craftPulse here — that used to
  -- keep CraftBatchLive true forever and prevent the next DoTradeSkill.
  if PlayerCasting() then
    NoteCraftActivity(job.spell)
    again(0.35)
    return
  end
  bagCounts = nil
  if job.waiting then
    -- Batch went idle. Credit any casts that never got SUCCEEDED events.
    local leftover = job.issued or 0
    if leftover > 0 then
      if craftProgress then
        local total = craftProgress.totals[job.spell] or 0
        local done = craftProgress.done[job.spell] or 0
        craftProgress.done[job.spell] = math.min(total, done + leftover)
      end
      job.count = math.max(0, (tonumber(job.count) or 0) - leftover)
    end
    job.waiting = nil
    job.issued = nil
    ClearCraftPulse()
    if job.count < 1 then table.remove(craftQueue, 1) end
    refreshSoon()
    again(0.2)
    return
  end
  if BagsFull() then
    if MerchantShown() then
      local sell = SellPlan()
      if #sell > 0 then
        if VendorArb.StepLog then VendorArb.StepLog("bags full · selling") end
        SellOutputs()
        refreshSoon()
        again(0.7)
        return
      end
    end
    print("|cffff4040Auto Crafter:|r bags full — sell or make space, then press =.")
    StopCrafting()
    return
  end
  local can = CraftableCount(job.recipe)
  local want = tonumber(job.count) or can
  local left = math.min(can, want)
  if left < 1 then
    table.remove(craftQueue, 1)
    refreshSoon()
    again(0.2)
    return
  end
  local started, made = StartCraftJob(job, left)
  if started then
    job.issued = made or left
    job.waiting = true
    NoteCraftActivity(job.spell)
    refreshSoon()
    again(0.6)
  elseif made == "open" then
    -- Profession window was just requested — wait for it, then retry.
    if VendorArb.StepLog then VendorArb.StepLog("opening profession for " .. tostring(job.name)) end
    again(0.8)
  else
    print("|cffff4040Auto Crafter:|r could not start craft for " .. tostring(job.name)
      .. " — open the profession window, then press Continue.")
    table.remove(craftQueue, 1)
    refreshSoon()
    again(0.3)
  end
end

local function Place(frame, key, fallback)
  local saved = EnsureDB()[key]
  frame:ClearAllPoints()
  if type(saved) == "table" and saved[1] and saved[3] and saved[4] then
    frame:SetPoint(saved[1], UIParent, saved[2] or "CENTER", saved[3], saved[4])
  else
    frame:SetPoint(fallback[1], UIParent, fallback[2], fallback[3], fallback[4])
  end
end

local function LeftClicks(button, handler)
  button:RegisterForClicks("LeftButtonUp", "AnyUp")
  if button.SetPropagateMouseClicks then button:SetPropagateMouseClicks(false) end
  local lastFire = 0
  local function fire(self, mouseButton)
    if mouseButton and mouseButton ~= "LeftButton" then return end
    local now = (GetTime and GetTime()) or 0
    if now - lastFire < 0.2 then return end
    lastFire = now
    handler(self, mouseButton)
  end
  button:SetScript("OnClick", fire)
  -- Forever sometimes skips OnClick on custom Buttons; OnMouseUp is a backup.
  button:SetScript("OnMouseUp", function(self, mouseButton)
    if mouseButton ~= "LeftButton" then return end
    fire(self, mouseButton)
  end)
end

local function MakeDraggable(frame, key)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  if frame.SetPropagateMouseClicks then frame:SetPropagateMouseClicks(false) end
  frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, rel, x, y = self:GetPoint(1)
    EnsureDB()[key] = { point, rel, x, y }
  end)
end

local function FrameBorder(frame, thickness)
  thickness = thickness or 1
  local function edge(pointA, pointB, w, h)
    local t = frame:CreateTexture(nil, "BORDER")
    t:SetColorTexture(COL.border[1], COL.border[2], COL.border[3], 1)
    t:SetPoint(pointA, frame, pointA, 0, 0)
    t:SetPoint(pointB, frame, pointB, 0, 0)
    if w then t:SetWidth(w) end
    if h then t:SetHeight(h) end
  end
  edge("TOPLEFT", "TOPRIGHT", nil, thickness)
  edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, thickness)
  edge("TOPLEFT", "BOTTOMLEFT", thickness, nil)
  edge("TOPRIGHT", "BOTTOMRIGHT", thickness, nil)
  local accent = frame:CreateTexture(nil, "ARTWORK")
  accent:SetColorTexture(COL.accent[1], COL.accent[2], COL.accent[3], 0.85)
  accent:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -28)
  accent:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -28)
  accent:SetHeight(1)
end

local function FlatButton(parent, text, width, height)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(width or 148, height or 28)
  button:EnableMouse(true)
  button:RegisterForClicks("LeftButtonUp", "AnyUp")
  if button.SetPropagateMouseClicks then button:SetPropagateMouseClicks(false) end
  local bg = button:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("CENTER")
  label:SetText(text or "")
  button._enabled = true
  button._hover = false
  local function paint(hot)
    if not button._enabled then
      bg:SetColorTexture(0.10, 0.11, 0.13, 1)
      label:SetTextColor(COL.dim[1], COL.dim[2], COL.dim[3])
      return
    end
    if hot then
      bg:SetColorTexture(0.20, 0.17, 0.10, 0.95)
      label:SetTextColor(COL.accent[1], COL.accent[2], COL.accent[3])
    else
      bg:SetColorTexture(COL.sky[1], COL.sky[2], COL.sky[3], 1)
      label:SetTextColor(0.96, 0.97, 0.99)
    end
  end
  paint(false)
  button:SetScript("OnEnter", function()
    button._hover = true
    if button._enabled then paint(true) end
  end)
  button:SetScript("OnLeave", function()
    button._hover = false
    paint(false)
  end)
  button.SetText = function(_, value) label:SetText(value or "") end
  button.GetText = function() return label:GetText() end
  button.GetTextWidth = function() return label:GetStringWidth() or 0 end
  button.SetEnabledState = function(_, on)
    button._enabled = on and true or false
    -- Always Enable() so Forever delivers OnClick; gate in the handler.
    button:Enable()
    if button._hover and button._enabled then paint(true) else paint(false) end
  end
  return button
end

local function PaintTabs(frame)
  for id, button in pairs(frame.tabs or {}) do
    local on = id == activeTab
    button.bg:SetColorTexture(
      on and COL.tabOnBg[1] or COL.tabOffBg[1],
      on and COL.tabOnBg[2] or COL.tabOffBg[2],
      on and COL.tabOnBg[3] or COL.tabOffBg[3],
      1
    )
    button.fs:SetTextColor(
      on and COL.tabOn[1] or COL.tabOff[1],
      on and COL.tabOn[2] or COL.tabOff[2],
      on and COL.tabOn[3] or COL.tabOff[3]
    )
    button.underline:SetShown(on)
  end
end

local SyncLinkChecks

local function LinkIsShown()
  if VendorArb.LinkShown then
    return VendorArb.LinkShown() and true or false
  end
  return EnsureDB().showLink ~= false
end

local function OnLinkCheckClick(self)
  local on = self:GetChecked() and true or false
  if VendorArb.SetLinkShown then
    VendorArb.SetLinkShown(on)
  else
    EnsureDB().showLink = on
  end
  SyncLinkChecks()
end

SyncLinkChecks = function()
  local shown = LinkIsShown()
  if queuePane and queuePane.linkCheck then
    queuePane.linkCheck:SetChecked(shown)
    if queuePane.linkLabel then
      queuePane.linkLabel:SetText(shown and "Data link on" or "Data link off")
    end
  end
end

local function PaintSettingsTabs()
  if not settingsPane or not settingsPane.sectionTabs then return end
  for id, button in pairs(settingsPane.sectionTabs) do
    local on = id == settingsKind
    button.bg:SetColorTexture(
      on and COL.tabOnBg[1] or COL.tabOffBg[1],
      on and COL.tabOnBg[2] or COL.tabOffBg[2],
      on and COL.tabOnBg[3] or COL.tabOffBg[3],
      1
    )
    button.fs:SetTextColor(
      on and COL.tabOn[1] or COL.tabOff[1],
      on and COL.tabOn[2] or COL.tabOff[2],
      on and COL.tabOn[3] or COL.tabOff[3]
    )
    button.underline:SetShown(on)
  end
  SyncLinkChecks()
end

local function ShowSettingsKind(kind, skipPaint)
  settingsKind = kind or "craft"
  PaintSettingsTabs()
  for key, pane in pairs(listPanes) do
    pane:SetShown(activeTab == "settings" and key == settingsKind)
  end
  local pane = listPanes[settingsKind]
  if pane and pane.Paint then pane:Paint() end
  if not skipPaint and VendorArb.PaintActions then VendorArb.PaintActions() end
end

local function ShowTab(id, skipPaint)
  activeTab = id or "queue"
  if queuePane then queuePane:SetShown(activeTab == "queue") end
  if settingsPane then settingsPane:SetShown(activeTab == "settings") end
  for key, pane in pairs(listPanes) do
    pane:SetShown(activeTab == "settings" and key == settingsKind)
  end
  if actionButtons and actionButtons.continue then
    actionButtons.continue:SetShown(activeTab == "queue")
  end
  if actionFrame then
    PaintTabs(actionFrame)
    actionFrame:SetSize(FRAME_W, FRAME_H)
  end
  if activeTab == "settings" then
    ShowSettingsKind(settingsKind, true)
  end
  if not skipPaint and VendorArb.PaintActions then VendorArb.PaintActions() end
end

local function FilterCatalog(entries, query)
  query = tostring(query or ""):lower()
  if query == "" then return entries end
  local hits = {}
  for _, entry in ipairs(entries) do
    local name = tostring(entry.name or ""):lower()
    local prof = tostring(entry.profession or ""):lower()
    if name:find(query, 1, true) or (prof ~= "" and prof:find(query, 1, true)) then
      hits[#hits + 1] = entry
    end
  end
  return hits
end

local function WhitelistOnly(entries, kind)
  local hits = {}
  for _, entry in ipairs(entries) do
    local on = kind == "craft" and CraftWhitelisted(entry.spell) or SellWhitelisted(entry.itemId)
    if on then hits[#hits + 1] = entry end
  end
  return hits
end

local function PaintSubTabs(pane)
  for id, button in pairs(pane.subTabs or {}) do
    local on = id == pane.subTab
    button.bg:SetColorTexture(
      on and COL.tabOnBg[1] or COL.tabOffBg[1],
      on and COL.tabOnBg[2] or COL.tabOffBg[2],
      on and COL.tabOnBg[3] or COL.tabOffBg[3],
      1
    )
    button.fs:SetTextColor(
      on and COL.tabOn[1] or COL.tabOff[1],
      on and COL.tabOn[2] or COL.tabOff[2],
      on and COL.tabOn[3] or COL.tabOff[3]
    )
    button.underline:SetShown(on)
  end
end

local function BuildListPane(parent, kind)
  local pane = CreateFrame("Frame", nil, parent)
  pane:SetAllPoints()
  pane:Hide()
  pane.kind = kind
  pane.offset = 0
  pane.query = ""
  pane.subTab = "whitelist"

  local subBar = CreateFrame("Frame", nil, pane)
  subBar:SetPoint("TOPLEFT", 12, -2)
  subBar:SetPoint("TOPRIGHT", -12, -2)
  subBar:SetHeight(22)
  pane.subTabs = {}
  local subW = 96
  for index, id in ipairs(SUBTAB_ORDER) do
    local btn = CreateFrame("Button", nil, subBar)
    btn:SetSize(subW, 22)
    btn:SetPoint("LEFT", (index - 1) * (subW + 4), 0)
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints()
    btn.fs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.fs:SetPoint("CENTER")
    btn.fs:SetText(SUBTAB_LABEL[id])
    btn.underline = btn:CreateTexture(nil, "ARTWORK")
    btn.underline:SetColorTexture(COL.accent[1], COL.accent[2], COL.accent[3], 1)
    btn.underline:SetPoint("BOTTOMLEFT", 1, 0)
    btn.underline:SetPoint("BOTTOMRIGHT", -1, 0)
    btn.underline:SetHeight(2)
    btn.underline:Hide()
    btn:SetScript("OnClick", function()
      pane.subTab = id
      pane.offset = 0
      if pane.Paint then pane:Paint() end
    end)
    pane.subTabs[id] = btn
  end

  local clear = FlatButton(pane, "Clear", 52, 20)
  clear:SetPoint("TOPRIGHT", subBar, "BOTTOMRIGHT", 0, -6)
  clear:Hide()
  LeftClicks(clear, function()
    pane.query = ""
    pane.offset = 0
    pane.search:SetText("")
    pane.search:ClearFocus()
    if pane.Paint then pane:Paint() end
  end)
  pane.clear = clear

  local search = CreateFrame("EditBox", "AutoCrafterSearch" .. kind, pane, "InputBoxTemplate")
  search:SetPoint("TOPLEFT", subBar, "BOTTOMLEFT", 0, -6)
  search:SetPoint("RIGHT", clear, "LEFT", -8, 0)
  search:SetHeight(20)
  search:SetAutoFocus(false)
  search:SetMaxLetters(48)
  search:SetScript("OnTextChanged", function(self, user)
    if user == false then return end
    pane.query = self:GetText() or ""
    pane.offset = 0
    if pane.Paint then pane:Paint() end
  end)
  search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  pane.search = search

  local note = pane:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetJustifyH("LEFT")
  note:SetTextColor(COL.dim[1], COL.dim[2], COL.dim[3])
  pane.note = note

  local list = CreateFrame("Frame", nil, pane)
  list:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -12, 8)
  list:EnableMouseWheel(true)
  pane.rows = {}

  local function EnsureRow(index)
    local row = pane.rows[index]
    if row then return row end
    row = CreateFrame("Button", nil, list)
    row:SetHeight(LIST_ROW_H)
    row:RegisterForClicks("LeftButtonUp")
    local bg = row:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    row.bg = bg
    local mark = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    mark:SetPoint("LEFT", 4, 0)
    mark:SetWidth(16)
    mark:SetJustifyH("CENTER")
    row.mark = mark
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", mark, "RIGHT", 4, 0)
    label:SetPoint("RIGHT", -4, 0)
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    row.label = label
    row:SetScript("OnEnter", function(self)
      self.bg:SetColorTexture(COL.rowHover[1], COL.rowHover[2], COL.rowHover[3], COL.rowHover[4])
    end)
    row:SetScript("OnLeave", function(self)
      local shade = (index % 2 == 0) and COL.rowB or COL.rowA
      self.bg:SetColorTexture(shade[1], shade[2], shade[3], shade[4])
    end)
    row:SetScript("OnClick", function(self)
      if not self.entry then return end
      local nextOn = not self.on
      if kind == "craft" then
        SetCraftWhitelisted(self.entry.spell, self.entry.name, nextOn)
      else
        SetSellWhitelisted(self.entry.itemId, self.entry.name, nextOn)
      end
      if pane.Paint then pane:Paint() end
      if VendorArb.PaintActions then VendorArb.PaintActions() end
    end)
    pane.rows[index] = row
    return row
  end

  list:SetScript("OnMouseWheel", function(_, delta)
    local maxOffset = math.max(0, #(pane.filtered or {}) - LIST_VISIBLE)
    pane.offset = math.min(maxOffset, math.max(0, (pane.offset or 0) - delta))
    if pane.Paint then pane:Paint() end
  end)

  function pane:Paint()
    if kind == "craft" then ScanOpenProfession() end
    PaintSubTabs(self)
    local searching = self.subTab == "search"
    self.search:SetShown(searching)
    self.clear:SetShown(searching)
    if searching then
      self.note:ClearAllPoints()
      self.note:SetPoint("TOPLEFT", self.search, "BOTTOMLEFT", 0, -6)
      self.note:SetPoint("TOPRIGHT", self.clear, "BOTTOMRIGHT", 0, -6)
    else
      self.note:ClearAllPoints()
      self.note:SetPoint("TOPLEFT", subBar, "BOTTOMLEFT", 0, -6)
      self.note:SetPoint("TOPRIGHT", subBar, "BOTTOMRIGHT", 0, -6)
    end
    list:ClearAllPoints()
    list:SetPoint("TOPLEFT", self.note, "BOTTOMLEFT", 0, -6)
    list:SetPoint("BOTTOMRIGHT", self, "BOTTOMRIGHT", -12, 8)

    local source = kind == "craft" and CraftCatalog() or SellCatalog()
    if searching then
      self.filtered = FilterCatalog(source, self.query)
    else
      self.filtered = WhitelistOnly(source, kind)
    end
    local maxOffset = math.max(0, #self.filtered - LIST_VISIBLE)
    if self.offset > maxOffset then self.offset = maxOffset end
    local enabled = 0
    for _ in pairs(kind == "craft" and CraftWhitelist() or SellWhitelist()) do
      enabled = enabled + 1
    end
    if searching then
      if kind == "craft" then
        self.note:SetText(string.format(
          "Search all recipes · open a profession to refresh · %d shown · %d whitelisted",
          #self.filtered, enabled
        ))
      else
        self.note:SetText(string.format(
          "Search bag items + saved · %d shown · %d whitelisted",
          #self.filtered, enabled
        ))
      end
    else
      if #self.filtered == 0 then
        self.note:SetText("Nothing whitelisted yet. Use Search to add items.")
      else
        self.note:SetText(string.format("%d whitelisted · click to remove", #self.filtered))
      end
    end
    for index = 1, LIST_VISIBLE do
      local row = EnsureRow(index)
      local entry = self.filtered[self.offset + index]
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * LIST_ROW_H)
      row:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, -(index - 1) * LIST_ROW_H)
      if entry then
        row:Show()
        row.entry = entry
        local on = kind == "craft" and CraftWhitelisted(entry.spell) or SellWhitelisted(entry.itemId)
        row.on = on
        row.mark:SetText(on and "x" or "")
        row.mark:SetTextColor(COL.ready[1], COL.ready[2], COL.ready[3])
        local extra = ""
        if kind == "craft" and entry.profession then
          extra = "  |cff808792" .. entry.profession .. "|r"
        elseif kind == "sell" and entry.qty and entry.qty > 0 then
          extra = "  |cff808792x" .. entry.qty .. "|r"
        end
        row.label:SetText((entry.name or "?") .. extra)
        row.label:SetTextColor(COL.body[1], COL.body[2], COL.body[3])
        local shade = (index % 2 == 0) and COL.rowB or COL.rowA
        row.bg:SetColorTexture(shade[1], shade[2], shade[3], shade[4])
      else
        row:Hide()
        row.entry = nil
      end
    end
  end

  PaintSubTabs(pane)
  return pane
end

local function EnsureActionFrame()
  if actionFrame then return actionFrame end
  local frame = CreateFrame("Frame", "AutoCrafterFrame", UIParent)
  frame:SetSize(FRAME_W, FRAME_H)
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  local bg = frame:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(COL.bg[1], COL.bg[2], COL.bg[3], COL.bg[4])
  FrameBorder(frame, 1)

  local titleBar = CreateFrame("Frame", nil, frame)
  titleBar:SetPoint("TOPLEFT", 1, -1)
  titleBar:SetPoint("TOPRIGHT", -1, -1)
  titleBar:SetHeight(27)
  titleBar:EnableMouse(true)
  local titleBg = titleBar:CreateTexture(nil, "BACKGROUND")
  titleBg:SetAllPoints()
  titleBg:SetColorTexture(0.08, 0.09, 0.11, 1)
  local title = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("LEFT", 12, 0)
  title:SetPoint("RIGHT", -28, 0)
  title:SetJustifyH("LEFT")
  title:SetTextColor(COL.title[1], COL.title[2], COL.title[3])
  title:SetText("Auto Crafter")
  frame.title = title
  local close = CreateFrame("Button", nil, titleBar, "UIPanelCloseButton")
  close:SetSize(20, 20)
  close:SetPoint("RIGHT", -2, 0)
  close:SetScript("OnClick", function()
    frameStayOpen = false
    frame:Hide()
  end)
  frame.close = close
  -- Movable via title bar only. Enabling drag on the whole frame steals
  -- clicks from Continue / tabs (especially when the button is disabled).
  frame:SetMovable(true)
  frame:EnableMouse(true)
  if frame.SetPropagateMouseClicks then frame:SetPropagateMouseClicks(false) end
  titleBar:EnableMouse(true)
  titleBar:RegisterForDrag("LeftButton")
  titleBar:SetScript("OnDragStart", function() frame:StartMoving() end)
  titleBar:SetScript("OnDragStop", function()
    frame:StopMovingOrSizing()
    local point, _, rel, x, y = frame:GetPoint(1)
    EnsureDB().suggestPoint = { point, rel, x, y }
  end)

  local tabBar = CreateFrame("Frame", nil, frame)
  tabBar:SetPoint("TOPLEFT", 8, -32)
  tabBar:SetPoint("TOPRIGHT", -8, -32)
  tabBar:SetHeight(24)
  frame.tabs = {}
  local tabW = 104
  for index, id in ipairs(TAB_ORDER) do
    local btn = CreateFrame("Button", nil, tabBar)
    btn:SetSize(tabW, 24)
    btn:SetPoint("LEFT", (index - 1) * (tabW + 4), 0)
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints()
    btn.fs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.fs:SetPoint("CENTER")
    btn.fs:SetText(TAB_LABEL[id])
    btn.underline = btn:CreateTexture(nil, "ARTWORK")
    btn.underline:SetColorTexture(COL.accent[1], COL.accent[2], COL.accent[3], 1)
    btn.underline:SetPoint("BOTTOMLEFT", 1, 0)
    btn.underline:SetPoint("BOTTOMRIGHT", -1, 0)
    btn.underline:SetHeight(2)
    btn.underline:Hide()
    btn:SetScript("OnClick", function()
      frameStayOpen = true
      ShowTab(id)
    end)
    frame.tabs[id] = btn
  end

  local body = CreateFrame("Frame", nil, frame)
  body:SetPoint("TOPLEFT", 0, -60)
  body:SetPoint("BOTTOMRIGHT", 0, 0)
  queuePane = CreateFrame("Frame", nil, body)
  queuePane:SetAllPoints()
  queuePane:EnableMouse(false)
  local queueLinkCheck = CreateFrame("CheckButton", nil, queuePane, "UICheckButtonTemplate")
  queueLinkCheck:SetSize(22, 22)
  queueLinkCheck:SetPoint("TOPLEFT", 6, -2)
  queueLinkCheck:SetChecked(LinkIsShown())
  queueLinkCheck:SetScript("OnClick", OnLinkCheckClick)
  -- CheckButton must receive clicks even though queuePane ignores mouse.
  queueLinkCheck:EnableMouse(true)
  local queueLinkLabel = queuePane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  queueLinkLabel:SetPoint("LEFT", queueLinkCheck, "RIGHT", 2, 0)
  queueLinkLabel:SetTextColor(COL.body[1], COL.body[2], COL.body[3])
  queueLinkLabel:SetText(LinkIsShown() and "Data link on" or "Data link off")
  queuePane.linkCheck = queueLinkCheck
  queuePane.linkLabel = queueLinkLabel
  local hint = queuePane:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  hint:Hide()
  frame.hint = hint
  local empty = queuePane:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  empty:SetJustifyH("LEFT")
  empty:SetWordWrap(true)
  empty:SetTextColor(COL.dim[1], COL.dim[2], COL.dim[3])
  empty:SetText("Whitelist crafts and sells under Settings. Open a profession once so recipes appear. At a vendor, Continue (or =) sells then crafts.")
  empty:Hide()
  frame.empty = empty

  settingsPane = CreateFrame("Frame", nil, body)
  settingsPane:SetAllPoints()
  settingsPane:Hide()
  local sectionBar = CreateFrame("Frame", nil, settingsPane)
  sectionBar:SetPoint("TOPLEFT", 12, -2)
  sectionBar:SetPoint("TOPRIGHT", -12, -2)
  sectionBar:SetHeight(22)
  settingsPane.sectionTabs = {}
  local sectionW = 96
  for index, id in ipairs(SETTINGS_ORDER) do
    local btn = CreateFrame("Button", nil, sectionBar)
    btn:SetSize(sectionW, 22)
    btn:SetPoint("LEFT", (index - 1) * (sectionW + 4), 0)
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints()
    btn.fs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    btn.fs:SetPoint("CENTER")
    btn.fs:SetText(SETTINGS_LABEL[id])
    btn.underline = btn:CreateTexture(nil, "ARTWORK")
    btn.underline:SetColorTexture(COL.accent[1], COL.accent[2], COL.accent[3], 1)
    btn.underline:SetPoint("BOTTOMLEFT", 1, 0)
    btn.underline:SetPoint("BOTTOMRIGHT", -1, 0)
    btn.underline:SetHeight(2)
    btn.underline:Hide()
    btn:SetScript("OnClick", function()
      frameStayOpen = true
      ShowSettingsKind(id)
    end)
    settingsPane.sectionTabs[id] = btn
  end

  local dumpBtn = FlatButton(settingsPane, "Dump debug (copy)", FRAME_W - 24, 24)
  dumpBtn:SetPoint("BOTTOMLEFT", 12, 6)
  dumpBtn:SetPoint("BOTTOMRIGHT", -12, 6)
  LeftClicks(dumpBtn, function()
    if AutoCrafter.ShowDebugDump then AutoCrafter.ShowDebugDump() end
  end)
  settingsPane.dumpBtn = dumpBtn

  settingsContent = CreateFrame("Frame", nil, settingsPane)
  settingsContent:SetPoint("TOPLEFT", 0, -26)
  settingsContent:SetPoint("BOTTOMRIGHT", 0, 36)

  listPanes.craft = BuildListPane(settingsContent, "craft")
  listPanes.sell = BuildListPane(settingsContent, "sell")
  Place(frame, "suggestPoint", { "TOPRIGHT", "TOPRIGHT", -24, -180 })
  frame:Hide()
  actionFrame = frame
  ShowTab("queue", true)
  return frame
end

local function EnsureButtons()
  if actionButtons then return end
  local host = EnsureActionFrame()
  -- Parent to the window chrome (not queuePane) so step frames cannot cover it.
  local button = FlatButton(host, "Continue", FRAME_W - 24, 28)
  button:SetFrameStrata(host:GetFrameStrata() or "MEDIUM")
  button:SetFrameLevel((host:GetFrameLevel() or 0) + 50)
  button:ClearAllPoints()
  button:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 12, 10)
  button:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -12, 10)
  LeftClicks(button, function()
    if PlayerCasting() then
      if SpellStopCasting then pcall(SpellStopCasting) end
      StopCrafting()
      print("|cff33ff99Auto Crafter:|r stopped crafting.")
      return
    end
    -- Session still flagged but not casting (interrupted / stuck) — clear it.
    if crafting then StopCrafting(false) end
    if not button._enabled then
      if InCombatLockdown and InCombatLockdown() then
        print("|cffff4040Auto Crafter:|r leave combat to continue.")
      else
        print("|cff33ff99Auto Crafter:|r nothing to do — whitelist crafts/sells and keep mats in bags (reagent bag is OK).")
      end
      return
    end
    VendorArb.RunWorkStep()
  end)
  button:Show()
  actionButtons = { continue = button }
end

local function ContinueEnabled(jobs)
  if InCombatLockdown and InCombatLockdown() then return false end
  if IsActivelyCrafting() then return true end
  if jobs and #jobs > 0 then return true end
  if MerchantShown() and #SellablesInBags() > 0 then return true end
  return false
end

PaintContinueButton = function(cont, jobs)
  if not cont then return end
  -- Queue-only: on Settings it covers Dump debug.
  if activeTab ~= "queue" then
    cont:Hide()
    return
  end
  cont:Show()
  if IsActivelyCrafting() then
    cont:SetText("Stop")
    cont:SetEnabledState(true)
    cont._enabled = true
    cont:Enable()
    return
  end
  local canContinue = ContinueEnabled(jobs)
  cont:SetText(canContinue and "Continue"
    or (InCombatLockdown and InCombatLockdown() and "Continue (combat)" or "Continue"))
  cont:SetEnabledState(canContinue)
  cont:Enable()
end

local function EnsureVendorFrame()
  if vendorFrame then return vendorFrame end
  EnsureActionFrame()
  vendorFrame = CreateFrame("Frame", nil, queuePane)
  vendorFrame:SetSize(FRAME_W - 24, 40)
  vendorFrame:EnableMouse(false)
  vendorFrame.lines = {}
  vendorFrame:Hide()
  return vendorFrame
end

local queueEta

local function EnsureQueueEta()
  if queueEta then return queueEta end
  EnsureActionFrame()
  queueEta = queuePane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  queueEta:SetJustifyH("LEFT")
  queueEta:SetTextColor(COL.title[1], COL.title[2], COL.title[3])
  queueEta:Hide()
  return queueEta
end

local function EnsureCraftStepsFrame()
  if craftStepsFrame then return craftStepsFrame end
  EnsureActionFrame()
  craftStepsFrame = CreateFrame("Frame", nil, queuePane)
  craftStepsFrame:SetSize(FRAME_W - 24, 40)
  craftStepsFrame:EnableMouse(false)
  craftStepsFrame.lines = {}
  craftStepsFrame.bars = {}
  craftStepsFrame:Hide()
  return craftStepsFrame
end

local function PaneLine(frame, index)
  local line = frame.lines[index]
  if line then return line end
  line = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  line:SetJustifyH("LEFT")
  line:SetWordWrap(false)
  frame.lines[index] = line
  return line
end

local function ProgressBar(frame, index)
  local bar = frame.bars[index]
  if bar then return bar end
  bar = CreateFrame("StatusBar", nil, frame)
  bar:SetHeight(14)
  bar:EnableMouse(false)
  bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
  bar:SetStatusBarColor(COL.progress[1], COL.progress[2], COL.progress[3], COL.progress[4])
  bar:SetMinMaxValues(0, 1)
  bar.bg = bar:CreateTexture(nil, "BACKGROUND")
  bar.bg:SetAllPoints()
  bar.bg:SetColorTexture(0.07, 0.08, 0.10, 0.96)
  bar.border = bar:CreateTexture(nil, "BORDER")
  bar.border:SetColorTexture(COL.border[1], COL.border[2], COL.border[3], 0.8)
  bar.border:SetPoint("TOPLEFT", -1, 1)
  bar.border:SetPoint("BOTTOMRIGHT", 1, -1)
  bar.fill = bar:CreateTexture(nil, "ARTWORK")
  bar.fill:Hide()
  bar.label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  bar.label:SetPoint("LEFT", 6, 0)
  bar.label:SetPoint("RIGHT", -6, 0)
  bar.label:SetJustifyH("LEFT")
  bar.label:SetWordWrap(false)
  frame.bars[index] = bar
  return bar
end

local stepNumber = 0
local function BeginSteps() stepNumber = 0 end
local function NextStep(text)
  stepNumber = stepNumber + 1
  return stepNumber .. ". " .. text
end

local function PaintLineList(frame, rows, formatter, limit)
  if not rows or #rows == 0 then
    frame:Hide()
    return 0
  end
  local y = -4
  local count = 0
  limit = limit or 10
  local shown = math.min(#rows, limit)
  for index = 1, shown do
    count = count + 1
    local line = PaneLine(frame, count)
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", 12, y)
    line:SetPoint("RIGHT", -12, 0)
    local text, r, g, b = formatter(rows[index], index)
    line:SetTextColor(r or COL.body[1], g or COL.body[2], b or COL.body[3])
    line:SetText(text or "")
    line:Show()
    y = y - 16
  end
  if #rows > limit then
    count = count + 1
    local line = PaneLine(frame, count)
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", 12, y)
    line:SetPoint("RIGHT", -12, 0)
    line:SetTextColor(COL.dim[1], COL.dim[2], COL.dim[3])
    line:SetText((#rows - limit) .. " more")
    line:Show()
    y = y - 16
  end
  for index = count + 1, #frame.lines do frame.lines[index]:Hide() end
  if frame.bars then
    for index = 1, #frame.bars do frame.bars[index]:Hide() end
  end
  frame:SetHeight(math.max(20, 8 - y))
  frame:SetWidth(FRAME_W - 24)
  frame:Show()
  return frame:GetHeight()
end

local function BuildCraftProgressRows(jobs)
  local rows = {}
  local function enrich(spell, name, recipe, count, done, left, castSec, seconds, active)
    recipe = recipe or KnownRecipe(spell)
    rows[#rows + 1] = {
      spell = spell,
      name = name or (recipe and recipe.name) or ("Spell " .. tostring(spell)),
      recipe = recipe,
      itemId = recipe and recipe.itemId,
      outputQty = OutputQty(recipe),
      total = count,
      done = done,
      left = left,
      castSec = castSec,
      seconds = seconds,
      active = active,
    }
  end
  -- Idle always uses a fresh plan at 0/total — never leftover in-progress counts.
  if not crafting then
    craftProgress = nil
    for _, job in ipairs(jobs or {}) do
      local recipe = job.recipe or KnownRecipe(job.spell)
      local castSec = RecipeCastSeconds(recipe or job.spell)
      local count = tonumber(job.count) or 0
      enrich(job.spell, job.name, recipe, count, 0, count, castSec, count * castSec, false)
    end
    return rows
  end
  if not craftProgress then
    -- Prefer the full bag plan so ingredient steps are not lost when the live
    -- queue has already advanced to a final craft.
    local seed = BuildCraftPlan()
    if #(seed or {}) < #(jobs or {}) then seed = jobs end
    if #(seed or {}) < #(craftQueue or {}) then seed = craftQueue end
    craftProgress = SnapshotCraftProgress(seed)
  else
    ExpandCraftProgress(jobs)
    ExpandCraftProgress(craftQueue)
    -- Recover ingredient steps missing from a partial snapshot (queue already
    -- advanced to Dynamite). Mark them complete so totals do not inflate.
    local plan = BuildCraftPlan()
    local have = {}
    for _, spell in ipairs(craftProgress.order) do have[spell] = true end
    local live = craftQueue[1] and craftQueue[1].spell
    local missing = {}
    for _, job in ipairs(plan) do
      if job.spell and not have[job.spell] then
        missing[#missing + 1] = job
        have[job.spell] = true
      end
    end
    for index = #missing, 1, -1 do
      local job = missing[index]
      local spell = job.spell
      local total = math.max(1, tonumber(job.count) or 0)
      table.insert(craftProgress.order, 1, spell)
      craftProgress.names[spell] = job.name or ("Spell " .. tostring(spell))
      craftProgress.castSec[spell] = RecipeCastSeconds(job.recipe or spell)
      craftProgress.totals[spell] = total
      if live and live ~= spell then
        craftProgress.done[spell] = total
      else
        craftProgress.done[spell] = craftProgress.done[spell] or 0
      end
    end
  end
  local remaining = RemainingBySpell()
  local built = {}
  local liveSpell = (craftQueue[1] and craftQueue[1].spell)
    or (PlayerCasting() and craftPulse.spell)
    or craftPulse.spell
  for _, spell in ipairs(craftProgress.order) do
    local total = craftProgress.totals[spell] or 0
    local done = craftProgress.done[spell] or 0
    if done > total then done = total end
    local left = math.max(0, total - done)
    local queued = remaining[spell]
    -- Only shrink from the live queue when this spell is still queued.
    -- Missing from the queue means the step finished (or was skipped) — mark done,
    -- but keep the row so ingredient → final order stays visible.
    if queued ~= nil then
      if queued < left then
        left = queued
        done = math.max(0, total - left)
        craftProgress.done[spell] = done
      end
    elseif left > 0 and liveSpell and spell ~= liveSpell then
      -- Earlier step already popped off craftQueue while a later spell is live.
      done = total
      left = 0
      craftProgress.done[spell] = total
    end
    local recipe = KnownRecipe(spell)
    local castSec = craftProgress.castSec[spell] or RecipeCastSeconds(recipe or spell)
    local active = liveSpell and spell == liveSpell
    local partial = active and CurrentCastFraction(spell) or 0
    local doneSmooth = math.min(total, done + partial)
    local leftSmooth = math.max(0, total - doneSmooth)
    local seconds
    if partial > 0 and left > 0 then
      seconds = (1 - partial) * castSec + math.max(0, left - 1) * castSec
    else
      seconds = left * castSec
    end
    built[#built + 1] = {
      spell = spell,
      name = craftProgress.names[spell] or (recipe and recipe.name) or ("Spell " .. tostring(spell)),
      recipe = recipe,
      itemId = recipe and recipe.itemId,
      outputQty = OutputQty(recipe),
      total = total,
      done = doneSmooth,
      left = leftSmooth,
      castSec = castSec,
      seconds = seconds,
      active = active,
    }
  end
  -- Keep plan order (ingredients → finals). Do not hoist the active craft to #1,
  -- and keep completed earlier steps visible for the whole session.
  for _, row in ipairs(built) do
    if (row.total or 0) > 0 then
      rows[#rows + 1] = row
    end
  end
  if #rows == 0 and #built > 0 then
    rows[1] = built[1]
  end
  return rows
end

local function PaintVendorFrame(craftRows, stepOffset)
  local frame = EnsureVendorFrame()
  shownSell = ProjectedSellPlan(craftRows)
  if #shownSell == 0 then
    frame:Hide()
    return 0
  end
  local atVendor = MerchantShown()
  stepOffset = stepOffset or 0
  return PaintLineList(frame, shownSell, function(row, index)
    local prefix = string.format("%d. Sell ", stepOffset + index)
    if atVendor then
      return prefix .. row.name .. "  x" .. row.qty
    end
    return prefix .. row.name .. "  x" .. row.qty .. "  (at vendor)"
  end, 6)
end

local function PaintCraftStepsFrame(jobs, stepOffset)
  local frame = EnsureCraftStepsFrame()
  local rows = BuildCraftProgressRows(jobs)
  if #rows == 0 and crafting and shownCraft and #shownCraft > 0 then
    rows = shownCraft
  end
  shownCraft = rows
  stepOffset = stepOffset or 0
  if #rows == 0 then
    for index = 1, #(frame.bars or {}) do
      local bar = frame.bars[index]
      if bar then
        bar:SetValue(0)
        bar:Hide()
      end
    end
    frame:Hide()
    return 0, rows
  end

  local y = -2
  local limit = math.min(#rows, 8)
  for index = 1, limit do
    local row = rows[index]
    local bar = ProgressBar(frame, index)
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", 12, y)
    bar:SetPoint("RIGHT", -12, 0)
    local frac = 0
    if row.total and row.total > 0 then
      frac = math.max(0, math.min(1, (row.done or 0) / row.total))
    end
    bar:SetMinMaxValues(0, 1)
    bar:SetValue(0)
    bar:SetValue(frac)
    if row.active then
      bar:SetStatusBarColor(
        COL.progressActive[1], COL.progressActive[2], COL.progressActive[3], COL.progressActive[4]
      )
    elseif frac >= 1 then
      bar:SetStatusBarColor(
        COL.progressDone[1], COL.progressDone[2], COL.progressDone[3], COL.progressDone[4]
      )
    else
      bar:SetStatusBarColor(
        COL.progress[1], COL.progress[2], COL.progress[3], COL.progress[4]
      )
    end
    bar.label:SetText(string.format(
      "%d. Craft %s  %s · %s",
      stepOffset + index,
      row.name or "?",
      FormatProgressCount(row.done or 0, row.total or 0),
      FormatEta(row.seconds or 0)
    ))
    if row.active then
      bar.label:SetTextColor(1, 1, 1)
    else
      bar.label:SetTextColor(COL.body[1], COL.body[2], COL.body[3])
    end
    bar:Show()
    y = y - 20
  end
  if #rows > limit then
    local line = PaneLine(frame, 1)
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", 12, y)
    line:SetPoint("RIGHT", -12, 0)
    line:SetTextColor(COL.dim[1], COL.dim[2], COL.dim[3])
    line:SetText((#rows - limit) .. " more items")
    line:Show()
    y = y - 16
  elseif frame.lines[1] then
    frame.lines[1]:Hide()
  end
  for index = limit + 1, #frame.bars do
    frame.bars[index]:SetValue(0)
    frame.bars[index]:Hide()
  end
  for index = 2, #frame.lines do frame.lines[index]:Hide() end

  frame:SetHeight(math.max(28, 8 - y))
  frame:SetWidth(FRAME_W - 24)
  frame:Show()
  return frame:GetHeight(), rows
end

local function PaintQueueEta(craftRows)
  local eta = EnsureQueueEta()
  local totalLeft = 0
  local totalSec = 0
  local totalCrafts = 0
  for _, row in ipairs(craftRows or {}) do
    totalLeft = totalLeft + (row.left or 0)
    totalSec = totalSec + (row.seconds or 0)
    totalCrafts = totalCrafts + (row.total or 0)
  end
  local sellCount = #shownSell
  if totalCrafts < 1 and sellCount < 1 then
    eta:Hide()
    return 0
  end
  local parts = { "ETA " .. FormatEta(totalSec) }
  if sellCount > 0 then
    parts[#parts + 1] = sellCount .. (MerchantShown() and " sells ready" or " sells (need vendor)")
  end
  if crafting then
    parts[#parts + 1] = string.format("%d of %d crafts left", totalLeft, totalCrafts)
  elseif totalCrafts > 0 then
    parts[#parts + 1] = string.format("%d crafts", totalCrafts)
  end
  eta:SetText(table.concat(parts, " · "))
  eta:Show()
  return 18
end

local function JsonEscape(text)
  return (tostring(text or ""):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", " "))
end

local STRIP_PAYLOAD_MAX = 780

local function PublishRemote(jobs, craftRows, sellRows)
  if not VendorArb.ShowStatusStrip then return end
  if VendorArb.LinkShown and not VendorArb.LinkShown() then
    if VendorArb.HideStatusStrip then VendorArb.HideStatusStrip() end
    return
  end
  craftRows = craftRows or shownCraft or {}
  sellRows = sellRows or shownSell or {}
  local bagSells = SellablesInBags()
  local action, detail = "idle", "Nothing queued"
  if #bagSells > 0 then
    action, detail = "sell", bagSells[1].name .. " x" .. bagSells[1].qty
    if not MerchantShown() then detail = detail .. " (open vendor)" end
  elseif #jobs > 0 then
    action, detail = "craft", jobs[1].name .. " x" .. jobs[1].count
  elseif #craftRows > 0 then
    action, detail = "craft", (craftRows[1].name or "?") .. " x" .. tostring(math.ceil(craftRows[1].left or 0))
  end
  local live = IsActivelyCrafting() or (crafting and CraftBatchLive())
  if live then action = "craft" end
  local totalLeft, totalSec, totalCrafts = 0, 0, 0
  local craftStepParts, sellStepParts = {}, {}
  for index, row in ipairs(craftRows) do
    if index > 6 then break end
    local done = math.floor((row.done or 0) + 1e-9)
    local total = math.floor((row.total or 0) + 1e-9)
    local left = tonumber(row.left) or math.max(0, total - done)
    totalLeft = totalLeft + left
    totalSec = totalSec + (tonumber(row.seconds) or 0)
    totalCrafts = totalCrafts + total
    local frac = 0
    if total > 0 then frac = math.max(0, math.min(1, (row.done or 0) / total)) end
    local shortName = tostring(row.name or "?"):sub(1, 28)
    craftStepParts[#craftStepParts + 1] = string.format(
      '{"k":"c","n":"%s","d":%d,"t":%d,"a":%s,"f":%.2f}',
      JsonEscape(shortName),
      done,
      total,
      row.active and "true" or "false",
      frac
    )
  end
  -- Prefer bag sells for the strip when present (what = will actually sell).
  local sellSource = #bagSells > 0 and bagSells or sellRows
  for index, row in ipairs(sellSource) do
    if index > 4 then break end
    local shortName = tostring(row.name or "?"):sub(1, 28)
    sellStepParts[#sellStepParts + 1] = string.format(
      '{"k":"s","n":"%s","q":%d}',
      JsonEscape(shortName),
      tonumber(row.qty) or 0
    )
  end
  local afk = false
  if UnitIsAFK then afk = UnitIsAFK("player") and true or false end
  local etaSec = math.floor(totalSec + 0.5)
  local function build(stepParts)
    return string.format(
      '{"action":"%s","detail":"%s","crafting":%s,"live":%s,"afk":%s,"left":%d,"total":%d,"eta":%d,"selln":%d,"link":true,"steps":[%s]}',
      action,
      JsonEscape(tostring(detail):sub(1, 48)),
      crafting and "true" or "false",
      live and "true" or "false",
      afk and "true" or "false",
      math.floor(totalLeft + 0.5),
      math.floor(totalCrafts + 0.5),
      etaSec,
      #bagSells,
      table.concat(stepParts, ",")
    )
  end
  -- Fit under strip budget: crafts first, then sells, drop from the end if needed.
  local stepParts = {}
  for _, part in ipairs(craftStepParts) do stepParts[#stepParts + 1] = part end
  for _, part in ipairs(sellStepParts) do stepParts[#stepParts + 1] = part end
  local payload = build(stepParts)
  while #payload > STRIP_PAYLOAD_MAX and #stepParts > 0 do
    table.remove(stepParts)
    payload = build(stepParts)
  end
  if #payload > STRIP_PAYLOAD_MAX then
    payload = build({})
  end
  EnsureDB().remoteQueue = {
    t = time and time() or 0,
    action = action,
    detail = detail,
    crafting = crafting and true or false,
    live = live and true or false,
    afk = afk,
    left = math.floor(totalLeft + 0.5),
    total = math.floor(totalCrafts + 0.5),
    eta = etaSec,
    selln = #bagSells,
  }
  VendorArb._lastAction = action
  VendorArb.ShowStatusStrip(payload)
end

-- Lightweight bar/ETA refresh while crafting. Full PaintActions every tick
-- was resetting the Continue button hover and eating clicks.
PaintCraftProgressOnly = function()
  if not crafting or not actionFrame or not queuePane then return end
  if activeTab ~= "queue" then return end
  local jobs = CraftJobs()
  local rows = BuildCraftProgressRows(jobs)
  if #rows == 0 and shownCraft and #shownCraft > 0 then
    rows = shownCraft
  end
  shownCraft = rows
  local frame = EnsureCraftStepsFrame()
  if #rows == 0 then
    frame:Hide()
  else
    local limit = math.min(#rows, 8)
    for index = 1, limit do
      local row = rows[index]
      local bar = ProgressBar(frame, index)
      local frac = 0
      if row.total and row.total > 0 then
        frac = math.max(0, math.min(1, (row.done or 0) / row.total))
      end
      if row.active then
        local partial = CurrentCastFraction(row.spell)
        if partial > 0 and row.total > 0 then
          frac = math.max(0, math.min(1, ((row.done or 0) + partial) / row.total))
        end
      end
      bar:SetMinMaxValues(0, 1)
      bar:SetValue(frac)
      if row.active then
        bar:SetStatusBarColor(
          COL.progressActive[1], COL.progressActive[2], COL.progressActive[3], COL.progressActive[4]
        )
        bar.label:SetTextColor(1, 1, 1)
      elseif frac >= 1 then
        bar:SetStatusBarColor(
          COL.progressDone[1], COL.progressDone[2], COL.progressDone[3], COL.progressDone[4]
        )
        bar.label:SetTextColor(COL.body[1], COL.body[2], COL.body[3])
      else
        bar:SetStatusBarColor(
          COL.progress[1], COL.progress[2], COL.progress[3], COL.progress[4]
        )
        bar.label:SetTextColor(COL.body[1], COL.body[2], COL.body[3])
      end
      bar.label:SetText(string.format(
        "%d. Craft %s  %s · %s",
        index,
        row.name or "?",
        FormatProgressCount(row.done or 0, row.total or 0),
        FormatEta(row.seconds or 0)
      ))
      bar:Show()
    end
    for index = limit + 1, #(frame.bars or {}) do
      frame.bars[index]:Hide()
    end
    frame:Show()
    -- Full PaintActions can flash the empty label mid-cast; clear it whenever
    -- bars are visible again.
    if actionFrame.empty then actionFrame.empty:Hide() end
  end
  PaintQueueEta(rows)
  PaintContinueButton(actionButtons and actionButtons.continue, jobs)
  craftRemoteAccum = craftRemoteAccum + CRAFT_UI_TICK
  if craftRemoteAccum >= 1.0 then
    craftRemoteAccum = 0
    PublishRemote(jobs, rows, shownSell)
  end
end

EnsureCraftProgressTicker = function()
  if craftTickFrame then return end
  craftTickFrame = CreateFrame("Frame")
  VendorArb.KeepOffscreen(craftTickFrame)
  craftTickFrame:SetScript("OnUpdate", function(_, elapsed)
    if not crafting then
      craftTickAccum = 0
      craftRemoteAccum = 0
      return
    end
    craftTickAccum = craftTickAccum + (elapsed or 0)
    if craftTickAccum < CRAFT_UI_TICK then return end
    craftTickAccum = craftTickAccum - CRAFT_UI_TICK
    if craftTickAccum > CRAFT_UI_TICK then craftTickAccum = 0 end
    local ok, err = pcall(PaintCraftProgressOnly)
    if not ok then
      print("|cffff4040Auto Crafter:|r progress tick error: " .. tostring(err))
    end
  end)
end

function VendorArb.DebugLogEnabled()
  return EnsureDB().debugLog == true
end

local function StepLog(msg)
  local ring = VendorArb._stepLog
  if type(ring) ~= "table" then
    ring = {}
    VendorArb._stepLog = ring
  end
  ring[#ring + 1] = tostring(msg or "")
  while #ring > 12 do table.remove(ring, 1) end
  if VendorArb.DebugLogEnabled() then
    print("|cff66ccffAuto Crafter =|r " .. tostring(msg))
  end
end
VendorArb.StepLog = StepLog
function VendorArb.StepLogTail()
  local ring = VendorArb._stepLog
  if type(ring) ~= "table" or #ring == 0 then return "" end
  return table.concat(ring, " · ")
end

function VendorArb.PaintActions()
  if paintingActions then
    repaintActions = true
    return
  end
  paintingActions = true
  local ok, err = pcall(function()
    bagCounts = nil
    if not crafting then ResetIdleCraftProgress() end
    local host = EnsureActionFrame()
    EnsureButtons()
    local jobs = CraftJobs()
    -- Build craft rows first so sell projection can include upcoming outputs.
    local craftRows = BuildCraftProgressRows(jobs)
    local sellPlan = ProjectedSellPlan(craftRows)
    local bagSells = SellablesInBags()
    -- Only put sells above crafts when those items are already in bags.
    -- Projected sells (outputs you still need to craft) stay after crafts.
    local sellFirst = (not crafting) and #bagSells > 0
    local craftOffset, sellOffset
    if sellFirst then
      sellOffset, craftOffset = 0, #sellPlan
    else
      craftOffset, sellOffset = 0, #craftRows
    end
    local craftHeight
    craftHeight, craftRows = PaintCraftStepsFrame(jobs, craftOffset)
    craftRows = craftRows or shownCraft or {}
    local vendorHeight = PaintVendorFrame(craftRows, sellOffset)
    local etaHeight = PaintQueueEta(craftRows)
    local cont = actionButtons.continue
    local canContinue = ContinueEnabled(jobs)
    PaintContinueButton(cont, jobs)
    cont:SetFrameStrata(host:GetFrameStrata() or "MEDIUM")
    cont:SetFrameLevel((host:GetFrameLevel() or 0) + 50)
    cont:ClearAllPoints()
    cont:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 12, 10)
    cont:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -12, 10)
    cont:SetHeight(28)

    SyncLinkChecks()

    -- Leave room for the data-link checkbox at the top of the queue.
    local y = -28
    local eta = EnsureQueueEta()
    if eta:IsShown() then
      eta:ClearAllPoints()
      eta:SetPoint("TOPLEFT", queuePane, "TOPLEFT", 12, y)
      eta:SetPoint("TOPRIGHT", queuePane, "TOPRIGHT", -12, y)
      y = y - etaHeight - 4
    end
    local function placeCraft()
      if craftStepsFrame and craftStepsFrame:IsShown() then
        craftStepsFrame:ClearAllPoints()
        craftStepsFrame:SetPoint("TOPLEFT", queuePane, "TOPLEFT", 0, y)
        y = y - craftHeight - 4
      end
    end
    local function placeSell()
      if vendorFrame and vendorFrame:IsShown() then
        vendorFrame:ClearAllPoints()
        vendorFrame:SetPoint("TOPLEFT", queuePane, "TOPLEFT", 0, y)
        y = y - vendorHeight - 4
      end
    end
    if sellFirst then
      placeSell()
      placeCraft()
    else
      placeCraft()
      placeSell()
    end

    local hasQueueContent = eta:IsShown()
      or (vendorFrame and vendorFrame:IsShown())
      or (craftStepsFrame and craftStepsFrame:IsShown())
      or crafting
      or (shownCraft and #shownCraft > 0)
    -- Never flash "No craftable whitelist" over a live craft session.
    if crafting or hasQueueContent then
      host.empty:Hide()
    else
      host.empty:Show()
      host.empty:ClearAllPoints()
      host.empty:SetPoint("TOPLEFT", queuePane, "TOPLEFT", 12, -28)
      host.empty:SetPoint("TOPRIGHT", queuePane, "TOPRIGHT", -12, -60)
      local hasCraftWl = false
      for _ in pairs(CraftWhitelist()) do hasCraftWl = true break end
      if hasCraftWl then
        host.empty:SetText("No craftable whitelist recipes with current bags. Open the profession window once to refresh reagents, then use Settings → Dump debug.")
      else
        host.empty:SetText("Whitelist crafts and sells under Settings. Open a profession once so recipes appear. At a vendor, Continue (or =) sells then crafts.")
      end
    end
    PaintTabs(host)
    queuePane:SetShown(activeTab == "queue")
    if settingsPane then settingsPane:SetShown(activeTab == "settings") end
    PaintSettingsTabs()
    for key, pane in pairs(listPanes) do
      pane:SetShown(activeTab == "settings" and key == settingsKind)
      if activeTab == "settings" and key == settingsKind and pane.Paint then pane:Paint() end
    end
    host:SetSize(FRAME_W, FRAME_H)
    host:SetShown(frameStayOpen or hasQueueContent or canContinue or activeTab ~= "queue")
    PublishRemote(jobs, craftRows, shownSell)
  end)
  paintingActions = false
  if not ok then
    print("|cffff4040Auto Crafter:|r PaintActions error: " .. tostring(err))
  end
  if repaintActions then
    repaintActions = false
    if C_Timer and C_Timer.After then C_Timer.After(0, VendorArb.PaintActions) end
  end
end

function VendorArb.RefreshActions()
  VendorArb.PaintActions()
end

function VendorArb.RunWorkStep()
  if InCombatLockdown and InCombatLockdown() then
    print("|cffff4040Auto Crafter:|r leave combat first.")
    return
  end
  bagCounts = nil
  StepLog("RunWorkStep")
  local bagSells = SellablesInBags()
  if crafting then
    if BagsFull() and MerchantShown() and #bagSells > 0 then
      SellOutputs()
      VendorArb.RefreshActions()
      return
    end
    PumpCraft()
    return
  end
  -- Idle: sell at vendor first; otherwise craft while bag space remains.
  -- Only nag about the vendor when bags are full (or there is nothing to craft).
  if #bagSells > 0 and MerchantShown() then
    SellOutputs()
    VendorArb.RefreshActions()
    return
  end
  local jobs = BuildCraftPlan()
  if #jobs > 0 and not BagsFull() then
    StartCrafting(jobs)
    return
  end
  if #bagSells > 0 and not MerchantShown() then
    print("|cff33ff99Auto Crafter:|r "
      .. tostring(bagSells[1].name) .. " x" .. tostring(bagSells[1].qty)
      .. (BagsFull() and " — bags full, talk to a vendor, then press =."
        or " ready to sell — talk to a vendor, then press =."))
    VendorArb.RefreshActions()
    return
  end
  if #jobs > 0 and BagsFull() then
    print("|cffff4040Auto Crafter:|r bags full — sell or make space, then press =.")
    VendorArb.RefreshActions()
    return
  end
  print("|cff33ff99Auto Crafter:|r nothing to sell or craft.")
  VendorArb.RefreshActions()
end

function VendorArb.NextSecureMacro()
  -- No secure targeting/DE; insecure RunWorkStep handles sell + craft.
  return nil, true
end

function VendorArb.EnsureEqualMacro()
  if InCombatLockdown and InCombatLockdown() then return end
  if not EditMacro or not GetMacroInfo then return end
  local body = "/click VendorArbStepButton LeftButton"
  for index = 1, (MAX_ACCOUNT_MACROS or 120) do
    local name, _, existing = GetMacroInfo(index)
    if name and existing and existing:lower():find("vendorarbstepbutton", 1, true) then
      pcall(EditMacro, index, name, nil, body)
      VendorArb._macroBody = body
      return
    end
  end
end

local function ArmStepButton(body)
  local step = _G.VendorArbStepButton
  if not step then return end
  if body and body ~= "" then
    step:SetAttribute("type1", "macro")
    step:SetAttribute("macrotext1", body)
  else
    step:SetAttribute("type1", "macro")
    step:SetAttribute("macrotext1", "")
  end
end

local function BootEqualKey()
  local stepButton = CreateFrame("Button", "VendorArbStepButton", UIParent, "SecureActionButtonTemplate")
  stepButton:SetSize(1, 1)
  stepButton:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -200, 200)
  stepButton:RegisterForClicks("AnyUp")
  stepButton:SetAttribute("type1", "macro")
  stepButton:SetAttribute("macrotext1", "")
  stepButton:EnableMouse(false)
  stepButton:SetAlpha(0)
  stepButton:Show()
  VendorArb.KeepOffscreen(stepButton)

  local workButton = CreateFrame("Button", "VendorArbWorkButton", UIParent)
  workButton:SetSize(1, 1)
  workButton:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -200, 200)
  workButton:RegisterForClicks("LeftButtonUp")
  workButton:SetScript("OnClick", function(_, mouseButton)
    VendorArb.RunWorkStep()
  end)
  workButton:EnableMouse(false)
  workButton:SetAlpha(0)
  workButton:Show()
  VendorArb.KeepOffscreen(workButton)

  stepButton:SetScript("PreClick", function(self)
    if InCombatLockdown and InCombatLockdown() then return end
    ArmStepButton("")
    VendorArb._armedStep = "work"
  end)
  stepButton:SetScript("PostClick", function()
    if InCombatLockdown and InCombatLockdown() then return end
    -- Hide link sets showLink=false; = should turn the strip back on first.
    if VendorArb.LinkShown and not VendorArb.LinkShown() then
      if VendorArb.SetLinkShown then VendorArb.SetLinkShown(true) end
      VendorArb.EnsureEqualMacro()
      return
    end
    VendorArb.RunWorkStep()
    VendorArb.EnsureEqualMacro()
    if C_Timer and C_Timer.After then
      C_Timer.After(0.2, VendorArb.RefreshActions)
    end
  end)
  VendorArb._eqBound = true
  VendorArb.EnsureEqualMacro()
end

local events = CreateFrame("Frame")
events:RegisterEvent("MERCHANT_SHOW")
events:RegisterEvent("MERCHANT_CLOSED")
events:RegisterEvent("MERCHANT_UPDATE")
events:RegisterEvent("BAG_UPDATE")
events:RegisterEvent("TRADE_SKILL_SHOW")
events:RegisterEvent("TRADE_SKILL_CLOSE")
events:RegisterEvent("UNIT_SPELLCAST_START")
events:RegisterEvent("UNIT_SPELLCAST_STOP")
events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
events:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
VendorArb.KeepOffscreen(events)
events:SetScript("OnEvent", function(_, event, unit, arg2, arg3)
  if event == "MERCHANT_SHOW" then merchantOpen = true end
  if event == "MERCHANT_CLOSED" then merchantOpen = false end
  if event == "BAG_UPDATE" or event:find("MERCHANT", 1, true) then
    bagCounts = nil
  end
  if event == "TRADE_SKILL_SHOW" then
    ScanOpenProfession()
  end
  if event == "TRADE_SKILL_CLOSE" and crafting then
    -- Profession closed mid-queue — keep plan but refresh bars immediately.
    ClearCraftPulse()
  end
  if event:find("UNIT_SPELLCAST", 1, true) then
    if unit == "player" then
      local spellId = tonumber(arg3) or tonumber(arg2) or craftPulse.spell
      if event == "UNIT_SPELLCAST_START" then
        craftPulse.castStarted = (GetTime and GetTime()) or nil
        if spellId then craftPulse.spell = spellId end
        NoteCraftActivity(craftPulse.spell)
      elseif event == "UNIT_SPELLCAST_SUCCEEDED"
        or event == "UNIT_SPELLCAST_STOP"
        or event == "UNIT_SPELLCAST_INTERRUPTED" then
        if craftPulse.castStarted and (spellId or craftPulse.spell) then
          local now = (GetTime and GetTime()) or craftPulse.castStarted
          LearnCastSeconds(spellId or craftPulse.spell, now - craftPulse.castStarted)
        end
        craftPulse.castStarted = nil
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
          NoteCraftActivity(spellId or craftPulse.spell)
          NoteCraftSuccess(spellId or craftPulse.spell)
          MarkCraftEnded()
        elseif event == "UNIT_SPELLCAST_INTERRUPTED" and crafting then
          -- Moving / cancelling ends the craft session — Stop must not stick.
          lastCraftEndAt = 0
          ClearCraftPulse()
          StopCrafting()
        elseif event == "UNIT_SPELLCAST_STOP" and crafting and not PlayerCasting() then
          -- Normal finish path (often after SUCCEEDED). Start the not-craft grace
          -- so sequential crafts do not flicker Stop → Continue → Stop.
          MarkCraftEnded()
          if not (craftQueue[1] and craftQueue[1].waiting) then
            ClearCraftPulse()
          end
        end
      end
    end
  end
  -- While casting or in the post-craft grace, the lightweight ticker owns bars.
  local light = IsActivelyCrafting() and event:find("UNIT_SPELLCAST", 1, true)
  if light then
    if PaintCraftProgressOnly then pcall(PaintCraftProgressOnly) end
  elseif VendorArb.PaintActions then
    if C_Timer and C_Timer.After then
      C_Timer.After(0, VendorArb.PaintActions)
    else
      VendorArb.PaintActions()
    end
  end
end)

local function ToggleUI()
  local host = EnsureActionFrame()
  if host:IsShown() and frameStayOpen then
    frameStayOpen = false
    host:Hide()
    return
  end
  frameStayOpen = true
  ShowTab("queue")
  host:Show()
  if VendorArb.PaintActions then VendorArb.PaintActions() end
end
VendorArb.ToggleWindow = ToggleUI
AutoCrafter.ToggleWindow = ToggleUI

local function MinimapAngle()
  local angle = EnsureDB().minimapAngle
  angle = tonumber(angle)
  if not angle then return 220 end
  return angle
end

local function PlaceMinimap(button, angle)
  if not button or not Minimap then return end
  angle = math.rad(angle or MinimapAngle())
  local radius = (Minimap:GetWidth() / 2) + 8
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local minimapDragging = false

local function BuildMinimap()
  if _G.AutoCrafterMinimapButton or not Minimap then return end
  local button = CreateFrame("Button", "AutoCrafterMinimapButton", Minimap)
  button:SetSize(31, 31)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel((Minimap:GetFrameLevel() or 0) + 8)
  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")
  button:RegisterForClicks("LeftButtonUp")
  button:RegisterForDrag("LeftButton")
  if button.SetPropagateMouseClicks then button:SetPropagateMouseClicks(false) end

  local icon = button:CreateTexture(nil, "BACKGROUND")
  icon:SetSize(20, 20)
  icon:SetPoint("TOPLEFT", 7, -5)
  icon:SetTexture("Interface\\Icons\\INV_Hammer_20")
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  if icon.SetMask then
    icon:SetMask("Interface\\CharacterFrame\\TempPortraitAlphaMask")
  end

  local ring = button:CreateTexture(nil, "OVERLAY")
  ring:SetSize(53, 53)
  ring:SetPoint("TOPLEFT")
  ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

  PlaceMinimap(button, MinimapAngle())
  button:SetScript("OnClick", function()
    if minimapDragging then
      minimapDragging = false
      return
    end
    ToggleUI()
  end)
  button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Auto Crafter", COL.accent[1], COL.accent[2], COL.accent[3])
    GameTooltip:AddLine("Click to open", COL.body[1], COL.body[2], COL.body[3])
    GameTooltip:AddLine("Drag to move", COL.dim[1], COL.dim[2], COL.dim[3])
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function()
    if GameTooltip then GameTooltip:Hide() end
  end)
  button:SetScript("OnDragStart", function(self)
    minimapDragging = true
    if GameTooltip then GameTooltip:Hide() end
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local scale = Minimap:GetEffectiveScale()
      local cx, cy = GetCursorPosition()
      local deg = math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360
      EnsureDB().minimapAngle = math.floor(deg + 0.5)
      PlaceMinimap(self, deg)
    end)
  end)
  button:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
  end)
  button:Show()
end

BootEqualKey()
local function BootUi()
  BuildMinimap()
  EnsureActionFrame()
  if VendorArb.PaintActions then VendorArb.PaintActions() end
end
if C_Timer and C_Timer.After then
  C_Timer.After(0.5, BootUi)
else
  BootUi()
end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
  BuildMinimap()
end)
VendorArb.KeepOffscreen(login)

local function SortedKeys(map)
  local keys = {}
  for key in pairs(map or {}) do keys[#keys + 1] = key end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  return keys
end

local function FormatReagents(reagents)
  local parts = {}
  for _, reagent in ipairs(NormalizeReagents(reagents)) do
    parts[#parts + 1] = string.format("{%s,%s}", tostring(reagent[1]), tostring(reagent[2] or 1))
  end
  if #parts == 0 then return "[]" end
  return "[" .. table.concat(parts, ",") .. "]"
end

local function BuildDebugDump()
  bagCounts = nil
  RefreshBags()
  -- Ensure whitelist reagents (e.g. wool in reagent bag) are topped up before counts.
  TopUpBagCountsForRecipes(select(1, WhitelistRecipeIndex()))
  local lines = {}
  local function add(fmt, ...)
    lines[#lines + 1] = select("#", ...) > 0 and string.format(fmt, ...) or tostring(fmt)
  end
  add("=== Auto Crafter Debug Dump ===")
  add("version=Actions.lua")
  add("time=%s", date and date("%Y-%m-%d %H:%M:%S") or tostring((GetTime and GetTime()) or "?"))
  add("activeTab=%s settingsKind=%s", tostring(activeTab), tostring(settingsKind))
  add("crafting=%s craftPulse.active=%s craftPulse.spell=%s",
    tostring(crafting),
    tostring(craftPulse and craftPulse.active),
    tostring(craftPulse and craftPulse.spell))
  add("merchantOpen=%s MerchantShown=%s", tostring(merchantOpen), tostring(MerchantShown()))
  add("freeBagSlots=%s bagsFull=%s", tostring(FreeBagSlots()), tostring(BagsFull()))
  do
    local bagIds = PlayerBagIds()
    local parts = {}
    for _, bag in ipairs(bagIds) do
      parts[#parts + 1] = string.format("%s:%s", tostring(bag), tostring(BagSlotCount(bag)))
    end
    add("playerBags=%s", table.concat(parts, ","))
    add(
      "NUM_BAG_SLOTS=%s NUM_REAGENTBAG_SLOTS=%s REAGENTBAG_CONTAINER=%s Enum.ReagentBag=%s",
      tostring(NUM_BAG_SLOTS),
      tostring(NUM_REAGENTBAG_SLOTS),
      tostring(REAGENTBAG_CONTAINER),
      tostring(Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag)
    )
    add("wool2592 scan=%s api=%s", tostring(bagCounts[2592] or 0), tostring(ApiItemCount(2592) or "nil"))
  end
  add("craftQueueLen=%s", tostring(craftQueue and #craftQueue or 0))
  if craftQueue then
    for index, job in ipairs(craftQueue) do
      add(
        "craftQueue[%d] spell=%s name=%s count=%s issued=%s waiting=%s",
        index,
        tostring(job.spell),
        tostring(job.name),
        tostring(job.count),
        tostring(job.issued),
        tostring(job.waiting)
      )
    end
  end
  if craftProgress and craftProgress.order then
    add("craftProgress.order=%s", table.concat((function()
      local parts = {}
      for _, spell in ipairs(craftProgress.order) do
        parts[#parts + 1] = tostring(spell)
      end
      return parts
    end)(), ","))
    for _, spell in ipairs(craftProgress.order) do
      add(
        "craftProgress[%s] name=%s done=%s total=%s",
        tostring(spell),
        tostring(craftProgress.names and craftProgress.names[spell]),
        tostring(craftProgress.done and craftProgress.done[spell]),
        tostring(craftProgress.totals and craftProgress.totals[spell])
      )
    end
  else
    add("craftProgress=nil")
  end

  add("")
  add("-- Craft whitelist --")
  local craftWl = CraftWhitelist()
  local craftKeys = SortedKeys(craftWl)
  if #craftKeys == 0 then
    add("(empty)")
  else
    for _, key in ipairs(craftKeys) do
      add("spell=%s name=%s", tostring(key), tostring(craftWl[key]))
    end
  end

  add("")
  add("-- Sell whitelist --")
  local sellWl = SellWhitelist()
  local sellKeys = SortedKeys(sellWl)
  if #sellKeys == 0 then
    add("(empty)")
  else
    for _, key in ipairs(sellKeys) do
      add("itemId=%s name=%s bags=%s", tostring(key), tostring(sellWl[key]), tostring(ItemCount(tonumber(key) or key)))
    end
  end

  add("")
  local known = EnsureDB().knownRecipes
  local knownList = KnownRecipes()
  add("-- Known recipes (%d) --", #knownList)
  if #knownList == 0 then
    add("(empty — open Engineering/profession once)")
  else
    for _, entry in ipairs(knownList) do
      local reagents = NormalizeReagents(entry.reagents)
      local craftable = CraftableCount(entry)
      add(
        "spell=%s name=%s itemId=%s out=%s castSec=%s reagents=%s craftable=%s known=%s prof=%s",
        tostring(entry.spell),
        tostring(entry.name or "?"),
        tostring(entry.itemId or "?"),
        tostring(entry.outputQty or 1),
        tostring(entry.castSec or "?"),
        FormatReagents(reagents),
        tostring(craftable),
        tostring(SpellKnown(entry.spell)),
        tostring(entry.profession or "?")
      )
      for _, reagent in ipairs(reagents) do
        add("  reagent item=%s need=%s bags=%s name=%s",
          tostring(reagent[1]),
          tostring(reagent[2] or 1),
          tostring(ItemCount(reagent[1])),
          tostring(ItemName(reagent[1])))
      end
    end
  end

  add("")
  add("-- Whitelist craftability --")
  if #craftKeys == 0 then
    add("(no craft whitelist)")
  else
    for _, key in ipairs(craftKeys) do
      local spell = tonumber(key) or key
      local recipe = known[tostring(spell)] or known[spell]
      if not recipe then
        add("spell=%s MISSING knownRecipes entry name=%s", tostring(spell), tostring(craftWl[key]))
      else
        add(
          "spell=%s name=%s reagents=%s craftable=%s itemId=%s",
          tostring(spell),
          tostring(recipe.name or craftWl[key]),
          FormatReagents(recipe.reagents),
          tostring(CraftableCount(recipe)),
          tostring(recipe.itemId or "?")
        )
      end
    end
  end

  add("")
  local plan = BuildCraftPlan()
  add("-- Current craft queue / plan (%d jobs) --", #plan)
  if #plan == 0 then
    add("(empty)")
  else
    for _, job in ipairs(plan) do
      add("job spell=%s name=%s count=%s", tostring(job.spell), tostring(job.name), tostring(job.count))
    end
  end

  add("")
  local bagSells = SellablesInBags()
  add("-- Sellables in bags now (%d) --", #bagSells)
  if #bagSells == 0 then
    add("(empty)")
  else
    for _, row in ipairs(bagSells) do
      add("sell item=%s name=%s qty=%s", tostring(row.itemId), tostring(row.name), tostring(row.qty or row.count))
    end
  end
  local projected = ProjectedSellPlan(plan)
  add("-- Projected sells after crafts (%d) --", #projected)
  if #projected == 0 then
    add("(empty)")
  else
    for _, row in ipairs(projected) do
      add("sell item=%s name=%s qty=%s", tostring(row.itemId), tostring(row.name), tostring(row.qty or row.count))
    end
  end

  add("")
  add("-- Inventory (non-zero bag stacks) --")
  RefreshBags()
  local bagKeys = SortedKeys(bagCounts or {})
  local anyBag = false
  for _, key in ipairs(bagKeys) do
    local qty = tonumber(bagCounts[key]) or 0
    if qty > 0 then
      anyBag = true
      local itemId = tonumber(key) or key
      add("item=%s qty=%s name=%s", tostring(itemId), tostring(qty), tostring(ItemName(itemId)))
    end
  end
  if not anyBag then add("(no counted items — bags empty or scan failed)") end

  add("")
  add("=== End Dump ===")
  return table.concat(lines, "\n")
end

local function EnsureDebugDumpFrame()
  if debugDumpFrame then return debugDumpFrame end
  local frame = CreateFrame("Frame", "AutoCrafterDebugDump", UIParent)
  frame:SetSize(520, 420)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetClampedToScreen(true)
  local bg = frame:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  bg:SetColorTexture(0.06, 0.07, 0.09, 0.96)
  FrameBorder(frame, 1)
  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 12, -10)
  title:SetText("Debug dump — Ctrl+A then Ctrl+C")
  title:SetTextColor(COL.title[1], COL.title[2], COL.title[3])
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetSize(20, 20)
  close:SetPoint("TOPRIGHT", -4, -4)
  close:SetScript("OnClick", function() frame:Hide() end)
  local scroll = CreateFrame("ScrollFrame", "AutoCrafterDebugScroll", frame, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 12, -32)
  scroll:SetPoint("BOTTOMRIGHT", -30, 40)
  local edit = CreateFrame("EditBox", "AutoCrafterDebugEdit", scroll)
  edit:SetMultiLine(true)
  edit:SetFontObject(GameFontHighlightSmall)
  edit:SetWidth(460)
  edit:SetAutoFocus(false)
  if edit.SetMaxLetters then edit:SetMaxLetters(0) end
  if edit.SetTextInsets then edit:SetTextInsets(4, 4, 4, 4) end
  edit:SetScript("OnEscapePressed", function(self)
    self:ClearFocus()
    frame:Hide()
  end)
  scroll:SetScrollChild(edit)
  frame.edit = edit
  local copyHint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  copyHint:SetPoint("BOTTOMLEFT", 12, 12)
  copyHint:SetPoint("BOTTOMRIGHT", -12, 12)
  copyHint:SetJustifyH("LEFT")
  copyHint:SetText("Paste the whole block into chat with the agent. Esc closes.")
  frame:Hide()
  frame:EnableMouse(true)
  frame:SetMovable(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  debugDumpFrame = frame
  return frame
end

function AutoCrafter.ShowDebugDump()
  local text = BuildDebugDump()
  local frame = EnsureDebugDumpFrame()
  local lines = 1
  for _ in string.gmatch(text, "\n") do lines = lines + 1 end
  frame.edit:SetHeight(math.max(360, lines * 14 + 20))
  frame.edit:SetText(text)
  frame.edit:HighlightText()
  frame.edit:SetFocus()
  frame:Show()
  print("|cff33ff99Auto Crafter:|r debug dump ready — Ctrl+A, Ctrl+C in the popup, then paste here.")
end

SLASH_AUTOCRAFTER1 = "/ac"
SLASH_AUTOCRAFTER2 = "/autocrafter"
SlashCmdList.AUTOCRAFTER = function(msg)
  msg = type(msg) == "string" and msg:match("^%s*(.-)%s*$") or ""
  local lower = msg:lower()
  if lower == "debug" or lower == "dump" then
    AutoCrafter.ShowDebugDump()
    return
  end
  ToggleUI()
end

print("|cff33ff99Auto Crafter:|r loaded. /ac opens the queue. Settings → Dump debug (or /ac debug) for a copyable report.")
