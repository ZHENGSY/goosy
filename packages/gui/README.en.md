# gui (v1.1.0)

[简体中文](README.md) | English

`gui` is a desktop GUI component kit for Goose / Goosy, modeled on Blood's
`ui` + `ui.kit`: the same zinc neutral palette with `#dc2626` red accent, the
same radii, spacing, font sizes and status tints, drawn directly on top of
Goose's bundled `gfx` + `ui` (Nuklear).

The model is **immediate mode**: every frame you declare widgets with explicit
rects, and widgets report what happened through their return values. All state
lives in the caller's own structs — no retained tree, callbacks or hidden
globals.

![English full-capability showcase](showcase-en.png)

The Chinese version of the same showcase is at
[`examples/showcase_zh.goose`](examples/showcase_zh.goose):

![Chinese full-capability showcase](showcase-zh.png)

## Contents

```
goose-GUI/
  gui.goose                 package entry (namespace gui): theme, fonts, widgets, launch helpers
  cjk.goose                 default glyph range table (GB2312 level 1: 3755 hanzi + punctuation)
  gui.build                 build config: exclude = ["prototype", "examples", "tests"]
  examples/
    showcase_zh.goose       Chinese full-capability showcase (all widgets in one view)
    showcase_en.goose       English version of the same showcase
    counter.goose           minimal app: counter + two buttons
    checklist.goose         todo list: input, filter, check, delete, progress
    settings.goose          settings panel: form controls, validation, live summary, toast
    gallery.goose           component grid (dark / light)
    netscan.goose           two-column scan panel (modeled on Blood netScan)
  tests/
    test_gui.goose          headless interaction test: click, check, segment, input, slider
    test_widgets.goose      geometry & interaction test: tabs, radio, compact switch, snap, theme
    test_input.goose        context menu, wheel scroll, Tab/Shift+Tab focus and keyboard activation
  docs/
    api.md                  complete API reference
    blood-mapping.md        Blood ui / ui.kit -> gui mapping and gaps
  README.md                 README in Chinese
  prototype/                early research prototypes (not compiled)
  *.png                     screenshots (generated headless from the package root)
```

## A minimal application

A window with a counter and two buttons. State is a plain struct; `draw_app`
reads it and changes it when a widget reports a click. That is the entire model.

