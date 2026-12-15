-- Smooth Zoom
--
-- Scroll the mouse wheel over the map to zoom in smoothly (100 % up to the set maximum) and
-- back out. How it works, following ViewportRenderState::resetupViewport in OpenSHC:
--
--   * setupViewport(x, y, width, height) fills the view's per-resolution table: tiles per row
--     (+0x88), rows (+0x8C), the middle (+0xAC/+0xB0), the centre tile offsets (+0xA4/+0xA8)
--     and the scroll speeds. A wrapper keeps the game's values and, while zoomed, shrinks them
--     to width / zoom x height / zoom, so the game draws a smaller piece of the map (less
--     work, and the camera may go as far as the smaller view allows). resetupViewport keeps
--     the middle where it was; the module then moves the camera so the point under the mouse
--     stays under the mouse.
--   * After the map and everything other modules draw on it, that smaller picture is
--     enlarged in place on the map surface to the whole map area (bilinear, or sharp pixels),
--     before the screen texts, the menu and the frame copy. The game's own copy to the screen
--     is unchanged, so this works with any graphics setting.
--   * Everything that turns the mouse into a map position gets the mouse divided by the zoom:
--     the marker pixel that finds the unit or building under the mouse, the tile under the
--     mouse, the wall cost bubble, the drag-select box and the click box.
--   * Zoom in and zoom out are Custom Hotkeys actions, on the mouse wheel by default. Custom
--     Hotkeys keeps a handled wheel notch from the game, so its "wheel jumps through the keeps"
--     does not fire. Zoom steps run in lua only while the wheel moves, the zoom glides or the Z
--     key was pressed; the rest is assembly (templates.lua).
--   * Below 100 % the game's own zoomed-out view (the Z key's) is used and magnified to the
--     wanted size. The Z key still works; it halves or doubles the zoom.

local templates = require("templates")

local M = {}

local AOB = {
  -- isInGameScreen block: cmp [view],0x10 / mov [hud],2 / ... / mov ecx,viewport /
  -- mov [..],ebp / call renderMap / call renderDisplayElements / (two moves other modules
  -- detour) / push eax / push ecx / mov ecx,viewport / call updateBuildingPreviewPosition
  frame = "83 3D ? ? ? ? 10 C7 05 ? ? ? ? 02 00 00 00 75 06 89 2D ? ? ? ? B9 ? ? ? ? 89 2D ? ? ? ? "
    .. "E8 ? ? ? ? E8 ? ? ? ? ? ? ? ? ? ? ? ? ? ? ? 50 51 B9 ? ? ? ? E8",
  -- renderMap's tail: the wall cost bubble at the mouse, zoomed in and zoomed out
  walltip = "39 AB 90 00 00 00 75 1E 8B BB 80 00 00 00 03 3D ? ? ? ? 8B B3 84 00 00 00 03 35 ? ? ? ? "
    .. "8B C7 8B CE EB 2A 8B 2D ? ? ? ? 8B B3 84 00 00 00 8B BB 80 00 00 00 8B 15 ? ? ? ?",
  -- updateBuildingPreviewPosition: end of the "mouse over a menu part" loop
  ubpp = "83 C2 10 83 F8 FF 8B CA 75 A9 33 C9 39 0E 0F 85 ? ? ? ? 83 3D",
  setup = "8B 44 24 04 8B 54 24 0C 53 89 81 ? ? ? ? 89 81 ? ? ? ? 8B 44 24 14",
  -- setupViewport: the scroll speeds and centre tile of its first resolution branch
  scroll = "C7 05 ? ? ? ? 14 00 00 00 89 35 ? ? ? ? A3 ? ? ? ? 89 91 A4 00 00 00 C7 81 A8 00 00 00 07 00 00 00",
  resetup = "8B 81 B0 00 00 00 8B 51 7C 56 8B B1 AC 00 00 00 57 8D 3C C2",
  mapsize = "B8 90 01 00 00 2B 05 ? ? ? ? 3D 90 01 00 00 75 02 33 C0 53 99 2B C2 55 8B A9 90 00 00 00",
  sel1 = "83 EC 3C 53 33 DB 55 89 99 ? ? ? ? A1",
  sel2 = "83 EC 14 A1 ? ? ? ? 8B 15 ? ? ? ? 3B C2 89 4C 24 10",
  sel3 = "A1 ? ? ? ? 8B 15 ? ? ? ? 83 EC 10 3B C2",
  hit = "83 EC 14 A1 ? ? ? ? 8B 15 ? ? ? ? 3B C2 53 55 56 8B E9",
  text = "8D 71 04 56 8D 78 1C 57 6A 7B 6A 2E B9 ? ? ? ? 89 2D ? ? ? ? E8 ? ? ? ? 55 55 6A 12 55 68 "
    .. "? ? ? ? 55 83 C6 03 56 83 C7 20 57 68 ? ? ? ? B9 ? ? ? ? C7 05 ? ? ? ? 01 00 00 00 E8",
  box = "6A 1A 68 CC 02 00 00 68 D8 0F 00 00 68 CC 02 00 00 55 B9 ? ? ? ? C7 05 ? ? ? ? 01 00 00 00 E8",
  modal = "8B F1 8B 4E 34 8B 5E 30 03 C9 B8 56 55 55 55 F7 E9 57 8B FA C1 EF 1F 33 ED 03 FA 39 2D ? ? ? ?",
  minimap = "8D 54 24 40 52 8D 44 24 40 89 4C 24 40 89 4C 24 44 50 B9 ? ? ? ? E8",
  momp = "E8 ? ? ? ? B9 ? ? ? ? E8 ? ? ? ? B9 ? ? ? ? E8 ? ? ? ? 53 B9 ? ? ? ? E8 ? ? ? ? B9 ? ? ? ? "
    .. "E8 ? ? ? ? 39 1D",
  ctw = "56 8B 74 24 08 85 F6 75 06 33 C0 5E C2 08 00 8B C6 57 8D 78 01 8A 10 83 C0 01 84 D2 75 F7 "
    .. "2B C7 50 8B 44 24 14 8D 44 C0 12 56 8D 0C 81 E8",
  -- renderMap, the first table index: lea edx,[eax+esi-2] / mov ecx,ebx / mov [esp+0x40],edx /
  -- call resetBatchedRender / mov eax,[ebx+edx*4+table]
  rows = "8D 54 30 FE 8B CB 89 54 24 40 E8 ? ? ? ? 8B 84 93 E8 E5 04 00",
  -- head of focusOnTile: the map turn (0, 6, 4, 2)
  -- playSFXAtLocation: the volume from the distance to the screen middle and where it is stored
  -- (the store is 31 bytes in)
  sound = "BA 64 00 00 00 2B D0 0F AF 97 60 1F 00 00 B8 1F 85 EB 51 F7 EA C1 FA 05 8B C2 C1 E8 1F 03 C2 "
    .. "8D 8C 49 EA 03 00 00 89 04 CE",
  -- playAmbientSoundStreamUnk (the sound system at +3; the ambient file table at +0x6B, 72
  -- bytes an ambient, the fire loop is ambient 3)
  ambient = "6A 01 B9 ? ? ? ? E8 ? ? ? ? 85 C0 0F 85 ? ? ? ? 8B 4C 24 04 56 8D 34 C9",
  -- playSoundStreamUnk; its AIL_set_stream_volume call at +0x1B3
  streamPlay = "56 8B F1 83 7E 08 00 0F 84 ? ? ? ? 53 8B 5C 24 14 F7 C3 00 00 00 40 57",
  -- setStreamAndSampleVolumeUnk; its AIL_set_stream_volume call at +0x66
  streamVolume = "56 8B F1 83 7E 08 00 74 ? 57 8B 7C 24 0C 83 7C BE 20 00 74 ? 85 FF 53 8B 5C 24 14 B8 1F 85 EB 51",
  -- the sound volume option's stream part; its AIL_set_stream_volume call at +0x1E
  streamOption = "8B 54 B1 5C 0F AF D0 8B 4C B1 0C B8 1F 85 EB 51 F7 EA C1 FA 05 8B C2 C1 E8 1F 03 C2 50 51 FF 15",
  orient = "A1 ? ? ? ? 85 C0 53 55 56 57 8B E9 BF 08 00 00 00 74 22 83 F8 06 75 07 BF 18 3A 01 00 "
    .. "EB 16 83 F8 04 75 07 BF 28 74 02 00",
}

