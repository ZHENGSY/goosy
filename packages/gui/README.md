# gui (v1.1.0)

[English](README.en.md) | 简体中文

`gui` 是给 Goose / Goosy 用的桌面 GUI 组件包，参照 Blood 的 `ui` + `ui.kit`
实现：同一套 zinc 中性色 + `#dc2626` 红强调色，同样的圆角、间距、字号和状态叠色，
直接画在 Goose 自带的 `gfx` + `ui`（Nuklear）之上。

模型是**即时模式**：每帧用显式矩形声明控件，控件通过返回值报告这一帧发生了什么；
所有状态都在调用方自己的结构体里，包里没有保留树、回调或隐藏全局。

![中文全能力展示界面](showcase-zh.png)

一屏展示全部控件与实时状态；英文版见 [`examples/showcase_en.goose`](examples/showcase_en.goose)：

![英文全能力展示界面](showcase-en.png)

## 目录

```
goose-GUI/
  gui.goose                 包入口（namespace gui）：主题、字体、控件、启动助手
  cjk.goose                 默认字形区间表（GB2312 一级 3755 字 + 标点/符号）
  gui.build                 包构建配置 exclude = ["prototype", "examples", "tests"]
  examples/
    showcase_zh.goose       中文全能力展示界面（一屏覆盖所有控件与交互）
    showcase_en.goose       英文全能力展示界面（同一界面的英文版）
    counter.goose           最小应用：计数 + 两个按钮
    checklist.goose         待办清单：输入框、筛选、勾选、删除、进度
    settings.goose          设置面板：表单控件、校验提示、实时摘要、保存 toast
    gallery.goose           全组件总览（深色 / 浅色）
    netscan.goose           两栏扫描面板（参照 Blood netScan）
  README.en.md              README 英文版
  tests/
    test_gui.goose          无头交互测试：点击、勾选、分段、输入、滑块
    test_widgets.goose      几何与交互测试：标签页、单选、紧凑开关、吸附、主题与缩放
    test_input.goose        右键菜单、滚轮滚动、Tab/Shift+Tab 焦点遍历与键盘激活
  docs/
    api.md                  完整 API 参考
    blood-mapping.md        Blood ui / ui.kit → gui 对照与差距
  prototype/                前期调研与原型（不参与编译）
  *.png                     示例截图（在包根目录无头运行生成）
```

## 一个最小的应用

窗口显示一个计数和两个按钮。状态是一个普通结构体；`draw_app` 读它，并在控件
报告点击时改它。这就是全部模型。

```goose
import std;
import gfx;
import ui;
import gui from "path/to/goose-GUI";   // 或 "../packages/gui"

struct App { count: i64 }

fn draw_app(app: App&, g: gui::Gui&) {
    let t = g.theme;
    gui::text(g, gui::rect(24.0, 28.0, 300.0, 32.0), str("点击了 ", app.count, " 次"), g.fonts.large, t.text, gui::Align.Left);
    if gui::button(g, gui::rect(24.0, 88.0, 120.0, 32.0), "加一", gui::ButtonKind.Primary) {
        app.count += 1;
    }
    if gui::button(g, gui::rect(152.0, 88.0, 120.0, 32.0), "清零", gui::ButtonKind.Secondary) {
        app.count = 0;
    }
}

fn main() {
    guard gfx::open("Counter", 320, 160) else { return; }
    defer gfx::close();
    var g = gui::create(320.0, 160.0, gfx::display_scale(), gui::theme_dark());
    defer gui::destroy(g);

    var app = App { count: 0 };
    while gui::begin(g) {
        draw_app(app, g);
        gui::end(g);
    }
}
```

完整版本（带 `--headless` 截图参数）在 `examples/counter.goose`。

要点：

- **引用参数直接传变量**：`gui::begin(g)`、`gui::row(c, 32.0)`、`gui::field(g, r, buf)`，
  Goose 自动按引用传递 `Gui&` / `Col&` / `T&`，不加 `&`。
- **`while gui::begin(g) { ... gui::end(g); }`**：`begin` 推进一帧并抓取本帧输入，
  窗口关闭时返回 `false`；`end` 提交并呈现。`begin` 与 `end` 必须成对。
- **缩放**：逻辑画布 `width × height`，`scale` 取 `gfx::display_scale()`（本机 Retina
  实测 2.0）。绘制全部用逻辑坐标，只有和无头屏幕打交道时按 `像素 = 逻辑 × scale`。

## 接入项目

