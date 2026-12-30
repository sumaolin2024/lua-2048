# 2048 · Lua Edition

> 用 Lua 写规则，用浏览器或终端来玩。Lua 5.1 / LuaJIT 兼容语法内核，经 Fengari 在浏览器中本地运行。

**在线试玩（GitHub Pages）：[sumaolin2024.github.io/lua-2048](https://sumaolin2024.github.io/lua-2048/)**

![2048 游戏界面](screenshots/02-gameplay.png)

这是一个完整可玩的 2048：包含 4×4 棋盘、合并计分、最高分、100 步撤销、提示、胜利/失败弹层、自动存档、响应式布局和动画。**规则、状态、随机生成、撤销、提示评估和存档校验全部由 Lua 实现**；浏览器端只负责画面、输入事件和动画调度。

## 马上开始

### 浏览器版（在线 / 离线）

- **在线试玩**：打开 [GitHub Pages 在线版](https://sumaolin2024.github.io/lua-2048/)，桌面或手机浏览器均可，无需安装任何东西。
- **离线双击**：[`dist/2048.html`](dist/2048.html) 约 292 KB 的单文件，Fengari、Lua 代码、JS 和 CSS 全部内联，不需要联网、不需要本地服务器。
- GitHub Pages 由 `main` 分支的 `/docs` 目录发布，`docs/index.html` 由构建脚本生成，内容与 `dist/index.html` 相同。
- 操作：
  - 键盘：方向键或 `W A S D` 移动；`U` / `Ctrl+Z` 撤销；`H` 提示；`N` 新游戏。
  - 鼠标 / 触屏：在棋盘上滑动，或点击下方的 `← ↑ ↓ →` 按钮；提示时会高亮推荐方向。
- 每步自动保存到浏览器 `localStorage`（键名 `lua2048.save.v1`），刷新或关闭后重新打开会自动恢复。

### 终端版

Windows 上如果已经装好 `fengari-node-cli`（本项目验证环境是 Fengari 0.1.5 / Lua 5.3.4），用随项目附带的 Node 包装器启动交互终端：

```powershell
cd lua-2048
node play.js
node play.js --seed 20261230
node play.js --plain --no-save --script demo_commands.txt
```

`fengari-node-cli` 这个发行版没有向 Lua 暴露 `io.read` / `io.open`，所以 `play.js` 用 Node 提供了同名能力的 `__readline` / `__readfile` / `__writefile` 桥接函数；终端界面循环、规则和存档逻辑仍然在 Lua 里。若本机装有原生 Lua / LuaJIT，也可以直接：

```powershell
lua main.lua
```

直接执行 `fengari main.lua`（不带包装器）时，程序会检测到缺少输入能力，打印替代启动方法后退出，不会崩溃。

终端命令（每行一条，回车执行）：

| 输入 | 作用 |
| --- | --- |
| `w` / `a` / `s` / `d`（或方向键） | 上 / 左 / 下 / 右移动 |
| `u` | 撤销上一步 |
| `h` | 显示提示方向 |
| `n` | 开新局（保留最高分） |
| `c` | 合出 2048 后继续挑战 |
| `s` | 立即保存（`--no-save` 时禁用） |
| `q` | 退出并保存 |

终端选项：`--plain`（无颜色、不清屏）、`--seed N`、`--no-save`、`--save FILE`、`--script FILE`、`--help`。默认使用项目目录下的 `2048-save.json`。

## 功能列表

- **标准 2048 规则**：4×4 棋盘；每次沿一个方向压缩，相邻同值方块两两合并，每个方块每步只参与一次合并（`2 2 4 → 4 4`，不会连锁成 8）。
- **随机生成**：新方块 90% 为 2、10% 为 4；初始局面由两个随机方块开始；每一步变化后只生成一个。
- **计分**：合并所得点数计入得分；最高分跨新局保留并随存档恢复。
- **100 步快照撤销**：每次有效移动前保存完整快照（棋盘、得分、随机数状态、步数、状态、过关确认标记）；撤销后重走同一方向会得到完全相同的随机生成，历史也随存档持久化。
- **提示**：`src/hint.lua` 对每个合法方向模拟滑动、对所有空格和 2/4 生成做期望评估，再用空格数、平滑度、单调性、最大方块和角奖励打分；只做单步推荐，不保证最优解，也不冒充 AI 求解器。
- **胜负流程**：合出 2048 弹出「继续挑战 / 重新开始」；继续后不再重复弹出。棋盘满且无可合并时弹出「撤销一步 / 重新开始」，没有可撤销步骤时禁用撤销按钮。
- **自动存档**：浏览器写入 `localStorage`，终端写入 JSON 文件；读档校验版本、4×4 棋盘、方块是否为 2 的幂、分数/最高分/步数范围、随机数范围、状态合法性、历史快照数量与每个快照字段、状态与局面是否一致；损坏存档自动回退到新局。
- **流畅反馈**：方块滑动（Web Animations API，约 118 ms）、合并/新方块弹出、得分跳动、无操作时棋盘轻晃、方向按钮提示高亮、Toast 与弹层动画。
- **响应式**：桌面宽屏、1366×768 笔记本和 390×844 手机都没有横向/纵向滚动；支持 `prefers-reduced-motion` 减少动画。
- **可复现性**：固定种子 + 自实现伪随机序列；相同种子和操作序列在不同运行间产生相同局面。

## 截图

截图由 [`tests/browser_smoke.js`](tests/browser_smoke.js) 用无头 Chrome 打开真实的单文件构建后截取（测试存档用于展示中后盘颜色，不是手绘设计稿）。

| 提示高亮 | 合出 2048 |
| --- | --- |
| ![提示高亮](screenshots/03-hint.png) | ![合出 2048](screenshots/04-win.png) |
| **游戏结束** | **移动端 390×844** |
| ![游戏结束](screenshots/05-game-over.png) | <img src="screenshots/06-mobile.png" width="260" alt="移动端界面"> |

初始界面见 [`screenshots/01-start.png`](screenshots/01-start.png)。

## 技术设计

### 目录结构

```text
lua-2048/
├─ main.lua                  # 终端版入口（require src/cli.lua）
├─ play.js                   # Fengari-node-cli 的交互输入/文件 I/O 包装器
├─ demo_commands.txt         # 终端演示命令序列
├─ src/
│  ├─ json.lua               # 纯 Lua JSON 编解码（含转义、Unicode、错误拒绝）
│  ├─ game.lua               # 核心规则：滑动合并、生成、计分、撤销、胜负、存档校验
│  ├─ hint.lua               # 单步期望启发式提示
│  └─ cli.lua                # 终端界面、命令解析、颜色输出
├─ web/
│  ├─ index.template.html    # 页面模板
│  ├─ style.css              # 响应式视觉与动画
│  ├─ app.js                 # 浏览器外壳：布局、渲染、输入、动画、localStorage
│  ├─ ui.lua                 # Lua ↔ JS 桥：暴露 init / move / undo / hint 等 API
│  └─ vendor/
│     ├─ fengari-web.js      # Fengari-web 0.1.4（MIT）
│     └─ FENGARI-WEB-LICENSE.txt
├─ scripts/build_web.js      # 把 CSS/JS/Fengari/Lua 模块打包成一个离线 HTML
├─ dist/
│  ├─ 2048.html              # 双击即玩
│  └─ index.html             # 同内容，适合静态托管
├─ docs/index.html           # GitHub Pages 发布入口（构建脚本自动生成）
├─ tests/
│  ├─ run_tests.lua          # 24 组 Lua 测试
│  └─ browser_smoke.js       # 可选的 53 项浏览器端到端检查 + 截图导出
├─ screenshots/
└─ README.md
```

### 谁在做什么

| 层 | 语言 | 职责 |
| --- | --- | --- |
| 规则核心 | Lua | 棋盘状态、滑动/合并、随机生成、计分、撤销、胜负、提示、序列化与校验 |
| 浏览器桥 | Lua（`web/ui.lua`）+ Fengari interop | 把核心方法暴露为 `init/getState/getSave/move/undo/continueAfterWin/hint/newGame`，输出 JSON 字符串 |
| 浏览器外壳 | HTML / CSS / JavaScript | DOM 牌面、滑动与弹层动画、键盘/指针/触摸事件、尺寸适配、localStorage |
| 终端界面 | Lua（`src/cli.lua`） | 读取文本命令、颜色方格、提示消息、文件存档 |

浏览器版里，JavaScript **没有**任何合并规则、计分公式、随机数生成或存档校验；这些判断都由 Lua 引擎完成并返回结果。渲染外壳与 Lua 核心分离，也让同一份规则可以同时驱动浏览器和终端。

### 核心数据与算法

- **棋盘**：长度 16 的扁平数组，`board[(row - 1) * 4 + col]`，0 表示空；所有公开返回值同时带 1-based 索引，和 JSON 数组一一对应。
- **滑动**：`Game.slide_board` 对每行/每列按「靠近目标边缘到远离边缘」收集非零块，顺序两两合并，再压回同一行/列。返回新棋盘、得分、每张原方块的 `from → to` 轨迹与合并目标格，UI 直接用这些轨迹做滑动动画。
- **状态**：`version, size, target, seed, rng, best, board, score, moves, status, wonAcknowledged, history`。`status` 为 `playing / won / over`。
- **撤销**：`history` 最多 100 个快照，每个包含 `board, score, rng, moves, status, wonAcknowledged`；撤销恢复这些字段，`best` 保留历史最高值；快照也会随 `serialize()` 写入存档。
- **随机数**：Park-Miller 最小标准生成器（乘数 16807、模 2147483647），用 Schrage 方法把中间乘积拆成 `16807 × (rng mod 127773) − 2836 × floor(rng / 127773)`，所有中间结果都在 32 位有符号整数范围内。这一步是为了解决 Fengari 的整数运算宽度与 64 位 Lua 不同导致的序列不一致问题；测试里锁定了种子 12345 的前 8 个输出值。
- **提示**：对每个合法方向先滑动（不生成新方块），再对滑动后每个空格分别放入 2（权重 0.9）和 4（权重 0.1），对所有结果求平均分；加上本次合并得分的小幅奖励后取最高方向。
- **存档校验**：读取时不仅检查 JSON 语法，还检查版本/尺寸/目标、棋盘密度与 2 的幂、随机数状态、`best ≥ score`、历史长度与每个快照、以及 `playing` 必须有合法步、`over` 必须无合法步、`won` 必须存在 2048。畸形或篡改存档在 Lua 侧被拒绝，浏览器回退到新局并覆盖损坏数据。
- **JSON**：手写编码器按键名排序输出，保证同一状态序列化稳定；解码器支持字符串转义、Unicode 代理对，拒绝尾随数据、错误结构和超深嵌套。

### 浏览器桥与动画

- Fengari-web 运行 `<script type='application/lua'>` 中的 Lua；Lua 通过 `require 'js'` 取得 `window`，调用 `window.Lua2048Host:attach(api)`，JavaScript 获得带 `.get(name).apply(null, args)` 的 Lua 表代理。
- 因为 Fengari interop 调用 Lua 函数时会把 `this` 作为第一个参数，Lua API 函数统一用 `function(_, ...)` 接收，避免参数错位。
- 移动流程：JS 调 Lua `move(direction)` → Lua 返回 `{ moved, gained, transitions, mergedCells, spawned, state }` → JS 先用 `transitions` 在 motion layer 播放滑动动画，约 135 ms 后移除临时节点并按最终 `state` 重绘，同时给合并/新方块加弹出类，最后把 `getSave()` 写入 localStorage。
- 合并/新块动画与得分跳动由 CSS keyframes 完成；`prefers-reduced-motion` 下跳过滑动并缩短其他动效。
- 键盘在 `document` 上监听，棋盘、方向键按钮、提示按钮、弹层按钮都能触发同一组动作；指针事件同时覆盖鼠标拖动与触屏滑动。

### 单文件构建

`node scripts/build_web.js` 读取模板，把 CSS、`app.js`、`fengari-web.js` 和三份 Lua 模块（通过 `package.preload` 注册）内联到同一个 HTML。整个过程无网络请求，生成 `dist/2048.html`、`dist/index.html` 与 `docs/index.html`（三份内容相同）。`dist/` 里的文件可以直接双击离线运行；`docs/index.html` 是 GitHub Pages 的发布入口。这样浏览器直接以 `file://` 打开也能执行 Lua，不依赖 CDN 或本地服务器。

## 测试与验证

### 当前结果（本次环境实测）

| 检查 | 结果 |
| --- | --- |
| Lua 单元/工程化测试（`fengari tests/run_tests.lua`） | **24 / 24 组通过，9,252 / 9,252 条断言通过** |
| 无头 Chrome 端到端检查（`node tests/browser_smoke.js`） | **53 / 53 项通过**，控制台 0 错误 |
| 截图分辨率与布局 | 1440×1000@1.5x（2160×1500）桌面 5 张、390×844@2x 手机 1 张；1366×768 与 390×844 均无滚动条溢出 |
| 终端版（Fengari 0.1.5 + Node 包装器） | 命令移动、提示、撤销、新局、JSON 存档与重新载入均已走通 |

### 运行测试

```powershell
# 1) 纯 Lua 测试
fengari tests\run_tests.lua

# 2) 重新构建浏览器单文件
node scripts\build_web.js

# 3) 可选：浏览器端到端检查（需要 Chrome 或 Edge）
npm install puppeteer-core
node tests\browser_smoke.js
```

`browser_smoke.js` 会自动寻找 Chrome / Edge（找不到时读取 `CHROME_PATH` 环境变量），直接打开 `file://.../dist/2048.html`，不启动服务器。

### 覆盖内容

Lua 测试通过 `tests/run_tests.lua` 自带的轻量断言框架运行，覆盖：

- JSON 往返、排序稳定输出、中文与代理对，以及空输入、截断、非法转义、尾随数据等 15 类畸形输入；
- 初始两块位置、种子归一化、Park-Miller 已知序列、2/4 生成比例与空位选择；
- 左/右/上/下四个方向的 20 余个合并用例（含 `2 2 4 → 4 4`、`4 4 4 4 → 8 8`、无操作不生成）；
- 每次有效移动的轨迹覆盖所有源方块、合并目标与得分；
- 撤销恢复全部字段、撤销后按相同方向重放得到相同随机结果、100 步历史上限、最高分不被撤销/新局降低；
- 达到 2048 的胜利提示、提示期间禁止移动、继续挑战后不重复弹窗、无步可走时继续直接结束、棋盘填满触发结束、结束后撤销恢复可玩；
- 存档往返字节一致、胜/负终局存档可读、22 类损坏/不一致数据被拒绝（版本、尺寸、非法方块、短棋盘、负分、最高分倒挂、随机数越界、缺失/过长/损坏历史、状态与局面矛盾等）；
- 提示只返回合法方向、唯一合法走法时返回该方向、整齐且留空的棋盘评分高于杂乱棋盘；
- 18 个固定种子、每个至多 45 步随机对局：每步后轨迹数量与源方块数一致、存档往返稳定、步数/分数关系正确，最后全部撤销回到初始棋盘/分数/随机状态。

浏览器端到端检查（53 项）覆盖：首屏两方块与 HUD、方向键/`U`/`Ctrl+Z`、方向按钮点击、滑动输入、`H` 提示高亮、无操作方向提示、确定性合并与分数、合并/新块动画类、刷新后 localStorage 恢复、新局保留最高分、胜利弹层继续挑战、失败弹层撤销、损坏 localStorage 回退、1366×768 与 390×844 无滚动溢出、手机断点触摸点击，以及全程无浏览器控制台错误。

## 已知边界与可继续迭代

- **浏览器渲染外壳是 JS/CSS，不是 Lua**；这样做是为了让作品能直接双击、在任意设备上展示，同时把 Lua 规则核心保持纯粹。如果要求「连 HTML/DOM 也由 Lua 操作」，可以修改 `web/ui.lua` 接管界面——当前是取舍，不是遗漏。
- 提示是单步期望启发式，只看一步，不保证最优解或最高分；真正的 2048 AI 可以采用多步 expectimax、位棋盘与转置表，但那超出本次小作品范围。
- 尚未做音效、排行榜、手动输入种子、回放导出或双人对战。
- 浏览器端依赖 `localStorage`；无痕模式或禁用存储时玩法正常但不会跨刷新保存。
- 终端版在 Windows 上推荐 `node play.js`；`fengari main.lua` 裸启动因 fengari-node-cli 缺少 `io.read/io.open` 只能显示提示退出，原生 Lua/LuaJIT 则不受此限制。
- 仅在 Fengari 0.1.5（Lua 5.3.4）与 Chrome 上实跑；代码刻意避免 `//`、位运算、`goto` 等新语法并要求 Lua 5.1/LuaJIT 兼容，但未在真实 Cocos2d-x / LuaJIT 进程中跑过。

可迭代方向：接入 Cocos2d-x 同构 Lua 逻辑层、位棋盘 + 多步搜索提示、动画队列与撤销动画、成就/排行榜、种子输入与回放。

## 写进简历

可直接粘贴的项目经历、精简版、数字依据与面试前自查清单见 [`简历项目描述.md`](简历项目描述.md)。

## 第三方说明

- 唯一的第三方运行时是 [Fengari-web](https://github.com/fengari-lua/fengari-web) 0.1.4（MIT），已内联在离线 HTML 中，许可证见 [`web/vendor/FENGARI-WEB-LICENSE.txt`](web/vendor/FENGARI-WEB-LICENSE.txt)。
- 其余 Lua/JS/CSS/HTML 代码、界面配色和图案均为本项目原创；界面字体使用系统自带的 Segoe UI / Microsoft YaHei UI 等回退字体，不加载网络字体或图片。
- 截图中的盘面来自 `tests/browser_smoke.js` 的固定测试存档，用于展示不同数值方块配色；真实对局流程由同一套代码驱动。
