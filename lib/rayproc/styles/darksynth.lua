-- Night drive: detuned bass, dark pad, resonant 16th arpeggio, gated snare.
return {
  rhythm = "chase", chordSize = 3, humanize = 0.1,
  forms = { "AABA", "ABAB", "AABC" },
  delay = { beats = 0.75, feedback = 0.4, level = 0.4 },
  reverb = { size = 0.7, damp = 0.35, level = 0.5 },
  tracks = {
    { name = "pad", role = "pad", patch = "darkpad", octave = 0, held = true },
    { name = "bass", role = "bass", patch = "reese", octave = -1, from = 0.1 },
    { name = "arp", role = "arp", patch = "acid", octave = 1, rate = 1, span = 2, gain = 0.8, from = 0.3 },
    { name = "drums", role = "drums", kit = { kick = "kick", snare = "gatedsnare", hat = "hat", openhat = "openhat" }, from = 0.4 },
    { name = "lead", role = "lead", patch = "neonlead", octave = 1, from = 0.6, density = 0.45 },
    { name = "harmony", role = "harmony", patch = "neonlead", octave = 1, gain = 0.55, pan = -0.3, from = 0.85 },
  },
}
