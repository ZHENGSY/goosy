// showcase_en — English full-capability showcase.
//
// One screen exercising the whole gui kit: theme switching, 4 card tones,
// 4x3 buttons, 6 badge tones, key caps, text input, segments, both tab
// variants, checkbox, radio, both switch sizes, slider, progress bar, status
// meter, 4 callout tones, toast, empty state, text alignment, dividers,
// palette, clipping, custom drawing, right-click context menu, wheel scrolling
// and keyboard focus traversal, with live widget state on the right.
//
//   goosy run examples/showcase_en.goose                       real window
//   goosy run examples/showcase_en.goose -- --headless        saves showcase-en.png
//   goosy run examples/showcase_en.goose -- --headless --light
import std;
import gfx;
import ui;
import gui from "..";

let W: f32 = 1200.0;
let H: f32 = 1520.0;

struct App {
    dark: bool,
    clicks: i64,
    name: u8[..64],
    mode: i64,
    tab: i64,
    filter: i64,
    check_a: bool,
    check_b: bool,
    quality: i64,
    auto_save: bool,
    data_saver: bool,
    slider: f32,
    toast_tone: gui::Tone,
    toast_msg: u8[..64],
    toast_until: f64,
    scroll_off: f32,
    menu_open: bool,
    menu_sel: u8[..32],
}

fn app_new(dark: bool) -> App {
    var a = App {
        dark: dark,
        clicks: 0,
        name: [],
        mode: 1,
        tab: 0,
        filter: 0,
        check_a: true,
        check_b: false,
        quality: 1,
        auto_save: true,
        data_saver: false,
        slider: 65.0,
        toast_tone: gui::Tone.Info,
        toast_msg: [],
        toast_until: 0.0,
        scroll_off: 0.0,
        menu_open: false,
        menu_sel: [],
    };
    a.name.append("Editable text - try typing here");
    return a;
}

fn flash(app: App&, tone: gui::Tone, msg: const u8[:]) {
    app.toast_tone = tone;
    app.toast_msg.clear();
    app.toast_msg.append(msg);
    app.toast_until = gfx::time() + 4.0;
}

fn row_label(g: gui::Gui&, c: gui::Col&, label: const u8[:], h: f32) -> ui::Rect {
    let r = gui::row(c, h);
    gui::caption(g, gui::rect(r.x, r.y, 116.0, r.h), label, g.theme.muted);
    return gui::rect(r.x + 122.0, r.y, r.w - 122.0, r.h);
}

fn draw_buttons(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Buttons", "4 kinds x 3 sizes · auto width", gui::CardTone.Default);
    var c = gui::col_in(cr, 8.0);
    let kinds: const u8[:][4] = ["Primary", "Secondary", "Ghost", "Danger"];
    let ks: gui::ButtonKind[4] = [
        gui::ButtonKind.Primary, gui::ButtonKind.Secondary,
        gui::ButtonKind.Ghost, gui::ButtonKind.Danger,
    ];
    let sizes: gui::ButtonSize[3] = [gui::ButtonSize.Sm, gui::ButtonSize.Md, gui::ButtonSize.Lg];
    for si in 0..3 {
        let m = gui::button_metrics(sizes[si]);
        let rr = gui::row(c, m.h);
        for ki in 0..4 {
            let x = rr.x + ki * 87.0;
            if gui::button_sized(g, gui::rect(x, rr.y, 80.0, m.h), kinds[ki], ks[ki], sizes[si]) {
                app.clicks += 1;
            }
        }
    }
    let rr = gui::row(c, 32.0);
    var x = rr.x;
    let b1 = gui::button_at(g, x, rr.y, "OK", gui::ButtonKind.Primary, gui::ButtonSize.Md);
    x = b1.x + b1.w + 8.0;
    let b2 = gui::button_at(g, x, rr.y, "Cancel", gui::ButtonKind.Secondary, gui::ButtonSize.Md);
    x = b2.x + b2.w + 8.0;
    let b3 = gui::button_at(g, x, rr.y, "Delete", gui::ButtonKind.Danger, gui::ButtonSize.Md);
    if gui::button(g, gui::rect(x + b3.w + 8.0, rr.y, rr.x + rr.w - (x + b3.w + 8.0), rr.h),
                   "Show toast", gui::ButtonKind.Ghost) {
        app.clicks += 1;
        flash(app, gui::Tone.Ok, "Done - this is a one-line toast");
    }
}

