//! The Paste Stack: a small floating queue of items to paste in order. It never takes the
//! keyboard, so pastes go to the app the user is in.

#[cfg(any(test, debug_assertions))]
pub mod scenes;
#[cfg(test)]
mod tests;

use rune::{
    Color, Cx, El, ScrollSpec, SurfaceFit, SystemMaterial, TextStyle, Tx, col, el, icon, row, text,
};
use rune_kit::{Menu as Popup, MenuItem, Placement};

use crate::client::{Failure, Signal};
use crate::icons;
use crate::link::{Link, Linked, Reply, call};
use crate::model::Kind;
use crate::pictures::{self, HasPictures, Pictures};
use crate::platform::Platform;
use crate::shell::Shell;
use crate::theme::{self, BLUE, GREEN, Theme, hex};
use crate::wire::{Event, Item, Request, Settings, Stack};

pub const SIZE: (f32, f32) = (360.0, 440.0);
/// Room for the shadow around the panel.
const EDGE: f32 = 20.0;

/// How Paste All joins the items: the daemon's name, and what the menu says.
const SEPARATORS: [(&str, &str); 5] = [
    ("newline", "New Lines"),
    ("comma", "Commas"),
    ("tab", "Tabs (Spreadsheets)"),
    ("space", "Spaces"),
    ("bullets", "Markdown Bullet List"),
];

#[derive(Clone, Copy, PartialEq, Eq)]
enum Menu {
    Join,
    More,
}

pub struct StackPanel {
    link: Link<Self>,
    pub platform: Platform,
    pub shell: Option<Shell>,
    pub open: bool,
    pub stack: Stack,
    pub settings: Settings,
    pub pictures: Pictures,
    offline: bool,
    menu: Option<Menu>,
    /// The daemon can put back what the last paste or removal took.
    can_undo: bool,
    problem: Option<String>,
}

/// The queued item being dragged to a new place.
struct Queued(String);

impl Linked for StackPanel {
    fn link(&self) -> &Link<Self> {
        &self.link
    }

    fn heard(&mut self, signal: Signal, tx: &mut Tx) {
        match signal {
            Signal::Online => {
                self.offline = false;
                self.load_settings(tx);
                self.load(tx);
            }
            Signal::Offline => self.offline = true,
            Signal::Event(Event::Stack | Event::Items) => self.load(tx),
            Signal::Event(Event::Settings) => self.load_settings(tx),
            Signal::Event(_) => {}
        }
    }
}

impl HasPictures for StackPanel {
    fn pictures(&mut self) -> &mut Pictures {
        &mut self.pictures
    }
}

impl StackPanel {
    pub fn new(link: Link<Self>) -> Self {
        Self {
            link,
            platform: Platform::HERE,
            shell: None,
            open: false,
            stack: Stack::default(),
            settings: Settings::default(),
            pictures: Pictures::default(),
            offline: false,
            menu: None,
            can_undo: false,
            problem: None,
        }
    }

    /// Leaves the state it had at launch for a live one.
    pub fn connect(&mut self, link: Link<Self>, shell: Shell) {
        self.link = link;
        self.shell = Some(shell);
    }

