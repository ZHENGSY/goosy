// settings — a settings panel exercising the form controls: text fields,
// radio group, switches, checkboxes, a slider, segmented control and
// validation feedback, with a live summary sidebar and a save toast.
//
//   goosy run examples/settings.goose                  real window
//   goosy run examples/settings.goose -- --headless    saves settings.png
//   goosy run examples/settings.goose -- --headless --light
//
// Unlike examples/gallery.goose (which lays every component out as a grid),
// this is an app: tabs pick a section, the right card reads the same state
// the controls edit, and the theme switches at runtime.
import std;
import os;
import gfx;
import ui;
import gui from "..";

let W: f32 = 760.0;
let H: f32 = 680.0;

struct App {
    section: i64,          // 0 general, 1 network, 2 notifications
    name: u8[..64],
    workspace: u8[..128],
    light: bool,
    auto_open: bool,
    auto_update: bool,
    concurrency: f32,      // 1..16
    host: u8[..64],
    port: u8[..8],
    timeout_ms: u8[..8],
    proxy: bool,
    proxy_kind: i64,       // 0 http, 1 socks5, 2 socks5 + auth
    notify_done: bool,
    notify_open: bool,
    notify_fail: bool,
    tray: bool,
    sound: bool,
    volume: f32,           // 0..100
    toast_until: f64,
    toast_tone: gui::Tone,
    toast_msg: u8[..64],
}

fn app_new() -> App {
    var a = App {
        section: 0,
        name: [],
        workspace: [],
        light: false,
        auto_open: true,
        auto_update: true,
        concurrency: 8.0,
        host: [],
        port: [],
        timeout_ms: [],
        proxy: false,
        proxy_kind: 0,
        notify_done: true,
        notify_open: true,
        notify_fail: false,
        tray: true,
        sound: true,
        volume: 40.0,
        toast_until: 0.0,
        toast_tone: gui::Tone.Info,
        toast_msg: [],
    };
    a.name.append("程元");
    a.workspace.append("~/Documents/project");
    a.host.append("127.0.0.1");
    a.port.append("18080");
    a.timeout_ms.append("300");
    return a;
}

fn toast(app: App&, tone: gui::Tone, msg: const u8[:]) {
    app.toast_tone = tone;
    app.toast_msg.clear();
    app.toast_msg.append(msg);
    app.toast_until = gfx::time() + 2.0;
}

// A labelled row: 96 pt label on the left, the control rect on the right.
fn labeled(g: gui::Gui&, c: gui::Col&, label: const u8[:], h: f32) -> ui::Rect {
    let r = gui::row(c, h);
    gui::label(g, gui::rect(r.x, r.y, 96.0, r.h), label);
    return gui::rect(r.x + 100.0, r.y, r.w - 100.0, r.h);
}

fn badge_right(g: gui::Gui&, r: ui::Rect, label: const u8[:], tone: gui::BadgeTone) {
    let w = gui::badge_width(g, label);
    let h = ui::info(g.fonts.small).height + 4.0;
    let _ = gui::badge(g, r.x + r.w - w, r.y + (r.h - h) * 0.5, label, tone);
}

// Effective port: empty means the default 18080. Returns valid, port.
fn effective_port(app: App&) -> bool, i64 {
    if app.port.len == 0 { return true, 18080; }
    let v, ok = parse_int(app.port[..]);
    if !ok || v < 1 || v > 65535 { return false, 0; }
    return true, v;
}

fn summary_row(g: gui::Gui&, c: gui::Col&, label: const u8[:]) -> ui::Rect {
    let r = gui::row(c, 24.0);
    gui::caption(g, gui::rect(r.x, r.y, 80.0, r.h), label, g.theme.muted);
    return gui::rect(r.x + 80.0, r.y, r.w - 80.0, r.h);
}

