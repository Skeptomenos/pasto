//! The settings window, which also hosts first-run setup.

mod onboarding;
mod pages;
#[cfg(any(test, debug_assertions))]
pub mod scenes;
#[cfg(test)]
mod tests;

use std::time::Duration;

use rune::{
    Cx, El, Icon, Image, ImageCache, KeyEvent, Shortcut, SurfaceFit, TextEdit, TextStyle, Tx,
    Waker, col, el, icon, row, text,
};

use crate::client::{Failure, Signal};
use crate::icons;
use crate::link::{Link, Linked, Reply, call};
use crate::platform::Platform;
use crate::shell::Shell;
use crate::shortcuts::{Action, Keymap};
use crate::theme::{BLUE, Theme};
use crate::wire::{Event, Pinboard, Request, Settings, Status};

pub const SIZE: (f32, f32) = (680.0, 540.0);
pub const HISTORY_LIMITS: (i64, i64) = (50, 5000);
const HISTORY_STEP: i64 = 50;
const PORTS: std::ops::RangeInclusive<i64> = 1024..=65535;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tab {
    General,
    Shortcuts,
    Pinboards,
    Rules,
    Storage,
}

impl Tab {
    const ALL: [Self; 5] =
        [Self::General, Self::Shortcuts, Self::Pinboards, Self::Rules, Self::Storage];

