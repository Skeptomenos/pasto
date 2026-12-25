//! Named states for `--scene`, with fixed data.

use rune::{TextEdit, Tx};

use super::{Link, Menu, Platform, Preferences, Tab};
use crate::client::Signal;
use crate::fake::Fake;
use crate::link::Linked;
use crate::wire::Settings;

type Scene = (&'static str, fn(&mut Preferences));

pub const ALL: &[Scene] = &[
    ("general", |s| sample(s, Platform::Linux, Tab::General)),
    ("general-mac", |s| sample(s, Platform::Mac, Tab::General)),
    ("general-mac-trusted", |s| {
        sample(s, Platform::Mac, Tab::General);
        s.status.accessibility_trusted = true;
    }),
    ("shortcuts", |s| sample(s, Platform::Linux, Tab::Shortcuts)),
    ("shortcuts-mac", |s| sample(s, Platform::Mac, Tab::Shortcuts)),
    ("shortcuts-changed", |s| {
        sample(s, Platform::Mac, Tab::Shortcuts);
        let shortcuts = Some(vec!["search=alt+k".into(), "quickPaste=ctrl+alt+1".into()]);
        s.change(Settings { shortcuts, ..Settings::default() }, &mut Tx::default());
        s.recording = Some(crate::shortcuts::Action::QuickLook);
    }),
    ("pinboards", |s| sample(s, Platform::Linux, Tab::Pinboards)),
    ("pinboards-rename", |s| {
        sample(s, Platform::Linux, Tab::Pinboards);
        s.renaming = Some(s.boards[1].id.clone());
        s.name = TextEdit::new("Important Notes");
    }),
    ("pinboards-color", |s| {
        sample(s, Platform::Linux, Tab::Pinboards);
        s.menu = Some(Menu::NewColor);
    }),
    ("pinboards-empty", |s| {
        connect(s, Fake::empty(), Platform::Linux);
        s.tab = Tab::Pinboards;
    }),
    ("rules", |s| sample(s, Platform::Linux, Tab::Rules)),
    ("rules-mac", |s| {
        sample(s, Platform::Mac, Tab::Rules);
        let apps = vec!["/Applications/Bank.app".into(), "KeePassXC".into()];
        s.change(Settings { ignored_apps: Some(apps), ..Settings::default() }, &mut Tx::default());
    }),
    ("storage", |s| sample(s, Platform::Linux, Tab::Storage)),
    ("storage-clear", |s| {
        sample(s, Platform::Linux, Tab::Storage);
        s.confirm_clear = true;
    }),
    ("storage-delete-after", |s| {
        sample(s, Platform::Linux, Tab::Storage);
        s.menu = Some(Menu::AutoDelete);
    }),
    ("settings-offline", |s| s.platform = Platform::Linux),
    ("setup-1", |s| setup(s, Platform::Linux, 0)),
    ("setup-2", |s| setup(s, Platform::Linux, 1)),
    ("setup-3", |s| setup(s, Platform::Linux, 2)),
    ("setup-2-mac", |s| setup(s, Platform::Mac, 1)),
    ("setup-3-mac", |s| setup(s, Platform::Mac, 2)),
];

pub fn connect(s: &mut Preferences, fake: Fake, platform: Platform) {
    s.link = Link::Fake(std::rc::Rc::new(fake.into()));
    s.platform = platform;
    s.load_logo(std::sync::Arc::new(|| {}));
    if let Some(logo) = &s.logo {
        logo.wait().ok();
    }
    s.heard(Signal::Online, &mut Tx::default());
}

fn sample(s: &mut Preferences, platform: Platform, tab: Tab) {
    connect(s, Fake::sample(), platform);
    s.tab = tab;
}

fn setup(s: &mut Preferences, platform: Platform, page: usize) {
    sample(s, platform, Tab::General);
    s.setup = Some(page);
}
