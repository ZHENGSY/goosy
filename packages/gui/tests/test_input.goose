// Headless test for right-click, mouse wheel and keyboard focus traversal.
//
//   goosy run tests/test_input.goose
//
// Checks: Tab / Shift+Tab focus order and wrap, Return/Space activation,
// Escape clearing focus, keyboard text entry in a focused field, arrow keys
// on a focused slider, wheel scrolling inside a scrollable region, right-click
// context menu opening, item selection and Escape dismissal.
// Saves tests/test_input.png.
import std;
import gfx;
import ui;
import gui from "..";

let SCALE: f32 = 2.0;
let W: f32 = 600.0;
let H: f32 = 400.0;

fn mouse(x: f32, y: f32, btn: i64, down: bool) {
    gfx::inject_mouse(x * SCALE, y * SCALE, btn, down);
}

fn mouse_click(x: f32, y: f32, btn: i64) {
    mouse(x, y, btn, true);
    mouse(x, y, btn, false);
}

fn tap(name: const u8[:]) {
    let _ = gfx::inject_key(name, true);
    let _ = gfx::inject_key(name, false);
}

fn hold(name: const u8[:], down: bool) {
    let _ = gfx::inject_key(name, down);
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
    buf.append("abc");
    var click_a = 0;
    var click_b = 0;
    var slider_v: f32 = 0.5;
    var scroll_off: f32 = 0.0;
    var menu_open = false;
    var menu_sel: i64 = -1;
    var saved = false;
    var focus_lost = false;
    var focus_order_at: i64 = -99;

    let menu_labels: const u8[:][3] = ["复制", "粘贴", "删除"];
    let target = gui::rect(300.0, 20.0, 260.0, 310.0);
    let view = gui::rect(20.0, 170.0, 260.0, 160.0);

    var frames = 0;
    while frames < 30 {
        // --- scripted input ------------------------------------------------
        if frames == 1 { tap("Tab"); }                              // focus button A
        if frames == 2 { tap("Return"); }                           // activate A
        if frames == 3 { tap("Tab"); }                              // focus button B
        if frames == 4 { tap("Space"); }                            // activate B
        if frames == 5 { tap("Tab"); }                              // focus field
        if frames == 6 { let _ = gfx::inject_text("Z"); }           // type into field
        if frames == 7 { hold("Left Shift", true); }                // hold Shift
        if frames == 8 { tap("Tab"); }                              // Shift+Tab -> B
        if frames == 9 { hold("Left Shift", false); }
        if frames == 10 { tap("Escape"); }                          // clear focus
        if frames == 11 { tap("Tab"); }                             // A
        if frames == 12 { tap("Tab"); }                             // B
        if frames == 13 { tap("Tab"); }                             // field
        if frames == 14 { tap("Tab"); }                             // slider
        if frames == 15 { tap("Right"); }                           // slider +step
        if frames == 16 { tap("Left"); }                            // slider -step
        if frames == 17 { mouse(140.0, 240.0, 0, true); }           // pointer into view
        if frames == 19 { mouse(520.0, 360.0, 0, true); }           // pointer outside view
        if frames == 21 { mouse(400.0, 100.0, gfx::MOUSE_RIGHT, true); }
        if frames == 22 { mouse(400.0, 100.0, gfx::MOUSE_RIGHT, false); } // open menu
        if frames == 23 { mouse(408.0, 144.0, gfx::MOUSE_LEFT, true); }   // item 1 press
        if frames == 24 { mouse(408.0, 144.0, gfx::MOUSE_LEFT, false); }  // item 1 click
        if frames == 25 { mouse(400.0, 100.0, gfx::MOUSE_RIGHT, true); }
        if frames == 26 { mouse(400.0, 100.0, gfx::MOUSE_RIGHT, false); } // reopen
        if frames == 27 { tap("Escape"); }                          // dismiss menu
        if frames == 28 { mouse(400.0, 100.0, gfx::MOUSE_RIGHT, true); }
        if frames == 29 { mouse(400.0, 100.0, gfx::MOUSE_RIGHT, false); } // open for screenshot

        if !gui::begin(g) { break; }
        if frames == 18 { g.wheel = -1.0; }                         // wheel down in view
        if frames == 20 { g.wheel = -1.0; }                         // wheel outside -> ignored

        if gui::button(g, gui::rect(20.0, 20.0, 100.0, 32.0), "按钮A", gui::ButtonKind.Primary) {
            click_a += 1;
        }
        if gui::button(g, gui::rect(130.0, 20.0, 100.0, 32.0), "按钮B", gui::ButtonKind.Secondary) {
            click_b += 1;
        }
        let _ = gui::field(g, gui::rect(20.0, 70.0, 240.0, 32.0), buf);
        slider_v = gui::slider(g, gui::rect(20.0, 120.0, 240.0, 24.0), slider_v, 0.0, 1.0, 0.1);

        gui::card(g, target, gui::CardTone.Default);
        gui::heading(g, gui::rect(target.x + 14.0, target.y + 12.0, target.w - 28.0, 22.0), "右键菜单区域");
        gui::caption(g, gui::rect(target.x + 14.0, target.y + 40.0, target.w - 28.0, 18.0),
                     "右键点击打开菜单，Tab 遍历焦点", g.theme.muted);

        // Scrollable list: 12 rows of 32 pt inside a 160 pt viewport.
        let sc = gui::scroll_begin(g, view, 12.0 * 32.0, scroll_off);
        var c = gui::scroll_col(sc, 0.0);
        let row_labels: const u8[:][12] = [
            "条目 01", "条目 02", "条目 03", "条目 04",
            "条目 05", "条目 06", "条目 07", "条目 08",
            "条目 09", "条目 10", "条目 11", "条目 12",
        ];
        for i in 0..12 {
            let rr = gui::row(c, 32.0);
            gui::label(g, gui::rect(rr.x + 12.0, rr.y, rr.w - 16.0, rr.h), row_labels[i]);
            gui::divider_h(g, rr.x, rr.y + rr.h - 1.0, rr.w);
        }
        gui::scroll_end(g, sc, scroll_off);

        // Context menu is drawn last, above normal widgets.
        let picked = gui::context_menu(g, target, menu_labels[..], menu_open);
        if picked >= 0 { menu_sel = picked; }

        gui::end(g);
        if frames == 29 { saved = gfx::screenshot("tests/test_input.png"); }
        if frames == 8 { focus_order_at = g.focus_order; }
        if frames == 10 && !g.has_focus { focus_lost = true; }
        frames += 1;
    }

    var fails = 0;
    if click_a != 1 { print("FAIL: Tab+Return button A=", click_a, "\n"); fails += 1; }
    if click_b != 1 { print("FAIL: Tab+Space button B=", click_b, "\n"); fails += 1; }
    if buf[..] != "Zabc" { print("FAIL: focused field buf=[", buf[..], "]\n"); fails += 1; }
    if focus_order_at != 1 { print("FAIL: Shift+Tab order=", focus_order_at, "\n"); fails += 1; }
    if !focus_lost { print("FAIL: Escape focus\n"); fails += 1; }
    if slider_v < 0.49 || slider_v > 0.51 { print("FAIL: slider arrows=", slider_v, "\n"); fails += 1; }
    if scroll_off < 23.9 || scroll_off > 24.1 { print("FAIL: wheel scroll=", scroll_off, "\n"); fails += 1; }
    if menu_sel != 1 { print("FAIL: context menu sel=", menu_sel, "\n"); fails += 1; }
    if !menu_open { print("FAIL: menu reopen\n"); fails += 1; }
    if fails == 0 {
        print("PASS: a=", click_a, " b=", click_b, " buf=[", buf[..], "] shift_tab=",
              focus_order_at, " slider=", slider_v, " scroll=", scroll_off,
              " menu=", menu_sel, " shot=", saved, "\n");
    }
}
