//! The drawer's menus.

use rune::{Color, El, Icon, PointerPress, Tx, el};
use rune_kit::{Menu as Popup, MenuEntry, MenuItem, Placement};

use super::{Dialog, Drawer, Menu, Submenu};
use crate::icons;
use crate::model::{Kind, When, source_apps};
use crate::shortcuts::Action;
use crate::theme::{BLUE, PINBOARD_COLORS, Theme, dot, hex, round};
use crate::wire::{Item, Request, Settings};

type Act = Box<dyn Fn(&mut Drawer, &mut Tx)>;

fn close(s: &mut Drawer) {
    s.menu = None;
    s.submenu = None;
}

fn entry(
    glyph: &'static Icon,
    label: impl Into<String>,
    act: impl Fn(&mut Drawer, &mut Tx) + 'static,
) -> MenuItem {
    MenuItem::new(label).icon(glyph).on_select_tx(move |s: &mut Drawer, tx: &mut Tx| {
        close(s);
        act(s, tx);
    })
}

/// An entry that opens `entries` beside it.
fn more_in(
    s: &Drawer,
    glyph: &'static Icon,
    label: &str,
    which: Submenu,
    entries: Vec<MenuEntry>,
) -> MenuItem {
    MenuItem::new(label).icon(glyph).submenu(entries, s.submenu == Some(which)).on_submenu(
        move |s: &mut Drawer, open| {
            if open {
                s.submenu = Some(which);
            } else if s.submenu == Some(which) {
                s.submenu = None;
            }
        },
    )
}

pub fn small_round(key: &str, glyph: &'static Icon, color: Color) -> El {
    round(key, glyph, color, 20.0)
}

/// Menus that open where the pointer is.
pub fn floating(s: &Drawer, theme: &Theme, layer: &mut Vec<El>) {
    let (menu, at) = match &s.menu {
        Some(Menu::Card(id, at)) => match s.item(id) {
            Some(item) => (card_menu(s, item), at),
            None => return,
        },
        Some(Menu::Board(id, at)) => match board_menu(s, id) {
            Some(menu) => (menu, at),
            None => return,
        },
        _ => return,
    };
    let PointerPress { x, y } = *at;
    let anchor = menu.trigger(el()).at(x, y).open(true).on_close(close).build(&theme.kit(), layer);
    layer.push(anchor);
}

fn card_menu(s: &Drawer, item: &Item) -> Popup {
    let id = || item.id.clone();
    let with = |act: fn(&mut Drawer, &str, &mut Tx)| {
        let id = item.id.clone();
        move |s: &mut Drawer, tx: &mut Tx| act(s, &id, tx)
    };
    let chord = |keys: &str| s.platform.chord(keys);
    let label = |action| s.keys.label(action, s.platform);
    let mut menu = Popup::new("card-menu").min_width(210.0).item(
        entry(&icons::CLIPBOARD, "Paste", |s, tx| s.paste_at(s.selected, false, tx))
            .shortcut(chord("enter")),
    );
    if item.is_text() {
        menu = menu.item(
            entry(&icons::TEXT, "Paste as Plain Text", |s, tx| s.paste_at(s.selected, true, tx))
                .shortcut(chord("shift+enter")),
        );
    }
    menu = menu
        .item(
            entry(&icons::COPY, "Copy", with(|s, id, tx| s.copy(id, false, tx)))
                .shortcut(label(Action::Copy)),
        )
        .separator();
    if item.is_text() {
        let edit = with(|s, id, _| s.ask(Dialog::Edit(id.into())));
        menu = menu.item(entry(&icons::PENCIL, "Edit…", edit).shortcut(label(Action::Edit)));
    }
    let rename = with(|s, id, _| s.ask(Dialog::Rename(id.into())));
    menu = menu
        .item(entry(&icons::CURSOR, "Rename…", rename).shortcut(label(Action::Rename)))
        .item(entry(&icons::STACK, "Add to Paste Stack", with(Drawer::add_to_stack)))
        .separator()
        .item(more_in(s, &icons::PIN, "Pin", Submenu::Pin, pin_entries(s, &id())))
        .separator()
        .item(
            entry(&icons::EYE, "Quick Look", |s, tx| s.preview(true, tx))
                .shortcut(label(Action::QuickLook)),
        );
    if let Some(url) = item.url() {
        menu = menu.item(open_link(url));
    }
    if let Some(path) = item.file_paths.as_ref().and_then(|paths| paths.first()) {
        menu = menu.item(reveal(s, path));
    }
    menu = menu.separator();
    let delete = with(|s, id, tx| s.send(Request::on("delete", id), tx));
    match s.current_board() {
        Some(board) => {
            let (item, board_id) = (id(), board.id.clone());
            let remove = move |s: &mut Drawer, tx: &mut Tx| s.pin(&item, &board_id, false, tx);
            menu.item(entry(&icons::UNPIN, format!("Remove from “{}”", board.name), remove))
                .item(entry(&icons::TRASH, "Delete Permanently", delete).danger(true))
        }
        None => {
            menu.item(entry(&icons::TRASH, "Delete", delete).danger(true).shortcut(chord("delete")))
        }
    }
}