local DEFAULTS = {
  max_zoom = 300,        -- percent
  min_zoom = 50,         -- percent; below 100 the game's zoomed-out view (Z) is used
  whole_map = true,      -- zoom out until the whole map is in view (as far as it is safe)
  zoom_step = 10,        -- percent per wheel notch
  smooth_time = 120,     -- ms, 0 = jump
  anchor = "cursor",     -- "cursor" or "center"
  picture = "sharp",     -- "sharp" (sharp bilinear), "soft" (bilinear), "pixels" (nearest)
  label = "while_zoomed", -- "while_zoomed", "always", "never"
  quiet_sound = 40,      -- percent: the quietest map sounds get zoomed all the way out (100 = off)
  redraw = 1,            -- zoomed out past the game's own view, the map is drawn every 1st, 2nd or 3rd frame
}

-- The shared data block (offsets).
local OFF = {
  RFIX = 0x00, MFIX = 0x04, ACTIVE = 0x08, WHEEL = 0x0C, NEEDSTEP = 0x10, SMX = 0x14, SMY = 0x18,
  NOW = 0x1C, MAPFRAME = 0x20, LABELON = 0x24, LABELW = 0x2C,
  WB = 0x30, HB = 0x40, BASE = 0x50,
  UW = 0x80, UH = 0x84, UBASE = 0x88,
  UCACHED = 0x9C, ULA = 0xA0, ULB = 0xA4, UDY = 0xA8, UWY = 0xAC, UWYC = 0xB0,
  LL = 0xB4, LT = 0xB8, LR = 0xBC, LB = 0xC0,
  LASTFLAG = 0xC4, SHARP = 0xC8, ACC0 = 0xCC,
  LABELSTR = 0xD0, CLIPADD = 0xF0, CLEARDW = 0xF4, SOUND = 0xF8, FIRE = 0xFC,
}
-- timing (from 0x100): +PT0..+PT6 the frame's points (low 32 bits of the time stamp counter):
-- start, before the game draws the map, after it (map layers start), after the map layers
-- (shrink starts), after the shrink, after the screen layers, after the screen texts and menu;
-- +PSUM six 64-bit sums of the parts, +PFI the 64-bit sum of the time between frame starts,
-- +PFRAMES timed frames, +PVALID which points this frame passed (1 start, 2 map layers)
OFF.PT0, OFF.PT1 = 0x100, 0x104
OFF.PT2, OFF.PT3, OFF.PT4, OFF.PT5, OFF.PT6 = 0x108, 0x10C, 0x110, 0x114, 0x118
OFF.PSUM, OFF.PFI, OFF.PFRAMES, OFF.PVALID = 0x120, 0x150, 0x158, 0x15C
-- redrawing the map only every EVERY frames when zoomed out: +EVERY the setting, +COUNT frames
-- since the last drawn one, +SKIP this frame skips the map, +SAVED a finished picture is kept,
-- with the scale, resolution and HUD state it was made for (+SRFIX, +SRESX, +SRESY, +SHUD)
OFF.EVERY, OFF.COUNT, OFF.SKIP, OFF.SAVED = 0x160, 0x164, 0x168, 0x16C
OFF.SRFIX, OFF.SRESX, OFF.SRESY, OFF.SHUD = 0x170, 0x174, 0x178, 0x17C
local PROF_FRAMES = 240
local DATA_SIZE = 0x180
local LINE = 4096                 -- dwords per buffer, more than the widest map area (4056)
local FONT = 0x12                 -- the font of the game's wall cost bubble

-- the view (ViewportRenderState) fields used from lua
local VP_MOUSE_IN_MAP, VP_X, VP_Y, VP_ZOOMED_OUT = 0x00, 0x78, 0x7C, 0x90

---------------------------------------------------------------------------------------
-- helpers
---------------------------------------------------------------------------------------

local function fail(msg)
  error(msg, 0)
end

local function scan(name)
  local ok, address = pcall(core.AOBScan, AOB[name])
  if not ok or address == nil or address == 0 then fail("could not find " .. name) end
  return address
end

local function u32(address) return core.readInteger(address) & 0xFFFFFFFF end

local function s32(address)
  local v = core.readInteger(address) & 0xFFFFFFFF
  if v >= 0x80000000 then v = v - 0x100000000 end
  return v
end

