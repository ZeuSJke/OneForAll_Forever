local _, FLT = ...
local GetItemCount = GetItemCount or (C_Item and C_Item.GetItemCount) -- (the Forever client has only C_Item.GetItemCount)
-- a readable text from the game or nil (FLT.Str in Core.lua; the same here for the mock tests, no extra local)
FLT.Str = FLT.Str or function(v) if type(v) ~= "string" or (issecretvalue and issecretvalue(v)) then return nil end return v end
local L = FLT.L or setmetatable({}, { __index = function(_, k) return k end }) -- (tests without Locales)

-- Gear Planner "Value" (5.6.3): sum of the item's stats x the stat weights of the active spec (the talent tree
-- with the most points; user 16.10.: standard specs only, no choice yet). Weights: Data/GearWeights.lua (SimGear
-- Forever + our overrides, 6.2.6): level 60 = the raid profile, below 60 = the spec's leveling curve at the player's level,
-- no talents = the class's general leveling curve. Ratings are turned into % first (GEAR_RATING).
-- Compared with what is worn: rings / trinkets with the weaker one, two-handers with main + off hand; the % is of
-- the whole gear's Value (6.2.5).
-- Lean: weights are built once per spec / level / talent change, item values are cached per item and slot,
-- worn values per slot until the gear changes. Nothing runs until a tooltip or the planner asks.

local GV = {}
FLT.GearValue = GV
-- 6.7.0-beta5: planning for another character (Characters.lua, FLT.Who): these read his saved data while the Gear Planner plans for
-- him, else the game's; the settings (spec, own weights) come from CDB() - OneForAllCharDB, or the copy kept with the other character
local Who = FLT.Who or {}
local function realFn(name) return Who[name] or function(...) local fn = _G[name]; if fn then return fn(...) end end end
local UnitClass, UnitLevel = realFn("UnitClass"), realFn("UnitLevel")
local GetInventoryItemLink, GetInventoryItemID = realFn("GetInventoryItemLink"), realFn("GetInventoryItemID")
local function CDB() if Who.DB then return Who.DB() end return OneForAllCharDB end
local GetItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

local KEYS, RATING = FLT.GEAR_STAT_KEYS or {}, FLT.GEAR_RATING or {}
local W, specName, autoTree -- current weights; the talent tree with the most points
local values = {}  -- [slot][itemID] = value
local worn = {}    -- [slot] = value of the worn item (false = empty)
local speeds = {}  -- [itemID] = weapon speed (tooltip data)
local classOK = {} -- [itemID] = false when the item has "Classes: ..." without the player's class
local gearSum      -- Value of everything worn (6.2.5: the % is against the whole gear); nil = count again
-- GV.gen goes up whenever a Value can change (gear, weights, spec, level); the Gear Planner keeps its results until then
-- (6.2.10-beta2: "All slots" judged thousands of items on every redraw)
local function resetWorn() wipe(worn); gearSum = nil; GV.gen = (GV.gen or 0) + 1 end

local function curveAt(curve, level)
  local n = #curve
  local a, b = curve[1], curve[n]
  if level <= a[1] then b = a
  elseif level >= b[1] then a = b
  else
    for i = 1, n - 1 do
      if level >= curve[i][1] and level <= curve[i + 1][1] then a, b = curve[i], curve[i + 1]; break end
    end
  end
  local t = (b[1] > a[1]) and ((level - a[1]) / (b[1] - a[1])) or 0
  local out = {}
  for k, v in pairs(a[2]) do out[k] = v end
  for k in pairs(b[2]) do out[k] = out[k] or 0 end
  for k, va in pairs(out) do
    local v = va + ((b[2][k] or 0) - va) * t
    out[k] = (v > 0 and v < 0.02) and 0 or v
  end
  return out
end

-- own weights from before 6.2.5 had no melee / off-hand DPS fields: they count as before (dps; off hand half of it)
local function migrateCustom(c)
  if CDB().gearCustomV then return end
  if c.dpsmelee == nil then c.dpsmelee = tonumber(c.dps) end
  if c.dpsoh == nil and c.dpsmelee then c.dpsoh = c.dpsmelee * 0.5 end
  CDB().gearCustomV = 2
end

