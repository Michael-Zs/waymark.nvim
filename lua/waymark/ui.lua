-- Popup manager: native floating window / buffer, with no UI framework dependency.

local store = require("waymark.store")
local navigation = require("waymark.navigation")
local tree = require("waymark.tree")

local M = {}

local hl_ns = vim.api.nvim_create_namespace("waymark-ui")
local win = nil
local buf = nil
local prev_win = nil
local help_win = nil
local help_buf = nil
local history, current, symbol
local indent = 3

--==========================================================================
-- Rendering
--==========================================================================

local function location_text(loc)
  return (store.file_exists(loc.file) and "" or "[missing] ") .. vim.fs.basename(loc.file) .. ":" .. loc.line
end

local function render(locs)
  local lines = {}
  for i, loc in ipairs(locs) do
    lines[i] = string.rep(" ", indent * (loc.depth or 0)) .. loc.index .. "   " .. (loc.label or ""):gsub("[\r\n]", " ")
  end
  return #lines > 0 and lines or { "" }
end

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
    footer = " <CR>: jump  >>/<</dd/p/V/u: edit  za: fold  :w: save  gs/gl: snap  g?: help ",
    footer_pos = "center",
    width = width,
    height = height,
    row = math.floor((screen_lines - height - 2) / 2),
    col = math.floor((columns - width - 2) / 2),
    style = "minimal",
    zindex = 50,
  }
end

local function decorate(view)
  local lines, locs = view.lines, view.locs
  if M.is_open() then
    vim.api.nvim_win_set_config(win, { title = title(#locs), title_pos = "center" })
  end
  vim.api.nvim_buf_clear_namespace(buf, hl_ns, 0, -1)
  local prefixes = tree.prefixes(locs)
  for i, line in ipairs(lines) do
    local index = view.rows[i]
    local loc = locs[index]
    local row = i - 1
    if not loc and line:find("%S") then
      vim.api.nvim_buf_set_extmark(buf, hl_ns, row, 0, { line_hl_group = "WaymarkInvalidLine" })
    elseif loc then
      local spaces, number = line:match("^(%s*)(%d+)")
      local col = #spaces
      if prefixes[index] ~= "" then
        vim.api.nvim_buf_set_extmark(buf, hl_ns, row, 0, {
          virt_text = { { prefixes[index], "WaymarkTreeGuide" } },
          virt_text_pos = "overlay",
        })
      end
      vim.api.nvim_buf_set_extmark(buf, hl_ns, row, col, { end_col = col + #number, hl_group = "WaymarkIndex" })
      local where = location_text(loc)
      vim.api.nvim_buf_set_extmark(buf, hl_ns, row, col + #number, {
        end_col = #line,
        hl_group = "WaymarkLabel",
        virt_text_pos = "eol",
        virt_text = { { "  " .. where, where:match("^%[missing%]") and "WaymarkMissing" or "WaymarkLocation" } },
      })
    elseif #lines == 1 and line == "" then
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

local function remember(view)
  view.locs = vim.deepcopy(store.list())
  -- Keep the original numbers available for cut/paste across InsertLeave.
  local sources = vim.tbl_extend("force", {}, view.sources or {})
  local seen = {}
  for row, line in ipairs(view.lines) do
    local loc = view.locs[view.rows[row]]
    if loc then
      local number = line:match("^%s*(%d+)")
      if not seen[number] then
        sources[number], seen[number] = {}, true
      end
      table.insert(sources[number], loc)
    end
  end
  view.sources = sources
  current = view
  history[undo_tree().seq_cur] = current
  history.initial = history.initial or current
  vim.bo[buf].modified = false
  decorate(view)
end

local function refresh(reset)
  local lines = render(store.list())
  if reset then
    history, symbol = {}, store.current_symbol()
    local levels = vim.bo[buf].undolevels
    vim.bo[buf].undolevels = -1
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].undolevels = levels
  elseif not vim.deep_equal(lines, current.lines) then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  end
  local rows = {}
  for i = 1, #store.list() do
    rows[i] = i
  end
  remember({ lines = lines, rows = rows })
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
  local used, locs, rows = {}, {}, {}
  local max_depth = 0
  for i, line in ipairs(lines) do
    local spaces, number, rest = line:match("^(%s*)(%d+)(.*)$")
    local candidates = saved.sources[number]
    if candidates and (rest == "" or rest:match("^%s")) then
      used[number] = (used[number] or 0) + 1
      local source = candidates[used[number]]
      local loc = vim.deepcopy(source or candidates[1])
      if not source then
        loc.id, loc.ext = nil, nil
      end
      -- Strip only the separator, not whitespace that belongs to the label.
      loc.label = rest:gsub("^ ? ? ?", "")
      loc.depth = math.min(max_depth, math.floor(vim.fn.strdisplaywidth(spaces) / indent))
      max_depth = loc.depth + 1
      loc.index = #locs + 1
      locs[loc.index], rows[i] = loc, loc.index
    end
  end
  return { lines = lines, locs = locs, rows = rows, sources = saved.sources }
end

local function sync(write)
  local view = parse()
  if view ~= current then
    store.replace_locations(vim.deepcopy(view.locs))
    remember(view)
  end
  if write then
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
    " j / k      Select next / previous mark",
    " <CR>       Jump to the selected mark and close",
    " Edit labels after the number; keep the number intact.",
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

local function cursor_index()
  if not (win and vim.api.nvim_win_is_valid(win)) then
    return nil
  end
  return vim.api.nvim_win_get_cursor(win)[1]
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
  local idx = cursor_index()
  local loc = idx and store.list()[current.rows[idx]]
  M.close()
  if loc then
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
  vim.bo[buf].filetype = "waymark"
  vim.bo[buf].expandtab = true
  vim.bo[buf].shiftwidth = indent
  vim.bo[buf].tabstop = indent
  vim.bo[buf].softtabstop = indent
  vim.bo[buf].undofile = false

  tree.highlights()
  refresh(true)
  local cfg = win_config()
  win = vim.api.nvim_open_win(buf, true, cfg)
  vim.cmd.stopinsert()
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].foldlevel = 99
  vim.wo[win].foldenable = true
  vim.wo[win].foldtext = [[getline(v:foldstart) . '  … +' . (v:foldend - v:foldstart)]]
  vim.wo[win].foldexpr =
    "indent(v:lnum+1)>indent(v:lnum) ? '>'.(indent(v:lnum)/shiftwidth()+1) : indent(v:lnum)/shiftwidth()"
  vim.wo[win].foldmethod = "expr"
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      sync(true)
    end,
  })
  vim.api.nvim_create_autocmd("InsertLeave", {
    buffer = buf,
    callback = function()
      sync()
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
