local _, FLT = ...

-- Player position inside a dungeon (6.4.0-beta7, user 28.11.2026: "mach mir daraus bitte mal eine testversion").
-- The game hides the own position inside instances, but the navigation arrow still tells the distance to a super-tracked
-- map pin - also to a flight master of any continent, measured in the instance's own coordinates. We track a few flight
-- masters around the dungeon in turn (Data/DungeonAnchors.lua), read the distance to each and work out x, y, z from them
-- (least squares). Our dungeon maps lie in the same coordinates (u = C - y, v = C - x; Data/DungeonMaps.lua).
-- Runs only while a dungeon map of the dungeon you are in is shown and the option is on (QoL "dungeonPos"); the arrow's
-- own target and its marker on the screen are given back when it stops. OnUpdate only while running.

local DL = {}
FLT.DungeonLocator = DL
DL.C = 32 * 1600 / 3

local ACTIVE = 6        -- flight masters in the rotation (the rest of the list replaces those that never answer)
local SETTLE = 0.1      -- s after a switch before the distance is read
local TIMEOUT = 0.7     -- s without a new reading -> that flight master missed
local MAX_AGE_MOVING, MAX_AGE_STILL = 1.2, 6
local MAX_RMS = 12      -- yards: worse fits are not shown
local MIRROR_TRY = { 600, -600, 0 } -- extra start heights when a fit is bad (see solve)

local running, mapId, onFix
local list, pool, anchors -- anchors[i] = { id, x, y, z, d, t, misses, ok }
local current, switchedAt, lastRead, lastReadAnchor
local moving = false
local fix -- { x, y, z, t }
local saved, markerAlpha

local driver = CreateFrame("Frame")
driver:Hide()

local function pinType()
  return (Enum and Enum.SuperTrackingMapPinType and Enum.SuperTrackingMapPinType.TaxiNode) or 2
end

function DL.Available()
  return type(C_SuperTrack) == "table" and type(C_SuperTrack.SetSuperTrackedMapPin) == "function"
    and type(C_Navigation) == "table" and type(C_Navigation.GetDistance) == "function" and FLT.DUNGEON_ANCHORS ~= nil
end

function DL.On()
  local Q = FLT.QoL
  return Q and Q.Get and Q.Get("dungeonPos") and true or false
end

-- the instance map ID we are in (nil outside instances)
function DL.InstanceMap()
  if not (IsInInstance and IsInInstance()) then return nil end
  local id = GetInstanceInfo and select(8, GetInstanceInfo())
  return tonumber(id)
end

local function remember()
  local s = {}
  local ST = C_SuperTrack
  if ST.GetSuperTrackedMapPin then s.kind, s.id = ST.GetSuperTrackedMapPin() end
  if ST.GetSuperTrackedQuestID then s.quest = ST.GetSuperTrackedQuestID() end
  if ST.IsSuperTrackingUserWaypoint then s.waypoint = ST.IsSuperTrackingUserWaypoint() end
  return s
end

local function restore(s)
  local ST = C_SuperTrack
  if ST.ClearSuperTrackedMapPin then pcall(ST.ClearSuperTrackedMapPin) end
  if not s then return end
  if s.kind and s.id then pcall(ST.SetSuperTrackedMapPin, s.kind, s.id) end
  if s.quest and s.quest ~= 0 and ST.SetSuperTrackedQuestID then pcall(ST.SetSuperTrackedQuestID, s.quest) end
  if s.waypoint and ST.SetSuperTrackedUserWaypoint then pcall(ST.SetSuperTrackedUserWaypoint, true) end
end

-- the arrow's marker on the screen would jump between the flight masters: hidden while we run
local function hideMarker(hide)
  local m = SuperTrackedFrame
  if not (m and m.SetAlpha) then return end
  if hide then
    if markerAlpha == nil then markerAlpha = m:GetAlpha() or 1 end
    m:SetAlpha(0)
  elseif markerAlpha ~= nil then
    m:SetAlpha(markerAlpha); markerAlpha = nil
  end
