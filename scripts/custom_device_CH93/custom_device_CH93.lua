--[[ XLua 2.0 ]]

-- Mid-Continent CH93 digital clock (6420093-0 to -6) for X-Plane 12
-- (XLua 2 + Panel Graphics). Behaviour follows the installation manual and operating
-- instructions 9018205 Rev L, section 4; the manual is CH93_Manual.pdf.
--
-- Copyright (c) 2026 Laminar Research. Released under the X-Plane Add-on License 1.0 (see LICENSE).
--
-- Files next to this script:
--   ch93_logic.lua   modes, keys, timers, power (no X-Plane calls)
--   ch93_draw.lua    the 7-segment digits on the screen device
--   ch93_motion.lua  the 3D keys' eased travel
--   ch93_config.ini  installation options (read only)
--   ch93_state.ini   the unit's memory (written by this script)
--   popup/           the pop-out window's face images (one per part number) and lit legends
--
-- xLua callbacks: 14 datarefs, 4 commands, the screen device 2 (draw, brightness),
-- the flight loop 1; the pop-out window 5 more while it is open (draw, brightness,
-- face draw, click, cursor).

require("XPLMDataAccess")
require("XPLMDisplay")
require("XPLMPanelGraphics")
require("XPLMPlanes")
require("XPLMProcessing")
require("XPLMUtilities")

local VERSION = 1
local DEVICE_ID = "CH93"
local DEVICE_NAME = "CH93 Digital Clock"
local PREFIX = "laminar/ch93/"
local SCRIPT_FOLDER = "custom_device_CH93"
local CONFIG_FILE = "ch93_config.ini"
local STATE_FILE = "ch93_state.ini"
local SAVE_FLIGHT_EVERY_S = 60.0    -- running flight timers are written this often
local SAVE_SETTLE_S = 1.0           -- a setting is written once the keys rest this long
local BEGIN, END = 0, 2             -- XPLMCommandPhase

local KEY_NAMES = { "mode", "minus", "plus" }
local KEY_TITLES = { mode = "MODE", minus = "- (minus)", plus = "+ (plus)" }

