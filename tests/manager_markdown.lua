-- Run: nvim --headless -u NONE -i NONE -n -l tests/manager_markdown.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp .. "/.git", "p")
tmp = vim.uv.fs_realpath(tmp)
vim.opt.rtp:prepend(root)
vim.env.XDG_DATA_HOME = tmp .. "/data"
vim.cmd.cd(tmp)
vim.g.mapleader = " "
vim.cmd("filetype plugin on")
local api = vim.api
local file = tmp .. "/main.lua"
vim.fn.writefile({ "first", "second", "third", "fourth", "fifth" }, file)
vim.cmd.edit(file)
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
local function read(path)
  return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
end
local function text()
  return table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
end
local function edit(lines)
  api.nvim_buf_set_lines(0, 0, -1, false, lines)
  api.nvim_exec_autocmds("TextChanged", { buffer = 0 })
end
local function decorations(row, group)
  local ns = api.nvim_get_namespaces()["waymark-ui"]
  return vim.tbl_filter(function(mark)
    local d = mark[4]
    return mark[2] == row - 1
      and (d.hl_group == group or d.line_hl_group == group or (group == "virtual" and d.virt_text ~= nil))
  end, api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true }))
end

local first = store.set_index(1, file, 1, 1, "first").id
local second = store.set_index(2, file, 2, 1, "second").id
ui.open()
eq({ vim.bo.filetype, vim.wo.conceallevel, vim.wo.wrap, vim.bo.textwidth }, { "markdown", 2, true, 0 })
assert(not vim.bo.formatoptions:find("[tcro]"))
eq(decorations(1, "WaymarkLabel")[1][4].priority, 90)
press("gm")
eq({ vim.bo.filetype, vim.wo.conceallevel }, { "waymark", 0 })
press("gm")
eq({ vim.bo.filetype, vim.wo.conceallevel }, { "markdown", 2 })
local paragraph = "先看 @1 再看 @2"
local lines = {
  "# Review",
  "",
  paragraph,
  "- @1   **first**",
  "  - @2   `second`",
  "  > quoted",
  "",
  "- note",
  "- [ ] todo",
  "1. item",
  "```lua",
  "return 42",
  "```",
  "",
}
edit(lines)
local refs = decorations(3, "WaymarkIndex")
eq(#refs, 2)
eq(refs[2][3], paragraph:find("@2") - 1)
local hint = decorations(3, "virtual")[1][4]
eq(hint.virt_text_pos, "eol")
eq({ hint.virt_text[1][1], hint.virt_text[2][1] }, { "  main.lua:1", ", main.lua:2" })
vim.cmd.write()
press("gg<CR>j<CR>")
assert(ui.is_open())
press("q")
local expected = table.concat(lines, "\n")
local project_doc = read(project)
eq(project_doc.version, 5)
eq(#project_doc.symbols.q.marks, 2)
eq(project_doc.symbols.q.markdown, expected)
eq(project_doc.symbols.w, { marks = {}, markdown = "" })
store.init()
ui.open()
eq(text(), expected)
api.nvim_win_set_cursor(0, { 3, paragraph:find("@2") - 1 })
press("<CR>")
eq(api.nvim_win_get_cursor(0), { 2, 0 })
eq(#store.list(), 2)
eq({ store.get_index(2).id, store.get_index(2).depth, store.get_index(2).label }, { second, 1, "`second`" })

-- Snapshot picker data includes notes and counts only locations.
assert(store.save_snapshot("alpha"))
eq(read(snapshots .. "alpha.json").version, 3)
assert(store.rename_snapshot("alpha", "review"))
store.clear()
assert(store.load_snapshot("review"))
eq(store.markdown(), expected)
package.loaded.snacks = {
  picker = function(opts)
    return { opts = opts }
  end,
}
local item = require("waymark.picker").snapshots().opts.items[1]
eq(item.text, "review  (2 marks)")
eq(item.preview.ft, "markdown")
assert(item.preview.text:find("# Review\n\n" .. paragraph .. "  main.lua:1  main.lua:2", 1, true))

-- External actions should leave prose, child notes and blank lines alone.
store.set_last_id(first)
press("3G0 zz")
table.insert(lines, 7, "- @3   third")
eq(store.markdown(), table.concat(lines, "\n"))
press("4G0V 2")
lines[5] = "  - @2   fourth"
eq(store.markdown(), table.concat(lines, "\n"))
store.rename(first, "new % label")
lines[4] = "- @1   new % label"
eq(store.markdown(), table.concat(lines, "\n"))
store.remove(second)
table.remove(lines, 5)
eq(store.markdown(), table.concat(lines, "\n"))
store.move(first, 3)
assert(store.markdown():find("先看 @3 再看 @2\n- @3   new % label", 1, true))
store.compact()
eq(store.get_index(2).id, first)
assert(store.markdown():find("先看 @2 再看 @2", 1, true))

ui.open()
local mixed = {
  "- @2   new",
  "@1   other",
  "see @2, @1; user@1.com @2x _@2 @1_",
  "- @999 unknown",
  "- 999 items",
  "1. item",
  "@alice",
  "foo@123.com",
}
edit(mixed)
for i = 1, #mixed do
  eq(#decorations(i, "WaymarkInvalidLine"), i == 4 and 1 or 0)
end
eq(#decorations(3, "WaymarkIndex"), 2)
vim.cmd.write()
mixed[1], mixed[2], mixed[3] = "- @1   new", "- @2   other", "see @1, @2; user@1.com @2x _@2 @1_"
eq(text(), table.concat(mixed, "\n"))
eq(store.get_index(1).id, first)
press("q")

-- Repeated inline-only references retain identity and never clone.
ui.open()
edit({ "- @1   new", "See @2 and @2" })
press("q")
eq(#store.list(), 2)
eq(store.get_index(2).label, "other")
ui.open()
press("ggyyPq")
eq(#store.list(), 3)
eq(store.markdown(), "- @1   new\n- @3   new\nSee @2 and @2")
assert(store.get_index(1).ext.id ~= store.get_index(3).ext.id)
ui.open()
local initial = text()
press("ggA changed<Esc>Go# note<Esc>")
local changed = text()
eq(store.markdown(), changed)
press("uu")
eq(text(), initial)
press("<C-r><C-r>q")
eq(store.markdown(), changed)
-- A deleted slot is free for a clone, but a later inline reference reserves its slot.
ui.open()
edit({ "- @3   one", "- @3   copy", "see @2" })
press("q")
eq(store.markdown(), "- @3   one\n- @1   copy\nsee @2")
assert(store.get_index(1).id ~= first)
store.clear()
ui.open()
edit({ "# Notes", "", "Only notes" })
press("q")
store.init()
ui.open()
eq(text(), "# Notes\n\nOnly notes")
eq(#decorations(1, "virtual"), 0)
press("ggdG")
vim.cmd.write()
assert(decorations(1, "virtual")[1][4].virt_text[1][1]:find("No waymarks"))
press("q")
eq(store.markdown(), "")

-- Historical formats: pure conversion and the actual file readers.
local migrate = require("waymark.migrate")
local legacy = { { file = file, line = 5, index = 5, depth = 0 }, { file = file, line = 2, index = 2, depth = 1 } }
for version = 1, 4 do
  local data = { version = version }
  if version < 3 then
    data.locations = legacy
  else
    data.symbols, data.active_symbol = { w = legacy }, "w"
  end
  local doc = migrate.migrate_project(data, { "q", "w", "e", "r" })
  eq(doc.version, 5)
  local set = doc.symbols[doc.active_symbol]
  eq(set.markdown, nil)
  eq(set.marks[1].index, version < 4 and 2 or 5)
  eq(set.marks[2].depth, version < 4 and 0 or 1)
  eq(legacy[2].depth, 1)
  vim.fn.writefile({ vim.json.encode(data) }, project)
  store.init()
  ui.open()
  eq(text(), version < 4 and "- @2   \n- @5   " or "- @5   \n  - @2   ")
  press("q")
  ui.open()
  press("gg<CR>")
  assert(store.get_index(5) and store.get_index(2))
end
eq(migrate.migrate_snapshot({}), nil)
for version = 1, 2 do
  local data = { version = version, locations = legacy }
  local doc = migrate.migrate_snapshot(data)
  eq(doc.version, 3)
  eq(doc.marks[1].index, version == 1 and 2 or 5)
  eq(doc.marks[2].depth, version == 1 and 0 or 1)
  vim.fn.writefile({ vim.json.encode(data) }, snapshots .. "old.json")
  local saved = assert(store.read_snapshot_doc("old"))
  eq(saved.markdown, version == 1 and "- @2   \n- @5   " or "- @5   \n  - @2   ")
  assert(store.load_snapshot("old"))
  ui.open()
  eq(text(), saved.markdown)
  press("q")
end
wm.setup({ manager = { markdown = false, wrap = false, conceallevel = 1, concealcursor = "n" } })
ui.open()
eq({ vim.bo.filetype, vim.wo.wrap, vim.wo.conceallevel }, { "waymark", false, 0 })
press("gm")
eq({ vim.bo.filetype, vim.wo.conceallevel, vim.wo.concealcursor }, { "markdown", 1, "n" })
press("q")
eq(require("waymark.picker").snapshots().opts.items[1].preview.ft, "waymark")

-- Regression 1: unknown - @N / bare @N must never collide with :w renumbering, clones, or new marks.
wm.setup()
store.clear()
local real = store.set_index(2, file, 2, 1, "real").id
ui.open()
edit({ "- @1   unknown", "@1   bare unknown", "- @2   real" })
eq(#decorations(1, "WaymarkInvalidLine"), 1)
vim.cmd.write()
eq(text(), "- \\@1   unknown\n\\@1   bare unknown\n- @1   real")
press("Go# trailing note<Esc>q")
eq(#store.list(), 1)
eq(store.get_index(1).id, real)
eq(store.get_index(1).label, "real")
-- Cloning while an unknown - @1 exists must skip slot 1.
store.clear()
store.set_index(2, file, 2, 1, "orig")
ui.open()
edit({ "- @1   unknown", "- @2   orig", "- @2   copy" })
press("q")
eq(store.markdown(), "- @1   unknown\n- @2   orig\n- @3   copy")
eq(#store.list(), 3 - 1)
-- External add reusing slot 1 escapes an unknown - @1 instead of colliding.
store.add(file, 1, 1, "added")
eq(store.markdown(), "- \\@1   unknown\n- @2   orig\n- @1   added\n- @3   copy")
ui.open()
press("Go# check<Esc>q")
eq(#store.list(), 3)
eq(store.get_index(1).label, "added")

-- Regression 2: bare @N definitions sync with external remove/rename/update/insert.
store.clear()
local bare_id = store.set_index(1, file, 1, 1, "bare").id
ui.open()
edit({ "@1   bare" })
press("q")
store.rename(bare_id, "bare renamed")
eq(store.markdown(), "@1   bare renamed")
store.set_last_id(bare_id)
local child = store.add(file, 2, 1, "after bare")
eq(store.markdown(), "@1   bare renamed\n- @2   after bare")
store.remove(bare_id)
eq(store.markdown(), "- @2   after bare")
local reused = store.add(file, 3, 1, "reused")
eq(reused.index, 1)
eq(store.markdown(), "- @2   after bare\n- @1   reused")
ui.open()
press("Go# edit<Esc>q")
eq(#store.list(), 2)
eq(store.get_index(1).id, reused.id)
eq(store.get_index(1).label, "reused")
eq(child.index, 2)

-- Regression 3: compact() and move() keep marks[].label in sync with remapped @N in markdown.
store.clear()
local a_id = store.set_index(2, file, 2, 1, "see @1").id
local b_id = store.set_index(1, file, 1, 1, "back to @2").id
ui.open()
vim.cmd.write()
press("q")
eq(store.get_index(1).id, a_id)
eq(store.get_index(1).label, "see @2")
eq(store.get_index(2).id, b_id)
eq(store.get_index(2).label, "back to @1")
eq(store.markdown(), "- @1   see @2\n- @2   back to @1")
assert(store.move(a_id, 2))
eq(store.get_index(1).label, "back to @2")
eq(store.get_index(2).label, "see @1")
eq(store.markdown(), "- @1   back to @2\n- @2   see @1")

-- Regression 4: legacy migration assigns missing slots in original order before sorting.
local mixed_legacy = {
  { id = "five", index = 5, file = file, line = 5 },
  { id = "implicit_two", file = file, line = 2 },
  { id = "dup_two", index = 2, file = file, line = 3 },
  { id = "bad_row", file = "" },
}
local migrated_proj = migrate.migrate_project({ version = 3, symbols = { q = mixed_legacy } }, { "q", "w", "e", "r" })
eq(
  vim.tbl_map(function(m)
    return { m.id, m.index }
  end, migrated_proj.symbols.q.marks),
  { { "implicit_two", 2 }, { "dup_two", 3 }, { "five", 5 } }
)
local migrated_snap = migrate.migrate_snapshot({ version = 1, locations = mixed_legacy })
eq(
  vim.tbl_map(function(m)
    return { m.id, m.index }
  end, migrated_snap.marks),
  { { "implicit_two", 2 }, { "dup_two", 3 }, { "five", 5 } }
)
-- Notes and inline references do not consume branches or truncate a subtree.
store.clear()
for i = 1, 3 do
  store.set_index(i, file, i, 1, "mark")
end
ui.open()
local outline = { "- @1   root", "  - @2   first", "", "  > see @1", "  - @3   last" }
edit(outline)
vim.cmd.write()
local function guide(row)
  local ns = api.nvim_get_namespaces()["waymark-tree"]
  local marks = api.nvim_buf_get_extmarks(0, ns, { row - 1, 0 }, { row - 1, -1 }, { details = true })
  return marks[1] and marks[1][4].virt_text[1][1]
end
eq({ guide(2), guide(3), guide(4), guide(5) }, { "├─ ", "│  ", "│  ", "└─ " })
press("ggza")
eq(vim.fn.foldclosedend(1), 5)
press("za2G")
local in_insert
api.nvim_create_autocmd("InsertEnter", {
  buffer = 0,
  once = true,
  callback = function()
    in_insert = { guide(2) == nil, guide(5) }
  end,
})
press("A<Esc>")
eq(in_insert, { true, "└─ " })
eq(guide(2), "├─ ")
press("q")
eq(store.markdown(), table.concat(outline, "\n"))
wm.setup({ manager = { tree = false } })
ui.open()
eq(vim.bo.filetype, "markdown")
eq(guide(2), nil)
press("q")

-- Compatibility with external Markdown renderers (overlay bullets, conceallevel=0, anti-conceal).
wm.setup()
store.clear()
store.set_index(1, file, 1, 1, "root")
store.set_index(2, file, 2, 1, "child")
store.replace_state(store.list(), "- @1   root\n  - @2   child\n- plain bullet")
ui.open()
local ui_buf = api.nvim_get_current_buf()
local ui_win = api.nvim_get_current_win()
local ext_ns = api.nvim_create_namespace("mock-render-markdown")
local tree_ns = api.nvim_get_namespaces()["waymark-tree"]
api.nvim_buf_set_extmark(ui_buf, ext_ns, 0, 0, {
  end_col = 2,
  virt_text = { { "●", "Special" } },
  virt_text_pos = "overlay",
})
api.nvim_buf_set_extmark(ui_buf, ext_ns, 1, 2, {
  end_col = 4,
  virt_text = { { "○", "Special" } },
  virt_text_pos = "overlay",
})
api.nvim_buf_set_extmark(ui_buf, ext_ns, 2, 0, {
  end_col = 2,
  virt_text = { { "●", "Special" } },
  virt_text_pos = "overlay",
})
vim.cmd("redraw!")
local remaining = api.nvim_buf_get_extmarks(ui_buf, ext_ns, 0, -1, { details = true })
eq(#remaining, 1)
eq(remaining[1][2], 2)

vim.wo[ui_win].conceallevel = 0
vim.cmd("redraw!")
eq(#api.nvim_buf_get_extmarks(ui_buf, tree_ns, 0, -1, {}), 0)
vim.wo[ui_win].conceallevel = 2
vim.cmd("redraw!")
eq(#api.nvim_buf_get_extmarks(ui_buf, tree_ns, 0, -1, {}), 2)

vim.wo[ui_win].concealcursor = ""
api.nvim_win_set_cursor(ui_win, { 2, 0 })
vim.cmd("redraw!")
local marks_on_row2 = api.nvim_buf_get_extmarks(ui_buf, tree_ns, 0, -1, {})
eq(#marks_on_row2, 1)
eq(marks_on_row2[1][2], 0)
api.nvim_win_set_cursor(ui_win, { 3, 0 })
vim.cmd("redraw!")
eq(#api.nvim_buf_get_extmarks(ui_buf, tree_ns, 0, -1, {}), 2)

local win_cfg = api.nvim_win_get_config(ui_win)
assert(vim.fn.strdisplaywidth(win_cfg.footer[1][1]) <= win_cfg.width)
press("q")
print("MANAGER MARKDOWN: OK")
