-- Scales, degrees and chords. Everything the composer writes is in "degree
-- space": an integer scale degree, 0 = tonic, 7 = tonic an octave up, -1 = the
-- note below the tonic. Notes only become pitches at play time, so a change of
-- key or scale re-colours existing material without regenerating it.
local floor = math.floor

local theory = {}

theory.scales = {
  ionian           = { 0, 2, 4, 5, 7, 9, 11 },
  dorian           = { 0, 2, 3, 5, 7, 9, 10 },
  phrygian         = { 0, 1, 3, 5, 7, 8, 10 },
  lydian           = { 0, 2, 4, 6, 7, 9, 11 },
  mixolydian       = { 0, 2, 4, 5, 7, 9, 10 },
  aeolian          = { 0, 2, 3, 5, 7, 8, 10 },
  harmonicMinor    = { 0, 2, 3, 5, 7, 8, 11 },
  locrian          = { 0, 1, 3, 5, 6, 8, 10 },
  phrygianDominant = { 0, 1, 4, 5, 7, 8, 10 },
}
theory.scales.major = theory.scales.ionian
theory.scales.minor = theory.scales.aeolian

local LETTERS = { C = 0, D = 2, E = 4, F = 5, G = 7, A = 9, B = 11 }

-- "C", "F#", "Bb" or a number -> pitch class 0..11.
function theory.pitchClass(key)
  if type(key) == "number" then return floor(key) % 12 end
  local letter, accidental = tostring(key):match("^([A-Ga-g])([#b]?)$")
  if not letter then error("rayproc: invalid key '" .. tostring(key) .. "'", 0) end
  local pc = LETTERS[letter:upper()]
  if accidental == "#" then pc = pc + 1 elseif accidental == "b" then pc = pc - 1 end
  return pc % 12
end

function theory.degreeToMidi(tonic, scale, degree)
  local octave = floor(degree / 7)
  return tonic + 12 * octave + scale[degree - 7 * octave + 1]
end

function theory.midiToFreq(midi)
  return 440 * 2 ^ ((midi - 69) / 12)
end

-- Is `degree` a tone of the chord built in thirds on `root` (size 3 or 4)?
function theory.isChordTone(degree, root, size)
  local d = (degree - root) % 7
  return d == 0 or d == 2 or d == 4 or (size == 4 and d == 6)
end

-- Closest chord tone to `degree`, preferring the lower one on a tie.
function theory.nearestChordTone(degree, root, size)
  for offset = 0, 3 do
    if theory.isChordTone(degree - offset, root, size) then return degree - offset end
    if theory.isChordTone(degree + offset, root, size) then return degree + offset end
  end
  return degree
end

-- Euclidean rhythm: k hits spread as evenly as possible over n steps.
-- Returns an array of n booleans; step 1 is always a hit when rotation is 0.
function theory.euclid(k, n, rotation)
  local pattern = {}
  for i = 0, n - 1 do
    pattern[i + 1] = ((i + (rotation or 0)) * k) % n < k
  end
  return pattern
end

return theory