把包放到项目可导入的位置，然后 `import gui from "<路径>";`。本仓库已经把整包复制到
Goosy 工作区的 `goosy/packages/gui/`：

```goose
import gui from "../packages/gui";   // 例如 goosy/samples/ 下的程序
// import gui from "/Users/zhengsiyu/Documents/project/goose-GUI";  // 或绝对路径
```

- 路径相对于**写 import 的那个文件**；包内 `examples/`、`tests/` 用 `import gui from "..";`。
- 程序需要 `import gfx; import ui;`（`gui` 自己已导入，但示例和类型标注里会直接用到）。
- 只依赖 Goose 自带的 `gfx`、`ui`、`std`、`os`，没有第三方包、没有 C 源码。
- `gui.build` 的 `exclude = ["prototype", "examples", "tests"]` 只影响把包本身当包构建时
  遍历哪些文件；`docs/` 与 PNG 不参与编译。

## 示例

每个示例都同时是真实窗口程序和可截图的无头程序，命令行参数统一由
`gui::parse_options` 解析（`--headless`、`--frames N`、`--light`、`--shot NAME`）。

| 示例 | 展示什么 | 截图 |
|---|---|---|
| `examples/showcase_zh.goose` | **中文全能力展示**：主题切换、4 种卡片、4×3 按钮、6 种徽章、键帽、输入框、分段、两种标签页、复选框、单选、两种开关、滑块、进度条、三档仪表、4 种提示框、toast、空状态、排版、调色板、裁剪、自绘与实时状态 | ![showcase-zh](showcase-zh.png) |
| `examples/showcase_en.goose` | 同一界面的英文版 | ![showcase-en](showcase-en.png) |
| `examples/counter.goose` | 最小状态 + 两个按钮 | ![counter](counter.png) |
| `examples/checklist.goose` | 固定容量任务数组、输入框回车添加、筛选标签、勾选/删除、进度条、空状态 | ![checklist](checklist.png) |
| `examples/settings.goose` | 分页标签、表单行、校验提示、实时摘要、调色板色块、保存 toast、运行期切换主题 | ![settings](settings.png) |
| `examples/gallery.goose` | 每个组件各占一格，含 `--light` 浅色版 | ![gallery](gallery.png) |
| `examples/netscan.goose` | 两栏扫描面板：任务配置表单、协议分段、进度卡、报告卡 | ![netscan](netscan.png) |

## 运行示例与测试

```bash
GOOSY=/Users/zhengsiyu/Documents/project/goosy-lang/goosy/build/goosy
cd ~/Documents/project/goose-GUI

# 真实窗口
$GOOSY run examples/checklist.goose

# 无头渲染：在 2x 离屏屏幕上画 3 帧并保存 PNG（文件名相对当前目录）
$GOOSY run examples/showcase_zh.goose -- --headless
$GOOSY run examples/showcase_en.goose -- --headless --light --shot showcase-en-light.png
$GOOSY run examples/gallery.goose -- --headless --light --shot gallery-light.png
$GOOSY run examples/netscan.goose -- --headless --frames 5 --shot /tmp/netscan.png

# 交互测试（无头注入鼠标/键盘并断言，输出 PASS 并保存 tests/*.png）
$GOOSY run tests/test_gui.goose
$GOOSY run tests/test_widgets.goose

# 静态检查
for f in examples/*.goose tests/*.goose; do $GOOSY check "$f"; done
```

预期输出：

```
PASS: clicks=1 checked=true seg=1 switch=true buf=[lan-scanX] slider=0.75 shot=true
PASS: tab=2 radio=1 clicks=1 compact=true slider=0.5 shot=true
PASS: a=1 b=1 buf=[Zabc] shift_tab=1 slider=0.5 scroll=24.0 menu=1 shot=true
```

窗口模式下 `--frames N` 同样生效（画完 N 帧自动退出），不传则一直运行到关闭窗口。

## 画布、帧与输入

- `gui::create(width, height, scale, theme)` 在 `gfx::open` / `gfx::open_headless`
  之后调用；`gui::destroy(g)` 在 `gfx::close()` 之前调用（用 `defer` 时先声明
  `defer gfx::close()`，再声明 `defer gui::destroy(g)`）。
