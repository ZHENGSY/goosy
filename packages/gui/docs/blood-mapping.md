# Blood `ui` / `ui.kit` → `gui` mapping

`gui` is a small immediate-mode kit modelled on Blood's `ui` + `ui.kit`
(the zinc neutrals with `#dc2626` accent, the same radii, spacing, type sizes
and state overlays). This page records what was kept, what was simplified,
and what is not implemented, so you can port a Blood screen or know what to
expect before reaching for a component.

Sources used for the reference numbers: Blood `pkg/ui` README, the `ui.kit`
sources under the Blood package cache (`button`, `badge`, `card`, `surface`,
`progress`, `feedback`, `controls`, `checkbox`, `radio`, `switch`, `tabs`,
`slider`), and the `netScan` Blood app (`gui.blood`, `gui-report.png`).

## Model

| Blood | gui |
|---|---|
| Retained view tree: `draw(state, v: View<Msg>)`, messages handled in `on(state, msg, cmds)` | Immediate mode: `while gui::begin(g) { draw_app(app, g); gui::end(g); }`; widgets return booleans/indices and `draw_app` mutates `app` directly |
| Components are keyed nodes (`v.button("add", ...)`) with layout containers (`col`, `row`, `grid`, `scroll`) | Components are functions taking an explicit `ui::Rect`; layout is manual (`Col` cursor, arithmetic, or `scroll_begin`/`scroll_col`/`scroll_end`) |
| Automatic keyboard focus, Tab traversal, animations, commands, timers | Tab/Shift+Tab focus traversal, Return/Space activation, Escape, arrow keys on sliders, right-click menus and wheel scrolling are implemented; no animations, commands or timers (draw each frame and keep state in your own struct) |
| Text fields with undo/history, multi-line editor | Single-line `field<T>` over a limited `u8` buffer (Nuklear edit box) |
| System fonts, shaping, icons (`v.icon`) | One `.ttf` baked into a glyph atlas (`Arial Unicode.ttf`, GB2312 level-1 subset); no icons, no bold face |

## Components

Status: **same** = same visual recipe and metrics; **simplified** = same look
but fewer options; **missing** = not implemented.

| Blood `ui.kit` | gui | Status and notes |
|---|---|---|
| `button` (`Primary/Secondary/Ghost/Danger`, `Sm/Md/Lg`) | `button`, `button_sized`, `button_at` | Same fill/text/border colours, radius 6, hover 7 % / pressed 14 %, metrics 26/32/40, pads (8,4)/(12,6)/(16,9). Simplified: no `disabled` (45 % opacity), no icon slot (`icon_button`), `Lg` label uses the 15 pt face instead of 14 pt. `button_at` does not return the click. |
| `badge` (`Neutral/Accent/Ok/Warn/Danger/Link`) | `badge` | Same: tone fill at 14 %, radius 4, pad (6,2), ~11 pt medium (here 11.5 pt `small`). Returns width. No interactive/dismissible variant. |
| `card` (`Default/Elevated/Outlined/Subtle`) | `card`, `card_titled` | Same tones, radius 8, pad 16, gap 10. `card_titled` title is 15 pt regular (Blood 14 pt semibold) and subtitle 11.5 pt (Blood 12 pt). Cards are not clickable on their own — wrap with `interact`/`on_click` style code if needed. |
| `divider` | `divider_h`, `divider_v` | Same: 1 pt `subtle` at 22 %. |
| `progress` (`progress_bar`, `meter`, `spinner`) | `progress_bar`, `meter` | Same capsule track (caller picks height; 6 pt convention), `subtle` 30 % track, accent fill, Ok/Warn/Danger thresholds. `spinner` is missing. |
| `checkbox` | `checkbox` | Same 16 pt box, radius 4, row 28, gap 8, accent fill + white tick, `subtle` 80 % edge (1.5 pt). No disabled state; caller owns the bool. |
| `radio` | `radio` | Same 16 pt ring, 8 pt dot, row 28, gap 8, accent selected. No group container — call `radio` per row. |
| `switch` (`Regular`, `Compact`) | `switch`, `switch_sized` | Same metrics 44×20/thumb 26 and 36×22/thumb 18, row 42; track `subtle` 40 % off / accent on; thumb `text` on dark, `bg` on light. |
| `tabs` (`Underline`, `Pill`) | `tabs` | Same variants and colours (accent 14 % pill, 2 pt underline + 1 pt baseline). Simplified: equal-width across the given rect instead of intrinsic label widths; returns clicked index. |
| `segments_choice` | `segments` | Same: radius 9 track (`bg` fill, `subtle` 18 % border), items inset 2 pt radius 7, selected fill `border`, 11.5 pt labels (Blood 12 pt). Equal-width across the rect. |
| `slider` | `slider` | Same: callers pass the rect (24 pt convention), 4 pt track, 16 pt thumb, `step` snapping, `min/max`. Arrow keys adjust a focused slider by `step`; no `disabled`, no width default (Blood `width: 180`). |
| `feedback` (`callout`, `toast`, `empty_state`) | `callout`, `toast`, `empty_state` | Same composition: tone fill `over(surface, fg, 0.14)`, border 45 %, 3 pt left bar, symbol `i ✓ ! ×`, title in tone colour, message muted. Title is 13 pt regular (Blood semibold); no wrapping, caller sizes the rect. |
| `field` | `field<T>` | Same look via Nuklear styles: `bg` fill, 1 pt `border`, radius 6, padding (10,6), 13 pt text, accent-tinted selection. Simplified: single-line only, `EDIT_SIG_ENTER` always on, no label/validation decoration. |
| `surface` helpers (`kit_theme`, `section_heading`, …) | theme fields, `section_heading`, `card`, `divider_*` | `kit_theme` ≈ `theme_dark()/theme_light()`; `section_heading` is 11.5 pt muted. |
| `accordion`, `avatar`, `dialog`, `drawer`, `popover`, `select`, `skeleton`, `tooltip`, `rolling_number` | `context_menu` (partial) | Missing except a right-click `context_menu` for `menu`-style popups; compose the rest with `card` + `interact` + `push_clip`, or use the underlying `ui` module directly. |