```goose
import std;
import gfx;
import ui;
import gui from "path/to/goose-GUI";   // or "../packages/gui"

struct App { count: i64 }

fn draw_app(app: App&, g: gui::Gui&) {
    let t = g.theme;
    gui::text(g, gui::rect(24.0, 28.0, 300.0, 32.0), str("Clicked ", app.count, " times"), g.fonts.large, t.text, gui::Align.Left);
    if gui::button(g, gui::rect(24.0, 88.0, 120.0, 32.0), "Add one", gui::ButtonKind.Primary) {
        app.count += 1;
    }
    if gui::button(g, gui::rect(152.0, 88.0, 120.0, 32.0), "Reset", gui::ButtonKind.Secondary) {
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

The full version (with `--headless` screenshot support) is
`examples/counter.goose`.

Key points:

- **Reference parameters are passed as plain variables**: `gui::begin(g)`,
  `gui::row(c, 32.0)`, `gui::field(g, r, buf)`. Goose passes `Gui&` / `Col&` /
  `T&` by reference automatically; do not add `&`.
- **`while gui::begin(g) { ... gui::end(g); }`**: `begin` advances one frame and
  gathers this frame's input, returning `false` when the window closes; `end`
  submits and presents. `begin` and `end` must be paired.
- **Scale**: the logical canvas is `width × height`; `scale` is usually
  `gfx::display_scale()` (2.0 on this machine's Retina display). All drawing
  uses logical coordinates; only `gfx` pixel APIs multiply by `scale`.

## Using the package in a project

Place the package where your program can import it, then
`import gui from "<path>";`. This repository has also been copied into the
Goosy workspace at `goosy/packages/gui/`:

```goose
import gui from "../packages/gui";   // e.g. from goosy/samples/
// import gui from "/Users/zhengsiyu/Documents/project/goose-GUI";  // or an absolute path
```

- Paths are relative to **the file containing the import**; `examples/` and
  `tests/` inside the package use `import gui from "..";`.
- Programs need `import gfx; import ui;` (`gui` imports them itself, but your
  code uses their types directly).
- Depends only on Goose's bundled `gfx`, `ui`, `std`, `os`; no third-party
  packages, no C sources.
- `gui.build` (`exclude = ["prototype", "examples", "tests"]`) only controls
  which files are walked when the package itself is built; `docs/` and PNGs are
  never compiled.

## Examples

Every example is both a real-window program and a screenshot-able headless
program. Command-line flags are shared through `gui::parse_options`
(`--headless`, `--frames N`, `--light`, `--shot NAME`).

| Example | What it demonstrates | Screenshot |
|---|---|---|
| `examples/showcase_zh.goose` | **Chinese full-capability showcase**: theme toggle, 4 card tones, 4x3 buttons, 6 badge tones, key caps, text field, segments, both tab variants, checkboxes, radio, both switch sizes, slider, progress bar, status meter, 4 callout tones, toast, empty state, typography, palette, clipping, custom drawing and live state | ![showcase-zh](showcase-zh.png) |
| `examples/showcase_en.goose` | The same showcase in English | ![showcase-en](showcase-en.png) |
| `examples/counter.goose` | Minimal state + two buttons | ![counter](counter.png) |
| `examples/checklist.goose` | Fixed-capacity task array, enter-to-add, filter tabs, check/delete, progress bar, empty state | ![checklist](checklist.png) |
| `examples/settings.goose` | Tabbed sections, form rows, validation feedback, live summary, palette swatches, save toast, runtime theme switch | ![settings](settings.png) |
| `examples/gallery.goose` | Every component in a grid, with `--light` variant | ![gallery](gallery.png) |
| `examples/netscan.goose` | Two-column scan panel: task form, protocol segments, progress card, report card | ![netscan](netscan.png) |

## Running examples and tests

```bash
GOOSY=/Users/zhengsiyu/Documents/project/goosy-lang/goosy/build/goosy
cd ~/Documents/project/goose-GUI

# real window
$GOOSY run examples/showcase_en.goose

# headless render: 3 frames on a 2x offscreen screen, then save a PNG
$GOOSY run examples/showcase_en.goose -- --headless
$GOOSY run examples/showcase_zh.goose -- --headless --light --shot showcase-zh-light.png
$GOOSY run examples/netscan.goose -- --headless --frames 5 --shot /tmp/netscan.png

# interaction tests (inject mouse/keyboard headless, assert state changes, save tests/*.png)
$GOOSY run tests/test_gui.goose
$GOOSY run tests/test_widgets.goose

