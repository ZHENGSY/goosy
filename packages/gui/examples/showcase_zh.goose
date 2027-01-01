// showcase_zh — 中文全能力展示界面。
//
// 一屏展示 gui 包的全部主要能力：主题切换、4 种卡片、4×3 按钮、6 种徽章、
// 键帽、文本输入、分段控件、两种标签页、复选框、单选、两种开关、滑块、
// 进度条、三档状态仪表、4 种提示框、toast、空状态、文本对齐、分隔线、
// 调色板、裁剪区域、直接自绘、右键菜单、滚轮滚动容器与键盘焦点遍历，
// 右侧实时反映所有控件状态。
//
//   goosy run examples/showcase_zh.goose                      真实窗口
//   goosy run examples/showcase_zh.goose -- --headless        saves showcase-zh.png
//   goosy run examples/showcase_zh.goose -- --headless --light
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
    a.name.append("可编辑文本，试着输入内容");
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
    let cr = gui::card_titled(g, r, "按钮", "4 种风格 × 3 种尺寸 · 自动宽度", gui::CardTone.Default);
    var c = gui::col_in(cr, 8.0);
    let kinds: const u8[:][4] = ["主要", "次要", "幽灵", "危险"];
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
    let b1 = gui::button_at(g, x, rr.y, "确定", gui::ButtonKind.Primary, gui::ButtonSize.Md);
    x = b1.x + b1.w + 8.0;
    let b2 = gui::button_at(g, x, rr.y, "取消", gui::ButtonKind.Secondary, gui::ButtonSize.Md);
    x = b2.x + b2.w + 8.0;
    let b3 = gui::button_at(g, x, rr.y, "删除", gui::ButtonKind.Danger, gui::ButtonSize.Md);
    if gui::button(g, gui::rect(x + b3.w + 8.0, rr.y, rr.x + rr.w - (x + b3.w + 8.0), rr.h),
                   "显示提示", gui::ButtonKind.Ghost) {
        app.clicks += 1;
        flash(app, gui::Tone.Ok, "操作完成 · 这是 toast 单行提示");
    }
}

fn draw_badges(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "徽章与键帽", "BadgeTone × 6 · kbd", gui::CardTone.Outlined);
    var c = gui::col_in(cr, 6.0);
    let names: const u8[:][6] = ["中性", "强调", "成功", "警告", "危险", "链接"];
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
    gui::caption(g, gui::rect(r3.x, r3.y, 48.0, r3.h), "快捷键", g.theme.muted);
    x = r3.x + 56.0;
    let keys: const u8[:][4] = ["Ctrl", "Shift", "Enter", "Esc"];
    for i in 0..4 { x += gui::kbd(g, x, r3.y, keys[i]) + 6.0; }
}

fn draw_inputs(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "输入与分段", "field · segments · tabs", gui::CardTone.Subtle);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 16.0);
    gui::section_heading(g, r1, "单行文本输入 (field)");
    let r2 = gui::row(c, 34.0);
    let _ = gui::field(g, r2, app.name);

    let r3 = gui::row(c, 14.0);
    gui::section_heading(g, r3, "分段控件 (segments)");
    let modes: const u8[:][3] = ["快速", "均衡", "精确"];
    let r4 = gui::row(c, 30.0);
    let m = gui::segments(g, gui::rect(r4.x, r4.y, 260.0, r4.h), modes[..], app.mode);
    if m >= 0 { app.mode = m; }

    let r5 = gui::row(c, 16.0);
    gui::section_heading(g, r5, "标签页 (Pill / Underline)");
    let tabs1: const u8[:][3] = ["概览", "详情", "日志"];
    let r6 = gui::row(c, 32.0);
    let t1 = gui::tabs(g, gui::rect(r6.x, r6.y, 260.0, r6.h), tabs1[..], app.tab, gui::TabVariant.Pill);
    if t1 >= 0 { app.tab = t1; }
    let tabs2: const u8[:][3] = ["全部", "进行中", "已完成"];
    let r7 = gui::row(c, 32.0);
    let t2 = gui::tabs(g, gui::rect(r7.x, r7.y, 260.0, r7.h), tabs2[..], app.filter, gui::TabVariant.Underline);
    if t2 >= 0 { app.filter = t2; }
}

fn draw_callouts(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "状态提示", "callout × 4 种 Tone", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Info, "信息", "即时模式：每帧重新声明控件，无保留树。");
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Ok, "成功", "所有状态都保存在调用方结构体中。");
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Warn, "警告", "默认字形集覆盖 GB2312 一级汉字。");
    let rr = gui::row(c, 50.0);
    gui::callout(g, rr, gui::Tone.Danger, "危险", "点击右侧按钮可触发一次 toast 提示。");
}

