-- An 8-bit console: pulse waves, triangle bass, noise drums, no reverb.
return {
  rhythm = "rock", chordSize = 3, gain = 1.25, lift = 2,
  forms = { "AABA", "AABB", "ABAC" },
  delay = { beats = 0.75, feedback = 0.25, level = 0.25 },
  reverb = { size = 0.3, damp = 0.5, level = 0.12 },
  tracks = {
    { name = "arp", role = "arp", patch = "chiparp", octave = 1, rate = 1, span = 1, gain = 0.9 },
    { name = "bass", role = "bass", patch = "chipbass", octave = -1, from = 0.12 },
    { name = "lead", role = "lead", patch = "chiplead", octave = 2, from = 0.3, density = 0.6, gate = 0.8 },
    { name = "harmony", role = "harmony", patch = "chiparp", octave = 2, gain = 0.6, gate = 0.8, from = 0.75 },
    { name = "drums", role = "drums", kit = { kick = "chipkick", snare = "chipsnare", hat = "chiphat" }, from = 0.45 },
  },
}
