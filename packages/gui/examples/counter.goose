// counter — the smallest gui app: a count and two buttons, in the shape of
// the "A first app" example in Blood's ui README.
//
//   goosy run examples/counter.goose                  real window
//   goosy run examples/counter.goose -- --headless    saves counter.png at 2x
//
// State is one plain struct; draw_app reads it and mutates it when a widget
// reports a click. That is the whole model: no retained tree, no callbacks.
import std;
import os;
import gfx;
import ui;
import gui from "..";

let W: f32 = 360.0;
let H: f32 = 200.0;

struct App {
    count: i64,
}

fn draw_app(app: App&, g: gui::Gui&) {
    let t = g.theme;

    // Title and one muted line, like the header of a small dialog.
    gui::text(g, gui::rect(24.0, 24.0, W - 48.0, 32.0), str("点击了 ", app.count, " 次"), g.fonts.large, t.text, gui::Align.Left);
    gui::text(g, gui::rect(24.0, 62.0, W - 48.0, 18.0), "gui 包的最小示例 · 参照 Blood ui 的第一个应用", g.fonts.small, t.muted, gui::Align.Left);

    // Two buttons side by side; the result of the call is the click event.
    if gui::button(g, gui::rect(24.0, 108.0, 146.0, 32.0), "加一", gui::ButtonKind.Primary) {
        app.count += 1;
    }
    if gui::button(g, gui::rect(190.0, 108.0, 146.0, 32.0), "清零", gui::ButtonKind.Secondary) {
        app.count = 0;
    }

    gui::caption(g, gui::rect(24.0, 156.0, W - 48.0, 16.0), str("当前计数：", app.count), t.subtle);
}

fn main() {
    let opt = gui::parse_options("counter.png");
    let ok, scale = gui::open_screen("Counter", W, H, opt);
    guard ok else { write_stderr("counter: cannot open screen\n"); return; }
    defer gfx::close();

    var g = gui::create(W, H, scale, gui::theme_for(opt));
    defer gui::destroy(g);

    var app = App { count: 0 };
    var drawn: i64 = 0;
    while gui::begin(g) {
        draw_app(app, g);
        gui::end(g);
        drawn += 1;
        if opt.frames > 0 && drawn >= opt.frames { break; }
    }
    gui::finish(opt, drawn);
}