-- the weights for a pick (nil = active spec, 1-3 = a spec, "custom" = the own weights in use, a table = own weights) - no caches
-- touched (6.5.0-beta19: also for the other specs in the tooltip)
local pawnWeights, pawnName, pawnScaleFor -- (below: a Pawn scale's weights, shown name, the scale of a spec - read live from Pawn)
local function weightsFor(pick)
  if type(pick) == "string" and pick:sub(1, 5) == "pawn:" then
    local w = pawnWeights(pick:sub(6))
    if w then return w, "Pawn" end
    pick = nil -- Pawn not there (yet) or the scale is gone: the active spec
  end
  local _, cls = UnitClass("player")
  local data = FLT.GEAR_WEIGHTS and FLT.GEAR_WEIGHTS[cls]
  if not data then return end
  local ok, pts = pcall(Who.TalentPoints or FLT.TalentPointsPerTree or function() end)
  if not ok then pts = nil end
  local tree, best = nil, 0
  for i = 1, 3 do if pts and (pts[i] or 0) > best then tree, best = i, pts[i] end end
  autoTree = tree
  -- own weights (5.7.3, Discord sparkledooks, user 27.10.): OneForAllCharDB.gearCustom, edited in the planner
  local custom = type(pick) == "table" and pick or (pick == "custom" and type(CDB().gearCustom) == "table" and CDB().gearCustom)
  if custom then
    if custom == CDB().gearCustom then migrateCustom(custom) end
    -- only what the editor shows counts (6.2.5: hidden keys of the copied spec - melee / off-hand weapon DPS, speed,
    -- health - counted although the editor did not show them; its "Weapon DPS" did nothing on melee weapons)
    local w = {}
    for _, st in ipairs(FLT.GEAR_CUSTOM_STATS or {}) do local v = tonumber(custom[st[1]]); if v then w[st[1]] = v end end
    -- melee weapon DPS only from its own fields (no fallback to the ranged / wand "dps")
    w.dpsmelee, w.dpsoh = w.dpsmelee or 0, w.dpsoh or 0
    return w, "Custom"
  end
  if pick and data.specs[pick] then tree = pick end
  local spec = tree and data.specs[tree]
  -- "Use Pawn" (6.5.0-beta24, user 29.11.: "Use Pawn as Active Spec ... den active spec ... nicht von uns nimmt sondern das von pawn"):
  -- a spec takes the weights of Pawn's scale with the same name (OneForAllCharDB.gearUsePawn, per character)
  if spec and type(CDB()) == "table" and CDB().gearUsePawn then
    local sc = pawnScaleFor(spec.name)
    local pw = sc and pawnWeights(sc)
    if pw then return pw, spec.name, sc end
  end
  local level = UnitLevel("player") or 1
  local w
  if spec and level >= 60 then
    w = {}; for k, v in pairs(spec.raid) do w[k] = v end
  else
    w = curveAt(data.curves[spec and spec.curve or "Leveling"] or data.curves.Leveling, level)
  end
  -- Forever has one hit and one crit rating for melee and spells (as Gear Judge does)
  w.hit = math.max(w.hit or 0, w.shit or 0); w.crit = math.max(w.crit or 0, w.scrit or 0)
  return w, spec and spec.name or "Leveling"
end
local alt = {} -- the other specs shown in tooltips: [key] = { W, name, values, worn, gearSum, gen } (GV.WithSpec)
local fromPawnScale -- the Pawn scale the weights in use come from ("Use Pawn"), else nil
local function buildWeights()
  -- chosen in the Gear Planner (per character, user 18.10.); nil = the active spec
  local w, name, sc = weightsFor(type(CDB()) == "table" and CDB().gearSpec or nil)
  if not w then return end
  W, specName, fromPawnScale = w, name, sc
  wipe(values); resetWorn(); wipe(alt)
end
function GV.SpecName() if not W then buildWeights() end return specName end
-- the weights of a spec (nil = the active one) at the player's level, as the Value would use them
local function specWeights(i)
  local db = type(CDB()) == "table" and CDB()
  if not db then return {} end
  local keep = db.gearSpec
  db.gearSpec = i; W = nil; buildWeights()
  local w = {}; for k, v in pairs(W or {}) do w[k] = v end
  -- the weapon DPS weights as they count (6.2.5): main hand = dpsmelee, else dps; off hand = dpsoh, else half of it
  local melee = w.dpsmelee or w.dps or 0
  w.dpsmelee = melee; w.dpsoh = w.dpsoh or melee * 0.5
  local out = {}; for k, v in pairs(w) do if v ~= 0 then out[k] = math.floor(v * 100 + 0.5) / 100 end end
  db.gearSpec = keep; W = nil
  return out
end
-- own weights: created from the active spec the first time
function GV.CustomWeights()
  if type(CDB()) ~= "table" then return {} end
  local list, n = GV.Profiles()
  if n == 0 then list[1] = { name = L["Custom weights"] }; CDB().gearProfile = 1; CDB().gearCustom = nil end -- (none left: a new one)
  if type(CDB().gearCustom) ~= "table" then CDB().gearCustom = specWeights(nil); CDB().gearCustomV = 2
  else migrateCustom(CDB().gearCustom) end
  return CDB().gearCustom
end
function GV.SetCustomWeight(k, v)
  wipe(alt) -- (another spec line may use these weights)
  local c = GV.CustomWeights()
  v = tonumber(v); c[k] = (v and v ~= 0) and v or nil
  if CDB().gearSpec == "custom" then GV.SetSpec("custom") end
end
-- start again from a spec's weights (nil = the active spec)
function GV.ResetCustom(i)
  if type(CDB()) ~= "table" then return end
  wipe(alt)
  CDB().gearCustom = specWeights(i); CDB().gearCustomV = 2
  if CDB().gearSpec == "custom" then GV.SetSpec("custom") end
end
-- several named own weight profiles (6.5.0-beta17, user 29.11.: "mehrere weighted stats custom profile ... ueber einen add button. Man
-- sollte auch einen Namen vergeben koennen"): OneForAllCharDB.gearProfiles = { { name = , w = }, ... }, gearProfile = the one in use.
-- The weights of the one in use stay in OneForAllCharDB.gearCustom (everything that reads them is unchanged); the others keep theirs in .w
-- 6.5.0-beta25 (user 29.11.: "nicht 1 custom stat immer vorhanden sein muss. das sollte man auch löschen können"): the list may be empty
-- (n = 0); only a character that already has own weights starts with one
function GV.Profiles()
  local db = type(CDB()) == "table" and CDB()
  if not db then return {}, 0 end
  if type(db.gearProfiles) ~= "table" then db.gearProfiles = type(db.gearCustom) == "table" and { { name = L["Custom weights"] } } or {} end
  if not db.gearProfiles[1] then db.gearProfile = 0; return db.gearProfiles, 0 end
  local n = tonumber(db.gearProfile) or 1
  if not db.gearProfiles[n] then n = 1 end
  db.gearProfile = n
  return db.gearProfiles, n
end
function GV.ProfileName()
  local list, n = GV.Profiles()
  return list[n] and list[n].name or L["Custom weights"]
end
-- what the spec drop-downs show: the profile's name for own weights
function GV.DisplayName()
  local sp = GV.SpecName()
  if sp == "Custom" then return GV.ProfileName() end
  if sp == "Pawn" then local g = CDB().gearSpec; return GV.NoClass(pawnName(g:sub(6))) end
  return sp and L[sp] or nil
end
local function keepActive(list, n) if list[n] then list[n].w = CDB().gearCustom end end
function GV.SelectProfile(i)
  local list, n = GV.Profiles()
  if not list[i] then return end
  if i ~= n then
    keepActive(list, n)
    CDB().gearCustom = list[i].w; list[i].w = nil
    CDB().gearProfile = i
    if type(CDB().gearCustom) ~= "table" then CDB().gearCustom = specWeights(nil) end
    CDB().gearCustomV = 2
  end
  GV.SetSpec("custom")
end
-- a new profile (w = its weights, or the active spec's) - it is picked at once
function GV.NewProfile(name, w)
  local list, n = GV.Profiles()
  if n > 0 then GV.CustomWeights() end
  keepActive(list, n)
  list[#list + 1] = { name = (name and name ~= "") and name or string.format(L["Profile %d"], #list + 1) }
  CDB().gearCustom = type(w) == "table" and w or specWeights(nil); CDB().gearCustomV = 2
  CDB().gearProfile = #list
  GV.SetSpec("custom")
  return #list
end
function GV.RenameProfile(i, name)
  local list = GV.Profiles()
  if list[i] and type(name) == "string" and name:match("%S") then list[i].name = name:sub(1, 40) end
end
-- the last one may go too (6.5.0-beta25): then no own weights, the spec in use goes back to the active spec
function GV.DeleteProfile(i)
  local list, n = GV.Profiles()
  if not list[i] then return false end
  if #list == 1 then
    wipe(list); CDB().gearProfile = 0; CDB().gearCustom = nil
    if CDB().gearSpec == "custom" then GV.SetSpec(nil) end
    return true
  end
  if i == n then
    table.remove(list, i)
    n = math.max(1, i - 1)
    CDB().gearCustom = list[n].w or specWeights(nil); list[n].w = nil
  else
    table.remove(list, i)
    if i < n then n = n - 1 end
  end
  CDB().gearProfile = n
  if CDB().gearSpec == "custom" then GV.SetSpec("custom") end
  return true
end

-- Pawn scale tags (user 29.11.: "Waere auch eine pawn Schnittstelle moeglich um Werte von pawn zu importieren?"): the text a player
-- copies out of Pawn, ( Pawn: v1: "Name": Strength=1.2, HitRating=10, ... ). Nothing of Pawn is used - only the text the player
-- pastes is read (Pawn itself is CC BY-NC-ND, CLAUDE.md). Hit, crit, dodge ... as 1 % values, as in our weights.
local PAWN_OUT = { str = "Strength", agi = "Agility", sta = "Stamina", int = "Intellect", spi = "Spirit", ap = "Ap", rap = "Rap",
  fap = "FeralAp", dpsmelee = "MainHandDps", dpsoh = "OffHandDps", speed = "MainHandSpeed", speedoh = "OffHandSpeed", dps = "RangedDps",
  wskill = "WeaponSkill", hit = "HitRating", crit = "CritRating", haste = "HasteRating", exp = "ExpertiseRating", spen = "SpellPenetration",
  sp = "SpellPower", heal = "Healing", mp5 = "Mp5", armor = "Armor", def = "DefenseRating", dodge = "DodgeRating", parry = "ParryRating",
  block = "BlockRating", bv = "BlockValue", fire = "FireSpellDamage", frost = "FrostSpellDamage", shadow = "ShadowSpellDamage",
  arcane = "ArcaneSpellDamage", nature = "NatureSpellDamage", holy = "HolySpellDamage", hp = "Health", hp5 = "Hp5", mana = "Mana" }
local PAWN_IN = { hit = "hit", crit = "crit", haste = "haste", expertise = "exp", spellhitrating = "hit", spellcritrating = "crit",
  spellhasterating = "haste", spelldamage = "sp", healingpower = "heal", attackpower = "ap", rangedattackpower = "rap", rangedap = "rap",
  feralattackpower = "fap", dps = "*dps", meleedps = "dpsmelee", meleespeed = "speed", speed = "speed", defense = "def", dodge = "dodge",
  parry = "parry", block = "block", hp = "hp", spellpen = "spen", manaregen = "mp5", firespellpower = "fire", frostspellpower = "frost",
  shadowspellpower = "shadow", arcanespellpower = "arcane", naturespellpower = "nature", holyspellpower = "holy" }
for k, v in pairs(PAWN_OUT) do PAWN_IN[v:lower()] = k end
PAWN_IN.onehanddps, PAWN_IN.twohanddps, PAWN_IN.meleespeed = "dpsmelee", "dpsmelee", "speed"
-- Pawn's stat names and values -> our weights (the higher where two names mean one stat); unknown names listed
local function fromPawn(values, w, unknown)
  local n = 0
  for k, v in pairs(values) do
    local key, val = type(k) == "string" and PAWN_IN[k:lower()], tonumber(v)
    if key and val then
      n = n + 1
      if key == "*dps" then w.dpsmelee = w.dpsmelee or val; w.dps = w.dps or val
      else w[key] = math.max(w[key] or val, val) end
    elseif unknown and val then unknown[#unknown + 1] = k end
  end
  for k, v in pairs(w) do if v == 0 then w[k] = nil end end
  return n
end

-- the live link to Pawn (6.5.0-beta22, user 29.11.: "bitte die pawn anbindung machen"): Pawn's public API ("Pawn API" in its Pawn.lua) -
-- PawnIsReady, PawnGetAllScalesEx, PawnGetAllStatValues - only when the player has Pawn; nothing of Pawn is shipped. Picks are
-- "pawn:<scale>" (gearSpec, gvOther). Every change in Pawn ends in PawnResetTooltips: then our weights are built again.
local pawnHooked, pawnRetry
local function pawnReady() return type(PawnIsReady) == "function" and PawnIsReady() and type(PawnGetAllStatValues) == "function" end
local function onPawnChange()
  local db = type(CDB()) == "table" and CDB()
  local inUse = db and (db.gearUsePawn or (type(db.gearSpec) == "string" and db.gearSpec:sub(1, 5) == "pawn:"))
  if not inUse and db and type(db.gvOther) == "table" then for k in pairs(db.gvOther) do if k:sub(1, 5) == "pawn:" then inUse = true end end end
  if inUse then W = nil; wipe(values); resetWorn(); wipe(alt) end
end
GV._pawnChanged = onPawnChange -- (tests)
local function hookPawn()
  if pawnHooked or type(PawnResetTooltips) ~= "function" then return end
  pawnHooked = true
  hooksecurefunc("PawnResetTooltips", onPawnChange)
end
pawnWeights = function(name)
  hookPawn()
  if not pawnReady() then
    -- Pawn still loading: once more in a few seconds
    if type(PawnIsReady) == "function" and not pawnRetry and C_Timer and C_Timer.After then
      pawnRetry = true; C_Timer.After(5, function() pawnRetry = nil; onPawnChange() end)
    end
    return nil
  end
  -- (Pawn writes an error into the chat for a scale it does not have)
  if type(PawnDoesScaleExist) == "function" and not PawnDoesScaleExist(name) then return nil end
  local ok, vals = pcall(PawnGetAllStatValues, name)
  if not ok or type(vals) ~= "table" then return nil end
  local w = {}
  if fromPawn(vals, w) == 0 then return nil end
  w.dpsmelee, w.dpsoh = w.dpsmelee or 0, w.dpsoh or 0
  return w
end
-- Pawn's scale for one of our specs: the same name without the class ("Hunter: Beast Mastery" = "Beast Mastery"), English or
-- translated; a scale shown in Pawn wins over a hidden one
pawnScaleFor = function(spec)
  if not pawnReady() then pawnWeights(""); return nil end -- (pawnWeights: once more later)
  if type(PawnGetAllScalesEx) ~= "function" then return nil end
  local ok, list = pcall(PawnGetAllScalesEx)
  if not ok or type(list) ~= "table" then return nil end
  local a, b, hidden = spec:lower(), (L[spec] or spec):lower(), nil
  for _, sc in ipairs(list) do
    local n = (GV.NoClass(sc.LocalizedName or sc.Name or "") or ""):lower()
    if sc.Name and (n == a or n == b) then
      if sc.IsVisible then return sc.Name end
      hidden = hidden or sc.Name
    end
  end
  return hidden
end
function GV.UsePawn() return type(CDB()) == "table" and CDB().gearUsePawn and true or false end
function GV.SetUsePawn(v)
  if type(CDB()) ~= "table" then return end
  CDB().gearUsePawn = v and true or nil
  W = nil; wipe(values); resetWorn(); wipe(alt)
  if FLT.GearMarks and FLT.GearMarks.Refresh then FLT.GearMarks.Refresh() end
end
-- Pawn is there at all (the switch is only shown then)
function GV.HasPawn() return type(PawnCommon) == "table" and type(PawnGetAllStatValues) == "function" and type(PawnIsReady) == "function" end
-- the Pawn scale the weights in use come from, or nil
function GV.FromPawn() if not W then buildWeights() end return fromPawnScale end

-- the Pawn scales shown for this character: { key = "pawn:<name>", name = <shown name> }
function GV.PawnScales()
  local out = {}
  hookPawn()
  if not (pawnReady() and type(PawnGetAllScalesEx) == "function") then return out end
  local ok, list = pcall(PawnGetAllScalesEx)
  if not ok or type(list) ~= "table" then return out end
  for _, sc in ipairs(list) do
    if sc.IsVisible and sc.Name then out[#out + 1] = { key = "pawn:" .. sc.Name, name = GV.NoClass(sc.LocalizedName or sc.Name) } end
  end
  return out
end
pawnName = function(scale)
  if type(PawnGetScaleLocalizedName) == "function" then local ok, n = pcall(PawnGetScaleLocalizedName, scale); if ok and n then return n end end
  return scale
end

-- returns name, weights, unknown stat names - or nil and an error text
function GV.PawnParse(text)
  if type(text) ~= "string" then return nil, L["No Pawn scale found. Copy it in Pawn with \"Export\" and paste it here."] end
  local name, body = text:match('%(%s*Pawn%s*:%s*v%d+%s*:%s*"([^"]*)"%s*:%s*(.-)%s*%)')
  if not body then return nil, L["No Pawn scale found. Copy it in Pawn with \"Export\" and paste it here."] end
  local vals = {}
  for k, v in body:gmatch("([%a_][%w_]*)%s*=%s*(-?[%d%.]+)") do vals[k] = v end
  local w, unknown = {}, {}
  if fromPawn(vals, w, unknown) == 0 then return nil, L["No Pawn scale found. Copy it in Pawn with \"Export\" and paste it here."] end
  table.sort(unknown)
  return (name ~= "" and name or nil), w, unknown
end
function GV.PawnExport()
  local c, out = GV.CustomWeights(), {}
  for _, st in ipairs(FLT.GEAR_CUSTOM_STATS or {}) do
    local v, key = tonumber(c[st[1]]), PAWN_OUT[st[1]]
    if v and v ~= 0 and key then out[#out + 1] = key .. "=" .. (string.format("%.3f", v):gsub("0+$", ""):gsub("%.$", "")) end
  end
  return string.format('( Pawn: v1: "%s": %s )', (GV.ProfileName():gsub('"', "'")), table.concat(out, ", "))
end

-- the planner's spec drop-down: the class's three specs, the one in use (nil = active spec) and the active one
function GV.Specs()
  if not W then buildWeights() end
  local _, cls = UnitClass("player")
  local data = FLT.GEAR_WEIGHTS and FLT.GEAR_WEIGHTS[cls]
  local pick = type(CDB()) == "table" and CDB().gearSpec or nil
  return data and data.specs or {}, pick, autoTree
end
function GV.SetSpec(i)
  if type(CDB()) ~= "table" then return end
  CDB().gearSpec = i
  W = nil; wipe(values); resetWorn()
  if FLT.GearMarks and FLT.GearMarks.Refresh then FLT.GearMarks.Refresh() end
end

-- weapon speed is not in GetItemStats: read it once from the item's tooltip data
local function weaponSpeed(id)
  local s = speeds[id]
  if s ~= nil then return s or nil end
  s = false
  local data = type(C_TooltipInfo) == "table" and C_TooltipInfo.GetItemByID and C_TooltipInfo.GetItemByID(id)
  for _, line in ipairs(data and data.lines or {}) do
    local rt = FLT.Str(line.rightText) or ""
    local v = rt:match("(%d+[%.,]%d+)")
    if v and rt:find(SPEED or "Speed", 1, true) then s = tonumber((v:gsub(",", "."))); break end
  end
  speeds[id] = s
  return s or nil
end

-- class-only items ("Classes: Warlock"): no Value for other classes (user 23.10.: arrow on a warlock item for a priest)
local classPat
local function forMyClass(id)
  local ok = classOK[id]
  if ok ~= nil then return ok end
  local data = type(C_TooltipInfo) == "table" and C_TooltipInfo.GetItemByID and C_TooltipInfo.GetItemByID(id)
  if not (data and data.lines and data.lines[1]) then return true end -- no data yet: ask again later
  classPat = classPat or ("^" .. (type(ITEM_CLASSES_ALLOWED) == "string" and ITEM_CLASSES_ALLOWED or "Classes: %s"):gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%s", "(.+)") .. "$")
  ok = true
  for _, line in ipairs(data.lines) do
    local list = (FLT.Str(line.leftText) or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match(classPat)
    if list then
      local _, cls = UnitClass("player")
      local m = LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[cls] or UnitClass("player")
      local f = LOCALIZED_CLASS_NAMES_FEMALE and LOCALIZED_CLASS_NAMES_FEMALE[cls]
      ok = false
      for name in list:gmatch("[^,]+") do
        name = name:match("^%s*(.-)%s*$")
        if name == m or name == f then ok = true; break end
      end
      break
    end
  end
  classOK[id] = ok
  return ok
end

-- SimGear's weapon speed (6.2.6, Score.speedFactor): its spdmh / spdoh / spdrg = % of the weapon DPS value per second
-- above the kind's normalized speed, the speed clamped to what SimGear simmed for that kind
local SPEED_KIND = { twoHand = { 3.3, 2.8, 3.9 }, oneHand = { 2.4, 1.5, 2.9 }, dagger = { 1.7, 1.3, 1.9 }, ranged = { 2.8, 2.0, 3.2 } }
local function speedBonus(dpsValue, slot, id)
  local pct = (slot == 16 and W.spdmh) or (slot == 17 and W.spdoh) or (slot == 18 and W.spdrg)
  if not pct or pct == 0 or dpsValue <= 0 then return 0 end
  local sp = weaponSpeed(id)
  if not sp then return 0 end
  local kind = "ranged"
  if slot ~= 18 then
    local info = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
    local _, _, _, loc, _, classID, subID
    if info then _, _, _, loc, _, classID, subID = info(id) end
    kind = (loc == "INVTYPE_2HWEAPON" and "twoHand") or (classID == 2 and subID == 15 and "dagger") or "oneHand"
  end
  local k = SPEED_KIND[kind]
  return dpsValue * pct / 100 * (math.min(math.max(sp, k[2]), k[3]) - k[1])
end

local function score(stats, slot, id, isWand)
  local total, dpsValue = 0, 0
  for k, v in pairs(stats) do
    local s = KEYS[k]
    if s and type(v) == "number" then
      local wk = s
      if s == "dps" then
        if slot == 17 and W.dpsoh then wk = "dpsoh"
        elseif (slot == 16 or slot == 17) and W.dpsmelee then wk = "dpsmelee"
        elseif isWand and W.dpswand then wk = "dpswand" end
      end
      local w = W[wk] or 0
      -- Forever has one hit and one crit for melee and spells (as Gear Judge): "spell hit" / "spell crit" on an item
      -- count at the higher weight too (6.1.6, Discord 06.11.: an Enhancement Shaman's spell crit counted 5.3 instead
      -- of 40.5 per 1 %; also for own weights)
      if s == "hit" or s == "shit" then w = math.max(W.hit or 0, W.shit or 0)
      elseif s == "crit" or s == "scrit" then w = math.max(W.crit or 0, W.scrit or 0) end
      -- spell power also heals: it counts with the higher of the two weights, not with both (Discord Nimair 05.11.:
      -- the leveling healer weights have both, and spell power counted 43.6 + 20)
      if k == "ITEM_MOD_SPELL_POWER_SHORT" then w = math.max(w, W.heal or 0) end
      if w > 0 then
        local val = RATING[s] and v / RATING[s] or v
        if slot == 17 and s == "dps" and wk ~= "dpsoh" then val = val * 0.5 end
        total = total + val * w
        if s == "dps" then dpsValue = dpsValue + val * w end
      end
    end
  end
  -- weapon speed: the main hand's weight for the main hand, the off hand's own one (speedoh) for the off hand
  -- (6.2.3, Discord Jax 09.11.: the main-hand speed weight counted for the off hand too)
  -- a negative weight = fast weapons are better: |weight| x (4.0 - speed), as Gear Judge does (6.2.5, own weights)
  local wsp = (slot == 16 and W.speed) or (slot == 17 and W.speedoh) or 0
  if wsp ~= 0 and stats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT then
    local sp = weaponSpeed(id)
    if sp then total = total + (wsp > 0 and sp * wsp or -wsp * math.max(0, 4 - sp)) end
  end
  return total + speedBonus(dpsValue, slot, id)
end

-- Value of an enchant / armor kit / ... (FLT.ENCHANTS stats) on the item in a slot; nil = no Value (procs and
-- other effects). Percent values become ratings, flat weapon damage becomes DPS with the weapon's speed.
local estats = {} -- reused
function GV.EnchantValue(eid, slot, itemID)
  local e = FLT.ENCHANTS and FLT.ENCHANTS[eid]
  if not e or e[3] then return nil end
  if not W then buildWeights() end
  if not W then return nil end
  wipe(estats)
  for k, v in pairs(e[2]) do
    local pk = k:match("^PCT_(.+)$")
    if pk then
      local s = KEYS[pk]; estats[pk] = (estats[pk] or 0) + v * (s and RATING[s] or 1)
    elseif k == "WEAPON_DAMAGE" then
      local sp = itemID and weaponSpeed(itemID)
      if sp and sp > 0 then estats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT = (estats.ITEM_MOD_DAMAGE_PER_SECOND_SHORT or 0) + v / sp end
    elseif KEYS[k] then estats[k] = (estats[k] or 0) + v end
  end
  local cid, sub
  if itemID and GetItemInfoInstant then cid, sub = select(6, GetItemInfoInstant(itemID)) end
  return score(estats, slot, itemID, cid == 2 and sub == 19)
end

local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
-- value of an item in a slot; nil while the client has no data for it yet
local function itemValue(id, slot, link)
  if not W then buildWeights() end
  if not W or not getStats then return nil end
  local cache = values[slot]
  if not cache then cache = {}; values[slot] = cache end
  -- by link when there is one: a worn "of the Eagle" item has stats its bare item ID lacks
  local key = link or id
  local v = cache[key]
  if v then return v end
  if not (GetItemInfo and GetItemInfo(id)) then return nil end
  local stats = getStats(link or ("item:" .. id))
  if not stats then return nil end
  local _, _, _, _, _, cid, sub = GetItemInfoInstant(id)
  v = score(stats, slot, id, cid == 2 and sub == 19)
  cache[key] = v
  return v
end

-- the item's own stats only: the enchant is taken out of the link (user 23.10.), its random bonus stays
local function bare(link) return type(link) == "string" and (link:gsub("(item:%d+):%d*", "%1:0", 1)) or nil end
local function wornValue(slot)
  local v = worn[slot]
  if v ~= nil then return v end
  local link = GetInventoryItemLink("player", slot)
  if not link then worn[slot] = 0; return 0 end
  link = bare(link)
  local id = tonumber(link:match("item:(%d+)"))
  v = id and itemValue(id, slot, link)
  if v then worn[slot] = v end
  return v
end


local function slotFor(loc, slots)
  if loc == "INVTYPE_WEAPONOFFHAND" then return 17 end
  return slots[1]
end

-- Set bonuses (6.2.2, user 09.11.: "kann der gearplaner auch set-boni einberechnen?"): Data/ItemSets.lua lists the
-- sets with plain stat bonuses (from the client). Putting an item on can lose a bonus of the worn set (3/5 -> 2/5) or
-- complete one: the Value of the bonuses before and after counts into the change. Procs are not in the data.
local setWorn -- [setID] = pieces worn; nil = count again (gear changed)
local function wornSets()
  if setWorn then return setWorn end
  setWorn = {}
  local S = FLT.ITEM_SETS
  if not (S and GetInventoryItemID) then return setWorn end
  for slot = 1, 19 do
    local id = GetInventoryItemID("player", slot)
    local set = id and S.items[id]
    if set then setWorn[set] = (setWorn[set] or 0) + 1 end
  end
  return setWorn
end
local sstats = {} -- reused
local function bonusValue(set, pieces)
  local list = FLT.ITEM_SETS.bonus[set]
  if not list or pieces < 2 then return 0 end
  wipe(sstats)
  for _, b in ipairs(list) do
    if b[1] <= pieces then
      for k, v in pairs(b[2]) do
        local pk = k:match("^PCT_(.+)$")
        if pk then local st = KEYS[pk]; sstats[pk] = (sstats[pk] or 0) + v * (st and RATING[st] or 1)
        else sstats[k] = (sstats[k] or 0) + v end
      end
    end
  end
  return score(sstats, 0, nil, false)
end
-- change of the set bonuses when the item `id` replaces the worn items in `slots` (nil = nothing)
local function setDelta(id, slots)
  local S = FLT.ITEM_SETS
  if not S then return 0 end
  local newSet = S.items[id]
  local old = {}
  for _, sl in ipairs(slots) do
    local w = GetInventoryItemID and GetInventoryItemID("player", sl)
    local set = w and S.items[w]
    if set then old[set] = (old[set] or 0) + 1 end
  end
  if not newSet and not next(old) then return 0 end
  local counts, d = wornSets(), 0
  local touched = {}
  if newSet then touched[newSet] = true end
  for set in pairs(old) do touched[set] = true end
  for set in pairs(touched) do
    local before = counts[set] or 0
    local after = before - (old[set] or 0) + (set == newSet and 1 or 0)
    if after ~= before then d = d + bonusValue(set, after) - bonusValue(set, before) end
  end
  return d
end

-- Two-hander worn, one-hand item looked at (6.4.0-beta4, user 27.11.: "als hunter eine zweihandwaffe ... vergleichen gegen 2x
-- 1-hand waffe"): the item alone against the whole two-hander could only lose. The best partner for the other hand from the bags
-- (a second one-hand weapon for dual wielders, else a shield / held item; for an off-hand item a main-hand weapon) makes a pair,
-- and the pair is compared with the two-hander. Bags and bank (6.4.0-beta5, user 27.11.: "es sollte auch die bank geprueft werden"):
-- the bank from Core.lua's snapshot of the last bank visit (FLT.bankItems, item IDs only - a random suffix there counts without
-- its stats); listed again after bag / bank changes, only when such a comparison is asked for.
local OH_LOC = { INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true, INVTYPE_WEAPONOFFHAND = true }
local HAND_LOC = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
local bagHands, bagDirty = {}, true -- { id, link, loc } of one-hand weapons, shields and held items in the bags
local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local getBagLink = (C_Container and C_Container.GetContainerItemLink) or GetContainerItemLink
local function bagList()
  if not bagDirty then return bagHands end
  bagDirty = false
  wipe(bagHands)
  if not (getNumSlots and getBagLink) then return bagHands end
  for bag = 0, tonumber(NUM_BAG_SLOTS) or 4 do
    for i = 1, tonumber(getNumSlots(bag)) or 0 do
      local link = getBagLink(bag, i)
      if FLT.Str then link = FLT.Str(link) end
      local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
      local loc = id and select(4, GetItemInfoInstant(id))
      if loc and HAND_LOC[loc] then bagHands[#bagHands + 1] = { id = id, link = bare(link), loc = loc } end
    end
  end
  local altItems = Who.Items and Who.Items() -- another character planned for: his saved bags and bank instead (beta5)
  if altItems then wipe(bagHands); bagDirty = true end
  for id in pairs(altItems or FLT.bankItems or {}) do
    local loc = type(id) == "number" and select(4, GetItemInfoInstant(id))
    if loc and HAND_LOC[loc] then bagHands[#bagHands + 1] = { id = id, loc = loc, bank = true } end
  end
  return bagHands
end
local function dualWield()
  if not (FLT.CanDualWield and FLT.CanDualWield()) then return false end
  if IsPlayerSpell and not (Who.Active and Who.Active()) then return IsPlayerSpell(674) and true or false end -- Dual Wield (warriors / hunters learn it at 20)
  return (UnitLevel and UnitLevel("player") or 0) >= 20
end
-- can an item of this kind go into the hand (16 main, 17 off)?
local function fits(loc, hand, dw)
  if hand == 16 then return loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONMAINHAND" end
  if loc == "INVTYPE_SHIELD" or loc == "INVTYPE_HOLDABLE" then return true end
  return dw and (loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONOFFHAND") or false
end
-- the best pair with the item: value, the partner's ID (nil = none in bags / bank), the hand the partner goes to, true when
-- the partner lies in the bank
local function bestPair(id, loc, link)
  local dw = dualWield()
  local best, bestP, bestHand, bestBank
  for _, hand in ipairs({ 16, 17 }) do
    if fits(loc, hand, dw) then
      local v = itemValue(id, hand, link)
      if v then
        local other = hand == 16 and 17 or 16
        local pv, pid, pbank = 0, nil, nil
        for _, e in ipairs(bagList()) do
          if fits(e.loc, other, dw) and (e.id ~= id or ((Who.ItemCount and Who.ItemCount(e.id)) or (GetItemCount and GetItemCount(e.id, true)) or 0) >= 2) then
            local _, _, _, l2, _, c2, s2 = GetItemInfoInstant(e.id)
            if FLT.GearCanUse(l2, c2, s2) and forMyClass(e.id) then
              local ev = itemValue(e.id, other, e.link)
              if ev and ev > pv then pv, pid, pbank = ev, e.id, e.bank end
            end
          end
        end
        if not best or v + pv > best then best, bestP, bestHand, bestBank = v + pv, pid, other, pbank end
      end
    end
  end
  return best, bestP, bestHand, bestBank
end
GV._bagDirty = function() bagDirty = true end -- tests

-- Value of an item and the change against what is worn: value, delta (nil = no data yet / not gear). With the link the
-- random bonus counts (user 05.11.: "... of the Bear" in the bags was valued without its stats - always a downgrade)
function GV.Upgrade(id, link)
  local _, _, _, loc, _, cid, sub = GetItemInfoInstant(id)
  local slots = loc and FLT.GEAR_LOC_SLOTS and FLT.GEAR_LOC_SLOTS[loc]
  if not slots then return nil end
  -- gear the class cannot use has no Value (6.2.17, Discord djmarscomet 24.11.: the tracker marked a two-handed mace as an
  -- upgrade for a hunter - the tooltip and the bag marks checked it, the tracker / History did not)
  if FLT.GearCanUse and not FLT.GearCanUse(loc, cid, sub) then return nil end
  local slot = slotFor(loc, slots)
  link = link and tonumber(link:match("item:(%d+)")) == id and bare(link) or nil
  local v = itemValue(id, slot, link)
  if not v or not forMyClass(id) then return nil end
  for _, s in ipairs(slots) do
    if GetInventoryItemID and GetInventoryItemID("player", s) == id then return v, 0, true end
  end
  -- a two-hander worn: a one-hand item is compared as a pair with the best partner from the bags (6.4.0-beta4, see bestPair);
  -- 8th value = the partner's ID (nil = none), 9th = its hand. An off-hand item without a main-hand partner has nothing to
  -- compare with - it would always be "slot empty" (user 06.11.: every shield an upgrade): no Value
  if HAND_LOC[loc] then
    local mh = GetInventoryItemID and GetInventoryItemID("player", 16)
    if mh and select(4, GetItemInfoInstant(mh)) == "INVTYPE_2HWEAPON" then
      local pair, partner, hand, inBank = bestPair(id, loc, link)
      if not pair or (OH_LOC[loc] and not partner) then return v end
      local base2 = wornValue(16)
      if not base2 then return v end
      return pair, pair - base2, false, base2, nil, setDelta(id, { 16, 17 }), true, partner, hand, inBank
    end
  end
  local base, replaced, cover
  if loc == "INVTYPE_2HWEAPON" then
    -- shield tanks (Protection warriors and paladins) need the shield: a two-hander is no upgrade for them (6.2.5,
    -- Discord 11.11., as Gear Judge does) - unless they wear one already
    local _, cls = UnitClass("player")
    if (cls == "WARRIOR" or cls == "PALADIN") and GV.SpecName() == "Protection" then
      local mh = GetInventoryItemID and GetInventoryItemID("player", 16)
      if not (mh and select(4, GetItemInfoInstant(mh)) == "INVTYPE_2HWEAPON") then return v end
    end
    local a, b = wornValue(16), wornValue(17)
    base = a and b and (a + b); cover = { 16, 17 }
  elseif #slots == 2 and (loc ~= "INVTYPE_WEAPON" or (FLT.CanDualWield() and select(6, GetItemInfoInstant(GetInventoryItemID("player", 17) or 0)) == 2)) then
    local a, b = wornValue(slots[1]), wornValue(slots[2])
    if a and b then
      -- the item is valued for each slot it can go to: main hand and off hand weigh weapon DPS very differently (6.2.3,
      -- Discord Jax 09.11.: a weaker dagger was valued as a main hand against the worn off-hand dagger -> "Upgrade 70%").
      -- It replaces where it gains most - in Value, not in % of the slot (6.2.5: a strong main hand was compared with a
      -- weak off hand, whose small Value made any gain a big %); rings / trinkets (same gain): the weaker worn one.
      local va, vb = itemValue(id, slots[1], link), itemValue(id, slots[2], link)
      if not (va and vb) then return v end
      local useA
      if a <= 0 or b <= 0 then useA = a <= 0
      else
        local ga, gb = va - a, vb - b
        useA = ga > gb or (ga == gb and a <= b)
      end
      if useA then v, base, replaced = va, a, slots[1] else v, base, replaced = vb, b, slots[2] end
      cover = { replaced } -- named in the tooltip
    end
  else
    base = wornValue(slot); cover = { slot }
  end
  if not base then return v end
  -- 7th value (6.2.13-beta9, user 20.11.: warlock, every item "slot empty"): something IS worn there - its Value is just 0
  -- (Geared Forever gives casters no armor weight, so plain white armor counts nothing)
  local wornThere = false
  for _, s in ipairs(cover or {}) do if GetInventoryItemLink("player", s) then wornThere = true end end
  -- the delta is the item alone; 6th value: what set bonuses add / take on top (shown as an own tooltip line)
  return v, v - base, false, base, replaced, setDelta(id, cover), wornThere
end

-- the Value of everything worn, active set bonuses included; nil while an item has no data yet
local GEAR_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 } -- no shirt, no tabard
local function gearTotal()
  if gearSum then return gearSum end
  local t = 0
  for _, s in ipairs(GEAR_SLOTS) do
    local v = wornValue(s)
    if not v then return nil end
    t = t + v
  end
  if FLT.ITEM_SETS then for set, n in pairs(wornSets()) do t = t + bonusValue(set, n) end end
  gearSum = t
  return t
end
GV.Total = gearTotal
-- "2.4" / "2,4" (the client's decimal separator), from 10 % on without decimals
function GV.Pct(p)
  p = tonumber(p) or 0
  local s = string.format(p >= 9.95 and "%.0f" or "%.1f", p)
  local sep = type(DECIMAL_SEPERATOR) == "string" and DECIMAL_SEPERATOR or "."
  return sep ~= "." and (s:gsub("%.", sep)) or s
end

-- What players see is the change in % of the whole gear's Value (6.2.5, user 11.11.: "vergleich zum gesamten gear";
-- before it was % of the replaced item, so a weak worn item made every small gain huge): kind, pct
-- kind: "up" / "down" / "same" / "new" (nothing worn there, or it has no value) / "worn"; nil = no data yet;
-- third value: the slot compared with when there are two (rings, trinkets, dual wield)
-- 4th / 5th value: kind and % with the set bonuses it loses or completes (user 09.11.: the arrows stay for the item
-- alone - "theoretically better", worth taking along - and the tooltip shows the set line too); nil = no set change
local function kindOf(d, tot)
  local pct = d / tot * 100
  if pct >= 0.1 then return "up", pct elseif pct <= -0.1 then return "down", -pct end
  return "same"
end
function GV.Change(id, link)
  local v, d, equipped, base, replaced, sd, wornThere, partner, hand, inBank = GV.Upgrade(id, link)
  if not v then return nil end
  if equipped then return "worn" end
  if not d then return nil end
  local tot = gearTotal()
  if not base or base <= 0 then
    -- nothing (of Value) worn there: "new", with the % when there is other gear to compare with
    -- 9th value: an item is worn there, it only has no Value (not "slot empty")
    if v <= 0 then return "same" end
    return "new", tot and tot > 0 and v / tot * 100 or nil, nil, nil, nil, nil, nil, nil, wornThere
  end
  if not tot or tot <= 0 then return nil end
  local kind, pct = kindOf(d, tot)
  local sKind, sPct
  if sd and sd ~= 0 then sKind, sPct = kindOf(d + sd, tot) end
  -- 7th / 8th value (6.2.13): the same change in % of the replaced item (QoL "Gear Value shows": item against item / both)
  -- 10th / 11th value (6.4.0-beta4): a two-hander worn - the off-hand partner of the pair from the bags and its hand, or
  -- false when a one-hand weapon was compared alone (no partner)
  local pairNote = nil
  if hand then pairNote = partner or false end
  return kind, pct, kind == "up" and replaced or nil, sKind, sPct, sd, math.abs(d) / base * 100,
    sd and sd ~= 0 and math.abs(d + sd) / base * 100 or nil, nil, pairNote, hand, inBank
end

-- own arrows (tools/art/arrows.py); the client's Arrow-Up-Up was tiny and odd in the tooltip (beta10)
local ASSET = (FLT.UI and FLT.UI.ASSET_ROOT) or FLT.ASSET_ROOT or "Interface\\AddOns\\OneForAll\\Assets\\"
local OFA = "|cffc8961eOFA|r "  -- dark yellow (user 16.10.)
-- 6.5.0-beta18 (user 29.11.: "Tooltip von Pawn besser ... OFA weg lassen, stattdessen den jeweiligen spec ... in klassenfarbe ... der pfeil
-- von pawn ... das wort Upgrade kann dann auch weg"): "<spec or profile>: <arrow> +35%"; up = the client's own bag upgrade arrow
-- (atlas bags-greenarrow, in the Forever client - nothing of Pawn), down = our red arrow
local UP = "|A:bags-greenarrow:16:15|a"
local DOWN = "|T" .. ASSET .. "icon_arrow_down:16:16:0:0|t"
GV.UP, GV.DOWN = UP, DOWN
local nameLine -- (below)
-- while the Gear Planner plans for another character his name comes first (beta6: "Smoergi Temp - Beast Mastery")
local function who()
  local d = Who.Data and Who.Data()
  local n = GV.DisplayName() or "OneForAll"
  if d then n = ((type(d.full) == "string" and d.full:gsub("%-.*$", "")) or d.name or "?") .. " - " .. n end
  return nameLine(n)
end
-- "OFA <gold star> Wishlist" in item tooltips (user 03.11.), the star tinted like the wishlist star
GV.WISH = OFA .. "|T" .. ASSET .. "icon_star:16:16:0:0:64:64:0:64:0:64:255:209:64|t " -- the word "Wishlist" is added where shown (translated)
-- tooltip: green "<spec>: <arrow> +30%", red "<spec>: <arrow> -12%" (Pawn's look since 6.5.0-beta18; before "OFA Upgrade: 30%");
-- Quality of Life switch "gearValue", on by default (user 16.10.)
local function drawLine(tt, id, itemLink, label, compact)
  local _, _, _, loc, _, cid, sub = GetItemInfoInstant(id)
  if not (loc and FLT.GEAR_LOC_SLOTS and FLT.GEAR_LOC_SLOTS[loc]) or not FLT.GearCanUse(loc, cid, sub) then return end
  local kind, pct, slot, sKind, sPct, sd, iPct, siPct, wornThere, partner, hand, inBank = GV.Change(id, itemLink)
  local mode = FLT.QoL and FLT.QoL.Get and FLT.QoL.Get("gvMode") or "overall"
  -- with two slots (rings, trinkets, dual wield): which worn item it is compared with (user 17.10.)
  -- only for upgrades: a downgrade replaces nothing (user 22.10.)
  local link = kind == "up" and slot and GetInventoryItemLink("player", slot)
  local which = link and link:match("%[(.-)%]")
  which = which and ("  |cffb0b0b0" .. string.format(L["(replaces %s)"], which) .. "|r") or ""
  -- two-hander worn (6.4.0-beta4): with which item from the bags the pair was compared, or that it was compared alone
  if partner then
    local pn = (GetItemInfo and GetItemInfo(partner)) or ("item:" .. partner)
    if inBank then pn = string.format(L["%s from your bank"], pn) end
    which = "  |cffb0b0b0" .. string.format(hand == 16 and L["(with %s in the main hand, against your two-hander)"] or L["(with %s in the off hand, against your two-hander)"], pn) .. "|r"
  elseif partner == false then
    which = "  |cffb0b0b0" .. L["(alone against your two-hander - nothing for the other hand in your bags or bank)"] .. "|r"
  end
  local function note(extra)
    if compact then return end -- the other specs: one line each
    local t = extra and extra:gsub("^%s+", "")
    if t and t ~= "" then tt:AddLine("      " .. t, 0.69, 0.69, 0.69, true) end -- wraps to the tooltip width
  end
  -- ip: % of the replaced item; mode "item" shows it instead, "both" first with the whole gear's in brackets (6.2.13)
  local function line(k, p, extra, ip, lab)
    lab = lab or label
    -- only an upgrade or a downgrade has a line ("same" has no %: with "Both" it asked GV.Pct(nil) - 6.2.14-beta2, user 22.11.)
    if (k ~= "up" and k ~= "down") or not p then return end
    local shown, more = p, ""
    if ip and mode == "item" then shown = ip
    elseif ip and mode == "both" then shown, more = ip, " " .. string.format(L["(overall %s%%)"], GV.Pct(p)) end
    if k == "up" then tt:AddLine(lab .. UP .. "+" .. GV.Pct(shown) .. "%" .. more, 0.25, 1, 0.25)
    elseif k == "down" then tt:AddLine(lab .. DOWN .. " -" .. GV.Pct(shown) .. "%" .. more, 1, 0.3, 0.3) end
    -- the grey note in brackets on its own line below (6.4.0-beta5, user 27.11.: "sonst wird der tooltip so gross")
    note(extra)
  end
  if kind == "new" then
    -- no "item against item" here: against a Value of 0 there is no %; the whole gear's % when there is one
    if pct then line("up", pct, "  |cffb0b0b0" .. (wornThere and L["(worn item has no value for you)"] or L["(slot empty)"]) .. "|r")
    else tt:AddLine(label .. UP .. " " .. (wornThere and L["(worn item has no value for you)"] or L["(slot empty)"]), 0.25, 1, 0.25) end
    return
  end
  -- about as good as the worn item (less than 0.1 % of the whole gear): a grey line instead of none, so it is clear it was
  -- compared (6.2.14-beta6, Discord 21.11.: "wieso diese items nicht verglichen werden" - Crimson Silk Vest against
  -- Violet Sorcerer's Robes, -5 Intellect / +3 spell power)
  if kind == "same" then tt:AddLine(label .. L["About the same value as your worn item"], 0.7, 0.7, 0.7); return end
  line(kind, pct, which, iPct)
  -- set bonuses (6.2.2, user 09.11.): a second line with the bonus it loses / completes, e.g. green "Upgrade: 8%" and
  -- red "Downgrade: 5% (set bonus lost)" - the item itself is better, worn now it costs the bonus
  -- the same item counting the set bonus: indented, the reason first and no spec name (6.5.0-beta21, user 29.11.: "zwei eintraege
  -- von uns ... mit unterschiedlichen werten" - with the spec name it looked like a second spec)
  if sKind and not compact then
    line(sKind, sPct, nil, siPct, "    |cffb0b0b0" .. (sd < 0 and L["(set bonus lost)"] or L["(with set bonus)"]) .. "|r ")
  end
end

-- the other specs / own weight profiles shown under the line (6.5.0-beta19, user 29.11.: "show other specs als dropdown ... standard ist
-- immer der aktive ... dann alle zur auswahl die angelegt sind"): keys "s1"-"s3" (the class's specs) and "p1".. (profiles), chosen per
-- character in OneForAllCharDB.gvOther; the active one is always the first line and not repeated
function GV.ActiveKey()
  if not W then buildWeights() end
  local pick = type(CDB()) == "table" and CDB().gearSpec
  if pick == "custom" then local _, cur = GV.Profiles(); return "p" .. cur end
  if type(pick) == "number" then return "s" .. pick end
  if type(pick) == "string" and pick:sub(1, 5) == "pawn:" and specName == "Pawn" then return pick end
  return autoTree and ("s" .. autoTree) or nil
end
function GV.OtherSpecs()
  local out = {}
  local specs = GV.Specs()
  for i, sp in ipairs(specs) do out[#out + 1] = { key = "s" .. i, label = L[sp.name] } end
  for i, pr in ipairs((GV.Profiles())) do out[#out + 1] = { key = "p" .. i, label = pr.name } end
  for _, sc in ipairs(GV.PawnScales()) do out[#out + 1] = { key = sc.key, label = sc.name, pawn = true } end
  return out
end
-- runs fn with the weights of another spec / profile (their own caches; the active one is untouched)
function GV.WithSpec(key, fn)
  if not W then buildWeights() end
  local pick = tonumber(key:match("^s(%d)$")) or (key:sub(1, 5) == "pawn:" and key) or nil
  local pn = tonumber(key:match("^p(%d+)$"))
  if pn then
    local list, cur = GV.Profiles()
    pick = list[pn] and (pn == cur and CDB().gearCustom or list[pn].w)
    if type(pick) ~= "table" then return end
  end
  if not pick then return end
  local c = alt[key]
  if not c then
    c = { values = {}, worn = {} }
    c.W, c.name = weightsFor(pick)
    if not c.W then return end
    alt[key] = c
  end
  if c.gen ~= GV.gen then wipe(c.worn); c.gearSum = nil; c.gen = GV.gen end
  local sW, sN, sV, sWo, sS = W, specName, values, worn, gearSum
  W, specName, values, worn, gearSum = c.W, c.name, c.values, c.worn, c.gearSum
  local ok = pcall(fn)
  c.gearSum = gearSum
  W, specName, values, worn, gearSum = sW, sN, sV, sWo, sS
  return ok
end
-- "Hunter: Beast Mastery" -> "Beast Mastery": Pawn's scale names start with the class (6.5.0-beta23, user 29.11.: "schoener waere es ohne
-- das Hunter sonst wird der tooltip so lange"); only the player's own class is cut off
local function noClass(name)
  local loc = UnitClass("player")
  if type(name) == "string" and type(loc) == "string" and loc ~= "" and name:sub(1, #loc + 2) == loc .. ": " then return name:sub(#loc + 3) end
  return name
end
GV.NoClass = noClass
nameLine = function(name)
  name = noClass(name)
  local _, cls = UnitClass("player")
  local c = cls and type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS[cls]
  local hex = c and (c.colorStr or string.format("ff%02x%02x%02x", (c.r or 1) * 255, (c.g or 1) * 255, (c.b or 1) * 255)) or "ffc8961e"
  return "|c" .. hex .. name .. ":|r "
end
function GV.TooltipLine(tt, id, itemLink)
  drawLine(tt, id, itemLink, who(), false)
  local pick = type(CDB()) == "table" and CDB().gvOther
  if type(pick) ~= "table" or not next(pick) then return end
  local active = GV.ActiveKey()
  for _, o in ipairs(GV.OtherSpecs()) do
    if pick[o.key] and o.key ~= active then
      GV.WithSpec(o.key, function() drawLine(tt, id, itemLink, nameLine(o.label), true) end)
    end
  end
end

-- /ofa gv (6.2.5-beta2, user 11.11.: "kann ich das im spiel irgendwie testen?"): how the Value of the item under the mouse
-- (or a linked item: /ofa gv [link]) comes about - weights, item, worn item, change, whole gear
function GV.Debug(itemString)
  local say = FLT.Msg or print
  local link = itemString
  if not link and GameTooltip and GameTooltip:IsShown() and GameTooltip.GetItem then link = FLT.Str((select(2, GameTooltip:GetItem()))) end
  local id = link and tonumber(link:match("item:(%d+)"))
  if not id then say(L["Point at an item (or shift-click it into the line), then type /ofa gv."]) return end
  if not W then buildWeights() end
  local name = (GetItemInfo and GetItemInfo(id)) or ("item:" .. id)
  say(string.format(L["Gear Value of %s - weights: %s, level %d"], name, GV.DisplayName() or L["Leveling"], UnitLevel("player") or 0))
  local v, d, equipped, base, replaced, sd = GV.Upgrade(id, link)
  local tot = gearTotal()
  if not v then say(L["No Value (not gear for you, or no item data yet)."]) return end
  local slots = {}
  for _, s in ipairs(GEAR_SLOTS) do local wv = wornValue(s); if wv and wv ~= 0 then slots[#slots + 1] = s .. "=" .. string.format("%.1f", wv) end end
  say(string.format(L["Worn Value per slot: %s"], table.concat(slots, "  ")))
  say(string.format(L["Item: %.1f  |  replaces: %s (slot %s)  |  change: %s  |  whole gear: %s"], v,
    base and string.format("%.1f", base) or "-", tostring(replaced or (equipped and "worn") or "-"),
    d and string.format("%+.1f", d) or "-", tot and string.format("%.1f", tot) or "-"))
  local kind, pct = GV.Change(id, link)
  say(string.format(L["Result: %s %s%%"], tostring(kind), pct and GV.Pct(pct) or "-") ..
    ((sd and sd ~= 0) and ("  (" .. string.format(L["set bonus %+.1f"], sd) .. ")") or ""))
end

-- refresh: talents / level change the weights, gear changes the worn values
local ev = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED", "TRAIT_CONFIG_UPDATED",
  "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
  "PLAYERBANKSLOTS_CHANGED" }) do pcall(ev.RegisterEvent, ev, e) end
ev:SetScript("OnEvent", function(_, event)
  if event == "BAG_UPDATE_DELAYED" or event:find("BANK") then bagDirty = true; return end -- only marks the list (bestPair) old
  if event == "PLAYER_EQUIPMENT_CHANGED" then resetWorn(); setWorn = nil; bagDirty = true else W = nil; GV.gen = (GV.gen or 0) + 1 end
end)
-- another character to plan for (FLT.Who.Set): everything worked out for the last one is forgotten
function GV.Retarget()
  GV._reset(); wipe(alt)
  if FLT.GearMarks and FLT.GearMarks.Refresh then FLT.SafeCall("GearMarks", FLT.GearMarks.Refresh) end
end
GV._reset = function() W = nil; setWorn = nil; wipe(values); resetWorn(); wipe(speeds); wipe(classOK); bagDirty = true end -- tests