    fn load(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("stackStatus"), Self::took);
    }

    fn load_settings(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("settingsGet"), |s, reply, _| {
            if let Some(settings) = reply.ok().and_then(|reply| reply.settings) {
                s.settings = settings;
                if let Some(shell) = &s.shell {
                    let hidden = s.settings.show_during_screen_sharing == Some(false);
                    shell.stack.set_exclude_from_capture(hidden);
                }
            }
        });
    }

    fn took(&mut self, reply: Reply, tx: &mut Tx) {
        match reply {
            Ok(response) => {
                if let Some(stack) = response.stack {
                    // Anyone can take items off, not only this panel.
                    self.can_undo |= stack.items.len() < self.stack.items.len();
                    self.stack = stack;
                    let items = self.stack.items.clone();
                    pictures::load(self, &items, tx);
                }
            }
            Err(Failure::Offline) => self.offline = true,
            Err(Failure::Refused(reason)) => self.problem = Some(reason),
        }
    }

    /// Sends a stack command. Its reply holds the new stack.
    fn send(&mut self, request: Request, tx: &mut Tx) {
        self.problem = None;
        call(self, tx, request, Self::took);
    }

    /// Opens and starts collecting, or stops and closes.
    pub fn toggle(&mut self, tx: &mut Tx) {
        if self.open {
            self.stop(tx);
        } else {
            self.open = true;
            self.send(Request::new("stackStart"), tx);
            if let Some(shell) = &self.shell {
                shell.stack.show();
            }
        }
    }

    fn stop(&mut self, tx: &mut Tx) {
        self.open = false;
        self.menu = None;
        self.send(Request::new("stackStop"), tx);
        if let Some(shell) = &self.shell {
            shell.stack.fade_out(std::time::Duration::from_millis(120));
        }
    }

    fn plain(&self) -> Option<bool> {
        (self.settings.plain_text_mode == Some(true)).then_some(true)
    }

    fn paste_next(&mut self, tx: &mut Tx) {
        let request = Request {
            paste_on_pop: Some(true),
            plain_text: self.plain(),
            ..Request::new("stackPop")
        };
        self.send(request, tx);
    }

    fn paste_all(&mut self, separator: &str, tx: &mut Tx) {
        let request = Request {
            paste_on_pop: Some(true),
            separator: Some(separator.into()),
            plain_text: self.plain(),
            ..Request::new("stackPasteAll")
        };
        self.send(request, tx);
    }

    /// Pastes an item out of turn and takes it off the queue.
    fn paste_now(&mut self, id: &str, tx: &mut Tx) {
        let paste = Request { plain_text: self.plain(), ..Request::on("paste", id) };
        let remove = Request::on("stackRemove", id);
        self.problem = None;
        call(self, tx, paste, move |s, reply, tx| match reply {
            Ok(_) => s.send(remove, tx),
            Err(_) => s.took(reply, tx),
        });
    }

    fn undo(&mut self, tx: &mut Tx) {
        self.send(Request::new("stackUndo"), tx);
        self.can_undo = false;
    }

    fn clear(&mut self, tx: &mut Tx) {
        self.send(Request::new("stackClear"), tx);
        self.can_undo = false;
    }
}

pub fn view(s: &StackPanel, cx: &mut Cx<StackPanel>) -> El {
    let theme = Theme::new(cx.system_dark());
    let mut layer = Vec::new();
    let glass = s.settings.use_transparent_background != Some(false);
    let body = if s.stack.items.is_empty() { empty(s, &theme) } else { queue(s, &theme) };
    let mut panel = col()
        .key("stack")
        .hit()
        .pin(Some(EDGE), Some(EDGE), Some(EDGE), Some(EDGE))
        .radius(16.0)
        .continuous_corners()
        .clip_rounded(16.0)
        .fill(theme.panel.alpha(if glass { 0.90 } else { 1.0 }))
        .border(1.0, theme.panel_edge)
        .shadow(6.0, 16.0, theme.shadow)
        .child(header(s, &theme))
        .child(theme.rule())
        .child(body.w_full().grow(1.0).min_h(0.0))
        .children(s.problem.as_ref().map(|problem| {
            text(problem.clone())
                .font(TextStyle::new(11.0, 500.0).lh(15.0))
                .color(theme::ORANGE)
                .w_full()
                .px(14.0)
                .py(6.0)
                .wrap()
        }))
        .child(theme.rule())
        .child(controls(s, &theme, &mut layer));
    if glass {
        panel = panel.system_material(SystemMaterial::Popover);
    }
    rune_kit::root(el().w_full().h_full().child(panel), layer)
}

fn header(s: &StackPanel, theme: &Theme) -> El {
    let badge = el()
        .size(28.0, 28.0)
        .radius(8.0)
        .continuous_corners()
        .gradient(BLUE, hex("#5856D6"))
        .center()
        .child(icon(&icons::STACK, 16.0).color(Color::WHITE));
    let count = s.stack.items.len();
    let count = (count > 0).then(|| {
        el().px(6.0)
            .py(1.0)
            .radius(8.0)
            .fill(theme.ink(0.08))
            .child(text(count.to_string()).font(TextStyle::new(10.5, 600.0)).color(theme.muted))
    });
    let (color, status) = match (s.offline, s.stack.is_active) {
        (true, _) => (theme.muted, "Pasto isn't running"),
        (_, true) => (if theme.dark { GREEN } else { hex("#1E8E3E") }, "Collecting copies"),
        _ => (theme.muted, "Paused"),
    };
    let status = row()
        .key("collecting")
        .role("button")
        .label(status)
        .hit()
        .gap(5.0)
        .items_center()
        .child(theme::dot(color, 6.5))
        .child(text(status).font(TextStyle::new(10.5, 500.0)).color(color))
        .help(if s.stack.is_active { "Pause Collecting" } else { "Resume Collecting" })
        .on_press(|s: &mut StackPanel, tx: &mut Tx| {
            let command = if s.stack.is_active { "stackStop" } else { "stackStart" };
            s.send(Request::new(command), tx);
        });
    let title = text("Paste Stack").font(TextStyle::new(13.5, 600.0)).color(theme.text);
    row()
        .w_full()
        .px(14.0)
        .py(11.0)
        .gap(10.0)
        .items_center()
        // Layer-shell surfaces can't be moved, so this only works on macOS.
        .window_drag_only()
        .child(badge)
        .child(
            col()
                .grow(1.0)
                .items_start()
                .gap(2.0)
                .child(row().gap(6.0).items_center().child(title).children(count))
                .child(status),
        )
        .child(
            theme::round("close-stack", &icons::CLOSE, theme.muted, 22.0)
                .fill(theme.ink(0.07))
                .hover_fill(theme.ink(0.13))
                .label("Stop Paste Stack and close")
                .help("Stop Paste Stack and Close")
                .on_press(StackPanel::stop),
        )
}