local function w32(address, value) core.writeInteger(address, math.floor(value) & 0xFFFFFFFF) end

local function byteAt(address) return core.readByte(address) & 0xFF end

local function callTarget(site)
  if byteAt(site) ~= 0xE8 then fail(string.format("no call at 0x%X", site)) end
  return (site + 5 + s32(site + 1)) & 0xFFFFFFFF
end

local function rel(from, to) return (to - (from + 5)) & 0xFFFFFFFF end

local function le(v)
  v = v & 0xFFFFFFFF
  return v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF
end

local function writeCall(site, target)
  local a, b, c, d = le(rel(site, target))
  core.writeCode(site, { 0xE8, a, b, c, d })
end

local function writeJump(site, target, size)
  local a, b, c, d = le(rel(site, target))
  local code = { 0xE9, a, b, c, d }
  for _ = 6, size do code[#code + 1] = 0x90 end
  core.writeCode(site, code)
end

local function writeOperand(address, value)
  local a, b, c, d = le(value)
  core.writeCode(address, { a, b, c, d })
end

local function expect(address, bytes, what)
  for i, b in ipairs(bytes) do
    if byteAt(address + i - 1) ~= b then fail("unexpected code at " .. what) end
  end
end

-- core.allocateAssembly writes every value as a constant line in front of the script; only the
-- values a script uses go in (UCP's fasm has 64 KB), and none may be negative.
local function assemble(script, values, what)
  local used = {}
  for name, value in pairs(values) do
    if script:find("%f[%w_]" .. name .. "%f[^%w_]") then
      if type(value) ~= "number" or value < 0 or value > 0xFFFFFFFF or value ~= math.floor(value) then
        fail(string.format("%s: value %s = %s cannot go into the assembly", what, name, tostring(value)))
      end
      used[name] = value
    end
  end
  return core.allocateAssembly(script, used)
end

---------------------------------------------------------------------------------------
-- state
---------------------------------------------------------------------------------------

local A = {}            -- addresses
local D                 -- data block
local settings = {}
-- The zoom is a scale: screen pixels per map pixel of the game's normal view (Z key off).
-- 1 = the game's normal view, 0.5 = the game's zoomed-out view (Z), 2 = everything twice as big.
-- It is the game's own zoom level (normal 1, zoomed out 0.5) times the magnification `mag`
-- (>= 1) this module adds by enlarging a smaller picture. Below 1 the zoomed-out view is used.
local mag = 1.0                -- magnification now
local zoomingOut = false       -- whether the wheel may go below 100 % (set each step)
local curS, target = 1.0, 1.0  -- scale now, scale the glide goes to
local lastFlag = nil           -- the game's zoom level at the last step (to notice the Z key)
local anchorX, anchorY = 0, 0
local fracX, fracY = 0.0, 0.0
local lastNow = nil
local areaW, areaH = nil, nil  -- the map area at the last step
local animating = false
local hideAt = 0
local resetup, mapsize, textWidth, drawMap
local zoomLive = false         -- the zoom actions act once every patch is in

local function mapArea() return A.view.mapArea() end

local function zoomedOut() return u32(A.vp + VP_ZOOMED_OUT) ~= 0 end

-- m > 1 enlarges a smaller picture, m < 1 (only in the zoomed-out view) shrinks a bigger one.
-- zoom is the scale on the screen (the game's zoom level times m).
local function setFactor(m, zoom)
  local r, mf = 0x10000, 0x10000
  if m > 1 then
    r = math.floor(65536 / m)
    if r > 0xFFFF then r = 0xFFFF end
    if r < 1 then r = 1 end
    mf = math.floor(m * 65536 + 0.5)
  elseif m < 1 then
    r = math.ceil(65536 / m)
    if r <= 0x10000 then r = 0x10001 end
    if r > 0x40000 then r = 0x40000 end
    mf = math.floor(m * 65536 + 0.5)
  end
  w32(D + OFF.RFIX, r)
  w32(D + OFF.MFIX, mf)
  -- every result pixel samples the source at its centre: (x + 0.5) * r - 0.5 when blending,
  -- (x + 0.5) * r for the nearest pixel; enlarging "sharp" steepens the blend by the zoom
  local acc0 = math.floor(r / 2)
  if settings.picture ~= "pixels" then acc0 = acc0 - 0x8000 end
  w32(D + OFF.ACC0, acc0)
  w32(D + OFF.SHARP, (settings.picture == "sharp" and m > 1) and 1 or 0)
  w32(A.view.scale, r)
  w32(A.view.zoom, math.floor(zoom * 65536 + 0.5))
  -- a bigger picture is drawn on a cleared surface (rows the game leaves out stay black)
  local clear = 0
  if m < 1 then
    local _, h = mapArea()
    local rows = math.floor(h / m) + 2 + 96
    if rows > 2076 then rows = 2076 end
    clear = math.floor(rows * A.view.pitch / 4)
  end
  w32(D + OFF.CLEARDW, clear)
end

-- Below 100 % the normal view is drawn bigger than the screen and shrunk while it fits: it keeps
-- the full-size pictures, so the steps between 100 % and 50 % stay sharp. The map surface is
-- 4056 pixels wide (the picture, the 150-pixel left margin and buildings standing out to the
-- right) and 2076 rows. Further out the game's zoomed-out view (Z) is used.
local NORMAL_WIDE = 3100
local NORMAL_TALL = 1850
local function normalLowest()
  local w, h = mapArea()
  if w <= 0 or h <= 0 then return 1 end
  return math.min(1, math.max(w / NORMAL_WIDE, h / NORMAL_TALL))
end

-- How far out the zoom may go. Out there the game draws the map bigger than the screen in its
-- zoomed-out view and the module shrinks it. The game's screen-to-tile table has no spare
-- entries around the 400 x 400 map, so a view wider than about 3080 map-surface pixels would
-- show tiles of the next row at its edges, and more than 400 rows would read before the table.
local WIDE_MAX = 3078
local ROWS_MAX = 400
local function lowest()
  local w, h = mapArea()
  if w <= 0 or h <= 0 then return 1 end
  local rowsBase = s32(D + OFF.BASE + 4)
  if not zoomedOut() then rowsBase = 2 * rowsBase end
  local tall = h + 4 * (ROWS_MAX - rowsBase) - 8
  if tall < h then tall = h end
  local safe = 0.5 * math.max(w / WIDE_MAX, h / tall)
  local want = settings.minZoom
  if settings.wholeMap then
    local n = s32(A.mapsize)
    if n <= 0 or n > 400 then n = 400 end
    want = math.min(w / (16 * n + 64), h / (8 * n + 64))
  end
  return math.min(1, math.max(safe, want, 0.2))
end

-- The label text ("150%") and its box width. The game's text width is only asked for once the
-- game runs (its fonts are not loaded while modules are enabled).
local setStreamVolume   -- the game's setStreamAndSampleVolumeUnk(sounds, stream, volume)
local function updateLabel(measure)
  local percent = math.floor(curS * 100 + 0.5)
  local text = tostring(percent) .. "%"
  local bytes = {}
  for i = 1, #text do bytes[#bytes + 1] = text:byte(i) end
  bytes[#bytes + 1] = 0
  core.writeBytes(D + OFF.LABELSTR, bytes)
  local width = 8 * #text
  if measure then
    local ok, w = pcall(textWidth, A.textmgr, D + OFF.LABELSTR, FONT)
    if ok and type(w) == "number" and w > 0 and w < 200 then width = w end
  end
  w32(D + OFF.LABELW, width + 12)
  -- map sounds: as loud as the zoom below 100 %, never below the setting (x 256)
  local f = math.max(settings.quietSound, math.min(1, curS))
  local v = math.floor(f * 256 + 0.5)
  if v ~= u32(D + OFF.SOUND) then
    w32(D + OFF.SOUND, v)
    -- the fire loop playing now: set its volume again (the game's own call, scaled on the way)
    if setStreamVolume and u32(D + OFF.FIRE) ~= 0 then
      pcall(setStreamVolume, A.sounds, 1, u32(A.sounds + 0x60))
    end
  end
end

-- The lowest and highest scale the wheel may go to now.
local function range()
  local lo = lowest()
  if lo < 1 then
    return math.min(lo, curS), math.max(settings.maxZoom, curS)
  end
  -- no zooming out: magnification only, on top of whatever the Z key chose
  local base = zoomedOut() and 0.5 or 1
  return base, math.max(base * settings.maxZoom, curS)
end

-- Change the scale to s. The game's zoom level (only when zooming out is allowed: below 100 %
-- the zoomed-out view, else the normal one) and the magnification go in through the game's
-- resetupViewport (which keeps the middle and runs setupViewport). Then the camera is moved so
-- the anchor point stays where it is: one screen pixel is 1 / scale map pixels, so the camera
-- moves by anchor * (1 / old - 1 / new).
local function apply(s)
  local oldFlag = u32(A.vp + VP_ZOOMED_OUT)
  local flag = oldFlag
  if zoomingOut then flag = (s < normalLowest() - 1e-9) and 1 or 0 end
  local base = (flag ~= 0) and 0.5 or 1
  local m = s / base
  if m < 1 and flag == 0 and not zoomingOut then m = 1 end
  local vx, vy = s32(A.vp + VP_X), s32(A.vp + VP_Y)
  local old = curS
  setFactor(m, base * m)
  resetup(A.vp, flag)
  -- The map point at the top-left of the screen is the camera + 150 / + 16 in the normal view
  -- and the camera + 300 / + 32 in the zoomed-out view (its picture is drawn at half size from
  -- the same 150-pixel margin), so switching views moves the camera by the difference.
  local cornerX, cornerY = 0, 0
  if flag ~= oldFlag then
    if oldFlag ~= 0 then cornerX, cornerY = 150, 16 else cornerX, cornerY = -150, -16 end
  end
  local k = 1 / old - 1 / (base * m)
  local ex = anchorX * k + fracX + cornerX
  local ey = anchorY * k + fracY + cornerY
  local ix, iy = math.floor(ex + 0.5), math.floor(ey + 0.5)
  fracX, fracY = ex - ix, ey - iy
  w32(A.vp + VP_X, vx + ix)
  w32(A.vp + VP_Y, vy + iy)
  mapsize(A.vp)
  mag = m
  curS = base * m
  updateLabel(true)
end

local function canZoom()
  return u32(A.vp + VP_MOUSE_IN_MAP) ~= 0 and u32(A.modal) == 0
end

local function takeAnchor()
  local w, h = mapArea()
  if settings.anchor == "cursor" and u32(A.vp + VP_MOUSE_IN_MAP) ~= 0 then
    anchorX = s32(A.mousex) - s32(A.vp + A.rectl)
    anchorY = s32(A.mousey) - s32(A.vp + A.rectt)
  else
    anchorX, anchorY = w / 2, h / 2
  end
  fracX, fracY = 0.0, 0.0
  -- tell the map layers where the zoom is centred
  if A.view.anchorX then
    w32(A.view.anchorX, math.floor(anchorX))
    w32(A.view.anchorY, math.floor(anchorY))
  end
end

-- Every PROF_FRAMES timed frames: while zoomed out, one log line with the average time of each
-- part of a frame, so the slow part can be found; then the sums start again.
local profNow
local function profileReport()
  local frames = u32(D + OFF.PFRAMES)
  if frames < PROF_FRAMES then return end
  local now = u32(D + OFF.NOW)
  local function u64(o) return u32(D + o) + u32(D + o + 4) * 4294967296 end
  local fi = u64(OFF.PFI)
  local parts = {}
  for k = 0, 5 do parts[k + 1] = u64(OFF.PSUM + 8 * k) end
  for o = OFF.PSUM, OFF.PFRAMES, 4 do w32(D + o, 0) end
  local last = profNow
  profNow = now
  -- the counter's speed from the real time between two reports
  if last == nil or now <= last or fi <= 0 or curS >= 0.995 then return end
  local msPerTick = (now - last) / fi
  local function ms(v) return string.format("%.1f", v * msPerTick / frames) end
  log(INFO, string.format("smooth-zoom timing at zoom %d (x100), %.0f frames a second, ms a frame: "
    .. "clear %s, game map %s, map layers %s, shrink %s, screen layers %s, screen texts and menu %s",
    math.floor(curS * 100 + 0.5), frames * 1000 / (now - last),
    ms(parts[1]), ms(parts[2]), ms(parts[3]), ms(parts[4]), ms(parts[5]), ms(parts[6])))
end

local function step()
  pcall(profileReport)
  local now = u32(D + OFF.NOW)
  local acc = s32(D + OFF.WHEEL)
  if acc ~= 0 then w32(D + OFF.WHEEL, 0) end
  local dt = 16
  if animating and lastNow ~= nil then
    dt = now - lastNow
    if dt < 0 or dt > 200 then dt = 16 end
  end
  lastNow = now

  -- The Z key switched the game's zoom: the scale halved or doubled with it, and so does the
  -- target of a glide that is on.
  local flag = u32(A.vp + VP_ZOOMED_OUT)
  local base = (flag ~= 0) and 0.5 or 1
  if lastFlag ~= nil and flag ~= lastFlag then
    local s = base * mag
    target = target * (s / curS)
    curS = s
    updateLabel(true)
    if curS == 1 then hideAt = now + 1500 end
  end
  curS = base * mag
  -- a new view with the same magnification changes the world zoom Map Render publishes
  if flag ~= lastFlag then setFactor(mag, curS) end

  local lo = lowest()
  zoomingOut = lo < 1
  -- a new map area may not allow the scale: it goes up to the new lowest at once
  local w, h = mapArea()
  if w ~= areaW or h ~= areaH then
    areaW, areaH = w, h
    if zoomingOut and curS < lo then
      target = lo
      takeAnchor()
      apply(lo)
    end
  end
  if acc ~= 0 and canZoom() then
    local lo, hi = range()
    -- One step per frame: a mouse that reports several notches per click zooms one step.
    local t = target * (acc > 0 and settings.stepFactor or 1 / settings.stepFactor)
    local home = zoomingOut and 1 or base
    if math.abs(t - home) < 0.004 * home then t = home end
    -- A step that crosses 100 % stops there.
    if (target - 1) * (t - 1) < 0 then t = 1 end
    if t < lo then t = lo end
    if t > hi then t = hi end
    if t ~= target then
      target = t
      takeAnchor()
    end
  end

  if curS ~= target then
    local s = target
    if settings.tau > 0 then
      s = target + (curS - target) * math.exp(-dt / settings.tau)
      if math.abs(s - target) < 0.002 * target then s = target end
    end
    apply(s)
    if math.abs(curS - target) < 1e-9 then curS = target end
    if curS == 1 then hideAt = now + 1500 end
  end
  animating = (curS ~= target)

  local labelOn = 0
  local waiting = false
  if settings.label == "always" then
    labelOn = 1
  elseif settings.label == "while_zoomed" then
    if curS ~= 1 or animating then
      labelOn = 1
    elseif now < hideAt then
      labelOn = 1
      waiting = true
    end
  end
  w32(D + OFF.LABELON, labelOn)
  w32(D + OFF.NEEDSTEP, (animating or waiting) and 1 or 0)
  lastFlag = u32(A.vp + VP_ZOOMED_OUT)
  w32(D + OFF.LASTFLAG, lastFlag)
end

-- If a step fails, drop the magnification and stop stepping, so the game keeps running.
local function safeStep()
  local ok, err = pcall(step)
  if not ok then
    log(ERROR, "smooth-zoom: " .. (tostring(err):gsub("%%", " percent")))
    w32(D + OFF.WHEEL, 0)
    mag, animating = 1.0, false
    setFactor(1, zoomedOut() and 0.5 or 1)
    pcall(resetup, A.vp, u32(A.vp + VP_ZOOMED_OUT))
    w32(D + OFF.NEEDSTEP, 0)
    local flag = u32(A.vp + VP_ZOOMED_OUT)
    curS = (flag ~= 0) and 0.5 or 1
    target = curS
    lastFlag = flag
    w32(D + OFF.LASTFLAG, flag)
    pcall(updateLabel, true)
  end
end

---------------------------------------------------------------------------------------
-- enable
---------------------------------------------------------------------------------------

local function readSettings(config)
  config = config or {}
  local function num(name, lo, hi)
    local v = tonumber(config[name])
    if v == nil then v = DEFAULTS[name] end
    if v < lo then v = lo end
    if v > hi then v = hi end
    return v
  end
  local maxZoom = num("max_zoom", 110, 400)
  local minZoom = num("min_zoom", 20, 100)
  local zoomStep = num("zoom_step", 2, 50)
  local smoothTime = num("smooth_time", 0, 1000)
  settings.quietSound = num("quiet_sound", 5, 100) / 100
  settings.redraw = num("redraw", 1, 3)
  settings.maxZoom = maxZoom / 100
  settings.minZoom = minZoom / 100
  settings.stepFactor = 1 + zoomStep / 100
  -- the glide reaches the target in about smooth_time: exp(-4) is 2 % left
  settings.tau = smoothTime / 4
  local anchor = config.anchor
  if anchor ~= "cursor" and anchor ~= "center" then anchor = DEFAULTS.anchor end
  settings.anchor = anchor
  local label = config.label
  if label ~= "while_zoomed" and label ~= "always" and label ~= "never" then label = DEFAULTS.label end
  settings.label = label
  local picture = config.picture
  if picture ~= "sharp" and picture ~= "soft" and picture ~= "pixels" then
    -- the older on/off setting
    if config.smooth_image == false or config.smooth_image == "false" then picture = "pixels"
    else picture = DEFAULTS.picture end
  end
  settings.picture = picture
  settings.smooth = picture ~= "pixels"
  local whole = config.whole_map
  if whole == nil then whole = DEFAULTS.whole_map end
  settings.wholeMap = (whole == true or whole == "true")
end

local function findBoxReads(fn, box, what)
  local found = {}
  for p = fn, fn + 0x100 do
    local v = u32(p)
    if v >= box and v <= box + 12 and (v - box) % 4 == 0 then
      local b1, b2 = byteAt(p - 1), byteAt(p - 2)
      if b1 == 0xA1 or (b2 == 0x8B and (b1 == 0x15 or b1 == 0x0D or b1 == 0x1D or b1 == 0x35 or b1 == 0x3D or b1 == 0x2D)) then
        found[#found + 1] = { at = p, k = v - box }
      end
    end
  end
  if #found ~= 4 then fail(string.format("%s reads the box %d times, not 4", what, #found)) end
  return found
end

-- Zoom in and out as Custom Hotkeys actions, on the map and in the map editor. One wheel notch
-- adds +-120 to the wheel count the next frame steps.
local ZOOM_ACTIONS = {
  { id = "in", kind = "world", wheel = "up", delta = 120 },
  { id = "out", kind = "world", wheel = "down", delta = -120 },
  { id = "editor-in", kind = "editor", wheel = "up", delta = 120 },
  { id = "editor-out", kind = "editor", wheel = "down", delta = -120 },
}

local function registerZoom()
  local hotkeys = modules["custom-hotkeys"]
  if not hotkeys or type(hotkeys.registerAction) ~= "function" then fail("Custom Hotkeys is not active") end
  local labels = require("action_labels")
  for _, action in ipairs(ZOOM_ACTIONS) do
    local delta = action.delta
    local spec = {
      id = "ext.smooth-zoom." .. action.id, label = labels[action.id], category = labels.category,
      context = { kind = action.kind, view = action.kind == "world" or nil },
      default = { wheel = action.wheel, mods = 0 },
      callback = function()
        -- "pass" leaves a notch outside the map to the game.
        if not zoomLive or not canZoom() then return "pass" end
        w32(D + OFF.WHEEL, s32(D + OFF.WHEEL) + delta)
        return true
      end,
    }
    local ok, result = pcall(hotkeys.registerAction, hotkeys, spec)
    if not ok or result ~= true then
      fail("Custom Hotkeys declined the zoom actions: " .. tostring(result))
    end
  end
end

local function install(config)
  readSettings(config)

  -- find everything first; nothing is patched before all of it was found
  -- hover is renderMap's marker pixel code (Map Render)
  local frame = scan("frame")
  local hover = A.view.marker
  local walltip = scan("walltip")
  local ubpp = scan("ubpp")
  local setup = scan("setup")
  local scroll = scan("scroll")
  local resetupFn = scan("resetup")
  local mapsizeFn = scan("mapsize")
  local sel1, sel2, sel3, hit = scan("sel1"), scan("sel2"), scan("sel3"), scan("hit")
  local text, box = scan("text"), scan("box")
  local modal, minimap, momp = scan("modal"), scan("minimap"), scan("momp")
  local ctw = scan("ctw")
  local rows, orient = scan("rows"), scan("orient")
  local sound = scan("sound")
  local ambient, streamPlay = scan("ambient"), scan("streamPlay")
  local streamVolume, streamOption = scan("streamVolume"), scan("streamOption")
  A.sounds = u32(ambient + 3)
  local fireWav = u32(ambient + 0x6B) + 3 * 72
  local volumeSites = { streamPlay + 0x1B3, streamVolume + 0x66, streamOption + 0x1E }
  local ailVolume = u32(volumeSites[1] + 2)
  for _, site in ipairs(volumeSites) do
    expect(site, { 0xFF, 0x15 }, "the stream volume call")
    if u32(site + 2) ~= ailVolume then fail("the stream volume calls differ") end
  end

  A.vp = u32(frame + 26)
  A.hudflag = u32(frame + 9)
  A.mousex = u32(hover + 17)
  A.mousey = u32(hover + 34)
  A.surfptr = A.view.surface
  A.camx = A.view.camX
  A.resx = A.view.resX
  A.camy = A.view.camY
  A.resy = A.view.resY
  A.colormode = A.view.colorMode
  A.rectl = u32(setup + 11)
  A.rectt = u32(setup + 17)
  A.sc30, A.sc34, A.sc2c = u32(scroll + 2), u32(scroll + 12), u32(scroll + 17)
  A.modal = u32(modal + 29)
  A.mmstate = u32(minimap + 19)
  A.textmgr = u32(text + 53)
  A.texttarget = u32(text + 59)
  A.textfn = callTarget(text + 67)
  A.pencil = u32(box + 19)
  A.pentarget = u32(box + 25)
  A.boxfn = callTarget(box + 33)
  A.timeget = A.view.timeGetTime
  A.orient = u32(orient + 1)
  A.mapsize = u32(mapsizeFn + 7)

  -- the pieces have to agree with each other
  if u32(frame + 60) ~= A.vp then fail("two different views in the frame code") end
  if A.camx ~= A.vp + 0x80 or A.camy ~= A.vp + 0x84 then fail("the camera is not where the view is") end
  if A.hudflag ~= A.view.menuBar then fail("the window struct does not line up") end
  if u32(walltip + 16) ~= A.mousex or u32(walltip + 58) ~= A.mousex
    or u32(walltip + 28) ~= A.mousey or u32(walltip + 40) ~= A.mousey then
    fail("the wall cost bubble does not read the mouse")
  end
  if A.sc2c + 4 ~= A.sc30 or A.sc30 + 4 ~= A.sc34 then fail("the scroll speeds are not where expected") end
  -- updateBuildingPreviewPosition starts 0xE7 before the hook with the stack this hook expects
  expect(ubpp + 10 - 0xE7, { 0x83, 0xEC, 0x28, 0x53, 0x55, 0x8B, 0x6C, 0x24, 0x38, 0x56, 0x8B, 0xF1 },
    "updateBuildingPreviewPosition")
  local clipSite = hover - 5
  local clipFn = callTarget(clipSite)
  expect(clipFn, { 0x8B, 0x44, 0x24, 0x04, 0x8B, 0x54, 0x24, 0x08, 0x89, 0x41, 0x58, 0x89, 0x51, 0x5C, 0xC2, 0x08, 0x00 },
    "setMapSurfaceHeightRange")
  if u32(rows + 18) ~= 0x4E5E8 then fail("the screen-to-tile table moved") end
  local renderMap = callTarget(frame + 36)
  local rdeFn = callTarget(frame + 41)
  local ubppFn = callTarget(frame + 64)
  local mompFn = callTarget(momp + 10)
  local mouseBase = A.mousex - 0x10                     -- MouseState
  local selBox, hitBox = mouseBase + 0x60, mouseBase + 0x80
  local sel1Reads = findBoxReads(sel1, selBox, "drag box selection")
  local sel2Reads = findBoxReads(sel2, selBox, "drag box selection (own units)")
  local sel3Reads = findBoxReads(sel3, selBox, "drag box selection (first unit)")
  local hitReads = findBoxReads(hit, hitBox, "click box")
  expect(sel1, { 0x83, 0xEC, 0x3C, 0x53, 0x33, 0xDB }, "drag box selection")
  expect(sel2, { 0x83, 0xEC, 0x14, 0xA1 }, "drag box selection (own units)")
  expect(sel3, { 0xA1 }, "drag box selection (first unit)")
  expect(hit, { 0x83, 0xEC, 0x14, 0xA1 }, "click box")
  if u32(sel2 + 4) ~= selBox or u32(sel3 + 1) ~= selBox or u32(hit + 4) ~= hitBox then
    fail("a box reader does not start with the box")
  end

  -- memory
  D = core.allocate(DATA_SIZE, true)
  for o = 0, DATA_SIZE - 4, 4 do w32(D + o, 0) end
  -- SSE2 memory operands need 16-byte alignment
  local buf = (core.allocate(LINE * 4 * 4 + 7 * 16 + 15, true) + 15) & ~15
  local COLOFF, COLW, LINE0, LINE1 = buf, buf + LINE * 4, buf + LINE * 8, buf + LINE * 12
  local UK = buf + LINE * 16
  w32(A.view.smooth, settings.smooth and 1 or 0)
  setFactor(1, zoomedOut() and 0.5 or 1)
  -- the game's values until the first setupViewport call
  local vpVals = { 0x88, 0x8C, 0xAC, 0xB0, 0xA4, 0xA8 }
  for i, o in ipairs(vpVals) do w32(D + OFF.BASE + 4 * (i - 1), s32(A.vp + o)) end
  w32(D + OFF.BASE + 24, s32(A.sc2c))
  w32(D + OFF.BASE + 28, s32(A.sc30))
  w32(D + OFF.BASE + 32, s32(A.sc34))

  w32(D + OFF.EVERY, settings.redraw)
  -- the finished map picture, kept for the frames that skip the map (widest area x tallest)
  local saveBuf = core.allocate(4056 * 2040 * 2, true)
  local values = {
    D_EVERY = D + OFF.EVERY, D_COUNT = D + OFF.COUNT, D_SKIP = D + OFF.SKIP, D_SAVED = D + OFF.SAVED,
    D_SRFIX = D + OFF.SRFIX, D_SRESX = D + OFF.SRESX, D_SRESY = D + OFF.SRESY, D_SHUD = D + OFF.SHUD,
    SAVEBUF = saveBuf,
    D_RFIX = D + OFF.RFIX, D_MFIX = D + OFF.MFIX, D_ACTIVE = D + OFF.ACTIVE, D_WHEEL = D + OFF.WHEEL,
    D_NEEDSTEP = D + OFF.NEEDSTEP, D_SMX = D + OFF.SMX, D_SMY = D + OFF.SMY, D_NOW = D + OFF.NOW,
    D_SHARP = D + OFF.SHARP, D_ACC0 = D + OFF.ACC0,
    D_MAPFRAME = D + OFF.MAPFRAME, D_LABELON = D + OFF.LABELON, D_SMOOTH = A.view.smooth,
    D_LABELW = D + OFF.LABELW, D_BASE = D + OFF.BASE,
    D_UW = D + OFF.UW, D_UH = D + OFF.UH, D_UBASE = D + OFF.UBASE,
    D_UCACHED = D + OFF.UCACHED, D_ULA = D + OFF.ULA, D_ULB = D + OFF.ULB, D_UDY = D + OFF.UDY,
    D_UWY = D + OFF.UWY, D_UWYC = D + OFF.UWYC,
    D_LL = D + OFF.LL, D_LT = D + OFF.LT, D_LR = D + OFF.LR, D_LB = D + OFF.LB,
    D_LABELSTR = D + OFF.LABELSTR, D_LASTFLAG = D + OFF.LASTFLAG,
    D_CLIPADD = D + OFF.CLIPADD, D_CLEARDW = D + OFF.CLEARDW, ORIENT = A.orient,
    D_SOUND = D + OFF.SOUND, SOUNDBACK = sound + 41,
    D_FIRE = D + OFF.FIRE, FIREWAV = fireWav, FSBACK = streamPlay + 7, STREAM1 = A.sounds + 0x10,
    AILVOL = ailVolume,
    D_PT0 = D + OFF.PT0, D_PT1 = D + OFF.PT1, D_PT2 = D + OFF.PT2, D_PT3 = D + OFF.PT3,
    D_PT4 = D + OFF.PT4, D_PT5 = D + OFF.PT5, D_PT6 = D + OFF.PT6, D_PSUM = D + OFF.PSUM,
    D_PFI = D + OFF.PFI, D_PFRAMES = D + OFF.PFRAMES, D_PVALID = D + OFF.PVALID,
    PROF_FRAMES = PROF_FRAMES,
    CLIPFN = clipFn, ROWSBACK = rows + 10,
    COLOFF = COLOFF, COLW = COLW, LINE0 = LINE0, LINE1 = LINE1, UK = UK,
    TIMEGET = A.timeget, MOUSEX = A.mousex, MOUSEY = A.mousey,
    RESX = A.resx, RESY = A.resy, HUDFLAG = A.hudflag, SURFPTR = A.surfptr,
    CAMX = A.camx, CAMY = A.camy, COLORMODE = A.colormode, VPZOOM = A.vp + VP_ZOOMED_OUT,
    PITCH = A.view.pitch,
    SC2C = A.sc2c, SC30 = A.sc30, SC34 = A.sc34,
    RECTL = A.rectl, RECTT = A.rectt,
    MODAL = A.modal, MMSTATE = A.mmstate,
    PENTARGET = A.pentarget, PENCIL = A.pencil, BOXFN = A.boxfn,
    TEXTTARGET = A.texttarget, TEXTMGR = A.textmgr, TEXTFN = A.textfn,
    RENDERMAP = renderMap, RDE = rdeFn, UBPPFN = ubppFn, MOMPFN = mompFn,
    MAPSIZE = mapsizeFn, SETUPFN = setup,
    UB_TARGET = (ubpp + 20 + s32(ubpp + 16)) & 0xFFFFFFFF, UB_BACK = ubpp + 20,
  }

  -- lua runs only while the wheel moves or the zoom glides
  local pad = core.allocateCode({ 0x90, 0x90, 0x90, 0x90, 0x90, 0xC3 })
  values.PAD = pad
  values.LAYERS = modules["map-render"]:layerPhase()
  values.SCREEN = modules["map-render"]:screenPhase()

  values.UPSCALE = assemble(templates.upscale, values, "upscale")
  local preStub = assemble(templates.pre, values, "pre")
  local rdeStub = assemble(templates.rde, values, "rde")
  local ucallStub = assemble(templates.ucall, values, "ucall")
  local setupStub = assemble(templates.setup, values, "setup")
  local ubppStub = assemble(templates.ubpp, values, "ubpp")
  local labelStub = assemble(templates.label, values, "label")
  local clipStub = assemble(templates.clip, values, "clip")
  local rowsStub = assemble(templates.rows, values, "rows")
  local soundStub = assemble(templates.sound, values, "sound")
  local fireStartStub = assemble(templates.fireStart, values, "fire start")
  local fireVolumeStub = assemble(templates.fireVolume, values, "fire volume")
  values.CALCBOX = assemble(templates.calcbox, values, "calcbox")

  local function boxStub(fn, relocated, size, src, dst, what)
    local script = templates.boxEntry:gsub("RELOC", relocated)
    local v = { BOXSRC = src, BOXDST = dst, CALCBOX = values.CALCBOX, BOXBACK = fn + size }
    return assemble(script, v, what)
  end
  local sel1Stub = boxStub(sel1, "  sub esp, 0x3C\n  push ebx\n  xor ebx, ebx", 6, selBox, D + OFF.WB, "sel1")
  local sel2Stub = boxStub(sel2, "  sub esp, 0x14\n  mov eax, [" .. string.format("0x%X", D + OFF.WB) .. "]",
    8, selBox, D + OFF.WB, "sel2")
  local sel3Stub = boxStub(sel3, "  mov eax, [" .. string.format("0x%X", D + OFF.WB) .. "]",
    5, selBox, D + OFF.WB, "sel3")
  local hitStub = boxStub(hit, "  sub esp, 0x14\n  mov eax, [" .. string.format("0x%X", D + OFF.HB) .. "]",
    8, hitBox, D + OFF.HB, "hit")

  resetup = core.exposeCode(resetupFn, 2, 1)
  mapsize = core.exposeCode(mapsizeFn, 1, 1)
  textWidth = core.exposeCode(ctw, 3, 1)
  drawMap = core.exposeCode(renderMap, 1, 1)

  core.detourCode(function(registers)
    safeStep()
    return registers
  end, pad, 5)

  registerZoom()

  -- patch
  writeCall(frame + 36, preStub)
  writeCall(frame + 41, rdeStub)
  writeCall(frame + 64, ucallStub)
  writeOperand(hover + 17, D + OFF.SMX)
  writeOperand(hover + 34, D + OFF.SMY)
  writeOperand(walltip + 16, D + OFF.SMX)
  writeOperand(walltip + 58, D + OFF.SMX)
  writeOperand(walltip + 28, D + OFF.SMY)
  writeOperand(walltip + 40, D + OFF.SMY)
  writeJump(ubpp + 10, ubppStub, 10)
  writeJump(setup, setupStub, 8)
  local function redirect(reads, fn, size, dst)
    for _, r in ipairs(reads) do
      if r.at >= fn + size then writeOperand(r.at, dst + r.k) end
    end
  end
  redirect(sel1Reads, sel1, 6, D + OFF.WB)
  redirect(sel2Reads, sel2, 8, D + OFF.WB)
  redirect(sel3Reads, sel3, 5, D + OFF.WB)
  redirect(hitReads, hit, 8, D + OFF.HB)
  writeJump(sel1, sel1Stub, 6)
  writeJump(sel2, sel2Stub, 8)
  writeJump(sel3, sel3Stub, 5)
  writeJump(hit, hitStub, 8)
  writeCall(momp + 10, labelStub)
  writeCall(clipSite, clipStub)
  writeJump(rows + 4, rowsStub, 6)
  w32(D + OFF.SOUND, 256)
  writeJump(sound + 31, soundStub, 10)
  w32(D + OFF.FIRE, 0)
  writeJump(streamPlay, fireStartStub, 7)
  for _, site in ipairs(volumeSites) do
    writeCall(site, fireVolumeStub)
    core.writeCode(site + 5, { 0x90 })
  end
  setStreamVolume = core.exposeCode(streamVolume, 3, 1)

  mag, curS, target = 1.0, 1.0, 1.0
  updateLabel(false)
  w32(D + OFF.LABELON, settings.label == "always" and 1 or 0)
  w32(D + OFF.NEEDSTEP, 0)
  zoomLive = true
  log(INFO, string.format("smooth-zoom: on, %d to %d percent, %d percent per notch",
    math.floor(settings.minZoom * 100 + 0.5), math.floor(settings.maxZoom * 100 + 0.5),
    math.floor((settings.stepFactor - 1) * 100 + 0.5)))
end

function M:enable(config)
  -- the map picture's binding; Map Render reports why it is missing
  local bound, view = pcall(function() return modules["map-render"]:binding() end)
  if not bound then
    log(ERROR, "Smooth Zoom is off: Map Render's map picture binding is unavailable")
    return
  end
  A.view = view
  local ok, err = pcall(install, config)
  if not ok then log(ERROR, "Smooth Zoom is off: " .. tostring(err)) end
end

function M:disable(config)
end

---------------------------------------------------------------------------------------
-- for other modules
---------------------------------------------------------------------------------------

-- The game's view and map drawing: `vp` (ViewportRenderState), `surface` (address of the map
-- surface pointer), `colormode` (address of 0x565 or 0x555), `renderMap(vp)` (the game's own,
-- without this module's frame hooks), `mapsize(vp)` (setViewportBasedOnMapSize: clamps the
-- camera and sets the surface offset +0x80/+0x84) and `mapArea()` (width, height). nil while
-- Smooth Zoom is off.
function M:gameView()
  if not zoomLive then return nil end
  return { vp = A.vp, surface = A.surfptr, colormode = A.colormode,
    renderMap = drawMap, mapsize = mapsize, mapArea = mapArea }
end

-- Runs fn() in the game's own view without magnification, zoomed out (the Z key's view) or
-- not, then puts back the zoom, the view and the camera. Returns fn's result; an error in fn
-- is raised again after that.
function M:withGameView(zoomed, fn)
  if not zoomLive then error("Smooth Zoom is off", 0) end
  local flag = u32(A.vp + VP_ZOOMED_OUT)
  local x, y = s32(A.vp + VP_X), s32(A.vp + VP_Y)
  setFactor(1, zoomed and 0.5 or 1)
  resetup(A.vp, zoomed and 1 or 0)
  local ok, result = pcall(fn)
  setFactor(mag, curS)
  resetup(A.vp, flag)
  w32(A.vp + VP_X, x)
  w32(A.vp + VP_Y, y)
  mapsize(A.vp)
  if not ok then error(result, 0) end
  return result
end

return M
