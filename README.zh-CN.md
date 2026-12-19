# waymark.nvim

[English](README.md) | 简体中文

轻量 Location List：基本单位是 **file + exact cursor position**（同一文件可有多个位置）。

每个项目有四个独立分组，每组标记都可以编辑成树状大纲。标记随代码编辑移动，重启 Neovim 后自动恢复。你还可以用命名快照保存和恢复大纲。

## 安装（lazy.nvim / LazyVim）

```lua
{
  "Michael-Zs/waymark.nvim",
  lazy = false,
  config = function()
    require("waymark").setup({})
  end,
}
```

## 快速上手

1. 在三个位置分别按 `<leader>zz` 添加标记。
2. 按 `<leader>zm` 打开 [Manager](#manager)。在第二行按 `>>`，将它变成第一行的子节点。按 `A` 在标签末尾追加文字，再按 `<Esc>` 退出插入模式。
3. 输入 `:w` 并回车保存，按 `q` 关闭。用 `[z` / `]z` 按大纲顺序跳转。
4. 在 Manager 中按 `gs` 保存命名快照，以后按 `gl` 加载。

初始分组是 `q`。每个项目都会记住当前分组并自动保存修改；命名快照用于保留可重复加载的分组副本。

## 全局快捷键

除特别注明外，以下快捷键均用于普通模式。`<leader>` 使用你的 Neovim leader 键。

| 键 | 功能 |
|---|---|
| `<leader>zz` | 用最小空闲编号将当前位置添加到当前分组（重复位置不重复添加） |
| `<leader>zq` / `<leader>zw` / `<leader>ze` / `<leader>zr` | 将当前位置添加到 `q` / `w` / `e` / `r` 分组，不切换当前分组 |
| `<leader>zQ` / `<leader>zW` / `<leader>zE` / `<leader>zR` | 切换当前分组到 `q` / `w` / `e` / `r`，不添加标记 |
| `[z` / `]z` | 按 Manager 从上到下的顺序跳到上一个 / 下一个标记（跨文件，首尾循环） |
| `<leader>[q` / `<leader>]q` | 在 `q` 分组中跳到上一个 / 下一个位置，不切换当前分组（`w` / `e` / `r` 同理） |
| `<leader>1..9` | 打开编号 1–9 的标记对应的文件，并恢复该文件上次的光标位置 |
| `<leader>!@#$%^&*(`（Shift+1..9） | 精确跳转到标记位置 |
| `V` 后按 `<leader>1..9` | 将指定编号设置为所选行的光标位置；该编号为空时直接创建，并退出可视模式 |
| `<leader>zp` | Snacks picker 搜索位置（`<C-d>`/`dd` 删除，`<C-r>`/`R` 重命名） |
| `<leader>zm` | 打开当前分组的 [manager](#manager) |
| `\z` | 开关当前分组的只读 [侧边栏](#侧边栏)（焦点留在原窗口） |
| `<leader>zv` | 用一条通知显示当前文件的所有位置（编号、行:列、标签） |

### 使用编号标记

- `V` 后按 `<leader>5`：在当前光标位置创建或更新编号 **5**，即使 1–4 为空也可以。
- 普通模式下按 `<leader>5`：打开编号 5 对应的文件，恢复该文件上次的光标位置。
- `<leader>%`（US 键盘上的 Shift+5）：跳到编号 5 的精确行列。

更新已有编号会保留 ID、在大纲中的位置和层级，并以新行文本刷新标签。可视模式使用光标所在的选择端点，多行选择也一样。不同编号可以指向同一位置。

### 新标记插在哪里

每个项目的各个分组分别记录最近操作的标记。添加或更新标记、按编号打开文件、跳转到标记（包括从 Manager 或 picker 跳转）都会将它设为活动标记。用 `<leader>zz` 重复添加同一位置时，只会激活已有标记。

`<leader>zz` 会在**活动标记的整棵子树之后插入同级标记**。没有有效的活动标记时，追加到末尾并沿用最后一行的层级；空分组则从根节点开始。新标记使用最小空闲编号，已有编号保持不变。在可视模式下指定空闲编号时，插入规则相同，但使用指定的编号。

## Manager

按 `<leader>zm` 或执行 `:lua require("waymark.ui").open()`，在浮动缓冲区中用 Markdown 编辑当前分组。标题只统计标记。标记搜索 picker（`<leader>zp`）显示树状大纲，快照预览则包含笔记。

默认用 `├─` 和 `└─` 显示树状层级，缩进的笔记旁也会延续引导线。进入插入模式可编辑当前行的 Markdown 原文，按 `gm` 可查看整份原文：

```markdown
# 身份验证

- @1   入口
  - @2   检查 **token**
    - @4   验证签名
  - @3   刷新 token
- @5   查询用户

修改过期时间检查前，先对照 @2 和 @3。
- [ ] 测试过期 token
```

**跳转顺序由行序决定。** 上例中，`]z` 按 **1 → 2 → 4 → 3 → 5 → 1** 循环跳转，折叠分支也不影响顺序。跳到 2 后，在新位置按 `<leader>zz`，新标记的编号为 6，插在 **4 和 3 之间**，与 2 同级。

每级缩进两个空格。标记行格式为 `- @N   标签`，编辑时请保留 `@N`。标签可以使用 Markdown，也可以留空。行尾的 `文件名:行号` 是虚拟文本，所以按 `A` 会直接到达标签末尾。文件不存在时显示 `[missing]`。

可以自由插入标题、段落、引用、列表、任务、围栏代码块和空行，空分组也能单独保存笔记。段落中用独立的 `@N` 引用已有标记，不会克隆标记或改变标签。删除定义及所有引用后，标记才会被移除。行首的已知 `@N` 后跟空白或行尾时也视为定义，`:w` 会补回遗漏的 `- `。

默认使用 Neovim 的 `markdown` 文件类型和可用的 Tree-sitter 解析器。可选装 `render-markdown.nvim` 或 `markview.nvim`。树状视图按缩进折叠，需要 `conceallevel` 为 2 或 3。设置 `manager.tree = false` 可使用普通 Markdown 渲染，并在可用时使用 Tree-sitter 折叠。

### 编辑树状大纲

| 键 | 操作 |
|---|---|
| `h` / `j` / `k` / `l`、`w` / `b` | 按 Vim 原生方式移动光标 |
| `>>` / `<<`、`V` 后按 `>` / `<` | 增加 / 减少单行或选区的缩进 |
| `A`、`cw`、`i`、`C` | 原地编辑标签；在标签开头按 `C` 可替换整个标签 |
| `dd`、`3dd`、`V` 后按 `d` | 剪切一行或多行；删除最后一行后 Manager 仍保持打开 |
| `p` / `P`、`yy` 后按 `p` | 在下方 / 上方粘贴，或复制一行 |
| `u` / `<C-r>` | 撤销 / 重做 |
| `za` / `zc` / `zo` | 切换折叠 / 折叠 / 展开 |
| `zM` / `zR` | 折叠 / 展开全部子树 |
| `gm` | 在当前窗口切换 Markdown 渲染与原文 |
| `:w` | 保存，按大纲顺序连续编号并更新行内引用 |
| `<CR>` | 跳到光标所在的 `@N`，否则跳到本行第一个有效引用；无目标时保持打开 |
| `q` / `<Esc>` | 普通模式下保存修改并关闭；插入或可视模式下 `<Esc>` 仅退出该模式 |
| `gs` / `gS` / `gl` | 保存命名快照 / 覆盖已有快照 / 浏览快照 |
| `gC` | 清空当前分组的全部标记和笔记 |
| `g?` | 显示 Manager 帮助 |

移动整个分支时，用 `V` 选中父节点和所有后代，按 `d` 剪切，再用 `p` 或 `P` 粘贴。移动行会保留 ID、路径和列号。复制定义行会创建独立标记，副本获得新 ID 和最小空闲编号。

### 保存与编号

退出插入模式、关闭、跳转或执行快照操作时，Manager 会提交修改并保留稀疏编号。**只有 `:w` 会按大纲顺序从 1 到 N 连续编号**，同时更新引用和左侧标记，即使没有修改也会生效。可用 `u` 和 `<C-r>` 撤销和重做。

第一条标记是根节点，后续每条最多比前一条深一级。未知编号的 `- @N` 定义行会高亮提示并保留为文本，不会创建位置。

Manager 高亮组及默认链接：`WaymarkLabel` → `Title`，`WaymarkIndex` → `Special`，`WaymarkTreeGuide` 和 `WaymarkLocation` → `Comment`，`WaymarkMissing` → `DiagnosticError`，`WaymarkInvalidLine` → `DiagnosticWarn`。

### 保存、加载与管理快照

**保存（`gs`）：**按 `gs`，输入名称（例如 `review`）并确认。如果当前分组最近保存或加载过某个快照，输入框会自动预填该名称，直接按 `<CR>` 即可原位更新。快照记录完整 Markdown 文档及全部标记的文件路径、最新位置、标签、编号、行序和层级。同名保存会覆盖已有快照。名称不能包含 `/` 或 `\`。

**保存到已有快照（`gS`）：**按 `gS` 从快照列表中选择一个已有快照，直接将当前分组覆盖保存到该文件。

**加载与管理（`gl`）：**按 `gl` 打开快照 picker（右侧实时预览标记和笔记）：
- `<CR>`：将该快照加载到当前分组（替换当前分组，保留快照中的编号，其他分组不受影响）。
- `<C-r>`（插入/普通模式）或 `R`（普通模式）：重命名选中的快照。
- `<C-d>`（插入/普通模式）或 `dd`（普通模式）：删除选中的快照文件。

输入或选择结束后（包括取消），manager 会重新打开。没有快照时，按 `gl` 或 `gS` 会显示通知。

保存使用 `vim.ui.input`；快照选择与管理使用 Snacks picker（未安装 Snacks 时回退到 `vim.ui.select`）。搜索单个标记的 picker（`<leader>zp`）同样使用 Snacks。

自动保存与快照的文件位置见[存储位置](#存储位置)。

## 侧边栏

按 `\z` 或执行 `:lua require("waymark.sidebar").toggle()`，开关一个常驻的只读垂直侧边栏，展示当前分组的 Markdown 大纲和树状引导线。打开时焦点保持在当前代码窗口，再按 `\z` 关闭。

添加、修改、删除标记或切换分组时，侧边栏会自动刷新。聚焦侧边栏后可使用以下快捷键：

| 键 | 操作 |
|---|---|
| `<CR>` | 在代码窗口跳转到光标所在或本行首个有效 `@N` 的精确位置，并保持侧边栏打开 |
| `gm` | 切换 Markdown 渲染与原文 |
| `e` | 打开浮动 [Manager](#manager) 编辑大纲 |
| `r` | 手动刷新侧边栏并同步最新行号 |
| `za` / `zc` / `zo` / `zM` / `zR` | 折叠 / 展开分支 |
| `q` | 关闭侧边栏 |

## 独立标记分组

每个项目有 **q、w、e、r** 四个分组。`<leader>zq`、`<leader>zw`、`<leader>ze`、`<leader>zr` 会将当前位置添加到对应分组，但不会改变当前分组；`<leader>zQ`、`<leader>zW`、`<leader>zE`、`<leader>zR` 只切换当前分组，不添加标记。`<leader>[q` / `<leader>]q` 只在 `q` 分组中导航，不切换当前分组，将 `q` 换成 `w`、`e`、`r` 即可操作其他组。各组拥有独立的位置、编号、标签和导航记录，更新、删除、排序和数字跳转都作用于当前分组。

gutter、manager、picker 和 `<leader>zv` 通知只显示当前分组。manager 和 picker 标题包含分组标识，切换时立即刷新。切到空分组时，manager 显示空列表，标记搜索 picker 则关闭。通知带有相关分组标识，例如 `[waymark:w] Waymark 1 added: main.lua:42`。

四组数据及当前选择按项目保存，重启后自动恢复。尚未支持分组的旧版数据自动迁移到 **q**，保留原有 ID、编号和标签。隐藏分组仍会跟随代码编辑移动，但不会显示 gutter 标记。

## 配置

通过 `setup()` 的 `keys` 表覆盖全局快捷键。未指定的键保持默认，单项设为 `false` 可禁用该键。manager 内部快捷键是固定的，不通过此表配置。

```lua
{
  "Michael-Zs/waymark.nvim",
  lazy = false,
  opts = {
    manager = {
      tree = true,        -- 在 Manager 中以树状显示标记
      markdown = true,    -- 默认启用 Markdown 渲染，也适用于快照预览
      wrap = true,        -- 长段落软换行
      conceallevel = 2,   -- Markdown 语法隐藏级别
      concealcursor = "", -- 关闭树状视图时，指定光标行隐藏语法的模式
    },
    sidebar = {
      position = "right", -- "right" | "left"
      width = 40,         -- 列数，或 0~1 小数表示屏幕宽度比例
      focus = false,      -- 打开时焦点留在原代码窗口
    },
    keys = {
      add = "<leader>x",  -- 修改添加键
      picker = false,     -- 禁用 picker 键，需要时用 :lua require("waymark.picker").open()
      manager = "<leader>zm", -- 打开 manager
      sidebar = "\\z",    -- 开关只读侧边栏
      -- prev / next / view 同理
      open_prefix = false, -- 禁用 <prefix>1..9 打开文件
      jump_prefix = false, -- 禁用 Shift+数字精确跳转和可视模式更新；也可换成其他前缀，如 "g"
      symbol_q = "<leader>zq", -- 添加到 q 但不切换；symbol_w / symbol_e / symbol_r 同理
      select_q = "<leader>zQ", -- 切换到 q；select_w / select_e / select_r 同理
      prev_q = "<leader>[q",   -- 在 q 中跳到上一个，不切换分组；prev_w / prev_e / prev_r 同理
      next_q = "<leader>]q",   -- 在 q 中跳到下一个，不切换分组；next_w / next_e / next_r 同理
      -- 以上键位均可设为 false 来禁用。
    },
  },
  config = function(_, opts)
    require("waymark").setup(opts)
  end,
}
```

改完重启或 `:Lazy reload waymark.nvim` 生效。

## Gutter 编号

已标记行会在 Neovim 左侧的 sign column 显示 Waymark 编号。编号随代码编辑移动，在移动或删除标记、保存重新排序的大纲时同步刷新。重新打开文件时会恢复已保存的标记。

高亮组 `WaymarkSign` 默认链接到 `Special`，sign 优先级为 20，显示遵循你的 `signcolumn` 设置。同一行有多个标记或其他 sign 时，可用 `vim.opt.signcolumn = "auto:3"` 显示多个。原生 sign 最多占两列，因此大于 99 的编号显示为 `++`；manager 和 picker 仍显示完整编号。

## 存储位置

项目以 Git 根目录（`vim.fs.root(0, { ".git" })`）识别，找不到时使用当前工作目录。下方的 `<项目哈希>` 是项目根目录 SHA-256 哈希的前 16 个字符。

| 数据 | 位置 | 保存时机 |
|---|---|---|
| 四个分组及当前选择 | `stdpath("data")/waymark/<项目哈希>.json` | 修改后及退出时自动保存 |
| 单个分组的命名副本 | `stdpath("data")/waymark/snapshots/<项目哈希>/<名称>.json` | 在 manager 中按 `gs` 或 `gS` 保存 |

在 Neovim 中执行以下命令，查看本机的基础目录：

```vim
:echo stdpath('data') . '/waymark'
```

目前路径固定，没有存储目录配置项。快照按项目隔离，标记使用绝对文件路径。

## 设计

- **project-local**：`vim.fs.root(0, {".git"})`，fallback `cwd`；每个 project 一个 JSON 文件
- **持久化格式**：项目 v5 保存 `active_symbol` 和 `symbols = { q, w, e, r }`。每个分组及 v3 快照分开保存 `marks`（按大纲顺序记录稳定 ID、编号、层级、绝对路径、行列和标签）和 `markdown`（通过 `@N` 关联的完整文档）。编辑代码只更新位置，不改写笔记。
- **迁移**：自动加载项目 v1–v4 和快照 v1–v2，按已有大纲生成 Markdown。项目 v4 之前和快照 v2 之前的条目作为根节点加载，保留原编号。项目 v1/v2 的标记归入 `q`。
- **代码移动跟随**：运行时用 extmark 跟随插入/删除，保存/跳转前回写最新位置
- **容错**：JSON 损坏、文件缺失等只影响单条 location，失效项在 picker/manager 中显示 `[missing]`，可删除
- **依赖**：无硬依赖；picker 需要 snacks.nvim（LazyVim 自带），popup manager 用原生 floating window

## API

```lua
local waymark = require("waymark")
waymark.add()                 -- 添加到当前分组
waymark.add("w")              -- 添加到 w，不切换分组
waymark.next()                -- 当前分组的下一个；上一个：waymark.prev()
waymark.next("w")             -- w 中的下一个，不切换分组；上一个：waymark.prev("w")
waymark.goto_index(5)         -- 精确跳到编号 5
waymark.update_index(5)       -- 在当前光标位置创建或更新编号 5
waymark.select_symbol("w")    -- 选择 q / w / e / r，成功返回 true
waymark.current_symbol()     -- 当前项目选中的分组标识
waymark.view()               -- 通知显示当前文件的位置列表，使用最新行列

require("waymark.ui").open()          -- manager
require("waymark.sidebar").toggle()   -- 只读侧边栏（.open() / .close() / .refresh()）
require("waymark.picker").open()      -- Snacks 标记搜索 picker
require("waymark.picker").snapshots() -- Snacks 快照管理 picker（加载 / 重命名 / 删除）

local store = waymark.store
local locations = store.list()      -- 当前分组的标记，按 Manager 顺序排列
store.last_id()                     -- 当前分组最近活动的标记 ID
store.replace_locations(locations)  -- 批量替换当前分组、刷新标记并保存
store.compact()                     -- 按 Manager 顺序连续编号
store.get_index(5)                  -- 编号 5 的标记，编号为空时返回 nil
store.current_snapshot()            -- 当前分组最近保存/加载的快照名，无则返回 nil
store.save_snapshot("review")       -- 成功返回 true, path；失败返回 false, error
store.list_snapshots()              -- 当前项目的快照名称，已排序
store.read_snapshot("review")       -- 读取快照中的标记列表，失败返回 nil, error
store.read_snapshot_doc("review")   -- 返回 { marks, markdown }，失败返回 nil, error
store.markdown()                    -- 当前文档；可传入分组名读取其他分组
store.load_snapshot("review")       -- 替换当前分组，返回 true 或 false, error
store.rename_snapshot("old", "new") -- 重命名快照，返回 true, path 或 false, error
store.delete_snapshot("review")     -- 删除快照，返回 true 或 false, error
```

`store.list()` 返回按 Manager 顺序排列的连续数组，数组下标可能与 `loc.index` 不同；查询指定编号请使用 `store.get_index(n)`，该编号可能为空。数据修改仅作用于当前分组，`store.save()` 保存所有分组。切换分组会触发 `User WaymarkSymbolChanged` autocmd，可通过 `ev.data.symbol` 获取分组标识。