fn draw_badges(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Badges & Keys", "BadgeTone x 6 · kbd", gui::CardTone.Outlined);
    var c = gui::col_in(cr, 6.0);
    let names: const u8[:][6] = ["Neutral", "Accent", "Ok", "Warn", "Danger", "Link"];
    let tones: gui::BadgeTone[6] = [
        gui::BadgeTone.Neutral, gui::BadgeTone.Accent, gui::BadgeTone.Ok,
        gui::BadgeTone.Warn, gui::BadgeTone.Danger, gui::BadgeTone.Link,
    ];
    let r1 = gui::row(c, 20.0);
    var x = r1.x;
    for i in 0..3 { x += gui::badge(g, x, r1.y, names[i], tones[i]) + 8.0; }
    let r2 = gui::row(c, 18.0);
    x = r2.x;
    for i in 3..6 { x += gui::badge(g, x, r2.y, names[i], tones[i]) + 8.0; }
    let r3 = gui::row(c, 20.0);
    gui::caption(g, gui::rect(r3.x, r3.y, 48.0, r3.h), "Keys", g.theme.muted);
    x = r3.x + 56.0;
    let keys: const u8[:][4] = ["Ctrl", "Shift", "Enter", "Esc"];
    for i in 0..4 { x += gui::kbd(g, x, r3.y, keys[i]) + 6.0; }
}

fn draw_inputs(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Input & Tabs", "field · segments · tabs", gui::CardTone.Subtle);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 16.0);
    gui::section_heading(g, r1, "Single-line text field (field)");
    let r2 = gui::row(c, 34.0);
    let _ = gui::field(g, r2, app.name);

    let r3 = gui::row(c, 14.0);
    gui::section_heading(g, r3, "Segmented control (segments)");
    let modes: const u8[:][3] = ["Fast", "Balanced", "Exact"];
    let r4 = gui::row(c, 30.0);
    let m = gui::segments(g, gui::rect(r4.x, r4.y, 260.0, r4.h), modes[..], app.mode);
    if m >= 0 { app.mode = m; }

    let r5 = gui::row(c, 16.0);
    gui::section_heading(g, r5, "Tabs (Pill / Underline)");
    let tabs1: const u8[:][3] = ["Overview", "Details", "Logs"];
    let r6 = gui::row(c, 32.0);
    let t1 = gui::tabs(g, gui::rect(r6.x, r6.y, 260.0, r6.h), tabs1[..], app.tab, gui::TabVariant.Pill);
    if t1 >= 0 { app.tab = t1; }
    let tabs2: const u8[:][3] = ["All", "Active", "Done"];
    let r7 = gui::row(c, 32.0);
    let t2 = gui::tabs(g, gui::rect(r7.x, r7.y, 260.0, r7.h), tabs2[..], app.filter, gui::TabVariant.Underline);
    if t2 >= 0 { app.filter = t2; }
}

fn draw_callouts(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Callouts", "callout x 4 tones", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Info, "Info", "Immediate mode: widgets are declared each frame; no retained tree.");
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Ok, "Ok", "All state lives in the caller's own structs.");
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Warn, "Warn", "Default glyphs cover GB2312 level 1 hanzi.");
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Danger, "Danger", "Press Show toast above to trigger a toast.");
}

