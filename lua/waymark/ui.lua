-- Popup manager: native floating window / buffer, with no UI framework dependency.

local store = require("waymark.store")
local navigation = require("waymark.navigation")
local tree = require("waymark.tree")

local M = {}

local hl_ns = vim.api.nvim_create_namespace("waymark-ui")
local tree_ns = vim.api.nvim_create_namespace("waymark-tree")
local win = nil
local buf = nil
local prev_win = nil
local help_win = nil
local help_buf = nil
local history, current, symbol
local md = require("waymark.markdown")
local indent = md.indent
local md_enabled
local tree_enabled, editing_row, guides

--==========================================================================
-- Rendering
--==========================================================================

local function title(count)
  return (" Waymarks [%s] · %d marks "):format(store.current_symbol(), count)
end

local function win_config(width, height)
  local columns = vim.o.columns
  local screen_lines = vim.o.lines
  width = math.max(1, math.min(width or math.max(72, math.floor(columns * 0.78)), columns - 4))
  height = math.max(1, math.min(height or math.max(18, math.floor(screen_lines * 0.72)), screen_lines - 4))
  return {
    relative = "editor",
    border = "rounded",
    title = title(#store.list()),
    title_pos = "center",
    footer = " <CR>: jump  >>/<</dd/p/u: edit  za: fold  gm: md  :w: save  gs/gl: snap  g?: help ",
    footer_pos = "center",
    width = width,
    height = height,
    row = math.floor((screen_lines - height - 2) / 2),
    col = math.floor((columns - width - 2) / 2),
    style = "minimal",
    zindex = 50,
  }
end

-- Only definition rows participate in the tree. Prose can reference marks
-- without introducing branches or consuming a definition's position.
local function tree_guides(view)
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

local function draw_guide(row, guide)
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

function M.foldtext()
  local row = vim.v.foldstart
  local line = vim.fn.getline(row)
  local guide = guides[row]
  if guide then
    line = guide.prefix .. line:sub(guide.finish + 1)
  end
  return line .. "  … +" .. (vim.v.foldend - row)
end

local function decorate(view)
  local lines, locs = view.lines, view.marks
  if M.is_open() then
    vim.api.nvim_win_set_config(win, { title = title(#locs), title_pos = "center" })
  end
  vim.api.nvim_buf_clear_namespace(buf, hl_ns, 0, -1)
  vim.api.nvim_buf_clear_namespace(buf, tree_ns, 0, -1)
  guides = tree_enabled and tree_guides(view) or {}
  for row, guide in pairs(guides) do
    draw_guide(row, guide)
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
    elseif #locs == 0 and #lines == 1 and line == "" then
      vim.api.nvim_buf_set_extmark(buf, hl_ns, 0, 0, {
        virt_text = { { "No waymarks — gl: load snapshot, q: close", "Comment" } },
      })
    end
  end
end

-- Pair native undo states with immutable location metadata. In particular, undo
-- to the opening text resets 'modified', but may still need to restore the store.
local function undo_tree()
  return vim.api.nvim_buf_call(buf, vim.fn.undotree)
end

-- Resolve definitions first so a forward reference cannot steal a mark's
-- place in the outline or turn its definition into a clone.
local function scan(lines, sources)
  local view = { lines = lines, sources = sources, defs = {}, invalid = {}, row_refs = {}, defined = {}, occupied = {} }
  for row, line in ipairs(lines) do
    local index, spaces, rest = md.definition(line)
    local bare = not index
    if bare then
      index, spaces, rest = md.definition(line, true)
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
      view.row_refs[row] = md.references(line, sources)
    end
    for _, ref in ipairs(view.row_refs[row] or {}) do
      view.occupied[ref.index] = true
    end
  end
  return view
end

local function remember(lines, previous)
  local marks = vim.deepcopy(store.list())
  -- Retain cut sources across InsertLeave until the next explicit write.
  local sources = vim.tbl_extend("force", {}, previous or {})
  for _, loc in ipairs(marks) do
    sources[loc.index] = loc
  end
  local view = scan(lines, sources)
  view.marks = marks
  current = view
  history[undo_tree().seq_cur] = current
  history.initial = history.initial or current
  vim.bo[buf].modified = false
  decorate(view)
end

local function refresh(reset)
  local lines = vim.split(store.markdown(), "\n", { plain = true })
  if reset then
    history, symbol = {}, store.current_symbol()
    local levels = vim.bo[buf].undolevels
    vim.bo[buf].undolevels = -1
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].undolevels = levels
  elseif not vim.deep_equal(lines, current.lines) then
    -- Close the user's undo block before applying :w's generated edits.
    vim.bo[buf].undolevels = vim.bo[buf].undolevels
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end
  remember(lines)
end

local function parse()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  -- After undoing :w, an edit can branch from the old numbering. Look up
  -- the nearest committed ancestor on the active branch, not the latest write.
  local undo = undo_tree()
  local saved = history.initial
  for i = #undo.entries, 1, -1 do
    local seq = undo.entries[i].seq
    if seq <= undo.seq_cur and history[seq] then
      saved = history[seq]
      break
    end
  end
  if vim.deep_equal(lines, saved.lines) then
    return saved
  end
  local view = scan(lines, saved.sources)
  local used, marks, clones = {}, {}, {}
  local max_depth, free = 0, 1
  for row = 1, #lines do
    local def = view.defs[row]
    for _, ref in ipairs(view.row_refs[row] or {}) do
      local index = ref.index
      if def or (not view.defined[index] and not used[index]) then
        local loc = vim.deepcopy(saved.sources[index])
        if used[index] then
          while view.occupied[free] do
            free = free + 1
          end
          loc.id, loc.ext, loc.index = nil, nil, free
          clones[row], free = free, free + 1
        end
        if def then
          loc.label = def.label ~= "" and def.label or nil
          loc.depth = math.min(max_depth, math.floor(vim.fn.strdisplaywidth(def.spaces) / indent))
        end
        max_depth = loc.depth + 1
        used[index] = true
        marks[#marks + 1] = loc
      end
    end
  end
  view.marks, view.clones = marks, clones
  return view
end

local function sync(write)
  local view = parse()
  if view ~= current then
    local lines = vim.list_extend({}, view.lines)
    if view.clones and next(view.clones) then
      for row, index in pairs(view.clones) do
        local ref = view.row_refs[row][1]
        lines[row] = lines[row]:sub(1, ref.col) .. "@" .. index .. lines[row]:sub(ref.finish + 1)
      end
      vim.api.nvim_buf_call(buf, function()
        pcall(vim.cmd.undojoin) -- A native undo may have just restored an uncommitted copy.
      end)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    end
    store.replace_state(view.marks, table.concat(lines, "\n"))
    remember(lines, view.sources)
  end
  if write then
    local normalized
    for row, def in pairs(current.defs) do
      if def.bare then
        normalized = normalized or vim.list_extend({}, current.lines)
        normalized[row] = def.spaces .. "- " .. normalized[row]:sub(#def.spaces + 1)
      end
    end
    if normalized then
      store.replace_state(current.marks, table.concat(normalized, "\n"))
    end
    store.compact()
    refresh()
  end
end

--==========================================================================
-- Actions
--==========================================================================

local function close_help()
  if help_win and vim.api.nvim_win_is_valid(help_win) then
    vim.api.nvim_win_close(help_win, true)
  end
  help_win = nil
  if help_buf and vim.api.nvim_buf_is_valid(help_buf) then
    vim.api.nvim_buf_delete(help_buf, { force = true })
  end
  help_buf = nil
end

local function show_help()
  close_help()
  local lines = {
    " Manager shortcuts (case-sensitive)",
    "",
    " j / k      Move down / up",
    " <CR>       Jump to the @N under the cursor or first on line",
    " - @N   label   Edit the label; keep @N intact.",
    " Add Markdown headings, notes, code blocks and blank lines.",
    " Use inline @N references in paragraphs to jump with <CR>.",
    " gm         Toggle rendered tree / raw Markdown",
    " Insert     Edit the current line as raw Markdown",
    " dd / p     Delete / paste a mark",
    " yy / p     Clone a mark",
    " >> / <<    Indent / outdent",
    " za / zR    Toggle fold / open all folds",
    " u / <C-r>  Undo / redo",
    " :w         Save and renumber from 1",
    " gC         Clear the current set and close",
    " gs         Save a named snapshot",
    " gS         Overwrite an existing snapshot",
    " gl         Open the snapshot picker",
    " g?         Show this help",
    " q / <Esc>  Close the manager",
    "",
    " Snapshot picker: rename with <C-r> / R,",
    "                  delete with <C-d> / dd.",
  }
  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  help_buf = vim.api.nvim_create_buf(false, true)
  vim.bo[help_buf].bufhidden = "wipe"
  vim.bo[help_buf].filetype = "waymark-help"
  vim.api.nvim_buf_set_lines(help_buf, 0, -1, false, lines)
  vim.bo[help_buf].modifiable = false
  local cfg = win_config(width + 4, #lines)
  cfg.title = " Waymark help "
  cfg.footer = " ? / q / <Esc>: back "
  cfg.zindex = 51
  help_win = vim.api.nvim_open_win(help_buf, true, cfg)
  vim.wo[help_win].wrap = true
  for _, key in ipairs({ "?", "q", "<Esc>" }) do
    vim.keymap.set("n", key, close_help, { buffer = help_buf, nowait = true, desc = "Waymark: close help" })
  end
end

local function save_snapshot()
  local default = store.current_snapshot() or ""
  M.close()
  vim.ui.input({ prompt = "Save waymarks as: ", default = default }, function(name)
    if name and vim.trim(name) ~= "" then
      local ok, err = store.save_snapshot(name)
      store.notify(
        ok and ("Saved waymarks as " .. vim.trim(name)) or err,
        ok and vim.log.levels.INFO or vim.log.levels.WARN
      )
    end
    M.open()
  end)
end

local function save_existing_snapshot()
  local names = store.list_snapshots()
  if #names == 0 then
    store.notify("No saved waymark snapshots for this project", vim.log.levels.INFO)
    return
  end
  M.close()
  require("waymark.picker").snapshots({
    action = "save",
    fallback_select = true,
    on_done = M.open,
  })
end

local function load_snapshot()
  local names = store.list_snapshots()
  if #names == 0 then
    store.notify("No saved waymark snapshots for this project", vim.log.levels.INFO)
    return
  end
  M.close()
  require("waymark.picker").snapshots({
    action = "load",
    fallback_select = true,
    on_done = M.open,
  })
end

local function jump_current()
  local cursor = vim.api.nvim_win_get_cursor(win)
  local refs = current.row_refs[cursor[1]] or {}
  local selected = refs[1]
  for _, ref in ipairs(refs) do
    if cursor[2] >= ref.col and cursor[2] <= ref.finish then
      selected = ref
      break
    end
  end
  local loc = selected and store.get_index(selected.index)
  if loc then
    M.close()
    navigation.jump(loc)
  end
end

function M.close()
  close_help()
  if win and vim.api.nvim_win_is_valid(win) then
    sync()
    vim.api.nvim_win_close(win, true)
  end
  win = nil
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_delete(buf, { force = true })
  end
  buf = nil
  current, history, symbol = nil, nil, nil
  if prev_win and vim.api.nvim_win_is_valid(prev_win) then
    pcall(vim.api.nvim_set_current_win, prev_win)
  end
  prev_win = nil
end

function M.is_open()
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

local function renderer(action)
  local ok, plugin = pcall(require, "render-markdown")
  if ok and type(plugin) == "table" and plugin[action] then
    pcall(plugin[action])
  end
end

local function apply_markdown(enabled)
  local cfg = require("waymark").manager
  local bo, wo = vim.bo[buf], vim.wo[win]
  local folds = false
  if enabled then
    bo.filetype = "markdown"
    pcall(vim.treesitter.start, buf, "markdown")
    local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
    folds = ok and parser and vim.treesitter.foldexpr
    if md_enabled == false then
      renderer("buf_enable")
    end
  else
    renderer("buf_disable")
    pcall(vim.treesitter.stop, buf)
    bo.filetype = "waymark"
  end
  md_enabled = enabled
  tree_enabled = enabled and cfg.tree and cfg.conceallevel >= 2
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
  wo.foldexpr = folds and "v:lua.vim.treesitter.foldexpr()" or "v:lua.require'waymark.ui'.foldexpr()"
  wo.foldmethod = "expr"
  wo.foldlevel, wo.foldenable = 99, true
  decorate(parse())
end

function M.open()
  store.ensure_loaded()
  store.pull_extmarks()
  if M.is_open() then
    M.close()
  end
  prev_win = vim.api.nvim_get_current_win()
  buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].swapfile = false
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_name(buf, "waymark://manager/" .. buf)
  vim.bo[buf].undofile = false

  tree.highlights()
  tree_enabled, editing_row = false, nil
  refresh(true)
  local cfg = win_config()
  win = vim.api.nvim_open_win(buf, true, cfg)
  vim.cmd.stopinsert()
  vim.wo[win].cursorline = true
  md_enabled = nil
  apply_markdown(require("waymark").manager.markdown)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].foldtext = [[v:lua.require'waymark.ui'.foldtext()]]
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      sync(true)
    end,
  })
  vim.api.nvim_create_autocmd({ "InsertEnter", "CursorMovedI" }, {
    buffer = buf,
    callback = function()
      local row = vim.api.nvim_win_get_cursor(win)[1]
      if tree_enabled and row ~= editing_row then
        editing_row = row
        decorate(parse())
      end
    end,
  })
  vim.api.nvim_create_autocmd("InsertLeave", {
    buffer = buf,
    callback = function()
      editing_row = nil
      local previous = current
      sync()
      if tree_enabled and current == previous then
        decorate(current)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    buffer = buf,
    callback = function()
      decorate(parse())
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    pattern = "WaymarkSymbolChanged",
    group = vim.api.nvim_create_augroup("waymark-ui", { clear = true }),
    callback = function()
      if M.is_open() then
        store.with_symbol(symbol, sync)
        store.pull_extmarks()
        refresh(true)
      end
    end,
  })

  local function map(key, fn, desc)
    vim.keymap.set("n", key, fn, { buffer = buf, desc = "Waymark: " .. desc, nowait = true })
  end

  map("q", M.close, "close")
  map("<Esc>", M.close, "close")
  map("g?", show_help, "show help")
  map("gm", function()
    apply_markdown(not md_enabled)
  end, "toggle Markdown")
  local function commit_then(action)
    return function()
      sync()
      action()
    end
  end
  map("<CR>", commit_then(jump_current), "jump")
  map("gC", function()
    local count = store.clear()
    refresh(true)
    M.close()
    store.notify(("Cleared the current set (removed %d marks)"):format(count), vim.log.levels.INFO)
  end, "clear current set")
  map("gs", commit_then(save_snapshot), "save snapshot")
  map("gS", commit_then(save_existing_snapshot), "save to existing snapshot")
  map("gl", commit_then(load_snapshot), "load snapshot")

  -- Clean up when the associated window closes, including via :q or other commands.
  vim.api.nvim_create_autocmd("WinClosed", {
    buffer = buf,
    once = true,
    callback = function(ev)
      if buf == ev.buf and current then
        sync()
      end
      vim.schedule(function()
        if buf == ev.buf and win and not vim.api.nvim_win_is_valid(win) then
          close_help()
          win = nil
          buf = nil
          prev_win = nil
          current, history, symbol = nil, nil, nil
        end
      end)
    end,
  })
end

return M
