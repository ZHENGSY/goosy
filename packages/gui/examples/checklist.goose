// checklist — a small to-do app in the spirit of Blood's ui.checklist
// example: add tasks with a text field, tick them off, filter by state,
// delete rows, and watch a progress bar.
//
//   goosy run examples/checklist.goose                  real window
//   goosy run examples/checklist.goose -- --headless    saves checklist.png
//
// It shows how ordinary state (a fixed array + a count, no allocator) pairs
// with immediate-mode widgets: every frame redraws from `App`, and widgets
// only report what happened this frame.
import std;
import os;
import gfx;
import ui;
import gui from "..";

let W: f32 = 640.0;
let H: f32 = 700.0;
let CAP: i64 = 8;

struct Item {
    text: u8[..80],
    done: bool,
}

struct App {
    input: u8[..80],
    items: Item[8],
    count: i64,
    filter: i64,   // 0 all, 1 open, 2 done
}

fn item(s: const u8[:], done: bool) -> Item {
    var it = Item { text: [], done: done };
    it.text.append(s);
    return it;
}

fn app_new() -> App {
    var a = App { input: [], items: [item("", false); 8], count: 5, filter: 0 };
    a.items[0] = item("整理端口扫描结果并导出 HTML 报告", true);
    a.items[1] = item("给远程节点 10.0.0.7 配置 ssh 免密登录", false);
    a.items[2] = item("核对 18080 / 18081 / 18082 端口清单", true);
    a.items[3] = item("把扫描任务模板另存为「默认模板」", false);
    a.items[4] = item("补完 gui 包的 README 与示例", false);
    return a;
}

fn add_item(app: App&) {
    if app.input.len == 0 || app.count >= CAP { return; }
    app.items[app.count] = item(app.input[..], false);
    app.count += 1;
    app.input.clear();
}

fn done_count(app: App&) -> i64 {
    var n: i64 = 0;
    for i in 0..app.count {
        if app.items[i].done { n += 1; }
    }
    return n;
}

