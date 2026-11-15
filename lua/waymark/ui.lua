-- Popup manager: native floating window / buffer, with no UI framework dependency.
--
-- Keys:
--   j/k      Move the cursor.
--   <CR>     Jump and close.
--   dd       Delete the current entry.
--   C        Clear the current set.
--   R        Rename the label.
--   s        Save a named snapshot of the current set.
--   S        Overwrite an existing snapshot with the current set.
--   l        Select and load (or rename/delete) a snapshot.
--   J / K    Swap with the next / previous entry.
--   U        Renumber consecutively from 1, filling gaps.
--   ?        Show help.
--   q / Esc  Close.

local store = require("waymark.store")
local navigation = require("waymark.navigation")

local M = {}

local hl_ns = vim.api.nvim_create_namespace("waymark-ui")
local win = nil
local buf = nil
local prev_win = nil
local help_win = nil
local help_buf = nil

--==========================================================================
-- Rendering
--==========================================================================

---Compute the three columns, render them into the buffer, and return the row count.
local function render()
  local locs = store.list()
  local cells = {}
  local w_where = 0
  local w_label = 0

  for i, loc in ipairs(locs) do
    local missing = not store.file_exists(loc.file)
    local where = vim.fs.basename(loc.file) .. ":" .. loc.line
    if missing then
      where = "[missing] " .. where
    end
    local label = loc.label or ""
    cells[i] = { index = loc.index, where = where, label = label, missing = missing }
    w_where = math.max(w_where, vim.fn.strdisplaywidth(where))
    w_label = math.max(w_label, vim.fn.strdisplaywidth(label))
  end

  local w_idx = math.max(#tostring(locs[#locs] and locs[#locs].index or 0), 2)
  local lines = {}
  vim.api.nvim_buf_clear_namespace(buf, hl_ns, 0, -1)

  for i, cell in ipairs(cells) do
    lines[i] = (" %-" .. w_idx .. "d  %-" .. w_where .. "s  %s"):format(cell.index, cell.where, cell.label)
    if cell.missing then
      vim.api.nvim_buf_set_extmark(buf, hl_ns, i - 1, 0, {
        line_hl_group = "WaymarkMissing",
      })
    end
  end
  if #lines == 0 then
    lines[1] = " No waymarks — s/S: save, l: load, q: close"
  end

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  return #lines
end

local function win_config(n_items, text_width)
  local columns = vim.o.columns
  local screen_lines = vim.o.lines
  local width = math.min(math.max(text_width + 4, 30), math.floor(columns * 0.8))
  local height = math.min(n_items + 2, math.max(math.floor(screen_lines * 0.6), 3))
  return {
    relative = "editor",
    border = "rounded",
    title = " Waymarks [" .. store.current_symbol() .. "] ",
    title_pos = "center",
    footer = " ?: help ",
    footer_pos = "right",
    width = width,
    height = height,
    row = math.floor((screen_lines - height - 2) / 2),
    col = math.floor((columns - width - 2) / 2),
    style = "minimal",
    zindex = 50,
  }
end

---Measure rendered content for automatic window sizing.
local function content_width()
  local max = 0
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    max = math.max(max, vim.fn.strdisplaywidth(line))
  end
  return max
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
    " dd         Delete the selected mark",
    " C          Clear the current set and close",
    " R          Edit the selected mark's label",
    " J / K      Swap with the next / previous mark",
    " U          Renumber consecutively from 1",
    " s          Save a named snapshot",
    " S          Overwrite an existing snapshot",
    " l          Open the snapshot picker",
    " ?          Show this help",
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
  local cfg = win_config(#lines, width)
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

local function clamp_cursor()
  local n = math.max(vim.api.nvim_buf_line_count(buf), 1)
  local row = vim.api.nvim_win_get_cursor(win)[1]
  if row > n then
    vim.api.nvim_win_set_cursor(win, { n, 0 })
  elseif row < 1 then
    vim.api.nvim_win_set_cursor(win, { 1, 0 })
  end
end

local function refresh()
  local n = render()
  clamp_cursor()
  local cfg = win_config(n, content_width())
  vim.api.nvim_win_set_config(win, cfg)
end

local function delete_current()
  local idx = cursor_index()
  if not idx then
    return
  end
  local locs = store.list()
  local loc = locs[idx]
  if loc then
    store.remove(loc.id)
    store.notify("Deleted " .. vim.fs.basename(loc.file) .. ":" .. loc.line)
  end
  if #store.list() == 0 then
    M.close()
  else
    refresh()
  end
end

local function rename_current()
  local idx = cursor_index()
  if not idx then
    return
  end
  local loc = store.list()[idx]
  if not loc then
    return
  end
  -- Close before prompting to avoid focus / float conflicts; reopen afterward to refresh.
  M.close()
  vim.ui.input({
    prompt = "Waymark label: ",
    default = loc.label or "",
  }, function(input)
    if type(input) == "string" then
      store.rename(loc.id, vim.trim(input))
    end
    M.open()
  end)
end

local function save_snapshot()
  local default = store.current_snapshot() or ""
  M.close()
  vim.ui.input({ prompt = "Save waymarks as: ", default = default }, function(name)
    if name and vim.trim(name) ~= "" then
      local ok, err = store.save_snapshot(name)
      store.notify(ok and ("Saved waymarks as " .. vim.trim(name)) or err, ok and vim.log.levels.INFO or vim.log.levels.WARN)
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

local function move_current(delta)
  local idx = cursor_index()
  if not idx then
    return
  end
  local locs = store.list()
  local loc = locs[idx]
  local target = locs[idx + delta]
  if not loc or not target then
    return
  end
  store.move(loc.id, target.index)
  refresh()
  -- Keep the cursor on the moved entry.
  vim.api.nvim_win_set_cursor(win, { idx + delta, 0 })
end

local function jump_current()
  local idx = cursor_index()
  local loc = idx and store.list()[idx]
  M.close()
  if loc then
    navigation.jump(loc)
  end
end

function M.close()
  close_help()
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_win_close(win, true)
  end
  win = nil
  if buf and vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_delete(buf, { force = true })
  end
  buf = nil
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
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].filetype = "waymark"

  local n = render()
  local cfg = win_config(n, content_width())
  win = vim.api.nvim_open_win(buf, true, cfg)
  vim.cmd.stopinsert()
  vim.wo[win].cursorline = true
  vim.wo[win].wrap = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.api.nvim_win_set_cursor(win, { 1, 0 })
  vim.api.nvim_create_autocmd("User", {
    pattern = "WaymarkSymbolChanged",
    group = vim.api.nvim_create_augroup("waymark-ui", { clear = true }),
    callback = function()
      if M.is_open() then
        store.pull_extmarks()
        refresh()
      end
    end,
  })

  local function map(key, fn, desc)
    vim.keymap.set("n", key, fn, { buffer = buf, desc = "Waymark: " .. desc, nowait = true })
  end

  map("q", M.close, "close")
  map("<Esc>", M.close, "close")
  map("?", show_help, "show help")
  map("<CR>", jump_current, "jump")
  map("dd", delete_current, "delete")
  map("C", function()
    local count = store.clear()
    M.close()
    store.notify(("Cleared the current set (removed %d marks)"):format(count), vim.log.levels.INFO)
  end, "clear current set")
  map("R", rename_current, "rename")
  map("s", save_snapshot, "save snapshot")
  map("S", save_existing_snapshot, "save to existing snapshot")
  map("l", load_snapshot, "load snapshot")
  map("J", function()
    move_current(1)
  end, "move down")
  map("K", function()
    move_current(-1)
  end, "move up")
  map("U", function()
    store.compact()
    refresh()
  end, "compact numbers")

  -- Clean up when the associated window closes, including via :q or other commands.
  vim.api.nvim_create_autocmd("WinClosed", {
    buffer = buf,
    once = true,
    callback = function()
      vim.schedule(function()
        if win and not vim.api.nvim_win_is_valid(win) then
          close_help()
          win = nil
          buf = nil
          prev_win = nil
        end
      end)
    end,
  })
end

return M
