-- A campfire band: strummed and picked guitar, upright bass, flute, soft kit.
return {
  rhythm = "folk", chordSize = 3, humanize = 0.9,
  forms = { "AABA", "AABB", "ABAB" },
  delay = { beats = 0.75, feedback = 0.2, level = 0.12 },
  reverb = { size = 0.55, damp = 0.45, level = 0.4 },
  tracks = {
    { name = "keys", role = "pad", patch = "guitar", octave = 1, stabDur = 4 },
    { name = "bass", role = "bass", patch = "uprightbass", octave = -1, from = 0.15 },
    { name = "arp", role = "arp", patch = "guitar", octave = 1, rate = 2, span = 2, gain = 0.7, pan = 0.3, from = 0.3 },
    { name = "drums", role = "drums", kit = { kick = "softkick", snare = "rim", hat = "shaker" }, gain = 0.8, from = 0.4 },
    { name = "lead", role = "lead", patch = "flute", octave = 2, from = 0.55, density = 0.4, rest = 0.2 },
    { name = "harmony", role = "harmony", patch = "flute", octave = 2, gain = 0.55, pan = -0.3, from = 0.8 },
  },
}
