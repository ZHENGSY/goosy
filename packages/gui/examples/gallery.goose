// gallery — every component of the gui package in one window, in both
// themes. Click around; the theme button switches dark/light at runtime.
//
//   goosy run examples/gallery.goose                  real window
//   goosy run examples/gallery.goose -- --headless    saves gallery.png at 2x (dark)
//   goosy run examples/gallery.goose -- --headless --light --shot gallery-light.png
//
// The command-line flags (--headless, --frames N, --light, --shot NAME) are
// parsed by gui::parse_options and shared with the other examples.
import std;
import gfx;
import ui;
import gui from "..";

let W: f32 = 1120.0;
let H: f32 = 800.0;

struct App {
    dark: bool,
    checked: bool,
    opt: i64,
    on: bool,
    on_small: bool,
    slider_v: f32,
    buf: u8[..64],
    tab_pill: i64,
    tab_under: i64,
    seg: i64,
    last: u8[..64],
    clicks: i64,
}

fn app_new(dark: bool) -> App {
    var a = App {
        dark: dark,
        checked: true,
        opt: 0,
        on: true,
        on_small: false,
        slider_v: 0.4,
        buf: [],
        tab_pill: 0,
        tab_under: 1,
        seg: 0,
        last: [],
        clicks: 0,
    };
    a.buf.append("127.0.0.1");
    a.last.append("—");
    return a;
}

fn note(app: App&, what: const u8[:]) {
    app.clicks += 1;
    app.last.clear();
    app.last.append(what);
}