# static check
for f in examples/*.goose tests/*.goose; do $GOOSY check "$f"; done
```

Expected test output:

```
PASS: clicks=1 checked=true seg=1 switch=true buf=[lan-scanX] slider=0.75 shot=true
PASS: tab=2 radio=1 clicks=1 compact=true slider=0.5 shot=true
PASS: a=1 b=1 buf=[Zabc] shift_tab=1 slider=0.5 scroll=24.0 menu=1 shot=true
```

`--frames N` also works in window mode (quit after N frames); without it the
program runs until the window is closed.

## Canvas, frames and input

- `gui::create(width, height, scale, theme)` is called after `gfx::open` /
  `gfx::open_headless`; `gui::destroy(g)` before `gfx::close()` (with `defer`,
  declare `defer gfx::close()` first, then `defer gui::destroy(g)`).
- `gui::begin` does: `gfx::frame()` -> sync theme to edit styles ->
  `ui::input_from_gfx` -> grab input (`g.mouse_x/y` in logical coordinates;
  `mouse_*` left button, `right_*` right button, `wheel` wheel lines;
  `tab_next/tab_prev/activate/escape/key_left/key_right/key_up/key_down` key
  edges) -> reset per-frame widget IDs and focus order -> open the full-screen
  ui root.
- `gui::end` draws the keyboard focus ring, closes the root, clears with
  `theme.bg` and calls `ui::render`.
- Automation: `gfx::inject_mouse(px, py, gfx::MOUSE_LEFT, down)` (pixel
  coordinates = logical × scale) and `gfx::inject_text("X")` drive input;
  `gfx::screenshot("out.png")` saves the current frame. See `tests/`.

## Layout

All widgets take `fn(&Gui, ui::Rect, ...)`; there is no automatic layout
engine. Two styles are used side by side:

```goose
// 1. absolute positioning
gui::label(g, gui::rect(24.0, 24.0, 200.0, 20.0), "Hello");

// 2. column cursor: card_titled returns the content rect below the header
let content = gui::card_titled(g, gui::rect(24.0, 60.0, 340.0, 300.0), "Target", "Hosts and protocol", gui::CardTone.Default);
var c = gui::col_in(content, 10.0);
let r = gui::row(c, 34.0);          // take a 34 pt row, advance cursor by +10
let _ = gui::field(g, r, app.target);
let r = gui::row(c, 32.0);
if gui::button(g, r, "Start", gui::ButtonKind.Primary) { /* ... */ }
```

- Geometry helpers: `gui::rect(x, y, w, h)`, `gui::inset(r, dx, dy)`,
  `gui::offset(r, dx, dy)`.
- `Col`: `gui::col(x, y, w, gap)`, `gui::col_in(rect, gap)`, `gui::row(c, h)`,
  `gui::skip_row(c, h)`, `gui::set_col(c, x, w)` (switch columns for rows).
- Side-by-side widgets: compute rects directly, e.g. `let hw = (r.w - 8.0) / 2.0;`.
- Card content constants: `gui::CARD_PAD` (16), `gui::CARD_GAP` (10),
  `gui::CARD_RADIUS` (8).

## Widgets

Full signatures, return values and colour rules are in
[`docs/api.md`](docs/api.md). Quick reference:

### Text and dividers

| Call | Description |
|---|---|
| `text(g, r, s, font, color, align)` | single line, horizontal `Left/Center/Right`, vertically centred, no wrapping |
| `text_w(g, s, font)` | text width |
| `label` / `label_color` / `label_muted` | 13 pt body |
| `caption(g, r, s, color)` | 11.5 pt small text |
| `heading(g, r, s)` / `section_heading(g, r, s)` | 15 pt title / 11.5 pt muted section label |
| `divider_h(g, x, y, w)` / `divider_v(g, x, y, h)` | 1 pt divider |
| `push_clip(g, r)` / `pop_clip(g)` | clip region; `pop_clip` restores full screen |

Fonts: `g.fonts.small` 11.5, `g.fonts.body` 13, `g.fonts.title` 15,
`g.fonts.large` 21.

### Cards

| Call | Description |
|---|---|
| `card(g, r, tone)` | `CardTone.Default/Elevated/Outlined/Subtle`, radius 8 |
| `card_titled(g, r, title, subtitle, tone) -> ui::Rect` | draws card + title + optional subtitle (`""` omits it), returns the content rect |

### Buttons

| Call | Description |
|---|---|
| `button(g, r, label, kind) -> bool` | 32 pt high, `ButtonKind.Primary/Secondary/Ghost/Danger` |
| `button_sized(g, r, label, kind, size) -> bool` | `ButtonSize.Sm(26) / Md(32) / Lg(40)` |
| `button_at(g, x, y, label, kind, size) -> ui::Rect` | auto-width from label, returns rect (**does not** report clicks) |
| `button_metrics(size)` | `ButtonMetrics { font_pt, pad_x, pad_y, h }` |

Primary: red fill, white text; Secondary: surface fill + border; Ghost:
transparent; Danger: tinted red fill, red text and border. Hover 7%, pressed
14% wash. No disabled state or icon slot.

### Badges, key caps and feedback

| Call | Description |
|---|---|
| `badge(g, x, y, label, tone) -> f32` | returns width; `BadgeTone.Neutral/Accent/Ok/Warn/Danger/Link` |
| `badge_width(g, label)` | badge width |
| `kbd(g, x, y, label) -> f32` / `kbd_width(g, label)` | key cap, returns width |
| `callout(g, r, tone, title, message)` | 3 pt left bar + symbol (i / check / ! / x) + title + message; **single line, choose the rect height** (~54) |
| `toast(g, r, tone, message)` | one-line toast, 32–36 pt high |
| `empty_state(g, r, title, message)` | centred placeholder |

`tone` is `gui::Tone.Info/Ok/Warn/Danger`.

### Progress and selectors

| Call | Description |
|---|---|
| `progress_bar(g, r, value)` | capsule progress bar, `value` 0..1, 6 pt high by convention |
| `meter(g, r, value, warn_at, danger_at)` | switches to Ok/Warn/Danger colour at thresholds |
| `checkbox(g, r, label, checked) -> bool` | 16 pt box, whole row clickable; returns clicked, flip your own bool |
| `radio(g, r, label, selected) -> bool` | 16 pt circle, same |
| `switch(g, r, label, on) -> bool` | 44×20 (thumb 26), row height 42 by convention |
| `switch_sized(g, r, label, on, size) -> bool` | `SwitchSize.Regular / Compact(36×22)` |
| `tabs(g, r, labels, active, variant) -> i64` | evenly divides `r`; `TabVariant.Underline / Pill`; returns clicked index or -1 |
| `segments(g, r, labels, choice) -> i64` | segmented control, returns clicked index or -1 |
| `slider(g, r, value, min_v, max_v, step) -> f32` | drag or click track, snaps when `step > 0`, returns new value |

String array labels are passed like this:

```goose
let names: const u8[:][3] = ["TCP", "UDP", "TCP + UDP"];
let picked = gui::segments(g, gui::rect(24.0, 80.0, 300.0, 30.0), names[..], app.protocol);
if picked >= 0 { app.protocol = picked; }
```

### Text fields

```goose
var buf: u8[..64] = [];
let res = gui::field(g, gui::rect(24.0, 120.0, 240.0, 32.0), buf);
if res != 0 { /* edited or focused this frame */ }
if gui::field_entered(res) { /* Enter pressed */ }
```

- `field<T>(g, r, text: T&) -> i64`: `T` is a limited-capacity `u8` buffer
  (`u8[..k]`, or `u8[..]` constructed with a capacity). Returns `ui::EDIT_*`
  bits; non-zero means activity.
- Helpers: `gui::field_active(res)` (being edited),
  `gui::field_entered(res)` (Enter confirmed).
- Appearance is synced to the theme by `begin`: `bg` fill, 1 pt `border`,
  radius 6, padding (10, 6).

## Themes

`Theme` fields: `dark, bg, surface, border, text, muted, subtle, accent,
on_accent, accent_text, info, ok, warn, danger`.

| Field | Dark | Light | | Field | Dark | Light |
|---|---|---|---|---|---|---|
| bg | `#111113` | `#ffffff` | | accent | `#dc2626` | `#dc2626` |
| surface | `#18181b` | `#f4f4f5` | | on_accent | `#ffffff` | `#ffffff` |
| border | `#27272a` | `#e4e4e7` | | accent_text | `#f87171` | `#b91c1c` |
| text | `#f4f4f5` | `#18181b` | | info / ok / warn / danger | `#93baed` `#7ccd8e` `#e0ae57` `#fb9890` | `#215da5` `#206b38` `#7e4f04` `#8e3e3a` |
| muted / subtle | `#a1a1aa` / `#71717a` | `#52525b` / `#71717a` | | | | |

