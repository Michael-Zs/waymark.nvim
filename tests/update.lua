-- Run: nvim --headless -u NONE -i NONE -n -l tests/update.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local tmp = vim.fn.tempname()
vim.opt.rtp:prepend(root)
vim.fn.mkdir(tmp .. "/.git", "p")
tmp = vim.uv.fs_realpath(tmp)
vim.env.XDG_DATA_HOME = tmp .. "/data"
vim.cmd.cd(tmp)
vim.o.hidden = true
vim.g.mapleader = " "

local source, target = tmp .. "/source.txt", tmp .. "/target.txt"
local lines = {}
for i = 1, 20 do
  lines[i] = ("  line %02d: example text"):format(i)
end
vim.fn.writefile(lines, source)
vim.fn.writefile(lines, target)

local wm = require("waymark")
local store = wm.store
wm.setup()

local function eq(actual, expected)
  assert(vim.deep_equal(actual, expected), "expected " .. vim.inspect(expected) .. ", got " .. vim.inspect(actual))
end

local function press(keys)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
end

local shifted = { "!", "@", "#", "$", "%", "^", "&", "*", "(" }
local function clear_number_maps()
  for _, mode in ipairs({ "n", "x" }) do
    for _, prefix in ipairs({ " ", "g" }) do
      for n = 1, 9 do
        pcall(vim.keymap.del, mode, prefix .. n)
        pcall(vim.keymap.del, mode, prefix .. shifted[n])
      end
    end
  end
end

local tests = {}
local function test(name, fn)
  tests[#tests + 1] = { name, fn }
end

test("V + number updates all slots 1-9, preserving numbers and refreshing labels", function()
  for n = 6, 9 do
    store.add(source, n, 1, "original " .. n)
  end
  local before = vim.deepcopy(store.list())
  for n = 1, 9 do
    vim.api.nvim_win_set_cursor(0, { n + 10, 4 })
    press("V " .. n)
    eq(vim.api.nvim_get_mode().mode, "n")
    eq(vim.api.nvim_win_get_cursor(0), { n + 10, 4 })
    local locs = store.list()
    eq(#locs, 9)
    for i, loc in ipairs(locs) do
      eq(loc.id, before[i].id)
    end
    eq({ locs[n].file, locs[n].line, locs[n].col }, { source, n + 10, 5 })
    eq(locs[n].label, lines[n + 10]:sub(3))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    press(" " .. shifted[n])
    eq(vim.api.nvim_win_get_cursor(0), { n + 10, 4 })
  end
end)

test("cross-file replacement removes old extmarks, tracks new edits, and persists immediately", function()
  local loc = store.list()[1]
  local old_ext = vim.deepcopy(loc.ext)
  local id = loc.id
  vim.cmd.edit(target)
  vim.api.nvim_win_set_cursor(0, { 12, 6 })
  press("V 1")
  eq({ loc.id, loc.file, loc.line, loc.col }, { id, target, 12, 7 })
  eq(vim.api.nvim_buf_get_extmark_by_id(old_ext.buf, store.ns(), old_ext.id, {}), {})
  vim.api.nvim_buf_set_lines(old_ext.buf, 0, 0, false, { "old file insertion" })
  store.pull_extmarks()
  eq(loc.line, 12)
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "new file insertion" })
  store.save()
  eq(loc.line, 13)
  local path = vim.fn.stdpath("data") .. "/waymark/" .. vim.fn.sha256(store.project_root()):sub(1, 16) .. ".json"
  local saved = vim.json.decode(table.concat(vim.fn.readfile(path), "\n")).symbols.q.marks
  eq({ saved[1].id, saved[1].file, saved[1].line, saved[1].col }, { id, target, 13, 7 })
  vim.api.nvim_set_current_buf(old_ext.buf)
  press(" !")
  eq(store.buf_path(0), target)
  eq(vim.api.nvim_win_get_cursor(0), { 13, 6 })
end)

test("multi-line Visual selections use the current cursor endpoint", function()
  vim.api.nvim_win_set_cursor(0, { 12, 4 })
  press("Vkk 2")
  eq({ store.list()[2].line, store.list()[2].col }, { 10, 5 })
  eq(vim.api.nvim_get_mode().mode, "n")
end)

