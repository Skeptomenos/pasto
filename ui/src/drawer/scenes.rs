//! Named states for `--scene`, with fixed data and a drawn desktop behind the drawer.

use rune::{Color, El, PointerPress, Tx, el};

use super::{Dialog, Drawer, Link, Menu, Submenu};
use crate::client::Signal;
use crate::fake::{Fake, NOW};
use crate::link::Linked;
use crate::model::{Kind, When};
use crate::platform::Platform;
use crate::theme::hex;
use crate::wire::Settings;

type Scene = (&'static str, fn(&mut Drawer));

pub const ALL: &[Scene] = &[
    ("home", |s| sample(s, Platform::Linux)),
    ("home-mac", |s| {
        sample(s, Platform::Mac);
        s.trusted = false;
    }),
    // The kind's symbol stands in for an app without an icon.
    ("no-app-icons", |s| {
        let mut fake = Fake::sample();
        fake.items.iter_mut().for_each(|item| item.source_app_bundle_id = None);
        connect(s, fake, Platform::Linux);
        s.preview(true, &mut Tx::default());
    }),
    // Starts hidden, for scripts that open it.
    ("closed", |s| {
        sample(s, Platform::Linux);
        s.open = false;
    }),
    ("compact", |s| {
        sample(s, Platform::Linux);
        change(s, Settings { compact_mode: Some(true), ..Settings::default() });
    }),
    ("short", |s| {
        sample(s, Platform::Linux);
        change(s, Settings { drawer_height: Some(196), ..Settings::default() });
    }),
    ("opaque", |s| {
        sample(s, Platform::Linux);
        change(s, Settings { use_transparent_background: Some(false), ..Settings::default() });
    }),
    ("status", |s| {
        sample(s, Platform::Linux);
        change(s, Settings { is_paused: Some(true), ..Settings::default() });
        let ids: Vec<String> = s.items[..3].iter().map(|item| item.id.clone()).collect();
        for id in ids {
            s.add_to_stack(&id, &mut Tx::default());
        }
        s.say("Paste failed: wtype is not installed", &mut Tx::default());
    }),
    ("board", |s| {
        sample(s, Platform::Linux);
        let id = s.boards[1].id.clone();
        s.show_board(Some(id), &mut Tx::default());
    }),
    ("board-empty", |s| {
        sample(s, Platform::Linux);
        s.items.iter_mut().for_each(|item| item.pinboards.clear());
        let id = s.boards[3].id.clone();
        s.show_board(Some(id), &mut Tx::default());
    }),
    ("board-menu", |s| {
        sample(s, Platform::Linux);
        let menu = Menu::Board(s.boards[1].id.clone(), PointerPress { x: 640.0, y: 610.0 });
        s.toggle_menu(menu);
        s.submenu = Some(Submenu::Color);
    }),
    ("search", |s| {
        sample(s, Platform::Linux);
        s.filter.kind = Some(Kind::Text);
        s.start_search("sync", &mut Tx::default());
    }),
    ("search-chips", |s| {
        sample(s, Platform::Linux);
        s.searching = true;
        s.filter.kind = Some(Kind::Link);
        s.filter.app = Some("Messages".into());
        s.filter.when = Some(When::Week);
        s.start_over(&mut Tx::default());
    }),
    ("search-empty", |s| {
        sample(s, Platform::Linux);
        s.start_search("no such thing", &mut Tx::default());
    }),
    ("filters", |s| {
        sample(s, Platform::Linux);
        s.start_search("", &mut Tx::default());
        s.toggle_menu(Menu::Filters);
        s.submenu = Some(Submenu::Kind);
    }),
    ("menu", |s| card_menu(s, Platform::Linux, 1)),
    ("menu-mac", |s| card_menu(s, Platform::Mac, 0)),
    ("more", |s| {
        sample(s, Platform::Linux);
        s.toggle_menu(Menu::More);
    }),
    ("more-mac", |s| {
        sample(s, Platform::Mac);
        s.toggle_menu(Menu::More);
    }),
    ("empty", |s| connect(s, Fake::empty(), Platform::Linux)),
    ("offline", |s| {
        s.now = || NOW;
        s.backdrop = true;
        s.open = true;
        s.platform = Platform::Linux;
        s.heard(Signal::Offline, &mut Tx::default());
    }),
    ("preview-link", |s| preview(s, 0)),
    ("preview-text", |s| preview(s, 1)),
    ("preview-image", |s| preview(s, 2)),
    ("preview-transcript", |s| {
        preview(s, 2);
        s.transcript = true;
    }),
    ("preview-code", |s| preview(s, 3)),
    ("preview-color", |s| preview(s, 4)),
    ("preview-file", |s| preview(s, 5)),
    ("preview-files", |s| preview(s, 10)),
    ("rename", |s| ask(s, |s| Dialog::Rename(s.items[6].id.clone()))),
    ("edit", |s| ask(s, |s| Dialog::Edit(s.items[1].id.clone()))),
    ("new", |s| ask(s, |_| Dialog::New)),
    ("new-board", |s| ask(s, |s| Dialog::NewBoard(Some(s.items[1].id.clone())))),
    ("edit-board", |s| ask(s, |s| Dialog::EditBoard(s.boards[2].id.clone()))),
    ("clear", |s| ask(s, |_| Dialog::Clear)),
];

pub fn connect(s: &mut Drawer, fake: Fake, platform: Platform) {
    s.link = Link::Fake(std::rc::Rc::new(fake.into()));
    s.now = || NOW;
    s.platform = platform;
    s.backdrop = true;
    s.open = true;
    s.pictures.start(std::sync::Arc::new(|| {}));
    s.pictures.wait = true;
    s.heard(Signal::Online, &mut Tx::default());
    s.trusted = true;
}

pub fn sample(s: &mut Drawer, platform: Platform) {
    connect(s, Fake::sample(), platform);
}

fn change(s: &mut Drawer, settings: Settings) {
    s.change(settings, &mut Tx::default());
}

fn card_menu(s: &mut Drawer, platform: Platform, at: usize) {
    sample(s, platform);
    s.select(at);
    let point = PointerPress { x: 110.0 + 230.0 * at as f32, y: 700.0 };
    s.toggle_menu(Menu::Card(s.items[at].id.clone(), point));
    s.submenu = Some(Submenu::Pin);
}

fn preview(s: &mut Drawer, at: usize) {
    sample(s, Platform::Linux);
    s.select(at);
    s.preview(true, &mut Tx::default());
}

fn ask(s: &mut Drawer, dialog: fn(&Drawer) -> Dialog) {
    sample(s, Platform::Linux);
    let dialog = dialog(s);
    s.ask(dialog);
}

/// A wallpaper with a window on it, to judge the drawer's edges and translucency by.
pub fn desktop(dark: bool) -> El {
    let (top, bottom) = if dark { ("#1B2A41", "#3B2B4F") } else { ("#9CC4E4", "#E8C7C8") };
    let window = el()
        .pin(Some(180.0), Some(90.0), Some(180.0), Some(170.0))
        .radius(12.0)
        .fill(if dark { Color::BLACK.alpha(0.55) } else { Color::WHITE.alpha(0.80) });
    el().pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
        .gradient(hex(top), hex(bottom))
        .child(window)
}
