-- Loads every .lua file in a subfolder of the library into one table, keyed
-- by file name: instruments/warmpad.lua -> t.warmpad. Each file returns one
-- plain-data definition. To add an instrument, style, rhythm, mood or stinger,
-- drop a file in.
--
-- Files are read fresh on every call (not through require), so calling it
-- again picks up edits: that is what music.reload() does.
--
-- Listing and reading go through love.filesystem, so this works on every
-- platform, inside a .love / fused game and in the audio thread.

local function filesystem()
  local ok, fs = pcall(require, "love.filesystem")
  if not ok or type(fs) ~= "table" or not fs.getDirectoryItems then
    error("rayproc: needs love.filesystem to load its definition folders (run it in LÖVE 11)", 0)
  end
  return fs
end

-- base: the library's module name ("rayproc"); folder: "instruments".
-- With `safe`, a file that fails to load is skipped and its error added to
-- the second return value; without it the error is raised.
return function(base, folder, safe)
  local fs = filesystem()
  local dir = base:gsub("%.", "/") .. "/" .. folder
  local items = fs.getDirectoryItems(dir)
  table.sort(items)
  local t, errors = {}, {}
  for _, file in ipairs(items) do
    local name = file:match("^([%w_]+)%.lua$")
    if name then
      local ok, def = pcall(function()
        local chunk, err = fs.load(dir .. "/" .. file)
        if not chunk then error(err, 0) end
        local value = chunk()
        if type(value) ~= "table" then error(folder .. "/" .. file .. " must return a table", 0) end
        return value
      end)
      if ok then
        t[name] = def
      elseif safe then
        errors[#errors + 1] = tostring(def)
      else
        error("rayproc: " .. tostring(def), 0)
      end
    end
  end
  return t, errors
end