fn draw_selectors(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "选择控件", "checkbox · radio · switch", gui::CardTone.Elevated);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 16.0);
    gui::section_heading(g, r1, "复选框");
    let r2 = gui::row(c, 28.0);
    if gui::checkbox(g, r2, "启用对象存储", app.check_a) { app.check_a = !app.check_a; }
    let r3 = gui::row(c, 28.0);
    if gui::checkbox(g, r3, "显示隐藏文件", app.check_b) { app.check_b = !app.check_b; }

    let r4 = gui::row(c, 16.0);
    gui::section_heading(g, r4, "单选组");
    let qs: const u8[:][3] = ["低", "中", "高"];
    let r5 = gui::row(c, 28.0);
    for i in 0..3 {
        let rx = r5.x + i * 108.0;
        if gui::radio(g, gui::rect(rx, r5.y, 100.0, r5.h), qs[i], app.quality == i) { app.quality = i; }
    }

    let r6 = gui::row(c, 16.0);
    gui::section_heading(g, r6, "开关 (Regular / Compact)");
    let r7 = gui::row(c, 42.0);
    if gui::switch(g, r7, "自动保存", app.auto_save) { app.auto_save = !app.auto_save; }
    let r8 = gui::row(c, 42.0);
    if gui::switch_sized(g, r8, "节省流量", app.data_saver, gui::SwitchSize.Compact) {
        app.data_saver = !app.data_saver;
    }
}

fn draw_progress(app: App&, g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "进度与滑块", "progress_bar · meter · slider", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 16.0);
    gui::section_heading(g, r1, "进度条 (progress_bar)");
    let v = app.slider / 100.0;
    let r2 = gui::row(c, 16.0);
    gui::text(g, r2, str("当前进度 ", (v * 100.0) as! i64, "%"), g.fonts.small, g.theme.text, gui::Align.Left);
    let r3 = gui::row(c, 8.0);
    gui::progress_bar(g, r3, v);

    let r4 = gui::row(c, 16.0);
    gui::section_heading(g, r4, "状态仪表 (meter · warn 0.5 / danger 0.8)");
    let vals: f32[3] = [0.25, 0.65, 0.92];
    let names: const u8[:][3] = ["正常 25%", "警告 65%", "危险 92%"];
    for i in 0..3 {
        let rr = gui::row(c, 16.0);
        gui::caption(g, gui::rect(rr.x, rr.y, 80.0, rr.h), names[i], g.theme.muted);
        gui::meter(g, gui::rect(rr.x + 86.0, rr.y + 5.0, rr.w - 86.0, 6.0), vals[i], 0.5, 0.8);
    }

    let r5 = gui::row(c, 16.0);
    gui::section_heading(g, r5, "滑块 (slider · step 5)");
    let r6 = gui::row(c, 24.0);
    app.slider = gui::slider(g, gui::rect(r6.x, r6.y, r6.w - 48.0, r6.h), app.slider, 0.0, 100.0, 5.0);
    let sv = app.slider as! i64;
    gui::text(g, gui::rect(r6.x + r6.w - 44.0, r6.y, 44.0, r6.h), str(sv), g.fonts.body, g.theme.text, gui::Align.Right);
}

fn draw_typography(g: gui::Gui&, r: ui::Rect) {
    let t = g.theme;
    let cr = gui::card_titled(g, r, "排版与调色板", "heading · caption · align · divider", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 20.0);
    gui::heading(g, r1, "标题 15pt · heading");
    let r2 = gui::row(c, 18.0);
    gui::label(g, r2, "正文 13pt · label / label_muted");
    let r3 = gui::row(c, 14.0);
    gui::caption(g, r3, "说明 11.5pt · caption / section_heading", t.muted);
    let r4 = gui::row(c, 18.0);
    gui::text(g, gui::rect(r4.x, r4.y, 110.0, r4.h), "左对齐", g.fonts.small, t.text, gui::Align.Left);
    gui::text(g, gui::rect(r4.x + 115.0, r4.y, 110.0, r4.h), "居中", g.fonts.small, t.text, gui::Align.Center);
    gui::text(g, gui::rect(r4.x + 231.0, r4.y, r4.w - 231.0, r4.h), "右对齐", g.fonts.small, t.text, gui::Align.Right);
    let r5 = gui::row(c, 8.0);
    gui::divider_h(g, r5.x, r5.y + 4.0, r5.w);

    let r6 = gui::row(c, 16.0);
    gui::section_heading(g, r6, "当前主题调色板 (hex / alpha / over)");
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
    let cr = gui::card_titled(g, r, "Toast 与空状态", "toast · empty_state", gui::CardTone.Default);
    var c = gui::col_in(cr, 8.0);
    let r1 = gui::row(c, 30.0);
    if gfx::time() < app.toast_until {
        gui::toast(g, r1, app.toast_tone, app.toast_msg[..]);
    } else {
        gui::toast(g, r1, gui::Tone.Info, "点击「显示提示」可触发一条 toast");
    }
    let r2 = gui::row(c, 66.0);
    gui::card(g, r2, gui::CardTone.Outlined);
    gui::empty_state(g, r2, "暂无数据", "empty_state 居中占位 · 用于空列表");
    let r3 = gui::row(c, 14.0);
    gui::divider_v(g, r3.x + 10.0, r3.y, r3.h);
    gui::caption(g, gui::rect(r3.x + 20.0, r3.y, r3.w - 20.0, r3.h), "divider_v · 竖向分隔线", g.theme.subtle);
}