-- Pop-out window (laminar/ch93/popup_toggle): the unit's face in X-Plane's own window: a
-- straight-on render of the 3D model (popup/ch93_popup_face_<n>.png, one per part number),
-- the live display in its window, the lit legends over it, and MODE / - / + worked with the
-- mouse. Sizes in mm on the face, x right and z up from its centre (as in the 3D model).
local POPUP_FRAME_MM = 62.0                   -- the face image's square (FRAME_MM of the render)
local POPUP_SCREEN_MM = { w = 44.7, h = 11.8, cz = 7.1 }   -- the display window (canvas 10 px per mm)
local POPUP_OPEN_PX = 440                     -- the window's size the first time it opens
-- the face's shade (1 = the render as it is) by day and at full night
local POPUP_DAY_SHADE, POPUP_NIGHT_SHADE = 1.0, 0.18
local POPUP_ADAPT = 0.25                      -- the display's softening exponent in full dark
-- lit legends: popup/ch93_popup_lit_<name>.png, POPUP_LIT_CELL px each (one file each: X-Plane
-- numbered the cells of one sheet from the bottom row, the SDK says from the top); each = { centre x, centre z (mm), px per mm of the 3D model's LIT texture } (ch93_popup_images.py)
local POPUP_LIT_CELL = { 256, 192 }
local POPUP_LIT = {
    { "mode",   -20.976,  -3.924, 20.9 },
    { "minus",   14.324,  -3.824, 20.9 },
    { "plus",    22.924,  -3.824, 20.9 },
    { "logo",     0.000,  24.000, 38.0 },
    { "utc",    -11.500,  17.276, 20.9 },
    { "flight",   0.000,  17.276, 20.9 },
    { "timer",   11.224,  17.276, 20.9 },
    { "oat",     -8.300,  22.176, 20.9 },
    { "volts",    8.000,  22.176, 20.9 },
}
-- what the mouse can press: each key's cap and its legend above it (x0, z0, x1, z1 in mm)
local POPUP_KEYS = {
    mode = { -26.5, -11.5, -15.5, -1.5 },
    minus = { 10.5, -11.5, 18.6, -1.5 },
    plus = { 18.6, -11.5, 26.5, -1.5 },
}
local POPUP_CAPS = { mode = { -21.0, -8.0 }, minus = { 14.3, -8.0 }, plus = { 22.9, -8.0 } }
local POPUP_CAP_R = 1.75                      -- a key held down darkens its cap (and the hole round it)

local function log(message)
    print("[CH93] " .. tostring(message))
end

-- fn behind an error guard, for the callbacks X-Plane calls every frame or on every
-- key: one BUG line per guard instead of an xLua error on every call.
local function guarded(name, fn, fallback)
    local reported = false
    return function(...)
        local ok, result = pcall(fn, ...)
        if ok then return result end
        if not reported then
            reported = true
            log("BUG " .. name .. " failed (" .. tostring(result) .. "); later failures are not logged."
                .. " Report on GitHub with Log.txt.")
        end
        return fallback
    end
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-----------------------------------------------------------------------------
-- Files next to this script
-----------------------------------------------------------------------------

local function unwrap_string(value)
    if type(value) == "table" then
        return value[1] or value.outPath or value.outFileName or value.outSystemPath or ""
    end
    return value or ""
end

local function normalize_path(path)
    return (string.gsub(tostring(path or ""), "\\", "/"))
end

local function dirname(path)
    return string.match(normalize_path(path), "^(.*)/[^/]*$") or ""
end

-- xLua opens files relative to the X-Plane folder
local function xplane_relative(path)
    local normalized = normalize_path(path)
    local sys = XPLMGetSystemPath()
    sys = normalize_path(unwrap_string(type(sys) == "table" and (sys.outSystemPath or sys) or sys))
    if sys ~= "" then
        if string.sub(sys, -1) ~= "/" then sys = sys .. "/" end
        if string.sub(normalized, 1, string.len(sys)) == sys then
            return string.sub(normalized, string.len(sys) + 1)
        end
    end
    return normalized
end

local s_script_dir = nil

local function resource_path(filename)
    if s_script_dir == nil then
        local info = debug and debug.getinfo and debug.getinfo(1, "S")
        local source = info and info.source or ""
        if string.sub(source, 1, 1) == "@" then s_script_dir = dirname(string.sub(source, 2)) end
        if s_script_dir == nil or s_script_dir == "" then
            local model = XPLMGetNthAircraftModel(XPLM_USER_AIRCRAFT or 0)
            local aircraft_dir = dirname(type(model) == "table" and unwrap_string(model.outPath) or "")
            s_script_dir = aircraft_dir .. "/plugins/xlua/scripts/" .. SCRIPT_FOLDER
            for _, runtime in ipairs({ "xlua", "xlua2" }) do
                local candidate = aircraft_dir .. "/plugins/" .. runtime .. "/scripts/" .. SCRIPT_FOLDER
                local f = io.open(xplane_relative(candidate .. "/" .. SCRIPT_FOLDER .. ".lua"), "r")
                if f ~= nil then
                    f:close()
                    s_script_dir = candidate
                    break
                end
            end
        end
    end
    return xplane_relative(s_script_dir .. "/" .. filename)
end

-- a module next to this script, with this script's environment; nil and why on failure
local function load_module(filename)
    local ok, chunk, err = pcall(loadfile, resource_path(filename))
    if not ok or type(chunk) ~= "function" then return nil, tostring(err or chunk) end
    if setfenv and getfenv then setfenv(chunk, getfenv(1)) end
    local ok_run, module = pcall(chunk)
    if not ok_run or type(module) ~= "table" then return nil, tostring(module) end
    return module
end

local UTF8_MARK = "\239\187\191"

local function read_text(path)
    local f = io.open(path, "rb")
    if f == nil then return nil end
    local text = f:read("*a")
    f:close()
    if text ~= nil and string.sub(text, 1, 3) == UTF8_MARK then text = string.sub(text, 4) end
    return text
end

local function write_whole(path, text)
    local f = io.open(path, "wb")
    if f == nil then return false end
    local ok = f:write(text) ~= nil
    return (f:close() and ok) == true
end

-- path.tmp first, renamed over path: a crash mid-write leaves the old file whole
local function write_file(path, text)
    if not (os ~= nil and os.rename ~= nil and os.remove ~= nil) then return write_whole(path, text) end
    local tmp = path .. ".tmp"
    if not write_whole(tmp, text) then
        os.remove(tmp)
        return write_whole(path, text)
    end
    if os.rename(tmp, path) then return true end
    -- Windows renames only onto a free name
    os.remove(path)
    if os.rename(tmp, path) then return true end
    local ok = write_whole(path, text)
    os.remove(tmp)
    return ok
end

-----------------------------------------------------------------------------
-- State
-----------------------------------------------------------------------------

local Logic, Draw, Motion = nil, nil, nil

-- installation options (ch93_config.ini), factory values
local cfg = {
    variant = 2,
    power_bus = 0,
    flight_timer_enable = "engine",
    oat_probe = true,
    hide_screws = false,
    debug_mode = false,
}

local s = {
    unit = nil,
    view = nil,
    dr = {},                -- X-Plane input datarefs
    anim = { mode = 0.0, minus = 0.0, plus = 0.0 },
    press = {},             -- Motion.press() per key
    last_real = nil,
    last_run_time = nil,
    device = nil,
    flight_loop = nil,
    colors = nil,
    save_failed = false,
    was_powered = false,
    eng = {},               -- reused array buffers
    volts_buf = {},
    -- the light the unit sees (see "Light" below): X-Plane's ambient ratio from the
    -- brightness callback (nil until the 3D screen is first drawn) and the brightness
    -- that gives (screen and lamps)
    light = { raw = nil, ratio = 1.0 },
    key_cmd = {},           -- key name -> its command (the pop-out window sends these)
    -- the pop-out window: its device (made on opening, destroyed on closing), the key the
    -- mouse holds in it, its images, its last ambient and where it was
    pop = {
        device = nil, seen = false, grace = 0, key = nil,
        atlas = nil, face = nil, lit = nil, atlas_tried = false,
        ambient = nil, ppm = 10.0, px = 620,
        geom = nil, geom_os = nil, mode = nil, settle = 0, last_w = nil, last_h = nil,
    },
}

local reg = { next_id = 0, entries = {}, datarefs = {}, commands = {} }

-----------------------------------------------------------------------------
-- Configuration file
-----------------------------------------------------------------------------

local function parse_bool(v)
    v = string.lower(v)
    if v == "on" or v == "yes" or v == "1" or v == "true" then return true end
    if v == "off" or v == "no" or v == "0" or v == "false" then return false end
    return nil
end

local CONFIG_KEYS = {
    variant = function(v)
        local n = string.gsub(v, "^6420093", "")
        n = string.gsub(n, "^%-", "")
        n = tonumber(n)
        if n ~= nil and Logic.VARIANTS[n] ~= nil then return n end
        return nil, "0, 1, 2, 3, 4, 5 or 6"
    end,
    power_bus = function(v)
        local n = tonumber(v)
        if n ~= nil and n == math.floor(n) and n >= 0 and n <= 5 then return n end
        return nil, "0 to 5"
    end,
    flight_timer_enable = function(v)
        v = string.lower(v)
        if Logic.FLIGHT_ENABLE[v] then return v end
        return nil, "engine, airborne or power"
    end,
    oat_probe = function(v)
        local b = parse_bool(v)
        if b ~= nil then return b end
        return nil, "on or off"
    end,
    hide_screws = function(v)
        local b = parse_bool(v)
        if b ~= nil then return b end
        return nil, "on or off"
    end,
    debug_mode = function(v)
        local b = parse_bool(v)
        if b ~= nil then return b end
        return nil, "on or off"
    end,
}

local function load_config()
    local text = read_text(resource_path(CONFIG_FILE))
    if text == nil then
        log("INSTALL " .. CONFIG_FILE .. " missing or unreadable; the factory values are in use (variant -2)."
            .. " Local fix: reinstall the package folder.")
        return
    end
    local n = 0
    for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
        n = n + 1
        line = string.gsub(line, "\r$", "")
        local str = string.gsub(line, "^%s+", "")
        if str ~= "" and string.sub(str, 1, 1) ~= "#" and not string.match(str, "^%[.*%]%s*$") then
            local key, value = string.match(str, "^([%w_]+)%s*=%s*(.-)%s*$")
            if key ~= nil then value = string.gsub(value, "%s+#.*$", "") end
            local parse = key and CONFIG_KEYS[key]
            if key == nil then
                log("CONFIG " .. CONFIG_FILE .. " line " .. n .. " is not 'key = value' and is ignored: " .. str)
            elseif parse == nil then
                log("CONFIG " .. CONFIG_FILE .. " line " .. n .. ": unknown key '" .. key .. "' ignored.")
            else
                local v, want = parse(value)
                if v == nil then
                    log("CONFIG " .. CONFIG_FILE .. " line " .. n .. ": " .. key .. " = '" .. value
                        .. "' is not valid (" .. want .. "); " .. tostring(cfg[key]) .. " kept.")
                else
                    cfg[key] = v
                end
            end
        end
    end
end

-----------------------------------------------------------------------------
-- Memory file (the unit's backup battery)
-----------------------------------------------------------------------------

local function load_state()
    local text = read_text(resource_path(STATE_FILE))
    if text == nil then return end      -- first run: the factory state
    local problems = Logic.load_memory(s.unit, text)
    for _, p in ipairs(problems) do
        log("CONFIG " .. STATE_FILE .. " " .. p .. " ignored. Local fix: delete " .. STATE_FILE .. ".")
    end
end

local function save_state()
    local u = s.unit
    if u == nil then return end
    if write_file(resource_path(STATE_FILE), Logic.memory_text(u)) then
        u.mem_dirty = false
        u.flight_unsaved_s = 0.0
        s.save_retry_at = nil
        if s.save_failed then
            s.save_failed = false
            log("NOTE " .. STATE_FILE .. " written again after a failed try.")
        end
    else
        -- try again in a minute, not every frame
        s.save_retry_at = XPLMGetElapsedTime() + SAVE_FLIGHT_EVERY_S
    end
    if s.save_retry_at ~= nil and not s.save_failed then
        s.save_failed = true
        log("CONFIG " .. STATE_FILE .. " could not be written (" .. resource_path(STATE_FILE) .. "); the unit"
            .. " tries again and keeps its memory meanwhile. Local fix: make the folder writable.")
    end
end

-----------------------------------------------------------------------------
-- X-Plane inputs
-----------------------------------------------------------------------------

local function find_dr(key, name)
    local h = XPLMFindDataRef(name)
    s.dr[key] = h
    if h == nil then
        log("INSTALL X-Plane dataref " .. name .. " not found: the unit runs on without it (default value). Please report it on GitHub.")
    end
end

local function find_input_datarefs()
    find_dr("zulu", "sim/time/zulu_time_sec")
    find_dr("loc", "sim/time/local_time_sec")
    find_dr("run_time", "sim/time/total_running_time_sec")
    find_dr("paused", "sim/time/paused")
    find_dr("replay", "sim/time/is_in_replay")
    find_dr("bus_volts", "sim/cockpit2/electrical/bus_volts")
    find_dr("engines", "sim/aircraft/engine/acf_num_engines")
    find_dr("eng_running", "sim/flightmodel/engine/ENGN_running")
    find_dr("on_ground", "sim/flightmodel/failures/onground_any")
    find_dr("oat", "sim/cockpit2/temperature/outside_air_temp_degc")
    find_dr("sun_pitch", "sim/graphics/scenery/sun_pitch_degrees")
end

local function get_f(h, fallback)
    if h == nil then return fallback end
    local ok, v = pcall(XPLMGetDataf, h)
    if ok and type(v) == "number" then return v end
    return fallback
end

local function get_i(h, fallback)
    if h == nil then return fallback end
    local ok, v = pcall(XPLMGetDatai, h)
    if ok and type(v) == "number" then return v end
    return fallback
end

local function bus_volts()
    local h = s.dr.bus_volts
    if h == nil then return 0.0 end
    local buf = s.volts_buf
    buf[1] = nil
    local ok, n = pcall(XPLMGetDatavf, h, buf, cfg.power_bus, 1)
    if ok and n and n > 0 and type(buf[1]) == "number" then return buf[1] end
    return 0.0
end

local function engine_running()
    local h = s.dr.eng_running
    if h == nil then return false end
    local count = clamp(get_i(s.dr.engines, 1), 1, 16)
    local buf = s.eng
    for i = 1, count do buf[i] = nil end
    local ok, n = pcall(XPLMGetDatavi, h, buf, 0, count)
    if not ok or not n then return false end
    for i = 1, math.min(n, count) do
        if buf[i] ~= nil and buf[i] ~= 0 then return true end
    end
    return false
end

-- Sim seconds this frame: stops while paused or in a replay, follows time acceleration;
-- a jump in total_running_time_sec (a new situation) counts as one real frame.
local function sim_step(real_dt, real_gap)
    if s.dr.run_time == nil then
        if get_i(s.dr.paused, 0) ~= 0 or get_i(s.dr.replay, 0) ~= 0 then return 0.0 end
        return clamp(real_dt, 0.0, 1.0)
    end
    local t = get_f(s.dr.run_time, 0.0)
    local d = 0.0
    if s.last_run_time ~= nil and t > s.last_run_time then d = t - s.last_run_time end
    s.last_run_time = t
    if get_i(s.dr.paused, 0) ~= 0 or get_i(s.dr.replay, 0) ~= 0 then return 0.0 end
    -- judge the jump against the real (unclamped) gap, so a slow frame under time acceleration still counts
    if d > math.max(5.0, (real_gap or real_dt) * 20.0) then d = clamp(real_dt, 0.0, 1.0) end
    return d
end

local function read_inputs()
    local volts = bus_volts()
    if cfg.debug_mode then volts = math.max(volts, 28.0) end
    return {
        zulu = get_f(s.dr.zulu, 0.0),
        loc = get_f(s.dr.loc, get_f(s.dr.zulu, 0.0)),
        volts = volts,
        engine_running = engine_running(),
        on_ground = get_i(s.dr.on_ground, 1) ~= 0,
        oat_c = get_f(s.dr.oat, 15.0),
    }
end

-----------------------------------------------------------------------------
-- Registrations (datarefs and commands share one handler each, the entry id as refcon)
-----------------------------------------------------------------------------

local function dr_get(ref)
    local getter = reg.entries[ref]
    if getter == nil then return 0 end
    return getter() or 0
end

local function reg_dataref(name, int, getter)
    reg.next_id = reg.next_id + 1
    local id = reg.next_id
    reg.entries[id] = getter
    local ok, h
    if int then
        ok, h = pcall(XPLMRegisterDataAccessor, PREFIX .. name, XPLMDataTypeID.xplmType_Int, false,
            dr_get, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, id, id)
    else
        ok, h = pcall(XPLMRegisterDataAccessor, PREFIX .. name, XPLMDataTypeID.xplmType_Float, false,
            nil, nil, dr_get, nil, nil, nil, nil, nil, nil, nil, nil, nil, id, id)
    end
    if not ok or h == nil then
        reg.entries[id] = nil
        error("dataref " .. PREFIX .. name .. ": " .. tostring(h), 0)
    end
    reg.datarefs[#reg.datarefs + 1] = h
end

local cmd_handler = guarded("command", function(cmd, phase, ref)
    local f = reg.entries[ref]
    if f == nil then return true end
    f(phase)
    return false
end, true)

local function reg_command(name, description, fn)
    local cmd = XPLMCreateCommand(PREFIX .. name, description)
    if cmd == nil then error("command handler: " .. PREFIX .. name .. " could not be created", 0) end
    reg.next_id = reg.next_id + 1
    local id = reg.next_id
    reg.entries[id] = fn
    local ok, err = pcall(XPLMRegisterCommandHandler, cmd, cmd_handler, true, id)
    if not ok then
        reg.entries[id] = nil
        error("command handler: " .. tostring(err), 0)
    end
    reg.commands[#reg.commands + 1] = { cmd = cmd, id = id }
    return cmd
end

local function release_registrations()
    for _, h in ipairs(reg.datarefs) do pcall(XPLMUnregisterDataAccessor, h) end
    for _, c in ipairs(reg.commands) do pcall(XPLMUnregisterCommandHandler, c.cmd, cmd_handler, true, c.id) end
    reg.entries, reg.datarefs, reg.commands = {}, {}, {}
end

local function flag(b) return b and 1 or 0 end

local function view() return s.view or {} end

local lamp_ratio   -- Light, below

local function register_datarefs()
    -- the interface to CH93.obj; variant and power int, the rest float 0..1
    reg_dataref("variant", true, function() return cfg.variant end)
    reg_dataref("power", true, function() return flag(view().on) end)
    -- the lamps: on / off times the lamp light (Light, below: cube root of the screen's; 1 by day)
    reg_dataref("key_light", false, function() return flag(view().keys) * lamp_ratio() end)
    reg_dataref("logo_lit", false, function() return flag(view().logo) * lamp_ratio() end)
    -- the screen's brightness ratio, 0..1 of its nits
    reg_dataref("screen_brightness", false, function() return s.light.ratio end)
    -- the square backplate and its four screws (ANIM_hide in CH93.obj); set by ch93_config.ini
    reg_dataref("hide_screws", false, function() return flag(cfg.hide_screws) end)
    for _, a in ipairs({ "utc", "flight", "timer", "oat", "volts" }) do
        reg_dataref("ann_" .. a, false, function()
            local v = view()
            return flag(v.ann and v.ann[a]) * lamp_ratio()
        end)
    end
    for _, k in ipairs(KEY_NAMES) do
        reg_dataref("button_anim_" .. k, false, function() return s.anim[k] or 0.0 end)
    end
end

local popup_toggle   -- Pop-out window, below

local function create_commands()
    for _, k in ipairs(KEY_NAMES) do
        s.key_cmd[k] = reg_command("button_" .. k, "CH93 " .. KEY_TITLES[k] .. " button", function(phase)
            if s.unit == nil then return end
            if phase == BEGIN then
                if s.press[k] then s.press[k]:hit() end
                Logic.key(s.unit, k, true)
            elseif phase == END then
                Logic.key(s.unit, k, false)
            end
        end)
    end
    reg_command("popup_toggle", "CH93 show / hide the pop-out window", function(phase)
        if phase == BEGIN then popup_toggle() end
    end)
end

-----------------------------------------------------------------------------
-- Screen device
-----------------------------------------------------------------------------

local fill_poly
do
    local verts = {}    -- reused: XPLMPolygon reads it during the call
    fill_poly = function(pts, color)
        local n = #pts / 2
        for i = 1, n do
            local v = verts[i]
            if v == nil then v = {}; verts[i] = v end
            v.x, v.y = pts[2 * i - 1], pts[2 * i]
        end
        for i = n + 1, #verts do verts[i] = nil end
        XPLMPolygon(color, verts, n)
    end
end

-- unlit shapes carry their own colour (faint off + the glow from lit neighbours, ch93_draw.lua);
-- made through XPLMMakeColor once per distinct 1/255 step and kept
local glow_cache = {}
local function glow_color(r, g, b)
    local qr, qg, qb = math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5)
    local key = (qr * 256 + qg) * 256 + qb
    local c = glow_cache[key]
    if c == nil then
        c = XPLMMakeColor(qr / 255, qg / 255, qb / 255, 1.0)
        glow_cache[key] = c
    end
    return c
end

local function emit_poly(pts, lit, r, g, b)
    if lit then
        fill_poly(pts, s.colors.on)
    elseif r ~= nil then
        fill_poly(pts, glow_color(r, g, b))
    else
        fill_poly(pts, s.colors.off)
    end
end

local CLEAR = nil

-- Antialiased path (ch93_draw.lua D.draw_aa): soft-edged shapes from
-- per-vertex colours, drawn at Draw.SS framebuffer pixels per canvas pixel. Used when this
-- xLua has the calls; otherwise the hard polygons of D.draw at 1:1 as before.
local function aa_supported()
    return Draw ~= nil and type(Draw.draw_aa) == "function"
        and type(XPLMPolygonc) == "function" and type(XPLMQuadstripc) == "function"
        and type(XPLMTransformPush) == "function" and type(XPLMTransformScale) == "function"
        and type(XPLMTransformPop) == "function"
end
local use_aa, fb_scale = false, 1

-- packed colours per 1/255 step of r, g, b, a
local rgba_cache = {}
local function rgba(r, g, b, a)
    local qr, qg, qb, qa = math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5),
        math.floor(b * 255 + 0.5), math.floor(a * 255 + 0.5)
    local key = ((qa * 256 + qr) * 256 + qg) * 256 + qb
    local c = rgba_cache[key]
    if c == nil then
        c = XPLMMakeColor(qr / 255, qg / 255, qb / 255, qa / 255)
        rgba_cache[key] = c
    end
    return c
end

-- D.draw_aa hands back the same tables until the lit pattern changes: their XPLMVertexColor_t
-- arrays are built once and kept (weak keys, so old patterns go with the garbage)
local vc_cache = setmetatable({}, { __mode = "k" })
local function emit_aa(kind, v)
    local verts = vc_cache[v]
    if verts == nil then
        verts = {}
        for i = 1, #v / 6 do
            local o = 6 * (i - 1)
            verts[i] = { x = v[o + 1], y = v[o + 2], color = rgba(v[o + 3], v[o + 4], v[o + 5], v[o + 6]) }
        end
        vc_cache[v] = verts
    end
    if kind == "strip" then XPLMQuadstripc(verts, #verts) else XPLMPolygonc(verts, #verts) end
end

local function draw_cb()
    if s.colors == nil then return end
    local v = s.view
    if use_aa then
        XPLMTransformPush()
        XPLMTransformScale(fb_scale, fb_scale)
        fill_poly(CLEAR, s.colors.black)   -- X-Plane does not clear the device's framebuffer
        -- pcall so the transform is always popped: an error here would otherwise grow the stack every frame
        local ok, err = true, nil
        if v ~= nil and v.on then ok, err = pcall(Draw.draw_aa, v, emit_aa) end
        XPLMTransformPop()
        if not ok then error(err, 0) end
        return
    end
    -- X-Plane does not clear the device's framebuffer between calls
    fill_poly(CLEAR, s.colors.black)
    if v == nil or not v.on then return end
    Draw.draw(v, emit_poly)
end

-----------------------------------------------------------------------------
-- Light: the display dims with the light round it, as the other screens in the panel
-----------------------------------------------------------------------------
-- X-Plane hands the 3D screen its ambient ratio in the brightness callback: 1 in
-- daylight, about 0.01-0.024 at night; the level the SDK says a photocell device can
-- return. The CH93 has a photocell and no dimmer, so it is always "Auto" in the
-- usual automatic-brightness model:
-- ratio = max(ambient, AMBIENT_MIN) of the screen's fixed maximum, 2500 nits
-- (CH93_screen.obj). No weather factor of our own: X-Plane's ambient and its
-- HDR exposure decide how the screen looks.
-- The lit legends, logo and annunciators (CH93.obj LIT) take the cube root of that ratio
-- (with the screen's own ratio, at night the lit annunciator was barely told from the
-- unlit ones): 1 by day, about 0.22-0.29 at night.
local AMBIENT_MIN = 0.002

local function light_ratio()
    local l = s.light
    if l.raw == nil then return 1.0 end   -- not drawn yet: as before
    return clamp(math.max(l.raw, AMBIENT_MIN), 0.0, 1.0)
end

-- the lamps: cube root of the screen's ratio
lamp_ratio = function()
    return s.light.ratio ^ (1.0 / 3.0)
end

-- flight loop: keeps the ratio current for the lamp datarefs
local function update_light()
    s.light.ratio = light_ratio()
end

-- The pop-out window's light: from the sun's height alone, so that it is the same in every
-- view. X-Plane's light values follow the camera's exposure: the 3D screen's ambient (0.84
-- in the cockpit, 1.0 in the Shift+W view, easing back over ~2 s) and, at dusk, also
-- sim/graphics/misc/photo_auto_atten (cockpit 0.07 vs Shift+W 0.47 at the same moment).
-- The table is X-Plane's panel photocell seen from the cockpit, clear sky, measured in
-- X-Plane 12: sun pitch in degrees -> light, interpolated on a log scale. Overcast does not
-- dim the window. Without a usable sun pitch (missing, NaN): daylight.
local POPUP_SUN = {
    { -13.0, 0.024 }, { -10.7, 0.027 }, { -7.9, 0.041 }, { -5.1, 0.058 }, { -2.3, 0.068 },
    { 0.4, 0.20 }, { 3.1, 0.68 }, { 6.0, 1.0 },
}
local function popup_light_at(pitch)
    if type(pitch) ~= "number" or pitch ~= pitch then return 1.0 end
    if pitch <= POPUP_SUN[1][1] then return POPUP_SUN[1][2] end
    for i = 2, #POPUP_SUN do
        local a, b = POPUP_SUN[i - 1], POPUP_SUN[i]
        if pitch <= b[1] then
            local f = (pitch - a[1]) / (b[1] - a[1])
            return math.exp(math.log(a[2]) + f * (math.log(b[2]) - math.log(a[2])))
        end
    end
    return 1.0
end
local function popup_ambient()
    return popup_light_at(get_f(s.dr.sun_pitch, 90.0))
end

-- the window's lamps (lit legends), as the 3D ones: cube root of its screen's light
local function popup_lamp()
    return math.max(popup_ambient(), AMBIENT_MIN) ^ (1.0 / 3.0)
end

local function brightness_cb(rheo, ambient, bus, refcon)
    -- the pop-out window: no X-Plane exposure there, so its light (popup_ambient) ^ e,
    -- e = 1 - 0.75 x (1 - sqrt(light)): as is by day, softened in the dark, so that the
    -- window stays readable on a monitor. Its ambient never feeds the unit's photocell.
    if refcon == "popup" then
        if tonumber(ambient) then s.pop.ambient = clamp(tonumber(ambient), 0.0, 1.0) end
        local base = math.max(popup_ambient(), AMBIENT_MIN)
        return base ^ (1 - (1 - POPUP_ADAPT) * (1 - math.sqrt(base)))
    end
    if tonumber(ambient) then s.light.raw = clamp(tonumber(ambient), 0.0, 1.0) end
    s.light.ratio = light_ratio()
    return s.light.ratio
end

local popup_cb = {}   -- the pop-out window's face draw, click and cursor (below)

-- popup: the pop-out window's device (its own: one device has one window), the face round
-- the screen at the screen's px per mm
local function device_params(popup)
    use_aa = aa_supported()
    fb_scale = use_aa and (Draw.SS or 1) or 1
    local fw, fh = math.floor(Draw.W * fb_scale + 0.5), math.floor(Draw.H * fb_scale + 0.5)
    local p = {
        screenWidth = fw, screenHeight = fh,
        bezelWidth = fw, bezelHeight = fh,
        screenOffsetX = 0, screenOffsetY = 0,
        drawOnDemand = false,
        drawCallback = guarded("screen draw", draw_cb),
        brightnessCallback = guarded("screen brightness", brightness_cb, 1.0),
        deviceID = DEVICE_ID,
        deviceName = DEVICE_NAME,
        refcon = "cockpit",
        contentType = XPLMWindowContentType.xplm_WindowContentTypePanelGraphics,
        windowWithChrome = 0,
    }
    if popup then
        local pop, sc = s.pop, POPUP_SCREEN_MM
        pop.ppm = fw / sc.w
        pop.px = math.floor(POPUP_FRAME_MM * pop.ppm + 0.5)
        p.bezelWidth, p.bezelHeight = pop.px, pop.px
        -- offsets from the face's bottom-left corner (panel coordinates, y up)
        p.screenOffsetX = math.floor((POPUP_FRAME_MM - sc.w) / 2 * pop.ppm + 0.5)
        p.screenOffsetY = math.floor((POPUP_FRAME_MM / 2 + sc.cz - sc.h / 2) * pop.ppm + 0.5)
        -- its own brightness callback, so the window never depends on X-Plane passing the refcon
        p.brightnessCallback = guarded("pop-out brightness",
            function(rheo, ambient, bus) return brightness_cb(rheo, ambient, bus, "popup") end, 1.0)
        p.bezelDrawCallback = guarded("pop-out face draw", popup_cb.draw)
        p.bezelClickCallback = guarded("pop-out click", popup_cb.click, false)
        p.bezelCursorCallback = guarded("pop-out cursor", popup_cb.cursor, 0)
        p.deviceID = DEVICE_ID .. "_popup"
        p.deviceName = DEVICE_NAME .. " Pop-out"
        p.refcon = "popup"
        p.windowWithChrome = 1   -- X-Plane's own frame: title, close and pop-out-to-OS buttons
    end
    return p
end

-----------------------------------------------------------------------------
-- Pop-out window
-----------------------------------------------------------------------------

-- the images: made the first time the window opens (one atlas, kept until Disable). Without
-- them the window shows a plain dark face, the display and the keys still work.
local function popup_images()
    local pop = s.pop
    if pop.atlas_tried then return pop.atlas ~= nil end
    pop.atlas_tried = true
    if type(XPLMCreateTextureAtlas) ~= "function" then
        log("INSTALL this xLua has no texture atlas calls: the pop-out window shows a plain face."
            .. " Local fix: update xLua.")
        return false
    end
    local atlas = XPLMCreateTextureAtlas()
    if atlas == nil then return false end
    local face_file = resource_path("popup/ch93_popup_face_" .. cfg.variant .. ".png")
    local ok, face = pcall(XPLMTextureAtlasAddImageFile, atlas, face_file)
    local bad = (not ok or face == nil or face < 0) and face_file or nil
    local lit = {}
    for i, e in ipairs(POPUP_LIT) do
        local f = resource_path("popup/ch93_popup_lit_" .. e[1] .. ".png")
        local ok_l, idx = pcall(XPLMTextureAtlasAddImageFile, atlas, f)
        if not ok_l or idx == nil or idx < 0 then bad = bad or f else lit[i] = idx end
    end
    if bad ~= nil then
        pcall(XPLMDestroyTextureAtlas, atlas)
        log("INSTALL pop-out window images missing or unreadable (" .. bad
            .. "): the window shows a plain face. Local fix: reinstall the package folder.")
        return false
    end
    local ok3, err = pcall(XPLMTextureAtlasBake, atlas)
    if not ok3 then
        pcall(XPLMDestroyTextureAtlas, atlas)
        log("BUG pop-out window images could not be baked (" .. tostring(err) .. "). Report on GitHub with Log.txt.")
        return false
    end
    pop.atlas, pop.face, pop.lit = atlas, face, lit
    return true
end

local function popup_free_images()
    local pop = s.pop
    if pop.atlas ~= nil then pcall(XPLMDestroyTextureAtlas, pop.atlas) end
    pop.atlas, pop.face, pop.lit, pop.atlas_tried = nil, nil, nil, false
end

-- face mm -> window px (panel coordinates, y up)
local function popup_px(x_mm, z_mm)
    local pop = s.pop
    return (x_mm + POPUP_FRAME_MM / 2) * pop.ppm, (z_mm + POPUP_FRAME_MM / 2) * pop.ppm
end

-- how lit a legend is: on / off x the window's lamp light (as the 3D model's ATTR_light_level)
local function popup_lit(name)
    local v = view()
    if not v.on then return 0.0 end
    local on
    if name == "mode" or name == "minus" or name == "plus" then on = v.keys
    elseif name == "logo" then on = v.logo
    elseif (name == "oat" or name == "volts") and Logic.VARIANTS[cfg.variant].type ~= 2 then on = false
    else on = v.ann and v.ann[name] end
    return on and popup_lamp() or 0.0
end

local CAP_SIDES = 24
local cap_pts = {}
popup_cb.draw = function(r, g, b, refcon)
    local pop = s.pop
    local W = pop.px
    fill_poly({ 0, 0, 0, W, W, W, W, 0 }, rgba(0, 0, 0, 1))
    if pop.atlas ~= nil then
        local shade = POPUP_NIGHT_SHADE + (POPUP_DAY_SHADE - POPUP_NIGHT_SHADE) * popup_ambient()
        XPLMTextureAtlasDrawIn(pop.atlas, pop.face, rgba(shade, shade, shade, 1), 0, W, W, 0)
        for i, e in ipairs(POPUP_LIT) do
            local a = popup_lit(e[1])
            if a > 0.003 then
                local hw, hh = POPUP_LIT_CELL[1] / e[4] / 2, POPUP_LIT_CELL[2] / e[4] / 2
                local x0, z1 = popup_px(e[2] - hw, e[3] + hh)
                local x1, z0 = popup_px(e[2] + hw, e[3] - hh)
                XPLMTextureAtlasDrawIn(pop.atlas, pop.lit[i], rgba(1, 1, 1, a), x0, z1, x1, z0)
            end
        end
    else
        -- no images: a dark face with the key caps
        fill_poly({ 0, 0, 0, W, W, W, W, 0 }, rgba(0.07, 0.07, 0.075, 1))
    end
    -- a key held down (from anywhere) sinks: its cap darkens with the key's travel
    for _, k in ipairs(KEY_NAMES) do
        local t = (pop.atlas == nil) and 1.0 or (s.anim[k] or 0.0)
        if t > 0.01 then
            local c = POPUP_CAPS[k]
            for i = 1, CAP_SIDES do
                local a = 2 * math.pi * (i - 1) / CAP_SIDES
                cap_pts[2 * i - 1], cap_pts[2 * i] = popup_px(c[1] + POPUP_CAP_R * math.cos(a), c[2] + POPUP_CAP_R * math.sin(a))
            end
            local col = (pop.atlas == nil) and rgba(0.18 - 0.1 * (s.anim[k] or 0), 0.18 - 0.1 * (s.anim[k] or 0), 0.19, 1)
                or rgba(0, 0, 0, 0.5 * t)
            fill_poly(cap_pts, col)
        end
    end
end

-- the key under a point of the window (px, y up), or nil
local function popup_key_at(x, y)
    x, y = tonumber(x), tonumber(y)
    if x == nil or y == nil then return nil end
    local pop = s.pop
    local xm, zm = x / pop.ppm - POPUP_FRAME_MM / 2, y / pop.ppm - POPUP_FRAME_MM / 2
    for _, k in ipairs(KEY_NAMES) do
        local b = POPUP_KEYS[k]
        if xm >= b[1] and xm <= b[3] and zm >= b[2] and zm <= b[4] then return k end
    end
    return nil
end

local MOUSE_DOWN = (XPLMMouseStatus and XPLMMouseStatus.xplm_MouseDown) or 1
local MOUSE_UP = (XPLMMouseStatus and XPLMMouseStatus.xplm_MouseUp) or 3
-- the mouse ends only the key it pressed itself (pop.key): a key held from a binding or
-- the 3D unit at the same time is left to its own release
popup_cb.click = function(x, y, status, refcon)
    local pop = s.pop
    if status == MOUSE_DOWN then
        local k = popup_key_at(x, y)
        if pop.key ~= nil then   -- a mouse-up that never came (also when this click misses the keys)
            local own = pop.key
            pop.key = nil
            XPLMCommandEnd(s.key_cmd[own])
        end
        if k == nil then return false end
        if s.unit ~= nil and s.unit.keys[k].down then return true end   -- already held: one key, one press
        XPLMCommandBegin(s.key_cmd[k])
        pop.key = k
        return true
    end
    if pop.key == nil then return false end
    if status == MOUSE_UP then
        local own = pop.key
        pop.key = nil
        XPLMCommandEnd(s.key_cmd[own])
    end
    return true   -- drags and the up of a key the mouse pressed, even off the key
end

popup_cb.cursor = function(x, y, refcon)
    if popup_key_at(x, y) == nil then return 0 end   -- xplm_CursorDefault
    return (XPLMCursorStatus and XPLMCursorStatus.xplm_CursorButton) or 19
end

local function popup_shown()
    local pop = s.pop
    return pop.device ~= nil and (pop.seen or pop.grace > 0)
end

-- where the window is: left, top, right, bottom and whether it is an OS window; nil if unknown
local function popup_geometry()
    local dev = s.pop.device
    local popped = false
    if type(XPLMIsAvionicsPoppedOut) == "function" then
        local ok, v = pcall(XPLMIsAvionicsPoppedOut, dev)
        popped = ok and (v == true or v == 1)
    end
    local getter = popped and XPLMGetAvionicsGeometryOS or XPLMGetAvionicsGeometry
    if type(getter) ~= "function" then return nil end
    local ok, g = pcall(getter, dev)
    if not ok or type(g) ~= "table" then return nil end
    local l, t = tonumber(tostring(g.outLeft)), tonumber(tostring(g.outTop))
    local r, b = tonumber(tostring(g.outRight)), tonumber(tostring(g.outBottom))
    if not (l and t and r and b) or math.abs(r - l) < 20 or math.abs(t - b) < 20 then return nil end
    return { l, t, r, b }, popped
end

local function popup_set_geometry(g, popped)
    local setter = popped and XPLMSetAvionicsGeometryOS or XPLMSetAvionicsGeometry
    if type(setter) ~= "function" then return end
    if pcall(setter, s.pop.device, math.floor(g[1] + 0.5), math.floor(g[2] + 0.5), math.floor(g[3] + 0.5), math.floor(g[4] + 0.5)) then
        s.pop.settle = 2
    end
end

-- where a new window goes: POPUP_OPEN_PX square in the middle of the screen (X-Plane puts a
-- new window of the face's px, about 1860, mostly above the top of the screen). g = X-Plane's
-- own placing, for its orientation and as the fallback centre.
local function popup_first_place(g)
    local cx, cy = (g[1] + g[3]) / 2, (g[2] + g[4]) / 2
    local ok, b = false, nil
    if type(XPLMGetScreenBoundsGlobal) == "function" then ok, b = pcall(XPLMGetScreenBoundsGlobal) end
    if ok and type(b) == "table" then
        local l, t = tonumber(tostring(b.outLeft)), tonumber(tostring(b.outTop))
        local r, bo = tonumber(tostring(b.outRight)), tonumber(tostring(b.outBottom))
        if l and t and r and bo and r > l then cx, cy = (l + r) / 2, (t + bo) / 2 end
    end
    local sx, sy = (g[3] >= g[1]) and 1 or -1, (g[4] >= g[2]) and 1 or -1
    local half = POPUP_OPEN_PX / 2
    return { cx - sx * half, cy - sy * half, cx + sx * half, cy + sy * half }
end

-- keeps the window square (the face would stretch): the side the pilot dragged sets the other.
-- Once X-Plane has placed a new window: where it was last time, or popup_first_place.
local function popup_keep_square()
    local pop = s.pop
    local g, popped = popup_geometry()
    if g == nil then return end
    local mode = popped and "os" or "x"
    if pop.mode ~= mode then
        pop.mode, pop.settle, pop.last_w, pop.last_h = mode, 2, nil, nil
        return
    end
    if pop.settle > 0 then pop.settle = pop.settle - 1; return end
    if pop.place and not popped then
        pop.place = false
        local n = pop.geom or popup_first_place(g)
        pop.geom, pop.last_w, pop.last_h = n, nil, nil
        popup_set_geometry(n, false)
        return
    end
    local w, h = math.abs(g[3] - g[1]), math.abs(g[2] - g[4])
    local sx, sy = (g[3] >= g[1]) and 1 or -1, (g[4] >= g[2]) and 1 or -1
    if math.abs(w - h) > 2 then
        local side
        if pop.last_w ~= nil and math.abs(h - pop.last_h) > math.abs(w - pop.last_w) then side = h else side = w end
        local n = { g[1], g[2], g[1] + sx * side, g[2] + sy * side }
        popup_set_geometry(n, popped)
        g, w, h = n, side, side
    end
    pop.last_w, pop.last_h = w, h
    if popped then pop.geom_os = g else pop.geom = g end
end

local function popup_destroy()
    local pop = s.pop
    if pop.device == nil then return end
    if pop.key ~= nil then   -- a key held in the window gets no mouse-up once it is gone
        local own = pop.key
        pop.key = nil
        pcall(XPLMCommandEnd, s.key_cmd[own])
    end
    local dev = pop.device
    pop.device, pop.seen, pop.grace, pop.mode = nil, false, 0, nil
    pcall(XPLMSetAvionicsPopupVisible, dev, false)
    pcall(XPLMDestroyAvionics, dev)
end

-- opens or closes the window; a closed window's device is destroyed (its callbacks with it)
-- and made again on the next opening, at the same place
popup_toggle = function()
    local pop = s.pop
    if s.device == nil or s.unit == nil then return end   -- not enabled: no window either
    if popup_shown() then
        popup_destroy()
        return
    end
    if pop.device == nil then
        popup_images()
        local ok, dev = pcall(XPLMCreateAvionicsEx, device_params(true))
        if not ok or dev == nil then
            if not pop.refused_noted then
                pop.refused_noted = true
                log("INSTALL pop-out window could not be created (" .. tostring(dev) .. "): the aircraft's xLua"
                    .. " callback budget is probably used up by other scripts. The 3D unit still works.")
            end
            return
        end
        pop.device = dev
    end
    pop.seen, pop.grace, pop.mode, pop.settle = false, 30, nil, 0
    pop.place = true   -- placed once X-Plane has settled it (popup_keep_square)
    XPLMSetAvionicsPopupVisible(pop.device, true)
end

-- flight loop: closed with the window's own button -> destroyed; never shown in 30 frames -> destroyed
local function update_popup()
    local pop = s.pop
    if pop.device == nil then return end
    local ok, visible = pcall(XPLMIsAvionicsPopupVisible, pop.device)
    if ok and visible then
        pop.seen = true
        popup_keep_square()
        return
    end
    pop.grace = pop.grace - 1
    if pop.seen or pop.grace <= 0 then popup_destroy() end
end

-----------------------------------------------------------------------------
-- Flight loop
-----------------------------------------------------------------------------

local function update()
    local u = s.unit
    local now = XPLMGetElapsedTime()
    local real_gap = math.max(now - (s.last_real or now), 0.0)
    local real_dt = clamp(real_gap, 0.0, 1.0)
    s.last_real = now
    local sim_dt = sim_step(real_dt, real_gap)
    Logic.step(u, real_dt, sim_dt, read_inputs())
    s.view = Logic.view(u)
    update_light()
    update_popup()

    for _, k in ipairs(KEY_NAMES) do
        local p = s.press[k]
        local down = u.keys[k].down
        if p ~= nil then s.anim[k] = p:update(real_dt, down)
        else s.anim[k] = down and 1.0 or 0.0 end
    end

    -- memory: settings once the keys rest, running flight timers every minute,
    -- everything at a power loss
    local lost = s.was_powered and not u.powered
    s.was_powered = u.powered
    if lost or (u.mem_dirty and u.t - u.mem_dirty_t >= SAVE_SETTLE_S)
        or u.flight_unsaved_s >= SAVE_FLIGHT_EVERY_S then
        if s.save_retry_at == nil or lost or now >= s.save_retry_at then save_state() end
    end
end

local function flight_loop_cb()
    update()
    return -1.0
end

-----------------------------------------------------------------------------
-- Start / stop
-----------------------------------------------------------------------------

local function teardown_enable()
    popup_destroy()
    popup_free_images()
    if s.flight_loop ~= nil then
        pcall(XPLMDestroyFlightLoop, s.flight_loop)
        s.flight_loop = nil
    end
    if s.device ~= nil then
        pcall(XPLMDestroyAvionics, s.device)
        s.device = nil
    end
    if s.unit ~= nil and (s.unit.mem_dirty or s.unit.flight_unsaved_s > 0) then save_state() end
end

local function teardown_all()
    teardown_enable()
    release_registrations()
end

local function start()
    local err
    Logic, err = load_module("ch93_logic.lua")
    if Logic == nil then error("module ch93_logic.lua: " .. tostring(err), 0) end
    Draw, err = load_module("ch93_draw.lua")
    if Draw == nil then error("module ch93_draw.lua: " .. tostring(err), 0) end
    Motion, err = load_module("ch93_motion.lua")
    if Motion == nil or type(Motion.press) ~= "function" then
        Motion = nil
        log("INSTALL ch93_motion.lua missing or damaged (" .. tostring(err) .. "); the 3D keys move without easing."
            .. " Local fix: reinstall the package folder.")
    end

    load_config()
    find_input_datarefs()
    s.unit = Logic.new({ variant = cfg.variant, flight_enable = cfg.flight_timer_enable, oat_probe = cfg.oat_probe })
    load_state()
    s.view = Logic.view(s.unit)
    for _, k in ipairs(KEY_NAMES) do s.press[k] = Motion and Motion.press() or nil end

    glow_cache = {}
    s.colors = {
        on = XPLMMakeColor(Draw.ON[1], Draw.ON[2], Draw.ON[3], 1.0),
        off = XPLMMakeColor(Draw.OFF[1], Draw.OFF[2], Draw.OFF[3], 1.0),
        black = XPLMMakeColor(0.0, 0.0, 0.0, 1.0),
    }
    CLEAR = { 0, 0, 0, Draw.H, Draw.W, Draw.H, Draw.W, 0 }

    register_datarefs()
    create_commands()
end

local function enable()
    s.last_real = nil
    s.last_run_time = nil
    local ok, dev = pcall(XPLMCreateAvionicsEx, device_params())
    if not ok or dev == nil then error("XPLMCreateAvionicsEx " .. DEVICE_ID .. ": " .. tostring(dev), 0) end
    s.device = dev
    pcall(XPLMSetAvionicsPopupVisible, dev, false)
    local loop = XPLMCreateFlightLoop({
        phase = XPLMFlightLoopPhaseType.xplm_FlightLoop_Phase_AfterFlightModel,
        callbackFunc = guarded("flight loop", flight_loop_cb, -1.0),
        refcon = nil,
    })
    if loop == nil then error("XPLMCreateFlightLoop refused", 0) end
    s.flight_loop = loop
    XPLMScheduleFlightLoop(loop, -1.0, true)
end

local function report_failure(stage, err)
    local text = tostring(err)
    if string.find(text, "^module ") then
        log("INSTALL " .. stage .. " failed: " .. text .. ". Local fix: reinstall the package folder.")
    elseif string.find(text, "^dataref ") or string.find(text, "XPLMCreateAvionicsEx", 1, true)
        or string.find(text, "^command handler: ") or string.find(text, "persisted more than", 1, true)
        or string.find(text, "XPLMCreateFlightLoop", 1, true) then
        log("INSTALL " .. stage .. " failed: X-Plane refused a registration (" .. text .. "): a second CH93 in this"
            .. " aircraft (one per aircraft), or the aircraft's xLua callback budget used up by other scripts."
            .. " Local fix: remove the second custom_device_CH93 folder, or free callbacks.")
    else
        log("BUG " .. stage .. " failed (" .. text .. "). Report on GitHub with Log.txt.")
    end
end

local function variant_text()
    local spec = Logic.VARIANTS[cfg.variant]
    return string.format("variant -%d (Type %d, %g V minimum)", cfg.variant, spec.type, spec.vmin)
end

function XPluginStart()
    local ok, err = pcall(start)
    if not ok then
        report_failure("start", err)
        teardown_all()
        return false
    end
    return true
end

function XPluginStop()
    teardown_all()
end

function XPluginEnable()
    local ok, err = pcall(enable)
    if not ok then
        report_failure("enable", err)
        teardown_enable()
        return false
    end
    log(string.format("OK version %d in %s: %s, bus %d, flight timer enable %s%s; %d xLua callbacks%s",
        VERSION, tostring(s_script_dir), variant_text(), cfg.power_bus, cfg.flight_timer_enable,
        (Logic.VARIANTS[cfg.variant].type == 2) and (", OAT probe " .. (cfg.oat_probe and "on" or "off")) or "",
        #reg.datarefs + #reg.commands + 3,
        cfg.debug_mode and "; DEBUG MODE ON (aircraft power ignored)" or ""))
    return true
end

function XPluginDisable()
    teardown_enable()
end

local MSG_PLANE_LOADED = XPLM_MSG_PLANE_LOADED or 102
local MSG_AIRPORT_LOADED = XPLM_MSG_AIRPORT_LOADED or 103

function XPluginReceiveMessage(from, message, param)
    if from ~= XPLM_PLUGIN_XPLANE then return end
    -- a new flight: the sim clock jumps; that is no flight time
    if message == MSG_AIRPORT_LOADED or (message == MSG_PLANE_LOADED and (param == 0 or param == nil)) then
        s.last_run_time = nil
    end
end

-- the headless tests read the unit through this
CH93_TEST = {
    unit = function() return s.unit end,
    view = function() return s.view end,
    cfg = function() return cfg end,
    logic = function() return Logic end,
    draw = function() return Draw end,
    update = update,
    save = save_state,
    pop = function() return s.pop end,
}
