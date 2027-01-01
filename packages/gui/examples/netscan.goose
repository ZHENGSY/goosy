// netScan — a two-column scan dashboard built with the gui package,
// modelled on the netScan example of Blood's ui.kit.
//
//   goosy run examples/netscan.goose                  real window
//   goosy run examples/netscan.goose -- --headless    offscreen render
//   goosy run examples/netscan.goose -- --headless --frames 5
//
// Headless mode renders at 2x into a 2240x1440 screen and saves
// netscan.png in the working directory. Click "开始扫描" to watch the
// progress bar animate again. The flags (--headless, --frames N, --light,
// --shot NAME) come from gui::parse_options, like the other examples.
import std;
import gfx;
import ui;
import gui from "..";

let W: f32 = 1120.0;
let H: f32 = 720.0;

struct App {
    target: u8[..128],
    node: u8[..128],
    template: u8[..128],
    nav: i64,
    protocol: i64,
    progress: f32,
    running: bool,
    scans: i64,
}

fn app_new() -> App {
    var a = App {
        target: [],
        node: [],
        template: [],
        nav: 0,
        protocol: 0,
        progress: 1.0,
        running: false,
        scans: 0,
    };
    a.target.append("gui-autorun/127.0.0.1-2/18080,18081,18082/300 8");
    a.node.append("127.0.0.1");
    a.template.append("默认模板 · 快速扫描");
    return a;
}

