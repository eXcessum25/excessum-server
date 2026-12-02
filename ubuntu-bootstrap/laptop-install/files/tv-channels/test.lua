-- Offline test for tv-channels.lua (no mpv, no network). Run: luajit test.lua tv-channels.lua playlist.m3u
local script, m3u_path = arg[1], arg[2]
local function slurp(p) local f = assert(io.open(p)); local s = f:read("*a"); f:close(); return s end
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; print("FAIL: " .. msg) else print("ok:   " .. msg) end end

-- 1. pure functions, loaded as a module (mp is nil)
local M = dofile(script)
local chans = M.parse_m3u(slurp(m3u_path))
check(#chans > 0, "parsed " .. #chans .. " channels")
for _, c in ipairs(chans) do assert(c.url:match("^http"), "bad url for " .. c.name) end
local tabs = M.build_tabs(chans, "", true)
local names = {}
for i, t in ipairs(tabs) do names[i] = t.name .. "(" .. #t.channels .. ")" end
print("tabs: " .. table.concat(names, " "))
check(#tabs == 3 and tabs[#tabs].name == "All", "groups + All tab")
for _, t in ipairs(tabs) do
  local ok = true
  for i = 2, #t.channels do if t.channels[i - 1].key > t.channels[i].key then ok = false end end
  check(ok, "tab " .. t.name .. " is alphabetical")
end
check(M.sort_key("UK: BBC ONE FHD") == "bbc one fhd", "sort key drops 'UK:' prefix")
check(M.sort_key("UK FHD  ITV3") == "itv3", "sort key drops 'UK FHD' prefix")
check(M.clean_name("  A {b} \\ c  ") == "A b c", "clean_name strips ASS characters")
print("first 8 of All: ")
for i = 1, 8 do print("   " .. tabs[#tabs].channels[i].name) end

-- 2. the mpv side, with a mock `mp`
NOW = 100
local keys, played, timeouts, events = {}, {}, {}, {}
local overlays = {}
local function make_overlay()
  local o = { data = "", removed = false }
  function o:update() self.removed = false end
  function o:remove() self.removed = true end
  overlays[#overlays + 1] = o
  return o
end
mp = {
  msg = { info = function() end },
  create_osd_overlay = make_overlay,
  command_native = function(t)
    if t.args[1] == "curl" then return { status = 0, stdout = slurp(m3u_path) } end
    return { status = 0 }
  end,
  commandv = function(...) local a = { ... }; played[#played + 1] = a end,
  set_property = function() end,
  get_time = function() return NOW end,
  add_forced_key_binding = function(k, name, fn) keys[k] = keys[k] or {}; table.insert(keys[k], fn) end,
  add_timeout = function(_, fn) timeouts[#timeouts + 1] = fn; return { kill = function() end } end,
  register_event = function(name, fn) events[name] = fn end,
}
package.preload["mp.options"] = function() return { read_options = function() end } end
os.getenv = (function(orig) return function(k) if k == "HOME" then return os.tmpname() .. ".home" end return orig(k) end end)(os.getenv)
dofile(script)
local function press(k) for _, fn in ipairs(keys[k]) do fn() end end
local function loadfiles() local n = 0; for _, a in ipairs(played) do if a[1] == "loadfile" then n = n + 1 end end return n end

timeouts[1]()                                   -- startup timer: loads list, no 'last' file -> menu opens
check(overlays[1].data:find("Sport", 1, true) and overlays[1].data:find("All", 1, true), "menu open at start shows tabs")
check(loadfiles() == 0, "nothing played yet")
press("GAMEPAD_DPAD_DOWN"); press("GAMEPAD_DPAD_DOWN"); press("GAMEPAD_DPAD_UP")
press("GAMEPAD_DPAD_RIGHT"); press("GAMEPAD_DPAD_LEFT"); press("GAMEPAD_RIGHT_SHOULDER")
press("GAMEPAD_ACTION_DOWN")                    -- A selects
check(loadfiles() == 1, "A starts a channel")
check(played[#played][2]:match("^http://") ~= nil, "loadfile got a stream url")
local first = played[#played][2]
press("GAMEPAD_DPAD_DOWN")                      -- menu closed: zap next
check(loadfiles() == 2 and played[#played][2] ~= first, "D-pad down with menu closed zaps to the next channel")
press("GAMEPAD_ACTION_RIGHT")                   -- B opens
check(overlays[1].removed == false, "B opens the menu")
press("GAMEPAD_ACTION_RIGHT")                   -- B closes
check(overlays[1].removed == true, "B closes the menu")
check(keys["GAMEPAD_MENU"] == nil, "Guide/Home button (GAMEPAD_MENU) is not bound")
for i = 1, 400 do press("GAMEPAD_ACTION_RIGHT"); press("GAMEPAD_DPAD_DOWN"); press("GAMEPAD_DPAD_RIGHT"); press("GAMEPAD_ACTION_RIGHT") end
check(true, "400 open/move/tab/close cycles did not error")
-- analog stick debounce
local function sel_marker() return overlays[1].data end
press("GAMEPAD_ACTION_RIGHT")                                   -- open menu
local function count_moves(key, events_per_sec, seconds)
  local before = overlays[1].data; local moves = 0; local last = before
  for i = 0, events_per_sec * seconds do
    NOW = NOW + 1 / events_per_sec
    press(key)
    if overlays[1].data ~= last then moves = moves + 1; last = overlays[1].data end
  end
  return moves
end
NOW = NOW + 5
local m1 = count_moves("GAMEPAD_LEFT_STICK_DOWN", 60, 0.2)      -- brief push, 60 events/s
check(m1 == 1, "stick: a brief push moves exactly one row (moved " .. m1 .. ")")
NOW = NOW + 5
local m2 = count_moves("GAMEPAD_LEFT_STICK_DOWN", 60, 2.0)      -- held 2 s
check(m2 >= 8 and m2 <= 16, "stick: holding 2 s scrolls at a sane rate (moved " .. m2 .. ")")
NOW = NOW + 5
local m3 = count_moves("GAMEPAD_LEFT_STICK_RIGHT", 60, 0.2)
check(m3 == 1, "stick: right switches tab once (moved " .. m3 .. ")")
NOW = NOW + 5
local m4 = count_moves("GAMEPAD_LEFT_STICK_LEFT", 60, 0.2)
check(m4 == 1, "stick: left switches tab once (moved " .. m4 .. ")")
print(fails == 0 and "ALL OK" or (fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