fn open_link(url: &str) -> MenuItem {
    let url = url.to_owned();
    entry(&icons::COMPASS, "Open Link", move |s, tx| s.open_link(&url, tx))
}

fn reveal(s: &Drawer, path: &str) -> MenuItem {
    let path = path.to_owned();
    entry(&icons::FOLDER, s.platform.reveal_label(), move |s, tx| s.reveal(&path, tx))
}

impl Drawer {
    pub(super) fn open_link(&mut self, url: &str, tx: &mut Tx) {
        match tx.open_url(url) {
            Ok(()) => self.close(tx),
            Err(error) => self.say(format!("Can't open this link: {error}"), tx),
        }
    }

    pub(super) fn reveal(&mut self, path: &str, tx: &mut Tx) {
        match tx.reveal_path(path) {
            Ok(()) => self.close(tx),
            Err(error) => self.say(format!("Can't show this file: {error}"), tx),
        }
    }
}

/// Every Pinboard with a check on the ones holding `item`.
fn pin_entries(s: &Drawer, item: &str) -> Vec<MenuEntry> {
    let mut entries: Vec<MenuEntry> = s
        .boards
        .iter()
        .map(|board| {
            let (item, id) = (item.to_owned(), board.id.clone());
            MenuEntry::item(
                MenuItem::new(board.name.clone())
                    .key(format!("pin-{}", board.id))
                    .lead(dot(hex(&board.color_hex), 10.0))
                    .checked(s.is_in(&item, &board.id))
                    .on_select_tx(move |s: &mut Drawer, tx: &mut Tx| {
                        close(s);
                        s.toggle_pin(&item, &id, tx);
                    }),
            )
        })
        .collect();
    if !entries.is_empty() {
        entries.push(MenuEntry::Separator);
    }
    let item = item.to_owned();
    entries.push(MenuEntry::item(entry(&icons::PLUS, "Create Pinboard…", move |s, _| {
        s.ask(Dialog::NewBoard(Some(item.clone())));
    })));
    entries
}

