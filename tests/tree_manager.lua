-- Run: nvim --headless -u NONE -i NONE -n -l tests/tree_manager.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp .. "/.git", "p")
tmp = vim.uv.fs_realpath(tmp)
vim.opt.rtp:prepend(root)
vim.env.XDG_DATA_HOME = tmp .. "/data"
vim.cmd.cd(tmp)
vim.g.mapleader = " "
local api = vim.api
local file = tmp .. "/main.lua"
local lines = {}
for n = 1, 40 do
  lines[n] = "return " .. n
end
vim.fn.writefile(lines, file)
vim.cmd.edit(file)
local source = api.nvim_get_current_buf()
local wm = require("waymark")
wm.setup()
local store, ui = wm.store, require("waymark.ui")
local dir = vim.fn.stdpath("data") .. "/waymark/"
local hash = vim.fn.sha256(store.project_root()):sub(1, 16)
local project = dir .. hash .. ".json"
local snapshots = dir .. "snapshots/" .. hash .. "/"

local function eq(actual, expected)
  assert(vim.deep_equal(actual, expected), "expected " .. vim.inspect(expected) .. ", got " .. vim.inspect(actual))
end

local function press(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
end

local function field(key, locations)
  return vim.tbl_map(function(loc)
    return loc[key]
  end, locations or store.list())
end

local function read(path)
  return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
end

local function text()
  return api.nvim_buf_get_lines(0, 0, -1, false)
end

local function rendered(row, width)
  vim.cmd("redraw!")
  -- The first redraw may expose the float grid before screen composition.
  local pos = api.nvim_win_get_position(0)
  if vim.fn.screenstring(1, 1) == "╭" then
    pos = { 0, 0 }
  end
  local line = ""
  for col = 1, width do
    line = line .. vim.fn.screenstring(pos[1] + row + 1, pos[2] + col + 1)
  end
  return line
end

-- A read-only visit, including a jump, must not compact sparse numbers.
ui.open()
eq(text(), { "" })
local cfg = api.nvim_win_get_config(0)
eq(cfg.width, math.min(vim.o.columns - 4, math.max(72, math.floor(vim.o.columns * 0.78))))
eq(cfg.height, math.min(vim.o.lines - 4, math.max(18, math.floor(vim.o.lines * 0.72))))
eq(cfg.title[1][1], " Waymarks [q] · 0 marks ")
assert(cfg.footer[1][1]:find(":w: save", 1, true))
press("q")
for _, n in ipairs({ 8, 5, 9, 2, 7 }) do
  store.set_index(n, file, n, 3, "mark " .. n)
end
local original = vim.deepcopy(store.list())
ui.open()
eq(vim.bo.buftype, "acwrite")
eq({ vim.bo.shiftwidth, vim.bo.tabstop, vim.bo.expandtab }, { 2, 2, true })
press("2G<CR>")
eq(api.nvim_win_get_cursor(0), { 5, 2 })
eq(store.last_id(), original[2].id)
eq(field("index"), { 8, 5, 9, 2, 7 })
ui.open()
press("ggA edited<Esc>")
eq(store.list()[1].label, "mark 8 edited")
press("uq")
eq(store.list()[1].label, "mark 8")
-- Restore the sparse fixture after committing the label undo.
store.replace_locations(vim.deepcopy(original))

-- Use actual Normal/Visual operations, including undo across decorations.
ui.open()
local before = text()
press("2G>>")
eq(vim.fn.indent(2), 2)
press("<<")
eq(text(), before)
press("2GV2j>")
press("3G>>")
eq(text()[3], "    " .. before[3])
api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
eq(rendered(1, 10), "8   mark 8")
eq(rendered(2, 13), "├─ 5   mark 5")
eq(rendered(3, 16), "│  └─ 9   mark 9")
eq(rendered(4, 13), "└─ 2   mark 2")
press("ggza")
eq(vim.fn.foldclosedend(1), 4)
eq(vim.fn.foldtextresult(1), "8   mark 8  … +3")
press("za")
press("gm") -- Raw mode always uses indentation folds, even with a Markdown parser.
eq(rendered(2, 5), "  - @")
press("ggza")
eq(vim.fn.foldclosedend(1), 4)
eq(vim.fn.foldtextresult(1), before[1] .. "  … +3")
press("za")
eq(vim.fn.foldclosed(1), -1)
press("2Gza")
eq(vim.fn.foldclosedend(2), 3)
press("zR")
local nested = text()
press("2G2dd")
eq(#text(), 3)
press("p")
eq(text(), { nested[1], nested[4], nested[2], nested[3], nested[5] })
press("u")
eq(#text(), 3)
press("<C-r>")
eq(text()[3], nested[2])
press("3GA: a  b()  中文<Esc>")
eq(store.list()[3].label, "mark 5: a  b()  中文")
eq(text()[3], nested[2] .. ": a  b()  中文")
vim.cmd.write()
press("q")
eq(field("line"), { 8, 2, 5, 9, 7 })
eq(field("depth"), { 0, 1, 1, 2, 0 })
eq(field("index"), { 1, 2, 3, 4, 5 })
eq(store.list()[3].ext, original[2].ext)
eq(store.list()[3].id, original[2].id)

-- Insert after the entire subtree, then after a nested parent and a leaf.
press(" !10G0 zz")
eq(field("line"), { 8, 2, 5, 9, 10, 7 })
press(" #11G0 zz12G0 zz")
eq(field("line"), { 8, 2, 5, 9, 11, 12, 10, 7 })
eq(field("depth"), { 0, 1, 1, 2, 1, 1, 0, 0 })
eq(field("index"), { 1, 2, 3, 4, 7, 8, 6, 5 })
press("]z")
eq(vim.fn.line("."), 10)
press("[z")
eq(vim.fn.line("."), 12)
press(" %]z")
eq(vim.fn.line("."), 8)
press("[z")
eq(vim.fn.line("."), 7)
press("11G0 zz")
eq(store.last_id(), store.get_index(7).id)
store.remove(store.get_index(8).id)
press("13G0 zz")
eq(store.list()[6].index, 8)
eq(store.list()[6].depth, 1)
press(" 314G0V 9")
eq(store.list()[5].index, 9)
eq(store.list()[5].depth, 1)
press("15G0V 3")
eq(store.list()[3].id, original[2].id)
eq(store.list()[3].depth, 1)
eq(store.last_id(), original[2].id)
local order = field("index")
store.init()
eq(field("index"), order)
eq(read(project).version, 5)

-- Clone identity, independent extmarks, duplicate-position navigation.
ui.open()
press("ggyyP")
vim.cmd.write()
local locs = store.list()
eq(locs[1].id, original[1].id)
assert(locs[1].id ~= locs[2].id and locs[1].ext.id ~= locs[2].ext.id)
eq({ locs[2].file, locs[2].col }, { file, 3 })
eq(#api.nvim_buf_get_extmarks(source, store.ns(), 0, -1, {}), #locs)
for i, line in ipairs(text()) do
  eq(line:match("^%s*%- @(%d+)"), tostring(i))
end
press("gg<CR>]z")
eq(store.last_id(), locs[2].id)
press("]z")
eq(store.last_id(), locs[3].id)

-- Preserve blank/damaged rows, clear a label, normalize stored depths.
ui.open()
api.nvim_buf_set_lines(0, 0, -1, false, { "  - @2     root  ", "", "bad", "- @999 unknown", "            - @1" })
vim.cmd.write()
eq(field("depth"), { 0, 1 })
eq(field("id"), { locs[2].id, locs[1].id })
eq(store.list()[1].label, "  root  ")
eq(store.list()[2].label, nil)
eq(#text(), 5)
press("ggdd")
press("u")
press("<Esc>")
eq(#store.list(), 2)
eq(#api.nvim_buf_get_extmarks(source, store.ns(), 0, -1, {}), 2)

-- Deep trees and sparse slots survive both formats.
store.clear()
local deep = {}
for i = 1, 30 do
  deep[i] = { file = file, line = i, col = 1, depth = i - 1, index = i, label = "level " .. i }
end
store.replace_locations(deep)
store.set_index(42, file, 31, 1)
eq(store.list()[31].depth, 29)
assert(store.save_snapshot("deep"))
eq(read(snapshots .. "deep.json").version, 3)
store.init()
eq(store.list()[30].depth, 29)
store.clear()
assert(store.load_snapshot("deep"))
eq(store.get_index(42).depth, 29)
eq(store.list()[30].label, "level 30")

-- Legacy lists were ordered by slot and have no depth.
local legacy = {
  { id = "five", index = 5, file = file, line = 5 },
  { id = "two", index = 2, file = file, line = 2 },
}
vim.fn.writefile({ vim.json.encode({ version = 3, symbols = { q = legacy } }) }, project)
vim.fn.writefile({ vim.json.encode({ version = 1, locations = legacy }) }, snapshots .. "old.json")
store.init()
eq(field("index"), { 2, 5 })
eq(field("depth"), { 0, 0 })
local old = assert(store.read_snapshot("old"))
eq(field("index", old), { 2, 5 })
eq(field("depth", old), { 0, 0 })

-- Undo past explicit renumbering, then branch with a new label edit.
ui.open()
local sparse = text()
vim.cmd.write()
eq(field("index"), { 1, 2 })
press("u")
eq(text(), sparse)
api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
press("2GArestored<Esc>q")
eq(field("id"), { "two", "five" })
eq(store.list()[2].label, "restored")

-- A group switch commits pending edits to the original group only.
ui.open()
press("2G>>")
wm.select_symbol("w")
eq(text(), { "" })
wm.select_symbol("q")
eq(field("depth"), { 0, 1 })
press("q")
print("TREE MANAGER: OK")