- `gui::begin` 依次做：`gfx::frame()` → 同步主题到编辑框样式 → `ui::input_from_gfx`
  → 抓取输入（`g.mouse_x/y` 为逻辑坐标；`mouse_*` 左键、`right_*` 右键、
  `wheel` 滚轮行数；`tab_next/tab_prev/activate/escape/key_left/key_right/key_up/key_down`
  为键盘边沿）→ 重置逐帧控件 ID 与焦点序号 → 打开整屏 ui 根节点。
- `gui::end` 绘制键盘焦点环、关闭根节点、用 `theme.bg` 清屏并 `ui::render`。
- 测试/自动化：`gfx::inject_mouse(px, py, gfx::MOUSE_LEFT, down)`（像素坐标，即逻辑
  坐标 × scale）和 `gfx::inject_text("X")` 驱动输入，`gfx::screenshot("out.png")` 保存
  当前帧。见 `tests/`。

## 布局

所有控件都是 `fn(&Gui, ui::Rect, ...)`，没有自动布局引擎。两种写法混用：

```goose
// 1. 绝对定位
gui::label(g, gui::rect(24.0, 24.0, 200.0, 20.0), "你好");

// 2. 列游标：card_titled 返回标题下方的内容区，col_in 开一条竖列
let content = gui::card_titled(g, gui::rect(24.0, 60.0, 340.0, 300.0), "任务配置", "目标与协议", gui::CardTone.Default);
var c = gui::col_in(content, 10.0);
let r = gui::row(c, 34.0);          // 取一行 34 高，游标自动下移 +10
let _ = gui::field(g, r, app.target);
let r = gui::row(c, 32.0);
if gui::button(g, r, "开始", gui::ButtonKind.Primary) { /* ... */ }
```

- 几何工具：`gui::rect(x, y, w, h)`、`gui::inset(r, dx, dy)`、`gui::offset(r, dx, dy)`。
- `Col`：`gui::col(x, y, w, gap)`、`gui::col_in(rect, gap)`、`gui::row(c, h)`、
  `gui::skip_row(c, h)`、`gui::set_col(c, x, w)`（横排时换列）。
- 并排控件直接用矩形算：`let hw = (r.w - 8.0) / 2.0;`。
- 卡片内容区常量：`gui::CARD_PAD`（16）、`gui::CARD_GAP`（10）、`gui::CARD_RADIUS`（8）。

## 组件

完整签名、返回值和颜色规则见 [`docs/api.md`](docs/api.md)。速查：

### 文本与分隔

| 调用 | 说明 |
|---|---|
| `text(g, r, s, font, color, align)` | 单行文本，水平 `Left/Center/Right`，垂直居中，不换行 |
| `text_w(g, s, font)` | 文本宽度 |
| `label` / `label_color` / `label_muted` | 13 pt 正文 |
| `caption(g, r, s, color)` | 11.5 pt 小字 |
| `heading(g, r, s)` / `section_heading(g, r, s)` | 15 pt 标题 / 11.5 pt muted 分节标题 |
| `divider_h(g, x, y, w)` / `divider_v(g, x, y, h)` | 1 pt 分隔线 |
| `push_clip(g, r)` / `pop_clip(g)` | 裁剪区；`pop_clip` 恢复到整屏 |

字号：`g.fonts.small` 11.5、`g.fonts.body` 13、`g.fonts.title` 15、`g.fonts.large` 21。

### 卡片

| 调用 | 说明 |
|---|---|
| `card(g, r, tone)` | `CardTone.Default/Elevated/Outlined/Subtle`，圆角 8 |
| `card_titled(g, r, title, subtitle, tone) -> ui::Rect` | 画卡片 + 标题 + 副标题（`""` 省略），返回内容区矩形 |

### 按钮

| 调用 | 说明 |
|---|---|
| `button(g, r, label, kind) -> bool` | 32 pt 高，`ButtonKind.Primary/Secondary/Ghost/Danger` |
| `button_sized(g, r, label, kind, size) -> bool` | `ButtonSize.Sm(26) / Md(32) / Lg(40)` |
| `button_at(g, x, y, label, kind, size) -> ui::Rect` | 按文本宽度自动定宽并绘制，返回矩形（**不**返回点击） |
| `button_metrics(size)` | `ButtonMetrics { font_pt, pad_x, pad_y, h }` |

Primary 红底白字；Secondary surface 底 + 边框；Ghost 透明；Danger 淡红底红字红边。
悬停 7 %、按下 14 % 叠色。没有 disabled 状态和图标槽。

### 徽章、键帽与反馈