fn draw_live(app: App&, g: gui::Gui&, r: ui::Rect) {
    let t = g.theme;
    let cr = gui::card_titled(g, r, "实时状态", "控件返回值直接驱动状态", gui::CardTone.Elevated);
    var c = gui::col_in(cr, 4.0);
    let rr = row_label(g, c, "主题", 24.0);
    if app.dark { gui::label_color(g, rr, "深色 · theme_dark()", t.info); }
    else { gui::label_color(g, rr, "浅色 · theme_light()", t.accent_text); }
    let rr = row_label(g, c, "点击次数", 24.0);
    gui::label(g, rr, str(app.clicks, " 次"));
    let rr = row_label(g, c, "输入文本", 24.0);
    gui::caption(g, rr, app.name[..], t.text);

    let rr = gui::row(c, 8.0);
    gui::divider_h(g, rr.x, rr.y + 3.0, rr.w);

    let modes: const u8[:][3] = ["快速", "均衡", "精确"];
    let tabs1: const u8[:][3] = ["概览", "详情", "日志"];
    let tabs2: const u8[:][3] = ["全部", "进行中", "已完成"];
    let rr = row_label(g, c, "分段 / 标签", 24.0);
    gui::label(g, rr, str(modes[app.mode], " · ", tabs1[app.tab], " · ", tabs2[app.filter]));
    let rr = row_label(g, c, "复选框", 24.0);
    gui::label(g, rr, str(if app.check_a { "对象存储开" } else { "对象存储关" },
                          " · ", if app.check_b { "隐藏文件开" } else { "隐藏文件关" }));
    let qs: const u8[:][3] = ["低", "中", "高"];
    let rr = row_label(g, c, "单选档位", 24.0);
    gui::label(g, rr, qs[app.quality]);
    let rr = row_label(g, c, "开关", 24.0);
    gui::label(g, rr, str(if app.auto_save { "自动保存开" } else { "自动保存关" },
                          " · ", if app.data_saver { "省流量开" } else { "省流量关" }));
    let rr = row_label(g, c, "滑块 / 进度", 24.0);
    gui::label(g, rr, str(app.slider as! i64, " / 100"));
    let rr = row_label(g, c, "布局游标", 24.0);
    gui::caption(g, rr, "Col: col_in / row / skip_row / set_col", t.text);

    let rr = gui::row(c, 8.0);
    gui::divider_h(g, rr.x, rr.y + 3.0, rr.w);

    let rr = gui::row(c, 16.0);
    gui::section_heading(g, rr, "裁剪区域 (push_clip / pop_clip)");
    let clip = gui::row(c, 28.0);
    gui::card(g, clip, gui::CardTone.Subtle);
    gui::push_clip(g, gui::inset(clip, 4.0, 2.0));
    gui::text(g, gui::rect(clip.x + 8.0, clip.y, 600.0, clip.h),
              "超出卡片边界的长文本会被裁剪，不遮挡相邻控件 · push_clip / pop_clip 可嵌套使用 · 长文本继续延伸以验证裁剪效果",
              g.fonts.small, t.text, gui::Align.Left);
    gui::pop_clip(g);
}

