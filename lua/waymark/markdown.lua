-- Shared anchor syntax for the manager, persistence and snapshot previews.
local M = { indent = 2 }

local function label(loc)
  return (loc.label or ""):gsub("[\r\n]", " ")
end

function M.line(loc)
  return string.rep(" ", M.indent * (loc.depth or 0)) .. "- @" .. loc.index .. "   " .. label(loc)
end

function M.definition(line, bare)
  local spaces, digits, rest = line:match(bare and "^(%s*)@(%d+)(.*)$" or "^(%s*)%- @(%d+)(.*)$")
  if rest and (rest == "" or rest:match("^%s")) then
    return tonumber(digits), spaces, rest
  end
end

local function definition_any(line)
  local index, spaces, rest = M.definition(line)
  if index then
    return index, spaces, rest, false
  end
  index, spaces, rest = M.definition(line, true)
  if index then
    return index, spaces, rest, true
  end
end

-- Byte ranges are zero-based, end-exclusive, as in nvim_buf_set_extmark.
function M.references(line, sources)
  local refs = {}
  for start, digits, finish in line:gmatch("()@(%d+)()") do
    local index = tonumber(digits)
    if
      sources[index]
      and not line:sub(start - 1, start - 1):match("[%w_\\]")
      and not line:sub(finish, finish):match("[%w_]")
    then
      refs[#refs + 1] = { index = index, col = start - 1, finish = finish - 1 }
    end
  end
  return refs
end

---Escape unknown definition lines whose number would collide with newly assigned mark slots.
function M.escape_collisions(text, targets, known)
  known = known or {}
  local lines = vim.split(text, "\n", { plain = true })
  local changed = false
  for i, line in ipairs(lines) do
    local index, spaces, _, bare = definition_any(line)
    if index and not known[index] and targets[index] then
      local at = #spaces + (bare and 1 or 3)
      lines[i] = line:sub(1, at - 1) .. "\\" .. line:sub(at)
      changed = true
    end
  end
  return changed and table.concat(lines, "\n") or text
end

function M.remap(text, mapping)
  local parts, pos = {}, 1
  for _, ref in ipairs(M.references(text, mapping)) do
    parts[#parts + 1] = text:sub(pos, ref.col) .. "@" .. mapping[ref.index]
    pos = ref.finish + 1
  end
  parts[#parts + 1] = text:sub(pos)
  return table.concat(parts)
end

function M.insert(text, loc, anchor)
  local line = M.line(loc)
  if not text:find("%S") then
    return line
  end
  text = M.escape_collisions(text, { [loc.index] = true })
  if anchor then
    local lines = vim.split(text, "\n", { plain = true })
    for i, value in ipairs(lines) do
      local index, spaces = definition_any(value)
      if index == anchor.index then
        local width, after = vim.fn.strdisplaywidth(spaces), i
        for j = i + 1, #lines do
          if lines[j]:find("%S") then
            if vim.fn.strdisplaywidth(lines[j]:match("^%s*")) <= width then
              break
            end
            after = j
          end
        end
        table.insert(lines, after + 1, line)
        return table.concat(lines, "\n")
      end
    end
  end
  return text .. "\n" .. line
end

function M.update(text, loc, remove)
  local lines = {}
  for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
    local index, _, rest = definition_any(line)
    if index ~= loc.index then
      lines[#lines + 1] = line
    elseif not remove then
      lines[#lines + 1] = line:sub(1, #line - #rest) .. "   " .. label(loc)
    end
  end
  return table.concat(lines, "\n")
end

return M