    fn name(self) -> &'static str {
        match self {
            Self::General => "General",
            Self::Shortcuts => "Shortcuts",
            Self::Pinboards => "Pinboards",
            Self::Rules => "Rules & Privacy",
            Self::Storage => "Storage",
        }
    }

    fn icon(self) -> &'static Icon {
        match self {
            Self::General => &icons::GEAR,
            Self::Shortcuts => &icons::KEYBOARD,
            Self::Pinboards => &icons::PIN,
            Self::Rules => &icons::SHIELD,
            Self::Storage => &icons::DRIVE,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum Menu {
    /// The colour of the Pinboard to create.
    NewColor,
    /// The colour of an existing Pinboard.
    Color(String),
    Sort,
    AutoDelete,
    /// Apps seen in the history, to ignore.
    Apps,
}

pub struct Preferences {
    link: Link<Self>,
    pub platform: Platform,
    pub shell: Option<Shell>,
    pub online: bool,
    pub settings: Settings,
    pub status: Status,
    pub boards: Vec<Pinboard>,
    /// Source apps in the history.
    apps: Vec<String>,
    pub tab: Tab,
    /// The setup page on show, counting from 0.
    pub setup: Option<usize>,
    /// Setup has been offered since Pasto started.
    offered: bool,
    menu: Option<Menu>,
    port: TextEdit,
    new_board: TextEdit,
    new_color: String,
    /// The Pinboard being renamed.
    renaming: Option<String>,
    name: TextEdit,
    ignore: TextEdit,
    confirm_clear: bool,
    keys: Keymap,
    /// The shortcut whose new keys are being pressed.
    recording: Option<Action>,
    notice: Option<String>,
    notice_ends: Option<f64>,
    /// Pasto's own icon, once a window can draw it.
    logo: Option<Image>,
}

impl Linked for Preferences {
    fn link(&self) -> &Link<Self> {
        &self.link
    }

    fn heard(&mut self, signal: Signal, tx: &mut Tx) {
        match signal {
            Signal::Online => {
                self.online = true;
                self.refresh(tx);
                self.load_boards(tx);
                self.load_apps(tx);
            }
            Signal::Offline => self.online = false,
            Signal::Event(Event::Settings) => self.refresh(tx),
            Signal::Event(Event::Pinboards) => self.load_boards(tx),
            Signal::Event(_) => {}
        }
    }
}

impl Preferences {
    pub fn new(link: Link<Self>) -> Self {
        Self {
            link,
            platform: Platform::HERE,
            shell: None,
            online: false,
            settings: Settings::default(),
            status: Status::default(),
            boards: vec![],
            apps: vec![],
            tab: Tab::General,
            setup: None,
            offered: false,
            menu: None,
            port: TextEdit::default(),
            new_board: TextEdit::default(),
            new_color: "#0A84FF".into(),
            renaming: None,
            name: TextEdit::default(),
            ignore: TextEdit::default(),
            confirm_clear: false,
            keys: Keymap::default(),
            recording: None,
            notice: None,
            notice_ends: None,
            logo: None,
        }
    }

    pub fn load_logo(&mut self, waker: Waker) {
        let png: &[u8] = include_bytes!("../../assets/icon.png");
        self.logo = Some(ImageCache::new(waker).load(png));
    }

    /// Leaves the state it had at launch for a live one.
    pub fn connect(&mut self, link: Link<Self>, shell: Shell) {
        self.link = link;
        let window = shell.settings.clone();
        self.load_logo(std::sync::Arc::new(move || window.update(|_, _| {})));
        self.shell = Some(shell);
    }

    fn refresh(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("settingsGet"), Self::took_settings);
        self.load_status(tx);
    }

    fn load_status(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("status"), |s, reply, _| {
            if let Some(status) = reply.ok().and_then(|reply| reply.status) {
                s.status = status;
            }
        });
    }

    fn load_boards(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("pinboardsList"), |s, reply, tx| {
            if let Some(boards) = s.answer(reply, tx).and_then(|reply| reply.pinboards) {
                s.boards = boards;
            }
        });
    }

    fn load_apps(&mut self, tx: &mut Tx) {
        let all = Request { limit: Some(0), ..Request::new("list") };
        call(self, tx, all, |s, reply, _| {
            if let Some(items) = reply.ok().and_then(|reply| reply.items) {
                s.apps = crate::model::source_apps(&items);
            }
        });
    }

    fn took_settings(&mut self, reply: Reply, tx: &mut Tx) {
        let Some(settings) = self.answer(reply, tx).and_then(|reply| reply.settings) else {
            return;
        };
        let port = settings.mcp_http_port;
        if port != self.settings.mcp_http_port || self.port.text.is_empty() {
            self.port = TextEdit::new(port.map_or(String::new(), |port| port.to_string()));
        }
        self.keys = Keymap::new(&settings);
        self.settings = settings;
        self.listen(tx);
        #[cfg(target_os = "macos")]
        if self.shell.is_some() {
            crate::tray::set_paused(self.settings.is_paused == Some(true));
        }
        // The first launch shows setup by itself, once.
        let first = self.settings.has_completed_onboarding == Some(false);
        if first && !std::mem::replace(&mut self.offered, true) {
            self.setup = Some(0);
            if let Some(shell) = &self.shell {
                shell.open_settings();
            }
        }
    }

    fn answer(&mut self, reply: Reply, tx: &mut Tx) -> Option<crate::wire::Response> {
        match reply {
            Ok(response) => Some(response),
            Err(Failure::Offline) => {
                self.online = false;
                None
            }
            Err(Failure::Refused(reason)) => {
                self.say(reason, tx);
                None
            }
        }
    }

    fn send(&mut self, request: Request, tx: &mut Tx) {
        call(self, tx, request, |s, reply, tx| {
            s.answer(reply, tx);
        });
    }

    pub fn change(&mut self, settings: Settings, tx: &mut Tx) {
        call(self, tx, Request::change(settings), Self::took_settings);
    }

    fn say(&mut self, message: impl Into<String>, tx: &mut Tx) {
        const LASTS: Duration = Duration::from_secs(4);
        self.notice = Some(message.into());
        self.notice_ends = Some(tx.t() + LASTS.as_secs_f64());
        tx.wake_after(LASTS);
    }

    pub fn poll(&mut self, now: f64, _: &mut Tx) -> bool {
        let over = self.notice_ends.is_some_and(|at| now + 0.002 >= at);
        if over {
            self.notice = None;
            self.notice_ends = None;
        }
        over
    }

    /// The user may have changed the permission in System Settings and come back.
    pub fn focused(&mut self, focused: bool, tx: &mut Tx) {
        if focused {
            self.load_status(tx);
        } else {
            self.record(None, tx);
        }
    }

    pub fn key(&mut self, event: &KeyEvent, tx: &mut Tx) -> bool {
        if let Some(action) = self.recording {
            self.recorded(action, event, tx);
            return true;
        }
        let close = event.key == rune::Key::Escape
            || event.mods.cmd && event.key == rune::Key::Command('w');
        if close && self.setup.is_none() {
            tx.close_window();
        }
        close
    }

    // What the pages do.

    /// Waits for new keys for `action`, or stops waiting. Meanwhile the shortcuts that work in every
    /// app don't, so that they can be pressed too.
    fn record(&mut self, action: Option<Action>, tx: &mut Tx) {
        if self.recording != action {
            self.recording = action;
            self.listen(tx);
        }
    }

    fn recorded(&mut self, action: Action, event: &KeyEvent, tx: &mut Tx) {
        if event.key == rune::Key::Escape {
            return self.record(None, tx);
        }
        let pressed = tx.physical_key().and_then(|key| {
            // Fails for keys that can't be part of a shortcut; those are ignored.
            Shortcut::from_physical_key(key, event.mods).ok()
        });
        let Some(pressed) = pressed else { return };
        let system = self.shell.as_ref().and_then(|shell| shell.settings.shortcut_owner(&pressed));
        let checked = match system {
            Some(owner) => Err(format!("{} belongs to {owner}", pressed.keycaps().concat())),
            None => self.keys.check(action, pressed),
        };
        match checked {
            Ok(chord) => {
                self.record(None, tx);
                self.set_shortcut(action, Some(chord), tx);
            }
            Err(reason) => self.say(reason, tx),
        }
    }

    /// Gives `action` these keys, or its default ones.
    fn set_shortcut(&mut self, action: Action, chord: Option<Shortcut>, tx: &mut Tx) {
        let chord = match chord {
            // Another action may have been given the default keys meanwhile.
            None => match self.keys.check_default(action) {
                Ok(()) => None,
                Err(reason) => return self.say(reason, tx),
            },
            some => some,
        };
        let shortcuts = Some(self.keys.with(action, chord));
        self.change(Settings { shortcuts, ..Settings::default() }, tx);
    }

    /// Has the system send Pasto its current shortcuts.
    pub fn listen(&mut self, tx: &mut Tx) {
        #[cfg(target_os = "macos")]
        if let Some(shell) = &self.shell {
            let keys = self.recording.is_none().then_some(&self.keys);
            if let Err(reason) = crate::shortcuts::listen(shell, keys) {
                self.say(reason, tx);
            }
        }
        #[cfg(not(target_os = "macos"))]
        let _ = tx;
    }

    fn apply_port(&mut self, tx: &mut Tx) {
        match self.port.text.trim().parse().ok().filter(|port| PORTS.contains(port)) {
            Some(port) if Some(port) != self.settings.mcp_http_port => {
                self.change(Settings { mcp_http_port: Some(port), ..Settings::default() }, tx);
            }
            Some(_) => {}
            None => {
                let port = self.settings.mcp_http_port.unwrap_or_default();
                self.port = TextEdit::new(port.to_string());
                self.say("The port must be between 1024 and 65535", tx);
            }
        }
    }

    fn step_limit(&mut self, up: bool, tx: &mut Tx) {
        let now = self.settings.history_limit.unwrap_or(500);
        // Values set elsewhere snap to a round number first.
        let steps =
            if up { now / HISTORY_STEP + 1 } else { (now + HISTORY_STEP - 1) / HISTORY_STEP - 1 };
        let limit = (steps * HISTORY_STEP).clamp(HISTORY_LIMITS.0, HISTORY_LIMITS.1);
        self.change(Settings { history_limit: Some(limit), ..Settings::default() }, tx);
    }

    fn create_board(&mut self, tx: &mut Tx) {
        let name = self.new_board.text.trim().to_owned();
        if name.is_empty() {
            return;
        }
        let request = Request {
            title: Some(name),
            color: Some(self.new_color.clone()),
            ..Request::new("pinboardCreate")
        };
        call(self, tx, request, |s, reply, tx| {
            if s.answer(reply, tx).is_some() {
                s.new_board = TextEdit::default();
            }
        });
    }

    fn rename_board(&mut self, tx: &mut Tx) {
        let Some(id) = self.renaming.take() else { return };
        let name = self.name.text.trim().to_owned();
        if !name.is_empty() {
            let request = Request::board("pinboardRename", &id);
            self.send(Request { title: Some(name), ..request }, tx);
        }
    }

    fn ignore_app(&mut self, app: &str, tx: &mut Tx) {
        let app = app.trim();
        let mut apps = self.settings.ignored_apps.clone().unwrap_or_default();
        if !app.is_empty() && !apps.iter().any(|known| known.eq_ignore_ascii_case(app)) {
            apps.push(app.to_owned());
            self.change(Settings { ignored_apps: Some(apps), ..Settings::default() }, tx);
        }
        self.ignore = TextEdit::default();
    }

    fn allow_app(&mut self, app: &str, tx: &mut Tx) {
        let mut apps = self.settings.ignored_apps.clone().unwrap_or_default();
        apps.retain(|known| known != app);
        self.change(Settings { ignored_apps: Some(apps), ..Settings::default() }, tx);
    }

    fn set_launch_at_login(&mut self, on: bool, tx: &mut Tx) {
        self.change(Settings { launch_at_login: Some(on), ..Settings::default() }, tx);
        // Without a shell this is a scene or a test, which mustn't register anything.
        let Some(shell) = self.shell.clone() else { return };
        std::thread::spawn(move || {
            let options = rune::login_item::LoginItemOptions::new()
                .app_id(crate::APP_ID)
                .display_name("Pasto");
            let done = if on {
                rune::login_item::enable_with(&options)
            } else {
                rune::login_item::disable_with(&options)
            };
            if let Err(error) = done {
                shell.settings.update(move |s, tx| {
                    s.say(format!("Can't change what starts at login: {error}"), tx);
                    s.change(Settings { launch_at_login: Some(!on), ..Settings::default() }, tx);
                });
            }
        });
    }

    /// `Tx::open_url` only opens web and mail links, so it can't be used here.
    fn open_permission_settings(&mut self, tx: &mut Tx) {
        use rune::privacy::{Permission, open_privacy_settings, request};
        // Asking is what puts Pasto in the list, so that there is something to turn on.
        if !self.status.accessibility_trusted {
            request(Permission::Accessibility, |_| {});
        }
        if let Err(error) = open_privacy_settings(Permission::Accessibility) {
            self.say(format!("Can't open System Settings: {error}"), tx);
        }
    }

    fn copy_text(&mut self, text: &str, tx: &mut Tx) {
        let request = Request { text: Some(text.into()), ..Request::new("addText") };
        call(self, tx, request, |s, reply, tx| {
            if s.answer(reply, tx).is_some() {
                s.say("Copied", tx);
            }
        });
    }

    fn finish_setup(&mut self, tx: &mut Tx) {
        self.setup = None;
        self.change(Settings { has_completed_onboarding: Some(true), ..Settings::default() }, tx);
        tx.close_window();
    }

    /// Where the daemon serves MCP over HTTP.
    fn endpoint(&self) -> String {
        let port = self.settings.mcp_http_port.unwrap_or(19845);
        let known = self.status.mcp_http_endpoint.clone();
        known.unwrap_or_else(|| format!("http://127.0.0.1:{port}/mcp"))
    }
}