fn board_menu(s: &Drawer, id: &str) -> Option<Popup> {
    let at = s.boards.iter().position(|board| board.id == id)?;
    let board = &s.boards[at];
    let with = |act: fn(&mut Drawer, &str, usize, &mut Tx)| -> Act {
        let id = board.id.clone();
        Box::new(move |s, tx| act(s, &id, at, tx))
    };
    let colors = PINBOARD_COLORS
        .iter()
        .map(|&(name, color)| {
            let id = board.id.clone();
            MenuEntry::item(
                MenuItem::new(name)
                    .lead(dot(hex(color), 10.0))
                    .checked(board.color_hex.eq_ignore_ascii_case(color))
                    .on_select_tx(move |s: &mut Drawer, tx: &mut Tx| {
                        close(s);
                        s.recolor(&id, color, tx);
                    }),
            )
        })
        .collect();
    let rename = with(|s, id, _, _| s.ask(Dialog::EditBoard(id.into())));
    let left = with(|s, id, at, tx| s.move_board(id, at.saturating_sub(1), tx));
    let right = with(|s, id, at, tx| s.move_board(id, at + 1, tx));
    let delete = with(|s, id, _, tx| s.send(Request::board("pinboardDelete", id), tx));
    Some(
        Popup::new("board-menu")
            .item(entry(&icons::PENCIL, "Rename Pinboard…", rename))
            .item(more_in(s, &icons::PALETTE, "Color", Submenu::Color, colors))
            .item(entry(&icons::LEFT, "Move Left", left).aria_disabled(at == 0))
            .item(entry(&icons::RIGHT, "Move Right", right).aria_disabled(at + 1 == s.boards.len()))
            .separator()
            .item(entry(&icons::TRASH, "Delete Pinboard", delete).danger(true)),
    )
}

/// The "…" button and its menu.
pub fn more(s: &Drawer, theme: &Theme, layer: &mut Vec<El>) -> El {
    let on = |setting: Option<bool>| setting == Some(true);
    let settings = &s.settings;
    let toggle = |label: &str, glyph, now: bool, set: fn(bool) -> Settings| {
        entry(glyph, label, move |s, tx| s.change(set(!now), tx)).checked(now)
    };
    let trigger = round("more", &icons::DOTS, theme.muted, 28.0)
        .hover_fill(theme.ink(0.08))
        .label("More options");
    Popup::new("more")
        .trigger(trigger)
        .placement(Placement::TopEnd)
        .open(s.menu == Some(Menu::More))
        .on_toggle(|s: &mut Drawer| s.toggle_menu(Menu::More))
        .on_close(close)
        .item(
            entry(&icons::COMPOSE, "New Text Item…", |s, _| s.ask(Dialog::New))
                .shortcut(s.keys.label(Action::New, s.platform)),
        )
        .item(
            entry(&icons::STACK, "Paste Stack", Drawer::toggle_stack)
                .shortcut(s.keys.label(Action::PasteStack, s.platform)),
        )
        .separator()
        .item(toggle("Plain Text Mode", &icons::TEXT, on(settings.plain_text_mode), |on| {
            Settings { plain_text_mode: Some(on), ..Settings::default() }
        }))
        .item(toggle("Compact Mode", &icons::GRID, on(settings.compact_mode), |on| Settings {
            compact_mode: Some(on),
            ..Settings::default()
        }))
        .item(toggle("Pause Capturing", &icons::PAUSE, on(settings.is_paused), |on| Settings {
            is_paused: Some(on),
            ..Settings::default()
        }))
        .separator()
        .item(entry(&icons::TRASH, "Clear History…", |s, _| s.ask(Dialog::Clear)).danger(true))
        .item(
            entry(&icons::GEAR, "Settings…", Drawer::open_settings)
                .shortcut(s.platform.chord("mod+,")),
        )
        .item(entry(&icons::POWER, "Quit", |_, tx| tx.quit()))
        .build(&theme.kit(), layer)
}

