-- Demo / playground for rayproc. Click the buttons or use the keys shown.
local devMode = arg and (function()
  for _, a in ipairs(arg) do
    if a == "--test" or a == "--bench" or a == "--render" then return true end
  end
end)()

if devMode then
  function love.load(args)
    local ok, result = xpcall(function() return require("dev").run(args) end, debug.traceback)
    if not ok then print(result) end
    love.event.quit((ok and result) and 0 or 1)
  end
  return
end

local music = require("lib.rayproc")

local START = { style = "chill", mood = "happy", key = "G", seed = 7, intensity = 0.5 }
local KEYS = { "C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B" }
local TRACK_COLORS = {
  pad = { 0.45, 0.6, 0.95 }, keys = { 0.45, 0.6, 0.95 }, drone = { 0.35, 0.4, 0.7 },
  bass = { 0.95, 0.55, 0.35 }, arp = { 0.5, 0.9, 0.6 }, lead = { 1, 0.85, 0.35 },
  bells = { 0.85, 0.6, 1 }, harmony = { 1, 0.6, 0.45 }, drums = { 0.6, 0.6, 0.6 }, perc = { 0.6, 0.6, 0.6 },
  -- counterpoint voices are coloured by name (the fourth is "bass")
  soprano = { 1, 0.85, 0.35 }, alto = { 0.5, 0.9, 0.6 }, tenor = { 0.45, 0.6, 0.95 },
}

