local M = {}

function M.highlights()
  for name, link in pairs({
    WaymarkLabel = "Title",
    WaymarkLocation = "Comment",
    WaymarkTreeGuide = "Comment",
    WaymarkIndex = "Special",
    WaymarkMissing = "DiagnosticError",
    WaymarkInvalidLine = "DiagnosticWarn",
  }) do
    vim.api.nvim_set_hl(0, name, { default = true, link = link })
  end
end

-- A sibling at the same depth ends the previous subtree. Remember which
-- branches continue so their vertical guides run through all descendants.
function M.prefixes(locations)
  local stack, continues, depths = {}, {}, {}
  for i, loc in ipairs(locations) do
    local depth = math.min(loc.depth or 0, #stack)
    depths[i] = depth
    while #stack > depth + 1 do
      table.remove(stack)
    end
    if stack[depth + 1] then
      continues[stack[depth + 1]] = true
    end
    stack[depth + 1] = i
  end

  local prefixes, guides = {}, {}
  for i, depth in ipairs(depths) do
    if depth == 0 then
      prefixes[i] = ""
    else
      guides[depth] = continues[i] and "├─ " or "└─ "
      prefixes[i] = table.concat(guides, "", 1, depth)
      guides[depth] = continues[i] and "│  " or "   "
    end
  end
  return prefixes
end

return M
