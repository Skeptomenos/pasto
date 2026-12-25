//! The drawer's frame: the panel at the bottom of the screen, and what floats above it.

use rune::{
    Color, Cursor, Cx, El, Phase, Spring, SpringPair, SystemMaterial, TextStyle, Transition, Tx,
    col, el, row, text,
};

use super::{
    CLOSING, Daemon, Drawer, MAX_HEIGHT, MIN_HEIGHT, cards, dialogs, menus, preview, top_bar,
};
use crate::icons;
use crate::theme::{BLUE, Theme, hex};
use crate::wire::Settings;

/// The panel's distance from the screen's sides and bottom.
const SIDE: f32 = 12.0;
const BOTTOM: f32 = 10.0;
/// The first card's distance from the panel's edge.
pub const CARDS_X: f32 = 18.0;
/// How far the panel slides.
const SLIDE: f32 = 28.0;

/// The panel comes in over 0.18 s and leaves over 0.12 s.
fn slide() -> Transition {
    Transition::offset(0.0, SLIDE)
        .combined(Transition::opacity())
        .springs(SpringPair::new(Spring::new(0.18, 0.0), Spring::new(CLOSING, 0.0)))
}

pub fn view(s: &Drawer, cx: &mut Cx<Drawer>) -> El {
    let theme = Theme::new(cx.system_dark());
    let mut layer = Vec::new();
    let [left, right, bottom] = s.dock_on(cx.window_size());
    let mut root = el().key("screen").w_full().h_full().on_key_preview(super::keys::press);
    #[cfg(any(test, debug_assertions))]
    if s.backdrop {
        root = root.child(super::scenes::desktop(theme.dark));
    }
    if s.open {
        // Pressing beside the panel closes it.
        root = root.child(
            el().key("outside").hit().pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0)).on_press(
                |s: &mut Drawer, tx: &mut Tx| {
                    if s.previewing { s.previewing = false } else { s.close(tx) }
                },
            ),
        );
        root = root.child(
            panel(s, &theme, &mut layer)
                .pin(Some(left + SIDE), None, Some(right + SIDE), Some(bottom + BOTTOM))
                .transition(slide()),
        );
        if s.previewing {
            let above = bottom + BOTTOM + s.height() + 16.0;
            root = root.child(preview::view(s, &theme, above, cx.window_size(), &mut layer));
        }
        if let Some(dialog) = &s.dialog {
            // The dialog goes under its own menus.
            let mut above = Vec::new();
            layer.push(dialogs::view(s, dialog, &theme, &mut above));
            layer.append(&mut above);
        }
        menus::floating(s, &theme, &mut layer);
    }
    rune_kit::root(root, layer)
}

fn panel(s: &Drawer, theme: &Theme, layer: &mut Vec<El>) -> El {
    let glass = s.settings.use_transparent_background != Some(false);
    let body = match s.daemon {
        Daemon::Offline => offline(theme),
        Daemon::Connecting if s.items.is_empty() => el().w_full().grow(1.0),
        _ if s.shown.is_empty() => empty(s, theme),
        _ => cards::carousel(s, theme),
    };
    let mut panel = col()
        .key("panel")
        .hit()
        .h(s.height())
        .radius(20.0)
        .continuous_corners()
        .fill(theme.panel.alpha(if glass { 0.90 } else { 1.0 }))
        .border(1.0, theme.panel_edge)
        .shadow(8.0, 26.0, theme.shadow)
        .child(resize_handle(theme, s.grip != 0.0))
        .child(top_bar::view(s, theme, layer))
        .child(body);
    if glass {
        panel = panel.system_material(SystemMaterial::Popover);
    }
    if let Some(notice) = &s.notice {
        panel = panel.child(notice_pill(notice, theme));
    }
    panel
}

fn resize_handle(theme: &Theme, held: bool) -> El {
    let bar = el().size(38.0, 3.0).radius(1.5).fill(theme.ink(if held { 0.28 } else { 0.10 }));
    el().key("resize").hit().w_full().h(8.0).center().cursor(Cursor::ResizeNs).child(bar).on_drag(
        |s: &mut Drawer, drag, tx| {
            tx.instant();
            let y = drag.window_point()[1];
            if drag.phase == Phase::Down {
                // Dragging up by one point makes the panel one point taller.
                s.grip = y + s.height();
                return;
            }
            let height = (s.grip - y).clamp(MIN_HEIGHT, MAX_HEIGHT).round() as i64;
            s.settings.drawer_height = Some(height);
            if drag.phase == Phase::Up {
                s.grip = 0.0;
                s.change(Settings { drawer_height: Some(height), ..Settings::default() }, tx);
            }
        },
    )
}

fn notice_pill(notice: &str, theme: &Theme) -> El {
    let label = text(notice.to_owned())
        .font(TextStyle::new(12.0, 500.0))
        .color(if theme.dark { Color::BLACK } else { Color::WHITE })
        .truncate();
    row()
        .key("notice")
        .role("status")
        .pin(Some(24.0), None, Some(24.0), Some(24.0))
        .justify_center()
        .child(
            el().max_w(560.0)
                .shrink()
                .px(12.0)
                .py(6.0)
                .radius(14.0)
                .fill(if theme.dark { Color::WHITE.alpha(0.92) } else { Color::BLACK.alpha(0.80) })
                .child(label),
        )
        .transition(Transition::opacity())
}

fn centred(content: El) -> El {
    col().w_full().grow(1.0).center().pb(16.0).child(content)
}

fn offline(theme: &Theme) -> El {
    centred(theme.nothing(
        &icons::PLUG,
        "Pasto Isn't Running",
        "The background service that keeps your history isn't answering. Start Pasto and this \
         reconnects by itself.",
    ))
}

fn empty(s: &Drawer, theme: &Theme) -> El {
    if s.filter.is_active() {
        return centred(
            theme
                .nothing(
                    &icons::SEARCH,
                    "No Matching Items",
                    "Try a different search or remove one of your filters.",
                )
                .child(
                    theme
                        .primary("clear-filters", "Clear Filters", |s: &mut Drawer, tx: &mut Tx| {
                            s.clear_filters(tx);
                        })
                        .mt(4.0),
                ),
        );
    }
    if let Some(board) = s.current_board() {
        let color = hex(&board.color_hex);
        return centred(
            theme
                .nothing(
                    &icons::PIN,
                    &format!("No Items in {}", board.name),
                    "Drag a card onto this Pinboard's tab, or right-click a card and choose Pin.",
                )
                .child(el().size(28.0, 4.0).radius(2.0).fill(color).mt(4.0)),
        );
    }
    centred(theme.nothing(
        &icons::CLIPBOARD,
        "Clipboard is Empty",
        "Copy text, links, images, colors or files and they will appear here.",
    ))
}

/// Room for a blue line just outside `content`, drawn while it is `selected`. The nesting stays
/// the same either way, so that a double-click whose first click selects still counts as one.
pub fn ringed(content: El, radius: f32, selected: bool) -> El {
    let ring = el()
        .pin(Some(-2.5), Some(-2.5), Some(-2.5), Some(-2.5))
        .radius(radius + 2.5)
        .continuous_corners()
        .border(2.5, BLUE);
    el().child(content).children(selected.then_some(ring))
}
