-- ch93_logic.lua: what the CH93 does (modes, keys, set flows, timers, power), with no
-- X-Plane calls. custom_device_CH93.lua feeds it the sim's time, bus voltage and
-- flight-timer inputs every frame and draws what view() returns; the headless tests
-- drive it the same way.
--
-- Source: installation manual and operating instructions 9018205 Rev L, section 4
-- ("IM 4.x" below), and a video of a real -2.
--
-- Copyright (c) 2026 Laminar Research. Released under the X-Plane Add-on License 1.0 (see LICENSE).

local L = {}

L.HOLD_S = 2.0              -- "press and hold MODE for 2 sec" (IM Fig 4.6 - 4.12)
L.REPEAT_DELAY_S = 0.6      -- a held - / + in a number field repeats after this [assumed]
L.REPEAT_S = 0.2            -- ... every this long [assumed]
L.FLASH_S = 1.0             -- a field being set flashes once a second [assumed]
L.DP_BLINK_PERIOD_S = 2.0   -- FLIGHT: the decimal point blinks off ...
L.DP_BLINK_OFF_S = 0.1      -- ... for about 1/10 s every 2 s while the timer runs (IM 4.5.3)
L.UNDERVOLT_HYST_V = 0.2    -- back on only above the lower limit plus this [assumed]
L.TEMP_SETUP_TIMEOUT_S = 30 -- temperature setup leaves on its own after 30 s (IM Fig 4.19)
L.DAY_S = 86400
L.TIMER_WRAP_S = 100 * 3600 -- 99:59:59, then 0 (IM 4.5.4.1)
L.FLIGHT_MAX_S = 999999 * 360 -- 99999.9 h (IM 4.5.3)

-- P/N 6420093-n: Type (1 = Local / UTC / FLIGHT / TIMER only) and the input voltage's
-- lower limit, below which the unit shuts down (IM Table 1.2, 4.2)
L.VARIANTS = {
    [0] = { type = 2, vmin = 10.0 },
    [1] = { type = 1, vmin = 10.0 },   -- old Type 1, 2.1 A ports (drawing 6420093 config table / note 2)
    [2] = { type = 1, vmin = 10.0 },
    [3] = { type = 2, vmin = 10.0 },
    [4] = { type = 2, vmin = 10.0 },
    [5] = { type = 2, vmin = 22.0 },
    [6] = { type = 2, vmin = 12.0 },
}

L.FLIGHT_ENABLE = { engine = true, airborne = true, power = true }

-- the set flows: MODE moves to the next step, nil = back to the display
local NEXT_STEP = {
    l_hr = "l_h", l_h = "l_m", l_m = "l_s", l_s = "l_sec", l_sec = nil,
    u_h = "u_m", u_m = "u_s", u_s = "u_sec", u_sec = nil,
    t_h = "t_m", t_m = "t_s", t_s = nil,
    o_unit = nil,
}
-- steps where a held - / + repeats
local REPEATS = { l_h = true, l_m = true, u_h = true, u_m = true, t_h = true, t_m = true, t_s = true }

local floor = math.floor

local function default_memory()
    return {
        fmt24 = true,       -- local time 24 h (UTC is always 24 h)
        sec_on = true,      -- seconds shown (Local and UTC share it)
        local_adj = 0.0,    -- the pilot's offsets on top of the sim's local and zulu time, s
        utc_adj = 0.0,
        timer_dn = false,   -- TIMER: countdown (dn) or elapsed (UP)
        cd_set = 0,         -- countdown setting, s
        temp_f = true,      -- OAT in F (a new probe shows F first, IM 4.5.6)
        flight_s = 0.0,     -- resettable flight timer, s
        total_s = 0.0,      -- non-resettable flight timer, s
    }
end

local function new_key()
    return { down = false, t = 0.0, fired = false, dead = false, rep = nil }
end