| 调用 | 说明 |
|---|---|
| `badge(g, x, y, label, tone) -> f32` | 返回宽度；`BadgeTone.Neutral/Accent/Ok/Warn/Danger/Link` |
| `badge_width(g, label)` | 徽章宽度 |
| `kbd(g, x, y, label) -> f32` / `kbd_width(g, label)` | 键帽，返回宽度 |
| `callout(g, r, tone, title, message)` | 左侧 3 pt 色条 + 符号（i / ✓ / ! / ×）+ 标题 + 说明；**不换行，矩形高度自定**（约 54） |
| `toast(g, r, tone, message)` | 单行提示条，32–36 高 |
| `empty_state(g, r, title, message)` | 居中占位 |

`tone` 是 `gui::Tone.Info/Ok/Warn/Danger`。

### 进度与选择

| 调用 | 说明 |
|---|---|
| `progress_bar(g, r, value)` | 胶囊进度条，`value` 0..1，6 pt 高为惯例 |
| `meter(g, r, value, warn_at, danger_at)` | 按阈值切 Ok/Warn/Danger 色 |
| `checkbox(g, r, label, checked) -> bool` | 16 pt 方框，整行可点；返回点击，自己翻转状态 |
| `radio(g, r, label, selected) -> bool` | 16 pt 圆环，同上 |
| `switch(g, r, label, on) -> bool` | 44×20（滑块 26），行高惯例 42 |
| `switch_sized(g, r, label, on, size) -> bool` | `SwitchSize.Regular / Compact(36×22)` |
| `tabs(g, r, labels, active, variant) -> i64` | 均分 `r` 宽；`TabVariant.Underline / Pill`；返回点击索引或 -1 |
| `segments(g, r, labels, choice) -> i64` | 分段控件，返回点击索引或 -1 |
| `slider(g, r, value, min_v, max_v, step) -> f32` | 拖动/点击轨道，`step > 0` 吸附，返回新值 |

字符串数组标签这样传：

```goose
let names: const u8[:][3] = ["TCP", "UDP", "TCP + UDP"];
let picked = gui::segments(g, gui::rect(24.0, 80.0, 300.0, 30.0), names[..], app.protocol);
if picked >= 0 { app.protocol = picked; }
```

### 文本输入框

```goose
var buf: u8[..64] = [];
let res = gui::field(g, gui::rect(24.0, 120.0, 240.0, 32.0), buf);
if res != 0 { /* 本帧有编辑/聚焦 */ }
if gui::field_entered(res) { /* 按了回车 */ }
```

- `field<T>(g, r, text: T&) -> i64`：`T` 为有容量上限的 `u8` 缓冲（`u8[..k]`，
  或 `u8[..]` 构造期定容量）；返回 `ui::EDIT_*` 位掩码，非 0 表示有变化。
- 辅助：`gui::field_active(res)`（编辑中）、`gui::field_entered(res)`（回车确认）。
- 外观由 `begin` 按主题同步：`bg` 底、1 pt `border` 边、radius 6、padding (10,6)。

## 主题

`Theme` 字段：`dark, bg, surface, border, text, muted, subtle, accent, on_accent,
accent_text, info, ok, warn, danger`。

| 字段 | Dark | Light | | 字段 | Dark | Light |
|---|---|---|---|---|---|---|
| bg | `#111113` | `#ffffff` | | accent | `#dc2626` | `#dc2626` |
| surface | `#18181b` | `#f4f4f5` | | on_accent | `#ffffff` | `#ffffff` |
| border | `#27272a` | `#e4e4e7` | | accent_text | `#f87171` | `#b91c1c` |
| text | `#f4f4f5` | `#18181b` | | info / ok / warn / danger | `#93baed` `#7ccd8e` `#e0ae57` `#fb9890` | `#215da5` `#206b38` `#7e4f04` `#8e3e3a` |
| muted / subtle | `#a1a1aa` / `#71717a` | `#52525b` / `#71717a` | | | | |

- 创建：`gui::create(w, h, scale, gui::theme_dark())` 或 `gui::create_dark(w, h, scale)`；
  启动助手用 `gui::theme_for(opt)`（`--light` 时浅色）。
- 运行期切换：`gui::set_theme(g, gui::theme_light())`，见 `examples/settings.goose`
  的主题单选、`examples/gallery.goose` 与 `examples/showcase_zh.goose` 顶部的「切换主题」按钮。
  切换后重新读 `g.theme`。
- 颜色工具：`hex(0xRRGGBB)`、`clear()`、`alpha(c, a)`、`over(base, top, t)`、
  `wash(theme, bg, amount)`。状态色：`tone_color(theme, Tone)`、`tone_symbol(Tone)`。

