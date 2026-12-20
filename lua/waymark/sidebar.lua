-- Read-only sidebar: persistent vertical split showing the current set's Markdown outline.

local store = require("waymark.store")
local navigation = require("waymark.navigation")
local tree = require("waymark.tree")
local md = require("waymark.markdown")
local view_util = require("waymark.view")

local M = {}

local hl_ns = vim.api.nvim_create_namespace("waymark-sidebar")
local tree_ns = vim.api.nvim_create_namespace("waymark-sidebar-tree")
local augroup = vim.api.nvim_create_augroup("waymark-sidebar", { clear = true })

local win = nil
local buf = nil
local target_win = nil
local current = nil
local guides = {}
local md_enabled = nil
local tree_enabled = false
local symbol = nil

local function sidebar_config()
  local wm = require("waymark")
  return vim.tbl_extend("force", wm.manager, wm.sidebar)
end

local function resolve_width(w)
  local columns = vim.o.columns
  if type(w) == "number" and w > 0 and w < 1 then
    w = math.floor(columns * w)
  end
  w = math.floor(tonumber(w) or 40)
  return math.max(15, math.min(w, math.max(15, columns - 10)))
end

local function is_normal_win(w)
  if not w or w == win or not vim.api.nvim_win_is_valid(w) then
    return false
  end
  if vim.api.nvim_win_get_tabpage(w) ~= vim.api.nvim_get_current_tabpage() then
    return false
  end
  return vim.api.nvim_win_get_config(w).relative == ""
end

local function winbar_text(count)
  return (" Waymarks [%s] · %d marks "):format(store.current_symbol(), count)
end

function M.is_open()
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

function M.is_sidebar_win(w)
  return M.is_open() and w == win
end

M.foldexpr = view_util.foldexpr

function M.foldtext()
  return view_util.foldtext(guides)
end