fn draw_selectors(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Selectors", "checkbox · radio · switch", gui::CardTone.Elevated);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 16.0);
    gui::section_heading(g, r1, "Checkboxes");
    let r2 = gui::row(c, 28.0);
    if gui::checkbox(g, r2, "Enable object storage", app.check_a) { app.check_a = !app.check_a; }
    let r3 = gui::row(c, 28.0);
    if gui::checkbox(g, r3, "Show hidden files", app.check_b) { app.check_b = !app.check_b; }

    let r4 = gui::row(c, 16.0);
    gui::section_heading(g, r4, "Radio group");
    let qs: const u8[:][3] = ["Low", "Med", "High"];
    let r5 = gui::row(c, 28.0);
    for i in 0..3 {
        let rx = r5.x + i * 108.0;
        if gui::radio(g, gui::rect(rx, r5.y, 100.0, r5.h), qs[i], app.quality == i) { app.quality = i; }
    }

    let r6 = gui::row(c, 16.0);
    gui::section_heading(g, r6, "Switches (Regular / Compact)");
    let r7 = gui::row(c, 42.0);
    if gui::switch(g, r7, "Auto-save", app.auto_save) { app.auto_save = !app.auto_save; }
    let r8 = gui::row(c, 42.0);
    if gui::switch_sized(g, r8, "Data saver", app.data_saver, gui::SwitchSize.Compact) {
        app.data_saver = !app.data_saver;
    }
}

fn draw_progress(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Progress & Slider", "progress_bar · meter · slider", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 16.0);
    gui::section_heading(g, r1, "Progress bar (progress_bar)");
    let v = app.slider / 100.0;
    let r2 = gui::row(c, 16.0);
    gui::text(g, r2, str("Progress ", (v * 100.0) as! i64, "%"), g.fonts.small, g.theme.text, gui::Align.Left);
    let r3 = gui::row(c, 8.0);
    gui::progress_bar(g, r3, v);

    let r4 = gui::row(c, 16.0);
    gui::section_heading(g, r4, "Status meter (warn 0.5 / danger 0.8)");
    let vals: f32[3] = [0.25, 0.65, 0.92];
    let names: const u8[:][3] = ["Ok 25%", "Warn 65%", "Danger 92%"];
    for i in 0..3 {
        let rr = gui::row(c, 16.0);
        gui::caption(g, gui::rect(rr.x, rr.y, 80.0, rr.h), names[i], g.theme.muted);
        gui::meter(g, gui::rect(rr.x + 86.0, rr.y + 5.0, rr.w - 86.0, 6.0), vals[i], 0.5, 0.8);
    }

    let r5 = gui::row(c, 16.0);
    gui::section_heading(g, r5, "Slider (step 5)");
    let r6 = gui::row(c, 24.0);
    app.slider = gui::slider(g, gui::rect(r6.x, r6.y, r6.w - 48.0, r6.h), app.slider, 0.0, 100.0, 5.0);
    let sv = app.slider as! i64;
    gui::text(g, gui::rect(r6.x + r6.w - 44.0, r6.y, 44.0, r6.h), str(sv), g.fonts.body, g.theme.text, gui::Align.Right);
}

fn draw_typography(g: gui::Gui&, r: ui::Rect) {
    let t = g.theme;
    let cr = gui::card_titled(g, r, "Type & Palette", "heading · caption · align · divider", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 20.0);
    gui::heading(g, r1, "Heading 15pt · heading");
    let r2 = gui::row(c, 18.0);
    gui::label(g, r2, "Body 13pt · label / label_muted");
    let r3 = gui::row(c, 14.0);
    gui::caption(g, r3, "Caption 11.5pt · caption / section_heading", t.muted);
    let r4 = gui::row(c, 18.0);
    gui::text(g, gui::rect(r4.x, r4.y, 110.0, r4.h), "Left", g.fonts.small, t.text, gui::Align.Left);
    gui::text(g, gui::rect(r4.x + 115.0, r4.y, 110.0, r4.h), "Center", g.fonts.small, t.text, gui::Align.Center);
    gui::text(g, gui::rect(r4.x + 231.0, r4.y, r4.w - 231.0, r4.h), "Right", g.fonts.small, t.text, gui::Align.Right);
    let r5 = gui::row(c, 8.0);
    gui::divider_h(g, r5.x, r5.y + 4.0, r5.w);

    let r6 = gui::row(c, 16.0);
    gui::section_heading(g, r6, "Active theme palette (hex / alpha / over)");
    let names: const u8[:][8] = ["bg", "surface", "border", "text", "muted", "accent", "ok", "danger"];
    let cols: ui::Color[8] = [t.bg, t.surface, t.border, t.text, t.muted, t.accent, t.ok, t.danger];
    let sy = c.cur;
    for i in 0..8 {
        let col = i % 4;
        let line = i / 4;
        let sx = c.x + col * 86.0;
        let yy = sy + line * 42.0;
        let sw = gui::rect(sx, yy, 78.0, 22.0);
        ui::fill_rect(g.ctx, sw, 4.0, cols[i]);
        ui::stroke_rect(g.ctx, sw, 4.0, 1.0, gui::alpha(t.subtle, 0.30));
        gui::caption(g, gui::rect(sx, yy + 24.0, 78.0, 14.0), names[i], t.subtle);
    }
    gui::skip_row(c, 88.0);
}