fn draw_card_tones(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "四种卡片底色", "CardTone", gui::CardTone.Default);
    var c = gui::col_in(cr, 6.0);
    let tones: gui::CardTone[4] = [
        gui::CardTone.Default, gui::CardTone.Elevated,
        gui::CardTone.Outlined, gui::CardTone.Subtle,
    ];
    let names: const u8[:][4] = ["Default · surface + border", "Elevated · 略提亮",
                                 "Outlined · 透明 + 描边", "Subtle · border 底色"];
    for i in 0..4 {
        let rr = gui::row(c, 38.0);
        gui::card(g, rr, tones[i]);
        gui::caption(g, gui::inset(rr, 12.0, 0.0), names[i], g.theme.muted);
    }
}

fn draw_custom(g: gui::Gui&, r: ui::Rect) {
    let t = g.theme;
    let cr = gui::card_titled(g, r, "直接自绘", "ui::fill_rect / stroke_rect / stroke_line / fill_circle / draw_text", gui::CardTone.Outlined);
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
    gui::text(g, gui::rect(cx - 30.0, cy - 12.0, 60.0, 24.0), "自绘", g.fonts.body, t.text, gui::Align.Center);
    let sx = rr.x + 132.0;
    gui::caption(g, gui::rect(sx, rr.y + 16.0, rr.w - 144.0, 20.0),
                 "包内控件都基于 ui 绘制原语与 Col 游标实现，", t.text);
    gui::caption(g, gui::rect(sx, rr.y + 40.0, rr.w - 144.0, 20.0),
                 "需要特殊图形时可直接调用 ui::fill_rect 等函数。", t.muted);
    gui::caption(g, gui::rect(sx, rr.y + 66.0, rr.w - 144.0, 20.0),
                 "坐标均为逻辑单位，scale 只用于 gfx 像素接口。", t.subtle);
    let rr = gui::row(c, 24.0);
    gui::caption(g, rr, "gfx::begin_screen + ui::render 由 gui::begin / gui::end 封装", t.subtle);
}

fn draw_run_hints(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "运行与测试", "共享启动助手 parse_options", gui::CardTone.Subtle);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 18.0);
    let args: const u8[:][4] = ["--headless", "--light", "--frames N", "--shot NAME"];
    var x = r1.x;
    for i in 0..4 { x += gui::kbd(g, x, r1.y, args[i]) + 6.0; }
    let r2 = gui::row(c, 18.0);
    gui::caption(g, r2, "无头模式渲染 2x 截图，用于回归测试与文档配图。", g.theme.muted);
}

fn draw_font_info(g: gui::Gui&, r: ui::Rect) {
    let cr = gui::card_titled(g, r, "字体与缩放", "create_with_font · set_scale", gui::CardTone.Outlined);
    var c = gui::col_in(cr, 6.0);
    let r1 = gui::row(c, 18.0);
    gui::caption(g, r1, "默认 Arial Unicode.ttf · 4 字号 11.5 / 13 / 15 / 21", g.theme.text);
    let r2 = gui::row(c, 18.0);
    gui::caption(g, r2, "字形集 GB2312 一级 3755 字 + 标点 · 可自定义 ranges", g.theme.muted);
}

fn menu_target() -> ui::Rect {
    return gui::rect(427.0, 1328.0, 345.0, 112.0);
}