end

local function switchTo(i, now)
  current, switchedAt = i, now
  local a = anchors[i]
  if not pcall(C_SuperTrack.SetSuperTrackedMapPin, pinType(), a.id) then a.misses = a.misses + 1 end
end

local function nextIndex()
  return (current % #anchors) + 1
end

-- a flight master that never answers is swapped for the next one of the list
local function missed(a)
  a.misses = a.misses + 1
  if a.misses >= 3 and not a.ok and #pool > 0 then
    local id = table.remove(pool, 1)
    local n = FLT.DUNGEON_ANCHORS.nodes[id]
    a.id, a.x, a.y, a.z, a.d, a.t, a.misses = id, n[1], n[2], n[3], nil, nil, 0
  end
end

-- least squares (Levenberg-Marquardt) for x, y, z from the distances; points = { { x, y, z, distance } }; returns x, y, z, rms
local function sqErr(points, x, y, z)
  local sum = 0
  for _, p in ipairs(points) do
    local dx, dy, dz = x - p[1], y - p[2], z - p[3]
    local e = math.sqrt(dx * dx + dy * dy + dz * dz) - p[4]
    sum = sum + e * e
  end
  return sum
end
function DL.Solve(points, x, y, z)
  if #points < 4 then return nil end
  local err = sqErr(points, x, y, z)
  local lambda = 1e-3
  for _ = 1, 60 do
    local a11, a12, a13, a22, a23, a33, b1, b2, b3 = 0, 0, 0, 0, 0, 0, 0, 0, 0
    for _, p in ipairs(points) do
      local dx, dy, dz = x - p[1], y - p[2], z - p[3]
      local r = math.sqrt(dx * dx + dy * dy + dz * dz)
      if r < 1e-6 then r = 1e-6 end
      local jx, jy, jz = dx / r, dy / r, dz / r
      local e = r - p[4]
      a11, a12, a13 = a11 + jx * jx, a12 + jx * jy, a13 + jx * jz
      a22, a23, a33 = a22 + jy * jy, a23 + jy * jz, a33 + jz * jz
      b1, b2, b3 = b1 + jx * e, b2 + jy * e, b3 + jz * e
    end
    -- damped: the flight masters lie nearly level, so the height alone is weakly determined
    local d11, d22, d33 = a11 * (1 + lambda) + 1e-9, a22 * (1 + lambda) + 1e-9, a33 * (1 + lambda) + 1e-6
    local det = d11 * (d22 * d33 - a23 * a23) - a12 * (a12 * d33 - a23 * a13) + a13 * (a12 * a23 - d22 * a13)
    if math.abs(det) < 1e-18 then return nil end
    local s1 = (b1 * (d22 * d33 - a23 * a23) - a12 * (b2 * d33 - a23 * b3) + a13 * (b2 * a23 - d22 * b3)) / det
    local s2 = (d11 * (b2 * d33 - a23 * b3) - b1 * (a12 * d33 - a23 * a13) + a13 * (a12 * b3 - b2 * a13)) / det
    local s3 = (d11 * (d22 * b3 - b2 * a23) - a12 * (a12 * b3 - b2 * a13) + b1 * (a12 * a23 - d22 * a13)) / det
    local nx, ny, nz = x - s1, y - s2, z - s3
    local nerr = sqErr(points, nx, ny, nz)
    if nerr < err then
      x, y, z, err = nx, ny, nz, nerr
      lambda = math.max(lambda / 3, 1e-7)
      if math.abs(s1) + math.abs(s2) + math.abs(s3) < 0.005 then break end
    else
      lambda = lambda * 4
      if lambda > 1e6 then break end
    end
  end
  return x, y, z, math.sqrt(err / #points)
end

local pts = {}
local function solve(now)
  wipe(pts)
  local maxAge = moving and MAX_AGE_MOVING or MAX_AGE_STILL
  for _, a in ipairs(anchors) do
    if a.d and a.t and now - a.t <= maxAge then pts[#pts + 1] = { a.x, a.y, a.z, a.d } end
  end
  if #pts < 4 then return end
  local x0, y0, z0
  if fix then x0, y0, z0 = fix.x, fix.y, fix.z else x0, y0, z0 = DL.center[1], DL.center[2], DL.center[3] or 0 end
  local x, y, z, rms = DL.Solve(pts, x0, y0, z0)
  -- the flight masters lie nearly in one plane, so a second answer mirrored below / above them fits almost as well (6.4.1,
  -- Discord "No arrow on dungeon maps showing", Hall of Thanes: the rooms are at z 490 - 555, the solver started at 0 and found
  -- the mirror at z -333 with 33 yards error). When the fit is bad, also start above and below and take the best.
  if not x or rms > MAX_RMS then
    for _, dz in ipairs(MIRROR_TRY) do
      local x2, y2, z2, r2 = DL.Solve(pts, x0, y0, (DL.center[3] or z0 or 0) + dz)
      if x2 and (not x or r2 < rms) then x, y, z, rms = x2, y2, z2, r2 end
    end
  end
  if not x or rms > MAX_RMS then return end
  fix = fix or {}
  fix.x, fix.y, fix.z, fix.t, fix.rms = x, y, z, now, rms
  if onFix then pcall(onFix, DL.C - y, DL.C - x, z, rms) end
end

-- the view direction (6.4.0-beta16, user 28.11.: players said the arrow does not point where they look; GetPlayerFacing is
-- hidden inside instances, the arrow followed the way you walk). The navigation arrow also puts its target on the screen
-- (C_Navigation.GetFrame, like the game's own marker): a flight master in front of the camera sits left or right of the middle
-- by the angle between the view and that flight master, whose bearing we know from the position. view = camera yaw in
-- facing terms (0 = north, turning left). t = place on the screen from -1 (left edge) to 1 (right edge); tan(angle) = -t * K
-- with K = tan(half the horizontal field of view): first from the "cameraFov" setting, then learned from two flight masters
-- seen one after the other while standing (median of the last estimates).
local view = { ks = {} }
local atan2 = math.atan2 or math.atan -- (math.atan(y, x) in the test's Lua 5.4)
local function wrap(a)
  while a > math.pi do a = a - 2 * math.pi end
  while a < -math.pi do a = a + 2 * math.pi end
  return a
end
local function fovK()
  if view.k then return view.k end
  local fov = tonumber(GetCVar and GetCVar("cameraFov")) or 90
  return math.tan(math.rad(math.max(30, math.min(120, fov))) / 2)
end
local function screenT()
  local N = C_Navigation
  if not (N and N.GetFrame and WorldFrame) then return nil end
  if N.WasClampedToScreen and N.WasClampedToScreen() then return nil end -- behind you or off the screen
  local nav = N.GetFrame()
  if not (nav and nav.GetCenter) then return nil end
  local x, wx = nav:GetCenter(), WorldFrame:GetCenter()
  if issecretvalue and (issecretvalue(x) or issecretvalue(wx)) then return nil end
  if type(x) ~= "number" or type(wx) ~= "number" then return nil end
  local s, ws = nav:GetEffectiveScale() or 1, WorldFrame:GetEffectiveScale() or 1
  local half = (WorldFrame:GetWidth() or 0) * ws / 2
  if half < 1 then return nil end
  local t = (x * s - wx * ws) / half
  if t ~= t or math.abs(t) > 0.97 then return nil end
  return t
end
-- the field of view from two readings: b1 + atan(t1 K) = b2 + atan(t2 K)
local function learnK(r1, r2)
  if math.abs(r1.t - r2.t) < 0.3 then return end
  local best, bestE
  for k = 0.4, 2.6, 0.02 do
    local e = math.abs(wrap(r1.b - r2.b + math.atan(r1.t * k) - math.atan(r2.t * k)))
    if not bestE or e < bestE then best, bestE = k, e end
  end
  if not best or bestE > math.rad(2) or best < 0.45 or best > 2.55 then return end
  local ks = view.ks
  ks[#ks + 1] = best
  if #ks > 9 then table.remove(ks, 1) end
  if #ks >= 3 then
    local c = {}
    for i, v in ipairs(ks) do c[i] = v end
    table.sort(c)
    view.k = c[math.floor((#c + 1) / 2)]
  end
end
local function readView(a, now)
  if not fix then return end
  local t = screenT()
  if not t then return end
  local b = atan2(a.y - fix.y, a.x - fix.x)
  local r = { b = b, t = t, at = now, a = a }
  local last = view.last
  if last and last.a ~= a and not moving and now - last.at < 1.0 then learnK(last, r) end
  view.last = r
  local yaw = wrap(b + math.atan(t * fovK()))
  -- smoothed a little (two flight masters seldom agree to the degree); a big turn is taken at once
  if view.yaw and now - view.at < 2 and math.abs(wrap(yaw - view.yaw)) < math.rad(60) then
    yaw = wrap(view.yaw + wrap(yaw - view.yaw) * 0.6)
  end
  view.yaw, view.at = yaw, now
end
-- the view direction when one was seen within the last 2 s, else nil
function DL.View()
  if running and view.yaw and GetTime() - view.at <= 2 then return view.yaw end
end

local function step(now)
  local a = anchors[current]
  local waited = now - switchedAt
  if waited < SETTLE then return end
  local d = C_Navigation.GetDistance()
  if issecretvalue and issecretvalue(d) then return end
  if type(d) == "number" and d > 0 then
    -- the arrow still shows the last flight master for a moment after a switch: wait for a different value
    local same = lastReadAnchor and lastReadAnchor ~= a and lastRead and math.abs(d - lastRead) < 0.05
    if not same then
      a.d, a.t, a.misses, a.ok = d, now, 0, true
      lastRead, lastReadAnchor = d, a
      solve(now)
      readView(a, now)
      switchTo(nextIndex(), now)
      return
    end
  end
  if waited >= SETTLE + TIMEOUT then
    missed(a)
    switchTo(nextIndex(), now)
  end
end

-- an error no longer stops it for good (6.4.0-beta11, user 28.11.: the arrow stayed put after moving and sizing the small map
-- until the map was reopened): it waits a second and goes on; no reading for 4 s starts the round of flight masters afresh
local blockedUntil, lastOK = 0, 0
driver:SetScript("OnUpdate", function()
  local now = GetTime()
  if now < blockedUntil then return end
  local ok, err = pcall(step, now)
  if not ok then DL.lastError = tostring(err); blockedUntil = now + 1; return end
  if lastRead and lastReadAnchor and lastReadAnchor.t then lastOK = math.max(lastOK, lastReadAnchor.t) end
  if now - math.max(lastOK, DL.startedAt or now) > 4 then
    lastOK = now; DL.restarts = (DL.restarts or 0) + 1
    for _, a in ipairs(anchors) do a.misses = 0 end
    lastRead, lastReadAnchor = nil, nil
    pcall(switchTo, 1, now)
  end
end)

local motion = CreateFrame("Frame")
motion:RegisterEvent("PLAYER_STARTED_MOVING")
motion:RegisterEvent("PLAYER_STOPPED_MOVING")
motion:RegisterEvent("PLAYER_LEAVING_WORLD")
motion:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LEAVING_WORLD" then DL.Stop(); return end
  moving = event == "PLAYER_STARTED_MOVING"
end)

-- start for the instance map id with cb(u, v, z, rms) on every new position; false when it cannot run
function DL.Start(id, cb, centerU, centerV)
  if not DL.Available() or not DL.On() then return false end
  if DL.InstanceMap() ~= id then return false end
  local ids = FLT.DUNGEON_ANCHORS.maps[id]
  if not ids or #ids < 4 then return false end
  if running and mapId == id then onFix = cb; return true end
  if running then DL.Stop() end
  anchors, pool = {}, {}
  for i, nid in ipairs(ids) do
    local n = FLT.DUNGEON_ANCHORS.nodes[nid]
    if n then
      if #anchors < ACTIVE then anchors[#anchors + 1] = { id = nid, x = n[1], y = n[2], z = n[3], misses = 0 }
      else pool[#pool + 1] = nid end
    end
  end
  if #anchors < 4 then return false end
  -- start height = the middle of the map's room heights (fields 8 / 9 of its tiles), else 0
  local zs, zn = 0, 0
  local md = FLT.DUNGEON_MAP_DATA and FLT.DUNGEON_MAP_DATA[id]
  for _, t in ipairs(md and md.tiles or {}) do
    if t[8] and t[9] then zs, zn = zs + (t[8] + t[9]) / 2, zn + 1 end
  end
  DL.center = { DL.C - (centerV or DL.C), DL.C - (centerU or DL.C), zn > 0 and zs / zn or 0 }
  saved = remember()
  hideMarker(true)
  running, mapId, onFix, fix = true, id, cb, nil
  view.yaw, view.last = nil, nil -- the learned field of view stays for the session
  lastRead, lastReadAnchor = nil, nil
  DL.startedAt = GetTime()
  switchTo(1, GetTime())
  driver:Show()
  return true
end

function DL.Stop()
  if not running then return end
  running, onFix = false, nil
  driver:Hide()
  restore(saved); saved = nil
  hideMarker(false)
end

-- the game's facing (radians, 0 = north, turning left) when it gives one here, else nil (hidden inside instances)
function DL.Facing()
  local f = GetPlayerFacing and GetPlayerFacing()
  if issecretvalue and issecretvalue(f) then return nil end
  return type(f) == "number" and f or nil
end

-- /ofa dpos (test): what the locator sees - English only, for the test reports
function DL.Status()
  local out = {}
  out[#out + 1] = ("available %s, option %s, instance map %s, running %s"):format(tostring(DL.Available()), tostring(DL.On()),
    tostring(DL.InstanceMap()), tostring(running))
  local raw = GetPlayerFacing and GetPlayerFacing()
  out[#out + 1] = ("facing: GetPlayerFacing %s (%s), used %s"):format(issecretvalue and issecretvalue(raw) and "secret" or tostring(raw),
    type(raw), tostring(DL.Facing()))
  if running then
    local now = GetTime()
    for i, a in ipairs(anchors) do
      out[#out + 1] = ("%s%d: node %d  distance %s  age %s  misses %d"):format(i == current and ">" or " ", i, a.id,
        a.d and ("%.1f"):format(a.d) or "-", a.t and ("%.1fs"):format(now - a.t) or "-", a.misses)
    end
    out[#out + 1] = ("restarts %d, last error %s"):format(DL.restarts or 0, tostring(DL.lastError))
    local N = C_Navigation
    out[#out + 1] = ("view: screen %s, K %.2f (%s, cameraFov %s), yaw %s, age %s"):format(
      tostring(N and N.GetFrame and N.GetFrame() and true or false), fovK(), view.k and ("learned from " .. #view.ks) or "setting",
      tostring(GetCVar and GetCVar("cameraFov")), view.yaw and ("%.0f deg"):format(math.deg(view.yaw)) or "-",
      view.at and ("%.1fs"):format(now - view.at) or "-")
    if fix then
      out[#out + 1] = ("fix x %.1f y %.1f z %.1f  rms %.1f  age %.1fs"):format(fix.x, fix.y, fix.z, fix.rms or 0, now - fix.t)
      -- the spot on our map (Data/DungeonMaps.lua canvas yards) - for boss pins from players' reports (6.4.0-beta9)
      out[#out + 1] = ("map %d  u %.1f  v %.1f  (for boss positions)"):format(mapId or 0, DL.C - fix.y, DL.C - fix.x)
    end
  end
  return out
end

function DL.IsRunning() return running end
function DL.Fix() return fix end
