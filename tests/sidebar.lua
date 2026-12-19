-- Run: nvim --headless -u NONE -i NONE -n -l tests/sidebar.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp .. "/.git", "p")
tmp = vim.uv.fs_realpath(tmp)
vim.opt.rtp:prepend(root)
vim.env.XDG_DATA_HOME = tmp .. "/data"
vim.cmd.cd(tmp)
vim.g.mapleader = " "
vim.cmd("filetype plugin on")
vim.o.columns = 120
vim.o.lines = 40

local api = vim.api
local file_a = tmp .. "/a.lua"
local file_b = tmp .. "/b.lua"
vim.fn.writefile({ "alpha one", "alpha two", "alpha three", "alpha four", "alpha five" }, file_a)
vim.fn.writefile({ "beta one", "beta two", "beta three", "beta four" }, file_b)

vim.cmd.edit(file_a)
local wm = require("waymark")
wm.setup()
local store = wm.store
local sidebar = require("waymark.sidebar")
local ui = require("waymark.ui")

local function eq(actual, expected, msg)
  assert(
    vim.deep_equal(actual, expected),
    (msg and (msg .. ": ") or "") .. "expected " .. vim.inspect(expected) .. ", got " .. vim.inspect(actual)
  )
end

local function press(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
end

local function find_sidebar_win()
  for _, w in ipairs(api.nvim_tabpage_list_wins(0)) do
    if sidebar.is_sidebar_win(w) then
      return w
    end
  end
  return nil
end

local function sidebar_lines(swin)
  return api.nvim_buf_get_lines(api.nvim_win_get_buf(swin), 0, -1, false)
end

local function sidebar_extmarks(swin, ns_name, row)
  local ns = api.nvim_get_namespaces()[ns_name]
  return vim.tbl_filter(function(mark)
    return mark[2] == row - 1
  end, api.nvim_buf_get_extmarks(api.nvim_win_get_buf(swin), ns, 0, -1, { details = true }))
end

-- Seed marks across two files with rich Markdown notes.
local m1 = store.set_index(1, file_a, 2, 7, "alpha two")
local m2 = store.set_index(2, file_b, 3, 6, "beta three")
local doc = table.concat({
  "# Overview",
  "",
  "- @1   alpha two",
  "  - @2   beta three",
  "",
  "Compare @1 and @2 before editing.",
  "- @999   unknown",
}, "\n")
store.replace_state({ m1, m2 }, doc)

local code_win = api.nvim_get_current_win()
api.nvim_win_set_cursor(code_win, { 1, 0 })

-- 1. \z opens a read-only sidebar on the right and keeps focus in the original window.
press("\\z")
assert(sidebar.is_open(), "sidebar should open on \\z")
eq(api.nvim_get_current_win(), code_win, "focus should remain in original code window")

local swin = assert(find_sidebar_win(), "sidebar window should exist in current tab")
local sbuf = api.nvim_win_get_buf(swin)
eq(vim.bo[sbuf].modifiable, false, "sidebar should be read-only")
eq(vim.bo[sbuf].filetype, "markdown", "sidebar should render markdown")
eq(vim.wo[swin].winfixwidth, true, "sidebar should fix width")
eq(table.concat(sidebar_lines(swin), "\n"), doc, "sidebar should show stored markdown")
assert(api.nvim_win_get_position(swin)[2] > api.nvim_win_get_position(code_win)[2], "sidebar should default to right")
assert(vim.wo[swin].winbar:find("Waymarks [q] · 2 marks", 1, true), "winbar should show symbol and count")

-- Tree guide and EOL location virtual text are rendered.
assert(#sidebar_extmarks(swin, "waymark-sidebar-tree", 4) > 0, "tree guide should render on nested mark")
local line3_marks = sidebar_extmarks(swin, "waymark-sidebar", 3)
local has_loc = false
for _, m in ipairs(line3_marks) do
  if m[4].virt_text and m[4].virt_text[1][1]:find("a.lua:2", 1, true) then
    has_loc = true
  end
end
assert(has_loc, "EOL location hint should appear on mark line")

-- 2. \z again toggles sidebar closed.
press("\\z")
assert(not sidebar.is_open(), "second \\z should close sidebar")
eq(api.nvim_get_current_win(), code_win, "focus should stay on code window after close")

-- 3. Focus sidebar and press <CR> on mark definition line -> jump across files, keep sidebar open.
press("\\z")
swin = assert(find_sidebar_win())
api.nvim_set_current_win(swin)
api.nvim_win_set_cursor(swin, { 4, 0 }) -- "  - @2   beta three"
press("<CR>")
assert(sidebar.is_open(), "sidebar should remain open after jumping")
eq(api.nvim_get_current_win(), code_win, "focus should move to code window on jump")
eq(store.buf_path(0), file_b, "code window should open mark 2's file")
eq(api.nvim_win_get_cursor(code_win), { 3, 5 }, "cursor should jump to exact line:col of mark 2")

-- 4. Inline @N references: cursor on @2 jumps to @2; cursor elsewhere on line jumps to first (@1).
api.nvim_set_current_win(swin)
local ref_line = sidebar_lines(swin)[6]
api.nvim_win_set_cursor(swin, { 6, 0 }) -- before @1 -> jumps to @1
press("<CR>")
eq(api.nvim_get_current_win(), code_win)
eq(store.buf_path(0), file_a)
eq(api.nvim_win_get_cursor(code_win), { 2, 6 })

api.nvim_set_current_win(swin)
api.nvim_win_set_cursor(swin, { 6, ref_line:find("@2") - 1 }) -- on @2 -> jumps to @2
press("<CR>")
eq(api.nvim_get_current_win(), code_win)
eq(store.buf_path(0), file_b)
eq(api.nvim_win_get_cursor(code_win), { 3, 5 })

-- 5. Pressing <CR> on heading / blank / unknown line stays in sidebar.
api.nvim_set_current_win(swin)
api.nvim_win_set_cursor(swin, { 1, 0 }) -- "# Overview"
press("<CR>")
eq(api.nvim_get_current_win(), swin, "heading line should not jump")
api.nvim_win_set_cursor(swin, { 7, 0 }) -- "- @999   unknown"
press("<CR>")
eq(api.nvim_get_current_win(), swin, "unknown mark line should not jump")

-- 6. External mutations auto-refresh the sidebar.
api.nvim_set_current_win(code_win)
api.nvim_win_set_cursor(code_win, { 1, 0 })
press(" zz") -- add mark 3 at b.lua:1
local after_add = table.concat(sidebar_lines(swin), "\n")
assert(after_add:find("- @3   beta one", 1, true), "sidebar should refresh when adding a mark")
assert(vim.wo[swin].winbar:find("Waymarks [q] · 3 marks", 1, true))

-- Code edits shift extmark; entering sidebar updates displayed line number and jumps to shifted line.
api.nvim_buf_set_lines(api.nvim_win_get_buf(code_win), 0, 0, false, { "inserted line" })
api.nvim_set_current_win(swin)
local shifted_ok = false
for _, m in ipairs(sidebar_extmarks(swin, "waymark-sidebar", 4)) do
  if m[4].virt_text and m[4].virt_text[1][1]:find("b.lua:4", 1, true) then
    shifted_ok = true
  end
end
assert(shifted_ok, "sidebar should pull updated extmark line on WinEnter")
api.nvim_win_set_cursor(swin, { 4, 0 })
press("<CR>")
eq(api.nvim_win_get_cursor(code_win), { 4, 5 }, "jump should land on shifted extmark line")

-- Switching symbol refreshes sidebar.
store.select_symbol("w")
eq(sidebar_lines(swin), { "" }, "switching to empty set w should refresh sidebar")
assert(vim.wo[swin].winbar:find("Waymarks [w] · 0 marks", 1, true))
store.select_symbol("q")
assert(vim.wo[swin].winbar:find("Waymarks [q] · 3 marks", 1, true))

-- 7. Opening manager from sidebar via 'e' and jumping from manager does NOT overwrite sidebar.
api.nvim_set_current_win(swin)
press("e")
assert(ui.is_open(), "e in sidebar should open floating manager")
api.nvim_win_set_cursor(0, { 3, 0 }) -- mark 1 in manager
press("<CR>")
assert(not ui.is_open())
assert(sidebar.is_open(), "sidebar should remain open")
eq(api.nvim_get_current_win(), code_win, "manager jump from sidebar should land in code window")
eq(store.buf_path(0), file_a)
assert(
  api.nvim_buf_get_name(api.nvim_win_get_buf(swin)):find("waymark://sidebar/", 1, true),
  "sidebar buffer must remain intact"
)

-- 8. gm toggles markdown/raw mode; q closes sidebar and returns focus to code window.
api.nvim_set_current_win(swin)
press("gm")
eq(vim.bo[api.nvim_win_get_buf(swin)].filetype, "waymark")
press("gm")
eq(vim.bo[api.nvim_win_get_buf(swin)].filetype, "markdown")
press("q")
assert(not sidebar.is_open(), "q should close sidebar")
eq(api.nvim_get_current_win(), code_win, "closing focused sidebar should restore focus to code window")

-- 9. Fallback target window creation when sidebar is the sole window.
press("\\z")
swin = assert(find_sidebar_win())
api.nvim_win_close(code_win, true)
eq(#api.nvim_tabpage_list_wins(0), 1, "sidebar should be the only window")
api.nvim_win_set_cursor(swin, { 3, 0 }) -- mark 1
press("<CR>")
eq(#api.nvim_tabpage_list_wins(0), 2, "jumping with no code window should create a split")
assert(not sidebar.is_sidebar_win(api.nvim_get_current_win()), "focus should be in newly created code window")
eq(store.buf_path(0), file_a)
code_win = api.nvim_get_current_win()

-- 10. Tabpage handling: \z in a new tab moves sidebar to the new tab.
vim.cmd("tabnew " .. vim.fn.fnameescape(file_b))
local tab2_win = api.nvim_get_current_win()
press("\\z")
assert(sidebar.is_open())
local tab2_swin = assert(find_sidebar_win(), "sidebar should open in the new tab")
eq(api.nvim_get_current_win(), tab2_win, "focus should stay on new tab's code window")
api.nvim_set_current_win(tab2_swin)
api.nvim_win_set_cursor(tab2_swin, { 3, 0 })
press("<CR>")
eq(api.nvim_get_current_win(), tab2_win)
eq(store.buf_path(0), file_a)
sidebar.close()
vim.cmd("tabclose")

-- 11. Custom config: left position, custom width, focus = true, and keys.sidebar = false.
wm.setup({ sidebar = { position = "left", width = 30, focus = true } })
press("\\z")
swin = assert(find_sidebar_win())
eq(api.nvim_get_current_win(), swin, "focus = true should focus sidebar on open")
eq(api.nvim_win_get_width(swin), 30, "custom width should apply")
assert(
  api.nvim_win_get_position(swin)[2] < api.nvim_win_get_position(code_win)[2],
  "left position should place sidebar on left"
)
sidebar.close()

vim.keymap.del("n", "\\z")
wm.setup({ keys = { sidebar = false } })
eq(vim.fn.maparg("\\z", "n"), "", "keys.sidebar = false should not map \\z")

print("SIDEBAR: OK")