fn draw_feedback(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Toast & Empty", "toast · empty_state", gui::CardTone.Default);
    var c = gui::col_in(cr, 8.0);
    let r1 = gui::row(c, 30.0);
    if gfx::time() < app.toast_until {
        gui::toast(g, r1, app.toast_tone, app.toast_msg[..]);
    } else {
        gui::toast(g, r1, gui::Tone.Info, "Press Show toast to display a toast");
    }
    let r2 = gui::row(c, 66.0);
    gui::card(g, r2, gui::CardTone.Outlined);
    gui::empty_state(g, r2, "No data", "empty_state placeholder for empty lists");
    let r3 = gui::row(c, 14.0);
    gui::divider_v(g, r3.x + 10.0, r3.y, r3.h);
    gui::caption(g, gui::rect(r3.x + 20.0, r3.y, r3.w - 20.0, r3.h), "divider_v · vertical divider", g.theme.subtle);
}

fn draw_live(app: App&, g: gui::Gui&, r: ui::Rect) {
    let t = g.theme;
    let cr = gui::card_titled(g, r, "Live State", "driven by widget return values", gui::CardTone.Elevated);
    var c = gui::col_in(cr, 4.0);
    let rr = row_label(g, c, "Theme", 24.0);
    if app.dark { gui::label_color(g, rr, "Dark · theme_dark()", t.info); }
    else { gui::label_color(g, rr, "Light · theme_light()", t.accent_text); }
    let rr = row_label(g, c, "Clicks", 24.0);
    gui::label(g, rr, str(app.clicks, " clicks"));
    let rr = row_label(g, c, "Input", 24.0);
    gui::caption(g, rr, app.name[..], t.text);

    let rr = gui::row(c, 8.0);
    gui::divider_h(g, rr.x, rr.y + 3.0, rr.w);

    let modes: const u8[:][3] = ["Fast", "Balanced", "Exact"];
    let tabs1: const u8[:][3] = ["Overview", "Details", "Logs"];
    let tabs2: const u8[:][3] = ["All", "Active", "Done"];
    let rr = row_label(g, c, "Mode / Tabs", 24.0);
    gui::label(g, rr, str(modes[app.mode], " · ", tabs1[app.tab], " · ", tabs2[app.filter]));
    let rr = row_label(g, c, "Checks", 24.0);
    gui::label(g, rr, str(if app.check_a { "Storage on" } else { "Storage off" },
                          " · ", if app.check_b { "Hidden on" } else { "Hidden off" }));
    let qs: const u8[:][3] = ["Low", "Med", "High"];
    let rr = row_label(g, c, "Quality", 24.0);
    gui::label(g, rr, qs[app.quality]);
    let rr = row_label(g, c, "Switches", 24.0);
    gui::label(g, rr, str(if app.auto_save { "Auto-save on" } else { "Auto-save off" },
                          " · ", if app.data_saver { "Saver on" } else { "Saver off" }));
    let rr = row_label(g, c, "Slider", 24.0);
    gui::label(g, rr, str(app.slider as! i64, " / 100"));
    let rr = row_label(g, c, "Layout", 24.0);
    gui::caption(g, rr, "Col: col_in / row / skip_row / set_col", t.text);

    let rr = gui::row(c, 8.0);
    gui::divider_h(g, rr.x, rr.y + 3.0, rr.w);

    let rr = gui::row(c, 16.0);
    gui::section_heading(g, rr, "Clipped region (push_clip / pop_clip)");
    let clip = gui::row(c, 28.0);
    gui::card(g, clip, gui::CardTone.Subtle);
    gui::push_clip(g, gui::inset(clip, 4.0, 2.0));
    gui::text(g, gui::rect(clip.x + 8.0, clip.y, 600.0, clip.h),
              "Text past the card boundary is clipped and never overlaps neighbours; push_clip / pop_clip can be nested, and this line keeps going to show the clip works",
              g.fonts.small, t.text, gui::Align.Left);
    gui::pop_clip(g);
}

