//! The bar above the cards: Pinboard tabs or Power Search in the middle, status and the overflow
//! menu at the right.

use rune::{Color, El, Icon, PayloadHover, PointerEvent, PointerPress, TextStyle, Tx};
use rune::{el, icon, row, text};

use super::cards::Dragged;
use super::menus::small_round;
use super::{Dialog, Drawer, Menu, SEARCH, menus};
use crate::shortcuts::Action;
use crate::theme::{BLUE, FIELD, ORANGE, Theme, dot, hex};
use crate::wire::{Pinboard, Settings};
use crate::{icons, model};

pub fn view(s: &Drawer, theme: &Theme, layer: &mut Vec<El>) -> El {
    let middle = if s.search_visible() { search(s, theme, layer) } else { tabs(s, theme) };
    let side = || row().grow(1.0).min_w(8.0).items_center();
    let right = side().justify_end().gap(8.0).children(status(s, theme));
    row()
        .key("top-bar")
        .w_full()
        .h(40.0)
        .px(16.0)
        .gap(8.0)
        .items_center()
        .child(side())
        .child(middle.shrink())
        .child(right.child(menus::more(s, theme, layer)))
}

fn tabs(s: &Drawer, theme: &Theme) -> El {
    let active = s.board.is_none();
    let clock = icon(&icons::HISTORY, 14.0).color(if active { theme.text } else { theme.muted });
    let mut clipboard = tab("tab-clipboard", "Clipboard", clock, active, theme)
        .on_press(|s: &mut Drawer, tx: &mut Tx| s.show_board(None, tx));
    if active {
        clipboard = clipboard.fill(theme.ink(0.10));
    }
    let boards = row()
        .key("pinboards")
        .gap(4.0)
        .shrink()
        .max_w(720.0)
        .scroll_x()
        .scroll_x_wheel(true)
        .children(s.boards.iter().map(|board| board_tab(s, board, theme)));
    let find = format!("Search ({})", s.keys.label(Action::Search, s.platform));
    row()
        .gap(6.0)
        .items_center()
        .child(theme.round("open-search", &icons::SEARCH, &find, |s: &mut Drawer, tx: &mut Tx| {
            s.start_search("", tx);
        }))
        .child(clipboard)
        .child(boards)
        .child(new_board(theme))
}

fn new_board(theme: &Theme) -> El {
    theme.round("new-board", &icons::PLUS, "New Pinboard", |s: &mut Drawer, _: &mut Tx| {
        s.ask(Dialog::NewBoard(None));
    })
}

fn tab(key: &str, name: &str, mark: El, active: bool, theme: &Theme) -> El {
    let label = text(name.to_owned())
        .font(TextStyle::new(13.0, if active { 600.0 } else { 400.0 }))
        .color(if active { theme.text } else { theme.muted });
    row()
        .key(key)
        .role("tab")
        .label(name.to_owned())
        .checked(active)
        .hit()
        .h(27.0)
        .px(10.0)
        .gap(6.0)
        .items_center()
        .radius(13.5)
        .hover_fill(theme.ink(0.06))
        .child(mark)
        .child(label)
}

fn mark(color: Color, size: f32, active: bool) -> El {
    let dot = dot(color, size);
    if active { dot.border(1.0, Color::WHITE.alpha(0.85)) } else { dot }
}

fn board_tab(s: &Drawer, board: &Pinboard, theme: &Theme) -> El {
    let color = hex(&board.color_hex);
    let active = s.board.as_deref() == Some(&board.id);
    let key = format!("tab-{}", board.id);
    let tab = tab(&key, &board.name, mark(color, 9.0, active), active, theme);
    let tab = if s.drop_on.as_deref() == Some(&board.id) {
        tab.fill(color.alpha(0.25)).border(1.5, color)
    } else if active {
        tab.fill(color.alpha(0.16)).border(1.0, color.alpha(0.55))
    } else {
        tab
    };
    board_target(tab, board)
}

/// A Pinboard's dot beside the search field.
fn board_dot(s: &Drawer, board: &Pinboard, theme: &Theme) -> El {
    let color = hex(&board.color_hex);
    let active = s.board.as_deref() == Some(&board.id);
    let target = el()
        .key(format!("tab-{}", board.id))
        .role("tab")
        .label(board.name.clone())
        .help(board.name.clone())
        .checked(active)
        .hit()
        .size(22.0, 22.0)
        .radius(11.0)
        .center()
        .hover_fill(theme.ink(0.06))
        .child(mark(color, 10.0, active));
    let target = if s.drop_on.as_deref() == Some(&board.id) {
        target.fill(color.alpha(0.25))
    } else if active {
        target.fill(theme.ink(0.11))
    } else {
        target
    };
    board_target(target, board)
}

/// What pressing, right-clicking and dropping a card on a Pinboard do.
fn board_target(target: El, board: &Pinboard) -> El {
    let (pressed, menu, over, dropped) =
        (board.id.clone(), board.id.clone(), board.id.clone(), board.id.clone());
    target
        .on_press(move |s: &mut Drawer, tx: &mut Tx| s.toggle_board(&pressed, tx))
        .on_secondary_press(move |s: &mut Drawer, at: PointerPress, _| {
            s.toggle_menu(Menu::Board(menu.clone(), at));
        })
        .on_payload_hover(move |s: &mut Drawer, hover: &PayloadHover, _| {
            if hover.over() {
                s.drop_on = Some(over.clone());
            } else if s.drop_on.as_ref() == Some(&over) {
                s.drop_on = None;
            }
        })
        .on_payload_drop_as(move |s: &mut Drawer, card: &Dragged, _: PointerEvent, tx| {
            s.drop_on = None;
            s.pin(&card.0, &dropped, true, tx);
        })
}

