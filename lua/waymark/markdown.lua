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

-- Resolve definitions first so a forward reference cannot steal a mark's
-- place in the outline or turn its definition into a clone.
function M.scan(lines, sources)
  local view = { lines = lines, sources = sources, defs = {}, invalid = {}, row_refs = {}, defined = {}, occupied = {} }
  for row, line in ipairs(lines) do
    local index, spaces, rest = M.definition(line)
    local bare = not index
    if bare then
      index, spaces, rest = M.definition(line, true)
    end
    if sources[index] then
      local ref = { index = index, col = #spaces + (bare and 0 or 2), finish = #line - #rest }
      view.defs[row] = { spaces = spaces, bare = bare, label = rest:gsub("^ ? ? ?", "") }
      view.defined[index] = true
      view.row_refs[row] = { ref }
    elseif not bare then
      view.invalid[row] = true
      view.occupied[index] = true
    else
      if index then
        view.occupied[index] = true
      end
      view.row_refs[row] = M.references(line, sources)
    end
    for _, ref in ipairs(view.row_refs[row] or {}) do
      view.occupied[ref.index] = true
    end
  end
  return view
end

---Return the @N reference under cursor ({row, col0}), or the first reference on that row.
function M.ref_at_cursor(view, cursor)
  local refs = view and view.row_refs[cursor[1]] or {}
  local selected = refs[1]
  for _, ref in ipairs(refs) do
    if cursor[2] >= ref.col and cursor[2] <= ref.finish then
      return ref
    end
  end
  return selected
end

return M