test("empty numbered slots are created without changing existing entries and can be jumped to", function()
  store.remove(store.list()[5].id)
  local before = vim.deepcopy(store.list())
  vim.api.nvim_win_set_cursor(0, { 12, 4 })
  press("V 5")
  local locs = store.list()
  eq(#locs, 5)
  for i, loc in ipairs(before) do
    eq(locs[i], loc)
  end
  eq({ locs[5].file, locs[5].line, locs[5].col }, { source, 12, 5 })
  eq(locs[5].label, lines[12]:sub(3))
  eq(vim.api.nvim_get_mode().mode, "n")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  press(" %")
  eq(vim.api.nvim_win_get_cursor(0), { 12, 4 })
end)

test("number keys create and persist slots 1-9 from an empty list", function()
  for _, loc in ipairs(store.list()) do
    store.remove(loc.id)
  end
  for n = 1, 9 do
    vim.api.nvim_win_set_cursor(0, { n + 10, 4 })
    press("V " .. n)
    eq(vim.api.nvim_get_mode().mode, "n")
    local locs = store.list()
    eq(#locs, n)
    eq({ locs[n].file, locs[n].line, locs[n].col }, { source, n + 10, 5 })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    press(" " .. shifted[n])
    eq(vim.api.nvim_win_get_cursor(0), { n + 10, 4 })
  end
  local path = vim.fn.stdpath("data") .. "/waymark/" .. vim.fn.sha256(store.project_root()):sub(1, 16) .. ".json"
  local saved = vim.json.decode(table.concat(vim.fn.readfile(path), "\n")).symbols.q.marks
  eq(#saved, 9)
  for n, loc in ipairs(saved) do
    eq({ loc.id, loc.file, loc.line, loc.col }, { store.list()[n].id, source, n + 10, 5 })
  end
end)

test("slot 5 can be created in an empty list, jumped to, and updated without duplication", function()
  for _, loc in ipairs(store.list()) do
    store.remove(loc.id)
  end
  vim.api.nvim_win_set_cursor(0, { 12, 4 })
  local notify = vim.notify
  local messages = {}
  vim.notify = function(message)
    messages[#messages + 1] = message
  end
  press("V 5")
  press("V 5")
  vim.notify = notify
  local locs = store.list()
  eq(#locs, 1)
  eq({ locs[1].index, locs[1].file, locs[1].line, locs[1].col }, { 5, source, 12, 5 })
  eq(messages[1], "[waymark:q] Waymark 5 added: source.txt:12")
  eq(messages[2], "[waymark:q] Waymark 5 updated: source.txt:12")
  for n = 1, 4 do
    eq(store.get_index(n), nil)
  end
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  press(" %")
  eq(vim.api.nvim_win_get_cursor(0), { 12, 4 })
  local id = locs[1].id
  vim.api.nvim_win_set_cursor(0, { 16, 2 })
  press("V 5")
  eq(#store.list(), 1)
  eq(store.get_index(5).id, id)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  press(" %")
  eq(vim.api.nvim_win_get_cursor(0), { 16, 2 })
end)

test("loading across processes preserves gaps and number 5 still jumps correctly", function()
  for _, loc in ipairs(store.list()) do
    store.remove(loc.id)
  end
  vim.api.nvim_win_set_cursor(0, { 12, 4 })
  press("V 5")
  local id = store.get_index(5).id
  local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "--headless", "-u", "NONE", "-i", "NONE", "-n" }, {
    rpc = true,
    env = { XDG_DATA_HOME = vim.env.XDG_DATA_HOME },
  })
  local ok, err = xpcall(function()
    vim.rpcrequest(
      child,
      "nvim_exec_lua",
      [[
        local root, source, id = ...
        vim.opt.rtp:prepend(root)
        vim.g.mapleader = " "
        vim.cmd.edit(source)
        local wm = require("waymark")
        wm.setup()
        assert(#wm.store.list() == 1)
        assert(wm.store.get_index(1) == nil)
        assert(wm.store.get_index(5).id == id)
        vim.api.nvim_feedkeys(" %", "xt", false)
        assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 12, 4 }))
      ]],
      { root, source, id }
    )
  end, debug.traceback)
  vim.fn.jobstop(child)
  vim.fn.jobwait({ child }, 1000)
  assert(ok, err)
end)

test("out-of-order updates and deletions preserve numbers while add fills the lowest free slot", function()
  for _, loc in ipairs(store.list()) do
    store.remove(loc.id)
  end
  for _, n in ipairs({ 5, 2, 4 }) do
    vim.api.nvim_win_set_cursor(0, { n + 10, 4 })
    press("V " .. n)
  end
  local five = store.get_index(5)
  eq(
    vim.tbl_map(function(loc)
      return loc.index
    end, store.list()),
    { 5, 2, 4 }
  )
  store.remove(store.get_index(2).id)
  eq(store.get_index(2), nil)
  eq(store.get_index(5).id, five.id)
  vim.api.nvim_win_set_cursor(0, { 8, 0 })
  wm.add()
  eq(store.get_index(1).line, 8)
  wm.add()
  eq(#store.list(), 3)
  eq(store.get_index(5).id, five.id)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  press(" %")
  eq(vim.api.nvim_win_get_cursor(0), { 15, 4 })
end)

test("a numbered slot may share a position without overwriting other slots", function()
  store.remove(store.get_index(5).id)
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local first = vim.deepcopy(store.get_index(1))
  press("V 5")
  eq(#store.list(), 5)
  eq(store.get_index(1), first)
  assert(store.get_index(5).id ~= first.id)
  vim.api.nvim_win_set_cursor(0, { 12, 0 })
  press(" %")
  eq(vim.api.nvim_win_get_cursor(0), { 1, 0 })
end)

test("next/prev wrap in manager order and skip empty slots", function()
  for _, n in ipairs({ 1, 3, 4 }) do
    store.remove(store.get_index(n).id)
  end
  press(" %")
  wm.next()
  eq(vim.api.nvim_win_get_cursor(0), { 2, 0 })
  wm.next()
  eq(vim.api.nvim_win_get_cursor(0), { 5, 0 })
  wm.previous()
  eq(vim.api.nvim_win_get_cursor(0), { 2, 0 })
  press(" %")
  vim.cmd.enew()
  wm.next()
  eq(vim.api.nvim_win_get_cursor(0), { 2, 0 })
  vim.cmd.enew()
  wm.previous()
  eq(vim.api.nvim_win_get_cursor(0), { 5, 0 })
end)

test("the manager displays actual numbers and reorders, deletes, and jumps to the correct entries", function()
  for _, n in ipairs({ 1, 3, 4 }) do
    store.remove(store.get_index(n).id)
  end
  local second, fifth = store.get_index(2).id, store.get_index(5).id
  local ui = require("waymark.ui")
  ui.open()
  local rendered = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  eq(#rendered, 2)
  eq(rendered[1]:match("^%- @(%d+)"), "2")
  eq(rendered[2]:match("^%- @(%d+)"), "5")
  press("ggddp")
  eq(vim.api.nvim_get_current_line():match("^%- @(%d+)"), "2")
  eq(vim.api.nvim_win_get_cursor(0)[1], 2)
  press("ddggP")
  eq(store.get_index(2).id, second)
  eq(store.get_index(5).id, fifth)
  eq(vim.api.nvim_win_get_cursor(0)[1], 1)
  press("dd")
  eq(ui.is_open(), true)
  eq(vim.api.nvim_get_current_line():match("^%- @(%d+)"), "5")
  press("<CR>")
  eq(ui.is_open(), false)
  eq(store.get_index(2), nil)
  eq(store.get_index(5).id, fifth)
  eq(vim.api.nvim_win_get_cursor(0), { 5, 0 })
end)

test("manager :w fills numbering gaps, preserves entries and cursor, and persists immediately", function()
  for _, n in ipairs({ 2, 4 }) do
    store.remove(store.get_index(n).id)
  end
  local before = vim.deepcopy(store.list())
  local ui = require("waymark.ui")
  press(" zm")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_cursor(win, { 2, 0 })
  vim.cmd.write()
  eq(ui.is_open(), true)
  eq(vim.api.nvim_get_current_win(), win)
  eq(vim.api.nvim_win_get_cursor(win)[1], 2)
  local rendered = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  eq(#rendered, 3)
  for i, loc in ipairs(before) do
    loc.index = i
    eq(store.get_index(i), loc)
    eq(rendered[i]:match("^%- @(%d+)"), tostring(i))
  end
  eq(store.get_index(5), nil)
  vim.cmd.write()
  eq(store.list(), before)
  eq(vim.api.nvim_win_get_cursor(win)[1], 2)

  local path = vim.fn.stdpath("data") .. "/waymark/" .. vim.fn.sha256(store.project_root()):sub(1, 16) .. ".json"
  local saved = vim.json.decode(table.concat(vim.fn.readfile(path), "\n")).symbols.q.marks
  local expected = vim.deepcopy(before)
  for _, loc in ipairs(expected) do
    loc.ext = nil
  end
  eq(saved, expected)
  ui.close()
  store.init()
  for i, loc in ipairs(before) do
    eq(store.get_index(i).id, loc.id)
  end
  press(" @")
  eq(vim.api.nvim_win_get_cursor(0), { 3, 0 })
end)

test("manager :w numbers from 1 in the edited order", function()
  for _, n in ipairs({ 1, 3, 4 }) do
    store.remove(store.get_index(n).id)
  end
  local second, fifth = store.get_index(2).id, store.get_index(5).id
  local ui = require("waymark.ui")
  ui.open()
  press("ggddp")
  vim.cmd.write()
  eq(store.get_index(1).id, fifth)
  eq(store.get_index(2).id, second)
  eq(store.get_index(5), nil)
  eq(vim.api.nvim_win_get_cursor(0)[1], 2)
  press("<CR>")
  eq(ui.is_open(), false)
  eq(vim.api.nvim_win_get_cursor(0), { 2, 0 })
end)

test("a single sparse entry compacts to 1 and an empty list can be compacted safely", function()
  for _, n in ipairs({ 1, 2, 3, 4 }) do
    store.remove(store.get_index(n).id)
  end
  local id = store.get_index(5).id
  require("waymark.ui").open()
  vim.cmd.write()
  eq(#store.list(), 1)
  eq(store.get_index(1).id, id)
  eq(vim.api.nvim_get_current_line():match("^%- @(%d+)"), "1")
  press("ddq")
  eq(store.compact(), false)
  eq(store.list(), {})
end)

test("legacy saved data migrates numbers in the original order and preserves IDs / labels", function()
  for _, loc in ipairs(store.list()) do
    store.remove(loc.id)
  end
  local path = vim.fn.stdpath("data") .. "/waymark/" .. vim.fn.sha256(store.project_root()):sub(1, 16) .. ".json"
  vim.fn.writefile({
    vim.json.encode({
      version = 1,
      locations = {
        { id = "legacy_first", file = source, line = 12, col = 5, label = "renamed" },
        { id = "legacy_second", file = source, line = 16, col = 3 },
      },
    }),
  }, path)
  store.init()
  eq(#store.list(), 2)
  eq(store.get_index(1).id, "legacy_first")
  eq(store.get_index(1).label, "renamed")
  eq(store.get_index(2).id, "legacy_second")
  press(" @")
  eq(vim.api.nvim_win_get_cursor(0), { 16, 2 })
  vim.api.nvim_win_set_cursor(0, { 8, 0 })
  press("V 5")
  local saved = vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
  eq(saved.version, 5)
  eq(saved.active_symbol, "q")
  eq(#saved.symbols.q.marks, 3)
  eq(saved.symbols.q.marks[3].index, 5)
  eq(saved.symbols.q.marks[1].id, "legacy_first")
end)

test("invalid numbers do not create entries", function()
  local before = vim.deepcopy(store.list())
  for _, n in ipairs({ 0, -1, "invalid" }) do
    eq(wm.update_index(n), false)
  end
  eq(store.list(), before)
end)

test("unnamed buffers do not overwrite existing positions", function()
  local before = vim.deepcopy(store.list())
  vim.cmd.enew()
  press("V 1")
  eq(store.list(), before)
end)

test("unnamed buffers do not create positions", function()
  for _, loc in ipairs(store.list()) do
    store.remove(loc.id)
  end
  vim.cmd.enew()
  press("V 1")
  eq(store.list(), {})
  eq(vim.api.nvim_get_mode().mode, "n")
end)

test("custom prefixes support both jumps and Visual updates", function()
  clear_number_maps()
  wm.setup({ keys = { jump_prefix = "g" } })
  vim.api.nvim_win_set_cursor(0, { 12, 4 })
  press("Vg9")
  eq({ store.get_index(9).line, store.get_index(9).col }, { 12, 5 })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  press("g(")
  eq(vim.api.nvim_win_get_cursor(0), { 12, 4 })
end)

test("disabling the numeric prefix registers no jump or Visual update keymaps", function()
  clear_number_maps()
  wm.setup({ keys = { jump_prefix = false, open_prefix = false } })
  for _, mode in ipairs({ "n", "x" }) do
    for n = 1, 9 do
      eq(vim.fn.maparg(" " .. n, mode), "")
      eq(vim.fn.maparg(" " .. shifted[n], mode), "")
    end
  end
end)

local failures = 0
for _, case in ipairs(tests) do
  local ok, err = xpcall(function()
    press("<Esc>")
    for _, loc in ipairs(store.list()) do
      store.remove(loc.id)
    end
    for _, file in ipairs({ target, source }) do
      vim.cmd("edit! " .. vim.fn.fnameescape(file))
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.bo.modified = false
    end
    clear_number_maps()
    wm.setup()
    for n = 1, 5 do
      store.add(source, n, 1, "original " .. n)
    end
    case[2]()
  end, debug.traceback)
  require("waymark.ui").close()
  io.stdout:write((ok and "PASS " or "FAIL ") .. case[1] .. "\n")
  if not ok then
    failures = failures + 1
    io.stderr:write(err .. "\n")
  end
end

vim.api.nvim_del_augroup_by_name("waymark")
vim.fn.delete(tmp, "rf")
io.stdout:write(("%d/%d passed\n"):format(#tests - failures, #tests))
vim.cmd(failures == 0 and "qa!" or "cquit")
