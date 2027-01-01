// gui — a small skinnable GUI kit for Goose, in the spirit of Blood's
// `ui` + `ui.kit`: a dark/light theme, a handful of ready components
// (buttons, cards, badges, progress bars, tabs, switches, sliders, text
// fields, callouts...) drawn through the blessed `gfx` and `ui` packages.
//
// Everything is immediate mode: each frame the program declares its
// widgets with explicit rectangles and reads their results from the call
// itself. No retained widget tree, no callbacks, no hidden globals — all
// state lives in one `Gui` value the program owns.
//
//   import gui from "path/to/goose-GUI";
//
//   guard gfx::open("demo", 900, 560) else { return; }
//   defer gfx::close();
//   var g = gui::create(900.0, 560.0, gfx::display_scale(), gui::theme_dark());
//   defer gui::destroy(g);
//   while gui::begin(g) {
//       if gui::button(g, gui::rect(24.0, 24.0, 120.0, 32.0), "开始", gui::ButtonKind.Primary) {
//           // clicked
//       }
//       gui::end(g);
//   }
//
// A parameter of reference type (Gui&, ui::Rect&) is passed without `&`:
// Goose passes lvalues by reference on its own.
//
// The look follows the Blood reference kit's metrics: radii 6/8/9,
// hover/pressed overlays of 7% and 14%, 1pt subtle borders, 11.5/13/15/21
// point type, and a red accent (#dc2626) on zinc neutrals.
namespace gui;

import std;
import os;
import gfx;
import ui;
import cjk;

// ---------------------------------------------------------------------------
// Colour helpers
// ---------------------------------------------------------------------------

// Opaque colour from 0xRRGGBB.
fn hex(v: u32) -> ui::Color {
    return ui::rgb((v >> 16) & 255, (v >> 8) & 255, v & 255);
}

fn clear() -> ui::Color {
    return ui::rgba(0, 0, 0, 0);
}

// Same colour with opacity a in 0..1.
fn alpha(c: ui::Color, a: f32) -> ui::Color {
    return ui::Color { r: c.r, g: c.g, b: c.b, a: (clamp(a, 0.0, 1.0) * 255.0 + 0.5) as! u8 };
}

// base with top mixed in at fraction t (0..1); the result keeps base's alpha.
fn over(base: ui::Color, top: ui::Color, t: f32) -> ui::Color {
    let k = clamp(t, 0.0, 1.0);
    let r = base.r * (1.0 - k) + top.r * k;
    let g = base.g * (1.0 - k) + top.g * k;
    let b = base.b * (1.0 - k) + top.b * k;
    return ui::Color { r: (r + 0.5) as! u8, g: (g + 0.5) as! u8, b: (b + 0.5) as! u8, a: base.a };
}

// The hover/pressed wash for a fill: white on dark themes, black on light.
fn wash(t: Theme, bg: ui::Color, amount: f32) -> ui::Color {
    if bg.a == 0 {
        return alpha(t.text, amount);
    }
    if t.dark {
        return over(bg, ui::rgb(255, 255, 255), amount);
    }
    return over(bg, ui::rgb(0, 0, 0), amount);
}

// ---------------------------------------------------------------------------
// Theme
// ---------------------------------------------------------------------------

struct Theme {
    dark: bool,
    bg: ui::Color,
    surface: ui::Color,
    border: ui::Color,
    text: ui::Color,
    muted: ui::Color,
    subtle: ui::Color,
    accent: ui::Color,
    // Text drawn on top of an accent fill.
    on_accent: ui::Color,
    // Readable accent for small text on bg/surface (badges, links).
    accent_text: ui::Color,
    // Feedback colours.
    info: ui::Color,
    ok: ui::Color,
    warn: ui::Color,
    danger: ui::Color,
}

fn theme_dark() -> Theme {
    return Theme {
        dark: true,
        bg: hex(0x111113),
        surface: hex(0x18181b),
        border: hex(0x27272a),
        text: hex(0xf4f4f5),
        muted: hex(0xa1a1aa),
        subtle: hex(0x71717a),
        accent: hex(0xdc2626),
        on_accent: hex(0xffffff),
        accent_text: hex(0xf87171),
        info: hex(0x93baed),
        ok: hex(0x7ccd8e),
        warn: hex(0xe0ae57),
        danger: hex(0xfb9890),
    };
}

fn theme_light() -> Theme {
    return Theme {
        dark: false,
        bg: hex(0xffffff),
        surface: hex(0xf4f4f5),
        border: hex(0xe4e4e7),
        text: hex(0x18181b),
        muted: hex(0x52525b),
        subtle: hex(0x71717a),
        accent: hex(0xdc2626),
        on_accent: hex(0xffffff),
        accent_text: hex(0xb91c1c),
        info: hex(0x215da5),
        ok: hex(0x206b38),
        warn: hex(0x7e4f04),
        danger: hex(0x8e3e3a),
    };
}

enum Tone { Info, Ok, Warn, Danger }

fn tone_color(t: Theme, tone: Tone) -> ui::Color {
    return match tone {
        Info => t.info,
        Ok => t.ok,
        Warn => t.warn,
        Danger => t.danger,
    };
}

fn tone_symbol(tone: Tone) -> const u8[:] {
    return match tone {
        Info => "i",
        Ok => "✓",
        Warn => "!",
        Danger => "×",
    };
}

// ---------------------------------------------------------------------------
// Fonts and the Gui context
// ---------------------------------------------------------------------------

struct Fonts {
    small: ui::Font,   // 11.5 pt
    body: ui::Font,    // 13 pt
    title: ui::Font,   // 15 pt
    large: ui::Font,   // 21 pt (display numbers)
}

let FONT_SMALL: f32 = 11.5;
let FONT_BODY: f32 = 13.0;
let FONT_TITLE: f32 = 15.0;
let FONT_LARGE: f32 = 21.0;

// One Gui holds the ui context, the baked font atlas, the theme, the input
// snapshot of the current frame and the interaction bookkeeping.
struct Gui {
    ctx: ui::Context,
    atlas: ui::FontAtlas,
    fonts: Fonts,
    theme: Theme,
    scale: f32,
    width: f32,
    height: f32,
    // Input for this frame, in logical units.
    mouse_x: f32,
    mouse_y: f32,
    mouse_down: bool,
    mouse_pressed: bool,
    mouse_released: bool,
    right_down: bool,
    right_pressed: bool,
    right_released: bool,
    wheel: f32,
    tab_next: bool,
    tab_prev: bool,
    activate: bool,
    escape: bool,
    key_left: bool,
    key_right: bool,
    key_up: bool,
    key_down: bool,
    // The widgets currently held down, by per-frame id.
    active_id: i64,
    active_right_id: i64,
    next_id: i64,
    // Keyboard focus traversal (per-frame widget ordinals).
    focus_id: i64,
    focus_order: i64,
    focus_seek: i64,
    focus_want: i64,
    focus_registered: i64,
    first_focus_id: i64,
    first_focus_rect: ui::Rect,
    last_focus_id: i64,
    last_focus_rect: ui::Rect,
    focus_rect: ui::Rect,
    has_focus: bool,
    edit_focus_id: i64,
    // Anchor for a context menu, updated on right-click.
    menu_x: f32,
    menu_y: f32,
    // Scissor stack so push_clip/pop_clip nest properly.
    clip_stack: ui::Rect[8],
    clip_count: i64,
    begun: bool,
    frame: i64,
}

