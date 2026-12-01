-- pipeorgan (keys, bells, plucks): a small pipe organ - speaks at once, holds
-- as long as the key is down
return { wave = "fm", fmRatio = 2, fmIndex = 0.9, fmDecay = 4,
  attack = 0.03, decay = 0.2, sustain = 0.9, release = 0.18,
  filter = "lp", cutoff = 2400, keytrack = 0.4,
  gain = 0.15, reverb = 0.55, delay = 0.02 }
