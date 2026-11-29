local base = (...):match("^(.*)%.[^%.]+$")
local pattern = require(base .. ".pattern")

local util = {}

function util.deepcopy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = util.deepcopy(v) end
  return c
end

-- Do two plain-data values hold the same thing? `skip` names a key left out
-- of the comparison at the top level (e.g. the "name" stamped on definitions).
function util.equal(a, b, skip)
  if type(a) ~= "table" or type(b) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if k ~= skip and not util.equal(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if k ~= skip and a[k] == nil then return false end
  end
  return true
end

function util.clamp(x, lo, hi)
  if x < lo then return lo elseif x > hi then return hi end
  return x
end

-- Copy the preset tables and stamp each definition with its own name.
function util.loadDefs(presets)
  local defs = util.deepcopy(presets)
  -- Rhythms may be written in notation (see pattern.lua).
  for name, def in pairs(defs.rhythms or {}) do defs.rhythms[name] = pattern.normalize(def) end
  for _, kind in pairs(defs) do
    for name, def in pairs(kind) do def.name = name end
  end
  return defs
end

return util