## Look and feel numbers kept

- Radii: 6 (buttons, fields, callouts, pills), 8 (cards), 9 (segments track),
  7 (segment item, not used elsewhere), 4 (badges, key caps, checkboxes).
- Overlays: hover `wash(7 %)`, pressed `wash(14 %)` — white on dark themes,
  black on light. Borders: 1 pt at 22–45 % alpha depending on component.
- Type: 11.5 pt small, 13 pt body, 15 pt title, 21 pt large display number.
  No bold/italic/semibold face is baked.
- Feedback palette: dark Info `#93baed` / Ok `#7ccd8e` / Warn `#e0ae57` /
  Danger `#fb9890`; light `#215da5` / `#206b38` / `#7e4f04` / `#8e3e3a`.
- Accent `#dc2626` in both themes; `accent_text` `#f87171` (dark) /
  `#b91c1c` (light) for small text on surfaces.

## Examples

| Blood | gui example | What it shows |
|---|---|---|
| Counter ("A first app" in the `ui` README) | `examples/counter.goose` | State struct, label, two buttons, the frame loop |
| `ui.checklist` | `examples/checklist.goose` | List state in a fixed array, text field + Enter, checkboxes, filter tabs, progress footer, empty state |
| `ui.smoke` showcase | `examples/gallery.goose` | Every component in a grid, dark and `--light` themes, runtime theme switch |
| `netScan` app (`gui.blood`, `gui-report.png`) | `examples/netscan.goose` | Two-column dashboard: task form, segmented protocol picker, progress card, report card with badges and port rows |
| — (new, composed from kit parts) | `examples/settings.goose` | Tabs, form rows, validation callout, live summary sidebar, palette swatches, save toast |
| — (full-capability showcase) | `examples/showcase_zh.goose`, `examples/showcase_en.goose` | Every widget plus right-click context menu, wheel scroll region and keyboard focus ring |

`examples/settings.goose` is not a port of a Blood example; it was written to
exercise the form controls together. The other four mirror Blood's example
library / netScan reference app.

## Testing

Blood's `ui.FakeShell` + `ui.OutlineText` run the same `draw`/`on` without a
window. `gui` tests do the same at the `gfx` level: `gfx::open_headless`
creates an offscreen 2x screen, `gfx::inject_mouse` / `gfx::inject_key` / `gfx::inject_text`
inject events, and the test asserts the state the widgets reported.

- `tests/test_gui.goose`: button, checkbox, switch, segments, text field,
  slider, radio, tabs.
- `tests/test_widgets.goose`: tab/radio/compact-switch clicks, slider
  snapping, `button_at` width, `card_titled` content rect, `set_theme` and
  `set_scale`.
- `tests/test_input.goose`: Tab / Shift+Tab focus order and wrap, Return/Space
  activation, Escape, keyboard text entry, slider arrow keys, wheel scrolling
  and right-click context menu selection.
