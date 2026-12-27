-- tv-channels: a controller-driven live-TV channel list for mpv (LuaJIT / Lua 5.1 compatible).
--
-- Reads the M3U playlist Tuliprox serves, builds tabs from its group-title (Sport, TV, ...) plus an "All"
-- tab, sorts each tab alphabetically and shows a full-height menu over the video.
--
--   B            open / close the channel menu
--   A            play the highlighted channel (or show the channel banner when the menu is closed)
--   D-pad / L-stick up,down   move in the menu (with the menu closed: previous / next channel in the tab)
--   D-pad left,right          previous / next tab        LB / RB   page up / down
--   Back/Select  quit (returns to the Plasma home screen)
--   Home (Guide) is deliberately NOT bound: Plasma Bigscreen's own Home overlay handles it.
-- Keyboard fallbacks: b, Enter, arrows, Esc (close menu), q (quit).
--
-- Options (mpv --script-opts=tv-channels-NAME=VALUE):
--   playlist_url  M3U URL (default: Tuliprox "jellyfin" user, Sport + TV groups)
--   tabs          comma-separated group names to show, in order (default: every group in playlist order)
--   all_tab       yes/no, add a final "All" tab (default yes)
--   extra_playlist  path to a LOCAL M3U merged into the channel set (its group-title becomes a tab).
--                   Defaults to the installed radio.m3u, so a "Radio" tab of audio streams appears
--                   automatically; set empty to drop it, or point elsewhere for your own list.
--   start_tab     name of the tab to open on; opens the menu there instead of resuming (default: resume last)
--
-- Pure functions (parse_m3u, build_tabs, sort_key) are returned as a table when this file is loaded
-- outside mpv (global `mp` is nil), so they can be unit-tested with plain lua/luajit.

local M = {}

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- Name shown to the user: collapse runs of spaces, drop characters that would break ASS markup.
function M.clean_name(n)
  n = n:gsub("[{}\\]", ""):gsub("%s+", " ")
  return trim(n)
end

-- Alphabetical key: lower case, with provider prefixes ("UK:", "UK FHD ", "HEVC HD ") ignored so that
-- BBC ONE sits next to BBC TWO, not between "UK FHD" and "UK:".
function M.sort_key(name)
  local k = name:lower():gsub("%s+", " ")
  k = k:gsub("^%a%a:%s*", "")
  k = k:gsub("^uk%s+f?hd%s+", "")
  k = k:gsub("^uk%s+", "")
  k = k:gsub("^hevc%s+f?hd%s+", "")
  k = k:gsub("^hevc%s+", "")
  return k
end