fn draw_card_tones(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Four Card Tones", "CardTone", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let tones: gui::CardTone[4] = [
        gui::CardTone.Default, gui::CardTone.Elevated,
        gui::CardTone.Outlined, gui::CardTone.Subtle,
    ];
    let names: const u8[:][4] = ["Default · surface + border", "Elevated · lifted surface",
                                 "Outlined · transparent + border", "Subtle · border fill"];
    for i in 0..4 {
        let rr = gui::row(c, 38.0);
        gui::card(g, rr, tones[i]);
        gui::caption(g, gui::inset(rr, 12.0, 0.0), names[i], g.theme.muted);
    }
}

fn draw_custom(g: gui::Gui&, r: ui::Rect) {
    let t = g.theme;
    let cr = gui::card_titled(g, r, "Custom Drawing", "ui::fill_rect / stroke_rect / stroke_line / fill_circle / draw_text", gui::CardTone.Outlined);
    var c = gui::col_in(cr, 8.0);
    let rr = gui::row(c, 110.0);
    gui::card(g, rr, gui::CardTone.Subtle);
    // A small colour wheel and swatches drawn directly through ui primitives.
    let cx = rr.x + 62.0;
    let cy = rr.y + rr.h * 0.5;
    let ring = gui::rect(cx - 38.0, cy - 38.0, 76.0, 76.0);
    ui::fill_circle(g.ctx, ring, gui::alpha(t.accent, 0.14));
    ui::stroke_circle(g.ctx, ring, 2.0, t.accent);
    ui::fill_circle(g.ctx, gui::rect(cx - 22.0, cy - 22.0, 44.0, 44.0), gui::over(t.surface, t.ok, 0.25));
    ui::stroke_line(g.ctx, cx - 52.0, cy, cx - 40.0, cy, 1.5, t.muted);
    ui::stroke_line(g.ctx, cx + 40.0, cy, cx + 52.0, cy, 1.5, t.muted);
    ui::stroke_line(g.ctx, cx, cy - 52.0, cx, cy - 40.0, 1.5, t.muted);
    ui::stroke_line(g.ctx, cx, cy + 40.0, cx, cy + 52.0, 1.5, t.muted);
    gui::text(g, gui::rect(cx - 30.0, cy - 12.0, 60.0, 24.0), "ui", g.fonts.body, t.text, gui::Align.Center);
    let sx = rr.x + 132.0;
    gui::caption(g, gui::rect(sx, rr.y + 16.0, rr.w - 144.0, 20.0),
                 "Widgets are built from ui primitives and Col.", t.text);
    gui::caption(g, gui::rect(sx, rr.y + 40.0, rr.w - 144.0, 20.0),
                 "Call ui::fill_rect directly for custom shapes.", t.muted);
    gui::caption(g, gui::rect(sx, rr.y + 66.0, rr.w - 144.0, 20.0),
                 "Coordinates are logical; scale is for gfx.", t.subtle);
    let rr = gui::row(c, 24.0);
    gui::caption(g, rr, "gfx::begin_screen + ui::render 由 gui::begin / gui::end 封装", t.subtle);
}

fn draw_run_hints(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Run & Test", "shared parse_options helper", gui::CardTone.Subtle);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 18.0);
    let args: const u8[:][4] = ["--headless", "--light", "--frames N", "--shot NAME"];
    var x = r1.x;
    for i in 0..4 { x += gui::kbd(g, x, r1.y, args[i]) + 6.0; }
    let r2 = gui::row(c, 18.0);
    gui::caption(g, r2, "Headless mode renders 2x PNGs for tests and docs.", g.theme.muted);
}

fn draw_font_info(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "Font & Scale", "create_with_font · set_scale", gui::CardTone.Outlined);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 18.0);
    gui::caption(g, r1, "Default Arial Unicode.ttf · 4 sizes 11.5 / 13 / 15 / 21", g.theme.text);
    let r2 = gui::row(c, 18.0);
    gui::caption(g, r2, "GB2312 level 1: 3755 hanzi + punctuation · custom ranges", g.theme.muted);
}

