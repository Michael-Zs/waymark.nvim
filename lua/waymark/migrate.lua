-- Pure schema upgrades. Validation and runtime IDs belong to the store.
local M = { PROJECT_VERSION = 5, SNAPSHOT_VERSION = 3 }

local function valid_index(index)
  return type(index) == "number" and index >= 1 and index < math.huge and index == math.floor(index)
end

local function valid_entry(entry)
  if type(entry) ~= "table" or type(entry.file) ~= "string" or entry.file == "" then
    return false
  end
  local line = tonumber(entry.line)
  return line ~= nil and line >= 1
end

local function flat(entries)
  local marks, used = {}, {}
  for _, entry in ipairs(entries) do
    if valid_entry(entry) then
      local mark = {}
      for key, value in pairs(entry) do
        mark[key] = value
      end
      mark.depth = 0
      local index = valid_index(mark.index) and mark.index or (#marks + 1)
      while used[index] do
        index = index + 1
      end
      used[index] = true
      mark.index = index
      marks[#marks + 1] = mark
    end
  end
  table.sort(marks, function(a, b)
    return a.index < b.index
  end)
  return marks
end

function M.migrate_project(data, symbols)
  local version = tonumber(data.version) or 1
  local sets, active = data.symbols, data.active_symbol
  if type(sets) ~= "table" then
    sets, active = { q = data.locations }, "q"
  end
  local result = { version = M.PROJECT_VERSION, symbols = {} }
  for _, symbol in ipairs(symbols) do
    local set = type(sets[symbol]) == "table" and sets[symbol] or {}
    local marks, markdown = set, nil
    if version >= 5 and type(set.marks) == "table" then
      marks = set.marks
      markdown = type(set.markdown) == "string" and set.markdown or nil
    end
    result.symbols[symbol] = { marks = version < 4 and flat(marks) or marks, markdown = markdown }
  end
  result.active_symbol = result.symbols[active] and active or "q"
  return result
end

function M.migrate_snapshot(data)
  if type(data) ~= "table" then
    return nil
  end
  local version = tonumber(data.version) or 1
  local marks = type(data.marks) == "table" and data.marks or data.locations
  if type(marks) ~= "table" then
    return nil
  end
  return {
    version = M.SNAPSHOT_VERSION,
    marks = version < 2 and flat(marks) or marks,
    markdown = version >= 3 and marks == data.marks and type(data.markdown) == "string" and data.markdown or nil,
  }
end

return M
