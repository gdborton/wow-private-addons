-- Pixel status strip and = router. Button names stay VendorArb* so the account macro does not change.
AutoCrafter = AutoCrafter or {}
VendorArb = VendorArb or AutoCrafter

local function EnsureDB()
  AutoCrafterDB = AutoCrafterDB or {}
  return AutoCrafterDB
end

local CELL, COLS, MAX_ROWS = 4, 200, 12
local COLORS = {
  [0] = { 0, 0, 0 },
  [1] = { 0, 0, 1 },
  [2] = { 0, 1, 0 },
  [3] = { 0, 1, 1 },
  [4] = { 1, 0, 0 },
  [5] = { 1, 0, 1 },
  [6] = { 1, 1, 0 },
  [7] = { 1, 1, 1 },
}

local function Encode(id, payload)
  local len = #payload
  local bytes = {
    0xC7, 0x1A,
    math.floor(id / 256) % 256, id % 256,
    math.floor(len / 256) % 256, len % 256,
  }
  for i = 1, len do
    bytes[#bytes + 1] = payload:byte(i)
  end
  local s1, s2 = 0, 0
  for i = 3, 6 + len do
    s1 = (s1 + bytes[i]) % 255
    s2 = (s2 + s1) % 255
  end
  bytes[#bytes + 1] = s1
  bytes[#bytes + 1] = s2
  local cells, acc, nbits = {}, 0, 0
  for i = 1, #bytes do
    acc = acc * 256 + bytes[i]
    nbits = nbits + 8
    while nbits >= 3 do
      local shift = nbits - 3
      cells[#cells + 1] = math.floor(acc / 2 ^ shift) % 8
      nbits = shift
      acc = acc % 2 ^ nbits
    end
  end
  if nbits > 0 then
    cells[#cells + 1] = math.floor(acc * 2 ^ (3 - nbits)) % 8
  end
  return cells
end

local strip
local hideLink
local cellPool = {}
local lastPayload
local seq = 0

local function IgnoreMouse(frame)
  if not frame then return end
  frame:EnableMouse(false)
  if frame.SetMouseClickEnabled then frame:SetMouseClickEnabled(false) end
  if frame.SetMouseMotionEnabled then frame:SetMouseMotionEnabled(false) end
  if frame.SetPropagateMouseClicks then frame:SetPropagateMouseClicks(false) end
  if frame.SetPropagateMouseMotion then frame:SetPropagateMouseMotion(false) end
  if frame.SetHitRectInsets then frame:SetHitRectInsets(100000, 100000, 100000, 100000) end
end

local function EnsureHideLink(host)
  if hideLink then return hideLink end
  local button = CreateFrame("Button", "VendorArbHideLinkButton", UIParent, "UIPanelButtonTemplate")
  button:SetSize(72, 18)
  button:SetFrameStrata("HIGH")
  button:SetFrameLevel(50)
  button:SetText("Hide link")
  button:RegisterForClicks("LeftButtonUp")
  button:SetScript("OnClick", function(_, mouseButton)
    if VendorArb.LogClick then VendorArb.LogClick("hide data link", mouseButton or "LeftButton", true) end
    VendorArb.SetLinkShown(false)
  end)
  button:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Data link")
    GameTooltip:AddLine("Stops the sidecar from reading the strip and running steps.", 1, 1, 1, true)
    GameTooltip:AddLine("Press = to show it again.", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function()
    if GameTooltip then GameTooltip:Hide() end
  end)
  button:Hide()
  hideLink = button
  return button
end

local function PlaceHideLink(host, rows)
  local button = EnsureHideLink(host)
  button:ClearAllPoints()
  -- Sit just under the strip in screen space; strip uses its own scale.
  local scale = host:GetEffectiveScale() or 1
  local uiScale = UIParent:GetEffectiveScale() or 1
  local height = (rows or 1) * CELL * (scale / uiScale)
  button:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 4, -(height + 4))
  button:Show()
end

local function EnsureStrip()
  if strip then return strip end
  strip = CreateFrame("Frame", "VendorArbStatusStrip", UIParent)
  -- LOW: the sidecar samples top-left window pixels; HIGH can sit above the
  -- compositor path Forever's capture uses.
  strip:SetFrameStrata("LOW")
  strip:SetFrameLevel(0)
  if strip.SetToplevel then strip:SetToplevel(false) end
  local physH = 1080
  if GetPhysicalScreenSize then
    local _, height = GetPhysicalScreenSize()
    physH = height or physH
  end
  if physH < 1 then physH = 1080 end
  if strip.SetIgnoreParentScale then strip:SetIgnoreParentScale(true) end
  strip:SetScale(768 / physH)
  strip:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
  IgnoreMouse(strip)
  strip:SetScript("OnUpdate", function(self)
    IgnoreMouse(self)
  end)
  strip:Hide()
  return strip
end

function VendorArb.LinkShown()
  return not (EnsureDB().showLink == false)
end

function VendorArb.HideStatusStrip()
  lastPayload = nil
  if strip then strip:Hide() end
  if hideLink then hideLink:Hide() end
end

local BOOT_PAYLOAD = '{"action":"idle","detail":"Data link on","link":true}'

function VendorArb.StripIsShown()
  return strip and strip:IsShown() and true or false
end

function VendorArb.SetLinkShown(on)
  -- Normalize Forever/classic check values (true/false/1/nil).
  on = on == true or on == 1
  local wasVisible = strip and strip:IsShown()
  EnsureDB().showLink = on
  if not on then
    VendorArb.HideStatusStrip()
  else
    -- Show immediately even if PaintActions is wedged or errors later.
    if not wasVisible then
      lastPayload = nil
      VendorArb.ShowStatusStrip(BOOT_PAYLOAD)
      print("|cff33ff99Vendor Arb:|r data link shown (top-left). Press = again for work.")
    elseif not lastPayload then
      VendorArb.ShowStatusStrip(BOOT_PAYLOAD)
    end
  end
  if VendorArb.PaintActions then
    local ok, err = pcall(VendorArb.PaintActions)
    if not ok then
      print("|cffff4040Vendor Arb:|r could not refresh after link toggle: " .. tostring(err))
    end
  end
end

function VendorArb.ShowStatusStrip(payload)
  if not VendorArb.LinkShown() then
    VendorArb.HideStatusStrip()
    return
  end
  if not payload or payload == "" then return end
  -- Never mid-cut JSON — callers must pass a complete payload that fits.
  if #payload > 800 then
    print("|cffff4040Auto Crafter:|r status strip payload too large (" .. #payload .. "b); skipped.")
    return
  end
  if payload == lastPayload and strip and strip:IsShown() then
    if hideLink and not hideLink:IsShown() then
      local rows = math.min(MAX_ROWS, math.max(1, math.ceil((strip:GetHeight() or CELL) / CELL)))
      PlaceHideLink(strip, rows)
    end
    return
  end
  lastPayload = payload
  seq = (seq % 65535) + 1
  local cells = Encode(seq, payload)
  local rows = math.min(MAX_ROWS, math.max(1, math.ceil(#cells / COLS)))
  local host = EnsureStrip()
  host:SetFrameStrata("LOW")
  host:SetSize(COLS * CELL, rows * CELL)
  local shown = rows * COLS
  for i = 1, shown do
    local swatch = cellPool[i]
    if not swatch then
      swatch = host:CreateTexture(nil, "OVERLAY")
      swatch:SetSize(CELL, CELL)
      local col = (i - 1) % COLS
      local row = math.floor((i - 1) / COLS)
      swatch:SetPoint("TOPLEFT", host, "TOPLEFT", col * CELL, -row * CELL)
      if swatch.SetMouseClickEnabled then swatch:SetMouseClickEnabled(false) end
      cellPool[i] = swatch
    end
    local value = cells[i] or 0
    local color = COLORS[value] or COLORS[0]
    swatch:SetColorTexture(color[1], color[2], color[3], 1)
    swatch:Show()
  end
  for i = shown + 1, #cellPool do
    cellPool[i]:Hide()
  end
  IgnoreMouse(host)
  host:Show()
  IgnoreMouse(host)
  PlaceHideLink(host, rows)
end

-- = may still be bound to this button (EditMacro often fails mid-press). When the
-- strip is already up, PreClick arms DE/work on this same click so we are not stuck
-- reprinting "data link shown".
local linkButton = CreateFrame("Button", "VendorArbLinkButton", UIParent, "SecureActionButtonTemplate")
linkButton:SetSize(1, 1)
linkButton:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -200, 200)
-- Up only. AnyUp+AnyDown debounce cleared /cast+/use on the firing edge.
linkButton:RegisterForClicks("AnyUp")
linkButton:SetAttribute("type1", "macro")
linkButton:SetAttribute("macrotext1", "")
local function LinkLog(msg)
  if VendorArb.StepLog then
    VendorArb.StepLog(msg)
  elseif VendorArb.DebugLogEnabled and VendorArb.DebugLogEnabled() then
    print("|cff66ccffVendor Arb =|r " .. tostring(msg))
  end
end

local lastLinkArm = 0
local linkArmedBody = ""
local linkRunInsecure = false
linkButton:SetScript("PreClick", function(self, mouseButton, down)
  local preArmed = self:GetAttribute("macrotext1") or ""
  VendorArb._eqClicks = (VendorArb._eqClicks or 0) + 1
  VendorArb._eqClick = "LinkPre#" .. tostring(VendorArb._eqClicks)
    .. " down=" .. tostring(down)
    .. " [" .. tostring(preArmed):gsub("\n", " | "):sub(1, 60) .. "]"
  LinkLog(VendorArb._eqClick
    .. " link=" .. tostring(VendorArb.LinkShown and VendorArb.LinkShown())
    .. " nextFn=" .. type(VendorArb.NextSecureMacro))
  if down then
    -- Up-only button; ignore any synthetic down.
    linkRunInsecure = false
    return
  end
  if mouseButton and mouseButton ~= "LeftButton" then
    LinkLog("LinkButton: ignore non-left " .. tostring(mouseButton))
    linkRunInsecure = false
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    LinkLog("LinkButton: abort (combat)")
    self:SetAttribute("macrotext1", "")
    linkRunInsecure = false
    return
  end
  local now = (GetTime and GetTime()) or 0
  if now - lastLinkArm < 0.15 then
    LinkLog("LinkButton: ignore duplicate up")
    linkRunInsecure = false
    return
  end
  local linkReady = VendorArb.LinkShown() and VendorArb.StripIsShown and VendorArb.StripIsShown()
  if not linkReady then
    LinkLog("LinkButton: showing data link (no secure action this press)")
    VendorArb.SetLinkShown(true)
    self:SetAttribute("type1", "macro")
    self:SetAttribute("macrotext1", "")
    linkArmedBody = ""
    linkRunInsecure = false
    lastLinkArm = now
    return
  end
  -- Craft/sell work is insecure; PostClick runs RunWorkStep.
  self:SetAttribute("type1", "macro")
  self:SetAttribute("macrotext1", "")
  linkArmedBody = ""
  linkRunInsecure = true
  lastLinkArm = now
  LinkLog("LinkButton: will RunWorkStep in PostClick")
end)
linkButton:SetScript("PostClick", function(self, mouseButton, down)
  if down then return end
  local text = self:GetAttribute("macrotext1") or ""
  LinkLog("LinkPost [" .. tostring(text):gsub("\n", " | ") .. "] insecure=" .. tostring(linkRunInsecure))
  if linkRunInsecure then
    linkRunInsecure = false
    LinkLog("LinkButton: calling RunWorkStep")
    if VendorArb.RunWorkStep then
      local ok, err = pcall(VendorArb.RunWorkStep)
      if not ok then LinkLog("RunWorkStep ERROR: " .. tostring(err)) end
    else
      LinkLog("ERROR: RunWorkStep missing")
    end
  end
  if VendorArb.EnsureEqualMacro then VendorArb.EnsureEqualMacro() end
  if C_Timer and C_Timer.After then
    C_Timer.After(0, function()
      if VendorArb.RefreshActions then VendorArb.RefreshActions() end
    end)
    C_Timer.After(0.35, function()
      if VendorArb.PaintActions then pcall(VendorArb.PaintActions) end
    end)
  elseif VendorArb.RefreshActions then
    VendorArb.RefreshActions()
  end
end)
linkButton:EnableMouse(false)
if linkButton.SetMouseClickEnabled then linkButton:SetMouseClickEnabled(false) end
if linkButton.SetMouseMotionEnabled then linkButton:SetMouseMotionEnabled(false) end
if linkButton.SetPropagateMouseClicks then linkButton:SetPropagateMouseClicks(false) end
if linkButton.SetHitRectInsets then linkButton:SetHitRectInsets(100000, 100000, 100000, 100000) end
linkButton:SetAlpha(0)
linkButton:Show()

-- If = was rewritten to StepButton while Actions.lua failed to load, create a
-- stub that forwards to this link router so the key is never a dead click.
if not _G.VendorArbStepButton then
  local stub = CreateFrame("Button", "VendorArbStepButton", UIParent, "SecureActionButtonTemplate")
  stub:SetSize(1, 1)
  stub:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -200, 200)
  stub:RegisterForClicks("AnyUp", "AnyDown")
  stub:SetAttribute("type1", "macro")
  stub:SetAttribute("macrotext1", "/click VendorArbLinkButton LeftButton")
  stub:EnableMouse(false)
  stub:SetAlpha(0)
  stub:Show()
end

local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("PLAYER_ENTERING_WORLD")
boot:SetScript("OnEvent", function()
  -- So the remote can scrape Vendor Arb = lines without a manual /chatlog.
  if SetCVar then pcall(SetCVar, "chatLog", "1") end
  if LoggingChat then pcall(LoggingChat, true) end
  local db = EnsureDB()
  if db.showLink == nil then db.showLink = true end
  if VendorArb.ShowStatusStrip then
    VendorArb.ShowStatusStrip('{"action":"idle","detail":"boot","link":true,"boot":true}')
  end
  if VendorArb.PaintActions then pcall(VendorArb.PaintActions) end
  print("|cff33ff99Auto Crafter:|r remote boot (link=" .. tostring(VendorArb.LinkShown()) .. " actions=" .. tostring(VendorArb.PaintActions ~= nil) .. " next=" .. tostring(VendorArb.NextSecureMacro ~= nil) .. ")")
end)

-- Persist a small debug snapshot the remote can read without the pixel strip.
local function FlushDebugSV()
  local eq = VendorArb.StepLogTail and VendorArb.StepLogTail() or ""
  if #eq > 180 then eq = eq:sub(-180) end
  local armed = tostring(VendorArb._armedStep or "")
  if #armed > 80 then armed = armed:sub(1, 79) .. "~" end
  local click = tostring(VendorArb._eqClick or "")
  if #click > 100 then click = click:sub(1, 99) .. "~" end
  local stepAttr, linkAttr = "", ""
  local step = _G.VendorArbStepButton
  if step and step.GetAttribute then
    stepAttr = tostring(step:GetAttribute("macrotext1") or ""):gsub("\n", " | ")
    if #stepAttr > 60 then stepAttr = stepAttr:sub(1, 59) .. "~" end
  end
  local link = _G.VendorArbLinkButton
  if link and link.GetAttribute then
    linkAttr = tostring(link:GetAttribute("macrotext1") or ""):gsub("\n", " | ")
    if #linkAttr > 60 then linkAttr = linkAttr:sub(1, 59) .. "~" end
  end
  EnsureDB().debugEq = {
    t = time and time() or 0,
    boot = VendorArb.NextSecureMacro and true or false,
    bound = VendorArb._eqBound and true or false,
    link = VendorArb.LinkShown and VendorArb.LinkShown() or false,
    strip = VendorArb.StripIsShown and VendorArb.StripIsShown() or false,
    eq = eq,
    click = click,
    clicks = VendorArb._eqClicks or 0,
    armed = armed,
    macro = tostring(VendorArb._macroBody or ""):sub(1, 80),
    stepAttr = stepAttr,
    linkAttr = linkAttr,
    action = VendorArb._lastAction or "",
  }
end
VendorArb.FlushDebugSV = FlushDebugSV
local dbg = CreateFrame("Frame")
dbg:Show()
local dbgElapsed = 0
local stripNudge = 0
dbg:SetScript("OnUpdate", function(_, elapsed)
  dbgElapsed = dbgElapsed + (elapsed or 0)
  if dbgElapsed < 1 then return end
  dbgElapsed = 0
  pcall(FlushDebugSV)
  -- Keep the pixel strip alive while the link is enabled (capture drops it otherwise).
  stripNudge = stripNudge + 1
  -- Chat pulse (~5s) when debug log is on so the remote can scrape live arm state.
  if stripNudge % 5 == 0 and VendorArb.DebugLogEnabled and VendorArb.DebugLogEnabled() then
    local macro = tostring(VendorArb._macroBody or VendorArb._armedStep or "")
    if #macro > 40 then macro = macro:sub(1, 39) .. "~" end
    print("|cff66ccffAuto Crafter =|r dbg clicks=" .. tostring(VendorArb._eqClicks or 0)
      .. " macro=[" .. macro .. "]"
      .. " click=[" .. tostring(VendorArb._eqClick or "") .. "]")
  end
  if stripNudge % 3 == 0 and VendorArb.LinkShown and VendorArb.LinkShown() then
    if VendorArb.PaintActions then
      pcall(VendorArb.PaintActions)
    elseif VendorArb.ShowStatusStrip then
      VendorArb.ShowStatusStrip('{"action":"idle","detail":"nudge","link":true,"boot":true}')
    end
  end
end)