/// The filter button in the search bar and its menu.
pub fn filters(s: &Drawer, theme: &Theme, layer: &mut Vec<El>) -> El {
    fn change(set: impl Fn(&mut Drawer) + 'static) -> impl Fn(&mut Drawer, &mut Tx) + 'static {
        move |s, tx| {
            set(s);
            s.start_over(tx);
        }
    }
    let filter = &s.filter;
    let kinds = Kind::ALL
        .iter()
        .map(|&kind| {
            let pick = move |s: &mut Drawer, tx: &mut Tx| s.toggle_kind(kind, tx);
            MenuEntry::item(
                entry(icons::of(kind), kind.name(), pick).checked(filter.kind == Some(kind)),
            )
        })
        .collect();
    let apps: Vec<MenuEntry> = source_apps(&s.items)
        .into_iter()
        .map(|app| {
            let active = filter.app.as_ref() == Some(&app);
            let name = app.clone();
            let pick = change(move |s| s.filter.app = (!active).then(|| app.clone()));
            MenuEntry::item(entry(&icons::APP, name, pick).checked(active))
        })
        .collect();
    let dates = When::ALL
        .iter()
        .map(|&when| {
            let active = filter.when == Some(when);
            let pick = change(move |s| s.filter.when = (!active).then_some(when));
            MenuEntry::item(entry(&icons::CALENDAR, when.name(), pick).checked(active))
        })
        .collect();
    let color = if filter.has_chips() { BLUE } else { theme.muted };
    let trigger = small_round("filters", &icons::FILTER, color)
        .hover_fill(theme.ink(0.08))
        .label("Filter results");
    let mut menu = Popup::new("filters")
        .trigger(trigger)
        .placement(Placement::TopEnd)
        .open(s.menu == Some(Menu::Filters))
        .on_toggle(|s: &mut Drawer| s.toggle_menu(Menu::Filters))
        .on_close(close)
        .item(
            entry(&icons::PIN, "Pinned Only", change(|s| s.filter.pinned = !s.filter.pinned))
                .checked(filter.pinned),
        )
        .separator()
        .item(more_in(s, &icons::GRID, "Content Type", Submenu::Kind, kinds));
    if !apps.is_empty() {
        menu = menu.item(more_in(s, &icons::APP, "Source App", Submenu::App, apps));
    }
    menu = menu.item(more_in(s, &icons::CALENDAR, "Date", Submenu::Date, dates));
    if filter.is_active() {
        menu =
            menu.separator().item(entry(&icons::CLOSE, "Clear All Filters", Drawer::clear_filters));
    }
    menu.build(&theme.kit(), layer)
}

/// The preview's Pin button and its menu.
pub fn pin_button(s: &Drawer, item: &Item, theme: &Theme, layer: &mut Vec<El>) -> El {
    let menu = Menu::Pin(item.id.clone());
    let open = s.menu.as_ref() == Some(&menu);
    let mut popup = Popup::new("preview-pin")
        .trigger(theme.icon_label("preview-pin-button", &icons::PIN, "Pin", |_: &mut Drawer| {}))
        .placement(Placement::TopStart)
        .open(open)
        .on_toggle(move |s: &mut Drawer| s.toggle_menu(menu.clone()))
        .on_close(close);
    for entry in pin_entries(s, &item.id) {
        popup = match entry {
            MenuEntry::Item(item) => popup.item(*item),
            _ => popup.separator(),
        };
    }
    popup.build(&theme.kit(), layer)
}

/// Picks the Pinboard a new item goes to.
pub fn destination(s: &Drawer, theme: &Theme, layer: &mut Vec<El>) -> El {
    let chosen = s.boards.iter().find(|board| Some(&board.id) == s.form.board.as_ref());
    let label = chosen.map_or("Clipboard Only", |board| &board.name);
    let trigger = theme.button("destination-button", label, |_: &mut Drawer| {}).h(30.0);
    let pick = |id: Option<String>| {
        move |s: &mut Drawer| {
            close(s);
            s.form.board.clone_from(&id);
        }
    };
    let mut popup = Popup::new("destination")
        .trigger(trigger)
        .open(s.menu == Some(Menu::Destination))
        .on_toggle(|s: &mut Drawer| s.toggle_menu(Menu::Destination))
        .on_close(close)
        .item(MenuItem::new("Clipboard Only").checked(chosen.is_none()).on_select(pick(None)));
    for board in &s.boards {
        popup = popup.item(
            MenuItem::new(board.name.clone())
                .key(format!("to-{}", board.id))
                .lead(dot(hex(&board.color_hex), 10.0))
                .checked(chosen == Some(board))
                .on_select(pick(Some(board.id.clone()))),
        );
    }
    popup.build(&theme.kit(), layer)
}
