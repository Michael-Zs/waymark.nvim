-- Location data, project-local persistence, and runtime extmark tracking.
--
-- Data model (per location):
--   {
--     id    = "wm_...",          -- Stable ID, independent of array order and reordering.
--     index = 1-based number,    -- Numbered slot, independent of outline order.
--     depth = 0-based number,    -- Nesting level in display order.
--     file  = "/abs/path",       -- Absolute path, unaffected by cwd changes.
--     line  = 1-based line
--     col   = 1-based col        -- Internally 1-based; see navigation for API conversions.
--     label = string|nil         -- Defaults to a shortened version of the line text.
--   }
--
-- Storage (project-local):
--   stdpath("data")/waymark/<sha256(root):16>.json
--   Runtime extmarks follow code edits; their positions are pulled back before persistence.

local migrate = require("waymark.migrate")
local md = require("waymark.markdown")
local M = {}

local DATA_DIR = vim.fn.stdpath("data") .. "/waymark"
local ns = vim.api.nvim_create_namespace("waymark")
local symbols = { "q", "w", "e", "r" }
local project_history = {} -- Navigation is session-local; jumping does not write to disk.

local state = {
  root = nil, -- Current project root (absolute path).
  locations = {}, -- Dense array in manager order.
  symbol = "q",
  symbols = {}, -- All sets keep extmarks; only the selected set displays signs.
  markdowns = {},
  last_ids = {}, -- Last successful navigation per set, independent of numbering.
  snapshots = {}, -- Last saved / loaded snapshot name per set.
}

--==========================================================================
-- Paths / utilities
--==========================================================================

function M.ns()
  return ns
end

---Return the normalized absolute buffer filename, or nil for an unnamed buffer.
function M.buf_path(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr or 0)
  if name == "" then
    return nil
  end
  return vim.fs.normalize(name)
end

---Identify the project by its Git root, falling back to cwd.
function M.project_root()
  if vim.bo.buftype ~= "" and state.root then
    return state.root
  end
  return vim.fs.normalize(vim.fs.root(0, { ".git" }) or vim.uv.cwd())
end

function M.current_symbol()
  return state.symbol
end

function M.notify(message, level, symbol)
  vim.notify(("[waymark:%s] %s"):format(symbol or state.symbol, message), level)
end

function M.file_exists(path)
  return vim.uv.fs_stat(path) ~= nil
end

local function data_file(root)
  return ("%s/%s.json"):format(DATA_DIR, vim.fn.sha256(root):sub(1, 16))
end

local function snapshot_dir(root)
  return ("%s/snapshots/%s"):format(DATA_DIR, vim.fn.sha256(root):sub(1, 16))
end

local function snapshot_path(name)
  return snapshot_dir(state.root) .. "/" .. name .. ".json"
end

local function valid_snapshot_name(name)
  if type(name) ~= "string" then
    return nil, "Snapshot name must be non-empty and cannot contain path separators"
  end
  name = vim.trim(name)
  if name == "" or name:find("[/\\]") or name == "." or name == ".." then
    return nil, "Snapshot name must be non-empty and cannot contain path separators"
  end
  return name
end

local function new_id()
  return ("wm_%x"):format(vim.uv.hrtime())
end

local function valid_index(index)
  return type(index) == "number" and index >= 1 and index < math.huge and index == math.floor(index)
end

local function normalize_depths(locations)
  local limit = 0
  for _, loc in ipairs(locations) do
    loc.depth = valid_index(loc.depth) and math.min(loc.depth, limit) or 0
    limit = loc.depth + 1
  end
end

---Shorten the line text for use as a default label.
function M.make_label(text, width)
  text = (text or ""):gsub("^%s+", "")
  if text == "" then
    return nil
  end
  return vim.fn.strcharpart(text, 0, width or 60)
end

--==========================================================================
-- Loading / saving
--==========================================================================