fn draw_interaction(app: App&, g: gui::Gui&, x1: f32, x2: f32, x3: f32, cw: f32) {
    let t = g.theme;
    let y = 1254.0;
    let h = 202.0;

    // 1. Wheel + scrollable region
    let cr1 = gui::card_titled(g, gui::rect(x1, y, cw, h), "滚轮与滚动容器",
                               "scroll_begin / scroll_col / scroll_end", gui::CardTone.Default);
    let view = gui::rect(cr1.x, cr1.y, cr1.w, 108.0);
    gui::card(g, view, gui::CardTone.Subtle);
    let sc = gui::scroll_begin(g, view, 8.0 * 26.0, app.scroll_off);
    var c = gui::scroll_col(sc, 0.0);
    let rows: const u8[:][8] = ["滚动条目 01", "滚动条目 02", "滚动条目 03", "滚动条目 04",
                                 "滚动条目 05", "滚动条目 06", "滚动条目 07", "滚动条目 08"];
    for i in 0..8 {
        let rr = gui::row(c, 26.0);
        gui::label(g, gui::rect(rr.x + 10.0, rr.y, rr.w - 14.0, rr.h), rows[i]);
        gui::divider_h(g, rr.x, rr.y + rr.h - 1.0, rr.w);
    }
    gui::scroll_end(g, sc, app.scroll_off);
    gui::caption(g, gui::rect(cr1.x, cr1.y + 114.0, cr1.w, 18.0),
                 "鼠标悬停滚动 · 拖动右侧滑块 · 步长 24pt", t.muted);

    // 2. Right-click context menu
    let cr2 = gui::card_titled(g, gui::rect(x2, y, cw, h), "右键菜单",
                               "context_menu / right_click", gui::CardTone.Default);
    let target = menu_target();
    gui::card(g, target, gui::CardTone.Subtle);
    gui::caption(g, gui::rect(target.x + 12.0, target.y + 16.0, target.w - 24.0, 20.0),
                 "在此区域点击右键", t.text);
    gui::caption(g, gui::rect(target.x + 12.0, target.y + 44.0, target.w - 24.0, 20.0),
                 "左键选择菜单项或按 Esc 关闭", t.muted);
    if app.menu_sel.len > 0 {
        gui::caption(g, gui::rect(target.x + 12.0, target.y + 76.0, target.w - 24.0, 20.0),
                     str("上次选择：", app.menu_sel[..]), t.accent_text);
    }

    // 3. Keyboard focus traversal
    let cr3 = gui::card_titled(g, gui::rect(x3, y, cw, h), "键盘焦点遍历",
                               "Tab / Shift+Tab / Return / Space / Escape", gui::CardTone.Default);
    var c3 = gui::col_in(cr3, 8.0);
    let r1 = gui::row(c3, 20.0);
    var kx = r1.x;
    let keys1: const u8[:][3] = ["Tab", "Shift+Tab", "Return"];
    for i in 0..3 { kx += gui::kbd(g, kx, r1.y, keys1[i]) + 6.0; }
    let r2 = gui::row(c3, 20.0);
    var kx2 = r2.x;
    let keys2: const u8[:][3] = ["Space", "Escape", "← / →"];
    for i in 0..3 { kx2 += gui::kbd(g, kx2, r2.y, keys2[i]) + 6.0; }
    let r3 = gui::row(c3, 20.0);
    gui::caption(g, r3, "按 Tab 顺序聚焦所有控件，红色焦点环由 end() 统一绘制", t.muted);
    let r4 = gui::row(c3, 20.0);
    gui::caption(g, r4, "Return/Space 激活，文本框与滑块支持键盘输入", t.muted);
}

fn draw_app(app: App&, g: gui::Gui&) {
    var t = g.theme;
    let m: f32 = 24.0;

    // --- header -----------------------------------------------------------
    gui::text(g, gui::rect(m, 14.0, 520.0, 32.0), "gui · 组件全览", g.fonts.large, t.text, gui::Align.Left);
    gui::caption(g, gui::rect(m, 48.0, 760.0, 18.0),
                 "Goose / Goosy 即时模式 GUI 组件包 · 对照 Blood ui.kit · 一屏展示全部能力与交互",
                 t.muted);
    var bx = W - m;
    let dark_label: const u8[:] = if app.dark { "深色主题" } else { "浅色主题" };
    let bw = gui::badge_width(g, dark_label);
    bx -= bw;
    let _ = gui::badge(g, bx, 22.0, dark_label, gui::BadgeTone.Accent);
    bx -= 8.0;
    let b2w = 88.0;
    bx -= b2w;
    if gui::button(g, gui::rect(bx, 20.0, b2w, 30.0), "切换主题", gui::ButtonKind.Secondary) {
        app.dark = !app.dark;
        gui::set_theme(g, if app.dark { gui::theme_dark() } else { gui::theme_light() });
        t = g.theme;
        app.clicks += 1;
    }
    bx -= 8.0;
    let b3 = "即时模式";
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
    let menu_labels: const u8[:][3] = ["复制", "粘贴", "删除"];
    let picked = gui::context_menu(g, menu_target(), menu_labels[..], app.menu_open);
    if picked >= 0 {
        app.menu_sel.clear();
        app.menu_sel.append(menu_labels[picked]);
    }

    // --- footer -----------------------------------------------------------
    gui::divider_h(g, m, 1474.0, W - 2.0 * m);
    gui::caption(g, gui::rect(m, 1486.0, 760.0, 22.0),
                 "goosy run examples/showcase_zh.goose -- --headless [--light] · 所有控件均为即时模式，无保留树",
                 t.subtle);
    let foot = "Goosy / Goose";
    let fw = gui::badge_width(g, foot);
    let _ = gui::badge(g, W - m - fw, 1488.0, foot, gui::BadgeTone.Link);
}

fn main() {
    let opt = gui::parse_options("showcase-zh.png");
    let ok, scale = gui::open_screen("gui · 组件全览", W, H, opt);
    guard ok else { write_stderr("showcase_zh: cannot open screen\n"); return; }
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