fn menu_target() -> ui::Rect {
    return gui::rect(427.0, 1328.0, 345.0, 112.0);
}

fn draw_interaction(app: App&, g: gui::Gui&, x1: f32, x2: f32, x3: f32, cw: f32) {
    let t = g.theme;
    let y = 1254.0;
    let h = 202.0;

    // 1. Wheel + scrollable region
    let cr1 = gui::card_titled(g, gui::rect(x1, y, cw, h), "Wheel & Scroll",
                               "scroll_begin / scroll_col / scroll_end", gui::CardTone.Default);
    let view = gui::rect(cr1.x, cr1.y, cr1.w, 108.0);
    gui::card(g, view, gui::CardTone.Subtle);
    let sc = gui::scroll_begin(g, view, 8.0 * 26.0, app.scroll_off);
    var c = gui::scroll_col(sc, 0.0);
    let rows: const u8[:][8] = ["Scroll row 01", "Scroll row 02", "Scroll row 03", "Scroll row 04",
                                 "Scroll row 05", "Scroll row 06", "Scroll row 07", "Scroll row 08"];
    for i in 0..8 {
        let rr = gui::row(c, 26.0);
        gui::label(g, gui::rect(rr.x + 10.0, rr.y, rr.w - 14.0, rr.h), rows[i]);
        gui::divider_h(g, rr.x, rr.y + rr.h - 1.0, rr.w);
    }
    gui::scroll_end(g, sc, app.scroll_off);
    gui::caption(g, gui::rect(cr1.x, cr1.y + 114.0, cr1.w, 18.0),
                 "Hover and scroll · drag the thumb · 24pt step", t.muted);

    // 2. Right-click context menu
    let cr2 = gui::card_titled(g, gui::rect(x2, y, cw, h), "Context Menu",
                               "context_menu / right_click", gui::CardTone.Default);
    let target = menu_target();
    gui::card(g, target, gui::CardTone.Subtle);
    gui::caption(g, gui::rect(target.x + 12.0, target.y + 16.0, target.w - 24.0, 20.0),
                 "Right-click inside this area", t.text);
    gui::caption(g, gui::rect(target.x + 12.0, target.y + 44.0, target.w - 24.0, 20.0),
                 "Left-click an item or press Esc to close", t.muted);
    if app.menu_sel.len > 0 {
        gui::caption(g, gui::rect(target.x + 12.0, target.y + 76.0, target.w - 24.0, 20.0),
                     str("Last choice: ", app.menu_sel[..]), t.accent_text);
    }

    // 3. Keyboard focus traversal
    let cr3 = gui::card_titled(g, gui::rect(x3, y, cw, h), "Keyboard Focus",
                               "Tab / Shift+Tab / Return / Space / Escape", gui::CardTone.Default);
    var c3 = gui::col_in(cr3, 8.0);
    let r1 = gui::row(c3, 20.0);
    var kx = r1.x;
    let keys1: const u8[:][3] = ["Tab", "Shift+Tab", "Return"];
    for i in 0..3 { kx += gui::kbd(g, kx, r1.y, keys1[i]) + 6.0; }
    let r2 = gui::row(c3, 20.0);
    var kx2 = r2.x;
    let keys2: const u8[:][3] = ["Space", "Escape", "Left / Right"];
    for i in 0..3 { kx2 += gui::kbd(g, kx2, r2.y, keys2[i]) + 6.0; }
    let r3 = gui::row(c3, 20.0);
    gui::caption(g, r3, "Tab cycles all widgets; the accent ring is drawn by end()", t.muted);
    let r4 = gui::row(c3, 20.0);
    gui::caption(g, r4, "Return/Space activates; fields and sliders take arrow keys", t.muted);
}