fn draw_app(app: App&, g: gui::Gui&) {
    let t = g.theme;
    let m: f32 = 24.0;
    let cw = W - 2.0 * m;

    // --- header -----------------------------------------------------------
    gui::text(g, gui::rect(m, 20.0, 200.0, 32.0), "任务清单", g.fonts.large, t.text, gui::Align.Left);
    gui::text(g, gui::rect(m + 104.0, 28.0, 280.0, 18.0), "Blood ui.checklist 风格", g.fonts.small, t.muted, gui::Align.Left);
    let bw = gui::badge_width(g, "固定容量 8 项");
    let _ = gui::badge(g, W - m - bw, 28.0, "固定容量 8 项", gui::BadgeTone.Neutral);

    // --- add bar ----------------------------------------------------------
    let ac = gui::card_titled(g, gui::rect(m, 72.0, cw, 94.0), "新增任务", "", gui::CardTone.Default);
    let fw = ac.w - 92.0;
    let res = gui::field(g, gui::rect(ac.x, ac.y, fw, 32.0), app.input);
    if gui::field_entered(res) { add_item(app); }
    if gui::button(g, gui::rect(ac.x + fw + 8.0, ac.y, 84.0, 32.0), "添加", gui::ButtonKind.Primary) {
        add_item(app);
    }

    // --- filter strip -----------------------------------------------------
    let done = done_count(app);
    let filter_labels: const u8[:][3] = ["全部", "未完成", "已完成"];
    let fc = gui::tabs(g, gui::rect(m, 184.0, 300.0, 34.0), filter_labels[..], app.filter, gui::TabVariant.Underline);
    if fc >= 0 { app.filter = fc; }
    gui::text(g, gui::rect(W - m - 200.0, 184.0, 200.0, 34.0), str("共 ", app.count, " 项 · 已完成 ", done), g.fonts.small, t.muted, gui::Align.Right);

    // --- list card --------------------------------------------------------
    let card_r = gui::rect(m, 230.0, cw, 362.0);
    gui::card(g, card_r, gui::CardTone.Default);
    let lx = card_r.x + 16.0;
    let lw = card_r.w - 32.0;
    var y = card_r.y + 16.0;
    let row_h: f32 = 44.0;
    let gap: f32 = 6.0;

    var visible: i64 = 0;
    var deleted = false;
    if app.count == 0 {
        gui::empty_state(g, gui::rect(lx, y, lw, 250.0), "还没有任务", "在上方输入内容，按回车或点击「添加」");
        visible = -1;
    } else {
        for i in 0..app.count {
            if deleted { break; }
            let show = (app.filter == 0) || (app.filter == 1 && !app.items[i].done) || (app.filter == 2 && app.items[i].done);
            if !show { continue; }
            let rr = gui::rect(lx, y, lw, row_h);
            if gui::hit(g, rr) {
                ui::fill_rect(g.ctx, rr, 6.0, gui::alpha(t.text, 0.04));
            }
            let done_now = app.items[i].done;
            if gui::checkbox(g, ui::rect(rr.x + 6.0, rr.y, rr.w - 78.0, row_h), app.items[i].text[..], done_now) {
                app.items[i].done = !app.items[i].done;
            }
            let dr = ui::rect(rr.x + rr.w - 64.0, rr.y + 8.0, 56.0, 28.0);
            if gui::button_sized(g, dr, "删除", gui::ButtonKind.Ghost, gui::ButtonSize.Sm) {
                for j in i..(app.count - 1) {
                    app.items[j] = app.items[j + 1];
                }
                app.count -= 1;
                deleted = true;
            }
            y += row_h + gap;
            visible += 1;
        }
    }
    if app.count > 0 && visible == 0 {
        if app.filter == 1 {
            gui::empty_state(g, gui::rect(lx, y, lw, 200.0), "没有未完成任务", "所有任务都已完成，切换到「已完成」查看");
        } else {
            gui::empty_state(g, gui::rect(lx, y, lw, 200.0), "没有已完成任务", "勾选左侧方框即可标记完成");
        }
        visible = -1;
    }
    if visible < 0 { visible = 0; }

    // --- progress footer --------------------------------------------------
    let fy = card_r.y + card_r.h - 76.0;
    gui::divider_h(g, lx, fy, lw);
    let total = app.count;
    let total_f: f32 = total;
    let done_f: f32 = done;
    var ratio: f32 = 0.0;
    if total > 0 { ratio = done_f / total_f; }
    let pct = (ratio * 100.0) as! i64;
    gui::caption(g, gui::rect(lx, fy + 12.0, 200.0, 18.0), "完成进度", t.muted);
    gui::text(g, gui::rect(lx, fy + 12.0, lw, 18.0), str(done, " / ", total, "  ·  ", pct, "%"), g.fonts.small, t.muted, gui::Align.Right);
    gui::progress_bar(g, gui::rect(lx, fy + 42.0, lw, 6.0), ratio);

    // --- bottom actions ---------------------------------------------------
    let by = 606.0;
    let k1 = gui::kbd(g, m, by + 5.0, "Enter");
    let k2 = gui::kbd(g, m + k1 + 6.0, by + 5.0, "Tab");
    gui::caption(g, gui::rect(m + k1 + k2 + 16.0, by, 220.0, 28.0), "回车添加 · Tab 切换焦点", t.subtle);

    let bw2: f32 = 104.0;
    if gui::button_sized(g, gui::rect(W - m - bw2, by, bw2, 28.0), "清除已完成", gui::ButtonKind.Ghost, gui::ButtonSize.Sm) {
        var w: i64 = 0;
        for i in 0..app.count {
            if !app.items[i].done {
                app.items[w] = app.items[i];
                w += 1;
            }
        }
        app.count = w;
    }
    if gui::button_sized(g, gui::rect(W - m - 2.0 * bw2 - 8.0, by, bw2, 28.0), "全部完成", gui::ButtonKind.Secondary, gui::ButtonSize.Sm) {
        for i in 0..app.count { app.items[i].done = true; }
    }
}

fn main() {
    let opt = gui::parse_options("checklist.png");
    let ok, scale = gui::open_screen("清单 · gui", W, H, opt);
    guard ok else { write_stderr("checklist: cannot open screen\n"); return; }
    defer gfx::close();

    var g = gui::create(W, H, scale, gui::theme_for(opt));
    defer gui::destroy(g);

    var app = app_new();
    var drawn: i64 = 0;
    while gui::begin(g) {
        draw_app(app, g);
        gui::end(g);
        drawn += 1;
        if opt.frames > 0 && drawn >= opt.frames { break; }
    }
    gui::finish(opt, drawn);
}
