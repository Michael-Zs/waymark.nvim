-- Shared Markdown/tree rendering helpers for the floating manager and sidebar.

local store = require("waymark.store")
local tree = require("waymark.tree")
local md = require("waymark.markdown")
local indent = md.indent

local M = {}

-- Only definition rows participate in the tree. Prose can reference marks
-- without introducing branches or consuming a definition's position.
function M.tree_guides(view)
  local nodes, rows, result = {}, {}, {}
  for row = 1, #view.lines do
    local def = view.defs[row]
    if def then
      nodes[#nodes + 1] = { depth = math.floor(vim.fn.strdisplaywidth(def.spaces) / indent) }
      rows[#nodes] = row
    end
  end
  local prefixes = tree.prefixes(nodes)
  for i, row in ipairs(rows) do
    local prefix = prefixes[i]
    result[row] = { prefix = prefix, finish = view.row_refs[row][1].col + 1 }
    if prefix ~= "" then
      -- Continue the incoming branch across blank lines and indented notes.
      local stem = vim.fn.strcharpart(prefix, 0, vim.fn.strchars(prefix) - 3) .. "│  "
      for j = rows[i - 1] + 1, row - 1 do
        local line = view.lines[j]
        local spaces = line:match("^ *")
        local depth = math.min(nodes[i].depth, math.floor(#spaces / indent))
        if line == "" then
          result[j] = { prefix = stem, finish = 0 }
        elseif depth > 0 then
          result[j] = { prefix = vim.fn.strcharpart(stem, 0, depth * 3), finish = depth * indent }
        end
      end
    end
  end
  return result
end

local function draw_guide(buf, tree_ns, row, guide, editing_row)
  if row == editing_row then
    return
  end
  local opts = { priority = 200 }
  if guide.finish > 0 then
    opts.end_col, opts.conceal = guide.finish, ""
  end
  if guide.prefix ~= "" then
    opts.virt_text = { { guide.prefix, "WaymarkTreeGuide" } }
    opts.virt_text_pos = "inline"
  end
  vim.api.nvim_buf_set_extmark(buf, tree_ns, row - 1, 0, opts)
end

function M.foldexpr()
  local row = vim.v.lnum
  if vim.fn.getline(row):match("^%s*$") then
    return "="
  end
  local depth = math.floor(vim.fn.indent(row) / indent)
  local next_row = vim.fn.nextnonblank(row + 1)
  if next_row > 0 and vim.fn.indent(next_row) >= (depth + 1) * indent then
    return ">" .. (depth + 1)
  end
  return depth
end

function M.foldtext(guides)
  local row = vim.v.foldstart
  local line = vim.fn.getline(row)
  local guide = guides and guides[row]
  if guide then
    line = guide.prefix .. line:sub(guide.finish + 1)
  end
  return line .. "  … +" .. (vim.v.foldend - row)
end

---@param buf integer
---@param hl_ns integer
---@param tree_ns integer
---@param view table
---@param opts? { tree_enabled?: boolean, editing_row?: integer, empty_hint?: string }
---@return table guides
function M.decorate(buf, hl_ns, tree_ns, view, opts)
  opts = opts or {}
  local lines, locs = view.lines, view.marks
  vim.api.nvim_buf_clear_namespace(buf, hl_ns, 0, -1)
  vim.api.nvim_buf_clear_namespace(buf, tree_ns, 0, -1)
  local guides = opts.tree_enabled and M.tree_guides(view) or {}
  for row, guide in pairs(guides) do
    draw_guide(buf, tree_ns, row, guide, opts.editing_row)
  end
  for i, line in ipairs(lines) do
    local refs = view.row_refs[i]
    local row = i - 1
    if view.invalid[i] then
      vim.api.nvim_buf_set_extmark(buf, hl_ns, row, 0, { line_hl_group = "WaymarkInvalidLine" })
    elseif refs and #refs > 0 then
      local chunks, seen = {}, {}
      for _, ref in ipairs(refs) do
        vim.api.nvim_buf_set_extmark(buf, hl_ns, row, ref.col, { end_col = ref.finish, hl_group = "WaymarkIndex" })
        local loc = view.sources[ref.index]
        local key = loc.file .. ":" .. loc.line
        if not seen[key] then
          seen[key] = true
          local missing = not store.file_exists(loc.file)
          local where = (missing and "[missing] " or "") .. vim.fs.basename(loc.file) .. ":" .. loc.line
          chunks[#chunks + 1] =
            { (#chunks == 0 and "  " or ", ") .. where, missing and "WaymarkMissing" or "WaymarkLocation" }
        end
      end
      local def = view.defs[i]
      if def then
        vim.api.nvim_buf_set_extmark(
          buf,
          hl_ns,
          row,
          #line - #def.label,
          { end_col = #line, hl_group = "WaymarkLabel", priority = 90 }
        )
      end
      vim.api.nvim_buf_set_extmark(buf, hl_ns, row, 0, { virt_text_pos = "eol", virt_text = chunks })
    elseif opts.empty_hint and #locs == 0 and #lines == 1 and line == "" then
      vim.api.nvim_buf_set_extmark(buf, hl_ns, 0, 0, {
        virt_text = { { opts.empty_hint, "Comment" } },
      })
    end
  end
  return guides
end

local function renderer(buf, action)
  local ok, plugin = pcall(require, "render-markdown")
  if ok and type(plugin) == "table" and plugin[action] and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_call(buf, function()
      pcall(plugin[action])
    end)
  end
end

---@param buf integer
---@param win integer
---@param enabled boolean
---@param prev_enabled boolean|nil
---@param cfg table
---@return boolean md_enabled
---@return boolean tree_enabled
function M.apply_markdown(buf, win, enabled, prev_enabled, cfg)
  local bo, wo = vim.bo[buf], vim.wo[win]
  local folds = false
  if enabled then
    bo.filetype = "markdown"
    pcall(vim.treesitter.start, buf, "markdown")
    local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
    folds = ok and parser and vim.treesitter.foldexpr
    if prev_enabled == false then
      renderer(buf, "buf_enable")
    end
  else
    renderer(buf, "buf_disable")
    pcall(vim.treesitter.stop, buf)
    bo.filetype = "waymark"
  end
  local tree_enabled = enabled and cfg.tree and cfg.conceallevel >= 2
  bo.textwidth = 0
  bo.formatoptions = bo.formatoptions:gsub("[tcro]", "")
  bo.expandtab = true
  bo.shiftwidth, bo.tabstop, bo.softtabstop = indent, indent, indent
  wo.wrap, wo.linebreak, wo.spell = cfg.wrap, true, false
  wo.conceallevel, wo.concealcursor = enabled and cfg.conceallevel or 0, cfg.concealcursor
  if tree_enabled then
    wo.concealcursor = "nvc"
    folds = false
  end
  wo.foldexpr = folds and "v:lua.vim.treesitter.foldexpr()" or "v:lua.require'waymark.view'.foldexpr()"
  wo.foldmethod = "expr"
  wo.foldlevel, wo.foldenable = 99, true
  return enabled, tree_enabled
end

return M