fn search(s: &Drawer, theme: &Theme, layer: &mut Vec<El>) -> El {
    let filter = &s.filter;
    let mut bar = row()
        .key("search-bar")
        .hit()
        .w(500.0)
        .shrink()
        .h(32.0)
        .px(11.0)
        .gap(6.0)
        .items_center()
        .radius(16.0)
        .fill(theme.ink(0.06))
        .border(2.0, if s.searching { BLUE } else { theme.ink(0.14) })
        .child(icon(&icons::SEARCH, 15.0).color(theme.muted))
        .on_press(|s: &mut Drawer, tx: &mut Tx| s.start_search("", tx));
    let mut chip = |key: &str, glyph, name: &str, remove: fn(&mut model::Filter)| {
        let remove = move |s: &mut Drawer, tx: &mut Tx| {
            remove(&mut s.filter);
            s.start_over(tx);
        };
        let close = el()
            .key(format!("remove-{key}"))
            .role("button")
            .label(format!("Remove {name} filter"))
            .hit()
            .size(16.0, 16.0)
            .radius(8.0)
            .center()
            .hover_fill(theme.ink(0.12))
            .child(icon(&icons::CLOSE, 9.0).color(theme.muted))
            .on_press(remove);
        let chip = capsule(&format!("chip-{key}"), glyph, name, theme.text)
            .pr(4.0)
            .fill(theme.ink(0.11))
            .child(close);
        bar = std::mem::replace(&mut bar, el()).child(chip);
    };
    if filter.pinned {
        chip("pinned", &icons::PIN, "Pinned", |filter| filter.pinned = false);
    }
    if let Some(kind) = filter.kind {
        chip("kind", icons::of(kind), kind.name(), |filter| filter.kind = None);
    }
    if let Some(app) = &filter.app {
        chip("app", &icons::APP, app, |filter| filter.app = None);
    }
    if let Some(when) = filter.when {
        chip("when", &icons::CALENDAR, when.name(), |filter| filter.when = None);
    }
    let field = rune::text_input(&s.query, FIELD)
        .key(SEARCH)
        .single_line()
        // Chips say what is being searched, and leave little room.
        .placeholder(if filter.has_chips() { "" } else { "Search Clipboard…" }, theme.faint)
        .color(theme.text)
        .grow(1.0)
        .min_w(60.0)
        .on_edit(|s: &mut Drawer| &mut s.query)
        .on_input_change(|s: &mut Drawer, tx| s.search_changed(tx));
    let clear = small_round("close-search", &icons::CLOSE, theme.muted)
        .fill(theme.ink(0.08))
        .label("Clear and close search")
        .help("Clear and Close Search")
        .on_press(|s: &mut Drawer, tx: &mut Tx| s.stop_search(tx));
    let bar = bar.child(field).child(clear).child(menus::filters(s, theme, layer));

    let active = s.board.is_none();
    let clock = small_round(
        "tab-clipboard",
        &icons::HISTORY,
        if active { theme.text } else { theme.muted },
    )
    .size(24.0, 24.0)
    .radius(12.0)
    .label("Clipboard")
    .help("Clipboard")
    .on_press(|s: &mut Drawer, tx: &mut Tx| s.show_board(None, tx));
    let clock = if active { clock.fill(theme.ink(0.11)) } else { clock };
    row()
        .gap(6.0)
        .items_center()
        .child(bar)
        .child(clock.ml(4.0))
        .children(s.boards.iter().map(|board| board_dot(s, board, theme)))
        .child(new_board(theme))
}

fn capsule(key: &str, glyph: &'static Icon, label: &str, color: Color) -> El {
    row()
        .key(key)
        .h(22.0)
        .px(8.0)
        .gap(4.0)
        .items_center()
        .radius(11.0)
        .child(icon(glyph, 12.0).color(color))
        .child(text(label.to_owned()).font(TextStyle::new(11.5, 550.0)).color(color))
}

/// Things that need attention: no permission to paste, capture paused, a running Paste Stack.
fn status(s: &Drawer, theme: &Theme) -> Vec<El> {
    let button = |pill: El, help: &str| pill.role("button").hit().help(help.to_owned());
    let mut shown = Vec::new();
    let pastes = s.settings.paste_automatically != Some(false);
    if s.platform == crate::platform::Platform::Mac && !s.trusted && pastes {
        let pill = capsule("enable-paste", &icons::WARNING, "Enable Paste", Color::WHITE);
        shown.push(
            button(pill.fill(ORANGE), "Pasto needs the Accessibility permission to paste for you")
                .on_press(|s: &mut Drawer, tx: &mut Tx| s.open_settings(tx)),
        );
    }
    if s.settings.is_paused == Some(true) {
        let pill = capsule("resume", &icons::PLAY, "Paused", Color::WHITE).fill(ORANGE);
        shown.push(button(pill, "Resume Capturing").on_press(|s: &mut Drawer, tx: &mut Tx| {
            s.change(Settings { is_paused: Some(false), ..Settings::default() }, tx);
        }));
    }
    let queued = s.stack.items.len();
    if s.stack.is_active || queued > 0 {
        let color = if s.stack.is_active { Color::WHITE } else { theme.text };
        let fill = if s.stack.is_active { BLUE } else { theme.ink(0.11) };
        let pill = capsule("stack", &icons::STACK, &queued.to_string(), color).fill(fill);
        let help = format!("Toggle Paste Stack ({})", s.keys.label(Action::PasteStack, s.platform));
        shown.push(button(pill, &help).on_press(Drawer::toggle_stack));
    }
    shown
}
