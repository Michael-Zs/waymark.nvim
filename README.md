# waymark.nvim

English | [Simplified Chinese](README.zh-CN.md)

A lightweight location list where the basic unit is a **file + exact cursor position** (a single file can hold multiple marks).

Organize marks into editable trees in four independent sets per project. Marks follow code edits and are restored when you reopen Neovim. Save named snapshots to revisit an outline later.

## Install (lazy.nvim / LazyVim)

```lua
{
  "Michael-Zs/waymark.nvim",
  lazy = false,
  config = function()
    require("waymark").setup({})
  end,
}
```

## Quick start

1. Press `<leader>zz` at three locations to mark them.
2. Open the [manager](#manager) with `<leader>zm`. On the second row, press `>>` to make it a child of the first. Press `A` to append to its label, then `<Esc>` to leave Insert mode.
3. Press `:w` and `<CR>` to save, then `q` to close. Use `[z` / `]z` to visit marks in outline order.
4. In the manager, use `gs` to save a named snapshot and `gl` to load it later.

The initial set is `q`. Each project remembers its selected set and saves edits automatically; named snapshots let you keep reusable copies of a set.

## Global keymaps

These are Normal-mode mappings unless noted. `<leader>` uses your Neovim leader key.

| Key | Action |
|---|---|
| `<leader>zz` | Add current position to the current set using the lowest free number (duplicate positions are skipped) |
| `<leader>zq` / `<leader>zw` / `<leader>ze` / `<leader>zr` | Add current position to the `q` / `w` / `e` / `r` set without switching |
| `<leader>zQ` / `<leader>zW` / `<leader>zE` / `<leader>zR` | Switch the current set to `q` / `w` / `e` / `r` without adding a mark |
| `[z` / `]z` | Previous / next mark in manager order, wrapping across files |
| `<leader>[q` / `<leader>]q` | Jump to the previous / next mark in the `q` set without switching (`w` / `e` / `r` work the same way) |
| `<leader>1..9` | Open the file for mark 1-9, restoring that file's previous cursor position |
| `<leader>!@#$%^&*(` (Shift+1..9) | Jump precisely to the marked location |
| `V` then `<leader>1..9` | Set the chosen mark number to the selected line's cursor position, creating it if empty, then leave Visual mode |
| `<leader>zp` | Search marks with Snacks picker (`<C-d>`/`dd` to delete, `<C-r>`/`R` to rename) |
| `<leader>zm` | Open the [manager](#manager) for the current set |
| `\z` | Toggle the read-only [sidebar](#sidebar) for the current set (keeps focus in the current window) |
| `<leader>zv` | Show only the current file's marks in one notification (number, line:column, label) |

### Working with numbered marks

- `V` then `<leader>5`: create or update mark **5** at the current cursor position, even if numbers 1–4 are empty.
- `<leader>5` in Normal mode: open mark 5's file at its last cursor position.
- `<leader>%` (Shift+5 on a US keyboard): jump to mark 5's exact line and column.

Updating an existing number keeps its ID, place in the outline, and depth, and refreshes its label from the new line. Visual updates use the cursor endpoint, even across multiple lines. Different numbers may point to the same position.

### Where new marks go

Each project tracks the last active mark separately for each set. Adding or updating a mark, opening its file by number, or jumping to it (including from the manager or picker) makes it active. Adding a duplicate with `<leader>zz` simply makes the existing mark active.

`<leader>zz` inserts a **sibling after the active mark and all its descendants**. With no active mark, it appends at the last row's depth, or at the root of an empty set. It takes the lowest free number without changing existing numbers. Creating a mark in an empty numbered slot with Visual mode follows the same placement rule but uses the requested number.

## Manager

Press `<leader>zm` or run `:lua require("waymark.ui").open()` to edit the current set as Markdown in a floating buffer. Its title counts marks only. The mark picker (`<leader>zp`) shows a tree; snapshot previews include the notes.

The default tree view shows `├─` and `└─` branches and continues guides through indented notes. Enter Insert mode to edit the current line as Markdown, or press `gm` to see the full source:

```markdown
# Authentication

- @1   entry point
  - @2   check **token**
    - @4   verify signature
  - @3   refresh token
- @5   query user

Compare @2 with @3 before changing the expiry check.
- [ ] Test expired tokens
```

**Row order controls navigation.** In this example, `]z` visits **1 → 2 → 4 → 3 → 5 → 1**, even with branches folded. Jump to 2 and add a new location with `<leader>zz`: it gets number 6 and appears **between 4 and 3**, at the same depth as 2.

Indent each level by two spaces. In `- @N   label`, keep `@N` intact and edit the label, which can include Markdown or be empty. `filename:line` is virtual text, so `A` goes straight to the end of the label. Missing files show `[missing]`.

Add headings, paragraphs, quotes, lists, tasks, fenced code blocks and blank lines anywhere, even in an empty set. Standalone `@N` references in prose link to existing marks without cloning them or changing their labels. A mark remains until you remove both its definition and all references. A known `@N` at the start of a line followed by whitespace or end of line counts as a definition; `:w` restores the missing `- `.

Markdown mode uses Neovim's `markdown` filetype and Tree-sitter when available. Plugins such as `render-markdown.nvim` and `markview.nvim` are optional. Tree view uses indentation folds. Set `manager.tree = false` to use regular Markdown rendering and Tree-sitter folds when available. Tree guides require `conceallevel` 2 or 3.

### Editing the tree

| Key | Action |
|---|---|
| `h` / `j` / `k` / `l`, `w` / `b` | Move as in a normal Vim buffer |
| `>>` / `<<`, `V` then `>` / `<` | Indent / outdent one row or a selection |
| `A`, `cw`, `i`, `C` | Edit the label in place; start `C` on the label to replace it |
| `dd`, `3dd`, `V` then `d` | Cut rows; deleting the last row leaves the manager open |
| `p` / `P`, `yy` then `p` | Paste below / above, or duplicate a row |
| `u` / `<C-r>` | Undo / redo edits |
| `za` / `zc` / `zo` | Toggle / close / open a fold |
| `zM` / `zR` | Close / open all folds |
| `gm` | Toggle rendered Markdown / raw text for this window |
| `:w` | Save, renumber in outline order and update inline references |
| `<CR>` | Jump to the `@N` under the cursor or the first reference on the line. With no target, stay open |
| `q` / `<Esc>` | Save edits and close in Normal mode; `<Esc>` in Insert or Visual mode only exits that mode |
| `gs` / `gS` / `gl` | Save a named snapshot / overwrite an existing one / browse snapshots |
| `gC` | Clear all marks and notes in the current set |
| `g?` | Show manager help |

To move a branch, select the parent and its descendants with `V`, cut with `d`, then paste with `p` or `P`. Moving a row preserves its ID, path, and column. Duplicating a definition creates an independent mark with a new ID and the lowest free number.

### Saving and numbering

Leaving Insert mode, closing, jumping or starting a snapshot action saves pending edits, preserving sparse numbers. **Only `:w` renumbers from 1 to N** in outline order, even without edits. It updates references and gutter signs together. Use `u` and `<C-r>` to undo and redo.

The first mark is a root. Each subsequent mark can be at most one level deeper than the preceding mark. Unknown `- @N` definitions are highlighted and saved as text; they do not create locations.

Manager highlights (default links): `WaymarkLabel` → `Title`, `WaymarkIndex` → `Special`, `WaymarkTreeGuide` and `WaymarkLocation` → `Comment`, `WaymarkMissing` → `DiagnosticError`, `WaymarkInvalidLine` → `DiagnosticWarn`.

### Save, load, and manage snapshots

**Save (`gs`):** press `gs`, enter a name such as `review`, and confirm. If the current set was recently saved to or loaded from a snapshot, its name is pre-filled so pressing `<CR>` updates it in place. The snapshot captures the full Markdown document and all marks, including their latest positions, labels, numbers, order and depth. Saving with an existing name overwrites that snapshot. Names cannot contain `/` or `\`.

**Save to existing (`gS`):** press `gS` to choose an existing snapshot from the picker and overwrite it with the current set.

**Load and manage (`gl`):** press `gl` to open the snapshot picker with a live preview of each snapshot's marks and notes:
- `<CR>`: load the selected snapshot into the current set (replaces the current set, preserves saved numbers, and leaves other sets intact).
- `<C-r>` (Insert/Normal) or `R` (Normal): rename the selected snapshot.
- `<C-d>` (Insert/Normal) or `dd` (Normal): delete the selected snapshot file.

The manager reopens after the prompt or picker finishes, including cancellation. With no saved snapshots, `gl` and `gS` display a notification.

Saving uses `vim.ui.input`; snapshot selection and management use Snacks picker (falling back to `vim.ui.select` if Snacks is unavailable). The separate mark-search picker (`<leader>zp`) also uses Snacks.

See [Storage](#storage) for where automatic saves and snapshots live.

## Sidebar

Press `\z` or run `:lua require("waymark.sidebar").toggle()` to toggle a persistent read-only vertical sidebar showing the current set's Markdown outline and tree guides. Opening it keeps focus in your current code window; press `\z` again to close it.

The sidebar updates automatically when you add, edit, remove, or switch mark sets. Focus the sidebar and use:

| Key | Action |
|---|---|
| `<CR>` | Jump the code window to the `@N` under the cursor or the first reference on the line, keeping the sidebar open |
| `gm` | Toggle rendered Markdown / raw text for the sidebar |
| `e` | Open the floating [manager](#manager) to edit the outline |
| `r` | Refresh the sidebar and pull the latest line numbers |
| `za` / `zc` / `zo` / `zM` / `zR` | Fold / unfold branches |
| `q` | Close the sidebar |

## Independent mark sets

Each project has four sets, identified by the symbols **q**, **w**, **e**, and **r**. `<leader>zq`, `<leader>zw`, `<leader>ze`, and `<leader>zr` add the current position to the corresponding set without changing the current set. `<leader>zQ`, `<leader>zW`, `<leader>zE`, and `<leader>zR` switch the current set without adding a mark. `<leader>[q` / `<leader>]q` navigate the `q` set without switching; replace `q` with `w`, `e`, or `r` for the other sets. Each set has its own marks, numbering, labels, and navigation history. Updating, deleting, reordering, and numbered jumps all operate on the selected set.

Only the selected set appears in the gutter, manager, picker, and `<leader>zv` notification. Manager and picker titles include the symbol and refresh when you switch sets. Switching to an empty set shows an empty manager; the mark-search picker closes. Notifications include the relevant symbol, for example `[waymark:w] Waymark 1 added: main.lua:42`.

All four sets and the selected symbol are saved per project and restored on restart. Marks from versions without sets migrate automatically into **q**, preserving their IDs, numbers, and labels. Hidden sets continue tracking code edits without displaying gutter signs.

## Configuration

Override global keymaps through the `keys` table in `setup()`. Unspecified keys keep their defaults; set an entry to `false` to disable it. The manager's internal shortcuts are fixed and are not configured through this table.

```lua
{
  "Michael-Zs/waymark.nvim",
  lazy = false,
  opts = {
    manager = {
      markdown = true,    -- start in Markdown mode, including snapshot previews
      tree = true,        -- render mark rows as a tree in the manager
      wrap = true,        -- soft-wrap long notes
      conceallevel = 2,   -- conceal Markdown syntax
      concealcursor = "", -- cursor-line conceal modes when tree view is off
    },
    sidebar = {
      position = "right", -- "right" | "left"
      width = 40,         -- columns or fraction (0..1) of screen width
      focus = false,      -- keep focus in the current window when opening
    },
    keys = {
      add = "<leader>x",  -- change the add key
      picker = false,     -- disable the picker key; open it via :lua require("waymark.picker").open()
      manager = "<leader>zm", -- open the manager
      sidebar = "\\z",    -- toggle the read-only sidebar
      -- prev / next / view work the same way
      open_prefix = false, -- disable <prefix>1..9 file opens
      jump_prefix = false, -- disable Shift+number precise jumps and Visual updates; or use another prefix, e.g. "g"
      symbol_q = "<leader>zq", -- add to q without switching; symbol_w / symbol_e / symbol_r work the same way
      select_q = "<leader>zQ", -- switch to q; select_w / select_e / select_r work the same way
      prev_q = "<leader>[q",   -- previous in q without switching; prev_w / prev_e / prev_r work the same way
      next_q = "<leader>]q",   -- next in q without switching; next_w / next_e / next_r work the same way
      -- Set any of these keys to false to disable it.
    },
  },
  config = function(_, opts)
    require("waymark").setup(opts)
  end,
}
```

Restart Neovim or run `:Lazy reload waymark.nvim` for changes to take effect.

## Gutter numbers

Marked lines show their Waymark number in Neovim's sign column. Signs follow code edits and refresh when you move or delete marks or save a reordered outline. Saved marks reappear when their files are opened.

The `WaymarkSign` highlight group defaults to `Special`. Signs use priority 20 and respect your `signcolumn` setting. To show multiple marks or other signs on the same line, use `vim.opt.signcolumn = "auto:3"`. Native signs are limited to two columns, so numbers above 99 display as `++`; the manager and picker show the full number.

## Storage

Projects are identified by their Git root (`vim.fs.root(0, { ".git" })`), falling back to the current working directory. `<project-hash>` below is the first 16 characters of the project root's SHA-256 hash.

| Data | Location | When saved |
|---|---|---|
| All four sets and the selected set | `stdpath("data")/waymark/<project-hash>.json` | Automatically after changes and on exit |
| A named copy of one set | `stdpath("data")/waymark/snapshots/<project-hash>/<name>.json` | When you press `gs` or `gS` in the manager |

To see the base directory on your machine, run:

```vim
:echo stdpath('data') . '/waymark'
```

These paths are currently fixed; there is no storage-directory option. Snapshots are project-specific and store absolute file paths.

## Design

- **Project-local**: root is `vim.fs.root(0, {".git"})` with `cwd` fallback; one JSON file per project
- **Persistence format**: project v5 stores `active_symbol` and `symbols = { q, w, e, r }`. Each set and v3 snapshot stores `marks` (ordered locations with stable IDs, numbers, depths, absolute paths, lines, columns and labels) separately from `markdown` (the entire document linked by `@N`). Code edits update positions without rewriting notes.
- **Migration**: projects v1–v4 and snapshots v1–v2 load automatically, generating Markdown from the outline. Projects before v4 and snapshots before v2 load as numbered roots; v1/v2 project marks go into `q`.
- **Follows code movement**: extmarks track insertions/deletions at runtime, and the latest positions are written back before save/jump
- **Fault tolerant**: corrupted JSON, missing files, etc. only affect a single location; invalid entries show `[missing]` in the picker/manager and can be deleted
- **Dependencies**: none required; the picker needs snacks.nvim (bundled with LazyVim), the popup manager uses a native floating window

## API

```lua
local waymark = require("waymark")
waymark.add()                 -- add to the current set
waymark.add("w")              -- add to w without switching
waymark.next()                -- next mark in the current set; previous: waymark.prev()
waymark.next("w")             -- next in w without switching; previous: waymark.prev("w")
waymark.goto_index(5)         -- jump to mark 5's exact position
waymark.update_index(5)       -- create or update mark 5 at the current cursor position
waymark.select_symbol("w")    -- select q / w / e / r; returns true on success
waymark.current_symbol()     -- selected symbol for the current project
waymark.view()               -- notify the current file's marks with their latest positions

require("waymark.ui").open()          -- manager
require("waymark.sidebar").toggle()   -- read-only sidebar (.open() / .close() / .refresh())
require("waymark.picker").open()      -- Snacks mark-search picker
require("waymark.picker").snapshots() -- Snacks snapshot picker (load / rename / delete)

local store = waymark.store
local locations = store.list()      -- selected set in manager order
store.last_id()                     -- last active mark ID in this set
store.replace_locations(locations)  -- replace the set in one batch, refresh signs, and save
store.compact()                     -- renumber in manager order
store.get_index(5)                  -- mark 5, or nil if that slot is empty
store.current_snapshot()            -- last saved/loaded snapshot name for the active set, or nil
store.save_snapshot("review")       -- returns true, path on success; false, error on failure
store.list_snapshots()              -- sorted snapshot names for this project
store.read_snapshot("review")       -- returns sanitized locations from snapshot, or nil, error
store.read_snapshot_doc("review")   -- { marks, markdown } or nil, error
store.markdown()                    -- current document; pass a set name to read another
store.load_snapshot("review")       -- replaces the current set; returns true or false, error
store.rename_snapshot("old", "new") -- renames a snapshot; returns true, path or false, error
store.delete_snapshot("review")     -- deletes a snapshot; returns true or false, error
```

`store.list()` returns a dense array in manager order. Array position can differ from `loc.index`; use `store.get_index(n)` to look up a specific number, which may be empty. Store mutations affect only the selected set; `store.save()` saves all sets. Switching sets emits the `User WaymarkSymbolChanged` autocmd with `ev.data.symbol`.
