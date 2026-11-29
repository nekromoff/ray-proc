-- Analogue synths: warm pad, filtered bass, plucked arpeggio, saw lead.
return {
  rhythm = "dance", chordSize = 4, humanize = 0.2, lift = 2,
  forms = { "AABA", "ABAB", "AABC" },
  delay = { beats = 0.75, feedback = 0.35, level = 0.4 },
  reverb = { size = 0.75, damp = 0.3, level = 0.6 },
  tracks = {
    { name = "pad", role = "pad", patch = "warmpad", octave = 1, held = true },
    { name = "bass", role = "bass", patch = "synthbass", octave = -1, from = 0.15 },
    { name = "arp", role = "arp", patch = "pluck", octave = 1, rate = 2, span = 2, gain = 0.8, from = 0.3 },
    { name = "drums", role = "drums", kit = { kick = "kick", snare = "snare", hat = "hat", openhat = "openhat" }, from = 0.45 },
    { name = "lead", role = "lead", patch = "sawlead", octave = 2, from = 0.65, density = 0.5 },
    { name = "harmony", role = "harmony", patch = "softlead", octave = 2, gain = 0.6, pan = -0.3, from = 0.85 },
  },
}