---Validate a saved location; skip invalid entries by returning nil without failing the entire load.
local function sanitize(loc)
  if type(loc) ~= "table" or type(loc.file) ~= "string" or loc.file == "" then
    return nil
  end
  local line = tonumber(loc.line)
  local col = tonumber(loc.col)
  if not line or line < 1 then
    return nil
  end
  return {
    id = (type(loc.id) == "string" and loc.id ~= "") and loc.id or new_id(),
    index = valid_index(loc.index) and loc.index or nil,
    depth = loc.depth,
    file = vim.fs.normalize(loc.file),
    line = math.floor(line),
    col = math.max(1, math.floor(col or 1)),
    label = (type(loc.label) == "string" and loc.label ~= "") and loc.label or nil,
  }
end

local function sanitize_locations(entries)
  local locations = {}
  local used = {}
  local ids = {}
  for _, loc in ipairs(type(entries) == "table" and entries or {}) do
    local s = sanitize(loc)
    if s then
      s.index = s.index or (#locations + 1)
      while used[s.index] do
        s.index = s.index + 1
      end
      used[s.index] = true
      while ids[s.id] do
        s.id = new_id()
      end
      ids[s.id] = true
      table.insert(locations, s)
    end
  end
  normalize_depths(locations)
  return locations
end

local function serialize(locations)
  local entries = {}
  for i, loc in ipairs(locations) do
    entries[i] = {
      id = loc.id,
      index = loc.index,
      depth = loc.depth,
      file = loc.file,
      line = loc.line,
      col = loc.col,
      label = loc.label,
    }
  end
  return entries
end

local function default_markdown(marks)
  return table.concat(vim.tbl_map(md.line, marks), "\n")
end

function M.load()
  state.symbol = "q"
  state.symbols = {}
  state.markdowns = {}
  project_history[state.root] = project_history[state.root] or {}
  state.last_ids = project_history[state.root]
  state.snapshots = {}
  for _, symbol in ipairs(symbols) do
    state.symbols[symbol] = {}
  end
  local path = data_file(state.root)
  local ok, content = pcall(function()
    local f = io.open(path, "r")
    if not f then
      return nil
    end
    local c = f:read("*a")
    f:close()
    return c
  end)
  if ok and content and content ~= "" then
    local decoded, data = pcall(vim.json.decode, content)
    if decoded and type(data) == "table" then
      local project = migrate.migrate_project(data, symbols)
      state.symbol = project.active_symbol
      for symbol, doc in pairs(project.symbols) do
        state.symbols[symbol] = sanitize_locations(doc.marks)
        state.markdowns[symbol] = doc.markdown
      end
    elseif not decoded then
      M.notify("Ignored corrupt data file: " .. path, vim.log.levels.WARN)
    end
  end
  -- Clear old marks when reloading or switching projects to avoid stale gutter numbers.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    end
  end
  state.locations = state.symbols[state.symbol]
end

---Pull the latest extmark positions into locations, then save to disk.
function M.save()
  M.pull_extmarks()
  local payload = {
    version = migrate.PROJECT_VERSION,
    root = state.root,
    active_symbol = state.symbol,
    symbols = {},
  }
  for _, symbol in ipairs(symbols) do
    payload.symbols[symbol] = { marks = serialize(state.symbols[symbol] or {}), markdown = M.markdown(symbol) }
  end
  local ok, encoded = pcall(vim.json.encode, payload)
  if not ok then
    return
  end
  vim.fn.mkdir(DATA_DIR, "p")
  local path = data_file(state.root)
  local ok_w, err = pcall(function()
    local f = assert(io.open(path, "w"))
    f:write(encoded, "\n")
    f:close()
  end)
  if not ok_w then
    M.notify("Unable to write " .. path .. ": " .. tostring(err), vim.log.levels.WARN)
  end
end

---Return the last saved or loaded snapshot name for the given or active set, if it still exists.
function M.current_snapshot(symbol)
  M.ensure_loaded()
  local name = state.snapshots[symbol or state.symbol]
  if name and M.file_exists(snapshot_path(name)) then
    return name
  end
  return nil
end

---Save the currently selected set as a named snapshot.
function M.save_snapshot(name)
  M.ensure_loaded()
  local clean, name_err = valid_snapshot_name(name)
  if not clean then
    return false, name_err
  end
  M.pull_extmarks()
  local payload = {
    version = migrate.SNAPSHOT_VERSION,
    root = state.root,
    symbol = state.symbol,
    marks = serialize(state.locations),
    markdown = M.markdown(),
  }
  local ok, encoded = pcall(vim.json.encode, payload)
  if not ok then
    return false, tostring(encoded)
  end
  local dir = snapshot_dir(state.root)
  vim.fn.mkdir(dir, "p")
  local path = snapshot_path(clean)
  local wrote, err = pcall(function()
    local f = assert(io.open(path, "w"))
    f:write(encoded, "\n")
    f:close()
  end)
  if not wrote then
    return false, tostring(err)
  end
  state.snapshots[state.symbol] = clean
  return true, path
end

---List named snapshots for the current project.
function M.list_snapshots()
  M.ensure_loaded()
  local dir = snapshot_dir(state.root)
  local names = {}
  for _, path in ipairs(vim.fn.glob(dir .. "/*.json", false, true)) do
    names[#names + 1] = vim.fn.fnamemodify(path, ":t:r")
  end
  table.sort(names)
  return names
end

---Read and sanitize locations from a named snapshot without modifying active sets.
function M.read_snapshot_doc(name)
  M.ensure_loaded()
  local clean = valid_snapshot_name(name)
  if not clean then
    return nil, "Invalid snapshot name"
  end
  local path = snapshot_path(clean)
  local f = io.open(path, "r")
  if not f then
    return nil, "Snapshot not found: " .. clean
  end
  local content = f:read("*a")
  f:close()
  local ok, data = pcall(vim.json.decode, content)
  local doc = ok and migrate.migrate_snapshot(data)
  if not doc then
    return nil, "Invalid snapshot: " .. clean
  end
  local marks = sanitize_locations(doc.marks)
  return { marks = marks, markdown = doc.markdown or default_markdown(marks) }
end

function M.read_snapshot(name)
  local doc, err = M.read_snapshot_doc(name)
  return doc and doc.marks, err
end

---Replace the current set with a named snapshot, preserving other sets.
function M.load_snapshot(name)
  local clean = valid_snapshot_name(name)
  local doc, err = M.read_snapshot_doc(name)
  if not doc then
    return false, err
  end
  M.replace_state(doc.marks, doc.markdown, true)
  state.snapshots[state.symbol] = clean
  return true
end

---Delete a named snapshot for the current project.
function M.delete_snapshot(name)
  M.ensure_loaded()
  local clean = valid_snapshot_name(name)
  if not clean then
    return false, "Invalid snapshot name"
  end
  local path = snapshot_path(clean)
  if not M.file_exists(path) then
    return false, "Snapshot not found: " .. clean
  end
  local ok, err = vim.uv.fs_unlink(path)
  if not ok then
    return false, tostring(err)
  end
  for _, symbol in ipairs(symbols) do
    if state.snapshots[symbol] == clean then
      state.snapshots[symbol] = nil
    end
  end
  return true
end

---Rename an existing snapshot for the current project without overwriting another snapshot.
function M.rename_snapshot(old_name, new_name)
  M.ensure_loaded()
  local old_clean = valid_snapshot_name(old_name)
  if not old_clean then
    return false, "Invalid snapshot name"
  end
  local new_clean, name_err = valid_snapshot_name(new_name)
  if not new_clean then
    return false, name_err
  end
  local old_path = snapshot_path(old_clean)
  if not M.file_exists(old_path) then
    return false, "Snapshot not found: " .. old_clean
  end
  local new_path = snapshot_path(new_clean)
  if new_clean == old_clean then
    return true, new_path
  end
  if M.file_exists(new_path) then
    return false, "Snapshot already exists: " .. new_clean
  end
  local ok, err = vim.uv.fs_rename(old_path, new_path)
  if not ok then
    return false, tostring(err)
  end
  for _, symbol in ipairs(symbols) do
    if state.snapshots[symbol] == old_clean then
      state.snapshots[symbol] = new_clean
    end
  end
  return true, new_path
end

local function emit_changed(symbol)
  vim.api.nvim_exec_autocmds("User", {
    pattern = "WaymarkChanged",
    data = { symbol = symbol or state.symbol },
  })
end

---Ensure the current project is loaded; save the previous project before switching roots.
function M.ensure_loaded()
  local root = M.project_root()
  if root ~= state.root then
    if state.root then
      M.save() -- Save the previous project, pulling its latest positions first.
    end
    state.root = root
    M.load()
    M.sync_all_buffers()
    emit_changed()
  end
  return state.root
end

--==========================================================================
-- Runtime extmark tracking
--==========================================================================

local function detach_extmark(loc)
  if loc.ext and vim.api.nvim_buf_is_valid(loc.ext.buf) then
    pcall(vim.api.nvim_buf_del_extmark, loc.ext.buf, ns, loc.ext.id)
  end
  loc.ext = nil
end

local function sign_options(loc)
  local active = false
  for _, current in ipairs(state.symbols[state.symbol] or {}) do
    if current == loc then
      active = true
      break
    end
  end
  if not active then
    return {}
  end
  return {
    -- Native signs occupy at most two columns; large numbers still retain full position tracking.
    sign_text = loc.index <= 99 and tostring(loc.index) or "++",
    sign_hl_group = "WaymarkSign",
    priority = 20,
  }
end

---Update signs in place after numbering changes, preserving the latest positions after code edits.
local function refresh_signs()
  for _, locations in pairs(state.symbols) do
    for _, loc in ipairs(locations) do
      if loc.ext and vim.api.nvim_buf_is_loaded(loc.ext.buf) then
        local pos = vim.api.nvim_buf_get_extmark_by_id(loc.ext.buf, ns, loc.ext.id, {})
        if pos[1] and pos[1] >= 0 then
          local opts = sign_options(loc)
          opts.id = loc.ext.id
          opts.strict = false
          vim.api.nvim_buf_set_extmark(loc.ext.buf, ns, pos[1], pos[2], opts)
        end
      end
    end
  end
end

---Select an independent set, preserving position tracking for every extmark.
function M.select_symbol(symbol)
  M.ensure_loaded()
  if not state.symbols[symbol] then
    M.notify("Unknown set: " .. tostring(symbol), vim.log.levels.WARN)
    return false
  end
  if symbol ~= state.symbol then
    state.symbol = symbol
    state.locations = state.symbols[symbol]
    refresh_signs()
    M.save()
    vim.api.nvim_exec_autocmds("User", { pattern = "WaymarkSymbolChanged", data = { symbol = symbol } })
  end
  return true
end

---Attach an extmark with a numbered sign to a location; it follows buffer insertions / deletions.
function M.attach_extmark(loc, bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  detach_extmark(loc)
  local line = math.min(loc.line, math.max(vim.api.nvim_buf_line_count(bufnr), 1)) - 1
  local ok, id = pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, line, math.max(0, loc.col - 1), sign_options(loc))
  if ok then
    loc.ext = { buf = bufnr, id = id }
  end
end

---Attach or restore extmarks for all locations in the given buffer.
---Skip valid extmarks to preserve position changes tracked during code edits.
function M.sync_buffer(bufnr)
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end
  local path = M.buf_path(bufnr)
  if not path then
    return
  end
  for _, locations in pairs(state.symbols) do
    for _, loc in ipairs(locations) do
      if loc.file == path then
        local attached = false
        if loc.ext and loc.ext.buf == bufnr then
          local ok, pos = pcall(vim.api.nvim_buf_get_extmark_by_id, bufnr, ns, loc.ext.id, {})
          -- Missing extmarks may return {-1, -1}.
          attached = ok and type(pos) == "table" and pos[1] ~= nil and pos[1] >= 0
        end
        if not attached then
          M.attach_extmark(loc, bufnr)
        end
      end
    end
  end
end

function M.sync_all_buffers()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      M.sync_buffer(buf)
    end
  end
end

---Pull all valid extmark positions into locations before saving / jumping.
function M.pull_extmarks()
  for _, locations in pairs(state.symbols) do
    for _, loc in ipairs(locations) do
      if loc.ext and vim.api.nvim_buf_is_valid(loc.ext.buf) then
        local ok, pos = pcall(vim.api.nvim_buf_get_extmark_by_id, loc.ext.buf, ns, loc.ext.id, {})
        if ok and type(pos) == "table" and pos[1] and pos[1] >= 0 then
          loc.line, loc.col = pos[1] + 1, pos[2] + 1
        end
      end
    end
  end
end

---Pull one buffer's extmarks before duplicate detection so code edits do not produce false duplicates.
function M.pull_buffer(bufnr)
  local path = M.buf_path(bufnr)
  if not path then
    return
  end
  for _, loc in ipairs(state.locations) do
    if loc.file == path and loc.ext and vim.api.nvim_buf_is_valid(loc.ext.buf) then
      local ok, pos = pcall(vim.api.nvim_buf_get_extmark_by_id, loc.ext.buf, ns, loc.ext.id, {})
      if ok and type(pos) == "table" and pos[1] then
        loc.line, loc.col = pos[1] + 1, pos[2] + 1
      end
    end
  end
end

--==========================================================================
-- CRUD / ordering
--==========================================================================

---Return a dense array in manager order; use loc.index / get_index() for slots.
---This is a shallow copy; use this module's API for mutations.
function M.list()
  return vim.list_extend({}, state.locations)
end

local function position_of(id)
  for i, loc in ipairs(state.locations) do
    if loc.id == id then
      return i
    end
  end
  return nil
end

function M.get(id)
  local i = position_of(id)
  return i and state.locations[i] or nil
end

-- with_symbol temporarily targets another list without switching visible signs.
local function target_symbol()
  for symbol, locations in pairs(state.symbols) do
    if locations == state.locations then
      return symbol
    end
  end
  return state.symbol
end

function M.markdown(symbol)
  symbol = symbol or target_symbol()
  return state.markdowns[symbol] or default_markdown(state.symbols[symbol] or {})
end

local function set_markdown(text)
  if text and #state.locations == 0 and not text:find("%S") then
    text = ""
  end
  state.markdowns[target_symbol()] = text
end

local function edit_markdown(edit, ...)
  local text = state.markdowns[target_symbol()]
  if text then
    set_markdown(edit(text, ...))
  end
end

function M.last_id()
  local id = state.last_ids[target_symbol()]
  return id and M.get(id) and id or nil
end

function M.set_last_id(id)
  local symbol = target_symbol()
  if id ~= nil and not M.get(id) then
    return false
  end
  state.last_ids[symbol] = id
  return true
end

local function finish_mutation()
  M.save()
  if state.locations == state.symbols[state.symbol] then
    emit_changed(state.symbol)
  end
end

---Commit a manager edit in one save. Only a retained ID owns its original extmark;
---copies at the same position receive independent marks, even if they copied ext.
function M.replace_state(list, markdown, from_snapshot)
  M.ensure_loaded()
  local old = {}
  local sources = {}
  for _, loc in ipairs(state.locations) do
    old[loc.id] = loc
    if not from_snapshot and loc.ext then
      sources[loc.file] = sources[loc.file] or {}
      sources[loc.file][loc.line .. ":" .. loc.col] = loc
    end
  end
  local replacements = sanitize_locations(list)
  M.pull_extmarks()
  local clones = {}
  for _, loc in ipairs(replacements) do
    local prior = old[loc.id]
    if not from_snapshot and prior and prior.file == loc.file then
      loc.ext = prior.ext
      old[loc.id] = nil
    elseif sources[loc.file] then
      local source = sources[loc.file][loc.line .. ":" .. loc.col]
      if source and vim.api.nvim_buf_is_loaded(source.ext.buf) then
        loc.line, loc.col = source.line, source.col
        clones[loc] = source.ext.buf
      end
    end
  end
  for _, loc in pairs(old) do
    detach_extmark(loc)
  end
  for i = #state.locations, 1, -1 do
    state.locations[i] = nil
  end
  vim.list_extend(state.locations, replacements)
  set_markdown(markdown)
  for loc, buf in pairs(clones) do
    M.attach_extmark(loc, buf)
  end
  if from_snapshot or not M.last_id() then
    state.last_ids[target_symbol()] = nil
  end
  M.sync_all_buffers()
  refresh_signs()
  finish_mutation()
  return true
end

function M.replace_locations(list, from_snapshot)
  return M.replace_state(list, nil, from_snapshot)
end

---Return the entry's numbered slot, not its array position in list().
function M.index_of(id)
  local loc = M.get(id)
  return loc and loc.index or nil
end

function M.get_index(index)
  for _, loc in ipairs(state.locations) do
    if loc.index == index then
      return loc
    end
  end
end

---Add a location. Return (existing, false) for a matching file+line+col without creating a duplicate.
---New entries use the lowest free number.
---@return table location
---@return boolean created
function M.add(file, line, col, label)
  M.pull_buffer(0) -- Synchronize existing positions in the current buffer after code edits.
  for _, loc in ipairs(state.locations) do
    if loc.file == file and loc.line == line and loc.col == col then
      M.set_last_id(loc.id)
      return loc, false
    end
  end
  local used = {}
  for _, loc in ipairs(state.locations) do
    used[loc.index] = true
  end
  local index = 1
  while used[index] do
    index = index + 1
  end
  return M.set_index(index, file, line, col, label)
end

---Add a location to a specific set without changing the active set.
---@return table|nil location
---@return boolean created
function M.add_to_symbol(symbol, file, line, col, label)
  M.ensure_loaded()
  local locations = state.symbols[symbol]
  if not locations then
    M.notify("Unknown set: " .. tostring(symbol), vim.log.levels.WARN)
    return nil, false
  end
  local active = state.locations
  state.locations = locations
  local ok, loc, created = pcall(M.add, file, line, col, label)
  state.locations = active
  if not ok then
    error(loc)
  end
  if created then
    emit_changed(symbol)
  end
  return loc, created
end

---Run an operation against a set without changing the active set.
function M.with_symbol(symbol, callback)
  M.ensure_loaded()
  local locations = state.symbols[symbol]
  if not locations then
    M.notify("Unknown set: " .. tostring(symbol), vim.log.levels.WARN)
    return false
  end
  local active = state.locations
  state.locations = locations
  local ok, result = pcall(callback)
  state.locations = active
  if not ok then
    error(result)
  end
  return result
end

---Update a location and label, preserving its stable ID / order and moving its extmark to the current buffer.
---@return boolean ok
function M.update(id, file, line, col, label)
  local loc = M.get(id)
  if not loc then
    return false
  end
  loc.file, loc.line, loc.col, loc.label = file, line, col, label
  edit_markdown(md.update, loc)
  M.attach_extmark(loc, vim.api.nvim_get_current_buf())
  state.last_ids[target_symbol()] = id
  finish_mutation()
  return true
end

---Set a numbered slot, creating it if empty; different slots may point to the same position.
---@return table|nil location
---@return boolean created
function M.set_index(index, file, line, col, label)
  if not valid_index(index) then
    return nil, false
  end
  local loc = M.get_index(index)
  if loc then
    M.update(loc.id, file, line, col, label)
    return loc, false
  end
  -- Insert a sibling after the entire active subtree. Without an anchor,
  -- continue at the depth of the last row.
  local row = position_of(M.last_id()) or #state.locations
  local depth = row > 0 and state.locations[row].depth or 0
  while state.locations[row + 1] and state.locations[row + 1].depth > depth do
    row = row + 1
  end
  loc = { id = new_id(), index = index, depth = depth, file = file, line = line, col = col, label = label }
  table.insert(state.locations, row + 1, loc)
  edit_markdown(md.insert, loc, M.get(M.last_id()))
  M.attach_extmark(loc, vim.api.nvim_get_current_buf())
  state.last_ids[target_symbol()] = loc.id
  finish_mutation()
  return loc, true
end

---@return boolean removed
function M.remove(id)
  local i = position_of(id)
  if not i then
    return false
  end
  detach_extmark(state.locations[i])
  local removed = table.remove(state.locations, i)
  edit_markdown(md.update, removed, true)
  normalize_depths(state.locations)
  if state.last_ids[target_symbol()] == id then
    state.last_ids[target_symbol()] = nil
  end
  finish_mutation()
  return true
end

---Clear the current set, remove all its extmarks, and save once.
---@return integer removed
function M.clear()
  local count = #state.locations
  set_markdown("")
  for i = count, 1, -1 do
    detach_extmark(state.locations[i])
    state.locations[i] = nil
  end
  state.last_ids[target_symbol()] = nil
  finish_mutation()
  return count
end

---Rename a label; nil or an empty string clears it.
---@return boolean ok
function M.rename(id, label)
  local loc = M.get(id)
  if not loc then
    return false
  end
  loc.label = (label and label ~= "") and label or nil
  edit_markdown(md.update, loc)
  finish_mutation()
  return true
end

local function remap_state(mapping, known)
  local targets = {}
  for _, target in pairs(mapping) do
    targets[target] = true
  end
  for _, loc in ipairs(state.locations) do
    if loc.label then
      loc.label = md.remap(loc.label, mapping)
    end
  end
  edit_markdown(function(text)
    return md.remap(md.escape_collisions(text, targets, known), mapping)
  end)
end

---Move an ID to a new number; reorder occupied slots when the target is taken, preserving gaps.
---@return boolean ok
function M.move(id, new_index)
  local i = position_of(id)
  if not i or not valid_index(new_index) then
    return false
  end
  local loc = state.locations[i]
  if new_index == loc.index then
    return false
  end
  local target = M.get_index(new_index)
  -- A generated outline has no handwritten layout to preserve. Keep it in
  -- manager order when an occupied slot moves, including after a reload.
  local generated = target and state.markdowns[target_symbol()] == default_markdown(state.locations)
  local known = {}
  for _, entry in ipairs(state.locations) do
    known[entry.index] = true
  end
  local mapping = { [loc.index] = new_index }
  if target then
    local target_pos = position_of(target.id)
    local indices = {}
    for j, entry in ipairs(state.locations) do
      indices[j] = entry.index
    end
    table.remove(state.locations, i)
    table.insert(state.locations, target_pos, loc)
    for j, entry in ipairs(state.locations) do
      mapping[entry.index] = indices[j]
      entry.index = indices[j]
    end
    normalize_depths(state.locations)
  else
    loc.index = new_index
  end
  remap_state(mapping, known)
  if generated then
    set_markdown(default_markdown(state.locations))
  end
  refresh_signs()
  finish_mutation()
  return true
end

---Renumber consecutively from 1 in the current order, preserving entries and their extmarks.
---@return boolean changed
function M.compact()
  local known, mapping = {}, {}
  for i, loc in ipairs(state.locations) do
    known[loc.index] = true
    if loc.index ~= i then
      mapping[loc.index] = i
      loc.index = i
    end
  end
  local changed = next(mapping) ~= nil
  if changed then
    remap_state(mapping, known)
    refresh_signs()
    finish_mutation()
  end
  return changed
end

--==========================================================================
-- Initialization
--==========================================================================

function M.init()
  state.root = M.project_root()
  M.load()
  M.sync_all_buffers()
  emit_changed()
end

function M.shutdown()
  M.save()
end

return M