pub fn view(s: &Preferences, cx: &mut Cx<Preferences>) -> El {
    let theme = Theme::new(cx.system_dark());
    let mut layer = Vec::new();
    let page = match s.setup {
        Some(page) => onboarding::view(s, page, &theme),
        None => row()
            .w_full()
            .h_full()
            .child(sidebar(s, &theme, cx.titlebar_inset() > 0.0))
            .child(pages::view(s, &theme, &mut layer).grow(1.0).min_w(0.0)),
    };
    let notice = s.notice.as_ref().map(|notice| {
        row()
            .key("notice")
            .role("status")
            .pin(Some(20.0), None, Some(20.0), Some(16.0))
            .justify_center()
            .child(
                el().px(12.0)
                    .py(6.0)
                    .radius(14.0)
                    .shrink()
                    .fill(if theme.dark {
                        rune::Color::WHITE
                    } else {
                        rune::Color::BLACK.alpha(0.82)
                    })
                    .child(
                        text(notice.clone())
                            .font(TextStyle::new(12.0, 500.0))
                            .color(if theme.dark { rune::Color::BLACK } else { rune::Color::WHITE })
                            .truncate(),
                    ),
            )
            .transition(rune::Transition::opacity())
    });
    let window = el().w_full().h_full().fill(theme.window).child(page).children(notice);
    rune_kit::root(window, layer)
}

