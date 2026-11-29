-- A small lounge band: electric piano, sine bass, soft kit, bell melody.
return {
  rhythm = "laidback", chordSize = 4, humanize = 0.8,
  forms = { "AABA", "AABB" },
  delay = { beats = 0.75, feedback = 0.30, level = 0.25 },
  reverb = { size = 0.65, damp = 0.4, level = 0.5 },
  tracks = {
    { name = "keys", role = "pad", patch = "epiano", octave = 1, stabDur = 5 },
    { name = "bass", role = "bass", patch = "subbass", octave = -1, from = 0.2 },
    { name = "drums", role = "drums", kit = { kick = "softkick", snare = "rim", hat = "hat" }, gain = 0.9, from = 0.35 },
    { name = "bells", role = "lead", patch = "bell", octave = 2, gain = 0.9, from = 0.55, density = 0.35, rest = 0.25 },
    { name = "harmony", role = "harmony", patch = "softlead", octave = 2, gain = 0.45, pan = -0.3, from = 0.8 },
  },
}
