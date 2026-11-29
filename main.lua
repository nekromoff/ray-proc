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
}

local buttons, notes = {}, {}
local intensity, slider, dragging = START.intensity, { x = 110, y = 396, w = 400, h = 18 }, false
-- Beats per minute set by hand, or false: the rhythm's own (times the mood's tempo).
local bpm = false
-- Balance sliders: each sets the volume of a group of roles, 0 .. 2 (middle = the style's own).
local MIX = {
  { label = "Melody", roles = { "lead", "harmony" } },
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
    buttons[#buttons + 1] = { x = x, y = y, w = w, h = 28, text = name, kind = kind, row = label,
      key = (kind == "stinger" and i <= 9) and tostring(i) or nil, click = function() onClick(name) end }
    x = x + w + (tight and 4 or 8)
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
  addRow("Control", 474, { "pulse", "throb", "new seed", "stop", "play", "copy", "paste" }, "action", function(name)
    if name == "copy" then
      -- The piece as one line: paste it into music.play("...") in a game.
      local text = music.export()
      love.system.setClipboardText(text)
      say("copied: " .. text)
    elseif name == "paste" then
      local text = love.system.getClipboardText() or ""
      local ok, state = pcall(music.parse, text)
      if ok then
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
end

function love.load()
  font = love.graphics.newFont(14)
  small = love.graphics.newFont(11)
  love.graphics.setFont(font)

  music.init({ noteEvents = true })
  music.onNote = function(n)
    n.time = love.timer.getTime()
    notes[#notes + 1] = n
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
  while notes[1] and now - notes[1].time > 12 do table.remove(notes, 1) end
end

function love.mousepressed(x, y, button)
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

function love.keypressed(key)
  if key == "escape" then return love.event.quit() end
  if (key == "c" or key == "v") and love.keyboard.isDown("lctrl", "rctrl", "lgui", "rgui") then
    local name = (key == "c") and "copy" or "paste"
    for _, b in ipairs(buttons) do
      if b.text == name then return b.click() end
    end
  end
  if key == "up" then return setIntensity(intensity + 0.1) end
  if key == "down" then return setIntensity(intensity - 0.1) end
  if key == "space" then
    if love.keyboard.isDown("lshift", "rshift") then return music.pulse(0.4, 4, { beat = true }) end
    return music.pulse(0.35, 4)
  end
  if key == "right" then return nudgeBPM(5) end
  if key == "left" then return nudgeBPM(-5) end
  if key == "a" then return autoBPM() end
  if key == "[" then return pickSound(-1) end
  if key == "]" then return pickSound(1) end
  if key == "p" then return music.audition(sound(), "scale") end
  if key == "f5" then return reload() end
  for _, b in ipairs(buttons) do
    if b.key == key then return b.click() end
  end
end

function love.quit() music.quit() end

local function drawRoll(x, y, w, h)
  love.graphics.setColor(0.09, 0.1, 0.13)
  love.graphics.rectangle("fill", x, y, w, h)
  local now, speed = love.timer.getTime(), w / 10
  love.graphics.setScissor(x, y, w, h)
  for _, n in ipairs(notes) do
    local c = TRACK_COLORS[n.track] or { 0.8, 0.8, 0.8 }
    local nx = x + w - (now - n.time) * speed
    local ny, nh
    if n.drum then
      local lane = (n.drum == "kick") and 0 or (n.drum == "snare") and 1 or 2
      ny, nh = y + h - 8 - lane * 7, 5
    else
      ny, nh = y + h - 30 - (n.midi - 30) / 66 * (h - 40), 4
    end
    love.graphics.setColor(c[1], c[2], c[3], 0.35 + 0.65 * n.vel)
    love.graphics.rectangle("fill", nx, ny, math.max(3, n.dur * speed), nh, 2, 2)
  end
  love.graphics.setScissor()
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

  local lastRow
  for _, b in ipairs(buttons) do
    if b.row ~= lastRow then
      love.graphics.setColor(0.6, 0.63, 0.7)
      love.graphics.print(b.row, 20, b.y + 5)
      lastRow = b.row
    end
    local active = current[b.kind] == b.text or (b.kind == "bpm" and b.text == "auto" and not bpm)
      or (b.kind == "key" and current.key ~= nil and tostring(current.key) == b.text)
    if active then love.graphics.setColor(0.3, 0.5, 0.9) else love.graphics.setColor(0.22, 0.24, 0.3) end
    love.graphics.rectangle("fill", b.x, b.y, b.w, b.h, 5, 5)
    love.graphics.setColor(1, 1, 1)
    love.graphics.printf(b.text, b.x, b.y + 5, b.w, "center")
    if b.key then
      love.graphics.setFont(small)
      love.graphics.setColor(0.6, 0.63, 0.7)
      love.graphics.print(b.key, b.x + 4, b.y + 1)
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
end