// Where to look for the default font. A single .ttf/.otf file is required:
// .ttc collections do not load.
fn default_font_path() -> const u8[:] {
    if file_exists("/System/Library/Fonts/Supplemental/Arial Unicode.ttf") {
        return "/System/Library/Fonts/Supplemental/Arial Unicode.ttf";
    }
    if file_exists("/Library/Fonts/Arial Unicode.ttf") {
        return "/Library/Fonts/Arial Unicode.ttf";
    }
    if file_exists("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf") {
        return "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf";
    }
    return "";
}

fn apply_style(g: Gui&) {
    var st = ui::style(g.ctx);
    let t = g.theme;
    st.window.fixed_background = ui::style_item_color(t.bg);
    st.window.background = t.bg;
    st.window.border = 0.0;
    st.window.rounding = 0.0;
    st.window.padding = float2 { 0.0, 0.0 };
    st.window.group_padding = float2 { 0.0, 0.0 };
    st.window.spacing = float2 { 0.0, 0.0 };
    st.window.scrollbar_size = float2 { 0.0, 0.0 };
    st.text.color = t.text;
    st.edit.normal = ui::style_item_color(t.bg);
    st.edit.hover = ui::style_item_color(t.bg);
    st.edit.active = ui::style_item_color(t.bg);
    st.edit.border_color = t.border;
    st.edit.border = 1.0;
    st.edit.rounding = 6.0;
    st.edit.padding = float2 { 10.0, 6.0 };
    st.edit.cursor_normal = t.text;
    st.edit.cursor_hover = t.text;
    st.edit.text_normal = t.text;
    st.edit.text_hover = t.text;
    st.edit.text_active = t.text;
    st.edit.selected_normal = over(t.bg, t.accent, 0.45);
    st.edit.selected_hover = over(t.bg, t.accent, 0.45);
    st.edit.selected_text_normal = t.text;
    st.edit.selected_text_hover = t.text;
    st.edit.scrollbar_size = float2 { 0.0, 0.0 };
    ui::set_style(g.ctx, st);
}

// A Gui over a width x height logical canvas (in the theme's colours), at
// the given ui scale (1.0 = standard, gfx::display_scale() for a Retina
// window).
fn create(width: f32, height: f32, scale: f32, theme: Theme) -> Gui {
    return create_with_font(width, height, scale, theme, "");
}

// The default dark theme at a glance.
fn create_dark(width: f32, height: f32, scale: f32) -> Gui {
    return create(width, height, scale, theme_dark());
}

// Like create_themed, with an explicit font file. An empty path uses
// default_font_path().
fn create_with_font(width: f32, height: f32, scale: f32, theme: Theme, font_path: const u8[:]) -> Gui {
    return create_with_ranges(width, height, scale, theme, font_path, CJK_RANGES[..]);
}

// Like create_with_font, with an explicit glyph range table ([first, last]
// pairs for ui::add_font_from_memory) instead of the built-in CJK set.
fn create_with_ranges(width: f32, height: f32, scale: f32, theme: Theme,
                      font_path: const u8[:], ranges: const u32[:]) -> Gui {
    var path = font_path;
    if path.len == 0 { path = default_font_path(); }
    var data: u8[>..] = [];
    if path.len == 0 || !read_file(path, data) {
        abort("gui: no usable font file; pass a single .ttf/.otf (not .ttc) to gui::create_with_font");
    }
    var atlas = ui::create_font_atlas();
    let cfg = ui::FontConfig { oversample_h: 1, oversample_v: 1, pixel_snap: false };
    let f_small = ui::add_font_from_memory(atlas, data, FONT_SMALL, cfg, ranges);
    let f_body = ui::add_font_from_memory(atlas, data, FONT_BODY, cfg, ranges);
    let f_title = ui::add_font_from_memory(atlas, data, FONT_TITLE, cfg, ranges);
    let f_large = ui::add_font_from_memory(atlas, data, FONT_LARGE, cfg, ranges);
    if !ui::bake(atlas, scale) {
        ui::destroy(atlas);
        abort("gui: font atlas bake failed (scale too large for the atlas limit)");
    }
    var ctx = ui::create_context(f_body);
    let _ = ui::set_scale(ctx, scale);
    var g = Gui {
        ctx: ctx,
        atlas: atlas,
        fonts: Fonts { small: f_small, body: f_body, title: f_title, large: f_large },
        theme: theme,
        scale: scale,
        width: width,
        height: height,
        mouse_x: 0.0,
        mouse_y: 0.0,
        mouse_down: false,
        mouse_pressed: false,
        mouse_released: false,
        right_down: false,
        right_pressed: false,
        right_released: false,
        wheel: 0.0,
        tab_next: false,
        tab_prev: false,
        activate: false,
        escape: false,
        key_left: false,
        key_right: false,
        key_up: false,
        key_down: false,
        active_id: 0,
        active_right_id: 0,
        next_id: 0,
        focus_id: 0,
        focus_order: -1,
        focus_seek: 0,
        focus_want: 0,
        focus_registered: 0,
        first_focus_id: 0,
        first_focus_rect: ui::rect(0.0, 0.0, 0.0, 0.0),
        last_focus_id: 0,
        last_focus_rect: ui::rect(0.0, 0.0, 0.0, 0.0),
        focus_rect: ui::rect(0.0, 0.0, 0.0, 0.0),
        has_focus: false,
        edit_focus_id: 0,
        menu_x: 0.0,
        menu_y: 0.0,
        clip_stack: [ui::rect(0.0, 0.0, 0.0, 0.0); 8],
        clip_count: 0,
        begun: false,
        frame: 0,
    };
    apply_style(g);
    return g;
}

fn destroy(g: Gui&) {
    ui::destroy(g.ctx);
    ui::destroy(g.atlas);
}

fn set_theme(g: Gui&, theme: Theme) {
    g.theme = theme;
    apply_style(g);
}

// Re-bake the atlas at another scale. Returns false and keeps the old scale
// when the atlas would exceed the texture limit.
fn set_scale(g: Gui&, scale: f32) -> bool {
    if scale == g.scale { return true; }
    if !ui::bake(g.atlas, scale) { return false; }
    let _ = ui::set_scale(g.ctx, scale);
    g.scale = scale;
    return true;
}

// ---------------------------------------------------------------------------
// Frame loop
// ---------------------------------------------------------------------------

// Starts the next frame: advances gfx, snapshots input and opens the ui
// root. Returns false when the window has closed or gfx cannot present.
fn begin(g: Gui&) -> bool {
    g.begun = false;
    if !gfx::frame() { return false; }
    apply_style(g);
    ui::input_from_gfx(g.ctx);
    let pos = gfx::mouse_pos();
    g.mouse_x = pos.x / g.scale;
    g.mouse_y = pos.y / g.scale;
    g.mouse_down = gfx::mouse_down(gfx::MOUSE_LEFT);
    g.mouse_pressed = gfx::mouse_pressed(gfx::MOUSE_LEFT);
    g.mouse_released = gfx::mouse_released(gfx::MOUSE_LEFT);
    g.right_down = gfx::mouse_down(gfx::MOUSE_RIGHT);
    g.right_pressed = gfx::mouse_pressed(gfx::MOUSE_RIGHT);
    g.right_released = gfx::mouse_released(gfx::MOUSE_RIGHT);
    g.wheel = gfx::mouse_wheel();
    g.tab_next = gfx::key_pressed("Tab");
    g.tab_prev = g.tab_next && (gfx::key_down("Left Shift") || gfx::key_down("Right Shift"));
    g.activate = gfx::key_pressed("Return") || gfx::key_pressed("Space");
    g.escape = gfx::key_pressed("Escape");
    g.key_left = gfx::key_pressed("Left");
    g.key_right = gfx::key_pressed("Right");
    g.key_up = gfx::key_pressed("Up");
    g.key_down = gfx::key_pressed("Down");
    g.next_id = 0;
    g.focus_registered = 0;
    g.first_focus_id = 0;
    g.last_focus_id = 0;
    g.clip_count = 0;
    if g.tab_next { focus_seek(g, if g.tab_prev { -1 } else { 1 }); }
    g.frame += 1;
    if !ui::begin(g.ctx, "gui", ui::rect(0.0, 0.0, g.width, g.height), 0) {
        return false;
    }
    ui::layout_space_begin(g.ctx, ui::STATIC, g.height, 512);
    g.begun = true;
    return true;
}