function L.new(opts)
    opts = opts or {}
    local variant = opts.variant or 2
    local spec = L.VARIANTS[variant] or L.VARIANTS[2]
    local u = {
        variant = variant,
        type = spec.type,
        vmin = spec.vmin,
        flight_enable = L.FLIGHT_ENABLE[opts.flight_enable or ""] and opts.flight_enable or "engine",
        oat_probe = opts.oat_probe ~= false,
        mem = default_memory(),
        powered = false,
        mode = "local",
        step = nil,
        sel_dn = false,         -- UP / dn choice while it is being made
        timer = { running = false, value = 0.0, over = false, over_s = 0.0 },
        alarm = false,          -- countdown reached zero (the Type 2 alarm output)
        test = false,           -- display test (- and + held 2 s)
        both_t = 0.0,
        view_total = false,     -- FLIGHT: - or + held shows the non-resettable timer
        temp_idle = 0.0,
        flight_on = false,
        t = 0.0,                -- real seconds, for flashing
        flash0 = 0.0,
        clock = { zulu = 0.0, loc = 0.0 },
        volts = 0.0,
        oat_c = 15.0,
        keys = { mode = new_key(), minus = new_key(), plus = new_key() },
        mem_dirty = false,
        mem_dirty_t = 0.0,
        flight_unsaved_s = 0.0,
    }
    u.timer.value = 0.0
    return u
end

local function mark(u)
    u.mem_dirty = true
    u.mem_dirty_t = u.t
end

-----------------------------------------------------------------------------
-- Time of day: the sim's local and zulu time plus the pilot's offsets
-----------------------------------------------------------------------------

local DAY = L.DAY_S

local function utc_s(u)
    return (u.clock.zulu + u.mem.utc_adj) % DAY
end

-- Local = UTC + a whole number of minutes, so the seconds of both always agree (IM 4.5.1)
local function local_s(u)
    local d = ((u.clock.loc + u.mem.local_adj) - (u.clock.zulu + u.mem.utc_adj)) % DAY
    local zone = (floor(d / 60 + 0.5) * 60) % DAY
    return (utc_s(u) + zone) % DAY
end
L.utc_s, L.local_s = utc_s, local_s

local function shift(u, which, delta)
    if which == "utc" then
        u.mem.utc_adj = (u.mem.utc_adj + delta) % DAY
    else
        u.mem.local_adj = (u.mem.local_adj + delta) % DAY
    end
end

local function clock_s(u, which)
    if which == "utc" then return utc_s(u) end
    return local_s(u)
end

-- hours: that clock only (IM 4.5.1 / 4.5.2), wrapping 23 <-> 0 without touching the minutes
local function step_hours(u, which, dir)
    local h = floor(clock_s(u, which) / 3600)
    local h2 = (h + dir) % 24
    shift(u, which, (h2 - h) * 3600)
end

-- minutes: Type 1 sets Local and UTC together; Type 2 sets them apart, UTC in 15-minute
-- steps (IM 4.5.1 / 4.5.2). Wraps 59 <-> 0 without touching the hours.
local function step_minutes(u, which, dir)
    local m = floor(clock_s(u, which) / 60) % 60
    local n = (which == "utc" and u.type == 2) and 15 or 1
    local m2 = (m + dir * n) % 60
    local delta = (m2 - m) * 60
    if u.type == 1 then
        shift(u, "utc", delta)
        shift(u, "local", delta)
    else
        shift(u, which, delta)
    end
end

-- seconds: either key sets them to zero, in both clocks (IM Fig 4.6 / 4.8)
local function zero_seconds(u)
    local s = utc_s(u) % 60
    shift(u, "utc", -s)
    shift(u, "local", -s)
end

-----------------------------------------------------------------------------
-- Timer
-----------------------------------------------------------------------------

-- IM Fig 4.12: a timer at 00:00:00 is the elapsed timer and anything else is a countdown, so dn
-- with a countdown time of 0 behaves as UP
local function counts_down(u) return u.mem.timer_dn and u.mem.cd_set > 0 end

local function reset_timer(u)
    local tm = u.timer
    tm.running = false
    tm.over = false
    tm.over_s = 0.0
    tm.value = u.mem.timer_dn and u.mem.cd_set or 0.0
    u.alarm = false