fn draw_app(app: App&, g: gui::Gui&) {
    var t = g.theme;
    gui::text(g, gui::rect(24.0, 16.0, 420.0, 30.0), "gui 组件总览", g.fonts.large, t.text, gui::Align.Left);
    gui::text(g, gui::rect(200.0, 24.0, 420.0, 20.0), "Goose GUI 包 · 参照 Blood ui.kit", g.fonts.small, t.muted, gui::Align.Left);
    if gui::button(g, gui::rect(W - 24.0 - 128.0, 18.0, 128.0, 32.0), "切换主题", gui::ButtonKind.Secondary) {
        app.dark = !app.dark;
        if app.dark { gui::set_theme(g, gui::theme_dark()); }
        else { gui::set_theme(g, gui::theme_light()); }
        t = g.theme;
    }

    // --- column 1: buttons ------------------------------------------------
    let bx = 24.0;
    let cw = 346.0;
    let b1 = gui::card_titled(g, gui::rect(bx, 84.0, cw, 292.0), "按钮", "Primary · Secondary · Ghost · Danger", gui::CardTone.Default);
    var c = gui::col_in(b1, 8.0);
    let half = (cw - 32.0 - 8.0) / 2.0;

    let r = gui::row(c, 32.0);
    if gui::button(g, gui::rect(r.x, r.y, half, 32.0), "主要操作", gui::ButtonKind.Primary) { note(app, "主要操作"); }
    if gui::button(g, gui::rect(r.x + half + 8.0, r.y, half, 32.0), "次要操作", gui::ButtonKind.Secondary) { note(app, "次要操作"); }
    let r = gui::row(c, 32.0);
    if gui::button(g, gui::rect(r.x, r.y, half, 32.0), "幽灵按钮", gui::ButtonKind.Ghost) { note(app, "幽灵按钮"); }
    if gui::button(g, gui::rect(r.x + half + 8.0, r.y, half, 32.0), "危险操作", gui::ButtonKind.Danger) { note(app, "危险操作"); }

    let r = gui::row(c, 26.0);
    let q = (cw - 32.0 - 18.0) / 4.0;
    if gui::button_sized(g, gui::rect(r.x, r.y, q, 26.0), "小按钮", gui::ButtonKind.Primary, gui::ButtonSize.Sm) { note(app, "小按钮"); }
    if gui::button_sized(g, gui::rect(r.x + q + 6.0, r.y, q, 26.0), "次要", gui::ButtonKind.Secondary, gui::ButtonSize.Sm) { note(app, "次要小按钮"); }
    if gui::button_sized(g, gui::rect(r.x + 2.0 * (q + 6.0), r.y, q, 26.0), "幽灵", gui::ButtonKind.Ghost, gui::ButtonSize.Sm) { note(app, "幽灵小按钮"); }
    if gui::button_sized(g, gui::rect(r.x + 3.0 * (q + 6.0), r.y, q, 26.0), "危险", gui::ButtonKind.Danger, gui::ButtonSize.Sm) { note(app, "危险小按钮"); }

    let r = gui::row(c, 40.0);
    if gui::button_sized(g, r, "大按钮", gui::ButtonKind.Primary, gui::ButtonSize.Lg) { note(app, "大按钮"); }

    let r = gui::row(c, 18.0);
    gui::caption(g, r, str("上次点击：", app.last[..], "（", app.clicks, "）"), t.muted);

    // --- column 1: form controls -----------------------------------------
    let f1 = gui::card_titled(g, gui::rect(bx, 392.0, cw, 356.0), "表单控件", "复选框 · 单选 · 开关 · 滑块 · 输入框", gui::CardTone.Default);
    var f = gui::col_in(f1, 6.0);
    let r = gui::row(f, 28.0);
    if gui::checkbox(g, r, "自动滚动", app.checked) { app.checked = !app.checked; }
    let r = gui::row(f, 28.0);
    if gui::radio(g, r, "快速扫描", app.opt == 0) { app.opt = 0; }
    let r = gui::row(f, 28.0);
    if gui::radio(g, r, "深度扫描", app.opt == 1) { app.opt = 1; }
    let r = gui::row(f, 42.0);
    if gui::switch(g, r, "启用远程节点", app.on) { app.on = !app.on; }
    let r = gui::row(f, 42.0);
    if gui::switch_sized(g, r, "紧凑开关", app.on_small, gui::SwitchSize.Compact) { app.on_small = !app.on_small; }
    let r = gui::row(f, 24.0);
    app.slider_v = gui::slider(g, r, app.slider_v, 0.0, 1.0, 0.05);
    let r = gui::row(f, 34.0);
    let _ = gui::field(g, r, app.buf);

    // --- column 2: callouts ----------------------------------------------
    let cx = 387.0;
    let c1 = gui::card_titled(g, gui::rect(cx, 84.0, cw, 330.0), "提示条", "Info · Ok · Warn · Danger", gui::CardTone.Default);
    var k = gui::col_in(c1, 8.0);
    let r = gui::row(k, 54.0);
    gui::callout(g, r, gui::Tone.Info, "信息", "扫描任务已加入队列，大约需要 0.8 秒");
    let r = gui::row(k, 54.0);
    gui::callout(g, r, gui::Tone.Ok, "扫描完成", "检查 6/6 · 开放 1 · 结果已写入报告");
    let r = gui::row(k, 54.0);
    gui::callout(g, r, gui::Tone.Warn, "注意", "目标网段较大，建议先测试单个节点");
    let r = gui::row(k, 54.0);
    gui::callout(g, r, gui::Tone.Danger, "扫描失败", "远程节点 10.0.0.7 连接超时");

    // --- column 2: progress and meters -----------------------------------
    let c2 = gui::card_titled(g, gui::rect(cx, 430.0, cw, 200.0), "进度与计量", "进度条 · 三档计量条", gui::CardTone.Default);
    var m = gui::col_in(c2, 6.0);
    let r = gui::row(m, 16.0);
    gui::section_heading(g, r, "扫描进度 64%");
    let r = gui::row(m, 6.0);
    gui::progress_bar(g, r, 0.64);
    let r = gui::row(m, 14.0);
    gui::section_heading(g, r, "负载 32%（正常）");
    let r = gui::row(m, 8.0);
    gui::meter(g, r, 0.32, 0.6, 0.85);
    let r = gui::row(m, 14.0);
    gui::section_heading(g, r, "温度 68%（警告）");
    let r = gui::row(m, 8.0);
    gui::meter(g, r, 0.68, 0.6, 0.85);
    let r = gui::row(m, 14.0);
    gui::section_heading(g, r, "磁盘 91%（危险）");
    let r = gui::row(m, 8.0);
    gui::meter(g, r, 0.91, 0.6, 0.85);

    // --- column 2: empty state -------------------------------------------
    let e = gui::rect(cx, 646.0, cw, 112.0);
    gui::card(g, e, gui::CardTone.Default);
    gui::empty_state(g, e, "暂无任务", "点击「新建任务」开始扫描");

    // --- column 3: card tones --------------------------------------------
    let gx = 750.0;
    let d1 = gui::card_titled(g, gui::rect(gx, 84.0, cw, 252.0), "卡片色调", "Default · Elevated · Outlined · Subtle", gui::CardTone.Default);
    var d = gui::col_in(d1, 8.0);
    let tones: const u8[:][4] = ["Default · 默认表面", "Elevated · 抬升表面", "Outlined · 仅描边", "Subtle · 低对比"];
    for i in 0..4 {
        let r = gui::row(d, 34.0);
        var tone = gui::CardTone.Default;
        if i == 1 { tone = gui::CardTone.Elevated; }
        else if i == 2 { tone = gui::CardTone.Outlined; }
        else if i == 3 { tone = gui::CardTone.Subtle; }
        gui::card(g, r, tone);
        gui::caption(g, gui::rect(r.x + 12.0, r.y, r.w - 24.0, r.h), tones[i], t.text);
    }

    // --- column 3: badges and keys ---------------------------------------
    let d2 = gui::card_titled(g, gui::rect(gx, 352.0, cw, 156.0), "徽章与键帽", "", gui::CardTone.Default);
    var b = gui::col_in(d2, 8.0);
    let r = gui::row(b, 24.0);
    let w1 = gui::badge(g, r.x, r.y + 2.0, "默认", gui::BadgeTone.Neutral);
    let w2 = gui::badge(g, r.x + w1 + 6.0, r.y + 2.0, "主色", gui::BadgeTone.Accent);
    let w3 = gui::badge(g, r.x + w1 + w2 + 12.0, r.y + 2.0, "正常", gui::BadgeTone.Ok);
    let w4 = gui::badge(g, r.x + w1 + w2 + w3 + 18.0, r.y + 2.0, "警告", gui::BadgeTone.Warn);
    let w5 = gui::badge(g, r.x + w1 + w2 + w3 + w4 + 24.0, r.y + 2.0, "危险", gui::BadgeTone.Danger);
    let _ = gui::badge(g, r.x + w1 + w2 + w3 + w4 + w5 + 30.0, r.y + 2.0, "链接", gui::BadgeTone.Link);
    let r = gui::row(b, 24.0);
    let k1 = gui::kbd(g, r.x, r.y, "Ctrl");
    let k2 = gui::kbd(g, r.x + k1 + 6.0, r.y, "K");
    let k3 = gui::kbd(g, r.x + k1 + k2 + 18.0, r.y, "Enter");
    let _ = gui::kbd(g, r.x + k1 + k2 + k3 + 30.0, r.y, "Esc");

    // --- column 3: tabs and segments -------------------------------------
    let d3 = gui::card_titled(g, gui::rect(gx, 524.0, cw, 256.0), "标签页与分段", "Pill · Underline · 分段控制", gui::CardTone.Default);
    var s = gui::col_in(d3, 8.0);
    let tab_labels: const u8[:][3] = ["任务", "报告", "设置"];
    let r = gui::row(s, 32.0);
    let tp = gui::tabs(g, r, tab_labels[..], app.tab_pill, gui::TabVariant.Pill);
    if tp >= 0 { app.tab_pill = tp; note(app, tab_labels[tp]); }
    let r = gui::row(s, 34.0);
    let tu = gui::tabs(g, r, tab_labels[..], app.tab_under, gui::TabVariant.Underline);
    if tu >= 0 { app.tab_under = tu; note(app, tab_labels[tu]); }
    let r = gui::row(s, 16.0);
    gui::section_heading(g, r, "协议");
    let seg_labels: const u8[:][3] = ["TCP", "UDP", "TCP + UDP"];
    let r = gui::row(s, 30.0);
    let sg = gui::segments(g, r, seg_labels[..], app.seg);
    if sg >= 0 { app.seg = sg; note(app, seg_labels[sg]); }
    let r = gui::row(s, 18.0);
    gui::caption(g, r, str("当前：Pill ", app.tab_pill, " · Underline ", app.tab_under, " · 协议 ", app.seg), t.muted);
}

fn main() {
    let opt = gui::parse_options("gallery.png");
    let ok, scale = gui::open_screen("gui gallery", W, H, opt);
    guard ok else {
        write_stderr("gallery: cannot open screen\n");
        return;
    }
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