local function decorate(view)
  if M.is_open() then
    vim.wo[win].winbar = winbar_text(#view.marks)
  end
  guides = view_util.decorate(buf, hl_ns, tree_ns, view, {
    win = win,
    tree_enabled = tree_enabled,
    empty_hint = "No waymarks — <leader>zz: add, q: close",
    wrap_hint = true,
  })
end

local function render(reset_cursor)
  if not M.is_open() or not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  store.pull_extmarks()
  local marks = vim.deepcopy(store.list())
  local sources = {}
  for _, loc in ipairs(marks) do
    sources[loc.index] = loc
  end
  local lines = vim.split(store.markdown(), "\n", { plain = true })
  local cursor = not reset_cursor and symbol == store.current_symbol() and vim.api.nvim_win_get_cursor(win) or nil

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  symbol = store.current_symbol()
  local view = md.scan(lines, sources)
  view.marks = marks
  current = view
  decorate(view)

  local row = cursor and math.min(cursor[1], #lines) or 1
  local col = cursor and math.min(cursor[2], math.max(0, #(lines[row] or "") - 1)) or 0
  pcall(vim.api.nvim_win_set_cursor, win, { row, col })
end

local function apply_markdown(enabled)
  md_enabled, tree_enabled = view_util.apply_markdown(buf, win, enabled, md_enabled, sidebar_config())
  if current then
    decorate(current)
  end
end

function M.resolve_target_win()
  if is_normal_win(target_win) then
    return target_win
  end
  local fallback = nil
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if is_normal_win(w) then
      local b = vim.api.nvim_win_get_buf(w)
      if vim.bo[b].buftype == "" then
        target_win = w
        return w
      end
      fallback = fallback or w
    end
  end
  if fallback then
    target_win = fallback
    return fallback
  end
  if not M.is_open() then
    return nil
  end
  local cfg = sidebar_config()
  local side = cfg.position == "left" and "right" or "left"
  local new_buf = vim.api.nvim_create_buf(true, false)
  local dest = vim.api.nvim_open_win(new_buf, false, { split = side, win = win })
  pcall(vim.api.nvim_win_set_width, win, resolve_width(cfg.width))
  target_win = dest
  return dest
end

local function jump_current()
  if not M.is_open() or not current then
    return false
  end
  local selected = md.ref_at_cursor(current, vim.api.nvim_win_get_cursor(win))
  local loc = selected and store.get_index(selected.index)
  if not loc then
    return false
  end
  local dest = M.resolve_target_win()
  if not dest or not vim.api.nvim_win_is_valid(dest) then
    return false
  end
  target_win = dest
  vim.api.nvim_set_current_win(dest)
  return navigation.jump(loc)
end

local function clear_state()
  vim.api.nvim_clear_autocmds({ group = augroup })
  view_util.detach(buf)
  win = nil
  buf = nil
  current = nil
  guides = {}
  md_enabled = nil
  tree_enabled = false
  symbol = nil
end

function M.close()
  local prev = target_win
  local was_focused = M.is_open() and vim.api.nvim_get_current_win() == win
  local old_win, old_buf = win, buf
  clear_state()
  target_win = nil
  if old_win and vim.api.nvim_win_is_valid(old_win) then
    pcall(vim.api.nvim_win_close, old_win, true)
  end
  if old_buf and vim.api.nvim_buf_is_valid(old_buf) then
    pcall(vim.api.nvim_buf_delete, old_buf, { force = true })
  end
  if was_focused and is_normal_win(prev) then
    pcall(vim.api.nvim_set_current_win, prev)
  end
end

function M.refresh()
  render(false)
end

function M.open()
  store.ensure_loaded()
  store.pull_extmarks()
  local cfg = sidebar_config()
  local origin = vim.api.nvim_get_current_win()

  if M.is_open() then
    if vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then
      if is_normal_win(origin) then
        target_win = origin
      end
      render(false)
      if cfg.focus then
        vim.api.nvim_set_current_win(win)
      end
      return
    end
    M.close()
  end

  target_win = is_normal_win(origin) and origin or nil

  buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].buflisted = false
  vim.bo[buf].swapfile = false
  vim.bo[buf].undofile = false
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_set_name(buf, "waymark://sidebar/" .. buf)

  tree.highlights()
  local side = cfg.position == "left" and "left" or "right"
  win = vim.api.nvim_open_win(buf, cfg.focus == true, {
    split = side,
    win = -1,
    width = resolve_width(cfg.width),
  })

  vim.wo[win].winfixwidth = true
  vim.wo[win].cursorline = true
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].foldtext = [[v:lua.require'waymark.sidebar'.foldtext()]]

  md_enabled, tree_enabled, guides = nil, false, {}
  render(true)
  apply_markdown(cfg.markdown)

  vim.api.nvim_clear_autocmds({ group = augroup })
  vim.api.nvim_create_autocmd("User", {
    pattern = "WaymarkChanged",
    group = augroup,
    callback = function(ev)
      if M.is_open() and (not ev.data or not ev.data.symbol or ev.data.symbol == store.current_symbol()) then
        render(false)
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    pattern = "WaymarkSymbolChanged",
    group = augroup,
    callback = function()
      if M.is_open() then
        render(true)
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinEnter", {
    buffer = buf,
    group = augroup,
    callback = function()
      local prev = vim.fn.win_getid(vim.fn.winnr("#"))
      if is_normal_win(prev) and vim.bo[vim.api.nvim_win_get_buf(prev)].buftype == "" then
        target_win = prev
      end
      render(false)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    buffer = buf,
    group = augroup,
    once = true,
    callback = function(ev)
      vim.schedule(function()
        if buf == ev.buf and win and not vim.api.nvim_win_is_valid(win) then
          clear_state()
          target_win = nil
        end
      end)
    end,
  })

  local function map(key, fn, desc)
    vim.keymap.set("n", key, fn, { buffer = buf, desc = "Waymark: " .. desc, nowait = true })
  end

  map("<CR>", jump_current, "jump")
  map("q", M.close, "close sidebar")
  map("gm", function()
    apply_markdown(not md_enabled)
  end, "toggle Markdown")
  map("r", M.refresh, "refresh sidebar")
  map("e", function()
    require("waymark.ui").open()
  end, "open manager")
end

function M.toggle()
  if M.is_open() and vim.api.nvim_win_get_tabpage(win) == vim.api.nvim_get_current_tabpage() then
    M.close()
  else
    M.open()
  end
end

return M