fn empty(s: &StackPanel, theme: &Theme) -> El {
    let start = (!s.stack.is_active && !s.offline).then(|| {
        theme
            .primary("start", "Start Collecting", |s: &mut StackPanel, tx: &mut Tx| {
                s.send(Request::new("stackStart"), tx);
            })
            .mt(4.0)
    });
    col().center().child(
        theme
            .nothing(
                &icons::STACK,
                "Queue is Empty",
                "Copy items in any app to add them here, then paste them in the same order.",
            )
            .children(start),
    )
}

fn queue(s: &StackPanel, theme: &Theme) -> El {
    let rows = s.stack.items.iter().enumerate().map(|(at, item)| queued(s, item, at, theme));
    col().key("queue").scroll(ScrollSpec::default()).px(10.0).py(7.0).gap(6.0).children(rows)
}

/// What a row says about its item.
fn words(item: &Item) -> (String, Option<String>) {
    let one_line = |words: &str| words.split_whitespace().collect::<Vec<_>>().join(" ");
    let preview = one_line(&item.preview.replace('↵', " "));
    let app = item.source_app_name.clone();
    let host = item.url_display().and_then(|url| url.split('/').next()).map(str::to_owned);
    let (title, detail) = match Kind::of(item) {
        Kind::Link => (item.link_title.clone().or(host.clone()).unwrap_or(preview), host),
        Kind::Color => match &item.color {
            Some(color) => (color.hex.clone(), Some(color.rgb.clone())),
            None => (preview, app),
        },
        Kind::Image => {
            let size = item.dimensions().map(|size| format!("Image ({size})"));
            (size.unwrap_or_else(|| "Image".into()), app)
        }
        Kind::File => {
            let (name, place) = item.file_labels();
            (name, Some(place))
        }
        Kind::Text | Kind::Code if item.custom_title.is_some() => (String::new(), Some(preview)),
        Kind::Text | Kind::Code => (preview, app),
    };
    (item.custom_title.clone().unwrap_or(title), detail)
}

fn queued(s: &StackPanel, item: &Item, at: usize, theme: &Theme) -> El {
    let color = item.header_color(&[]);
    let kind = Kind::of(item);
    let mark = match (kind, s.pictures.thumbnail(&item.id), &item.color) {
        (Kind::Image, Some(image), _) => {
            el().size(30.0, 30.0).radius(6.0).pixels_fit(image.pixels(), SurfaceFit::Fill)
        }
        (Kind::Color, _, Some(color)) => {
            el().size(24.0, 24.0).radius(6.0).fill(hex(&color.hex)).border(0.75, theme.ink(0.18))
        }
        _ => match s.pictures.app_icon(item) {
            Some(image) => el().size(24.0, 24.0).pixels_fit(image.pixels(), SurfaceFit::Fit),
            None => {
                el().size(24.0, 24.0).center().child(icon(icons::of(kind), 17.0).color(theme.muted))
            }
        },
    };
    let next = at == 0;
    let place = if next {
        el().px(5.0)
            .py(1.0)
            .radius(6.0)
            .fill(BLUE)
            .child(text("NEXT").font(TextStyle::new(8.5, 700.0)).color(Color::WHITE))
    } else {
        text((at + 1).to_string()).font(TextStyle::new(10.0, 500.0)).color(theme.faint)
    };
    let (title, detail) = words(item);
    let label = format!("{}, {} in the queue", title, at + 1);
    let titles = col()
        .grow(1.0)
        .min_w(0.0)
        .gap(2.0)
        .child(row().w_full().gap(5.0).items_center().child(place).child(
            text(title).font(TextStyle::new(12.0, 500.0)).color(theme.text).grow(1.0).truncate(),
        ))
        .children(detail.filter(|detail| !detail.is_empty()).map(|detail| {
            text(detail).font(TextStyle::new(10.5, 400.0)).color(theme.muted).truncate()
        }));
    let (pasted, removed) = (item.id.clone(), item.id.clone());
    let row = row()
        .key(format!("queued-{}", item.id))
        .role("listitem")
        .label(label)
        .hit()
        .w_full()
        .px(8.0)
        .py(6.0)
        .gap(9.0)
        .items_center()
        .radius(10.0)
        .continuous_corners()
        .fill(theme.ink(if theme.dark { 0.05 } else { 0.035 }))
        .hover_fill(theme.ink(if theme.dark { 0.11 } else { 0.07 }))
        .child(el().size(4.0, 34.0).radius(2.0).fill(color))
        .child(mark)
        .child(titles)
        .child(
            theme::round(&format!("remove-{}", item.id), &icons::CLOSE, theme.muted, 20.0)
                .hover_fill(theme.ink(0.10))
                .label("Remove from Paste Stack")
                .help("Remove from Paste Stack")
                .on_press(move |s: &mut StackPanel, tx: &mut Tx| {
                    s.send(Request::on("stackRemove", &removed), tx);
                }),
        )
        .on_double_press(move |s: &mut StackPanel, tx: &mut Tx| s.paste_now(&pasted, tx))
        .drag_payload(Queued(item.id.clone()))
        .on_payload_drop_as(move |s: &mut StackPanel, dragged: &Queued, _, tx| {
            let request = Request::on("stackMove", &dragged.0);
            s.send(Request { position: Some(at as i64 + 1), ..request }, tx);
        });
    if next { row.border(1.0, BLUE.alpha(0.45)) } else { row }
}

