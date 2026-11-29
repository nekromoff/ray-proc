-- Rhythm notation. A rhythm can be written as short strings, one character
-- per 16th note, instead of lists of hits:
--
--   music.defineRhythm("polka", {
--     meter  = "2/4", bpm = 126,
--     bass   = "1_.. f_..",        -- root, then the fifth below
--     chords = ".. x_ .. x_",      -- off-beat chords
--     kick   = "x... x...",
--     snare  = "..x. ..x.",
--     hat    = "x.",               -- a short pattern repeats to fill the bar
--   })
--
-- In every pattern "." is a rest, "_" makes the note before it one 16th
-- longer, and spaces and "|" are ignored (use them to mark the beats).
--   drums (kick, snare, hat, openhat)   x hit   X accent   o ghost note
--   chords                              x chord X accent   o soft
--   bass                                1 root  3 third  5 fifth  8 octave
--                                       (any of 1..8: steps of the chord's
--                                       scale counted from the root)
--                                       f the fifth below the root
-- "o" hits and bass notes off the beat only play at higher intensity.
--
-- The bar length comes from `meter` ("4/4", "3/4", "2/4", "6/8" ...) or, if
-- there is none, from the longest pattern. A pattern must fill the bar or
-- divide it evenly (then it repeats).
--
-- normalize() turns such a definition into the plain lists the composer
-- reads (see presets.lua); a definition already in that form passes through.
local floor, max = math.floor, math.max

local pattern = {}

local DRUMS = { "kick", "snare", "hat", "openhat" }
local NAMED = { hold = true, pulse = true, drive = true, groove = true, stab = true,
  four = true, rock = true, half = true }

local function isNotation(v)
  return type(v) == "string" and not NAMED[v]
end

local function clean(str)
  return (str:gsub("[%s|]", ""))
end

-- The pattern repeated to `steps` characters.
local function fill(str, steps, what)
  local s = clean(str)
  if #s == 0 or steps % #s ~= 0 then
    error(("%s pattern '%s' has %d steps; it must fill a bar of %d or divide it evenly"):format(what, str, #s, steps), 0)
  end
  return s:rep(steps / #s)
end

-- Calls hit(step, char, length) for every note in the pattern.
local function scan(s, what, valid, hit)
  local i = 1
  while i <= #s do
    local c = s:sub(i, i)
    if c == "_" then
      error(("%s pattern: '_' must follow a note"):format(what), 0)
    elseif c ~= "." and c ~= "-" then
      if not valid:find(c, 1, true) then
        error(("%s pattern: unknown character '%s' (use %s, '.' for a rest, '_' to hold)"):format(what, c, valid), 0)
      end
      local length = 1
      while s:sub(i + length, i + length) == "_" do length = length + 1 end
      hit(i - 1, c, length)
      i = i + length - 1
    end
    i = i + 1
  end
end

local function drumHits(str, steps, what)
  local hits = {}
  scan(fill(str, steps, what), what, "xXo", function(step, c)
    if c == "x" then
      hits[#hits + 1] = step
    elseif c == "X" then
      hits[#hits + 1] = { step, 1 }
    else
      hits[#hits + 1] = { step, 0.35, 0.5 }
    end
  end)
  return hits
end

local function chordHits(str, steps)
  local hits = {}
  scan(fill(str, steps, "chords"), "chords", "xXo", function(step, c, length)
    if c == "x" then
      hits[#hits + 1] = { step, length, 0.75 }
    elseif c == "X" then
      hits[#hits + 1] = { step, length, 0.95 }
    else
      hits[#hits + 1] = { step, length, 0.55, 0.3 }
    end
  end)
  return hits
end

local function bassHits(str, steps)
  local hits = {}
  scan(fill(str, steps, "bass"), "bass", "12345678f", function(step, c, length)
    local offset = (c == "f") and -3 or (tonumber(c) - 1)
    local onBeat = step % 4 == 0
    hits[#hits + 1] = { step, length, offset, (step == 0) and 0.95 or onBeat and 0.85 or 0.7,
      (onBeat or step % 2 == 0) and 0 or 0.2 }
  end)
  return hits
end

-- Returns a copy of a rhythm definition with notation turned into lists,
-- `meter` into `steps`, `chords` into `comp` and top-level drum patterns into
-- `drums`. Raises an error (a plain message) if a pattern is malformed.
function pattern.normalize(def)
  local out = {}
  for k, v in pairs(def) do out[k] = v end

  if out.chords ~= nil then
    if out.comp == nil then out.comp = out.chords end
    out.chords = nil
  end

  -- kick = "x...", snare = ... may be given beside or instead of drums = { }.
  local drums = out.drums
  for _, name in ipairs(DRUMS) do
    if out[name] ~= nil then
      if type(drums) ~= "table" then
        drums = {}
      elseif drums == def.drums then
        drums = {}
        for k, v in pairs(def.drums) do drums[k] = v end
      end
      drums[name] = out[name]
      out[name] = nil
    end
  end
  if type(drums) == "table" and drums == def.drums then
    drums = {}
    for k, v in pairs(def.drums) do drums[k] = v end
  end
  out.drums = drums

  local steps = out.steps
  if out.meter ~= nil then
    local n, d = tostring(out.meter):match("^(%d+)/(%d+)$")
    steps = n and (tonumber(n) * 16 / tonumber(d))
    if not steps or steps ~= floor(steps) or steps < 4 or steps > 32 then
      error(("invalid meter '%s' (use e.g. \"4/4\", \"3/4\", \"2/4\", \"6/8\")"):format(tostring(out.meter)), 0)
    end
    out.meter = nil
  end
  if not steps then
    -- No meter: the longest pattern is one bar.
    local longest = 0
    local function measure(v)
      if isNotation(v) then longest = max(longest, #clean(v)) end
    end
    measure(out.bass)
    measure(out.comp)
    if type(drums) == "table" then
      for _, name in ipairs(DRUMS) do measure(drums[name]) end
    end
    if longest > 0 then steps = longest end
  end
  out.steps = steps
  local bar = steps or 16

  if isNotation(out.bass) then out.bass = bassHits(out.bass, bar) end
  if isNotation(out.comp) then out.comp = chordHits(out.comp, bar) end
  if type(drums) == "table" then
    for _, name in ipairs(DRUMS) do
      if type(drums[name]) == "string" then drums[name] = drumHits(drums[name], bar, name) end
    end
  end
  return out
end

return pattern