fn draw_app(app: App&, g: gui::Gui&) {
    var t = g.theme;
    let m: f32 = 24.0;

    // --- header -----------------------------------------------------------
    gui::text(g, gui::rect(m, 18.0, 120.0, 32.0), "设置", g.fonts.large, t.text, gui::Align.Left);
    gui::text(g, gui::rect(m + 64.0, 26.0, 420.0, 18.0), "gui 表单控件示例 · 仿 Blood ui.kit 的设置面板", g.fonts.small, t.muted, gui::Align.Left);
    let bhw = gui::badge_width(g, "示例 · 不写磁盘");
    let _ = gui::badge(g, W - m - bhw, 27.0, "示例 · 不写磁盘", gui::BadgeTone.Neutral);

    // --- section tabs -----------------------------------------------------
    let sec_labels: const u8[:][3] = ["常规", "网络", "通知"];
    let st = gui::tabs(g, gui::rect(m, 64.0, 300.0, 34.0), sec_labels[..], app.section, gui::TabVariant.Underline);
    if st >= 0 { app.section = st; }

    // --- left card: the active section ------------------------------------
    let card_r = gui::rect(m, 112.0, 472.0, 496.0);
    let content: ui::Rect = match app.section {
        0 => gui::card_titled(g, card_r, "常规", "个人资料 · 外观 · 启动行为", gui::CardTone.Default),
        1 => gui::card_titled(g, card_r, "网络", "控制节点 · 超时 · 代理", gui::CardTone.Default),
        _ => gui::card_titled(g, card_r, "通知", "事件通知 · 通知方式", gui::CardTone.Default),
    };
    var c = gui::col_in(content, 10.0);

    if app.section == 0 {
        let r = gui::row(c, 16.0);
        gui::section_heading(g, r, "个人资料");
        let r = labeled(g, c, "称呼", 34.0);
        let _ = gui::field(g, r, app.name);
        let r = labeled(g, c, "工作目录", 34.0);
        let _ = gui::field(g, r, app.workspace);

        let r = gui::row(c, 16.0);
        gui::section_heading(g, r, "外观");
        let r = gui::row(c, 28.0);
        gui::label(g, gui::rect(r.x, r.y, 96.0, r.h), "主题");
        if gui::radio(g, gui::rect(r.x + 100.0, r.y, 92.0, 28.0), "深色", !app.light) {
            app.light = false;
            gui::set_theme(g, gui::theme_dark());
            t = g.theme;
        }
        if gui::radio(g, gui::rect(r.x + 200.0, r.y, 92.0, 28.0), "浅色", app.light) {
            app.light = true;
            gui::set_theme(g, gui::theme_light());
            t = g.theme;
        }
        let r = gui::row(c, 30.0);
        gui::label(g, gui::rect(r.x, r.y, 96.0, r.h), "并发任务数");
        app.concurrency = gui::slider(g, gui::rect(r.x + 100.0, r.y, r.w - 100.0 - 48.0, r.h), app.concurrency, 1.0, 16.0, 1.0);
        let n = app.concurrency as! i64;
        gui::text(g, gui::rect(r.x + r.w - 40.0, r.y, 40.0, r.h), str(n), g.fonts.body, t.text, gui::Align.Right);

        let r = gui::row(c, 16.0);
        gui::section_heading(g, r, "启动行为");
        let r = gui::row(c, 42.0);
        if gui::switch(g, r, "启动时恢复上次的任务", app.auto_open) { app.auto_open = !app.auto_open; }
        let r = gui::row(c, 42.0);
        if gui::switch(g, r, "自动检查更新", app.auto_update) { app.auto_update = !app.auto_update; }

        let r = gui::row(c, 52.0);
        gui::callout(g, r, gui::Tone.Info, "主题即时生效", "点击「深色 / 浅色」会立刻切换整套配色，其余修改在点击「保存设置」后生效。");
    } else if app.section == 1 {
        let r = gui::row(c, 16.0);
        gui::section_heading(g, r, "控制节点");
        let r = labeled(g, c, "主机", 34.0);
        let _ = gui::field(g, r, app.host);
        let r = labeled(g, c, "端口", 34.0);
        let _ = gui::field(g, gui::rect(r.x, r.y, 120.0, r.h), app.port);
        gui::caption(g, gui::rect(r.x + 132.0, r.y, r.w - 132.0, r.h), "留空使用默认端口 18080", t.subtle);

        let valid, port = effective_port(app);
        let r = labeled(g, c, "超时", 34.0);
        let _ = gui::field(g, gui::rect(r.x, r.y, 120.0, r.h), app.timeout_ms);
        gui::caption(g, gui::rect(r.x + 132.0, r.y, r.w - 132.0, r.h), "毫秒 · 单个任务的连接上限", t.subtle);

        let r = gui::row(c, 52.0);
        if valid {
            gui::callout(g, r, gui::Tone.Ok, "节点可用", str("将连接 ", app.host[..], ":", port, " · 超时 ", app.timeout_ms[..], " ms"));
        } else {
            gui::callout(g, r, gui::Tone.Warn, "端口无效", "请输入 1 – 65535 之间的整数，或留空使用默认端口 18080。");
        }

        let r = gui::row(c, 16.0);
        gui::section_heading(g, r, "代理");
        let r = gui::row(c, 42.0);
        if gui::switch(g, r, "使用代理转发扫描流量", app.proxy) { app.proxy = !app.proxy; }
        let r = gui::row(c, 30.0);
        if app.proxy {
            let kinds: const u8[:][3] = ["HTTP", "SOCKS5", "SOCKS5 + 认证"];
            let pk = gui::segments(g, gui::rect(r.x, r.y, 300.0, r.h), kinds[..], app.proxy_kind);
            if pk >= 0 { app.proxy_kind = pk; }
        } else {
            gui::caption(g, gui::rect(r.x, r.y, r.w, r.h), "代理已关闭 · 直连目标网段", t.subtle);
        }

        let r = gui::row(c, 52.0);
        gui::callout(g, r, gui::Tone.Info, "代理范围", "代理只作用于扫描流量，不影响 ssh / scp 部署通道。");
    } else {
        let r = gui::row(c, 16.0);
        gui::section_heading(g, r, "事件通知");
        let r = gui::row(c, 28.0);
        if gui::checkbox(g, r, "扫描完成时通知", app.notify_done) { app.notify_done = !app.notify_done; }
        let r = gui::row(c, 28.0);
        if gui::checkbox(g, r, "发现开放端口时通知", app.notify_open) { app.notify_open = !app.notify_open; }
        let r = gui::row(c, 28.0);
        if gui::checkbox(g, r, "扫描失败时通知", app.notify_fail) { app.notify_fail = !app.notify_fail; }

        let r = gui::row(c, 16.0);
        gui::section_heading(g, r, "通知方式");
        let r = gui::row(c, 42.0);
        if gui::switch(g, r, "系统托盘通知", app.tray) { app.tray = !app.tray; }
        let r = gui::row(c, 42.0);
        if gui::switch(g, r, "完成时播放提示音", app.sound) { app.sound = !app.sound; }
        let r = labeled(g, c, "提示音音量", 30.0);
        app.volume = gui::slider(g, gui::rect(r.x, r.y, r.w - 48.0, r.h), app.volume, 0.0, 100.0, 5.0);
        let vol = app.volume as! i64;
        gui::text(g, gui::rect(r.x + r.w - 40.0, r.y, 40.0, r.h), str(vol), g.fonts.body, t.text, gui::Align.Right);

        let r = gui::row(c, 52.0);
        gui::callout(g, r, gui::Tone.Info, "仅内存状态", "示例不会真的发送系统通知，勾选状态只保存在内存里。");
    }

    // --- right card: live summary -----------------------------------------
    let side = gui::rect(512.0, 112.0, 224.0, 496.0);
    let sc = gui::card_titled(g, side, "配置摘要", "随控件实时更新", gui::CardTone.Default);
    var s = gui::col_in(sc, 6.0);

    let r = summary_row(g, s, "主题");
    if app.light { badge_right(g, r, "浅色", gui::BadgeTone.Accent); }
    else { badge_right(g, r, "深色", gui::BadgeTone.Neutral); }
    let r = summary_row(g, s, "并发");
    let cn = app.concurrency as! i64;
    gui::text(g, r, str(cn, " 个任务"), g.fonts.small, t.text, gui::Align.Right);
    let r = summary_row(g, s, "节点");
    let vok, vport = effective_port(app);
    if vok { gui::text(g, r, str(vport), g.fonts.small, t.text, gui::Align.Right); }
    else { gui::text(g, r, "端口无效", g.fonts.small, t.danger, gui::Align.Right); }
    let r = summary_row(g, s, "代理");
    if app.proxy { badge_right(g, r, "开启", gui::BadgeTone.Ok); }
    else { badge_right(g, r, "关闭", gui::BadgeTone.Neutral); }
    let r = summary_row(g, s, "通知");
    var n_on: i64 = 0;
    if app.notify_done { n_on += 1; }
    if app.notify_open { n_on += 1; }
    if app.notify_fail { n_on += 1; }
    gui::text(g, r, str(n_on, " / 3 项"), g.fonts.small, t.text, gui::Align.Right);

    gui::skip_row(s, 2.0);
    let r = gui::row(s, 16.0);
    gui::divider_h(g, r.x, r.y, r.w);

    let r = gui::row(s, 16.0);
    gui::section_heading(g, r, "当前主题调色板");
    let sw_names: const u8[:][6] = ["bg", "surface", "text", "muted", "accent", "danger"];
    let sw: ui::Color[6] = [t.bg, t.surface, t.text, t.muted, t.accent, t.danger];
    let sy0 = s.cur;
    for i in 0..6 {
        let col = i % 3;
        let row = i / 3;
        let fi = col as f32;
        let fr = row as f32;
        let sx = s.x + fi * 64.0;
        let sy = sy0 + fr * 46.0;
        let sr = gui::rect(sx, sy, 56.0, 26.0);
        ui::fill_rect(g.ctx, sr, 5.0, sw[i]);
        ui::stroke_rect(g.ctx, sr, 5.0, 1.0, gui::alpha(t.subtle, 0.30));
        gui::caption(g, gui::rect(sx, sy + 28.0, 56.0, 14.0), sw_names[i], t.subtle);
    }
    gui::skip_row(s, 96.0);

    let r = gui::row(s, 60.0);
    gui::callout(g, r, gui::Tone.Info, "关于摘要", "保存后写入配置文件");

    // --- action bar -------------------------------------------------------
    let by = 620.0;
    if gfx::time() < app.toast_until {
        gui::toast(g, gui::rect(m, by, 420.0, 32.0), app.toast_tone, app.toast_msg[..]);
    } else {
        gui::caption(g, gui::rect(m, by, 420.0, 32.0), "配置更改在点击「保存设置」后生效", t.subtle);
    }

    let save_w: f32 = 96.0;
    if gui::button(g, gui::rect(W - m - save_w, by, save_w, 32.0), "保存设置", gui::ButtonKind.Primary) {
        toast(app, gui::Tone.Ok, "设置已保存（示例不写磁盘）");
    }
    let cancel_w: f32 = 72.0;
    if gui::button(g, gui::rect(W - m - save_w - 8.0 - cancel_w, by, cancel_w, 32.0), "取消", gui::ButtonKind.Secondary) {
        toast(app, gui::Tone.Info, "已取消未保存的修改");
    }
    let reset_w: f32 = 88.0;
    if gui::button(g, gui::rect(W - m - save_w - 8.0 - cancel_w - 8.0 - reset_w, by, reset_w, 32.0), "恢复默认", gui::ButtonKind.Ghost) {
        app.light = false;
        gui::set_theme(g, gui::theme_dark());
        app.auto_open = true;
        app.auto_update = true;
        app.concurrency = 8.0;
        app.proxy = false;
        app.proxy_kind = 0;
        app.notify_done = true;
        app.notify_open = true;
        app.notify_fail = false;
        app.tray = true;
        app.sound = true;
        app.volume = 40.0;
        toast(app, gui::Tone.Info, "已恢复默认设置");
    }
}

fn main() {
    let opt = gui::parse_options("settings.png");
    let ok, scale = gui::open_screen("设置 · gui", W, H, opt);
    guard ok else { write_stderr("settings: cannot open screen\n"); return; }
    defer gfx::close();

    var g = gui::create(W, H, scale, gui::theme_for(opt));
    defer gui::destroy(g);

    var app = app_new();
    app.light = !opt.dark;
    var drawn: i64 = 0;
    while gui::begin(g) {
        draw_app(app, g);
        gui::end(g);
        drawn += 1;
        if opt.frames > 0 && drawn >= opt.frames { break; }
    }
    gui::finish(opt, drawn);
}