## 字体

- 默认字体文件：`/System/Library/Fonts/Supplemental/Arial Unicode.ttf`，回退
  `/Library/Fonts/Arial Unicode.ttf`、`/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf`。
- 只接受单个 `.ttf` / `.otf`；`.ttc` 集合（Hiragino Sans GB、STHeiti 等）在
  `ui::add_font_from_memory` 处加载失败，实测不能用。
- 默认字形集 `gui::CJK_RANGES`（`cjk.goose`，7532 个 `u32` = 3766 段）：ASCII、
  Latin-1、通用标点、CJK 标点与全角、GB2312 一级 3755 个汉字，以及
  `• … ← ↑ → ↓ ■ ▲ ▶ ▼ ◀ ● ✓ ✕`。二级字库及更生僻的字会显示为缺字，需要自定义字集。
- 4 个字号一起烘焙：scale 1 图集 1024×4096，scale 2 图集 1024×8192；scale 2 下构造
  约 0.1 秒（读一次 22 MB 字体 + 烘焙）。默认字集在 scale > 2 时可能超出纹理上限
  （`create*` 会 abort，`set_scale` 返回 `false` 并保持旧缩放），需要更大缩放就用
  `create_with_ranges` 配更小的字集。
- 换字体 / 换字集 / 换缩放：

```goose
gui::create_with_font(w, h, scale, theme, "/path/to/font.ttf")          // 换字体，沿用默认字集
gui::create_with_ranges(w, h, scale, theme, "/path/to/font.ttf", my_ranges[..])  // 自带 [first, last] 对
gui::set_scale(g, 1.5) -> bool                                          // 运行期重烘焙
```

## 自绘控件

需要包外没有的控件时，用这几个积木：

```goose
fn my_chip(g: gui::Gui&, r: ui::Rect, label: const u8[:], on: bool) -> bool {
    let hov, down, clicked = gui::interact(g, r);       // 分配逐帧 ID，返回 hovered/pressed/clicked
    var bg = gui::alpha(g.theme.accent, 0.14);
    if down { bg = gui::wash(g.theme, bg, 0.14); }
    else if hov { bg = gui::wash(g.theme, bg, 0.07); }
    ui::fill_rect(g.ctx, r, 999.0, bg);
    gui::text(g, r, label, g.fonts.small, g.theme.accent_text, gui::Align.Center);
    return clicked;
}
```

- `gui::hit(g, r)` 只做矩形命中（用于行悬停高亮）；`gui::interact(g, r)` 分配 ID 并
  处理按下/松开；`gui::interact_id(g, r, id)` 用固定 ID，适合跨帧拖拽。
- `gui::new_id(g)` 取一个新 ID；`g.active_id` 是当前按住的控件 ID。
- 规则：**一次按下到松开之间，可交互控件的顺序和数量保持稳定**（ID 每帧从 0 递增）。
  条件渲染整块控件没问题，不要在按住期间在同一批控件前面插入/删除控件。
- 需要更多底层能力时直接用 `g.ctx` 调 `ui::fill_rect` / `ui::stroke_rect` /
  `ui::stroke_line` / `ui::fill_circle` 等，坐标都是逻辑坐标。

## 无头测试

`tests/` 里的程序不开窗口：`gfx::open_headless(px_w, px_h)` 建离屏屏幕，
`gfx::inject_mouse` / `gfx::inject_text` 注入输入，再对控件导致的状态变化做断言。

```goose
guard gfx::open_headless((W * SCALE) as i64, (H * SCALE) as i64) else { return; }
defer gfx::close();
var g = gui::create_dark(W, H, SCALE);
defer gui::destroy(g);

var clicks = 0;
var frames = 0;
while frames < 6 {
    if frames == 1 { gfx::inject_mouse(80.0 * SCALE, 36.0 * SCALE, gfx::MOUSE_LEFT, true); }
    if frames == 2 { gfx::inject_mouse(80.0 * SCALE, 36.0 * SCALE, gfx::MOUSE_LEFT, false); }
    if !gui::begin(g) { break; }
    if gui::button(g, gui::rect(20.0, 20.0, 120.0, 32.0), "确定", gui::ButtonKind.Primary) { clicks += 1; }
    gui::end(g);
    frames += 1;
}
// clicks == 1
```

注意注入坐标是**像素**（逻辑坐标 × scale）；`begin` 内部会除以 `g.scale` 得到逻辑坐标。