// Closes the ui root, fills the screen with the theme background and draws
// everything queued this frame. Draws the keyboard focus ring on top.
fn end(g: Gui&) {
    if g.begun {
        if g.escape { focus_clear(g); }
        if g.focus_seek != 0 {
            // Wrap around to the first or last focusable widget.
            if g.focus_seek > 0 {
                g.focus_id = g.first_focus_id;
                g.focus_order = 0;
                g.focus_rect = g.first_focus_rect;
            } else {
                g.focus_id = g.last_focus_id;
                g.focus_order = g.focus_registered - 1;
                g.focus_rect = g.last_focus_rect;
            }
            g.has_focus = g.focus_id != 0;
            g.focus_seek = 0;
        }
        if g.has_focus && g.focus_id != 0 {
            ui::stroke_rect(g.ctx, inset(g.focus_rect, -2.0, -2.0), 8.0, 2.0, alpha(g.theme.accent, 0.85));
        }
        ui::layout_space_end(g.ctx);
        ui::end(g.ctx);
        g.begun = false;
    }
    let c = ui::color_cf(g.theme.bg);
    gfx::begin_screen(float4 { c.r, c.g, c.b, 1.0 });
    gfx::end_pass();
    ui::render(g.ctx);
}

// Clears the frame without ui::begin (when begin returned false after gfx
// advanced). Rarely needed; begin/end already keep the window alive.
fn present_background(g: Gui&) {
    let c = ui::color_cf(g.theme.bg);
    gfx::begin_screen(float4 { c.r, c.g, c.b, 1.0 });
    gfx::end_pass();
}

// ---------------------------------------------------------------------------
// Geometry and layout helpers
// ---------------------------------------------------------------------------

fn rect(x: f32, y: f32, w: f32, h: f32) -> ui::Rect {
    return ui::rect(x, y, w, h);
}

// Shrink a rect by dx on each side and dy on each side.
fn inset(r: ui::Rect, dx: f32, dy: f32) -> ui::Rect {
    return ui::rect(r.x + dx, r.y + dy, r.w - 2.0 * dx, r.h - 2.0 * dy);
}

fn offset(r: ui::Rect, dx: f32, dy: f32) -> ui::Rect {
    return ui::rect(r.x + dx, r.y + dy, r.w, r.h);
}

// A vertical cursor: row() hands out stacked rects with a gap between them.
struct Col {
    x: f32,
    y: f32,
    w: f32,
    cur: f32,
    gap: f32,
}

fn col(x: f32, y: f32, w: f32, gap: f32) -> Col {
    return Col { x: x, y: y, w: w, cur: y, gap: gap };
}

fn col_in(r: ui::Rect, gap: f32) -> Col {
    return col(r.x, r.y, r.w, gap);
}

// Takes the next row of height h and advances the cursor.
fn row(c: Col&, h: f32) -> ui::Rect {
    let r = ui::rect(c.x, c.cur, c.w, h);
    c.cur += h + c.gap;
    return r;
}

// Advances the cursor without consuming a rect.
fn skip_row(c: Col&, h: f32) {
    c.cur += h;
}

// A fixed position and width for the cursor (for side-by-side rows).
fn set_col(c: Col&, x: f32, w: f32) {
    c.x = x;
    c.w = w;
}

// ---------------------------------------------------------------------------
// Interaction
// ---------------------------------------------------------------------------

fn hit(g: Gui&, r: ui::Rect) -> bool {
    return g.mouse_x >= r.x && g.mouse_x < r.x + r.w &&
           g.mouse_y >= r.y && g.mouse_y < r.y + r.h;
}

fn new_id(g: Gui&) -> i64 {
    g.next_id += 1;
    return g.next_id;
}

// Allocates a fresh id and tests the rect against this frame's mouse.
// Returns hovered, pressed, clicked.
fn interact(g: Gui&, r: ui::Rect) -> bool, bool, bool {
    return interact_id(g, r, new_id(g));
}

// Like interact, with a caller-chosen id (for drags spanning frames).
fn interact_id(g: Gui&, r: ui::Rect, id: i64) -> bool, bool, bool {
    let inside = hit(g, r);
    if g.mouse_pressed && inside && g.active_id == 0 { g.active_id = id; }
    let active = g.active_id == id;
    let hovered = inside && (g.active_id == 0 || active);
    let pressed = active && g.mouse_down && inside;
    let clicked = active && g.mouse_released && inside;
    if g.mouse_released && active { g.active_id = 0; }
    return hovered, pressed, clicked;
}

// Right-button counterpart of interact / interact_id. Uses a separate
// active id so left and right drags do not interfere. A right-click also
// records the pointer as g.menu_x / g.menu_y for context menus.
fn interact_right(g: Gui&, r: ui::Rect) -> bool, bool, bool {
    return interact_right_id(g, r, new_id(g));
}

fn interact_right_id(g: Gui&, r: ui::Rect, id: i64) -> bool, bool, bool {
    let inside = hit(g, r);
    if g.right_pressed && inside && g.active_right_id == 0 { g.active_right_id = id; }
    let active = g.active_right_id == id;
    let hovered = inside && (g.active_right_id == 0 || active);
    let pressed = active && g.right_down && inside;
    let clicked = active && g.right_released && inside;
    if clicked { g.menu_x = g.mouse_x; g.menu_y = g.mouse_y; }
    if g.right_released && active { g.active_right_id = 0; }
    return hovered, pressed, clicked;
}

// True on the frame r is right-clicked (pressed and released inside r).
fn right_click(g: Gui&, r: ui::Rect) -> bool {
    let _, _, clicked = interact_right(g, r);
    return clicked;
}

// ---------------------------------------------------------------------------
// Keyboard focus traversal
// ---------------------------------------------------------------------------
//
// Focusable widgets are registered in declaration order every frame. Tab and
// Shift+Tab move to the next / previous widget (wrapping at the ends);
// Return or Space activates a focused button, checkbox, radio, switch, tab
// or segment. Escape clears the focus. Clicking a widget with the left mouse
// button also moves focus to it. Focus is drawn as an accent ring by end().

// Start a forward (+1) or backward (-1) traversal on the next frame pass.
fn focus_seek(g: Gui&, dir: i64) {
    g.focus_seek = dir;
    g.focus_want = g.focus_order + dir;
}

// Move focus to the next focusable widget this frame.
fn focus_next(g: Gui&) {
    focus_seek(g, 1);
}

