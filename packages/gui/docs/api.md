# gui API reference

Everything below is in namespace `gui` (`gui.goose`, plus the glyph range table
in `cjk.goose`). Colours, rects and fonts come from Goose's bundled modules:
`ui::Color`, `ui::Rect`, `ui::Font`. All coordinates and sizes are **logical**
units; multiply by `scale` only when dealing with `gfx` pixel APIs.

Conventions used throughout:

- A reference parameter (`Gui&`, `Col&`, `T&`) is passed as a plain variable:
  `gui::begin(g)`, `gui::row(c, 32.0)`, `gui::field(g, r, buf)`.
- A widget's rect is the whole clickable area unless stated otherwise. The
  caller draws text where it belongs; the package never stores a retained tree.
- Any widget that returns `bool` reports **"clicked on this frame"**; it does
  not change the value you pass in. Flip your own state when it returns `true`.

## Contents

1. [Colour helpers](#1-colour-helpers)
2. [Theme](#2-theme)
3. [Fonts and the `Gui` value](#3-fonts-and-the-gui-value)
4. [Frame loop](#4-frame-loop)
5. [Geometry and cursor layout](#5-geometry-and-cursor-layout)
6. [Interaction](#6-interaction)
7. [Text, dividers and clipping](#7-text-dividers-and-clipping)
8. [Cards](#8-cards)
9. [Buttons](#9-buttons)
10. [Badges and key caps](#10-badges-and-key-caps)
11. [Progress bars and meters](#11-progress-bars-and-meters)
12. [Checkbox, radio, switch, tabs, segments](#12-checkbox-radio-switch-tabs-segments)
13. [Slider](#13-slider)
14. [Feedback: callout, toast, empty state](#14-feedback-callout-toast-empty-state)
15. [Text field](#15-text-field)
16. [Right-click, wheel and keyboard focus](#16-right-click-wheel-and-keyboard-focus)
17. [Example launcher helpers](#17-example-launcher-helpers)
18. [Constants](#18-constants)

---

## 1. Colour helpers

```goose
fn hex(v: u32) -> ui::Color           // 0xRRGGBB, opaque
fn clear() -> ui::Color               // fully transparent
fn alpha(c: ui::Color, a: f32) -> ui::Color   // same RGB, opacity a (0..1)
fn over(base: ui::Color, top: ui::Color, t: f32) -> ui::Color
fn wash(t: Theme, bg: ui::Color, amount: f32) -> ui::Color
```

- `hex(0xdc2626)` builds an opaque colour from a `0xRRGGBB` literal.
- `alpha(c, 0.14)` replaces the alpha channel; it does not multiply it.
- `over(base, top, t)` mixes the RGB channels (sRGB-encoded values, 0..255)
  toward `top` by `t` in `0..1` and keeps `base`'s alpha. Used for tinted
  surfaces such as `over(surface, danger, 0.14)`.
- `wash(t, bg, amount)` is the hover/pressed overlay: white on dark themes,
  black on light themes. Transparent fills become `alpha(text, amount)`.

## 2. Theme

```goose
struct Theme {
    dark: bool,
    bg, surface, border, text, muted, subtle, accent: ui::Color,
    on_accent: ui::Color,     // text on an accent fill
    accent_text: ui::Color,   // readable accent for small text on bg/surface
    info, ok, warn, danger: ui::Color,
}
```

| Theme | bg | surface | border | text | muted | subtle | accent | on_accent | accent_text | info | ok | warn | danger |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `theme_dark()` | `#111113` | `#18181b` | `#27272a` | `#f4f4f5` | `#a1a1aa` | `#71717a` | `#dc2626` | `#ffffff` | `#f87171` | `#93baed` | `#7ccd8e` | `#e0ae57` | `#fb9890` |
| `theme_light()` | `#ffffff` | `#f4f4f5` | `#e4e4e7` | `#18181b` | `#52525b` | `#71717a` | `#dc2626` | `#ffffff` | `#b91c1c` | `#215da5` | `#206b38` | `#7e4f04` | `#8e3e3a` |

```goose
fn theme_dark() -> Theme
fn theme_light() -> Theme

enum Tone { Info, Ok, Warn, Danger }
fn tone_color(t: Theme, tone: Tone) -> ui::Color
fn tone_symbol(tone: Tone) -> const u8[:]   // "i", "✓", "!", "×"
```

`Tone` is the feedback tone used by `callout` and `toast`; `tone_color` maps
it onto a theme field, `tone_symbol` returns the glyph drawn by the callout.

## 3. Fonts and the `Gui` value

```goose
struct Fonts {
    small: ui::Font,   // 11.5 pt
    body: ui::Font,    // 13 pt
    title: ui::Font,   // 15 pt
    large: ui::Font,   // 21 pt
}

let FONT_SMALL: f32 = 11.5;
let FONT_BODY: f32 = 13.0;
let FONT_TITLE: f32 = 15.0;
let FONT_LARGE: f32 = 21.0;
let CJK_RANGES: u32[7532];   // in cjk.goose, same namespace
```

`Gui` owns everything the package needs:

```goose
struct Gui {
    ctx: ui::Context,
    atlas: ui::FontAtlas,
    fonts: Fonts,
    theme: Theme,
    scale: f32,
    width, height: f32,
    // input snapshot for the current frame, logical units:
    mouse_x, mouse_y: f32,
    mouse_down, mouse_pressed, mouse_released: bool,
    right_down, right_pressed, right_released: bool,
    wheel: f32,                       // wheel lines, positive up
    tab_next, tab_prev: bool,         // Tab / Shift+Tab
    activate: bool,                   // Return or Space
    escape: bool,
    key_left, key_right, key_up, key_down: bool,
    // interaction bookkeeping:
    active_id: i64,       // left-button widget held down, 0 when none
    active_right_id: i64, // right-button widget held down
    next_id: i64,         // per-frame id counter, reset by begin
    focus_id: i64,        // focused widget id, 0 when none
    focus_order: i64,     // focused widget ordinal, -1 when none
    focus_rect: ui::Rect, // rect of the focused widget
    has_focus: bool,
    menu_x, menu_y: f32,  // pointer at the last right-click
    begun: bool,
    frame: i64,           // 1 on the first frame
}
```

### Construction

```goose
fn create(width: f32, height: f32, scale: f32, theme: Theme) -> Gui
fn create_dark(width: f32, height: f32, scale: f32) -> Gui
fn create_with_font(width: f32, height: f32, scale: f32, theme: Theme, font_path: const u8[:]) -> Gui
fn create_with_ranges(width: f32, height: f32, scale: f32, theme: Theme,
                      font_path: const u8[:], ranges: const u32[:]) -> Gui
fn destroy(g: Gui&)
```

- Call `create*` after `gfx::open` / `gfx::open_headless`.
- `create` and `create_dark` use `default_font_path()` and `CJK_RANGES`.
- `create_with_font` takes an explicit single `.ttf`/`.otf` file (an empty
  path falls back to `default_font_path()`).
- `create_with_ranges` also replaces the glyph set: `ranges` is a table of
  `[first, last]` codepoint pairs in the format `ui::add_font_from_memory`
  expects (see `ui::glyph_ranges` in the `ui` package).
- The constructor reads the font file once, bakes the four sizes into one
  atlas and **aborts** with a message if no font file can be read or the bake
  fails (e.g. scale too large for the atlas limit).
- `destroy` releases the ui context and the atlas. Call it **before**
  `gfx::close()`; with `defer`, declare `defer gfx::close()` first and
  `defer gui::destroy(g)` second (defers run last-in, first-out).

```goose
fn default_font_path() -> const u8[:]
```

Searches, in order:

1. `/System/Library/Fonts/Supplemental/Arial Unicode.ttf`
2. `/Library/Fonts/Arial Unicode.ttf`
3. `/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf`

Returns `""` when none exists. `.ttc` collections (Hiragino Sans GB, STHeiti)
do **not** load with the stb_truetype path used by `ui::add_font_from_memory`.

### Changing theme or scale

```goose
fn set_theme(g: Gui&, theme: Theme)   // updates g.theme and re-syncs the edit style
fn set_scale(g: Gui&, scale: f32) -> bool
```

- `set_theme` takes effect for widgets drawn after the call in the same frame.
  Re-read `g.theme` after calling it if you cached it in a local earlier.
- `set_scale` re-bakes the atlas at the new scale and updates the ui context.
  Returns `false` and keeps the old scale if the atlas would exceed the
  texture limit (with the default glyph set this is safe up to 2.0; 3.0 and
  above need a smaller `ranges`).
- Changing scale changes the pixel size the canvas draws at, so the screen
  size must match `width * scale`, `height * scale`.

## 4. Frame loop

```goose
fn begin(g: Gui&) -> bool
fn end(g: Gui&)
fn present_background(g: Gui&)
```

Typical loop:

```goose
while gui::begin(g) {
    draw_app(app, g);   // call widgets, read their return values
    gui::end(g);        // flush ui, clear to theme.bg, present
}
```

`begin` does, in order: `gfx::frame()` (returns `false` once the window is
closed → the `while` exits), re-applies the theme to the Nuklear edit style,
feeds gfx input into the ui context (`ui::input_from_gfx`), snapshots the
pointer in logical units (`gfx::mouse_pos() / g.scale`; down/pressed/released
for `gfx::MOUSE_LEFT`), resets `next_id` to 0 and increments `frame`, then
opens the full-canvas ui root.

`end` closes the root (if `begin` succeeded), clears the screen to
`theme.bg`, and calls `ui::render`.

`present_background` clears the screen to `theme.bg` without running the ui
root. It is only needed when you want a frame drawn after `begin` returned
`false` for a reason other than window closure; normal apps never call it.

## 5. Geometry and cursor layout

```goose
fn rect(x: f32, y: f32, w: f32, h: f32) -> ui::Rect
fn inset(r: ui::Rect, dx: f32, dy: f32) -> ui::Rect   // shrink by dx / dy per side
fn offset(r: ui::Rect, dx: f32, dy: f32) -> ui::Rect  // move, same size

struct Col { x, y, w, cur, gap: f32 }
fn col(x: f32, y: f32, w: f32, gap: f32) -> Col
fn col_in(r: ui::Rect, gap: f32) -> Col
fn row(c: Col&, h: f32) -> ui::Rect   // next row, advances cur by h + gap
fn skip_row(c: Col&, h: f32)          // advance cur by h
fn set_col(c: Col&, x: f32, w: f32)   // move/resize the cursor for side-by-side rows
```

`Col` is a vertical cursor for the common "stack of rows with a gap" layout.
`row` returns a rect `(c.x, c.cur, c.w, h)` and advances `c.cur`. Use
`col_in(card_content, 10.0)` after `card_titled` to lay rows out inside a card.
For side-by-side columns, either compute rects directly or use two `Col`s.

## 6. Interaction

```goose
fn hit(g: Gui&, r: ui::Rect) -> bool
fn new_id(g: Gui&) -> i64
fn interact(g: Gui&, r: ui::Rect) -> bool, bool, bool
fn interact_id(g: Gui&, r: ui::Rect, id: i64) -> bool, bool, bool
```

- `hit` tests whether the pointer is inside `r` this frame (no id, no side
  effects). Useful for hover highlight.
- `interact` allocates a fresh id with `new_id` and returns
  `hovered, pressed, clicked`:
  - on a press inside `r` (with no widget already held) the id becomes
    `g.active_id`;
  - `hovered` is true while the pointer is inside and either nothing is held
    or this widget is the held one;
  - `pressed` is true while held and the pointer is inside;
  - `clicked` is true on the release frame if the release happens inside;
  - any release clears `active_id`.
- `interact_id` is the same with a caller-chosen id — use it for drags or
  multi-frame state (sliders do this internally).
- **Keep the order and count of interactive widgets stable between a press
  and its release.** Ids are allocated sequentially from 0 each frame, so a
  widget inserted before a held one while the button is down changes which
  widget owns `active_id`. Conditional widgets are fine as long as they do
  not appear/disappear mid-press.
- `begin` also captures the right button (`right_down/pressed/released`), the
  wheel (`wheel`), and key edges for Tab, Shift+Tab, Return, Space, Escape and
  arrow keys. See section 16 for right-button interaction, scrolling and
  keyboard focus.

Building a custom widget:

```goose
fn custom_toggle(g: gui::Gui&, r: ui::Rect, on: bool) -> bool {
    let hov, down, clicked = gui::interact(g, r);
    var bg = g.theme.surface;
    if down { bg = gui::wash(g.theme, bg, 0.14); }
    else if hov { bg = gui::wash(g.theme, bg, 0.07); }
    ui::fill_rect(g.ctx, r, 6.0, bg);
    gui::text(g, r, if on { "开" } else { "关" }, g.fonts.body, g.theme.text, gui::Align.Center);
    return clicked;
}
```

## 7. Text, dividers and clipping

```goose
enum Align { Left, Center, Right }

fn text_w(g: Gui&, s: const u8[:], font: ui::Font) -> f32
fn text(g: Gui&, r: ui::Rect, s: const u8[:], font: ui::Font, color: ui::Color, align: Align)
fn label(g: Gui&, r: ui::Rect, s: const u8[:])               // 13 pt, theme.text
fn label_color(g: Gui&, r: ui::Rect, s: const u8[:], color: ui::Color)
fn label_muted(g: Gui&, r: ui::Rect, s: const u8[:])         // 13 pt, theme.muted
fn caption(g: Gui&, r: ui::Rect, s: const u8[:], color: ui::Color)       // 11.5 pt
fn heading(g: Gui&, r: ui::Rect, s: const u8[:])             // 15 pt, theme.text
fn section_heading(g: Gui&, r: ui::Rect, s: const u8[:])     // 11.5 pt, theme.muted

fn divider_h(g: Gui&, x: f32, y: f32, w: f32)   // 1 pt, subtle at 22 %
fn divider_v(g: Gui&, x: f32, y: f32, h: f32)

fn push_clip(g: Gui&, r: ui::Rect)
fn pop_clip(g: Gui&)
```

- `text` draws one line, horizontally aligned inside `r` (`Left`, `Center`,
  `Right`) and vertically centred on `r`. It does not wrap or ellipsize: keep
  `s` short enough for `r.w`, or clip with `push_clip`.
- `text_w(g, s, font)` measures a string in the same font, for manual layout.
- `push_clip` restricts drawing to `r`; nested pushes are allowed and
  `pop_clip` restores the full rect (`ui::get_null_rect()`), not a stack of
  previous rects. To nest clips, push the inner rect after the outer one and
  re-push the outer rect if you need it afterwards.
- Divider coordinates are absolute top-left of the 1 pt line.

## 8. Cards

```goose
enum CardTone { Default, Elevated, Outlined, Subtle }
let CARD_RADIUS: f32 = 8.0;
let CARD_PAD: f32 = 16.0;
let CARD_GAP: f32 = 10.0;

fn card_fill(t: Theme, tone: CardTone) -> ui::Color
fn card_border(t: Theme, tone: CardTone) -> ui::Color
fn card(g: Gui&, r: ui::Rect, tone: CardTone)
fn card_titled(g: Gui&, r: ui::Rect, title: const u8[:], subtitle: const u8[:], tone: CardTone) -> ui::Rect
```

| Tone | Fill | Border |
|---|---|---|
| `Default` | `surface` | `subtle` at 22 % |
| `Elevated` | `surface` over `text` at 4 % | `subtle` at 30 % |
| `Outlined` | transparent | `subtle` at 30 % |
| `Subtle` | `border` at 35 % | none |

`card` draws a rounded panel (radius 8). `card_titled` draws the card plus a
15 pt title and an optional 11.5 pt muted subtitle (pass `""` for none), and
returns the content rect below the header: `x = r.x + 16`, `w = r.w - 32`,
bottom inset 16. If the frame is too short for the header the returned rect
has height 0.

```goose
let content = gui::card_titled(g, gui::rect(24.0, 24.0, 320.0, 240.0), "扫描进度", "6 个任务", gui::CardTone.Default);
var c = gui::col_in(content, 10.0);
let r = gui::row(c, 32.0);
```

## 9. Buttons

```goose
enum ButtonKind { Primary, Secondary, Ghost, Danger }
enum ButtonSize { Sm, Md, Lg }

struct ButtonMetrics { font_pt: f32, pad_x: f32, pad_y: f32, h: f32 }
fn button_metrics(size: ButtonSize) -> ButtonMetrics
fn button_font(g: Gui&, size: ButtonSize) -> ui::Font

fn button(g: Gui&, r: ui::Rect, label: const u8[:], kind: ButtonKind) -> bool
fn button_sized(g: Gui&, r: ui::Rect, label: const u8[:], kind: ButtonKind, size: ButtonSize) -> bool
fn button_at(g: Gui&, x: f32, y: f32, label: const u8[:], kind: ButtonKind, size: ButtonSize) -> ui::Rect
```

| Size | `font_pt` | `pad_x` | `pad_y` | `h` | Face actually drawn |
|---|---|---|---|---|---|
| `Sm` | 11.5 | 8 | 4 | 26 | `fonts.small` |
| `Md` | 13 | 12 | 6 | 32 | `fonts.body` |
| `Lg` | 14 | 16 | 9 | 40 | `fonts.title` (15 pt) |

| Kind | Fill | Text | Border |
|---|---|---|---|
| `Primary` | `accent` | `on_accent` | none |
| `Secondary` | `surface` | `text` | `subtle` at 25 % |
| `Ghost` | transparent | `text` | none |
| `Danger` | `surface` over `danger` at 14 % | `danger` | `danger` at 35 % |

Radius 6 on every kind. Hover overlays 7 % `wash`, pressed 14 %. `button`
always reports the click; `button_at` sizes the rect from the label
(`text_w + 2 * pad_x`, height `metrics.h`), draws it at `(x, y)` and returns
the rect — **it does not report the click**, use it when chaining a row and
use `button` / `button_sized` when you need the result.

```goose
let r = gui::button_at(g, 24.0, 24.0, "打开报告", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);
let x2 = r.x + r.w + 8.0;
```

There is no disabled state and no icon slot.

## 10. Badges and key caps

```goose
enum BadgeTone { Neutral, Accent, Ok, Warn, Danger, Link }

fn badge_width(g: Gui&, label: const u8[:]) -> f32   // text_w(small) + 12
fn badge(g: Gui&, x: f32, y: f32, label: const u8[:], tone: BadgeTone) -> f32   // returns width
fn kbd_width(g: Gui&, label: const u8[:]) -> f32     // text_w(small) + 10
fn kbd(g: Gui&, x: f32, y: f32, label: const u8[:]) -> f32                       // returns width
```

`badge` and `kbd` place their top-left corner at `(x, y)` and return their
width; height is `ui::info(g.fonts.small).height + 4`. Radius 4.

| Tone | Fill | Text |
|---|---|---|
| `Neutral` | `border` | `muted` |
| `Accent` | `accent` at 14 % | `accent_text` |
| `Ok` | `ok` at 14 % | `ok` |
| `Warn` | `warn` at 14 % | `warn` |
| `Danger` | `danger` at 14 % | `danger` |
| `Link` | `info` at 14 % | `info` |

`kbd` uses the `bg` fill, a `subtle` at 30 % border and `muted` text.

```goose
let w = gui::badge(g, x, y, "开放", gui::BadgeTone.Ok);
x += w + 6.0;
let _ = gui::kbd(g, x, y, "Esc");
```

## 11. Progress bars and meters

```goose
fn progress_bar(g: Gui&, r: ui::Rect, value: f32)
fn meter(g: Gui&, r: ui::Rect, value: f32, warn_at: f32, danger_at: f32)
```

Both clamp `value` to 0..1, fill the track with `subtle` at 30 %, and use a
capsule radius `r.h * 0.5`. Give `r` the desired height (the kit convention
is 6 pt). A non-zero value draws at least a pill of width `r.h`.

`progress_bar` fills with `accent`. `meter` picks the fill by threshold:
`value >= danger_at` → `danger`; else `value >= warn_at` → `warn`; else `ok`
(thresholds themselves are 0..1 values, e.g. `0.6, 0.85`).

## 12. Checkbox, radio, switch, tabs, segments

```goose
fn checkbox(g: Gui&, r: ui::Rect, label: const u8[:], checked: bool) -> bool
fn radio(g: Gui&, r: ui::Rect, label: const u8[:], selected: bool) -> bool
```

Both draw a 16 pt control at `r.x`, vertically centred in `r`, with the label
13 pt to its right (gap 8). Radius 4 for the box, circle for the radio. Row
convention: 28 pt tall. Unselected edge is `subtle` at 80 % (100 % on hover);
selected is `accent` with a white tick / white 8 pt dot. Both return `true`
on a click anywhere in `r`; they do not change the value themselves.

```goose
enum SwitchSize { Regular, Compact }
struct SwitchMetrics { w: f32, h: f32, thumb_w: f32 }
fn switch_metrics(size: SwitchSize) -> SwitchMetrics
fn switch_sized(g: Gui&, r: ui::Rect, label: const u8[:], on: bool, size: SwitchSize) -> bool
fn switch(g: Gui&, r: ui::Rect, label: const u8[:], on: bool) -> bool
```

| Size | `w` | `h` | `thumb_w` |
|---|---|---|---|
| `Regular` | 44 | 20 | 26 |
| `Compact` | 36 | 22 | 18 |

The track is `subtle` at 40 % when off and `accent` when on; the thumb is
`text` on dark themes and `bg` on light themes. The optional label sits 10 pt
to the right of the track. Row convention: 42 pt. Returns `true` on click.

```goose
enum TabVariant { Underline, Pill }
fn tabs(g: Gui&, r: ui::Rect, labels: const u8[:][:], active: i64, variant: TabVariant) -> i64
fn segments(g: Gui&, r: ui::Rect, labels: const u8[:][:], choice: i64) -> i64
```

Both return the clicked index, or `-1` when nothing was clicked.

- `tabs` divides `r` into equal-width tabs (it ignores label widths). Active
  text is `text`, idle is `muted`, 13 pt. `Underline`: 2 pt `accent` indicator
  near the bottom over a 1 pt `subtle` at 25 % baseline. `Pill`: an
  `accent` at 14 % fill, radius 6, inset 2 pt horizontally and 3 pt
  vertically.
- `segments` is a control track: fill `bg`, border `subtle` at 18 %, radius
  9. Each item is inset 2 pt, radius 7; the chosen item is lifted with a
  `border` fill. Labels are 11.5 pt, centred.

`labels` is a slice of string slices. Fixed-size literal arrays are passed
with `[..]`:

```goose
let names: const u8[:][3] = ["TCP", "UDP", "TCP + UDP"];
let picked = gui::segments(g, gui::rect(24.0, 80.0, 300.0, 30.0), names[..], app.protocol);
```

## 13. Slider

```goose
fn slider(g: Gui&, r: ui::Rect, value: f32, min_v: f32, max_v: f32, step: f32) -> f32
```

A 24 pt row: track inset 8 pt left/right, 4 pt tall, `subtle` at 30 % with an
`accent` filled part; thumb is a 16 pt circle in `text`. Press or drag inside
`r` sets the value from the pointer x; `step > 0` snaps to multiples of
`step` from `min_v`. It keeps its own active id across frames, so dragging
outside `r` still works until release. Returns the new value (identical to
`value` when idle); write it back to your state. No keyboard control.

## 14. Feedback: callout, toast, empty state

```goose
fn callout(g: Gui&, r: ui::Rect, tone: Tone, title: const u8[:], message: const u8[:])
fn toast(g: Gui&, r: ui::Rect, tone: Tone, message: const u8[:])
fn empty_state(g: Gui&, r: ui::Rect, title: const u8[:], message: const u8[:])
```

- `callout`: rounded box (radius 6) filled `over(surface, tone_color, 0.14)`,
  border `tone` at 45 %, a 3 pt tone-coloured bar on the left, the tone
  symbol at `x + 14`, then the title (13 pt, tone colour) and message
  (11.5 pt, `muted`) at `x + 36`, laid out from `y + 10`. **Caller sizes the
  rect**; text does not wrap, so give it about 54 pt of height for one title
  plus one message line and keep the message short enough for `r.w`.
- `toast`: a one-line strip (radius 6) with the tone fill/border, symbol at
  `x + 12` and message at `x + 32`. 32–36 pt tall.
- `empty_state`: centres a 15 pt `muted` title and an optional 11.5 pt
  `subtle` message in `r`. An empty message shows only the title.

## 15. Text field

```goose
fn field<T>(g: Gui&, r: ui::Rect, text: T&) -> i64
fn field_active(res: i64) -> bool    // (res & ui::EDIT_ACTIVE) != 0
fn field_entered(res: i64) -> bool   // (res & ui::EDIT_COMMITTED) != 0
```

`field` is a single-line Nuklear edit box over a limited `u8` buffer with a
known capacity: `u8[..k]` (capacity `k` inline) or `u8[..]` (capacity chosen
at construction, e.g. `var buf: u8[..] = [..64];`). Keep more capacity than
the longest text you expect. It returns the `ui::EDIT_*` result bits:
non-zero when the field changed or was activated this frame, so
`if res != 0 { ... }` detects any activity.

- The field's look comes from the theme applied by `begin`: fill `bg`, border
  `border` (1 pt), radius 6, padding (10, 6), 13 pt text, selection tinted
  with `accent` at 45 %.
- Clicking focuses it; typing inserts at the caret; Enter sets the committed
  bit checked by `field_entered`. `EDIT_SIG_ENTER` is always enabled.
- The buffer is mutated in place and may grow up to its capacity; text longer
  than the capacity is truncated.
- The caret/selection clipboard shortcuts are whatever Nuklear's edit box
  does; this package does not add shortcuts of its own.

```goose
var buf: u8[..64] = [];
buf.append("127.0.0.1");
let res = gui::field(g, gui::rect(24.0, 80.0, 240.0, 32.0), buf);
if gui::field_entered(res) {
    // buf[..] holds the confirmed text
}
```

## 16. Right-click, wheel and keyboard focus

### Right-button interaction

```goose
fn interact_right(g: Gui&, r: ui::Rect) -> bool, bool, bool
fn interact_right_id(g: Gui&, r: ui::Rect, id: i64) -> bool, bool, bool
fn right_click(g: Gui&, r: ui::Rect) -> bool
fn context_menu(g: Gui&, target: ui::Rect, labels: const u8[:][:], open: bool&) -> i64
```

`interact_right` mirrors `interact` with a separate `active_right_id`, so left
and right drags do not interfere. Right-clicking always updates `g.menu_x` /
`g.menu_y`; `right_click` returns only the clicked flag.

`context_menu` opens at `g.menu_x/y` on a right-click inside `target`, returns
the clicked item index (or -1), and sets `open = false` on selection, Escape or
a click outside the menu. Menu items are 28 pt tall inside an elevated card
with radius 8, clamped to the canvas. Draw it last in the frame.

### Scrolling

```goose
let SCROLL_STEP: f32 = 24.0;

struct Scroll {
    view: ui::Rect,
    content_h: f32,
    offset: f32,
    y0: f32,          // view.y - offset; start rows here
    max_offset: f32,
    track: ui::Rect,
    bar_w: f32,       // 8
}

fn scroll_begin(g: Gui&, view: ui::Rect, content_h: f32, offset: f32&) -> Scroll
fn scroll_col(sc: Scroll, gap: f32) -> Col
fn scroll_end(g: Gui&, sc: Scroll, offset: f32&)
```

`scroll_begin` clamps `offset` to `0..content_h-view.h`, moves it by
`-g.wheel * SCROLL_STEP` when the pointer is inside `view`, and calls
`push_clip(g, view)`. `scroll_col` returns a `Col` starting at `sc.y0` with
width `view.w - bar_w - 8`. `scroll_end` draws the 8 pt scrollbar track and a
draggable thumb (minimum 24 pt), then calls `pop_clip`. `push_clip` / `pop_clip`
keep an 8-level scissor stack and nest correctly.

### Focus traversal

```goose
fn focus_seek(g: Gui&, dir: i64)
fn focus_next(g: Gui&)
fn focus_prev(g: Gui&)
fn focus_clear(g: Gui&)
fn focus_register(g: Gui&, r: ui::Rect, id: i64) -> bool, i64
fn focus_after(g: Gui&, r: ui::Rect, id: i64, clicked: bool, key_activates: bool) -> bool
fn focus_widget(g: Gui&, r: ui::Rect, key_activates: bool) -> bool
```

`begin` starts a traversal when `Tab` is pressed (`Shift+Tab` moves backward).
Each focusable widget calls `focus_register` with its per-frame id and rect;
ordinals are assigned in declaration order and therefore stable as long as the
widget list is unchanged. `focus_after` moves focus on a mouse click and
returns `true` on `Return`/`Space` when `key_activates` is set.

- Buttons, checkboxes, radios, switches, tabs, segments: click or Return/Space.
- Slider: click/drag focuses it; Left/Right/Up/Down change the value by `step`.
- `field<T>`: focusing calls `ui::edit_focus`; leaving calls `ui::edit_unfocus`.
- `end()` clears focus on `Escape`, wraps a traversal that ran off either end,
  and draws a 2 pt `accent` focus ring around `g.focus_rect` above all widgets.

Custom widgets should call `focus_widget(g, r, true)` (or `focus_after` after
`interact_id`) so they join the Tab order and keyboard activation.

## 17. Example launcher helpers

The seven files in `examples/` share a tiny CLI so they run both as windows and
as headless screenshot generators. Use the same helpers in your own demos.

```goose
struct AppOptions {
    headless: bool,
    dark: bool,
    frames: i64,      // -1 = run until the user closes the window
    shot: u8[..64],   // PNG file name for --headless
}

fn parse_options(default_shot: const u8[:]) -> AppOptions
fn theme_for(opt: AppOptions) -> Theme
fn open_screen(title: const u8[:], w: f32, h: f32, opt: AppOptions) -> bool, f32
fn finish(opt: AppOptions, drawn: i64)
```

| Flag | Effect |
|---|---|
| `--headless` | open an offscreen screen at 2x (`gfx::open_headless`); default frames becomes 3 |
| `--frames N` | stop after N frames |
| `--light` | use `theme_light()` instead of dark |
| `--shot NAME` | PNG name for `finish` (default: the name passed to `parse_options`) |

`open_screen` returns `ok, scale` (2.0 headless, `gfx::display_scale()` in a
window). `finish` saves the screenshot and prints `NAME: N frames, saved=B`
when `opt.headless`; otherwise it does nothing.

```goose
fn main() {
    let opt = gui::parse_options("demo.png");
    let ok, scale = gui::open_screen("demo", 900.0, 560.0, opt);
    guard ok else { return; }
    defer gfx::close();
    var g = gui::create(900.0, 560.0, scale, gui::theme_for(opt));
    defer gui::destroy(g);
    var drawn: i64 = 0;
    while gui::begin(g) {
        // draw ...
        gui::end(g);
        drawn += 1;
        if opt.frames > 0 && drawn >= opt.frames { break; }
    }
    gui::finish(opt, drawn);
}
```

## 18. Constants

| Name | Value | Meaning |
|---|---|---|
| `FONT_SMALL` / `FONT_BODY` / `FONT_TITLE` / `FONT_LARGE` | 11.5 / 13 / 15 / 21 | font sizes baked into `Fonts` |
| `CARD_RADIUS` / `CARD_PAD` / `CARD_GAP` | 8 / 16 / 10 | card corner radius, inner padding, header–content gap |
| `SCROLL_STEP` | 24.0 | logical units scrolled per mouse-wheel line |
| `CJK_RANGES` | `u32[7532]` | default glyph range table (3766 `[first, last]` pairs) |

Glyph coverage of `CJK_RANGES`: ASCII, Latin-1, general punctuation, CJK
symbols and punctuation, full-width forms, the 3755 hanzi of GB2312 level 1,
and a handful of UI marks (`• … ← ↑ → ↓ ■ ▲ ▶ ▼ ◀ ● ✓ ✕`). Text outside this
set (rare hanzi from GB2312 level 2 and beyond) renders as a missing glyph
until you pass a larger range table to `create_with_ranges`.
