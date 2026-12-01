-- harpsichord (keys, bells, plucks): a plucked string - bright, no dynamics
-- to speak of, dies away on its own
return { wave = "pulse", width = 0.16, attack = 0.001, decay = 1.1, sustain = 0, release = 0.12,
  filter = "lp", cutoff = 1100, resonance = 0.15, envAmount = 2.2, keytrack = 0.5,
  gain = 0.21, reverb = 0.3, delay = 0.05 }