fn draw_app(app: App&, g: gui::Gui&) {
    let t = g.theme;

    // --- top bar ----------------------------------------------------------
    gui::text(g, gui::rect(24.0, 14.0, 200.0, 28.0), "netScan", g.fonts.large, t.text, gui::Align.Left);
    gui::text(g, gui::rect(128.0, 22.0, 360.0, 20.0), "局域网 IP · 端口扫描", g.fonts.small, t.muted, gui::Align.Left);
    let nav_labels: const u8[:][3] = ["任务配置", "远程节点", "汇总报告"];
    let nav_rect = gui::rect(W - 24.0 - 330.0, 14.0, 330.0, 34.0);
    let nc = gui::tabs(g, nav_rect, nav_labels[..], app.nav, gui::TabVariant.Underline);
    if nc >= 0 { app.nav = nc; }
    gui::divider_h(g, -24.0, 60.0, W + 48.0);

    if app.nav != 0 {
        let area = gui::rect(24.0, 80.0, W - 48.0, H - 104.0);
        gui::card(g, area, gui::CardTone.Default);
        if app.nav == 1 {
            gui::empty_state(g, area, "远程节点", "尚未配置远程节点 · 在「任务配置」中部署并上线");
        } else {
            gui::empty_state(g, area, "汇总报告", "完成一次扫描后在这里汇总各任务结果");
        }
        return;
    }

    // --- left card: task configuration -----------------------------------
    let left = gui::rect(24.0, 76.0, 468.0, 620.0);
    let lc = gui::card_titled(g, left, "任务配置", "目标、协议与执行节点", gui::CardTone.Default);
    var c = gui::col_in(lc, 12.0);

    let r = gui::row(c, 16.0);
    gui::section_heading(g, r, "目标任务");
    let r = gui::row(c, 34.0);
    let _ = gui::field(g, r, app.target);

    let r = gui::row(c, 16.0);
    gui::section_heading(g, r, "协议");
    let r = gui::row(c, 30.0);
    let proto_labels: const u8[:][3] = ["TCP", "UDP", "TCP + UDP"];
    let psel = gui::segments(g, r, proto_labels[..], app.protocol);
    if psel >= 0 { app.protocol = psel; }

    let r = gui::row(c, 16.0);
    gui::section_heading(g, r, "执行节点");
    let r = gui::row(c, 34.0);
    let _ = gui::field(g, r, app.node);

    let r = gui::row(c, 16.0);
    gui::section_heading(g, r, "远程节点部署（ssh / scp 免密）");
    let r = gui::row(c, 28.0);
    let bw = (r.w - 12.0) / 3.0;
    let _ = gui::button_sized(g, gui::rect(r.x, r.y, bw, 28.0), "部署并上线", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);
    let _ = gui::button_sized(g, gui::rect(r.x + bw + 6.0, r.y, bw, 28.0), "测试连接", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);
    let _ = gui::button_sized(g, gui::rect(r.x + 2.0 * (bw + 6.0), r.y, bw, 28.0), "加入节点", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);

    let r = gui::row(c, 16.0);
    gui::section_heading(g, r, "任务模板");
    let r = gui::row(c, 32.0);
    let fw = r.w - 118.0;
    let _ = gui::field(g, gui::rect(r.x, r.y, fw, r.h), app.template);
    let _ = gui::button_sized(g, gui::rect(r.x + fw + 6.0, r.y + 3.0, 54.0, 26.0), "导入", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);
    let _ = gui::button_sized(g, gui::rect(r.x + fw + 64.0, r.y + 3.0, 54.0, 26.0), "保存", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);

    gui::skip_row(c, 4.0);
    let r = gui::row(c, 40.0);
    var start_label: const u8[:] = "开始扫描";
    if app.running { start_label = "扫描中…"; }
    if gui::button_sized(g, r, start_label, gui::ButtonKind.Primary, gui::ButtonSize.Lg) {
        if !app.running {
            app.progress = 0.0;
            app.running = true;
            app.scans += 1;
        }
    }

    let r = gui::row(c, 32.0);
    let hw2 = (r.w - 8.0) / 2.0;
    let _ = gui::button(g, gui::rect(r.x, r.y, hw2, 32.0), "新建任务", gui::ButtonKind.Secondary);
    let _ = gui::button(g, gui::rect(r.x + hw2 + 8.0, r.y, hw2, 32.0), "打开 HTML 报告", gui::ButtonKind.Secondary);

    let r = gui::row(c, 58.0);
    if app.running {
        gui::callout(g, r, gui::Tone.Info, "正在扫描…", "目标 127.0.0.1-2 · 检查 6 个端口 · 并发 8");
    } else if app.scans > 0 {
        gui::callout(g, r, gui::Tone.Ok, "扫描完成", "6 个任务全部完成 · 检查 6/6 · 开放 1 个端口");
    } else {
        gui::callout(g, r, gui::Tone.Ok, "扫描完成", "检查 6/6 · 开放 1 · 结果已写入 reports/gui-autorun.html");
    }

    // --- right column: progress ------------------------------------------
    let pr = gui::rect(508.0, 76.0, 588.0, 132.0);
    gui::card(g, pr, gui::CardTone.Default);
    let pc = gui::col_in(gui::rect(pr.x + 20.0, pr.y + 16.0, pr.w - 40.0, pr.h - 32.0), 8.0);

    let pct = (app.progress * 100.0) as! i64;
    let r1 = gui::row(pc, 32.0);
    gui::text(g, r1, str(pct, "%"), g.fonts.large, t.text, gui::Align.Left);
    gui::text(g, r1, "检查 6/6 · 开放 1", g.fonts.small, t.muted, gui::Align.Right);

    let rb = gui::row(pc, 6.0);
    gui::progress_bar(g, rb, app.progress);

    let r2 = gui::row(pc, 22.0);
    if app.running {
        gui::text(g, r2, "正在扫描…", g.fonts.title, t.warn, gui::Align.Left);
    } else {
        gui::text(g, r2, "扫描完成", g.fonts.title, t.ok, gui::Align.Left);
    }
    var proto_name: const u8[:] = "TCP";
    if app.protocol == 1 { proto_name = "UDP"; }
    else if app.protocol == 2 { proto_name = "TCP + UDP"; }
    gui::text(g, r2, str("协议 ", proto_name, " · 6 个任务 · 并发 8"), g.fonts.small, t.muted, gui::Align.Right);

    // --- right column: report --------------------------------------------
    let rr = gui::rect(508.0, 222.0, 588.0, 474.0);
    let rc = gui::card_titled(g, rr, "扫描报告 · gui-autorun", "127.0.0.1-2 · TCP · 18080,18081,18082", gui::CardTone.Default);
    var qc = gui::col_in(rc, 10.0);

    let sum_r = gui::row(qc, 96.0);
    gui::card(g, sum_r, gui::CardTone.Outlined);
    let lines: const u8[:][5] = [
        "范围    127.0.0.1-2（2 台主机）",
        "协议    TCP",
        "端口    18080, 18081, 18082",
        "任务    6 个 · 并发 8 · 单任务超时 300 ms",
        "结果    检查 6/6 · 开放 1 · 关闭 5 · 耗时 0.82 s",
    ];
    var ly: f32 = sum_r.y + 12.0;
    for i in 0..5 {
        gui::text(g, gui::rect(sum_r.x + 14.0, ly, sum_r.w - 28.0, 14.0), lines[i], g.fonts.small, t.muted, gui::Align.Left);
        ly += 15.0;
    }

    let rh = gui::row(qc, 16.0);
    gui::section_heading(g, rh, "开放端口");

    let rp = gui::row(qc, 24.0);
    let b1 = gui::badge(g, rp.x, rp.y + 2.0, "18081 开放", gui::BadgeTone.Ok);
    let b2 = gui::badge(g, rp.x + b1 + 8.0, rp.y + 2.0, "关闭 5", gui::BadgeTone.Neutral);
    let b3 = gui::badge(g, rp.x + b1 + b2 + 16.0, rp.y + 2.0, "TCP", gui::BadgeTone.Accent);
    let bx = rp.x + b1 + b2 + b3 + 24.0;
    gui::text(g, gui::rect(bx, rp.y, rp.x + rp.w - bx, rp.h), "127.0.0.1:18081 · http · 2 台主机", g.fonts.small, t.text, gui::Align.Left);

    let ph = gui::row(qc, 16.0);
    gui::section_heading(g, ph, "端口明细");
    let prow_texts: const u8[:][3] = ["18080 / tcp", "18081 / tcp", "18082 / tcp"];
    let pstate: const u8[:][3] = ["关闭", "开放", "关闭"];
    let pdetail: const u8[:][3] = [
        "127.0.0.1, 127.0.0.2 · 拒绝连接",
        "127.0.0.1, 127.0.0.2 · http 200 · 0.3 ms",
        "127.0.0.1, 127.0.0.2 · 连接超时",
    ];
    for pi in 0..3 {
        let prr = gui::row(qc, 22.0);
        gui::text(g, gui::rect(prr.x, prr.y, 96.0, prr.h), prow_texts[pi], g.fonts.small, t.text, gui::Align.Left);
        var bt = gui::BadgeTone.Neutral;
        if pi == 1 { bt = gui::BadgeTone.Ok; }
        let bwid = gui::badge(g, prr.x + 96.0, prr.y + 2.0, pstate[pi], bt);
        let dx = prr.x + 96.0 + bwid + 10.0;
        gui::text(g, gui::rect(dx, prr.y, prr.x + prr.w - dx, prr.h), pdetail[pi], g.fonts.small, t.muted, gui::Align.Left);
    }

    let rf = gui::row(qc, 18.0);
    gui::text(g, rf, "报告文件  reports/gui-autorun.html · 由 netScan 生成", g.fonts.small, t.subtle, gui::Align.Left);
    let _ = gui::kbd(g, rf.x + rf.w - 64.0, rf.y, "Esc");

    let rb2 = gui::row(qc, 28.0);
    let bw3 = (rb2.w - 12.0) / 3.0;
    let _ = gui::button_sized(g, gui::rect(rb2.x, rb2.y, bw3, 28.0), "打开报告", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);
    let _ = gui::button_sized(g, gui::rect(rb2.x + bw3 + 6.0, rb2.y, bw3, 28.0), "复制路径", gui::ButtonKind.Secondary, gui::ButtonSize.Sm);
    let _ = gui::button_sized(g, gui::rect(rb2.x + 2.0 * (bw3 + 6.0), rb2.y, bw3, 28.0), "重新扫描", gui::ButtonKind.Ghost, gui::ButtonSize.Sm);

    let rc2 = gui::row(qc, 56.0);
    gui::callout(g, rc2, gui::Tone.Info, "下一步", "点击「打开报告」查看逐端口详情，或切换到「汇总报告」对比多台主机");
}

fn main() {
    let opt = gui::parse_options("netscan.png");
    let ok, scale = gui::open_screen("netScan · 局域网 IP / 端口扫描", W, H, opt);
    guard ok else {
        write_stderr("netscan: cannot open screen\n");
        return;
    }
    defer gfx::close();

    var g = gui::create(W, H, scale, gui::theme_for(opt));
    defer gui::destroy(g);
    var app = app_new();

    var drawn: i64 = 0;
    while gui::begin(g) {
        if app.running {
            app.progress += (gfx::delta_time() as f32) * 0.8;
            if app.progress >= 1.0 {
                app.progress = 1.0;
                app.running = false;
            }
        }
        draw_app(app, g);
        gui::end(g);
        drawn += 1;
        if opt.frames > 0 && drawn >= opt.frames { break; }
    }
    gui::finish(opt, drawn);
}