// Move focus to the previous focusable widget this frame.
fn focus_prev(g: Gui&) {
    focus_seek(g, -1);
}

// Clear keyboard focus.
fn focus_clear(g: Gui&) {
    g.focus_id = 0;
    g.focus_order = -1;
    g.focus_seek = 0;
    g.has_focus = false;
}

// Registers one focusable widget with per-frame id and rect. Returns whether
// it is focused and its declaration ordinal (stable across frames when the
// widget tree is unchanged).
fn focus_register(g: Gui&, r: ui::Rect, id: i64) -> bool, i64 {
    let order = g.focus_registered;
    g.focus_registered += 1;
    if g.first_focus_id == 0 { g.first_focus_id = id; g.first_focus_rect = r; }
    g.last_focus_id = id;
    g.last_focus_rect = r;
    if g.focus_seek != 0 && order == g.focus_want {
        g.focus_id = id;
        g.focus_order = order;
        g.focus_rect = r;
        g.has_focus = true;
        g.focus_seek = 0;
        return true, order;
    }
    if g.focus_seek == 0 && g.focus_id == id {
        g.focus_rect = r;
        g.has_focus = true;
        return true, order;
    }
    return false, order;
}

// Finishes a focusable widget after interact_id: mouse clicks move focus,
// and Return/Space activates when key_activates is true.
fn focus_after(g: Gui&, r: ui::Rect, id: i64, clicked: bool, key_activates: bool) -> bool {
    let focused, order = focus_register(g, r, id);
    if clicked {
        g.focus_id = id;
        g.focus_order = order;
        g.focus_seek = 0;
        g.focus_rect = r;
        g.has_focus = true;
    }
    if focused && key_activates && g.activate { return true; }
    return clicked;
}