fn draw_app(app: App&, g: gui::Gui&) {
    var t = g.theme;
    let m: f32 = 24.0;

    // --- header -----------------------------------------------------------
    gui::text(g, gui::rect(m, 14.0, 520.0, 32.0), "gui · Component Showcase", g.fonts.large, t.text, gui::Align.Left);
    gui::caption(g, gui::rect(m, 48.0, 760.0, 18.0),
                 "Immediate-mode GUI kit for Goose / Goosy · modeled on Blood ui.kit · every widget and interaction in one view",
                 t.muted);
    var bx = W - m;
    let dark_label: const u8[:] = if app.dark { "Dark theme" } else { "Light theme" };
    let bw = gui::badge_width(g, dark_label);
    bx -= bw;
    let _ = gui::badge(g, bx, 22.0, dark_label, gui::BadgeTone.Accent);
    bx -= 8.0;
    let b2w = 88.0;
    bx -= b2w;
    if gui::button(g, gui::rect(bx, 20.0, b2w, 30.0), "Toggle", gui::ButtonKind.Secondary) {
        app.dark = !app.dark;
        gui::set_theme(g, if app.dark { gui::theme_dark() } else { gui::theme_light() });
        t = g.theme;
        app.clicks += 1;
    }
    bx -= 8.0;
    let b3 = "Immediate";
    bx -= gui::badge_width(g, b3);
    let _ = gui::badge(g, bx, 22.0, b3, gui::BadgeTone.Neutral);
    gui::divider_h(g, m, 76.0, W - 2.0 * m);

    // --- three columns ----------------------------------------------------
    let cw: f32 = 373.0;
    let x1: f32 = 24.0;
    let x2: f32 = 413.0;
    let x3: f32 = 802.0;

    draw_buttons(app, g, gui::rect(x1, 92.0, cw, 232.0));
    draw_badges(g, gui::rect(x1, 334.0, cw, 180.0));
    draw_inputs(app, g, gui::rect(x1, 524.0, cw, 286.0));
    draw_callouts(g, gui::rect(x1, 820.0, cw, 290.0));
    draw_run_hints(g, gui::rect(x1, 1120.0, cw, 120.0));

    draw_selectors(app, g, gui::rect(x2, 92.0, cw, 340.0));
    draw_progress(app, g, gui::rect(x2, 442.0, cw, 256.0));
    draw_typography(g, gui::rect(x2, 708.0, cw, 298.0));
    draw_feedback(app, g, gui::rect(x2, 1016.0, cw, 224.0));

    draw_live(app, g, gui::rect(x3, 92.0, cw, 470.0));
    draw_card_tones(g, gui::rect(x3, 572.0, cw, 240.0));
    draw_custom(g, gui::rect(x3, 822.0, cw, 288.0));
    draw_font_info(g, gui::rect(x3, 1120.0, cw, 120.0));

    draw_interaction(app, g, x1, x2, x3, cw);
    let menu_labels: const u8[:][3] = ["Copy", "Paste", "Delete"];
    let picked = gui::context_menu(g, menu_target(), menu_labels[..], app.menu_open);
    if picked >= 0 {
        app.menu_sel.clear();
        app.menu_sel.append(menu_labels[picked]);
    }

    // --- footer -----------------------------------------------------------
    gui::divider_h(g, m, 1474.0, W - 2.0 * m);
    gui::caption(g, gui::rect(m, 1486.0, 760.0, 22.0),
                 "goosy run examples/showcase_en.goose -- --headless [--light] · all widgets are immediate mode, no retained tree",
                 t.subtle);
    let foot = "Goosy / Goose";
    let fw = gui::badge_width(g, foot);
    let _ = gui::badge(g, W - m - fw, 1488.0, foot, gui::BadgeTone.Link);
}

fn main() {
    let opt = gui::parse_options("showcase-en.png");
    let ok, scale = gui::open_screen("gui · Component Showcase", W, H, opt);
    guard ok else { write_stderr("showcase_en: cannot open screen\n"); return; }
    defer gfx::close();

    var g = gui::create(W, H, scale, gui::theme_for(opt));
    defer gui::destroy(g);
    var app = app_new(opt.dark);
    var drawn: i64 = 0;
    while gui::begin(g) {
        draw_app(app, g);
        gui::end(g);
        drawn += 1;
        if opt.frames > 0 && drawn >= opt.frames { break; }
    }
    gui::finish(opt, drawn);
}