-- upcoming: notes still to come (from music.onUpcoming), drawn moving left
-- to the scanner line, where they sound. hits: when each lane last sounded.
local buttons, upcoming, hits = {}, {}, {}
local intensity, slider, dragging = START.intensity, { x = 110, y = 396, w = 400, h = 18 }, false
-- Beats per minute set by hand, or false: the rhythm's own (times the mood's tempo).
local bpm = false
-- Balance sliders: each sets the volume of a group of roles, 0 .. 2 (middle = the style's own).
local MIX = {
  { label = "Melody", roles = { "lead", "harmony", "voice" } },
  { label = "Chords", roles = { "pad", "arp", "sparkle", "drone" } },
  { label = "Bass", roles = { "bass" } },
  { label = "Drums", roles = { "drums" } },
}
for i, m in ipairs(MIX) do
  m.x, m.y, m.w, m.h, m.value = 110 + (i - 1) * 215, 432, 180, 14, 1
end

local function setMix(m, x)
  m.value = math.max(0, math.min(2, (x - m.x) / m.w * 2))
  if math.abs(m.value - 1) < 0.06 then m.value = 1 end -- snap to the middle
  local values = {}
  for _, role in ipairs(m.roles) do values[role] = m.value end
  music.setMix(values)
end
local current = { style = START.style, mood = START.mood, rhythm = "auto", key = START.key, seed = START.seed }
-- The instrument (patch) the Sound row plays on its own.
local sounds, soundIndex = {}, 1
local message, messageTime = "", 0 -- feedback for copy / paste
-- Bridges (and the intro) between changes, or straight cuts on the bar line
-- to try things quickly.
local bridges = true
-- The note roll has a lane per track (per drum for a kit); the label on the
-- left of each lane picks its instrument. lanes is filled when drawing.
local LABEL_W = 190
local DRUMS = { "kick", "snare", "hat", "openhat" }
local lanes, picker = {}, nil
local laneFlash = {} -- lane key = when its instrument was last changed

local function say(text)
  message, messageTime = text, love.timer.getTime()
end
local font, small

-- A row of buttons. Rows come from what is defined (music.list), so they
-- can be long: buttons shrink to their text when the row would not fit.
local function addRow(label, y, names, kind, onClick, minWidth, x)
  x = x or 110
  local total = 0
  for _, name in ipairs(names) do total = total + math.max(minWidth or 72, font:getWidth(name) + 22) + 8 end
  local tight = x + total > love.graphics.getWidth() - 20
  for i, name in ipairs(names) do
    local w = tight and (font:getWidth(name) + 14) or math.max(minWidth or 72, font:getWidth(name) + 22)
    local b = { x = x, y = y, w = w, h = 28, text = name, kind = kind, row = label,
      key = (kind == "stinger" and i <= 9) and tostring(i) or nil }
    -- Every press, by mouse, touch or key, flashes the button.
    b.click = function()
      b.pressed = love.timer.getTime()
      onClick(name)
    end
    buttons[#buttons + 1] = b
    x = x + w + (tight and 4 or 8)
  end
end

-- Flash a button without clicking it, for a key that does the same thing.
local function flash(kind, text)
  for _, b in ipairs(buttons) do
    if b.kind == kind and b.text == text then b.pressed = love.timer.getTime() end
  end
end

local function setIntensity(v)
  intensity = math.max(0, math.min(1, v))
  music.setIntensity(intensity, 1)
end

-- Change the bpm by `delta`; from automatic it starts at what is playing now.
local function nudgeBPM(delta)
  local from = bpm or math.floor((music.status.bpm or 100) + 0.5)
  bpm = math.max(30, math.min(300, from + delta))
  music.setBPM(bpm)
end

local function autoBPM()
  bpm = false
  music.setBPM(false)
end

local function setSeed(seed)
  current.seed = math.max(1, seed)
  music.setSeed(current.seed, { restart = true })
end

local function sound() return sounds[soundIndex] end

local function setBridges(on)
  bridges = on
  music.transition = on and "bridge" or "cut"
  music.introBars = on and 1 or 0
  say(on and "changes go through a bridge" or "changes cut on the bar line, no intro")
end

-- The style the lanes show: what is playing (during a bridge the band that
-- plays it), or what was asked for before the first bar.
local function laneStyle() return music.status.style or current.style end

-- The lanes of a style: { key = "keys" | "drums.kick", label, instrument, own }.
local function lanesOf(style)
  local out = {}
  for _, t in ipairs(music.tracks(style)) do
    if t.kit then
      for _, drum in ipairs(DRUMS) do
        if t.kit[drum] then
          out[#out + 1] = { key = t.name .. "." .. drum, track = t.name, drum = drum, role = t.role,
            label = t.name .. " " .. drum, instrument = t.instrument[drum], own = t.kit[drum] }
        end
      end
    else
      out[#out + 1] = { key = t.name, track = t.name, role = t.role, label = t.name,
        instrument = t.instrument, own = t.patch }
    end
  end
  return out
end

local function setInstrument(lane, patch)
  laneFlash[lane.key] = love.timer.getTime()
  music.setInstrument(lane.key, patch, laneStyle())
  say(("%s: %s%s"):format(lane.label, patch or lane.own, (not patch or patch == lane.own) and " (own)" or ""))
end

-- The next or previous instrument for a lane (mouse wheel).
local function stepInstrument(lane, delta)
  local i = 1
  for k, n in ipairs(sounds) do if n == lane.instrument then i = k end end
  setInstrument(lane, sounds[(i - 1 + delta) % #sounds + 1])
end

-- The instrument list for a lane, in columns, above the roll.
local PICK_W, PICK_H, PICK_ROWS = 118, 20, 10
local function openPicker(lane)
  local cols = math.ceil(#sounds / PICK_ROWS)
  local w, h = cols * PICK_W + 16, math.min(#sounds, PICK_ROWS) * PICK_H + 36
  picker = { lane = lane, x = 20 + LABEL_W, y = math.max(8, lane.y + lane.h - h), w = w, h = h }
end

local function pickerItem(i)
  local col, row = math.floor((i - 1) / PICK_ROWS), (i - 1) % PICK_ROWS
  return picker.x + 8 + col * PICK_W, picker.y + 28 + row * PICK_H, PICK_W - 4, PICK_H - 2
end

local function laneAt(x, y)
  for _, lane in ipairs(lanes) do
    if x >= lane.x and x <= lane.x + LABEL_W - 6 and y >= lane.y and y < lane.y + lane.h then return lane end
  end
end

local function pickSound(delta)
  soundIndex = (soundIndex - 1 + delta) % #sounds + 1
  music.audition(sound(), "note")
end

-- The balance sliders show what a pasted piece brings (each group by its
-- first role).
local function showMix(mix)
  if not mix then return end
  for _, m in ipairs(MIX) do m.value = mix[m.roles[1]] or 1 end
end

local buildButtons

-- Re-read instruments/, rhythms/, moods/, styles/ and stingers/ (F5); new
-- files get their buttons.
local function reload()
  local ok, errors = music.reload()
  buildButtons()
  say(ok and "reloaded the definition folders" or ("reload: " .. errors[1]))
end

-- Every row, from what is defined now.
function buildButtons()
  buttons = {}
  local name = sound()
  sounds = music.list("patches")
  soundIndex = 1
  for i, n in ipairs(sounds) do if n == name then soundIndex = i end end
  -- "auto" is the rhythm that comes with the style.
  local rhythms = music.list("rhythms")
  table.insert(rhythms, 1, "auto")

  addRow("Style", 60, music.list("styles"), "style", function(name)
    music.setStyle(name)
    current.style = name
  end)
  addRow("Mood", 108, music.list("moods"), "mood", function(name)
    music.setMood(name)
    current.mood = name
  end)
  addRow("Rhythm", 156, rhythms, "rhythm", function(name)
    music.setRhythm(name ~= "auto" and name or false)
    current.rhythm = name
  end)
  addRow("Event", 204, music.list("stingers"), "stinger", function(name) music.trigger(name) end)
  addRow("BPM", 252, { "-10", "-1", "+1", "+10", "auto" }, "bpm", function(name)
    if name == "auto" then autoBPM() else nudgeBPM(tonumber(name)) end
  end)
  addRow("Key", 300, KEYS, "key", function(name)
    music.setKey(name)
    current.key = name
  end, 40)
  addRow("", 300, { "seed -", "seed +" }, "seedstep", function(name)
    setSeed(current.seed + ((name == "seed +") and 1 or -1))
  end, 64, 110 + #KEYS * 48 + 16)
  addRow("Sound", 348, { "<", ">" }, "soundstep", function(name) pickSound((name == ">") and 1 or -1) end, 32)
  addRow("Sound", 348, { "note", "scale", "chord" }, "audition", function(name) music.audition(sound(), name) end,
    60, 110 + 2 * 40 + 150)
  addRow("Sound", 348, { "reload" }, "reload", reload, 72, 110 + 2 * 40 + 150 + 3 * 68 + 16)
  -- The Control row, just above the note roll.
  addRow("Control", 474, { "pulse", "throb", "new seed", "stop", "play", "bridge", "copy", "paste" }, "action", function(name)
    if name == "bridge" then
      setBridges(not bridges)
    elseif name == "copy" then
      -- The piece as one line: paste it into music.play("...") in a game.
      local text = music.export()
      love.system.setClipboardText(text)
      say("copied: " .. text)
    elseif name == "paste" then
      local text = love.system.getClipboardText() or ""
      local ok, state = pcall(music.parse, text)
      if ok then
        -- A piece without instruments has the style's own.
        if not state.instruments then music.setInstruments(false, state.style or current.style) end
        music.play(state)
        current.style, current.mood = state.style or current.style, state.mood or current.mood
        current.rhythm = state.rhythm or "auto"
        current.key, current.seed = state.key or current.key, tonumber(state.seed) or current.seed
        if state.intensity then intensity = state.intensity end
        bpm = state.bpm
        showMix(state.mix)
        say("playing: " .. music.export())
      else
        say("clipboard has no piece: " .. tostring(state):gsub("^.-rayproc: ", ""))
      end
    elseif name == "pulse" then
      music.pulse(0.35, 4)
    elseif name == "throb" then
      music.pulse(0.4, 4, { beat = true })
    elseif name == "new seed" then
      setSeed(love.math.random(1, 99999))
    elseif name == "stop" then
      -- Broaden the closing bar, hold its chord a moment, then fade.
      music.stop(2, { hold = 1, slow = 0.4 })
    else
      music.play()
    end
  end)
  for _, b in ipairs(buttons) do
    if b.text == "bridge" then b.key = "b" end
  end
end

function love.load()
  font = love.graphics.newFont(14)
  small = love.graphics.newFont(11)
  love.graphics.setFont(font)

  music.init({ noteEvents = true })
  music.onUpcoming = function(n)
    local now = love.timer.getTime()
    -- A new batch for a bar replaces what was still to come from it.
    if n.first then
      for i = #upcoming, 1, -1 do
        if upcoming[i].bar == n.bar and upcoming[i].time > now then table.remove(upcoming, i) end
      end
    end
    if n.clear then return end
    n.time = now + n.ahead
    upcoming[#upcoming + 1] = n
  end
  -- What actually sounds lights its lane up at the scanner.
  music.onNote = function(n)
    hits[n.drum and (n.track .. "." .. n.drum) or n.track] = { time = love.timer.getTime(), vel = n.vel }
  end

  buildButtons()
  music.play(START)
end

function love.update()
  music.update()
  if dragging == true then
    setIntensity((love.mouse.getX() - slider.x) / slider.w)
  elseif dragging then
    setMix(dragging, love.mouse.getX())
  end
  local now = love.timer.getTime()
  for i = #upcoming, 1, -1 do
    local n = upcoming[i]
    if n.time + n.dur < now then table.remove(upcoming, i) end
  end
end

function love.mousepressed(x, y, button)
  if picker then
    -- A click on an instrument picks it; anywhere else closes the list.
    for i, name in ipairs(sounds) do
      local ix, iy, iw, ih = pickerItem(i)
      if button == 1 and x >= ix and x <= ix + iw and y >= iy and y <= iy + ih then setInstrument(picker.lane, name) end
    end
    picker = nil
    return
  end
  local lane = laneAt(x, y)
  if lane then
    if button == 1 then openPicker(lane) elseif button == 2 then setInstrument(lane, false) end
    return
  end
  if button ~= 1 then return end
  for _, b in ipairs(buttons) do
    if x >= b.x and x <= b.x + b.w and y >= b.y and y <= b.y + b.h then return b.click() end
  end
  if x >= slider.x - 8 and x <= slider.x + slider.w + 8 and y >= slider.y - 8 and y <= slider.y + slider.h + 8 then
    dragging = true
  end
  for _, m in ipairs(MIX) do
    if x >= m.x - 6 and x <= m.x + m.w + 6 and y >= m.y - 6 and y <= m.y + m.h + 6 then
      if button == 1 then dragging = m end
    end
  end
end

function love.mousereleased() dragging = false end

function love.wheelmoved(_, dy)
  local lane = not picker and laneAt(love.mouse.getPosition())
  if lane and dy ~= 0 then stepInstrument(lane, dy > 0 and -1 or 1) end
end

function love.keypressed(key)
  if key == "escape" then
    if picker then picker = nil return end
    return love.event.quit()
  end
  if (key == "c" or key == "v") and love.keyboard.isDown("lctrl", "rctrl", "lgui", "rgui") then
    local name = (key == "c") and "copy" or "paste"
    for _, b in ipairs(buttons) do
      if b.text == name then return b.click() end
    end
  end
  if key == "up" then return setIntensity(intensity + 0.1) end
  if key == "down" then return setIntensity(intensity - 0.1) end
  -- Keys that do what a button does flash that button.
  local shortcut = ({ ["["] = { "soundstep", "<" }, ["]"] = { "soundstep", ">" }, a = { "bpm", "auto" },
    p = { "audition", "scale" }, f5 = { "reload", "reload" } })[key]
  if key == "space" then
    shortcut = love.keyboard.isDown("lshift", "rshift") and { "action", "throb" } or { "action", "pulse" }
  end
  if shortcut then
    for _, b in ipairs(buttons) do
      if b.kind == shortcut[1] and b.text == shortcut[2] then return b.click() end
    end
  end
  if key == "right" then flash("bpm", "+1") return nudgeBPM(5) end
  if key == "left" then flash("bpm", "-1") return nudgeBPM(-5) end
  for _, b in ipairs(buttons) do
    if b.key == key then return b.click() end
  end
end

function love.quit() music.quit() end

-- The note roll: a lane per track (per drum of a kit), the instrument of
-- each on the left. Click it for the list, wheel to step, right click for
-- the style's own. Notes move left from the right edge and sound when they
-- reach the scanner line by the labels; the roll spans about one bar.
local window = 2.5 -- seconds from the scanner to the right edge
local function drawRoll(x, y, w, h)
  local style = laneStyle()
  local ok, list = pcall(lanesOf, style)
  lanes = ok and list or {}
  local n = math.max(1, #lanes)
  local lh = h / n
  local byKey = {}
  for i, lane in ipairs(lanes) do
    lane.x, lane.y, lane.h = x, y + (i - 1) * lh, lh
    lane.lo, lane.hi = math.huge, -math.huge
    byKey[lane.key] = lane
  end
  -- Each lane fits the pitches it shows.
  for _, note in ipairs(upcoming) do
    local lane = byKey[note.drum and (note.track .. "." .. note.drum) or note.track]
    if lane and not note.drum then
      lane.lo, lane.hi = math.min(lane.lo, note.midi), math.max(lane.hi, note.midi)
    end
  end

  -- The roll shows one bar ahead (the music is known a bar or two ahead).
  local s = music.status
  if s.bpm and s.beats then window = window + ((s.beats * 60 / s.bpm) - window) * 0.05 end

  local now = love.timer.getTime()
  local rx, rw = x + LABEL_W, w - LABEL_W
  love.graphics.setColor(0.09, 0.1, 0.13)
  love.graphics.rectangle("fill", rx, y, rw, h)
  love.graphics.setFont(small)
  local mx, my = love.mouse.getPosition()
  for i, lane in ipairs(lanes) do
    local c = TRACK_COLORS[lane.role] or TRACK_COLORS[lane.track] or { 0.8, 0.8, 0.8 }
    if i % 2 == 0 then
      love.graphics.setColor(1, 1, 1, 0.025)
      love.graphics.rectangle("fill", rx, lane.y, rw, lh)
    end
    -- The label: track, then its instrument (yellow when swapped).
    local hover = (laneAt(mx, my) == lane) or (picker and picker.lane.key == lane.key)
    local f = laneFlash[lane.key] and math.max(0, 1 - (now - laneFlash[lane.key]) / 0.25) or 0
    local r, g, b = hover and 0.26 or 0.18, hover and 0.29 or 0.2, hover and 0.36 or 0.25
    love.graphics.setColor(r + (1 - r) * f * 0.6, g + (0.85 - g) * f * 0.6, b + (0.35 - b) * f * 0.6)
    love.graphics.rectangle("fill", x, lane.y + 1, LABEL_W - 6, lh - 2, 3, 3)
    -- The lane lights up at the scanner when it sounds.
    local hit = hits[lane.key]
    local glow = hit and math.max(0, 1 - (now - hit.time) / 0.25) * (0.4 + 0.6 * hit.vel) or 0
    if glow > 0 then
      love.graphics.setColor(c[1], c[2], c[3], 0.35 * glow)
      love.graphics.rectangle("fill", rx, lane.y + 1, 26, lh - 2)
    end
    love.graphics.setColor(c[1], c[2], c[3], 0.6 + 0.4 * glow)
    love.graphics.rectangle("fill", x, lane.y + 1, 3 + 3 * glow, lh - 2)
    local ty = lane.y + (lh - small:getHeight()) / 2
    love.graphics.setColor(0.6, 0.63, 0.7)
    love.graphics.print(lane.label, x + 8, ty)
    local swapped = lane.instrument ~= lane.own
    if swapped then love.graphics.setColor(1, 0.85, 0.35) else love.graphics.setColor(1, 1, 1) end
    love.graphics.printf(lane.instrument .. " v", x, ty, LABEL_W - 14, "right")
  end
  love.graphics.setFont(font)

  local speed = rw / window
  love.graphics.setScissor(rx, y, rw, h)
  for _, note in ipairs(upcoming) do
    local lane = byKey[note.drum and (note.track .. "." .. note.drum) or note.track]
    if lane then
      local c = TRACK_COLORS[lane.role] or TRACK_COLORS[note.track] or { 0.8, 0.8, 0.8 }
      local nx = rx + (note.time - now) * speed
      local nw = math.max(3, note.dur * speed)
      local nh = math.max(2, math.min(4, lh / 6))
      local ny
      if note.drum or lane.hi <= lane.lo then
        ny = lane.y + (lh - nh) / 2
      else
        local span = math.max(12, lane.hi - lane.lo)
        local mid = (lane.lo + lane.hi) / 2
        ny = lane.y + lh / 2 - (note.midi - mid) / span * (lh - nh - 4) - nh / 2
      end
      -- A note that is sounding is cut at the scanner, as it is used up.
      local sounding = note.time <= now
      love.graphics.setColor(c[1], c[2], c[3], (sounding and 0.55 or 0.35) + (sounding and 0.45 or 0.5) * note.vel)
      love.graphics.rectangle("fill", nx, ny, nw, nh, 2, 2)
    end
  end
  love.graphics.setScissor()
  -- The scanner.
  love.graphics.setColor(1, 0.85, 0.35, 0.8)
  love.graphics.rectangle("fill", rx, y, 2, h)
end

local function drawPicker()
  if not picker then return end
  local lane = picker.lane
  love.graphics.setColor(0, 0, 0, 0.45)
  love.graphics.rectangle("fill", 0, 0, love.graphics.getWidth(), love.graphics.getHeight())
  love.graphics.setColor(0.16, 0.17, 0.22)
  love.graphics.rectangle("fill", picker.x, picker.y, picker.w, picker.h, 6, 6)
  love.graphics.setColor(0.6, 0.63, 0.7)
  love.graphics.setFont(small)
  love.graphics.print(("%s - click an instrument (* the style's own), right click a lane: own"):format(lane.label),
    picker.x + 10, picker.y + 8)
  local mx, my = love.mouse.getPosition()
  for i, name in ipairs(sounds) do
    local ix, iy, iw, ih = pickerItem(i)
    local over = mx >= ix and mx <= ix + iw and my >= iy and my <= iy + ih
    if name == lane.instrument then love.graphics.setColor(0.3, 0.5, 0.9)
    elseif over then love.graphics.setColor(0.3, 0.33, 0.4)
    else love.graphics.setColor(0.22, 0.24, 0.3) end
    love.graphics.rectangle("fill", ix, iy, iw, ih, 3, 3)
    love.graphics.setColor(1, 1, 1)
    love.graphics.print(name .. (name == lane.own and " *" or ""), ix + 6, iy + 3)
  end
  love.graphics.setFont(font)
end

function love.draw()
  love.graphics.clear(0.13, 0.14, 0.18)
  local s = music.status
  love.graphics.setFont(font)
  love.graphics.setColor(1, 1, 1)
  if s.playing and s.bar then
    love.graphics.print(("%s / %s / %s   key %s   seed %s   %d bpm   %s bar %d/%d   chord %s   beat %d"):format(
      s.style, s.rhythm or "-", s.mood, tostring(s.key), tostring(s.seed), s.bpm + 0.5,
      s.transition and (({ ["<"] = "intro", ["."] = "outro", ["!"] = "fanfare" })[s.letter] or "bridge")
        or ((s.breakdown and "breakdown " or "section ") .. s.letter), s.index, s.length,
      ({ "I", "II", "III", "IV", "V", "VI", "VII" })[s.chord], s.beat or 1), 20, 18)
  else
    love.graphics.print("stopped", 20, 18)
  end

  if message ~= "" and love.timer.getTime() - messageTime < 8 then
    love.graphics.setFont(small)
    love.graphics.setColor(1, 0.85, 0.35)
    love.graphics.print(message, 20, 40)
    love.graphics.setFont(font)
  end

  local now = love.timer.getTime()
  local lastRow
  for _, b in ipairs(buttons) do
    if b.row ~= lastRow then
      love.graphics.setColor(0.6, 0.63, 0.7)
      love.graphics.print(b.row, 20, b.y + 5)
      lastRow = b.row
    end
    local active = current[b.kind] == b.text or (b.kind == "bpm" and b.text == "auto" and not bpm)
      or (b.kind == "action" and b.text == "bridge" and bridges)
      or (b.kind == "key" and current.key ~= nil and tostring(current.key) == b.text)
    local r, g, bl = 0.22, 0.24, 0.3
    if active then r, g, bl = 0.3, 0.5, 0.9 end
    -- Hover lightens it; a press flashes bright and sinks it by a pixel,
    -- fading over about a sixth of a second.
    local mx, my = love.mouse.getPosition()
    local over = not picker and mx >= b.x and mx <= b.x + b.w and my >= b.y and my <= b.y + b.h
    if over then r, g, bl = r + 0.05, g + 0.05, bl + 0.06 end
    local f = b.pressed and math.max(0, 1 - (now - b.pressed) / 0.175) or 0
    if over and love.mouse.isDown(1) then f = math.max(f, 0.6) end
    r, g, bl = r + (0.75 - r) * f, g + (0.85 - g) * f, bl + (1 - bl) * f
    local dy = (f > 0.3) and 1 or 0
    love.graphics.setColor(r, g, bl)
    love.graphics.rectangle("fill", b.x, b.y + dy, b.w, b.h, 5, 5)
    if f > 0 then
      love.graphics.setColor(1, 1, 1, f)
      love.graphics.setLineWidth(2)
      love.graphics.rectangle("line", b.x - 1, b.y + dy - 1, b.w + 2, b.h + 2, 6, 6)
      love.graphics.setLineWidth(1)
    end
    love.graphics.setColor(1, 1, 1)
    love.graphics.printf(b.text, b.x, b.y + 5 + dy, b.w, "center")
    if b.key then
      love.graphics.setFont(small)
      love.graphics.setColor(0.6, 0.63, 0.7)
      love.graphics.print(b.key, b.x + 4, b.y + 1 + dy)
      love.graphics.setFont(font)
    end
  end

  -- The bpm row: what is set by hand (or auto) and what is playing.
  local last = buttons[#buttons]
  for _, b in ipairs(buttons) do if b.kind == "bpm" then last = b end end
  love.graphics.setColor(0.6, 0.63, 0.7)
  love.graphics.print(("%s   playing %d   left/right: -/+5   a: auto"):format(bpm and (bpm .. " bpm") or "auto",
    (s.bpm or 0) + 0.5), last.x + last.w + 14, last.y + 5)

  -- The Sound row: the selected instrument between the arrows.
  love.graphics.setColor(1, 1, 1)
  love.graphics.printf(sound() or "-", 110 + 2 * 40, 348 + 5, 150, "center")
  love.graphics.setColor(0.6, 0.63, 0.7)
  love.graphics.setFont(small)
  love.graphics.print("[ ]: instrument   p: scale   F5: reload files", 110 + 2 * 40 + 150 + 4 * 68 + 40, 348 + 7)
  love.graphics.setFont(font)

  love.graphics.setColor(0.6, 0.63, 0.7)
  love.graphics.print("Intensity", 20, slider.y)
  love.graphics.setColor(0.22, 0.24, 0.3)
  love.graphics.rectangle("fill", slider.x, slider.y, slider.w, slider.h, 5, 5)
  love.graphics.setColor(0.3, 0.5, 0.9)
  love.graphics.rectangle("fill", slider.x, slider.y, slider.w * intensity, slider.h, 5, 5)
  if s.intensity then -- what the engine is actually at (glides, pulses)
    love.graphics.setColor(1, 0.85, 0.35)
    love.graphics.rectangle("fill", slider.x + slider.w * s.intensity - 1, slider.y - 3, 3, slider.h + 6)
  end
  love.graphics.setColor(0.6, 0.63, 0.7)
  love.graphics.print(("%.2f   up/down   space: pulse   shift+space: throb"):format(intensity), slider.x + slider.w + 14, slider.y)

  love.graphics.setColor(0.6, 0.63, 0.7)
  love.graphics.print("Balance", 20, MIX[1].y - 3)
  love.graphics.setFont(small)
  for _, m in ipairs(MIX) do
    love.graphics.setColor(0.22, 0.24, 0.3)
    love.graphics.rectangle("fill", m.x, m.y, m.w, m.h, 4, 4)
    love.graphics.setColor(0.3, 0.5, 0.9)
    love.graphics.rectangle("fill", m.x, m.y, m.w * m.value / 2, m.h, 4, 4)
    love.graphics.setColor(0.45, 0.48, 0.56)
    love.graphics.rectangle("fill", m.x + m.w / 2 - 1, m.y - 2, 1, m.h + 4) -- the style's own level
    love.graphics.setColor(0.6, 0.63, 0.7)
    love.graphics.printf(("%s %d%%"):format(m.label, m.value * 100 + 0.5), m.x, m.y + m.h + 3, m.w, "center")
  end
  love.graphics.setFont(font)

  drawRoll(20, 516, love.graphics.getWidth() - 40, love.graphics.getHeight() - 516 - 20)
  drawPicker()
end
