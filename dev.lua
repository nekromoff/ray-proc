-- Headless dev tools, run through LÖVE:
--   love . --test [part of a test name]
--   love . --bench
--   love . --render out.wav [seconds] [style] [mood] [intensity] [seed] [key]
local ffi = require("ffi")
local RNG = require("lib.rayproc.rng")
local theory = require("lib.rayproc.theory")
local presets = require("lib.rayproc.presets")
local util = require("lib.rayproc.util")
local Composer = require("lib.rayproc.composer")
local Engine = require("lib.rayproc.engine")

local dev = {}
local N = 1024

-- Render `seconds` of audio; returns stats, and calls sink(buf, frames) if given.
local function render(engine, seconds, sink)
  local buf = ffi.new("int16_t[?]", N * 2)
  local frames = math.floor(seconds * engine.sr)
  local peak, sumSq, clipped, hash, count = 0, 0, 0, 0, 0
  local notes, bars = 0, {}
  while frames > 0 do
    local n = math.min(N, frames)
    engine:render(buf, n)
    for i = 0, n * 2 - 1 do
      local v = buf[i]
      local a = math.abs(v)
      if a > peak then peak = a end
      if a >= 32700 then clipped = clipped + 1 end
      sumSq = sumSq + v * v
      hash = (hash * 31 + v + 32768) % 2147483647
    end
    for _, e in ipairs(engine:drain()) do
      if e.type == "note" then notes = notes + 1 elseif e.type == "bar" then bars[#bars + 1] = e end
    end
    if sink then sink(buf, n) end
    count = count + n * 2
    frames = frames - n
  end
  return { peak = peak / 32767, rms = math.sqrt(sumSq / math.max(count, 1)) / 32767,
    clipped = clipped, hash = hash, notes = notes, bars = bars }
end

local function newEngine(state, extra)
  local e = Engine.new({ noteEvents = true })
  e:command({ op = "play", state = state })
  if extra then extra(e) end
  return e
end

------------------------------------------------------------------------------
local function serialize(v)
  if type(v) ~= "table" then return tostring(v) end
  local keys = {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  local out = {}
  for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. serialize(v[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end

-- `rhythmName` (optional) chooses a rhythm; without it the style's own is used.
local function compose(styleName, moodName, seed, bars, rhythmName)
  local defs = util.loadDefs(presets)
  local c = Composer.new()
  local style = defs.styles[styleName]
  c:configure(style, defs.moods[moodName], seed, true, defs.rhythms[rhythmName or style.rhythm], rhythmName ~= nil)
  local out = {}
  for _ = 1, bars do
    out[#out + 1] = c:getBar()
    c:advance()
  end
  return out
end

local tests = {}

function tests.rng_is_deterministic_and_in_range()
  local a, b = RNG.new("x", 5), RNG.new("x", 5)
  for _ = 1, 1000 do
    local x = a:float()
    assert(x == b:float())
    assert(x >= 0 and x < 1)
  end
  assert(RNG.new("x", 5):float() ~= RNG.new("x", 6):float())
  local r = RNG.new(1)
  for _ = 1, 500 do
    local i = r:int(3, 7)
    assert(i >= 3 and i <= 7 and i == math.floor(i))
  end
end

function tests.theory_basics()
  local s = theory.scales.ionian
  assert(theory.degreeToMidi(60, s, 0) == 60)
  assert(theory.degreeToMidi(60, s, 7) == 72)
  assert(theory.degreeToMidi(60, s, -1) == 59)
  assert(theory.degreeToMidi(60, s, 9) == 76)
  assert(theory.pitchClass("F#") == 6 and theory.pitchClass("Bb") == 10 and theory.pitchClass("c") == 0)
  assert(not pcall(theory.pitchClass, "H"))
  assert(theory.nearestChordTone(1, 0, 3) == 0)
  assert(theory.nearestChordTone(10, 0, 3) == 9)
  local hits = 0
  for _, h in ipairs(theory.euclid(5, 16, 0)) do
    if h then hits = hits + 1 end
  end
  assert(hits == 5 and theory.euclid(5, 16, 0)[1])
end

function tests.composer_same_seed_same_music()
  local a = serialize(compose("synth", "happy", 42, 16))
  assert(a == serialize(compose("synth", "happy", 42, 16)))
  assert(a ~= serialize(compose("synth", "happy", 43, 16)))
  assert(a ~= serialize(compose("synth", "sad", 42, 16)))
end

function tests.composer_handles_every_style_and_mood()
  for style, sdef in pairs(presets.styles) do
    for mood in pairs(presets.moods) do
      local bars = compose(style, mood, 9, 40)
      for _, bar in ipairs(bars) do
        assert(bar.chord >= 0 and bar.chord <= 6, "chord out of range")
        -- A style that plans its own sections decides how long they are.
        assert(sdef.sections or bar.length == 4 * (presets.rhythms[sdef.rhythm].barsPerChord or 1))
        for ti in ipairs(sdef.tracks) do
          for _, n in ipairs(bar.tracks[ti]) do
            assert(n.step >= 0 and n.step < 16 and n.dur > 0 and n.lvl >= 0 and n.lvl <= 1,
              style .. "/" .. mood .. ": bad note")
            assert(n.deg or n.patch)
          end
        end
      end
    end
  end
end

local function trackOf(styleName, role)
  for ti, track in ipairs(presets.styles[styleName].tracks) do
    if track.role == role then return ti end
  end
end

function tests.composer_sections_recur()
  -- Form AABA etc: the second "A" is a variation of the first. The chords and
  -- every melody note of the first are still there; ornaments may be added.
  local bars = compose("synth", "calm", 5, 12)
  if bars[1].letter == bars[5].letter then
    local pad, lead = trackOf("synth", "pad"), trackOf("synth", "lead")
    assert(serialize(bars[1].tracks[pad]) == serialize(bars[5].tracks[pad]))
    for _, n in ipairs(bars[1].tracks[lead]) do
      local kept = false
      for _, m in ipairs(bars[5].tracks[lead]) do
        if m.step == n.step and m.deg == n.deg then kept = true end
      end
      assert(kept, "a variation must keep the notes of the original")
    end
  end
  assert(bars[1].index == 0 and bars[4].index == 3 and bars[5].index == 0)
end

-- The tune belongs to the seed: another mood or style reads the same theme.
function tests.theme_survives_mood_and_style_changes()
  local function steps(style, mood)
    local out = {}
    for _, n in ipairs(compose(style, mood, 42, 1)[1].tracks[trackOf(style, "lead")]) do out[n.step] = true end
    return out
  end
  -- happy and heroic read the melody at the same density: same rhythm.
  local happy, heroic = steps("synth", "happy"), steps("synth", "heroic")
  local count = 0
  for s = 0, 15 do
    assert(happy[s] == heroic[s], "same seed should give the same melody rhythm in another mood")
    if happy[s] then count = count + 1 end
  end
  assert(count > 0)
  -- chiptune plays a denser lead: every note of the synth version, and more.
  local chip = steps("chiptune", "happy")
  for s = 0, 15 do
    assert(not happy[s] or chip[s], "a denser reading should keep the notes of a sparser one")
  end
end

-- Sections are written to lead on: the dominant before a different section,
-- dominant then tonic where the form closes.
function tests.sections_end_with_a_turnaround_or_cadence()
  local defs = util.loadDefs(presets)
  local c = Composer.new()
  c:configure(defs.styles.chiptune, defs.moods.happy, 3, true)
  local form = c.form
  for i = 1, #form do
    c.sectionIndex = i - 1
    local letter, ending = c:place()
    local prog = c:section(letter, ending).prog
    assert(letter == form:sub(i, i))
    if i == #form then
      assert(ending == "cadence" and prog[#prog] == 0 and prog[#prog - 1] == 4)
    elseif form:sub(i + 1, i + 1) ~= letter then
      assert(ending == "turn" and prog[#prog] == 4)
    else
      assert(ending == "none")
    end
  end
  -- Moods built on a pedal never resolve.
  c:configure(defs.styles.chiptune, defs.moods.dark, 3, true)
  c.sectionIndex = #c.form - 1
  assert(select(2, c:place()) == "none")
end

------------------------------------------------------------------------------
-- Counterpoint (role "voice", planned sections: see voices.lua).

-- The notes of the voices of a bar, from the top down.
local function voicesOf(styleName, bar)
  local out = {}
  for ti, track in ipairs(presets.styles[styleName].tracks) do
    if track.role == "voice" then out[#out + 1] = bar.tracks[ti] end
  end
  return out
end

-- The fugue's voices enter one by one: the subject alone, then an answer a
-- fifth up with the same rhythm while the first voice goes on.
function tests.fugue_exposition_enters_voice_by_voice()
  local bars = compose("fugue", "happy", 7, 8)
  local sounding, entered = {}, {}
  for b, bar in ipairs(bars) do
    assert(bar.letter == "E" and bar.length == 8, "four voices, two bars each")
    local count = 0
    for v, notes in ipairs(voicesOf("fugue", bar)) do
      if #notes > 0 then
        count = count + 1
        if not entered[v] then entered[v] = { bar = b, notes = notes } end
      end
    end
    sounding[b] = count
  end
  assert(sounding[1] == 1 and sounding[2] == 1, "the subject is heard alone first")
  assert(sounding[3] == 2 and sounding[5] == 3 and sounding[7] == 4, "then one more voice every two bars")
  local order = {}
  for v = 1, 4 do
    assert(entered[v], "every voice enters")
    order[(entered[v].bar + 1) / 2] = entered[v].notes
  end
  local subject = order[1]
  for i = 2, 4 do
    local entry = order[i]
    assert(#entry == #subject, "every entry has the subject's rhythm")
    local shift = entry[1].deg - subject[1].deg
    -- Subject entries are octaves apart, answers a fifth up (or a fourth down).
    assert(shift % 7 == ((i % 2 == 0) and 4 or 0), "entry " .. i .. " is " .. shift .. " steps from the subject")
    for k, n in ipairs(entry) do
      assert(n.step == subject[k].step and n.deg - subject[k].deg == shift and n.lvl == 0)
    end
  end
end

-- The form: exposition, episodes, an entry in the dominant key, one upside
-- down, and a stretto that closes on a held tonic chord.
function tests.fugue_follows_its_form()
  local bars = compose("fugue", "heroic", 3, 37)
  local letters = {}
  for _, bar in ipairs(bars) do letters[#letters + 1] = bar.letter end
  assert(table.concat(letters) == "EEEEEEEEPPPPMMMMPPPPNNNNPPPPSSSSSSSSE", table.concat(letters))
  for _, bar in ipairs(bars) do
    assert((bar.lift or 0) == ((bar.letter == "M") and 7 or 0), "only the middle entry is in another key")
    assert(bar.chord >= 0 and bar.chord <= 6)
  end
  -- Episodes come back varied: the three in one pass are not the same bars.
  assert(serialize(bars[9].tracks) ~= serialize(bars[17].tracks))
  local last = bars[36]
  assert(last.chord == 0)
  local voices = voicesOf("fugue", last)
  for v, notes in ipairs(voices) do
    assert(#notes == 1 and notes[1].step == 0 and notes[1].dur == 16 and notes[1].deg % 7 % 2 == 0,
      "the last bar is one tonic chord")
    assert(v == 1 or notes[1].deg < voices[v - 1][1].deg, "voices do not share a note in it")
  end
  assert(voices[4][1].deg % 7 == 0, "with the tonic in the bass")
end

-- The same seed is the same fugue; the tune is the one a lead plays.
function tests.fugue_is_deterministic_and_uses_the_seeds_theme()
  local a = serialize(compose("fugue", "sad", 12, 40))
  assert(a == serialize(compose("fugue", "sad", 12, 40)))
  assert(a ~= serialize(compose("fugue", "sad", 13, 40)))
  -- The subject's head falls on steps the seed's theme has: the denser
  -- chiptune lead plays on every one of them.
  local lead = {}
  for _, n in ipairs(compose("chiptune", "happy", 42, 1)[1].tracks[trackOf("chiptune", "lead")]) do lead[n.step] = true end
  local first
  for _, notes in ipairs(voicesOf("fugue", compose("fugue", "happy", 42, 1)[1])) do
    if #notes > 0 then first = notes end
  end
  for _, n in ipairs(first) do
    assert(n.step == 0 or lead[n.step], "the subject should keep to the theme's rhythm")
  end
end

-- Counterpoint is written to sound together: on the beats, few pairs of
-- voices are a second or a seventh apart, and voices rarely cross.
function tests.voices_sound_together()
  for _, mood in ipairs({ "happy", "sad", "heroic", "calm", "mysterious", "action" }) do
    for seed = 1, 3 do
      local pairs_, clash, crossed = 0, 0, 0
      for _, bar in ipairs(compose("fugue", mood, seed, 72)) do
        local grids = {}
        for v, notes in ipairs(voicesOf("fugue", bar)) do
          local g = {}
          for _, n in ipairs(notes) do
            for s = n.step, math.min(16, n.step + n.dur) - 1 do g[s] = n.deg end
          end
          grids[v] = g
        end
        for s = 0, 12, 4 do
          for hi = 1, #grids do
            for lo = hi + 1, #grids do
              local x, y = grids[hi][s], grids[lo][s]
              if x and y then
                pairs_ = pairs_ + 1
                local up = math.abs(x - y) % 7
                if up == 1 or up == 6 then clash = clash + 1 end
                if y > x then crossed = crossed + 1 end
              end
            end
          end
        end
      end
      local where = ("%s/%d: "):format(mood, seed)
      if os.getenv("PROFILE") then print(where, pairs_, clash / pairs_, crossed / pairs_) end
      assert(pairs_ > 500, where .. "the voices should play together")
      assert(clash < pairs_ * 0.1, where .. clash .. " clashes on " .. pairs_ .. " beats")
      assert(crossed < pairs_ * 0.08, where .. crossed .. " crossings on " .. pairs_ .. " beats")
    end
  end
end

-- Low intensity leaves the subject entries; the other parts come in above it.
-- A section in another key is played there.
function tests.fugue_layers_with_intensity_and_changes_key()
  local low = render(newEngine({ style = "fugue", mood = "happy", seed = 7, intensity = 0.1, bpm = 240 }), 12)
  local high = render(newEngine({ style = "fugue", mood = "happy", seed = 7, intensity = 1, bpm = 240 }), 20)
  assert(low.notes > 20 and high.notes > low.notes * 3, ("notes: low %d, high %d"):format(low.notes, high.notes))
  local lifts = {}
  for _, bar in ipairs(high.bars) do lifts[bar.letter] = bar.lift end
  assert(lifts.E == 0 and lifts.P == 0 and lifts.M == 7, "the middle entry is a fifth up")
end

-- Voices and planned sections are open to any style: voices over a mood's
-- chord loop, a section with chords and a key of its own, a track that reads
-- another one by name.
function tests.voices_and_sections_in_a_custom_style()
  local defs = util.loadDefs(presets)
  local style = {
    name = "duo", rhythm = "laidback", forms = { "AX" },
    sections = { X = { chords = { 1, 6, 4, 5 }, lift = 3 } },
    tracks = {
      { name = "pad", role = "pad", patch = "warmpad" },
      { name = "upper", role = "voice", patch = "flute", octave = 1 },
      { name = "lower", role = "voice", patch = "guitar", octave = 0 },
      { name = "shadow", role = "harmony", patch = "flute", after = "upper" },
    },
  }
  local c = Composer.new()
  c:configure(style, defs.moods.calm, 5, true, defs.rhythms.laidback)
  local seen = {}
  for _ = 1, 8 do
    local bar = c:getBar()
    seen[bar.letter] = bar
    assert(#bar.tracks[1] > 0 or not bar.chordStart)
    assert(#bar.tracks[2] > 0 and #bar.tracks[4] == #bar.tracks[2], "the shadow follows the upper voice")
    for i, n in ipairs(bar.tracks[4]) do assert(n.deg < bar.tracks[2][i].deg) end
    c:advance()
  end
  assert(seen.A and seen.X and seen.A.lift == nil and seen.X.lift == 3)
  local first = c:section("A").bars
  assert(#first[1].tracks[3] > 0, "voices in a loop both play from the start")
  -- A planned section without voices to play it is an ordinary loop.
  local plain = { name = "plain", forms = { "E" }, sections = { E = { kind = "exposition" } },
    tracks = { { name = "pad", role = "pad", patch = "warmpad" } } }
  c:configure(plain, defs.moods.calm, 5, true, defs.rhythms.laidback)
  assert(c:getBar().length == 4 and #c:getBar().tracks[1] > 0)
end

function tests.stop_with_outro_plays_a_closing_bar()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.8, bpm = 240 })
  render(e, 1.5)
  e:command({ op = "stop", fade = 0.2, outro = true })
  assert(e.playing and not e.stopping, "the outro comes before the fade")
  local bars = render(e, 5).bars
  local closing
  for _, bar in ipairs(bars) do
    if bar.letter == "." then closing = bar end
  end
  assert(closing and closing.transition and closing.chord == 1, "expected a closing bar on the tonic")
  assert(bars[#bars] == closing, "nothing is played after the closing bar")
  assert(not e.playing and e.idle and not e.ended and e.trans == nil)
end

-- A layer that the intensity brings in waits for the bar line, and the drums
-- announce it with a fill.
function tests.layers_enter_on_the_bar_after_a_fill()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0, bpm = 120 })
  local buf = ffi.new("int16_t[?]", N * 2)
  e:render(buf, 512)
  e:drain()
  e:command({ op = "intensity", value = 1, time = 0 })
  local newBar, early, fill, late = false, 0, 0, 0
  for _ = 1, 3 * e.sr / 256 do
    e:render(buf, 256)
    for _, ev in ipairs(e:drain()) do
      if ev.type == "bar" then
        newBar = true
      elseif ev.type == "note" then
        if ev.track == "bass" or ev.track == "arp" or ev.track == "lead" then
          if newBar then late = late + 1 else early = early + 1 end
        elseif ev.track == "drums" and not newBar then
          fill = fill + 1
        end
      end
    end
  end
  assert(early == 0, "new layers must wait for the bar line")
  assert(fill == 4, "expected a 4-hit fill before the entry, got " .. fill)
  assert(late > 0, "new layers should play from the next bar")
end

function tests.engine_renders_clean_audio_for_every_style()
  for style in pairs(presets.styles) do
    local stats = render(newEngine({ style = style, mood = "happy", seed = 3, intensity = 1 }), 12)
    assert(stats.rms > 0.01, style .. ": too quiet (rms " .. stats.rms .. ")")
    assert(stats.peak <= 1, style .. ": peak out of range")
    assert(stats.clipped == 0, style .. ": " .. stats.clipped .. " clipped samples")
    assert(stats.notes > 0 and #stats.bars > 0)
  end
end

function tests.engine_is_deterministic()
  local state = { style = "chill", mood = "sad", seed = 77, intensity = 0.8 }
  assert(render(newEngine(state), 6).hash == render(newEngine(state), 6).hash)
  state.seed = 78
  local other = render(newEngine(state), 6).hash
  state.seed = 77
  assert(render(newEngine(state), 6).hash ~= other)
end

function tests.intensity_adds_layers()
  local low = render(newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.05 }), 15)
  local high = render(newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 1 }), 15)
  assert(high.notes > low.notes * 2, ("notes: low %d, high %d"):format(low.notes, high.notes))
  assert(high.rms > low.rms)
end

function tests.mood_changes_on_the_bar_and_keeps_position()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4 })
  render(e, 3)
  e:command({ op = "set", state = { mood = "dark" } })
  local bars = render(e, 8).bars
  assert(#bars >= 2)
  assert(bars[1].mood == "dark", "mood should switch at the first new bar")
  assert(bars[1].index > 1, "position in the section should be kept")
end

-- Moods must differ in what is played, not only in how fast. Tempo is pinned
-- so that any difference comes from the writing.
function tests.moods_differ_beyond_tempo()
  local function profile(style, mood)
    local e = Engine.new({ noteEvents = true })
    e:command({ op = "play", state = { style = style, mood = mood, seed = 8, intensity = 0.8, bpm = 100 } })
    local buf = ffi.new("int16_t[?]", N * 2)
    local notes, pitchSum, pitched, durSum, zc, last = 0, 0, 0, 0, 0, 0
    for _ = 1, 40 * e.sr / N do
      e:render(buf, N)
      for i = 0, N - 1 do
        local v = buf[i * 2]
        if (v >= 0) ~= (last >= 0) then zc = zc + 1 end
        last = v
      end
      for _, ev in ipairs(e:drain()) do
        if ev.type == "note" then
          notes = notes + 1
          if ev.track == "lead" or ev.track == "bells" then
            pitched, pitchSum, durSum = pitched + 1, pitchSum + ev.midi, durSum + ev.dur
          end
        end
      end
    end
    return { notes = notes, pitch = pitchSum / math.max(pitched, 1), dur = durSum / math.max(pitched, 1), zc = zc }
  end
  for _, style in ipairs({ "synth", "chiptune", "ambient", "chill" }) do
    local sad, happy, action, dark = profile(style, "sad"), profile(style, "happy"), profile(style, "action"), profile(style, "dark")
    local where = style .. ": "
    if os.getenv('PROFILE') then for _, m in ipairs({ {'sad', sad}, {'happy', happy}, {'action', action}, {'dark', dark} }) do print(('%-9s %-7s notes %4d  pitch %5.1f  dur %.2f  zc %d'):format(style, m[1], m[2].notes, m[2].pitch, m[2].dur, m[2].zc)) end end
    assert(sad.notes < happy.notes * 0.9, where .. "sad should be sparser than happy")
    assert(action.notes > sad.notes * 1.5, where .. "action should be much busier than sad")
    assert(sad.pitch < happy.pitch - 1, where .. "sad melody should sit lower than happy")
    assert(sad.dur > action.dur * 1.3, where .. "sad notes should be longer than action notes")
    assert(dark.zc < happy.zc * 0.75, where .. "dark should have less high-frequency content than happy")
  end
end

-- Chords, drone and bass that start together must not rub a semitone against
-- each other in moods that are meant to sound in tune (all but dark).
function tests.consonant_moods_have_no_semitone_clashes()
  local buf = ffi.new("int16_t[?]", N * 2)
  local sustained = { pad = true, keys = true, drone = true, bass = true }
  for _, style in ipairs({ "ambient", "chill", "synth", "chiptune" }) do
    for _, mood in ipairs({ "calm", "happy", "sad", "mysterious", "heroic", "action" }) do
      local e = Engine.new({ noteEvents = true })
      e:command({ op = "play", state = { style = style, mood = mood, seed = 8, intensity = 0.6, bpm = 160 } })
      for _ = 1, 30 * e.sr / 256 do
        e:render(buf, 256)
        local sounding = {}
        for _, ev in ipairs(e:drain()) do
          if ev.type == "note" and sustained[ev.track] then sounding[#sounding + 1] = ev.midi end
        end
        -- A minor 2nd or minor 9th (upper note 1 semitone above, in any
        -- octave) is the clash; a major 7th (11) is a normal chord interval.
        for _, lo in ipairs(sounding) do
          for _, hi in ipairs(sounding) do
            assert(not (hi > lo and (hi - lo) % 12 == 1),
              ("%s/%s: notes %d and %d clash"):format(style, mood, lo, hi))
          end
        end
      end
    end
  end
end

function tests.area_change_restarts_and_theme_recurs()
  local function firstBarNotes(e)
    local out = {}
    for _, ev in ipairs(e:drain()) do
      if ev.type == "note" then out[#out + 1] = ev.track .. ev.midi end
    end
    return table.concat(out, " ")
  end
  local buf = ffi.new("int16_t[?]", N * 2)
  local village = { style = "chiptune", mood = "heroic", key = "D", seed = 11, intensity = 0.9 }
  local e = newEngine(village)
  e:render(buf, 512)
  local first = firstBarNotes(e)
  assert(#first > 0)
  render(e, 5)
  e:command({ op = "set", state = { style = "ambient", mood = "dark", key = "C", seed = 2 }, restart = true })
  local bars = render(e, 6).bars
  assert(bars[1].style == "ambient" and bars[1].index == 1, "area should start from the top")
  e:command({ op = "set", state = village, restart = true, when = "now" })
  e:drain()
  -- The switch happens on the next 16th note; render up to it.
  local again = ""
  for _ = 1, 400 do
    e:render(buf, 128)
    again = firstBarNotes(e)
    if #again > 0 then break end
  end
  assert(again == first, "returning to an area should bring back its theme")
end

function tests.stingers_play_and_are_quantized()
  local e = newEngine({ style = "ambient", mood = "calm", seed = 1, intensity = 0 })
  render(e, 1)
  local before = e.synth.n
  e:command({ op = "trigger", name = "hit" })
  assert(e.synth.n > before, "'now' stinger should sound immediately")
  e:command({ op = "trigger", name = "success", when = "bar" })
  assert(#e.pending == 1)
  render(e, 8)
  assert(#e.pending == 0)
end

-- Intensity over `seconds`, sampled every 20 ms.
local function traceI(e, seconds)
  local out = {}
  for i = 1, math.floor(seconds / 0.02) do
    render(e, 0.02)
    out[i] = e.I
  end
  return out
end

-- A pulse swells up and comes back down: the peak is a third of the way in.
function tests.pulse_swells_up_and_back()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.2, bpm = 120 })
  render(e, 1)
  e:command({ op = "pulse", amount = 0.5, time = 2 })
  local trace = traceI(e, 3)
  local peak, at = 0, 0
  for i, v in ipairs(trace) do if v > peak then peak, at = v, i * 0.02 end end
  assert(peak > 0.65, "the swell should reach about intensity + amount, got " .. peak)
  assert(at > 0.45 and at < 0.95, "the peak should come a third of the way in, at " .. at)
  assert(trace[5] < peak - 0.15, "a swell should rise, not jump")
  assert(trace[75] < peak - 0.15 and trace[75] > 0.2, "it should be on its way back down at 1.5 s")
  assert(math.abs(trace[#trace] - 0.2) < 0.01, "and back where it was after its time")
end

-- A beat pulse throbs: up on every beat, down between, fading out.
function tests.pulse_on_the_beat_throbs()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.2, bpm = 120 })
  render(e, 1)
  e:command({ op = "pulse", amount = 0.5, time = 3, beat = true })
  local trace = traceI(e, 4)
  local rises, first, late = 0, 0, 0
  for i = 2, #trace do
    if trace[i] > trace[i - 1] + 0.05 then rises = rises + 1 end
    if i <= 25 then first = math.max(first, trace[i]) end
    if i > 100 and i <= 150 then late = math.max(late, trace[i]) end
  end
  assert(rises >= 4, "it should come back up on several beats, rose " .. rises .. " times")
  assert(first > 0.6 and late < first - 0.15, "the throb should fade out")
  assert(math.abs(trace[#trace] - 0.2) < 0.01, "and be gone after its time")
end

function tests.intensity_glides()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0 })
  render(e, 1)
  e:command({ op = "intensity", value = 1, time = 4 })
  render(e, 2)
  assert(e.intensity > 0.3 and e.intensity < 0.7, "halfway after half the time, got " .. e.intensity)
  render(e, 3)
  assert(e.intensity == 1)
end

function tests.stop_fades_out_then_idles()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4 })
  render(e, 2)
  e:command({ op = "stop", fade = 0.5 })
  render(e, 1)
  assert(e.idle and not e.playing)
  assert(render(e, 0.5).peak == 0)
  e:command({ op = "play", state = {} })
  assert(render(e, 2).rms > 0.005, "should play again after a stop")
end

function tests.bad_names_are_reported_not_fatal()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4 })
  e:drain()
  e:command({ op = "set", state = { mood = "nope" } })
  e:command({ op = "trigger", name = "nope" })
  local errors = 0
  for _, ev in ipairs(e:drain()) do
    if ev.type == "error" then errors = errors + 1 end
  end
  assert(errors == 2 and e.state.mood == "happy")
end

function tests.custom_definitions()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4 })
  e:command({ op = "define", kind = "moods", name = "spooky", def = {
    scale = "phrygianDominant", tempo = 0.7, brightness = 0.3, progressions = { { 1, 2, 1, 2 } } } })
  e:command({ op = "set", state = { mood = "spooky" }, when = "now" })
  local stats = render(e, 6)
  assert(stats.bars[#stats.bars].mood == "spooky" and stats.rms > 0.005)
end

-- A bridge is written for every track of the incoming style, on the dominant.
function tests.composer_writes_a_bridge_for_every_style_and_mood()
  local defs = util.loadDefs(presets)
  for style, sdef in pairs(defs.styles) do
    for mood, mdef in pairs(defs.moods) do
      local c = Composer.new()
      c:configure(sdef, mdef, 9, true, defs.rhythms[sdef.rhythm], false)
      for bars = 1, 4 do
        local sec = c:bridge(bars)
        assert(sec.length == bars and #sec.bars == bars and sec == c:bridge(bars))
        local count = 0
        for b, bar in ipairs(sec.bars) do
          assert(bar.chord == 4 and bar.letter == ">" and bar.index == b - 1 and bar.length == bars)
          for ti in ipairs(sdef.tracks) do
            for _, n in ipairs(bar.tracks[ti]) do
              count = count + 1
              assert(n.step >= 0 and n.step < 16 and n.dur > 0 and n.lvl >= 0 and n.lvl <= 1 and n.vel > 0 and n.vel <= 1,
                style .. "/" .. mood .. ": bad bridge note")
              assert(n.deg or n.patch)
            end
          end
        end
        assert(count > 0, style .. "/" .. mood .. ": empty bridge")
      end
    end
  end
end

-- chiptune/heroic (fast) to ambient/sad (slow) through a two-bar bridge: the
-- bridge is played by the outgoing style in the new key and mood, the tempo
-- moves across it, and the new piece then starts from the top at its own tempo.
function tests.bridge_leads_into_the_new_music()
  local function run()
    local e = newEngine({ style = "chiptune", mood = "heroic", seed = 5, key = "C", intensity = 0.9 })
    local before = render(e, 4)
    e:command({ op = "set", state = { style = "ambient", mood = "sad", key = "D", seed = 3 },
      restart = true, transition = "bridge", bars = 2 })
    local after = render(e, 40)
    return e, before, after
  end
  local e, before, after = run()
  local fast = before.bars[#before.bars].bpm
  local bridge, first = {}, nil
  for _, bar in ipairs(after.bars) do
    if bar.transition then
      assert(not first, "bridge bars must come before the new music")
      bridge[#bridge + 1] = bar
    elseif bar.style == "ambient" and not first then
      first = bar
    end
  end
  assert(#bridge == 2, "expected 2 bridge bars, got " .. #bridge)
  for i, bar in ipairs(bridge) do
    assert(bar.style == "chiptune" and bar.mood == "sad" and bar.key == "D")
    assert(bar.letter == ">" and bar.index == i and bar.length == 2 and bar.chord == 5)
  end
  local slow = 68 * 0.66
  assert(first and first.letter == "A" and first.index == 1 and first.transition == false)
  assert(bridge[1].bpm <= fast and bridge[1].bpm > bridge[2].bpm and bridge[2].bpm > first.bpm,
    "tempo should fall across the bridge")
  assert(math.abs(first.bpm - slow) < slow * 0.06, "new music should start at its own tempo, got " .. first.bpm)
  assert(bridge[1].intensity < bridge[2].intensity and bridge[2].intensity < first.intensity,
    "the bridge should build")
  assert(e.trans == nil and not e.leaving)
  assert(after.rms > 0.003 and after.clipped == 0)
  local _, _, again = run()
  assert(again.hash == after.hash, "bridge must be deterministic")
end

-- A style change with a bridge keeps the place in the form; without a
-- transition the change is the plain cut it always was.
function tests.bridge_on_style_change_keeps_position()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, bpm = 240 })
  local before = render(e, 2.2) -- into bar 3
  e:command({ op = "set", state = { style = "chiptune" }, transition = "bridge" })
  local bars = render(e, 4).bars
  local last = before.bars[#before.bars]
  assert(bars[1].transition and bars[1].style == "synth" and bars[1].bar == last.bar + 1)
  assert(not bars[2].transition and bars[2].style == "chiptune")
  assert(bars[2].index == last.index + 1 and bars[2].letter == last.letter)

  e = newEngine({ style = "synth", mood = "happy", seed = 4, bpm = 240 })
  render(e, 2.2)
  e:command({ op = "set", state = { style = "chiptune" } })
  for _, bar in ipairs(render(e, 4).bars) do assert(bar.transition == false) end
end

function tests.changes_can_wait_for_the_phrase_or_section()
  for when, expected in pairs({ phrase = 5, section = 9 }) do
    -- chiptune sections are 4 bars, ambient ones 8.
    local e = newEngine({ style = (when == "phrase") and "chiptune" or "ambient", mood = "happy", seed = 2, bpm = 480 })
    render(e, 0.6) -- bar 2
    e:command({ op = "set", state = { mood = "sad" }, when = when })
    local seen
    for _, bar in ipairs(render(e, 6).bars) do
      if bar.mood == "sad" and not seen then seen = bar.bar end
    end
    assert(seen == expected, when .. ": changed at bar " .. tostring(seen) .. ", expected " .. expected)
  end
end

function tests.unknown_transition_is_reported()
  local e = newEngine({ style = "synth", mood = "happy" })
  e:drain()
  e:command({ op = "set", state = { mood = "sad" }, transition = "wipe" })
  local events = e:drain()
  assert(#events == 1 and events[1].type == "error" and #e.pending == 0)
end

-- Every rhythm can be played by every style in every mood, and keeps its
-- notes inside its bar (12 steps in 3/4).
function tests.composer_handles_every_rhythm()
  local defs = util.loadDefs(presets)
  for rhythm, rdef in pairs(defs.rhythms) do
    local steps = rdef.steps or 16
    for style, sdef in pairs(defs.styles) do
      for mood, mdef in pairs(defs.moods) do
        local where = rhythm .. "/" .. style .. "/" .. mood
        local count = 0
        for _, bar in ipairs(compose(style, mood, 9, 20, rhythm)) do
          for ti in ipairs(sdef.tracks) do
            for _, n in ipairs(bar.tracks[ti]) do
              count = count + 1
              assert(n.step >= 0 and n.step < steps and n.step == math.floor(n.step), where .. ": note outside the bar")
              assert(n.dur > 0 and n.lvl >= 0 and n.lvl <= 1 and (n.deg or n.patch), where .. ": bad note")
            end
          end
        end
        assert(count > 0, where .. ": nothing to play")
        local c = Composer.new()
        c:configure(sdef, mdef, 9, true, defs.rhythms[rhythm], true)
        for _, sec in ipairs({ c:bridge(2), c:outro() }) do
          for _, bar in ipairs(sec.bars) do
            for ti in ipairs(sdef.tracks) do
              for _, n in ipairs(bar.tracks[ti]) do
                assert(n.step >= 0 and n.step < steps and n.dur > 0, where .. ": bad bridge or outro note")
              end
            end
          end
        end
      end
    end
  end
end

-- A waltz has three beats to the bar, whoever plays it; a tango is the same
-- band in another groove; false gives the style its own rhythm back.
function tests.rhythm_changes_meter_and_groove()
  local function run(state)
    local e = Engine.new({ noteEvents = true })
    e:command({ op = "play", state = state })
    local buf = ffi.new("int16_t[?]", N * 2)
    local beats, bars, notes, sig = 0, {}, 0, {}
    for _ = 1, 8 * e.sr / N do
      e:render(buf, N)
      for _, ev in ipairs(e:drain()) do
        if ev.type == "beat" then beats = math.max(beats, ev.beat)
        elseif ev.type == "bar" then bars[#bars + 1] = ev
        elseif ev.type == "note" then
          notes = notes + 1
          if #bars == 1 then sig[#sig + 1] = ev.track end
        elseif ev.type == "error" then error(ev.message) end
      end
    end
    return { beats = beats, bars = bars, notes = notes, sig = table.concat(sig, " ") }
  end
  for _, style in ipairs({ "ambient", "chill", "synth", "chiptune" }) do
    local base = { style = style, mood = "happy", seed = 6, intensity = 1 }
    local own = run(base)
    assert(own.beats == 4 and own.bars[1].rhythm == presets.styles[style].rhythm and own.bars[1].beats == 4)
    base.rhythm = "waltz"
    local waltz = run(base)
    assert(waltz.beats == 3 and waltz.bars[1].rhythm == "waltz" and waltz.bars[1].beats == 3, style .. ": waltz should be in 3")
    assert(waltz.notes > 0 and #waltz.bars > #own.bars * 0.5)
    base.rhythm = "tango"
    local tango = run(base)
    assert(tango.beats == 4 and tango.sig ~= own.sig, style .. ": tango should not sound like the style's own rhythm")
  end

  -- A change of rhythm while playing: through a bridge, then in the new meter.
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.8 })
  render(e, 3)
  e:command({ op = "set", state = { rhythm = "waltz" }, transition = "bridge" })
  local bars = render(e, 12).bars
  local last = bars[#bars]
  assert(last.rhythm == "waltz" and last.beats == 3 and not last.transition)
  e:command({ op = "set", state = { rhythm = false } })
  bars = render(e, 8).bars
  assert(bars[#bars].rhythm == "dance" and bars[#bars].beats == 4)
  e:drain()
  e:command({ op = "set", state = { rhythm = "nosuchrhythm" } })
  assert(e:drain()[1].type == "error")
end

-- Rhythm notation: one character per 16th note.
function tests.rhythm_notation()
  local pattern = require("lib.rayproc.pattern")
  local r = pattern.normalize({ meter = "3/4", bpm = 150,
    bass = "1___ .... 5_..", chords = ".... x_.. X_.o", kick = "x...", snare = ".... x... o...", hat = "x." })
  assert(r.steps == 12 and r.meter == nil and r.chords == nil and r.kick == nil and r.bpm == 150)
  assert(serialize(r.bass) == serialize({ { 0, 4, 0, 0.95, 0 }, { 8, 2, 4, 0.85, 0 } }))
  assert(serialize(r.comp) == serialize({ { 4, 2, 0.75 }, { 8, 2, 0.95 }, { 11, 1, 0.55, 0.3 } }))
  assert(serialize(r.drums.kick) == serialize({ 0, 4, 8 }), "a short pattern repeats to fill the bar")
  assert(serialize(r.drums.snare) == serialize({ 4, { 8, 0.35, 0.5 } }))
  assert(#r.drums.hat == 6)
  -- Without a meter the longest pattern is the bar; names and lists pass through.
  local p = pattern.normalize({ bass = "1_.. f_..", drums = "rock", comp = "hold" })
  assert(p.steps == 8 and p.drums == "rock" and p.comp == "hold" and p.bass[2][3] == -3)
  local lists = pattern.normalize({ bass = { { 0, 4, 0 } }, drums = { kick = { 0, 8 } } })
  assert(lists.steps == nil and lists.bass[1][2] == 4 and lists.drums.kick[2] == 8)
  -- Mistakes are reported, not played.
  assert(not pcall(pattern.normalize, { meter = "3/4", kick = "x...x" }))
  assert(not pcall(pattern.normalize, { bass = "1_q." }))
  assert(not pcall(pattern.normalize, { chords = "_x.." }))
  assert(not pcall(pattern.normalize, { meter = "five" }))
  -- Through the engine: a rhythm defined in notation plays in its meter.
  local e = newEngine({ style = "chiptune", mood = "happy", seed = 2, intensity = 1 })
  e:command({ op = "define", kind = "rhythms", name = "mazurka", def = { meter = "3/4", bpm = 150,
    bass = "1_.. .... 5_..", chords = ".... x_.. x_..", kick = "x...", snare = ".... .... x..." } })
  e:command({ op = "set", state = { rhythm = "mazurka" }, when = "now" })
  local stats = render(e, 4)
  local last = stats.bars[#stats.bars]
  assert(last.rhythm == "mazurka" and last.beats == 3 and stats.notes > 0)
  e:command({ op = "define", kind = "rhythms", name = "broken", def = { kick = "x..y" } })
  local errors = 0
  for _, ev in ipairs(e:drain()) do
    if ev.type == "error" then errors = errors + 1 end
  end
  assert(errors == 1 and e.defs.rhythms.broken == nil)
end

-- A piece written down as text comes back as the same state.
function tests.export_and_parse_round_trip()
  local music = require("lib.rayproc")
  local state = { style = "chill", rhythm = "waltz", mood = "sad", key = "F#", seed = 77, intensity = 0.45 }
  local text = music.export(state)
  assert(text == "style=chill, rhythm=waltz, mood=sad, key=F#, seed=77, intensity=0.45", text)
  local back = music.parse(text)
  for k, v in pairs(state) do assert(back[k] == v, k) end
  assert(back.bpm == false)
  -- No rhythm written down means the style's own; a text seed stays text.
  local plain = music.parse("style=synth; mood=happy; seed=forest")
  assert(plain.rhythm == false and plain.seed == "forest" and plain.key == nil)
  assert(music.export({ style = "synth", rhythm = false, intensity = 1 }) == "style=synth, intensity=1")
  assert(not pcall(music.parse, "hello"))
  assert(not pcall(music.parse, "style=polka"))
  assert(not pcall(music.parse, "style=synth, intensity=loud"))
end

-- A fanfare takes the band over for its bars, then the music carries on from
-- where it was (or from the top, or stops, as the stinger says).
function tests.fanfare_takes_over_and_hands_back()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.3, bpm = 240 })
  local before = render(e, 1.5).bars
  local last = before[#before]
  e:command({ op = "trigger", name = "victory" })
  assert(#e.pending == 1, "a fanfare waits for the bar line")
  local bars = render(e, 7).bars
  local n = 0
  while bars[n + 1] and bars[n + 1].letter == "!" do n = n + 1 end
  assert(n >= 2 and n <= 4 and bars[1].transition and bars[n].chord == 1, "a fanfare should end on the tonic")
  assert(bars[1].intensity == 1, "everyone plays a fanfare")
  local after = bars[n + 1]
  assert(after.letter ~= "!" and not after.transition and after.intensity < 0.5)
  assert(after.index == last.index % last.length + 1 and e.trans == nil, "the music should carry on")

  e:command({ op = "define", kind = "stingers", name = "gameover",
    def = { bars = 1, chords = { 1 }, melody = "fall", slow = 0.5, after = "stop", fade = 0.2 } })
  e:command({ op = "trigger", name = "gameover" })
  bars = render(e, 6).bars
  assert(bars[#bars].letter == "!" and not e.playing, "after = stop should end the music")

  e = newEngine({ style = "chiptune", mood = "heroic", seed = 2, bpm = 240 })
  render(e, 2.5)
  e:command({ op = "define", kind = "stingers", name = "again", def = { bars = 1, after = "restart" } })
  e:command({ op = "trigger", name = "again" })
  bars = render(e, 4).bars
  for i, bar in ipairs(bars) do
    if bar.letter == "!" then
      assert(bars[i + 1].letter == "A" and bars[i + 1].index == 1, "after = restart should start from the top")
    end
  end
end

-- Victory and defeat differ from seed to seed, but each seed always gives the
-- same one; vary = false pins the phrase.
function tests.fanfares_vary_with_the_seed()
  local defs = util.loadDefs(presets)
  local function fanfare(name, seed, def)
    local c = Composer.new()
    local style = defs.styles.synth
    c:configure(style, defs.moods.happy, seed, true, defs.rhythms[style.rhythm], false)
    return serialize(c:fanfare(def or defs.stingers[name]))
  end
  for _, name in ipairs({ "victory", "defeat" }) do
    local seen, count = {}, 0
    for seed = 1, 12 do
      local f = fanfare(name, seed)
      assert(f == fanfare(name, seed), name .. " should be the same for the same seed")
      if not seen[f] then seen[f], count = true, count + 1 end
    end
    assert(count >= 4, name .. " should vary with the seed (" .. count .. " different)")
  end
  local fixed = { name = "fixed", chords = { { 5, 1 }, { 4, 1 } }, vary = false }
  assert(fanfare(nil, 1, fixed) == fanfare(nil, 2, fixed), "vary = false should not depend on the seed")
end

-- Between bars the engine reports the intensity as it moves, so a display can
-- show a throb rise and fall within the bar.
function tests.intensity_is_reported_between_bars()
  local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.2, bpm = 120 })
  render(e, 1)
  e:command({ op = "pulse", amount = 0.5, time = 2, beat = true })
  local buf = ffi.new("int16_t[?]", N * 2)
  local values, low, high = 0, 1, 0
  for _ = 1, 2 * e.sr / N do
    e:render(buf, N)
    for _, ev in ipairs(e:drain()) do
      if ev.type == "intensity" then
        values = values + 1
        low, high = math.min(low, ev.value), math.max(high, ev.value)
      end
    end
  end
  assert(values >= 8, "intensity should be reported step by step, got " .. values)
  assert(high - low > 0.2, "the reports should show the throb going up and down")
end

-- An instrument can be heard on its own, also while nothing plays.
function tests.audition_plays_a_patch_on_its_own()
  local e = Engine.new({})
  assert(render(e, 0.2).peak == 0 and e.idle)
  e:command({ op = "audition", patch = "bell", what = "scale" })
  assert(not e.idle, "an audition should wake the engine")
  assert(render(e, 1).rms > 0.002, "the scale should sound")
  render(e, 8)
  assert(e.idle and render(e, 0.2).peak == 0, "and then go quiet")
  e:command({ op = "audition", patch = "nosuchpatch" })
  local events = e:drain()
  assert(events[1] and events[1].type == "error")
end

-- Short stingers vary with the seed, the same way every time for one seed.
function tests.stingers_vary_with_the_seed()
  local defs = util.loadDefs(presets)
  local function variant(name, seed, def)
    local e = newEngine({ style = "synth", mood = "happy", seed = seed })
    return serialize(e:stingerVariant(def or defs.stingers[name]))
  end
  for _, name in ipairs({ "success", "fail", "discover" }) do
    local seen, count = {}, 0
    for seed = 1, 20 do
      local v = variant(name, seed)
      assert(v == variant(name, seed), name .. " should be the same for the same seed")
      if not seen[v] then seen[v], count = true, count + 1 end
    end
    assert(count >= 3, name .. " should vary with the seed (" .. count .. " ways)")
  end
  local fixed = util.deepcopy(defs.stingers.success)
  fixed.vary = false
  assert(variant(nil, 1, fixed) == variant(nil, 2, fixed) and variant(nil, 3, fixed) == serialize(
    { shift = 0, octave = 0, pace = 1, grace = false }), "vary = false should play it as written")
  -- One that is played: still sounds, still in tune with the chord.
  local e = newEngine({ style = "synth", mood = "happy", seed = 5, intensity = 0.3 })
  render(e, 1)
  e:command({ op = "trigger", name = "success", when = "now" })
  assert(render(e, 1).rms > 0.005)
end

-- A style with `lift` plays the last section of its form higher, and the
-- next pass starts in the key again; a style without it never lifts.
function tests.key_lift_in_the_last_section()
  local function lifts(style)
    local e = newEngine({ style = style, mood = "happy", seed = 4, intensity = 0.6, bpm = 480 })
    local bars = render(e, 60).bars
    local out = {}
    for i, bar in ipairs(bars) do out[i] = bar.transition and -1 or bar.lift end
    return out, #e.composer.form
  end
  local synth = lifts("synth")
  local first, last
  for i, l in ipairs(synth) do
    if l == 2 then first = first or i; last = i end
  end
  assert(first and first > 1, "synth should lift somewhere after the start")
  assert(synth[first - 1] == 0, "the bar before the lift is in the key")
  local after
  for i = last + 1, #synth do if synth[i] == 0 then after = i break end end
  assert(after, "the music should come back to the key after the lifted section")
  for _, l in ipairs((lifts("chill"))) do assert(l <= 0, "chill has no lift") end
end

-- stop with hold keeps the last chord for that long before the fade.
function tests.stop_can_hold_a_fermata()
  local function stopTime(hold)
    local e = newEngine({ style = "synth", mood = "happy", seed = 4, intensity = 0.6, bpm = 240 })
    render(e, 2)
    e:command({ op = "stop", fade = 0.2, outro = true, hold = hold, slow = 0.5 })
    local t = 0
    while e.playing and t < 20 do
      render(e, 0.05)
      t = t + 0.05
    end
    assert(not e.playing, "the music should stop")
    return t
  end
  local plain, held = stopTime(0), stopTime(1.5)
  assert(math.abs(held - plain - 1.5) < 0.3, ("hold = 1.5 should add 1.5 s, got %.2f"):format(held - plain))
end

-- The balance travels with an exported piece.
function tests.export_and_parse_carry_the_mix()
  local music = require("lib.rayproc")
  local line = music.export({ style = "chill", seed = 3, mix = { drums = 0.6, lead = 1, bass = 0.5 } })
  assert(line == "style=chill, seed=3, mix=bass:0.5 drums:0.6", line)
  local state = music.parse(line)
  assert(state.style == "chill" and state.mix.bass == 0.5 and state.mix.drums == 0.6 and state.mix.lead == nil)
  assert(not pcall(music.parse, "style=chill, mix=drums"), "a mix without volumes should be an error")
  assert(music.parse("style=chill").mix == nil, "no mix in the line, none in the state")
end

-- At steady intensity every note announced for a bar (the last batch, at its
-- start) is played in it, and nothing else; the bar after is announced ahead.
function tests.upcoming_notes_are_the_ones_played()
  local e = newEngine({ style = "chill", mood = "happy", seed = 2, intensity = 0.7 })
  local announced, played, bar, ahead = {}, {}, 0, false
  local buf = ffi.new("int16_t[?]", N * 2)
  for _ = 1, math.floor(10 * e.sr / N) do
    e:render(buf, N)
    for _, ev in ipairs(e:drain()) do
      if ev.type == "bar" then bar = ev.bar
      elseif ev.type == "upcoming" then
        if ev.bar > bar then ahead = true end
        if ev.first then announced[ev.bar] = 0 end
        if not ev.clear then announced[ev.bar] = announced[ev.bar] + 1 end
      elseif ev.type == "note" then played[bar] = (played[bar] or 0) + 1 end
    end
  end
  assert(bar >= 4, "should have played a few bars")
  assert(ahead, "the next bar should be announced ahead")
  for b = 2, bar - 1 do
    assert(announced[b] and announced[b] == played[b],
      ("bar %d: %s announced, %s played"):format(b, tostring(announced[b]), tostring(played[b])))
  end
end

-- A track can play another instrument; the swap is kept per style and
-- travels with an exported piece.
function tests.instruments_can_be_swapped()
  local music = require("lib.rayproc")
  local line = music.export({ style = "chill", instruments = { keys = "warmpad", ["drums.kick"] = "timpani" } })
  assert(line == "style=chill, instruments=drums.kick:timpani keys:warmpad", line)
  local state = music.parse(line)
  assert(state.instruments.keys == "warmpad" and state.instruments["drums.kick"] == "timpani")
  assert(not pcall(music.parse, "style=chill, instruments=keys:nosuchpatch"), "an unknown patch should be an error")

  -- The engine plays the swapped patch on the next notes.
  local function patchesOf(swaps)
    local e = newEngine({ style = "chill", mood = "happy", seed = 2, intensity = 1 })
    if swaps then e:command({ op = "instruments", style = "chill", values = swaps }) end
    local used = {}
    local noteOn = e.synth.noteOn
    e.synth.noteOn = function(self, patch, ...)
      used[patch.name] = true
      return noteOn(self, patch, ...)
    end
    render(e, 6)
    return used
  end
  local own, swapped = patchesOf(nil), patchesOf({ keys = "warmpad", ["drums.kick"] = "timpani" })
  assert(own.epiano and own.softkick and not own.warmpad, "chill plays its own instruments")
  assert(swapped.warmpad and swapped.timpani and not swapped.epiano and not swapped.softkick,
    "the swapped instruments play instead")
end

-- The folders hold exactly what presets loaded, and comparing them as reload
-- does finds nothing changed (so a reload with no edits redefines nothing).
function tests.definition_folders_load_and_compare_equal()
  local loader = require("lib.rayproc.loader")
  local pattern = require("lib.rayproc.pattern")
  local defs = util.loadDefs(presets)
  local folders = { patches = "instruments", styles = "styles", rhythms = "rhythms", moods = "moods", stingers = "stingers" }
  for kind, folder in pairs(folders) do
    local found, errors = loader("lib.rayproc", folder, true)
    assert(#errors == 0, folder .. ": " .. tostring(errors[1]))
    local n = 0
    for name, def in pairs(found) do
      n = n + 1
      if kind == "rhythms" then def = pattern.normalize(def) end
      assert(util.equal(def, defs[kind][name], "name"), folder .. "/" .. name .. " should compare equal")
    end
    for _ in pairs(defs[kind]) do n = n - 1 end
    assert(n == 0, folder .. " and presets should hold the same names")
  end
  assert(not util.equal({ a = 1 }, { a = 2 }) and not util.equal({ a = 1 }, { a = 1, b = 2 }))
  -- Every patch a style or stinger names exists.
  for name, style in pairs(defs.styles) do
    for _, track in ipairs(style.tracks) do
      if track.patch then assert(defs.patches[track.patch], name .. " uses unknown patch " .. track.patch) end
      for _, patch in pairs(track.kit or {}) do assert(defs.patches[patch], name .. " uses unknown patch " .. patch) end
    end
  end
  for name, def in pairs(defs.stingers) do
    if def.patch then assert(defs.patches[def.patch], name .. " uses unknown patch " .. def.patch) end
  end
end

-- The defaults live in one place.
function tests.engine_starts_from_the_defaults()
  local e = Engine.new({})
  for _, k in ipairs({ "style", "rhythm", "mood", "key", "seed", "bpm" }) do
    assert(e.state[k] == Engine.DEFAULTS[k], k)
  end
  assert(e.intensity == Engine.DEFAULTS.intensity)
end

-- A harmony voice shadows the melody: same rhythm, always below it.
function tests.harmony_follows_the_melody()
  for style in pairs(presets.styles) do
    local lead, harmony = trackOf(style, "lead"), trackOf(style, "harmony")
    -- A style of counterpoint voices has no melody with a shadow.
    local voices = trackOf(style, "voice") and not lead
    assert(voices or (lead and harmony), style .. " should have a melody and a second voice")
    for _, mood in ipairs(voices and {} or { "happy", "sad", "dark" }) do
      for _, bar in ipairs(compose(style, mood, 12, 16)) do
        local a, b = bar.tracks[lead], bar.tracks[harmony]
        assert(#a == #b)
        for i, n in ipairs(a) do
          assert(b[i].step == n.step and b[i].dur == n.dur and b[i].deg < n.deg and n.deg - b[i].deg <= 6,
            style .. "/" .. mood .. ": harmony should sit just under the melody")
        end
      end
    end
  end
end

-- An intro comes before the piece and leaves it starting from the top.
function tests.intro_comes_before_the_piece()
  local e = Engine.new({ noteEvents = true })
  e:command({ op = "play", state = { style = "synth", mood = "happy", seed = 4, intensity = 0.9, bpm = 240 }, intro = 2 })
  local stats = render(e, 5)
  local bars = stats.bars
  assert(bars[1].letter == "<" and bars[2].letter == "<" and bars[1].transition and bars[1].index == 1 and bars[2].index == 2)
  assert(bars[3].letter == "A" and bars[3].index == 1 and not bars[3].transition and e.trans == nil)
  assert(stats.notes > 0 and stats.clipped == 0)
  -- Without the option there is none.
  assert(render(newEngine({ style = "synth", mood = "happy", seed = 4 }), 1).bars[1].letter == "A")
end

-- Every second time through the form the section before the last has no
-- drums until its closing fill.
function tests.breakdown_drops_the_drums()
  local defs = util.loadDefs(presets)
  local style = defs.styles.chiptune
  local c = Composer.new()
  c:configure(style, defs.moods.happy, 3, true, defs.rhythms[style.rhythm], false)
  local n, drums = #c.form, trackOf("chiptune", "drums")
  local found = 0
  for idx = 0, 4 * n - 1 do
    c.sectionIndex = idx
    local letter, ending, variant, breakdown = c:place()
    local expected = n >= 3 and idx % n == n - 2 and math.floor(idx / n) % 2 == 1
    assert(breakdown == expected)
    local sec = c:section(letter, ending, variant, breakdown)
    if breakdown then
      found = found + 1
      for b, bar in ipairs(sec.bars) do
        assert(bar.breakdown)
        for _, note in ipairs(bar.tracks[drums]) do
          assert(b == sec.length and note.step >= 12, "drums should be out until the closing fill")
        end
      end
      assert(#sec.bars[sec.length].tracks[drums] > 0, "the fill should bring the drums back")
    else
      assert(#sec.bars[1].tracks[drums] > 0 and not sec.bars[1].breakdown)
    end
  end
  assert(found == 2)
end

-- `only` (optional) runs just the tests whose name contains it.
function dev.test(only)
  local names = {}
  for name in pairs(tests) do
    if not only or name:find(only, 1, true) then names[#names + 1] = name end
  end
  table.sort(names)
  local failed = 0
  for _, name in ipairs(names) do
    local ok, err = xpcall(tests[name], debug.traceback)
    print((ok and "ok    " or "FAIL  ") .. name)
    if not ok then
      failed = failed + 1
      print(err)
    end
  end
  print(("%d tests, %d failed"):format(#names, failed))
  return failed == 0
end

------------------------------------------------------------------------------
function dev.bench()
  require("love.timer")
  local buf = ffi.new("int16_t[?]", N * 2)
  local seconds = 60
  print(("%-10s %10s %8s %8s %8s"):format("style", "x realtime", "peak", "rms", "voices"))
  for _, style in ipairs({ "ambient", "chill", "synth", "chiptune" }) do
    local state = { style = style, mood = "happy", seed = 3, intensity = 1 }
    local e = newEngine(state)
    local maxVoices = 0
    local t = love.timer.getTime()
    for _ = 1, seconds * e.sr / N do
      e:render(buf, N)
      if e.synth.n > maxVoices then maxVoices = e.synth.n end
    end
    t = love.timer.getTime() - t
    local stats = render(newEngine(state), 20)
    print(("%-10s %10.0f %8.2f %8.3f %8d"):format(style, seconds / t, stats.peak, stats.rms, maxVoices))
  end
  return true
end

------------------------------------------------------------------------------
local function u32(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256) end
local function u16(n) return string.char(n % 256, math.floor(n / 256) % 256) end

function dev.render(args)
  local path = args[2]
  if not path then
    print("usage: love . --render out.wav [seconds] [style] [mood] [intensity] [seed] [key]")
    return false
  end
  local seconds = tonumber(args[3]) or 30
  local state = { style = args[4] or "synth", mood = args[5] or "happy",
    intensity = tonumber(args[6]) or 0.8, seed = tonumber(args[7]) or args[7] or 1, key = args[8] or "C" }
  local e = Engine.new()
  e:command({ op = "play", state = state })
  local err = e:drain()[1]
  if err and err.type == "error" then
    print("error: " .. err.message)
    return false
  end
  local f = assert(io.open(path, "wb"))
  local bytes = math.floor(seconds * e.sr) * 4
  f:write("RIFF", u32(36 + bytes), "WAVE", "fmt ", u32(16), u16(1), u16(2), u32(e.sr), u32(e.sr * 4), u16(4), u16(16), "data", u32(bytes))
  local stats = render(e, seconds, function(buf, n) f:write(ffi.string(buf, n * 4)) end)
  f:close()
  print(("wrote %s: %ds %s/%s intensity %.2f seed %s key %s - peak %.2f rms %.3f"):format(
    path, seconds, state.style, state.mood, state.intensity, tostring(state.seed), state.key, stats.peak, stats.rms))
  return true
end

function dev.run(args)
  local mode = args[1]
  if mode == "--test" then return dev.test(args[2]) end
  if mode == "--bench" then return dev.bench() end
  if mode == "--render" then return dev.render(args) end
end

return dev
