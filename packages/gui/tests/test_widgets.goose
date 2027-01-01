// Widget geometry and interaction checks beyond the basic smoke test in
// test_gui.goose: tabs, radio, compact switch, slider snapping, auto-sized
// buttons, card geometry, theme and scale switching.
//
//   goosy run tests/test_widgets.goose
//
// Prints "PASS" or the failing checks, and saves tests/test_widgets.png.
import std;
import gfx;
import ui;
import gui from "..";

let SCALE: f32 = 2.0;
let W: f32 = 480.0;
let H: f32 = 400.0;

fn px(x: f32, y: f32, down: bool) {
    gfx::inject_mouse(x * SCALE, y * SCALE, gfx::MOUSE_LEFT, down);
}

fn main() {
    guard gfx::open_headless((W * SCALE) as i64, (H * SCALE) as i64) else {
        print("FAIL: open_headless\n");
        return;
    }
    defer gfx::close();
    var g = gui::create_dark(W, H, SCALE);
    defer gui::destroy(g);

    var fails = 0;

    // --- static geometry --------------------------------------------------
    let tab_labels: const u8[:][3] = ["甲", "乙", "丙"];
    let badge_w = gui::badge_width(g, "开放");
    if badge_w != gui::text_w(g, "开放", g.fonts.small) + 12.0 {
        print("FAIL: badge_width\n");
        fails += 1;
    }
    let m = gui::button_metrics(gui::ButtonSize.Lg);
    if m.h != 40.0 || m.pad_x != 16.0 {
        print("FAIL: button_metrics Lg\n");
        fails += 1;
    }

    // --- scripted interaction --------------------------------------------
    var tab: i64 = 0;
    var radio_choice: i64 = 0;
    var compact_on = false;
    var slider_v: f32 = 0.0;
    var clicks = 0;
    var card_ok = false;
    var at_w: f32 = 0.0;

    var frames = 0;
    while frames < 14 {
        if frames == 1 { px(270.0, 37.0, true); }      // third tab
        if frames == 2 { px(270.0, 37.0, false); }
        if frames == 3 { px(60.0, 112.0, true); }      // second radio
        if frames == 4 { px(60.0, 112.0, false); }
        if frames == 5 { px(40.0, 204.0, true); }      // regular button below the auto-sized one
        if frames == 6 { px(40.0, 204.0, false); }
        if frames == 7 { px(40.0, 271.0, true); }      // compact switch track
        if frames == 8 { px(40.0, 271.0, false); }
        if frames == 9 { px(162.0, 312.0, true); }     // slider at ~63% -> snaps to 0.5
        if frames == 10 { px(162.0, 312.0, false); }

        if !gui::begin(g) { break; }

        let c = gui::card_titled(g, gui::rect(260.0, 120.0, 200.0, 120.0), "标题", "副标题", gui::CardTone.Default);
        card_ok = c.x == 276.0 && c.y > 136.0 && c.w == 168.0 && c.y + c.h == 224.0;

        let tc = gui::tabs(g, gui::rect(20.0, 20.0, 300.0, 34.0), tab_labels[..], tab, gui::TabVariant.Pill);
        if tc >= 0 { tab = tc; }

        if gui::radio(g, gui::rect(20.0, 70.0, 160.0, 28.0), "选项 A", radio_choice == 0) { radio_choice = 0; }
        if gui::radio(g, gui::rect(20.0, 98.0, 160.0, 28.0), "选项 B", radio_choice == 1) { radio_choice = 1; }

        // button_at sizes itself from its label and returns the rect; the
        // regular button below reports the click.
        let br = gui::button_at(g, 20.0, 140.0, "自动宽度按钮", gui::ButtonKind.Primary, gui::ButtonSize.Md);
        at_w = br.w;
        if gui::button(g, gui::rect(20.0, 190.0, 160.0, 32.0), "点我", gui::ButtonKind.Primary) {
            clicks += 1;
        }

        if gui::switch_sized(g, gui::rect(20.0, 250.0, 200.0, 42.0), "紧凑开关", compact_on, gui::SwitchSize.Compact) {
            compact_on = !compact_on;
        }

        slider_v = gui::slider(g, gui::rect(20.0, 300.0, 240.0, 24.0), slider_v, 0.0, 1.0, 0.25);

        gui::end(g);
        frames += 1;
    }

    if tab != 2 { print("FAIL: tab=", tab, "\n"); fails += 1; }
    if radio_choice != 1 { print("FAIL: radio=", radio_choice, "\n"); fails += 1; }
    if clicks != 1 { print("FAIL: clicks=", clicks, "\n"); fails += 1; }
    if !compact_on { print("FAIL: compact switch\n"); fails += 1; }
    if slider_v < 0.49 || slider_v > 0.51 { print("FAIL: slider=", slider_v, "\n"); fails += 1; }
    if !card_ok { print("FAIL: card_titled content rect\n"); fails += 1; }
    let want_w = gui::text_w(g, "自动宽度按钮", g.fonts.body) + 24.0;
    if at_w != want_w { print("FAIL: button_at width ", at_w, " != ", want_w, "\n"); fails += 1; }

    // --- theme and scale switching ---------------------------------------
    gui::set_theme(g, gui::theme_light());
    if g.theme.dark { print("FAIL: set_theme light\n"); fails += 1; }
    gui::set_theme(g, gui::theme_dark());
    if !g.theme.dark { print("FAIL: set_theme dark\n"); fails += 1; }
    if !gui::set_scale(g, 1.5) { print("FAIL: set_scale 1.5\n"); fails += 1; }
    if g.scale != 1.5 { print("FAIL: scale=", g.scale, "\n"); fails += 1; }
    let _ = gui::set_scale(g, SCALE);

    let saved = gfx::screenshot("tests/test_widgets.png");
    if fails == 0 {
        print("PASS: tab=", tab, " radio=", radio_choice, " clicks=", clicks,
              " compact=", compact_on, " slider=", slider_v, " shot=", saved, "\n");
    }
}