- Create: `gui::create(w, h, scale, gui::theme_dark())` or
  `gui::create_dark(w, h, scale)`; examples use `gui::theme_for(opt)`
  (light when `--light` is passed).
- Switch at runtime: `gui::set_theme(g, gui::theme_light())` — see the theme
  radio in `examples/settings.goose` and the Toggle button in
  `examples/gallery.goose` and `examples/showcase_en.goose`. Re-read `g.theme`
  after switching.
- Colour helpers: `hex(0xRRGGBB)`, `clear()`, `alpha(c, a)`,
  `over(base, top, t)`, `wash(theme, bg, amount)`; status colours:
  `tone_color(theme, Tone)`, `tone_symbol(Tone)`.

## Fonts

- Default font file: `/System/Library/Fonts/Supplemental/Arial Unicode.ttf`,
  falling back to `/Library/Fonts/Arial Unicode.ttf` and
  `/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf`.
- Only a single `.ttf` / `.otf` is accepted; `.ttc` collections (Hiragino Sans
  GB, STHeiti, etc.) fail in `ui::add_font_from_memory` and cannot be used.
- Default glyph set `gui::CJK_RANGES` (`cjk.goose`, 7532 `u32` = 3766 pairs):
  ASCII, Latin-1, general punctuation, CJK symbols and full-width forms, the
  3755 hanzi of GB2312 level 1, plus `• … ← ↑ → ↓ ■ ▲ ▶ ▼ ◀ ● ✓ ✕`.
  Level-2 and rarer hanzi show as missing glyphs; supply your own ranges.