## 右键、滚轮与键盘焦点

### 右键与上下文菜单

`begin` 抓取右键状态（`g.right_down/pressed/released`）。`interact_right` /
`interact_right_id` 与左键版同形但使用独立的 `active_right_id`，右键点击时同时把
坐标写入 `g.menu_x / g.menu_y`；`right_click(g, r)` 是直接可用的命中判定。

`context_menu(g, target, labels, open)` 一站式处理：在 `target` 内右键点击置
`open = true`，在菜单项上左键点击返回下标并关闭，`Escape` 或点击外部关闭。
菜单必须在帧末调用，才能画在其他控件之上。

```goose
var menu_open = false;
let items: const u8[:][3] = ["复制", "粘贴", "删除"];
let picked = gui::context_menu(g, target_rect, items[..], menu_open);
if picked >= 0 { /* items[picked] */ }
```

### 滚轮与滚动容器

`g.wheel` 是 `gfx::mouse_wheel()` 的滚轮行数（向上为正）。`scroll_begin` 在鼠标
位于视口内时按 `SCROLL_STEP`（24 pt / 行）调整 `offset`，裁剪内容；`scroll_col`
给出已偏移的列游标；`scroll_end` 绘制可拖动滑块并恢复上一层裁剪。

```goose
var off: f32 = 0.0;
let sc = gui::scroll_begin(g, view, content_h, off);
var c = gui::scroll_col(sc, 0.0);
// ... gui::row(c, h) 逐行绘制 ...
gui::scroll_end(g, sc, off);
```

`push_clip` / `pop_clip` 现在带 8 层裁剪栈，可嵌套使用。

### 键盘焦点遍历

所有可聚焦控件（按钮、复选框、单选、开关、标签页、分段、滑块、文本框）在每帧按
声明顺序登记。`Tab` / `Shift+Tab` 前后移动并首尾回绕；`Return` / `Space` 激活
当前焦点（与鼠标点击返回同样的结果）；`Escape` 清除焦点；聚焦滑块可用方向键按
`step` 调整；聚焦文本框直接键入，离开时自动解除 Nuklear 编辑焦点。焦点环由
`end()` 在所有控件之上统一绘制（`theme.accent` 2 pt 描边）。

也可在代码里调用 `gui::focus_next(g)` / `gui::focus_prev(g)` / `gui::focus_clear(g)`，
或读取 `g.has_focus` / `g.focus_rect` / `g.focus_order`。

## 限制

- **单画布、固定逻辑尺寸**：不做窗口 resize 自适应；需要适配时按 `gfx::screen_size()`
  自行换布局或重建 `Gui`。
- **滚动容器是纵向的**：`scroll_begin` / `scroll_col` / `scroll_end` 支持滚轮与拖拽滑块，
  不含横向滚动、惯性滚动与嵌套区域间的焦点自动滚动。
- **键盘焦点遍历按声明顺序**：Tab / Shift+Tab 在可聚焦控件间顺序移动（含首尾回绕），
  Return/Space 激活，Escape 清除焦点，方向键调整聚焦的滑块；没有按空间方位的最近邻导航，
  也没有全局快捷键封装。
- **右键支持菜单与命中**：`interact_right` / `right_click` / `context_menu`；
  中键与拖拽框选未封装。
- **无图标字体、无粗体/斜体字重**：需要图标就用字形集里已有的符号，或自绘矩形/圆。
- **没有动画/定时器**：进度动画用 `gfx::delta_time()` / `gfx::time()` 自己推进
  （见 `examples/netscan.goose` 与 `examples/settings.goose` 的 toast）。
- **没有 disabled 状态**：按钮、开关等不处理禁用外观，调用方自己跳过交互或用 muted 文字。
- **文本不换行、不省略**：`text` / `callout` / `toast` 都按单行绘制，超长内容需要自己
  切分或裁剪。
- 与 Blood `ui` / `ui.kit` 的逐项差异（缺哪些组件、哪些参数被简化）见
  [`docs/blood-mapping.md`](docs/blood-mapping.md)。

## 进一步阅读

- [`docs/api.md`](docs/api.md)：每个类型、函数、常量、参数与返回值。
- [`docs/blood-mapping.md`](docs/blood-mapping.md)：Blood `ui` / `ui.kit` → `gui`
  的组件映射、保留的视觉参数与缺口。
- `examples/`：七个可运行的示例，从最小计数到中英文全能力展示界面。