fn controls(s: &StackPanel, theme: &Theme, layer: &mut Vec<El>) -> El {
    let nothing = s.stack.items.is_empty();
    let usable = |button: El| button.disabled(nothing).opacity(if nothing { 0.45 } else { 1.0 });
    let next = theme.primary("paste-next", "Paste Next", StackPanel::paste_next);
    let all = theme.button("paste-all", "Paste All", |s: &mut StackPanel, tx: &mut Tx| {
        s.paste_all("newline", tx);
    });
    let toggle =
        |menu: Menu| move |s: &mut StackPanel| s.menu = (s.menu != Some(menu)).then_some(menu);
    let shut = |s: &mut StackPanel| s.menu = None;
    let mut join = Popup::new("join")
        .trigger(usable(
            theme::round("join-button", &icons::CHEVRON, theme.text, 28.0)
                .radius(7.0)
                .fill(theme.ink(0.08))
                .label("Choose what goes between the items"),
        ))
        .placement(Placement::TopStart)
        .open(s.menu == Some(Menu::Join))
        .on_toggle(toggle(Menu::Join))
        .on_close(shut);
    for (separator, label) in SEPARATORS {
        join =
            join.item(MenuItem::new(label).on_select_tx(move |s: &mut StackPanel, tx: &mut Tx| {
                s.menu = None;
                s.paste_all(separator, tx);
            }));
    }
    let undo = s
        .can_undo
        .then(|| theme.round("undo", &icons::UNDO, "Undo Last Paste or Removal", StackPanel::undo));
    let plain = s.settings.plain_text_mode == Some(true);
    let more = Popup::new("stack-more")
        .trigger(
            theme::round("stack-more-button", &icons::DOTS, theme.muted, 28.0)
                .hover_fill(theme.ink(0.08))
                .label("More Paste Stack actions"),
        )
        .placement(Placement::TopEnd)
        .open(s.menu == Some(Menu::More))
        .on_toggle(toggle(Menu::More))
        .on_close(shut)
        .item(
            MenuItem::new("Reverse Order")
                .icon(&icons::SWAP)
                .aria_disabled(s.stack.items.len() < 2)
                .on_select_tx(|s: &mut StackPanel, tx: &mut Tx| {
                    s.menu = None;
                    s.send(Request::new("stackReverse"), tx);
                }),
        )
        .item(MenuItem::new("Plain Text Mode").icon(&icons::TEXT).checked(plain).on_select_tx(
            move |s: &mut StackPanel, tx: &mut Tx| {
                s.menu = None;
                let change = Settings { plain_text_mode: Some(!plain), ..Settings::default() };
                s.send(Request::change(change), tx);
            },
        ))
        .separator()
        .item(
            MenuItem::new("Clear Stack")
                .icon(&icons::TRASH)
                .danger(true)
                .aria_disabled(nothing)
                .on_select_tx(|s: &mut StackPanel, tx: &mut Tx| {
                    s.menu = None;
                    s.clear(tx);
                }),
        );
    let kit = theme.kit();
    row()
        .w_full()
        .px(12.0)
        .py(10.0)
        .gap(8.0)
        .items_center()
        .child(usable(next))
        .child(row().gap(2.0).child(usable(all)).child(join.build(&kit, layer)))
        .children(undo)
        .child(el().grow(1.0))
        .child(more.build(&kit, layer))
}