- Four font sizes are baked together: atlas 1024×4096 at scale 1, 1024×8192 at
  scale 2; construction takes about 0.1 s at scale 2 (one 22 MB font load +
  bake). At scale > 2 the default set may exceed the texture limit (`create*`
  aborts, `set_scale` returns `false` keeping the old scale); pass smaller
  ranges to `create_with_ranges` for larger scales.
- Custom font / ranges / scale:

```goose
gui::create_with_font(w, h, scale, theme, "/path/to/font.ttf")                  // custom font, default ranges
gui::create_with_ranges(w, h, scale, theme, "/path/to/font.ttf", my_ranges[..]) // custom [first, last] pairs
gui::set_scale(g, 1.5) -> bool                                                 // re-bake at runtime
```

## Custom widgets

When you need something outside the kit, use these building blocks:

```goose
fn my_chip(g: gui::Gui&, r: ui::Rect, label: const u8[:], on: bool) -> bool {
    let hov, down, clicked = gui::interact(g, r);       // allocate a per-frame ID, returns hovered/pressed/clicked
    var bg = gui::alpha(g.theme.accent, 0.14);
    if down { bg = gui::wash(g.theme, bg, 0.14); }
    else if hov { bg = gui::wash(g.theme, bg, 0.07); }
    ui::fill_rect(g.ctx, r, 999.0, bg);
    gui::text(g, r, label, g.fonts.small, g.theme.accent_text, gui::Align.Center);
    return clicked;
}
```

- `gui::hit(g, r)` is a plain rect hit test (for row hover);
  `gui::interact(g, r)` allocates an ID and handles press/release;
  `gui::interact_id(g, r, id)` uses a fixed ID for cross-frame drags.
- `gui::new_id(g)` allocates a fresh ID; `g.active_id` is the currently held
  widget ID.
- Rule: **keep the order and count of interactive widgets stable between a
  press and its release** (IDs increment from 0 each frame). Conditional
  sections are fine as long as no widgets are inserted/removed before them
  while a button is held.
- For more control, call `ui::fill_rect` / `ui::stroke_rect` /
  `ui::stroke_line` / `ui::fill_circle` directly through `g.ctx`; all
  coordinates are logical.

## Headless testing

