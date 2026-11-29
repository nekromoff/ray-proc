-- Soft and wide: drone, glassy pad, bells, a sine bass, long reverb.
return {
  rhythm = "float", chordSize = 4, gain = 0.6, humanize = 0.6, tempoFlex = 0.04,
  forms = { "AABA", "ABAB", "AABC" },
  delay = { beats = 1.5, feedback = 0.45, level = 0.5 },
  reverb = { size = 0.90, damp = 0.35, level = 1.0 },
  tracks = {
    { name = "drone", role = "drone", patch = "drone", octave = -1, gain = 0.8 },
    { name = "pad", role = "pad", patch = "glass", octave = 1, held = true },
    { name = "keys", role = "pad", patch = "harp", octave = 1, gain = 0.7, from = 0.25 },
    { name = "bells", role = "sparkle", patch = "bell", octave = 2, gain = 0.8, from = 0.12, density = 0.12 },
    { name = "bass", role = "bass", patch = "subbass", octave = -1, gain = 0.8, from = 0.35 },
    { name = "lead", role = "lead", patch = "softlead", octave = 1, gain = 0.9, from = 0.5,
      density = 0.3, rest = 0.35, sixteenths = false, maxDur = 12 },
    { name = "harmony", role = "harmony", patch = "softlead", octave = 1, gain = 0.55, pan = -0.3, from = 0.8 },
    { name = "perc", role = "drums", kit = { kick = "softkick", snare = "rim", hat = "shaker" }, gain = 0.8, from = 0.75 },
  },
}