end
L.reset_timer = reset_timer

local function update_timer(u, dt)
    local tm = u.timer
    if not tm.running or dt <= 0 then return end
    if not counts_down(u) then
        tm.value = (tm.value + dt) % L.TIMER_WRAP_S
    elseif tm.over then
        tm.over_s = (tm.over_s + dt) % L.TIMER_WRAP_S
    else
        tm.value = tm.value - dt
        if tm.value <= 0 then
            -- zero: the alarm output, then it counts up, flashing (IM 4.5.4.2)
            tm.over_s = -tm.value
            tm.value = 0.0
            tm.over = true
            u.alarm = true
        end
    end
end

-----------------------------------------------------------------------------
-- Modes and keys
-----------------------------------------------------------------------------

function L.modes(u)
    local list = { "local", "utc", "flight", "timer" }
    if u.type == 2 then
        list[#list + 1] = "volts"
        -- no probe: VOLTS goes back to Local (IM 4.5.6)
        if u.oat_probe then list[#list + 1] = "oat" end
    end
    return list
end

local function next_mode(u)
    local list = L.modes(u)
    for i, m in ipairs(list) do
        if m == u.mode then return list[i % #list + 1] end
    end
    return "local"
end

local function leave_step(u)
    u.step = nil
    mark(u)
end

-- MODE held 2 s outside a set flow
local function mode_hold(u)
    u.flash0 = u.t
    if u.mode == "local" then
        u.step = "l_hr"
    elseif u.mode == "utc" then
        u.step = "u_h"
    elseif u.mode == "flight" then
        -- reset; with the enable signal on it counts on from zero (IM 4.5.3)
        u.mem.flight_s = 0.0
        mark(u)
    elseif u.mode == "timer" then
        u.step = "t_sel"
        u.sel_dn = u.mem.timer_dn
    elseif u.mode == "oat" then
        u.step = "o_unit"
        u.temp_idle = 0.0
    end
end

-- MODE released before the 2 s hold
local function mode_short(u)
    u.flash0 = u.t
    u.keys.minus.rep, u.keys.plus.rep = nil, nil
    local step = u.step
    if step == nil then
        u.mode = next_mode(u)
        u.view_total = false
        return
    end
    if step == "t_sel" then
        -- changing UP / dn stops and resets the timer (IM 4.5.4)
        if u.sel_dn ~= u.mem.timer_dn then
            u.mem.timer_dn = u.sel_dn
            reset_timer(u)
        end
        if u.sel_dn then
            -- dn: set the countdown time; the timer stops on its new setting
            reset_timer(u)
            u.step = "t_h"
            mark(u)
        else
            leave_step(u)
        end
        return
    end
    local nxt = NEXT_STEP[step]
    if nxt == nil then
        if step == "t_s" then reset_timer(u) end
        leave_step(u)
    else
        u.step = nxt
        mark(u)
    end
end

-- - (dir -1) or + (dir 1) inside a set flow
local function step_key(u, dir, is_plus)
    local step = u.step
    local m = u.mem
    if step == "l_hr" then
        m.fmt24 = not m.fmt24
    elseif step == "l_h" then
        step_hours(u, "local", dir)
    elseif step == "u_h" then
        step_hours(u, "utc", dir)
    elseif step == "l_m" then
        step_minutes(u, "local", dir)
    elseif step == "u_m" then
        step_minutes(u, "utc", dir)
    elseif step == "l_s" or step == "u_s" then
        zero_seconds(u)
    elseif step == "l_sec" or step == "u_sec" then
        m.sec_on = not m.sec_on
    elseif step == "t_sel" then
        u.sel_dn = not u.sel_dn
    elseif step == "t_h" or step == "t_m" or step == "t_s" then
        local s = floor(m.cd_set + 0.5)
        local h, mi, se = floor(s / 3600), floor(s / 60) % 60, s % 60
        if step == "t_h" then h = (h + dir) % 100
        elseif step == "t_m" then mi = (mi + dir) % 60
        else se = (se + dir) % 60 end
        m.cd_set = h * 3600 + mi * 60 + se
        u.timer.value = m.cd_set
    elseif step == "o_unit" then
        -- + : F / C. - would assign the probe (OAT / cabin): one OAT probe only here
        u.temp_idle = 0.0
        if is_plus then m.temp_f = not m.temp_f end
    end
    mark(u)
end

-- - or + outside a set flow
local function display_key(u, is_plus)
    if u.mode == "flight" then
        u.view_total = true
    elseif u.mode == "timer" then
        local tm = u.timer
        if is_plus then
            tm.running = not tm.running
        elseif not tm.running then
            -- - resets only a stopped timer, and clears the alarm (IM 4.5.4)
            reset_timer(u)
        end
    end
    -- Local / UTC: no function (the Type 2 brightness adjustment is not simulated); VOLTS, OAT
    -- with one probe: no function
end

function L.key(u, name, down)
    local k = u.keys[name]
    if k == nil or k.down == down then return end
    k.down = down
    if down then
        k.t, k.fired, k.rep = 0.0, false, nil
        -- a key pressed while the unit is off does nothing, also when it is let go later
        k.dead = not u.powered
        if k.dead then return end
        if name ~= "mode" then
            u.flash0 = u.t
            if u.step ~= nil then
                step_key(u, name == "plus" and 1 or -1, name == "plus")
                if REPEATS[u.step] then k.rep = L.REPEAT_DELAY_S end
            elseif not u.test and not u.keys[name == "plus" and "minus" or "plus"].down then
                -- the second key of a display test does not act; only the first one down does
                display_key(u, name == "plus")
            end
        end
        return
    end
    -- released
    local dead = k.dead
    k.dead, k.rep = false, nil
    if name ~= "mode" then
        u.both_t = 0.0
        if u.test then
            u.test = false
            -- the other key's release then does nothing either
            local other = u.keys[name == "plus" and "minus" or "plus"]
            if other.down then other.dead = true end
        end
        if not u.keys.minus.down and not u.keys.plus.down then u.view_total = false end
        return
    end
    if dead or not u.powered or k.fired then return end
    if u.test then return end
    mode_short(u)
end

local function update_keys(u, dt)
    local km, kn, kp = u.keys.mode, u.keys.minus, u.keys.plus
    if km.down and not km.dead then
        km.t = km.t + dt
        if not km.fired and km.t >= L.HOLD_S and u.step == nil and not u.test then
            km.fired = true
            mode_hold(u)
        end
    end
    for _, k in ipairs({ kn, kp }) do
        if k.down and not k.dead and k.rep ~= nil then
            if u.step ~= nil and REPEATS[u.step] then
                k.rep = k.rep - dt
                while k.rep <= 0 do
                    step_key(u, k == kp and 1 or -1, k == kp)
                    u.flash0 = u.t
                    k.rep = k.rep + L.REPEAT_S
                end
            else
                k.rep = nil
            end
        end
    end
    -- display test: - and + held together 2 s; lit until one is let go (IM 4.5.7)
    if kn.down and kp.down and not kn.dead and not kp.dead and u.step == nil then
        u.both_t = u.both_t + dt
        if u.both_t >= L.HOLD_S and not u.test then
            u.test = true
            if u.keys.mode.down then u.keys.mode.dead = true end
        end
    else
        u.both_t = 0.0
    end
end

-----------------------------------------------------------------------------
-- Power
-----------------------------------------------------------------------------

local function power_on(u)
    u.powered = true
    -- power-up: Local time (IM 4.5.1); a timer that was running is stopped and reset,
    -- its UP / dn choice and countdown setting kept (IM 4.5.4)
    u.mode = "local"
    u.step = nil
    u.test = false
    u.view_total = false
    u.both_t = 0.0
    reset_timer(u)
    for _, k in pairs(u.keys) do
        -- a key held while the power comes on counts only after it is let go
        if k.down then k.dead = true end
    end
    u.flash0 = u.t
end

local function power_off(u)
    u.powered = false
    u.step = nil
    u.test = false
    u.view_total = false
    u.timer.running = false
    u.alarm = false
    u.flight_on = false
    -- the battery keeps the time, the flight timers and the settings (IM 4.1)
    mark(u)
end

-- inp: zulu, loc (s since midnight), volts, engine_running, on_ground, oat_c
function L.step(u, dt_real, dt_sim, inp)
    u.t = u.t + dt_real
    u.clock.zulu = inp.zulu or u.clock.zulu
    u.clock.loc = inp.loc or u.clock.loc
    u.volts = inp.volts or 0.0
    if inp.oat_c ~= nil then u.oat_c = inp.oat_c end
    -- input below the variant's lower limit: the unit shuts down, and starts again when
    -- the voltage is back (IM 4.2)
    local ok
    if u.powered then ok = u.volts >= u.vmin else ok = u.volts >= u.vmin + L.UNDERVOLT_HYST_V - 0.001 end
    if ok and not u.powered then power_on(u)
    elseif not ok and u.powered then power_off(u) end
    if not u.powered then
        u.both_t = 0.0
        return
    end

    -- FLIGHT enable input: engine running / airborne / unit power
    local en
    if u.flight_enable == "power" then en = true
    elseif u.flight_enable == "airborne" then en = not inp.on_ground
    else en = inp.engine_running and true or false end
    u.flight_on = en
    if en and dt_sim > 0 then
        local m = u.mem
        m.flight_s = math.min(m.flight_s + dt_sim, L.FLIGHT_MAX_S)
        m.total_s = math.min(m.total_s + dt_sim, L.FLIGHT_MAX_S)
        u.flight_unsaved_s = u.flight_unsaved_s + dt_sim
    end

    update_timer(u, dt_sim)
    update_keys(u, dt_real)

    if u.step == "o_unit" then
        u.temp_idle = u.temp_idle + dt_real
        if u.temp_idle >= L.TEMP_SETUP_TIMEOUT_S then leave_step(u) end
    end
end

-----------------------------------------------------------------------------
-- What the display shows
-----------------------------------------------------------------------------

local function chars_of(str)
    local d = {}
    for i = 1, 6 do d[i] = string.sub(str, i, i) end
    for i = 1, 6 do if d[i] == "" then d[i] = " " end end
    return d
end

local function hms(s)
    s = floor(s)
    return floor(s / 3600) % 100, floor(s / 60) % 60, s % 60
end

local function flash_on(u)
    return ((u.t - u.flash0) % L.FLASH_S) < L.FLASH_S * 0.5
end

local function blank(d, a, b)
    for i = a, b do d[i] = " " end
end

-- right-aligned whole number into d[a .. b] (blank leading zeros)
local function put_right(d, a, b, n)
    local s = tostring(n)
    local len = string.len(s)
    for i = b, a, -1 do
        local j = len - (b - i)
        d[i] = j >= 1 and string.sub(s, j, j) or " "
    end
end

local function time_view(u, v, which)
    local step = u.step
    local s = clock_s(u, which)
    local h, m, se = hms(s)
    local twelve = which == "local" and not u.mem.fmt24
    if twelve then
        h = h % 12
        if h == 0 then h = 12 end
    end
    local d = chars_of(string.format("%02d%02d%02d", h, m, se))
    -- 12 h: no leading zero [assumed]
    if twelve and h < 10 then d[1] = " " end
    local show_sec = u.mem.sec_on or step == "l_s" or step == "u_s"
    v.c1 = true
    v.c2 = show_sec
    if not show_sec then blank(d, 5, 6) end
    if not flash_on(u) then
        if step == "l_h" or step == "u_h" then blank(d, 1, 2)
        elseif step == "l_m" or step == "u_m" then blank(d, 3, 4)
        elseif step == "l_s" or step == "u_s" then blank(d, 5, 6) end
    end
    v.d = d
end

local function timer_view(u, v)
    local step = u.step
    local tm = u.timer
    if step == "t_sel" then
        v.d = chars_of(u.sel_dn and "    dn" or "    UP")
        return
    end
    local s
    if step == "t_h" or step == "t_m" or step == "t_s" then
        s = u.mem.cd_set
    elseif not counts_down(u) then
        s = tm.value
    elseif tm.over then
        s = tm.over_s
    else
        -- a countdown shows the second it is in: 00:00:01 until zero
        s = math.ceil(tm.value - 1e-9)
    end
    local h, m, se = hms(s)
    local d = chars_of(string.format("%02d%02d%02d", h, m, se))
    v.c1, v.c2 = true, true
    if step == "t_h" or step == "t_m" or step == "t_s" then
        if not flash_on(u) then
            if step == "t_h" then blank(d, 1, 2)
            elseif step == "t_m" then blank(d, 3, 4)
            else blank(d, 5, 6) end
        end
    elseif tm.over and tm.running and (tm.over_s % 1.0) >= 0.5 then
        -- past zero: the whole display flashes every second [half on, half off: assumed]
        blank(d, 1, 6)
        v.c1, v.c2 = false, false
    end
    v.d = d
end

local function flight_view(u, v)
    local s = u.view_total and u.mem.total_s or u.mem.flight_s
    local tenths = floor(s / 360)
    local d = chars_of("")
    put_right(d, 1, 5, floor(tenths / 10))
    d[6] = tostring(tenths % 10)
    v.d = d
    v.dp[5] = true
    if u.flight_on and (u.t % L.DP_BLINK_PERIOD_S) < L.DP_BLINK_OFF_S then v.dp[5] = false end
end

local function volts_view(u, v)
    -- "dc 28.0" (IM Fig 4.13)
    local tenths = floor(math.max(0.0, math.min(u.volts, 999.9)) * 10 + 0.5)
    local d = chars_of("dc")
    put_right(d, 3, 5, floor(tenths / 10))
    d[6] = tostring(tenths % 10)
    v.d = d
    v.dp[5] = true
end

local function oat_view(u, v)
    -- " -10 C" / "  73 F" (IM Fig 4.17): whole degrees right-aligned
    -- to digit 4, the minus in the cell just left of the first digit (digit 2 for -10), the unit in digit 6
    local t = u.oat_c
    if u.mem.temp_f then t = t * 9 / 5 + 32 end
    t = floor(t + 0.5)
    local d = chars_of("")
    put_right(d, 2, 4, math.min(math.abs(t), 999))
    if t < 0 then
        for i = 2, 4 do
            if d[i] ~= " " then d[i - 1] = "-"; break end
        end
    end
    d[6] = u.mem.temp_f and "F" or "C"
    -- temperature setup: the display flashes every second (IM Fig 4.19)
    if u.step == "o_unit" and not flash_on(u) then blank(d, 1, 6) end
    v.d = d
end

-- { on, d = 6 chars, dp = 6 bools, c1, c2 (colons after digits 2 and 4), ann = {..},
--   logo, keys (MODE / - / + legends) }
function L.view(u)
    local v = { on = u.powered, d = chars_of(""), dp = { false, false, false, false, false, false },
        c1 = false, c2 = false,
        ann = { utc = false, flight = false, timer = false, oat = false, volts = false },
        logo = false, keys = false }
    if not u.powered then return v end
    v.keys = true
    -- the logo is backlit on Type 1 only (TDS "Logo (Type 1 only)")
    v.logo = u.type == 1
    if u.test then
        v.d = chars_of("888888")
        for i = 1, 6 do v.dp[i] = true end
        v.c1, v.c2 = true, true
        v.ann.utc, v.ann.flight, v.ann.timer = true, true, true
        if u.type == 2 then v.ann.oat, v.ann.volts = true, true end
        return v
    end
    local mode, step = u.mode, u.step
    if mode == "local" then
        if step == "l_hr" then
            -- "Hr" in the minutes, 12 or 24 flashing in the seconds (IM Fig 4.6)
            v.d = chars_of("  Hr" .. (u.mem.fmt24 and "24" or "12"))
            if not flash_on(u) then blank(v.d, 5, 6) end
        elseif step == "l_sec" then
            v.d = chars_of(u.mem.sec_on and "SEC on" or "SECoFF")
        else
            time_view(u, v, "local")
        end
    elseif mode == "utc" then
        v.ann.utc = true
        if step == "u_sec" then
            v.d = chars_of(u.mem.sec_on and "SEC on" or "SECoFF")
        else
            time_view(u, v, "utc")
        end
    elseif mode == "flight" then
        v.ann.flight = true
        flight_view(u, v)
    elseif mode == "timer" then
        v.ann.timer = true
        timer_view(u, v)
    elseif mode == "volts" then
        v.ann.volts = true
        volts_view(u, v)
    elseif mode == "oat" then
        v.ann.oat = true
        oat_view(u, v)
    end
    return v
end

-- the six characters as one string (tests, logs)
function L.text(v)
    return table.concat(v.d)
end

-----------------------------------------------------------------------------
-- Memory file (ch93_state.ini): what the unit's battery keeps
-----------------------------------------------------------------------------

function L.memory_text(u)
    local m = u.mem
    return table.concat({
        "# CH93 memory: what the real unit's backup battery keeps. Written by the unit;",
        "# delete this file to start from the factory state (flight timers 0).",
        "hour_format = " .. (m.fmt24 and "24" or "12"),
        "seconds = " .. (m.sec_on and "on" or "off"),
        string.format("local_offset_s = %.3f", m.local_adj),
        string.format("utc_offset_s = %.3f", m.utc_adj),
        "timer_mode = " .. (m.timer_dn and "dn" or "up"),
        string.format("countdown_s = %d", floor(m.cd_set + 0.5)),
        "temp_unit = " .. (m.temp_f and "F" or "C"),
        string.format("flight_s = %.1f", m.flight_s),
        string.format("flight_total_s = %.1f", m.total_s),
        "",
    }, "\n")
end

-- Reads the memory file's text into u.mem. Returns a list of problems (line texts).
function L.load_memory(u, text)
    local problems = {}
    local m = u.mem
    local function num(v, lo, hi)
        local n = tonumber(v)
        if n == nil or n ~= n or n < lo or n > hi then return nil end
        return n
    end
    local n = 0
    for line in string.gmatch(text .. "\n", "([^\n]*)\n") do
        n = n + 1
        line = string.gsub(line, "\r$", "")
        local s = string.gsub(line, "^%s+", "")
        if s ~= "" and string.sub(s, 1, 1) ~= "#" then
            local key, value = string.match(s, "^([%w_]+)%s*=%s*(.-)%s*$")
            local ok = false
            if key == "hour_format" then
                if value == "12" or value == "24" then m.fmt24 = value == "24"; ok = true end
            elseif key == "seconds" then
                if value == "on" or value == "off" then m.sec_on = value == "on"; ok = true end
            elseif key == "local_offset_s" then
                local x = num(value, -1e9, 1e9)
                if x then m.local_adj = x % DAY; ok = true end
            elseif key == "utc_offset_s" then
                local x = num(value, -1e9, 1e9)
                if x then m.utc_adj = x % DAY; ok = true end
            elseif key == "timer_mode" then
                if value == "up" or value == "dn" then m.timer_dn = value == "dn"; ok = true end
            elseif key == "countdown_s" then
                local x = num(value, 0, L.TIMER_WRAP_S - 1)
                if x then m.cd_set = floor(x); ok = true end
            elseif key == "temp_unit" then
                if value == "F" or value == "C" then m.temp_f = value == "F"; ok = true end
            elseif key == "flight_s" then
                local x = num(value, 0, L.FLIGHT_MAX_S)
                if x then m.flight_s = x; ok = true end
            elseif key == "flight_total_s" then
                local x = num(value, 0, L.FLIGHT_MAX_S)
                if x then m.total_s = x; ok = true end
            end
            if not ok then problems[#problems + 1] = "line " .. n .. ": " .. s end
        end
    end
    reset_timer(u)
    return problems
end

return L