The programs in `tests/` open no window: `gfx::open_headless(px_w, px_h)`
creates an offscreen screen, `gfx::inject_mouse` / `gfx::inject_text` drive
input, and the resulting state changes are asserted.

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
    if gui::button(g, gui::rect(20.0, 20.0, 120.0, 32.0), "OK", gui::ButtonKind.Primary) { clicks += 1; }
    gui::end(g);
    frames += 1;
}
// clicks == 1
```

Injected coordinates are **pixels** (logical × scale); `begin` divides by
`g.scale` to obtain logical coordinates.

## Right-click, wheel and keyboard focus

### Right-click and context menus

`begin` captures right-button state (`g.right_down/pressed/released`).
`interact_right` / `interact_right_id` mirror the left-button versions with a
separate `active_right_id`; a right-click also records the pointer in
`g.menu_x / g.menu_y`. `right_click(g, r)` is a ready-made hit test.

`context_menu(g, target, labels, open)` handles the whole flow: a right-click
inside `target` sets `open = true`, a left-click on an item returns its index
and closes the menu, and Escape or a click outside closes it. Call it last in
the frame so it draws above other widgets.

```goose
var menu_open = false;
let items: const u8[:][3] = ["Copy", "Paste", "Delete"];
let picked = gui::context_menu(g, target_rect, items[..], menu_open);
if picked >= 0 { /* items[picked] */ }
```

### Wheel and scrollable regions

`g.wheel` is `gfx::mouse_wheel()` in wheel lines (positive up). `scroll_begin`
adjusts `offset` by `SCROLL_STEP` (24 pt per line) while the pointer is over
the viewport and clips its contents; `scroll_col` returns a column cursor
already offset by `-offset`; `scroll_end` draws a draggable thumb and restores
the previous scissor.

```goose
var off: f32 = 0.0;
let sc = gui::scroll_begin(g, view, content_h, off);
var c = gui::scroll_col(sc, 0.0);
// ... rows from gui::row(c, h) ...
gui::scroll_end(g, sc, off);
```

`push_clip` / `pop_clip` now use an 8-level scissor stack and nest properly.

### Keyboard focus traversal

Every focusable widget (buttons, checkboxes, radios, switches, tabs, segments,
sliders and text fields) registers in declaration order each frame. Tab and
Shift+Tab move forward/backward with wrap-around; Return or Space activates
the focused widget (returning the same result as a mouse click); Escape clears
focus; arrow keys adjust a focused slider by its `step`; a focused text field
receives typing and releases Nuklear's edit focus when focus leaves. The
focus ring is drawn once by `end()` above all widgets (`theme.accent`, 2 pt).

You can also call `gui::focus_next(g)` / `gui::focus_prev(g)` /
`gui::focus_clear(g)`, or inspect `g.has_focus` / `g.focus_rect` /
`g.focus_order`.

## Limitations

- **Single canvas, fixed logical size**: no resize adaptation; query
  `gfx::screen_size()` and rebuild `Gui` or switch layout yourself.
- **Vertical scrolling only**: `scroll_begin` / `scroll_col` / `scroll_end`
  support the wheel and a draggable thumb, but no horizontal or inertial
  scrolling and no focus-driven auto-scroll across nested regions.
- **Keyboard focus follows declaration order**: Tab / Shift+Tab cycle through
  focusable widgets (wrapping at both ends), Return/Space activates, Escape
  clears focus, and arrow keys adjust a focused slider. There is no spatial
  (nearest-neighbour) navigation or global shortcut wrapper.
- **Right-click is supported** through `interact_right` / `right_click` /
  `context_menu`; the middle button and marquee selection are not wrapped.
- **No icon font, no bold/italic weights**: use symbols from the glyph set or
  draw rectangles/circles directly.
- **No animation/timer**: advance progress and toast lifetimes with
  `gfx::delta_time()` / `gfx::time()` (see `examples/netscan.goose` and
  `examples/settings.goose`).
- **No disabled state**: buttons and switches have no disabled look; skip
  interaction or use muted text yourself.
- **No wrapping or ellipsis**: `text` / `callout` / `toast` are single-line;
  split or clip long content yourself.
- For the item-by-item comparison with Blood `ui` / `ui.kit`, see
  [`docs/blood-mapping.md`](docs/blood-mapping.md).

## Further reading

- [`docs/api.md`](docs/api.md): every type, function, constant, parameter and
  return value.
- [`docs/blood-mapping.md`](docs/blood-mapping.md): Blood `ui` / `ui.kit` ->
  `gui` component mapping, preserved visual parameters and gaps.
- `examples/`: seven runnable examples, from a minimal counter to the Chinese
  and English full-capability showcases.