function M.parse_m3u(text)
  local chans, pending = {}, nil
  for line in text:gmatch("[^\r\n]+") do
    if line:sub(1, 8) == "#EXTINF:" then
      local group = line:match('group%-title="([^"]*)"') or ""
      local stripped = line:gsub('[%w%-_]+="[^"]*"', "")
      local name = stripped:match(",(.*)$") or ""
      pending = { group = (group ~= "" and group or "Other"), name = M.clean_name(name) }
    elseif line:sub(1, 1) ~= "#" and pending then
      pending.url = trim(line)
      if pending.url ~= "" and pending.name ~= "" then chans[#chans + 1] = pending end
      pending = nil
    end
  end
  return chans
end

local function sorted(list)
  local out = {}
  for i, c in ipairs(list) do
    out[i] = c
    c.key = c.key or M.sort_key(c.name)
  end
  table.sort(out, function(a, b)
    if a.key ~= b.key then return a.key < b.key end
    return a.name < b.name
  end)
  return out
end

function M.build_tabs(chans, tabs_opt, all_tab)
  local by, order = {}, {}
  for _, c in ipairs(chans) do
    if not by[c.group] then by[c.group] = {}; order[#order + 1] = c.group end
    table.insert(by[c.group], c)
  end
  local names = order
  if tabs_opt and tabs_opt ~= "" then
    names = {}
    for t in tabs_opt:gmatch("[^,]+") do names[#names + 1] = trim(t) end
  end
  local tabs = {}
  for _, g in ipairs(names) do
    if by[g] then tabs[#tabs + 1] = { name = g, channels = sorted(by[g]) } end
  end
  if all_tab then tabs[#tabs + 1] = { name = "All", channels = sorted(chans) } end
  return tabs
end

if not mp then return M end

---------------------------------------------------------------------------------------------------
-- mpv part
---------------------------------------------------------------------------------------------------
local options = require("mp.options")

local opts = {
  playlist_url = "http://server:8901/get.php?username=jellyfin&password=jellyfin&type=m3u_plus&output=ts",
  tabs = "",
  all_tab = true,
  extra_playlist = "/usr/local/share/tv-channels/radio.m3u",
  start_tab = "",
}
options.read_options(opts, "tv-channels")

local HOME = os.getenv("HOME") or "/tmp"
local STATE_DIR = HOME .. "/.local/state/tv-channels"
local CACHE = STATE_DIR .. "/playlist.m3u"
local LAST = STATE_DIR .. "/last"

local tabs, cur_tab, sel, top = {}, 1, {}, {}
local menu_open, playing = false, nil
local ov = mp.create_osd_overlay("ass-events")
local banner = mp.create_osd_overlay("ass-events")
local banner_timer, note_timer = nil, nil
local ROWS = 12

local function log(msg) mp.msg.info(msg) end

local function read_file(p)
  local f = io.open(p, "r"); if not f then return nil end
  local s = f:read("*a"); f:close(); return s
end

local function write_file(p, s)
  local f = io.open(p, "w"); if not f then return end
  f:write(s); f:close()
end

local function fetch_playlist()
  mp.command_native({ name = "subprocess", args = { "mkdir", "-p", STATE_DIR } })
  local r = mp.command_native({
    name = "subprocess", capture_stdout = true, playback_only = false,
    args = { "curl", "-sf", "-m", "10", opts.playlist_url },
  })
  if r and r.status == 0 and r.stdout and r.stdout:find("#EXTINF", 1, true) then
    write_file(CACHE, r.stdout)
    return r.stdout, "network"
  end
  local cached = read_file(CACHE)
  if cached and cached:find("#EXTINF", 1, true) then return cached, "cache" end
  return nil
end

local function load_channels()
  local text, src = fetch_playlist()
  if not text then return false end
  local chans = M.parse_m3u(text)
  -- Merge an optional local playlist (e.g. radio): its group-title becomes a tab.
  if opts.extra_playlist ~= "" then
    local xt = read_file(opts.extra_playlist)
    if xt then
      for _, c in ipairs(M.parse_m3u(xt)) do chans[#chans + 1] = c end
    end
  end
  if #chans == 0 then return false end
  tabs = M.build_tabs(chans, opts.tabs, opts.all_tab)
  if #tabs == 0 then return false end
  if cur_tab > #tabs then cur_tab = 1 end
  log(string.format("%d channels in %d tabs (from %s)", #chans, #tabs, src))
  return true
end

local function esc(s) return (s:gsub("[{}\\]", "")) end

local function rect(x, y, w, h, colour, alpha)
  return string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}m %d %d l %d %d %d %d %d %d{\\p0}\n",
    colour, alpha, x, y, x + w, y, x + w, y + h, x, y + h)
end

local function text(x, y, size, colour, str)
  return string.format("{\\an7\\pos(%d,%d)\\bord0\\shad0\\fs%d\\1c&H%s&}%s\n", x, y, size, colour, esc(str))
end

local function redraw()
  if not menu_open then ov:remove(); return end
  local tab = tabs[cur_tab]
  local chans = tab.channels
  local s = sel[cur_tab] or 1
  if s > #chans then s = #chans end
  if s < 1 then s = 1 end
  sel[cur_tab] = s
  local t = top[cur_tab] or 1
  if s < t then t = s end
  if s > t + ROWS - 1 then t = s - ROWS + 1 end
  if t < 1 then t = 1 end
  top[cur_tab] = t

  local out = {}
  out[#out + 1] = rect(0, 0, 1100, 1080, "000000", "28")
  -- tab bar
  local x = 60
  for i, tb in ipairs(tabs) do
    local label = tb.name
    local w = 40 + #label * 26
    if i == cur_tab then
      out[#out + 1] = rect(x, 40, w, 70, "C86414", "00")
      out[#out + 1] = text(x + 20, 52, 44, "FFFFFF", label)
    else
      out[#out + 1] = text(x + 20, 52, 44, "A0A0A0", label)
    end
    x = x + w + 20
  end
  -- channel rows
  for i = t, math.min(#chans, t + ROWS - 1) do
    local y = 140 + (i - t) * 68
    local c = chans[i]
    local is_playing = playing and playing.url == c.url
    if i == s then out[#out + 1] = rect(40, y - 6, 1020, 64, "C86414", "00") end
    local colour = (i == s) and "FFFFFF" or "D8D8D8"
    out[#out + 1] = text(70, y, 40, is_playing and "50E0A0" or colour, (is_playing and "\226\150\182 " or "   ") .. c.name)
  end
  out[#out + 1] = text(60, 1000, 28, "909090",
    string.format("%d / %d     A play     B close     \226\151\128 \226\150\182 tab     Back quit", s, #chans))
  ov.res_x, ov.res_y = 1920, 1080
  ov.data = table.concat(out)
  ov:update()
end

local function show_banner(ch, extra)
  if not ch then return end
  banner.res_x, banner.res_y = 1920, 1080
  banner.data = rect(60, 900, 1100, 100, "000000", "40")
    .. text(90, 915, 46, "FFFFFF", ch.name)
    .. (extra and text(90, 962, 26, "A0A0A0", extra) or "")
  banner:update()
  if banner_timer then banner_timer:kill() end
  banner_timer = mp.add_timeout(3, function() banner:remove() end)
end

local function find_in_tab(url)
  local chans = tabs[cur_tab] and tabs[cur_tab].channels or {}
  for i, c in ipairs(chans) do if c.url == url then return i end end
end

local function play(ch)
  playing = ch
  mp.set_property("force-media-title", ch.name)
  mp.commandv("loadfile", ch.url, "replace")
  write_file(LAST, ch.name .. "\n")
  local i = find_in_tab(ch.url)
  if i then sel[cur_tab] = i end
  show_banner(ch)
end

local function open_menu()
  if #tabs == 0 and not load_channels() then
    show_banner({ name = "No channel list" }, "Tuliprox not reachable and no cached playlist")
    return
  end
  if playing then
    local i = find_in_tab(playing.url)
    if i then sel[cur_tab] = i end
  end
  menu_open = true
  banner:remove()
  redraw()
end

local function close_menu()
  menu_open = false
  redraw()
end

local function move(d)
  local n = #tabs[cur_tab].channels
  local s = (sel[cur_tab] or 1) + d
  if s < 1 then s = (d == 1 or d == -1) and n or 1 end   -- wrap on single steps, clamp on pages
  if s > n then s = (d == 1 or d == -1) and 1 or n end
  sel[cur_tab] = s
  redraw()
end

local function switch_tab(d)
  cur_tab = cur_tab + d
  if cur_tab < 1 then cur_tab = #tabs end
  if cur_tab > #tabs then cur_tab = 1 end
  redraw()
end

local function zap(d)
  if #tabs == 0 then return end
  local chans = tabs[cur_tab].channels
  local i = (playing and find_in_tab(playing.url)) or 0
  i = i + d
  if i < 1 then i = #chans end
  if i > #chans then i = 1 end
  play(chans[i])
end

local function bind(keys, name, fn, repeatable)
  for i, k in ipairs(keys) do
    mp.add_forced_key_binding(k, name .. i, fn, repeatable and { repeatable = true } or nil)
  end
end

bind({ "GAMEPAD_ACTION_RIGHT", "b" }, "toggle", function()
  if menu_open then close_menu() else open_menu() end
end)
bind({ "GAMEPAD_ACTION_DOWN", "ENTER" }, "select", function()
  if menu_open then
    local ch = tabs[cur_tab].channels[sel[cur_tab] or 1]
    close_menu()
    if ch then play(ch) end
  else
    show_banner(playing or { name = "Nothing playing" }, "B opens the channel list")
  end
end)
bind({ "GAMEPAD_DPAD_UP", "UP" }, "up", function() if menu_open then move(-1) else zap(-1) end end, true)
bind({ "GAMEPAD_DPAD_DOWN", "DOWN" }, "down", function() if menu_open then move(1) else zap(1) end end, true)
-- Analog stick: mpv sends a key event on every poll while the stick is past its threshold (dozens per
-- second), so a held or lightly pushed stick used to jump ~10 rows. Debounce: a fresh push (no event for
-- STICK_GAP seconds) acts once at once; if it is held, repeat only after STICK_DELAY, then every STICK_RATE.
local STICK_GAP, STICK_DELAY = 0.25, 0.45
local stick = {}
local function stick_bind(key, rate, fn)
  local st = { last_evt = -10, hold_start = 0, last_fire = -10 }
  stick[key] = st
  mp.add_forced_key_binding(key, "stick_" .. key, function()
    if not menu_open then return end
    local now = mp.get_time()
    local fresh = (now - st.last_evt) > STICK_GAP
    st.last_evt = now
    if fresh then
      st.hold_start, st.last_fire = now, now
      fn()
    elseif (now - st.hold_start) > STICK_DELAY and (now - st.last_fire) >= rate then
      st.last_fire = now
      fn()
    end
  end)
end
stick_bind("GAMEPAD_LEFT_STICK_UP", 0.14, function() move(-1) end)
stick_bind("GAMEPAD_LEFT_STICK_DOWN", 0.14, function() move(1) end)
stick_bind("GAMEPAD_LEFT_STICK_LEFT", 0.45, function() switch_tab(-1) end)
stick_bind("GAMEPAD_LEFT_STICK_RIGHT", 0.45, function() switch_tab(1) end)
bind({ "GAMEPAD_DPAD_LEFT", "LEFT" }, "left", function() if menu_open then switch_tab(-1) end end)
bind({ "GAMEPAD_DPAD_RIGHT", "RIGHT" }, "right", function() if menu_open then switch_tab(1) end end)
bind({ "GAMEPAD_LEFT_SHOULDER", "PGUP" }, "pgup", function() if menu_open then move(-ROWS) end end, true)
bind({ "GAMEPAD_RIGHT_SHOULDER", "PGDWN" }, "pgdn", function() if menu_open then move(ROWS) end end, true)
bind({ "ESC" }, "esc", function() if menu_open then close_menu() end end)
bind({ "GAMEPAD_BACK", "q" }, "quit", function() mp.commandv("quit") end)
-- GAMEPAD_MENU (the Guide/Home button) is intentionally left unbound.

mp.register_event("end-file", function(ev)
  if ev.reason == "error" or ev.reason == "network" then
    show_banner(playing or { name = "Stream failed" }, "Stream failed - pick another channel (B)")
  end
end)

-- startup: load the list, resume the last channel if it is still there, otherwise open the menu
local function find_by_name(name)
  for _, tb in ipairs(tabs) do
    if tb.name == "All" then
      for _, c in ipairs(tb.channels) do if c.name == name then return c end end
    end
  end
  for _, tb in ipairs(tabs) do
    for _, c in ipairs(tb.channels) do if c.name == name then return c end end
  end
end

mp.add_timeout(0.2, function()
  if not load_channels() then
    show_banner({ name = "No channel list" }, "Tuliprox not reachable and no cached playlist")
    return
  end
  -- start_tab: open the menu on a named tab (e.g. "Radio") instead of resuming.
  if opts.start_tab ~= "" then
    for i, tb in ipairs(tabs) do if tb.name == opts.start_tab then cur_tab = i end end
    open_menu()
    return
  end
  local last = read_file(LAST)
  local ch = last and find_by_name(trim(last))
  if ch then play(ch) else open_menu() end
end)