/// `under_buttons` says that the window buttons lie over the top left corner, as on macOS.
fn sidebar(s: &Preferences, theme: &Theme, under_buttons: bool) -> El {
    let tabs = Tab::ALL.iter().map(|&tab| {
        let active = s.tab == tab;
        let badge = el()
            .size(24.0, 24.0)
            .radius(6.0)
            .continuous_corners()
            .fill(if active { BLUE } else { BLUE.alpha(0.12) })
            .center()
            .child(icon(tab.icon(), 14.0).color(if active { rune::Color::WHITE } else { BLUE }));
        let item = row()
            .key(format!("page-{}", tab.name()))
            .role("tab")
            .label(tab.name())
            .checked(active)
            .hit()
            .w_full()
            .h(36.0)
            .px(8.0)
            .gap(9.0)
            .items_center()
            .radius(8.0)
            .child(badge)
            .child(
                text(tab.name())
                    .font(TextStyle::new(13.0, if active { 600.0 } else { 400.0 }))
                    .color(theme.text),
            )
            .on_press(move |s: &mut Preferences| {
                s.tab = tab;
                s.menu = None;
                s.confirm_clear = false;
            });
        if active { item.fill(theme.ink(0.10)) } else { item.hover_fill(theme.ink(0.05)) }
    });
    let name = |name: &'static str, font, color| text(name).font(font).color(color);
    let head = row()
        .px(6.0)
        .pb(10.0)
        .gap(8.0)
        .items_center()
        .children(s.logo.as_ref().map(|logo| picture(logo, 34.0)))
        .child(col().child(name("Pasto", TextStyle::new(13.5, 700.0), theme.text)).child(name(
            env!("CARGO_PKG_VERSION"),
            TextStyle::new(11.0, 400.0),
            theme.muted,
        )));
    col()
        .w(185.0)
        .h_full()
        .px(10.0)
        .pt(if under_buttons { 36.0 } else { 14.0 })
        .pb(14.0)
        .gap(3.0)
        .fill(theme.sidebar)
        .child(head)
        .children(tabs)
}

fn picture(image: &Image, side: f32) -> El {
    el().size(side, side).pixels_fit(image.pixels(), SurfaceFit::Fit)
}
