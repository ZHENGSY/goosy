// Headless interaction test for the gui package: draws a few widgets,
// injects mouse and keyboard events, and checks the results.
//
//   goosy run tests/test_gui.goose
//
// Exits with "PASS" or "FAIL ..." on stdout; the last frame is saved as
// tests/test_gui.png.
import std;
import gfx;
import ui;
import gui from "..";

let SCALE: f32 = 2.0;
let W: f32 = 500.0;
let H: f32 = 360.0;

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

    var buf: u8[..64] = [];
    buf.append("lan-scan");
    var clicks = 0;
    var checked = false;
    var seg_choice: i64 = 0;
    var switched = false;
    var slider_v: f32 = 0.25;
    var radio_choice: i64 = 0;
    var tab_choice: i64 = 0;

    let seg_labels: const u8[:][3] = ["TCP", "UDP", "TCP + UDP"];
    let tab_labels: const u8[:][3] = ["任务", "报告", "设置"];

    var frames = 0;
    var field_focused = false;
    while frames < 16 {
        // Scripted input, logical coordinates.
        if frames == 1 { px(80.0, 36.0, true); }         // primary button press
        if frames == 2 { px(80.0, 36.0, false); }        // release -> click
        if frames == 3 { px(30.0, 84.0, true); }         // checkbox press
        if frames == 4 { px(30.0, 84.0, false); }
        if frames == 5 { px(140.0, 185.0, true); }       // segments item 1
        if frames == 6 { px(140.0, 185.0, false); }
        if frames == 7 { px(100.0, 236.0, true); }       // field press
        if frames == 8 { px(100.0, 236.0, false); }
        if frames == 9 { gfx::inject_text("X"); }
        if frames == 10 { px(24.0, 130.0, true); }       // switch press
        if frames == 11 { px(24.0, 130.0, false); }
        if frames == 12 { px(196.0, 302.0, true); }      // slider at 75%
        if frames == 13 { px(196.0, 302.0, false); }

        if !gui::begin(g) { break; }

        // Button.
        if gui::button(g, gui::rect(20.0, 20.0, 120.0, 32.0), "确定", gui::ButtonKind.Primary) {
            clicks += 1;
        }
        // Checkbox.
        if gui::checkbox(g, gui::rect(20.0, 70.0, 200.0, 28.0), "自动滚动", checked) {
            checked = !checked;
        }
        // Switch.
        if gui::switch(g, gui::rect(20.0, 110.0, 200.0, 42.0), "启用远程节点", switched) {
            switched = !switched;
        }
        // Segments.
        let sc = gui::segments(g, gui::rect(20.0, 170.0, 240.0, 30.0), seg_labels[..], seg_choice);
        if sc >= 0 { seg_choice = sc; }
        // Field.
        let res = gui::field(g, gui::rect(20.0, 220.0, 240.0, 32.0), buf);
        if res != 0 { field_focused = true; }
        // Slider.
        slider_v = gui::slider(g, gui::rect(20.0, 290.0, 240.0, 24.0), slider_v, 0.0, 1.0, 0.05);
        // Radio + tabs (visual only here).
        if gui::radio(g, gui::rect(280.0, 70.0, 180.0, 28.0), "选项甲", radio_choice == 0) { radio_choice = 0; }
        if gui::radio(g, gui::rect(280.0, 98.0, 180.0, 28.0), "选项乙", radio_choice == 1) { radio_choice = 1; }
        let tc = gui::tabs(g, gui::rect(280.0, 20.0, 200.0, 32.0), tab_labels[..], tab_choice, gui::TabVariant.Pill);
        if tc >= 0 { tab_choice = tc; }

        gui::end(g);
        frames += 1;
    }

    let saved = gfx::screenshot("tests/test_gui.png");

    var fails = 0;
    if clicks != 1 { print("FAIL: clicks=", clicks, "\n"); fails += 1; }
    if !checked { print("FAIL: checkbox\n"); fails += 1; }
    if seg_choice != 1 { print("FAIL: segments=", seg_choice, "\n"); fails += 1; }
    if switched != true { print("FAIL: switch\n"); fails += 1; }
    if !field_focused { print("FAIL: field result\n"); fails += 1; }
    if buf[..] != "lan-scanX" { print("FAIL: buf=[", buf[..], "]\n"); fails += 1; }
    if slider_v < 0.74 || slider_v > 0.76 { print("FAIL: slider=", slider_v, "\n"); fails += 1; }
    if fails == 0 {
        print("PASS: clicks=", clicks, " checked=", checked, " seg=", seg_choice,
              " switch=", switched, " buf=[", buf[..], "] slider=", slider_v,
              " shot=", saved, "\n");
    }
}