// A focusable widget that activates on mouse click or Return/Space.
fn focus_widget(g: Gui&, r: ui::Rect, key_activates: bool) -> bool {
    let id = new_id(g);
    let _, _, clicked = interact_id(g, r, id);
    return focus_after(g, r, id, clicked, key_activates);
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

enum Align { Left, Center, Right }

fn text_w(g: Gui&, s: const u8[:], font: ui::Font) -> f32 {
    return ui::text_width(font, s);
}

// Draws a single line of text inside r, vertically centred and aligned.
fn text(g: Gui&, r: ui::Rect, s: const u8[:], font: ui::Font, color: ui::Color, align: Align) {
    let fi = ui::info(font);
    let tw = ui::text_width(font, s);
    var x: f32 = r.x;
    match align {
        Left => { x = r.x; },
        Center => { x = r.x + (r.w - tw) * 0.5; },
        Right => { x = r.x + r.w - tw; },
    }
    let y = r.y + (r.h - fi.height) * 0.5;
    ui::draw_text(g.ctx, ui::rect(x, y, r.w, fi.height), s, font, ui::rgba(0, 0, 0, 0), color);
}

// Body text in the theme's text colour.
fn label(g: Gui&, r: ui::Rect, s: const u8[:]) {
    text(g, r, s, g.fonts.body, g.theme.text, Align.Left);
}

fn label_color(g: Gui&, r: ui::Rect, s: const u8[:], color: ui::Color) {
    text(g, r, s, g.fonts.body, color, Align.Left);
}

fn label_muted(g: Gui&, r: ui::Rect, s: const u8[:]) {
    text(g, r, s, g.fonts.body, g.theme.muted, Align.Left);
}

// Small 11.5 pt caption.
fn caption(g: Gui&, r: ui::Rect, s: const u8[:], color: ui::Color) {
    text(g, r, s, g.fonts.small, color, Align.Left);
}

// 15 pt title.
fn heading(g: Gui&, r: ui::Rect, s: const u8[:]) {
    text(g, r, s, g.fonts.title, g.theme.text, Align.Left);
}

// 11.5 pt muted section label.
fn section_heading(g: Gui&, r: ui::Rect, s: const u8[:]) {
    text(g, r, s, g.fonts.small, g.theme.muted, Align.Left);
}

fn divider_h(g: Gui&, x: f32, y: f32, w: f32) {
    ui::fill_rect(g.ctx, ui::rect(x, y, w, 1.0), 0.0, alpha(g.theme.subtle, 0.22));
}

fn divider_v(g: Gui&, x: f32, y: f32, h: f32) {
    ui::fill_rect(g.ctx, ui::rect(x, y, 1.0, h), 0.0, alpha(g.theme.subtle, 0.22));
}

// Clips drawing to r until pop_clip. Clips nest: each pop_clip restores the
// scissor active before the matching push_clip.
fn push_clip(g: Gui&, r: ui::Rect) {
    let prev = if g.clip_count > 0 { g.clip_stack[g.clip_count - 1] } else { ui::get_null_rect() };
    if g.clip_count < 8 {
        g.clip_stack[g.clip_count] = prev;
        g.clip_count += 1;
    }
    ui::push_scissor(g.ctx, r);
}

fn pop_clip(g: Gui&) {
    if g.clip_count > 0 {
        g.clip_count -= 1;
        ui::push_scissor(g.ctx, g.clip_stack[g.clip_count]);
    } else {
        ui::push_scissor(g.ctx, ui::get_null_rect());
    }
}

// ---------------------------------------------------------------------------
// Cards and panels
// ---------------------------------------------------------------------------

enum CardTone { Default, Elevated, Outlined, Subtle }

let CARD_RADIUS: f32 = 8.0;
let CARD_PAD: f32 = 16.0;
let CARD_GAP: f32 = 10.0;

fn card_fill(t: Theme, tone: CardTone) -> ui::Color {
    return match tone {
        Default => t.surface,
        Elevated => over(t.surface, t.text, 0.04),
        Outlined => alpha(t.surface, 0.0),
        Subtle => alpha(t.border, 0.35),
    };
}

fn card_border(t: Theme, tone: CardTone) -> ui::Color {
    return match tone {
        Default => alpha(t.subtle, 0.22),
        Elevated => alpha(t.subtle, 0.30),
        Outlined => alpha(t.subtle, 0.30),
        Subtle => alpha(t.subtle, 0.0),
    };
}

// A rounded surface panel.
fn card(g: Gui&, r: ui::Rect, tone: CardTone) {
    let t = g.theme;
    let bg = card_fill(t, tone);
    if bg.a > 0 { ui::fill_rect(g.ctx, r, CARD_RADIUS, bg); }
    let bc = card_border(t, tone);
    if bc.a > 0 { ui::stroke_rect(g.ctx, r, CARD_RADIUS, 1.0, bc); }
}

// A card with a title (15 pt) and an optional subtitle (11.5 pt muted).
// Returns the content rect below the header: lay widgets out inside it.
fn card_titled(g: Gui&, r: ui::Rect, title: const u8[:], subtitle: const u8[:], tone: CardTone) -> ui::Rect {
    card(g, r, tone);
    let t = g.theme;
    let x = r.x + CARD_PAD;
    var y: f32 = r.y + CARD_PAD;
    let w = r.w - 2.0 * CARD_PAD;
    let tfi = ui::info(g.fonts.title);
    text(g, ui::rect(x, y, w, tfi.height), title, g.fonts.title, t.text, Align.Left);
    y += tfi.height;
    if subtitle.len > 0 {
        y += 3.0;
        let sfi = ui::info(g.fonts.small);
        text(g, ui::rect(x, y, w, sfi.height), subtitle, g.fonts.small, t.muted, Align.Left);
        y += sfi.height;
    }
    y += CARD_GAP;
    let h = r.y + r.h - CARD_PAD - y;
    if h < 0.0 { return ui::rect(x, y, w, 0.0); }
    return ui::rect(x, y, w, h);
}

// ---------------------------------------------------------------------------
// Buttons
// ---------------------------------------------------------------------------

enum ButtonKind { Primary, Secondary, Ghost, Danger }
enum ButtonSize { Sm, Md, Lg }

struct ButtonMetrics {
    font_pt: f32,
    pad_x: f32,
    pad_y: f32,
    h: f32,
}

fn button_metrics(size: ButtonSize) -> ButtonMetrics {
    return match size {
        Sm => ButtonMetrics { font_pt: 11.5, pad_x: 8.0, pad_y: 4.0, h: 26.0 },
        Md => ButtonMetrics { font_pt: 13.0, pad_x: 12.0, pad_y: 6.0, h: 32.0 },
        Lg => ButtonMetrics { font_pt: 14.0, pad_x: 16.0, pad_y: 9.0, h: 40.0 },
    };
}

fn button_font(g: Gui&, size: ButtonSize) -> ui::Font {
    return match size {
        Sm => g.fonts.small,
        Md => g.fonts.body,
        Lg => g.fonts.title,
    };
}

// A button of the given size inside r. Returns true on the frame it is
// clicked. Use button() for the default Md style; button_at() sizes r from
// the kit metrics (height and label width plus padding).
fn button_sized(g: Gui&, r: ui::Rect, label: const u8[:], kind: ButtonKind, size: ButtonSize) -> bool {
    let id = new_id(g);
    let hov, down, clicked = interact_id(g, r, id);
    let activated = focus_after(g, r, id, clicked, true);
    let t = g.theme;
    var bg = clear();
    var fg = t.text;
    var border = clear();
    match kind {
        Primary => { bg = t.accent; fg = t.on_accent; border = clear(); },
        Secondary => { bg = t.surface; fg = t.text; border = alpha(t.subtle, 0.25); },
        Ghost => { bg = clear(); fg = t.text; border = clear(); },
        Danger => { bg = over(t.surface, t.danger, 0.14); fg = t.danger; border = alpha(t.danger, 0.35); },
    }
    if down { bg = wash(t, bg, 0.14); }
    else if hov { bg = wash(t, bg, 0.07); }
    let radius: f32 = 6.0;
    if bg.a > 0 { ui::fill_rect(g.ctx, r, radius, bg); }
    if border.a > 0 { ui::stroke_rect(g.ctx, r, radius, 1.0, border); }
    text(g, r, label, button_font(g, size), fg, Align.Center);
    return activated;
}

// Standard-height (32 pt) button.
fn button(g: Gui&, r: ui::Rect, label: const u8[:], kind: ButtonKind) -> bool {
    return button_sized(g, r, label, kind, ButtonSize.Md);
}

// Auto-sized button placed at (x, y), returning its rect so callers can
// chain a row: `let r = gui::button_at(g, x, y, "OK", gui::ButtonKind.Primary, gui::ButtonSize.Md); x = r.x + r.w + 8.0;`
fn button_at(g: Gui&, x: f32, y: f32, label: const u8[:], kind: ButtonKind, size: ButtonSize) -> ui::Rect {
    let m = button_metrics(size);
    let w = ui::text_width(button_font(g, size), label) + 2.0 * m.pad_x;
    let r = ui::rect(x, y, w, m.h);
    let _ = button_sized(g, r, label, kind, size);
    return r;
}

// ---------------------------------------------------------------------------
// Badges and key caps
// ---------------------------------------------------------------------------

enum BadgeTone { Neutral, Accent, Ok, Warn, Danger, Link }

fn badge_width(g: Gui&, label: const u8[:]) -> f32 {
    return ui::text_width(g.fonts.small, label) + 12.0;
}

// Draws a pill badge with its top-left at (x, y); returns its width so the
// caller can advance a cursor.
fn badge(g: Gui&, x: f32, y: f32, label: const u8[:], tone: BadgeTone) -> f32 {
    let t = g.theme;
    var bg = t.border;
    var fg = t.muted;
    match tone {
        Neutral => { bg = t.border; fg = t.muted; },
        Accent => { bg = alpha(t.accent, 0.14); fg = t.accent_text; },
        Ok => { bg = alpha(t.ok, 0.14); fg = t.ok; },
        Warn => { bg = alpha(t.warn, 0.14); fg = t.warn; },
        Danger => { bg = alpha(t.danger, 0.14); fg = t.danger; },
        Link => { bg = alpha(t.info, 0.14); fg = t.info; },
    }
    let f = g.fonts.small;
    let fi = ui::info(f);
    let w = ui::text_width(f, label) + 12.0;
    let h = fi.height + 4.0;
    let r = ui::rect(x, y, w, h);
    ui::fill_rect(g.ctx, r, 4.0, bg);
    text(g, r, label, f, fg, Align.Center);
    return w;
}

fn kbd_width(g: Gui&, label: const u8[:]) -> f32 {
    return ui::text_width(g.fonts.small, label) + 10.0;
}

// A keyboard key cap; returns its width.
fn kbd(g: Gui&, x: f32, y: f32, label: const u8[:]) -> f32 {
    let t = g.theme;
    let f = g.fonts.small;
    let fi = ui::info(f);
    let w = ui::text_width(f, label) + 10.0;
    let h = fi.height + 4.0;
    let r = ui::rect(x, y, w, h);
    ui::fill_rect(g.ctx, r, 4.0, t.bg);
    ui::stroke_rect(g.ctx, r, 4.0, 1.0, alpha(t.subtle, 0.30));
    text(g, r, label, f, t.muted, Align.Center);
    return w;
}

// ---------------------------------------------------------------------------
// Progress
// ---------------------------------------------------------------------------

// Accent progress bar; value in 0..1. Give r the desired height (6 pt is
// the kit default).
fn progress_bar(g: Gui&, r: ui::Rect, value: f32) {
    let t = g.theme;
    let v = clamp(value, 0.0, 1.0);
    let rad = r.h * 0.5;
    ui::fill_rect(g.ctx, r, rad, alpha(t.subtle, 0.30));
    if v > 0.0 {
        let want = max(r.w * v, r.h);
        let fw = min(r.w, want);
        ui::fill_rect(g.ctx, ui::rect(r.x, r.y, fw, r.h), rad, t.accent);
    }
}

// Status meter: ok below warn_at, warn below danger_at, danger from
// danger_at on (thresholds in 0..1).
fn meter(g: Gui&, r: ui::Rect, value: f32, warn_at: f32, danger_at: f32) {
    let t = g.theme;
    let v = clamp(value, 0.0, 1.0);
    let rad = r.h * 0.5;
    ui::fill_rect(g.ctx, r, rad, alpha(t.subtle, 0.30));
    var c = t.ok;
    if v >= danger_at { c = t.danger; }
    else if v >= warn_at { c = t.warn; }
    if v > 0.0 {
        let fw = min(r.w, max(r.w * v, r.h));
        ui::fill_rect(g.ctx, ui::rect(r.x, r.y, fw, r.h), rad, c);
    }
}

// ---------------------------------------------------------------------------
// Checkbox, radio, switch
// ---------------------------------------------------------------------------

// 16 pt box with a label on the row rect r (28 pt tall by convention).
// Returns true on the frame it is clicked; the caller flips its own bool.
fn checkbox(g: Gui&, r: ui::Rect, label: const u8[:], checked: bool) -> bool {
    let id = new_id(g);
    let hov, down, clicked = interact_id(g, r, id);
    let activated = focus_after(g, r, id, clicked, true);
    let t = g.theme;
    let bs: f32 = 16.0;
    let bx = r.x;
    let by = r.y + (r.h - bs) * 0.5;
    let box = ui::rect(bx, by, bs, bs);
    if checked {
        ui::fill_rect(g.ctx, box, 4.0, t.accent);
        let c = ui::rgb(255, 255, 255);
        ui::stroke_line(g.ctx, bx + 3.6, by + 8.2, bx + 6.8, by + 11.4, 2.0, c);
        ui::stroke_line(g.ctx, bx + 6.8, by + 11.4, bx + 12.4, by + 4.8, 2.0, c);
    } else {
        var edge = alpha(t.subtle, 0.80);
        if hov { edge = alpha(t.subtle, 1.0); }
        ui::stroke_rect(g.ctx, box, 4.0, 1.5, edge);
    }
    let lx = bx + bs + 8.0;
    text(g, ui::rect(lx, r.y, r.x + r.w - lx, r.h), label, g.fonts.body, t.text, Align.Left);
    return activated;
}

// 16 pt radio circle; returns true when clicked.
fn radio(g: Gui&, r: ui::Rect, label: const u8[:], selected: bool) -> bool {
    let id = new_id(g);
    let hov, down, clicked = interact_id(g, r, id);
    let activated = focus_after(g, r, id, clicked, true);
    let t = g.theme;
    let d: f32 = 16.0;
    let cx = r.x;
    let cy = r.y + (r.h - d) * 0.5;
    let circ = ui::rect(cx, cy, d, d);
    if selected {
        ui::fill_circle(g.ctx, circ, t.accent);
        ui::fill_circle(g.ctx, ui::rect(cx + 4.0, cy + 4.0, 8.0, 8.0), ui::rgb(255, 255, 255));
    } else {
        var edge = alpha(t.subtle, 0.80);
        if hov { edge = alpha(t.subtle, 1.0); }
        ui::stroke_circle(g.ctx, circ, 1.5, edge);
    }
    let lx = cx + d + 8.0;
    text(g, ui::rect(lx, r.y, r.x + r.w - lx, r.h), label, g.fonts.body, t.text, Align.Left);
    return activated;
}

enum SwitchSize { Regular, Compact }

struct SwitchMetrics {
    w: f32,
    h: f32,
    thumb_w: f32,
}

fn switch_metrics(size: SwitchSize) -> SwitchMetrics {
    return match size {
        Regular => SwitchMetrics { w: 44.0, h: 20.0, thumb_w: 26.0 },
        Compact => SwitchMetrics { w: 36.0, h: 22.0, thumb_w: 18.0 },
    };
}

// Toggle with an optional label to its right, on the row rect r (42 pt tall
// by convention). Returns true when clicked.
fn switch_sized(g: Gui&, r: ui::Rect, label: const u8[:], on: bool, size: SwitchSize) -> bool {
    let id = new_id(g);
    let hov, down, clicked = interact_id(g, r, id);
    let activated = focus_after(g, r, id, clicked, true);
    let t = g.theme;
    let m = switch_metrics(size);
    let x = r.x;
    let y = r.y + (r.h - m.h) * 0.5;
    let track = ui::rect(x, y, m.w, m.h);
    var bg = alpha(t.subtle, 0.40);
    if on { bg = t.accent; }
    ui::fill_rect(g.ctx, track, m.h * 0.5, bg);
    let th = m.h - 4.0;
    var tx = x + 2.0;
    if on { tx = x + m.w - 2.0 - m.thumb_w; }
    let thumb = ui::rect(tx, y + 2.0, m.thumb_w, th);
    var tc = t.bg;
    if t.dark { tc = t.text; }
    ui::fill_rect(g.ctx, thumb, th * 0.5, tc);
    if label.len > 0 {
        let lx = x + m.w + 10.0;
        text(g, ui::rect(lx, r.y, r.x + r.w - lx, r.h), label, g.fonts.body, t.text, Align.Left);
    }
    return activated;
}

fn switch(g: Gui&, r: ui::Rect, label: const u8[:], on: bool) -> bool {
    return switch_sized(g, r, label, on, SwitchSize.Regular);
}

// ---------------------------------------------------------------------------
// Tabs and segmented control
// ---------------------------------------------------------------------------

enum TabVariant { Underline, Pill }

// A tab strip evenly divided across r; returns the clicked index or -1.
fn tabs(g: Gui&, r: ui::Rect, labels: const u8[:][:], active: i64, variant: TabVariant) -> i64 {
    let t = g.theme;
    let n = labels.len;
    if n == 0 { return -1; }
    let iw = r.w / n;
    var clicked: i64 = -1;
    if variant == TabVariant.Underline {
        ui::fill_rect(g.ctx, ui::rect(r.x, r.y + r.h - 1.0, r.w, 1.0), 0.0, alpha(t.subtle, 0.25));
    }
    for i in 0..n {
        let fi = i as f32;
        let tr = ui::rect(r.x + iw * fi, r.y, iw, r.h);
        let ck = focus_widget(g, tr, true);
        if ck { clicked = i; }
        let sel = i == active;
        var col = t.muted;
        if sel { col = t.text; }
        if variant == TabVariant.Pill {
            if sel {
                ui::fill_rect(g.ctx, ui::rect(tr.x + 2.0, tr.y + 3.0, tr.w - 4.0, tr.h - 6.0), 6.0, alpha(t.accent, 0.14));
            }
        } else {
            if sel {
                ui::fill_rect(g.ctx, ui::rect(tr.x + 10.0, r.y + r.h - 2.0, tr.w - 20.0, 2.0), 1.0, t.accent);
            }
        }
        text(g, tr, labels[i], g.fonts.body, col, Align.Center);
    }
    return clicked;
}

// A segmented control: one track, the chosen segment lifted with the border
// tone. Returns the clicked index or -1.
fn segments(g: Gui&, r: ui::Rect, labels: const u8[:][:], choice: i64) -> i64 {
    let t = g.theme;
    let n = labels.len;
    if n == 0 { return -1; }
    ui::fill_rect(g.ctx, r, 9.0, t.bg);
    ui::stroke_rect(g.ctx, r, 9.0, 1.0, alpha(t.subtle, 0.18));
    let iw = (r.w - 4.0) / n;
    var clicked: i64 = -1;
    for i in 0..n {
        let fi = i as f32;
        let ir = ui::rect(r.x + 2.0 + iw * fi, r.y + 2.0, iw, r.h - 4.0);
        let ck = focus_widget(g, ir, true);
        if ck { clicked = i; }
        let sel = i == choice;
        if sel { ui::fill_rect(g.ctx, ir, 7.0, t.border); }
        var col = t.muted;
        if sel { col = t.text; }
        text(g, ir, labels[i], g.fonts.small, col, Align.Center);
    }
    return clicked;
}

// ---------------------------------------------------------------------------
// Slider
// ---------------------------------------------------------------------------

// A horizontal slider over r (24 pt tall by convention). Drag the thumb or
// click on the track; returns the new value. Snap to multiples of step when
// step > 0.
fn slider(g: Gui&, r: ui::Rect, value: f32, min_v: f32, max_v: f32, step: f32) -> f32 {
    let id = new_id(g);
    let inside = hit(g, r);
    let track_x = r.x + 8.0;
    let track_w = r.w - 16.0;
    if g.mouse_pressed && inside && g.active_id == 0 { g.active_id = id; }
    let active = g.active_id == id;
    var v = value;
    if active && g.mouse_down && track_w > 0.0 {
        let ratio = clamp((g.mouse_x - track_x) / track_w, 0.0, 1.0);
        v = min_v + ratio * (max_v - min_v);
        if step > 0.0 {
            let k = ((v - min_v) / step + 0.5) as! i64;
            v = min_v + k * step;
        }
        v = clamp(v, min_v, max_v);
    }
    if g.mouse_released && active { g.active_id = 0; }
    let focused, order = focus_register(g, r, id);
    if active && (g.mouse_pressed || g.mouse_down) {
        g.focus_id = id;
        g.focus_order = order;
        g.focus_seek = 0;
        g.focus_rect = r;
        g.has_focus = true;
    }
    if focused && step > 0.0 {
        if g.key_left || g.key_down { v -= step; }
        if g.key_right || g.key_up { v += step; }
        v = clamp(v, min_v, max_v);
    }
    let t = g.theme;
    let cy = r.y + r.h * 0.5;
    ui::fill_rect(g.ctx, ui::rect(track_x, cy - 2.0, track_w, 4.0), 2.0, alpha(t.subtle, 0.30));
    var ratio2: f32 = 0.0;
    if max_v > min_v { ratio2 = clamp((v - min_v) / (max_v - min_v), 0.0, 1.0); }
    if ratio2 > 0.0 {
        ui::fill_rect(g.ctx, ui::rect(track_x, cy - 2.0, track_w * ratio2, 4.0), 2.0, t.accent);
    }
    let tx = track_x + track_w * ratio2;
    let tr: f32 = 8.0;
    ui::fill_circle(g.ctx, ui::rect(tx - tr, cy - tr, tr * 2.0, tr * 2.0), t.text);
    return v;
}

// ---------------------------------------------------------------------------
// Callout, toast, empty state
// ---------------------------------------------------------------------------

// Inline feedback box with a tone-coloured border, left bar and symbol.
fn callout(g: Gui&, r: ui::Rect, tone: Tone, title: const u8[:], message: const u8[:]) {
    let t = g.theme;
    let fg = tone_color(t, tone);
    ui::fill_rect(g.ctx, r, 6.0, over(t.surface, fg, 0.14));
    ui::stroke_rect(g.ctx, r, 6.0, 1.0, alpha(fg, 0.45));
    ui::fill_rect(g.ctx, ui::rect(r.x + 1.0, r.y + 1.0, 3.0, r.h - 2.0), 1.5, fg);
    let x = r.x + 14.0;
    let w = r.w - 28.0;
    let bfi = ui::info(g.fonts.body);
    var y: f32 = r.y + 10.0;
    text(g, ui::rect(x, y, 18.0, bfi.height), tone_symbol(tone), g.fonts.body, fg, Align.Left);
    let tx = x + 22.0;
    let tw = w - 22.0;
    if title.len > 0 {
        text(g, ui::rect(tx, y, tw, bfi.height), title, g.fonts.body, fg, Align.Left);
        y += bfi.height + 2.0;
    }
    if message.len > 0 {
        let sfi = ui::info(g.fonts.small);
        text(g, ui::rect(tx, y, tw, sfi.height), message, g.fonts.small, t.muted, Align.Left);
    }
}

// One-line toast: tone tinted surface, symbol and message.
fn toast(g: Gui&, r: ui::Rect, tone: Tone, message: const u8[:]) {
    let t = g.theme;
    let fg = tone_color(t, tone);
    ui::fill_rect(g.ctx, r, 6.0, over(t.surface, fg, 0.14));
    ui::stroke_rect(g.ctx, r, 6.0, 1.0, alpha(fg, 0.45));
    text(g, ui::rect(r.x + 12.0, r.y, 16.0, r.h), tone_symbol(tone), g.fonts.body, fg, Align.Left);
    text(g, ui::rect(r.x + 32.0, r.y, r.w - 44.0, r.h), message, g.fonts.body, t.text, Align.Left);
}

// Centred placeholder for an empty list or panel.
fn empty_state(g: Gui&, r: ui::Rect, title: const u8[:], message: const u8[:]) {
    let t = g.theme;
    let tfi = ui::info(g.fonts.title);
    let sfi = ui::info(g.fonts.small);
    var total = tfi.height;
    if message.len > 0 { total += 4.0 + sfi.height; }
    var y = r.y + (r.h - total) * 0.5;
    if y < r.y { y = r.y; }
    text(g, ui::rect(r.x, y, r.w, tfi.height), title, g.fonts.title, t.muted, Align.Center);
    y += tfi.height + 4.0;
    if message.len > 0 {
        text(g, ui::rect(r.x, y, r.w, sfi.height), message, g.fonts.small, t.subtle, Align.Center);
    }
}

// ---------------------------------------------------------------------------
// Text field
// ---------------------------------------------------------------------------

// A single-line editable text field over a limited u8 buffer (u8[..k] or
// u8[..], capacity known). Returns the ui::EDIT_* result bits; non-zero
// means the field changed or was activated.
fn field<T>(g: Gui&, r: ui::Rect, text: T&) -> i64 {
    let id = new_id(g);
    let focused, order = focus_register(g, r, id);
    if focused {
        ui::edit_focus(g.ctx, ui::EDIT_FIELD);
        g.edit_focus_id = id;
    } else if g.edit_focus_id == id {
        ui::edit_unfocus(g.ctx);
        g.edit_focus_id = 0;
    }
    ui::layout_space_push(g.ctx, r);
    let _ = ui::style_push_font(g.ctx, g.fonts.body);
    let res = ui::edit_string(g.ctx, ui::EDIT_FIELD | ui::EDIT_SIG_ENTER, text, ui::FILTER_DEFAULT);
    let _ = ui::style_pop_font(g.ctx);
    if (res & ui::EDIT_ACTIVE) != 0 {
        g.focus_id = id;
        g.focus_order = order;
        g.focus_seek = 0;
        g.focus_rect = r;
        g.has_focus = true;
    }
    return res;
}

// Whether an edit result says the field is being edited.
fn field_active(res: i64) -> bool {
    return (res & ui::EDIT_ACTIVE) != 0;
}

// Whether the user confirmed the field with Enter this frame.
fn field_entered(res: i64) -> bool {
    return (res & ui::EDIT_COMMITTED) != 0;
}

// ---------------------------------------------------------------------------
// Scrollable region
// ---------------------------------------------------------------------------
//
// A viewport with a vertical scrollbar and wheel support. Call scroll_begin
// with the current offset, lay content out from scroll_col(sc, gap) (or from
// sc.y0), then call scroll_end to draw the scrollbar and restore the clip.
//
//   var off: f32 = 0.0;
//   let sc = gui::scroll_begin(g, view, content_h, off);
//   var c = gui::scroll_col(sc, 6.0);
//   // ... rows from gui::row(c, h) ...
//   gui::scroll_end(g, sc, off);

let SCROLL_STEP: f32 = 24.0;   // logical units per mouse-wheel line

struct Scroll {
    view: ui::Rect,
    content_h: f32,
    offset: f32,
    y0: f32,
    max_offset: f32,
    track: ui::Rect,
    bar_w: f32,
}

// Starts a clipped viewport. Wheel events over view change offset, clamped
// to 0..content_h-view.h. Returns the Scroll descriptor for layout.
fn scroll_begin(g: Gui&, view: ui::Rect, content_h: f32, offset: f32&) -> Scroll {
    let max_off: f32 = max(content_h - view.h, 0.0);
    let zero: f32 = 0.0;
    if hit(g, view) && g.wheel != 0.0 {
        offset = clamp(offset - g.wheel * SCROLL_STEP, zero, max_off);
    } else {
        offset = clamp(offset, zero, max_off);
    }
    let bar_w = 8.0;
    let track = ui::rect(view.x + view.w - bar_w - 2.0, view.y + 2.0, bar_w, view.h - 4.0);
    push_clip(g, view);
    return Scroll {
        view: view,
        content_h: content_h,
        offset: offset,
        y0: view.y - offset,
        max_offset: max_off,
        track: track,
        bar_w: bar_w,
    };
}

// A vertical cursor inside the scrolled content (its rows start at sc.y0).
fn scroll_col(sc: Scroll, gap: f32) -> Col {
    return col(sc.view.x, sc.y0, sc.view.w - sc.bar_w - 8.0, gap);
}

// Draws the scrollbar (when content exceeds the viewport) and restores the
// scissor. The thumb can be dragged to change offset.
fn scroll_end(g: Gui&, sc: Scroll, offset: f32&) {
    if sc.max_offset > 0.0 {
        let id = new_id(g);
        let t = g.theme;
        ui::fill_rect(g.ctx, sc.track, 4.0, alpha(t.subtle, 0.20));
        var bar_h: f32 = sc.track.h * (sc.view.h / sc.content_h);
        if bar_h < 24.0 { bar_h = 24.0; }
        if bar_h > sc.track.h { bar_h = sc.track.h; }
        let bar_y = sc.track.y + (sc.track.h - bar_h) * (sc.offset / sc.max_offset);
        let bar = ui::rect(sc.track.x, bar_y, sc.track.w, bar_h);
        let inside = hit(g, bar);
        if g.mouse_pressed && inside && g.active_id == 0 { g.active_id = id; }
        let active = g.active_id == id;
        let hov = inside && (g.active_id == 0 || active);
        let down = active && g.mouse_down;
        var col = alpha(t.subtle, 0.55);
        if down { col = t.accent; }
        else if hov { col = alpha(t.subtle, 0.85); }
        ui::fill_rect(g.ctx, bar, 4.0, col);
        if down && sc.track.h > bar_h {
            let ratio = clamp((g.mouse_y - sc.track.y - bar_h * 0.5) / (sc.track.h - bar_h), 0.0, 1.0);
            offset = ratio * sc.max_offset;
        }
        if g.mouse_released && active { g.active_id = 0; }
    }
    pop_clip(g);
}

// ---------------------------------------------------------------------------
// Context menu (right-click)
// ---------------------------------------------------------------------------
//
// Call at the end of the frame, after normal widgets and scroll areas, so
// the menu is drawn above everything else. A right-click inside target opens
// the menu at the pointer; a left-click on an item returns its index, and
// Escape or a click outside closes it.

fn context_menu(g: Gui&, target: ui::Rect, labels: const u8[:][:], open: bool&) -> i64 {
    let _, _, rclick = interact_right(g, target);
    if rclick {
        open = true;
        g.menu_x = g.mouse_x;
        g.menu_y = g.mouse_y;
    }
    if !open { return -1; }
    if g.escape {
        open = false;
        g.escape = false;
        return -1;
    }
    let n = labels.len;
    if n == 0 { open = false; return -1; }
    var mw: f32 = 0.0;
    for i in 0..n { mw = max(mw, ui::text_width(g.fonts.body, labels[i])); }
    let w = mw + 28.0;
    let h = (n as f32) * 30.0 + 8.0;
    let x = clamp(g.menu_x, 4.0, max(g.width - w - 4.0, 4.0));
    let y = clamp(g.menu_y, 4.0, max(g.height - h - 4.0, 4.0));
    let panel = ui::rect(x, y, w, h);
    card(g, panel, CardTone.Elevated);
    var sel: i64 = -1;
    for i in 0..n {
        let ir = ui::rect(x + 4.0, y + 4.0 + i * 30.0, w - 8.0, 28.0);
        let hov, down, ck = interact(g, ir);
        if hov || down { ui::fill_rect(g.ctx, ir, 5.0, alpha(g.theme.accent, 0.14)); }
        text(g, ui::rect(ir.x + 8.0, ir.y, ir.w - 8.0, ir.h), labels[i], g.fonts.body, g.theme.text, Align.Left);
        if ck { sel = i; open = false; }
    }
    if g.mouse_pressed && !hit(g, panel) && !hit(g, target) { open = false; }
    return sel;
}

// ---------------------------------------------------------------------------
// Example launcher helpers
// ---------------------------------------------------------------------------
//
// Shared by examples/*.goose so each one is mostly UI code. Flags:
//
//   --headless    render offscreen at 2x and save a PNG (frames defaults to 3)
//   --frames N    quit after N frames; -1 (the default) runs until closed
//   --light       use the light theme instead of the dark one
//   --shot NAME   screenshot file name for --headless (default: the example)

struct AppOptions {
    headless: bool,
    dark: bool,
    frames: i64,
    shot: u8[..64],
}

fn parse_options(default_shot: const u8[:]) -> AppOptions {
    var o = AppOptions { headless: false, dark: true, frames: -1, shot: [] };
    o.shot.append(default_shot);
    let argv = args();
    var i: i64 = 1;
    while i < argv.len {
        if argv[i] == "--headless" {
            o.headless = true;
            i += 1;
        } else if argv[i] == "--light" {
            o.dark = false;
            i += 1;
        } else if argv[i] == "--frames" && i + 1 < argv.len {
            let n, ok = parse_int(argv[i + 1]);
            if ok { o.frames = n; }
            i += 2;
        } else if argv[i] == "--shot" && i + 1 < argv.len {
            o.shot.clear();
            o.shot.append(argv[i + 1]);
            i += 2;
        } else {
            i += 1;
        }
    }
    if o.headless && o.frames < 0 { o.frames = 3; }
    return o;
}

// The theme an example should start with (dark unless --light was passed).
fn theme_for(opt: AppOptions) -> Theme {
    if opt.dark { return theme_dark(); }
    return theme_light();
}

// Opens the window, or an offscreen screen at 2x when opt.headless.
// Returns ok and the ui scale to pass to create(). Pair with finish().
fn open_screen(title: const u8[:], w: f32, h: f32, opt: AppOptions) -> bool, f32 {
    if opt.headless {
        if !gfx::open_headless((w * 2.0) as i64, (h * 2.0) as i64) { return false, 0.0; }
        return true, 2.0;
    }
    if !gfx::open(title, w as i64, h as i64) { return false, 0.0; }
    return true, gfx::display_scale();
}

// Saves opt.shot and prints a line when running headless; a no-op in a window.
fn finish(opt: AppOptions, drawn: i64) {
    if opt.headless {
        let saved = gfx::screenshot(opt.shot[..]);
        print(opt.shot[..], ": ", drawn, " frames, saved=", saved, "\n");
    }
}
