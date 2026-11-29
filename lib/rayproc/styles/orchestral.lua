-- A small orchestra: string section, pizzicato, a brass melody, timpani.
return {
  rhythm = "stately", chordSize = 3, humanize = 0.5, gain = 0.9,
  forms = { "AABA", "ABAB", "AABC" },
  delay = { beats = 1, feedback = 0.2, level = 0.15 },
  reverb = { size = 0.85, damp = 0.3, level = 0.8 },
  tracks = {
    { name = "pad", role = "pad", patch = "strings", octave = 1, held = true },
    { name = "bass", role = "bass", patch = "lowstrings", octave = -1, from = 0.1 },
    { name = "arp", role = "arp", patch = "pizzicato", octave = 1, rate = 2, span = 2, gain = 0.8, from = 0.3 },
    { name = "lead", role = "lead", patch = "brass", octave = 1, from = 0.5, density = 0.45, maxDur = 8 },
    { name = "harmony", role = "harmony", patch = "brass", octave = 1, gain = 0.6, pan = -0.3, from = 0.75 },
    { name = "drums", role = "drums", kit = { kick = "timpani", snare = "fieldsnare", hat = "shaker" }, gain = 0.9, from = 0.6 },
  },
}
