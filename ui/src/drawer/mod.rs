//! The bottom drawer: its state and everything it can do. The views are in the submodules.

mod cards;
mod dialogs;
mod keys;
mod menus;
mod preview;
#[cfg(any(test, debug_assertions))]
pub mod scenes;
#[cfg(test)]
mod tests;
mod top_bar;
mod view;

use std::cell::Cell;
use std::time::Duration;

use rune::{PointerPress, TextEdit, Tx};

use crate::client::{Failure, Signal};
use crate::link::{Link, Linked, Reply, call};
use crate::model::{Filter, Kind};
use crate::pictures::{self, HasPictures, Pictures};
use crate::platform::Platform;
use crate::shell::Shell;
use crate::shortcuts::Keymap;
use crate::wire::{Event, Item, Pinboard, Request, Settings, Stack};

pub use keys::press as key;
pub use view::view;

const MIN_HEIGHT: f32 = 196.0;
const MAX_HEIGHT: f32 = 460.0;
const DEFAULT_HEIGHT: f32 = 306.0;
const COMPACT_BELOW: f32 = 236.0;
/// The closing animation, in seconds.
const CLOSING: f32 = 0.12;
const NOTICE: Duration = Duration::from_secs(4);
const CAROUSEL: &str = "cards";
const SEARCH: &str = "search";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Daemon {
    Connecting,
    Online,
    Offline,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Dialog {
    Rename(String),
    Edit(String),
    New,
    /// Creates a Pinboard, and pins this item to it.
    NewBoard(Option<String>),
    EditBoard(String),
    Clear,
}

/// What the open dialog's fields hold.
#[derive(Default)]
pub struct Form {
    pub title: TextEdit,
    pub text: TextEdit,
    pub color: String,
    /// The Pinboard a new item goes to.
    pub board: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Menu {
    Card(String, PointerPress),
    Board(String, PointerPress),
    More,
    Filters,
    /// The preview's Pin button.
    Pin(String),
    /// Which Pinboard a new item goes to.
    Destination,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Submenu {
    Pin,
    Color,
    Kind,
    App,
    Date,
}

pub struct Drawer {
    link: Link<Self>,
    pub platform: Platform,
    /// The current time in Unix seconds; fixed in scenes.
    pub now: fn() -> i64,
    pub shell: Option<Shell>,

    pub daemon: Daemon,
    pub items: Vec<Item>,
    pub boards: Vec<Pinboard>,
    pub settings: Settings,
    pub keys: Keymap,
    pub stack: Stack,
    /// Whether macOS lets the daemon press Cmd+V.
    pub trusted: bool,

    pub open: bool,
    /// The ID of the Pinboard on show; `None` is the whole history.
    pub board: Option<String>,
    pub searching: bool,
    pub query: TextEdit,
    pub filter: Filter,
    /// Indices into `items`, after the Pinboard and filters.
    pub shown: Vec<usize>,
    /// An index into `shown`.
    pub selected: usize,
    pub previewing: bool,
    /// Shows an image's recognized text in the preview instead of the image.
    pub transcript: bool,
    pub dialog: Option<Dialog>,
    pub form: Form,
    pub menu: Option<Menu>,
    pub submenu: Option<Submenu>,
    /// The Pinboard a card is held over.
    pub drop_on: Option<String>,
    /// A short message above the cards, such as why a paste failed.
    pub notice: Option<String>,
    pub pictures: Pictures,
    /// Space the Dock takes at the left, right and bottom, in points.
    pub dock: Vec<([f32; 2], [f32; 3])>,

    notice_ends: Option<f64>,
    hides_at: Option<f64>,
    /// How far below the top edge the resize drag holds it.
    grip: f32,
    scroll_x: f32,
    /// The carousel's width, known once it is laid out.
    width: Cell<f32>,
    #[cfg(any(test, debug_assertions))]
    pub backdrop: bool,
}

impl Linked for Drawer {
    fn link(&self) -> &Link<Self> {
        &self.link
    }

    fn heard(&mut self, signal: Signal, tx: &mut Tx) {
        match signal {
            Signal::Online => {
                self.daemon = Daemon::Online;
                self.load_settings(tx);
                self.load_boards(tx);
                self.load_items(tx);
                self.load_stack(tx);
                self.load_status(tx);
            }
            Signal::Offline => self.daemon = Daemon::Offline,
            Signal::Event(Event::Items) => {
                self.pictures.retry_missing();
                self.load_items(tx);
            }
            Signal::Event(Event::Pinboards) => {
                self.load_boards(tx);
                self.load_items(tx);
            }
            Signal::Event(Event::Stack) => self.load_stack(tx),
            Signal::Event(Event::Settings) => {
                self.load_settings(tx);
                self.load_status(tx);
            }
            Signal::Event(Event::OpenDrawer) => self.shortcut(tx),
            Signal::Event(Event::CloseDrawer) => self.close(tx),
        }
    }
}

impl HasPictures for Drawer {
    fn pictures(&mut self) -> &mut Pictures {
        &mut self.pictures
    }
}

impl Drawer {
    pub fn new(link: Link<Self>) -> Self {
        Self {
            link,
            platform: Platform::HERE,
            now: crate::platform::now,
            shell: None,
            daemon: Daemon::Connecting,
            items: vec![],
            boards: vec![],
            settings: Settings::default(),
            keys: Keymap::default(),
            stack: Stack::default(),
            trusted: true,
            open: false,
            board: None,
            searching: false,
            query: TextEdit::default(),
            filter: Filter::default(),
            shown: vec![],
            selected: 0,
            previewing: false,
            transcript: false,
            dialog: None,
            form: Form::default(),
            menu: None,
            submenu: None,
            drop_on: None,
            notice: None,
            pictures: Pictures::default(),
            dock: vec![],
            notice_ends: None,
            hides_at: None,
            grip: 0.0,
            scroll_x: 0.0,
            width: Cell::new(0.0),
            #[cfg(any(test, debug_assertions))]
            backdrop: false,
        }
    }

    /// Leaves the state it had at launch for a live one.
    pub fn connect(&mut self, link: Link<Self>, shell: Shell) {
        self.link = link;
        self.shell = Some(shell);
    }

    // Reading from the daemon.

    fn load_items(&mut self, tx: &mut Tx) {
        // Everything is loaded so that searching never waits for the socket.
        let all = Request { limit: Some(0), ..Request::new("list") };
        call(self, tx, all, |s, reply, tx| {
            if let Some(items) = s.answer(reply, tx).and_then(|reply| reply.items) {
                let selected = s.selected_item().map(|item| item.id.clone());
                s.items = items;
                s.refresh(tx);
                s.reselect(selected);
            }
        });
    }

    fn load_boards(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("pinboardsList"), |s, reply, tx| {
            if let Some(boards) = s.answer(reply, tx).and_then(|reply| reply.pinboards) {
                s.boards = boards;
                if s.current_board().is_none() {
                    s.board = None;
                }
                s.refresh(tx);
            }
        });
    }

    fn load_settings(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("settingsGet"), Self::took_settings);
    }

    fn took_settings(&mut self, reply: Reply, tx: &mut Tx) {
        if let Some(settings) = self.answer(reply, tx).and_then(|reply| reply.settings) {
            self.keys = Keymap::new(&settings);
            self.settings = settings;
            if let Some(shell) = &self.shell {
                let hidden = self.settings.show_during_screen_sharing == Some(false);
                shell.drawer.set_exclude_from_capture(hidden);
            }
        }
    }

    fn load_stack(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("stackStatus"), |s, reply, tx| {
            if let Some(stack) = s.answer(reply, tx).and_then(|reply| reply.stack) {
                s.stack = stack;
            }
        });
    }

    fn load_status(&mut self, tx: &mut Tx) {
        call(self, tx, Request::new("status"), |s, reply, tx| {
            if let Some(status) = s.answer(reply, tx).and_then(|reply| reply.status) {
                s.trusted = status.accessibility_trusted;
            }
        });
    }

    /// The reply, or `None` after telling the user what went wrong.
    fn answer(&mut self, reply: Reply, tx: &mut Tx) -> Option<crate::wire::Response> {
        match reply {
            Ok(response) => Some(response),
            Err(Failure::Offline) => {
                self.daemon = Daemon::Offline;
                None
            }
            Err(Failure::Refused(reason)) => {
                self.say(reason, tx);
                None
            }
        }
    }

    /// Sends a command whose effect arrives as an event.
    fn send(&mut self, request: Request, tx: &mut Tx) {
        call(self, tx, request, |s, reply, tx| {
            s.answer(reply, tx);
        });
    }

    fn say(&mut self, message: impl Into<String>, tx: &mut Tx) {
        self.notice = Some(message.into());
        self.notice_ends = Some(tx.t() + NOTICE.as_secs_f64());
        tx.wake_after(NOTICE);
    }

    // Opening and closing.

    /// The open shortcut or `pasto open`: opens, or on a repeat closes or moves to the next
    /// Pinboard.
    pub fn shortcut(&mut self, tx: &mut Tx) {
        if !self.open {
            self.show(tx);
        } else if self.settings.cycle_pinboards_on_repeat_shortcut == Some(true) {
            self.step_board(1, tx);
        } else {
            self.close(tx);
        }
    }

    pub fn show(&mut self, tx: &mut Tx) {
        if !self.open {
            // The newest card, whatever was selected or copied since the last time.
            self.selected = 0;
        }
        self.open = true;
        self.hides_at = None;
        self.notice = None;
        self.reveal_selected(tx);
        if self.platform == Platform::Mac {
            self.load_status(tx);
        }
        if let Some(shell) = &self.shell {
            shell.drawer.show();
            shell.drawer.request_keys();
        }
    }

    pub fn close(&mut self, tx: &mut Tx) {
        if self.open {
            self.dismiss_all();
            self.hides_at = Some(tx.t() + f64::from(CLOSING));
            tx.wake_after(Duration::from_secs_f32(CLOSING));
        }
    }

    fn dismiss_all(&mut self) {
        self.open = false;
        self.previewing = false;
        self.dialog = None;
        self.menu = None;
        self.submenu = None;
        self.drop_on = None;
    }

    pub fn poll(&mut self, now: f64, _: &mut Tx) -> bool {
        let mut changed = self.pictures.poll();
        // Wakes can come a hair before the time they were asked for.
        let due = |at: Option<f64>| at.is_some_and(|at| now + 0.002 >= at);
        if due(self.hides_at) {
            self.hides_at = None;
            if let Some(shell) = &self.shell {
                shell.drawer.release_keys();
                shell.drawer.hide();
            }
        }
        if due(self.notice_ends) {
            self.notice_ends = None;
            self.notice = None;
            changed = true;
        }
        changed
    }

    /// Closes at once and runs `then` when the compositor has given the focus back, so that a
    /// paste lands in the app the user came from.
    fn close_then(&mut self, tx: &mut Tx, then: impl FnOnce(&mut Self, &mut Tx) + Send + 'static) {
        self.dismiss_all();
        self.hides_at = None;
        tx.instant();
        match &self.shell {
            Some(shell) => {
                shell.drawer.release_keys();
                shell.drawer.hide();
                shell.drawer.after_hidden(then);
            }
            None => then(self, tx),
        }
    }

    pub fn open_settings(&mut self, tx: &mut Tx) {
        self.close(tx);
        if let Some(shell) = &self.shell {
            shell.open_settings();
        }
    }

    pub fn toggle_stack(&mut self, tx: &mut Tx) {
        match &self.shell {
            Some(shell) => shell.toggle_stack(),
            None => {
                let command = if self.stack.is_active { "stackStop" } else { "stackStart" };
                self.send(Request::new(command), tx);
            }
        }
    }

    // Size.

    pub fn height(&self) -> f32 {
        self.settings
            .drawer_height
            .map_or(DEFAULT_HEIGHT, |height| height as f32)
            .clamp(MIN_HEIGHT, MAX_HEIGHT)
    }

    pub fn compact(&self) -> bool {
        self.settings.compact_mode == Some(true) || self.height() < COMPACT_BELOW
    }

    fn card_width(&self) -> f32 {
        if self.compact() { 184.0 } else { 216.0 }
    }

    fn card_gap(&self) -> f32 {
        if self.compact() { 10.0 } else { 14.0 }
    }

    // Pinboards and search.

    pub fn current_board(&self) -> Option<&Pinboard> {
        self.boards.iter().find(|board| Some(&board.id) == self.board.as_ref())
    }

    pub fn show_board(&mut self, id: Option<String>, tx: &mut Tx) {
        self.board = id;
        self.start_over(tx);
    }

    /// Pressing the Pinboard on show goes back to the whole history.
    fn toggle_board(&mut self, id: &str, tx: &mut Tx) {
        let again = self.board.as_deref() == Some(id);
        self.show_board((!again).then(|| id.to_owned()), tx);
    }

    /// Moves `by` tabs, where the history is one of them, going round at the ends.
    fn step_board(&mut self, by: isize, tx: &mut Tx) {
        let at = self.boards.iter().position(|board| Some(&board.id) == self.board.as_ref());
        let tabs = self.boards.len() as isize + 1;
        let next = (at.map_or(0, |at| at as isize + 1) + by).rem_euclid(tabs);
        let id = (next > 0).then(|| self.boards[next as usize - 1].id.clone());
        self.show_board(id, tx);
    }

    fn start_search(&mut self, first: &str, tx: &mut Tx) {
        self.searching = true;
        if !first.is_empty() {
            self.query = TextEdit::new(first);
            self.search_changed(tx);
        }
        tx.focus_when_shown(SEARCH, false);
    }

    fn search_changed(&mut self, tx: &mut Tx) {
        self.filter.query.clone_from(&self.query.text);
        self.start_over(tx);
    }

    fn stop_search(&mut self, tx: &mut Tx) {
        self.searching = false;
        tx.blur();
        self.clear_filters(tx);
    }

    fn clear_filters(&mut self, tx: &mut Tx) {
        self.query = TextEdit::default();
        self.filter = Filter::default();
        self.start_over(tx);
    }

    /// Whether the search bar stands in for the tabs.
    fn search_visible(&self) -> bool {
        self.searching || self.filter.is_active()
    }

    // Selection.

    fn refresh(&mut self, tx: &mut Tx) {
        let board = self.current_board().map(|board| board.name.clone());
        self.shown = self.filter.apply(&self.items, board.as_deref(), (self.now)());
        self.selected = self.selected.min(self.shown.len().saturating_sub(1));
        if self.shown.is_empty() {
            self.previewing = false;
        }
        self.load_pictures(tx);
    }

    fn start_over(&mut self, tx: &mut Tx) {
        self.selected = 0;
        self.refresh(tx);
        self.reveal_selected(tx);
    }

    /// Follows the selected item to where it moved, if it is still there.
    fn reselect(&mut self, id: Option<String>) {
        let at = self.shown.iter().position(|&at| Some(&self.items[at].id) == id.as_ref());
        self.selected = at.unwrap_or(self.selected);
    }

    fn shown_item(&self, at: usize) -> Option<&Item> {
        self.items.get(*self.shown.get(at)?)
    }

    pub fn selected_item(&self) -> Option<&Item> {
        self.shown_item(self.selected)
    }

    fn selected_id(&self) -> Option<String> {
        self.selected_item().map(|item| item.id.clone())
    }

    fn item(&self, id: &str) -> Option<&Item> {
        self.items.iter().find(|item| item.id == id)
    }

    fn select(&mut self, at: usize) {
        if at < self.shown.len() {
            self.transcript &= self.selected == at;
            self.selected = at;
        }
    }

    fn preview(&mut self, open: bool, tx: &mut Tx) {
        self.previewing = open && self.selected_item().is_some();
        self.transcript = false;
        preview::opened(self, tx);
    }

    fn step(&mut self, by: isize, tx: &mut Tx) {
        if let Some(at) = self.selected.checked_add_signed(by) {
            self.select(at);
            self.reveal_selected(tx);
        }
    }

    /// Scrolls the selected card to the middle, or the first one to the start.
    fn reveal_selected(&mut self, tx: &mut Tx) {
        let card = self.card_width();
        let at = self.selected as f32 * (card + self.card_gap());
        let middle = view::CARDS_X + at - (self.width.get() - card) / 2.0;
        let x = if self.selected == 0 { 0.0 } else { middle.max(0.0) };
        tx.scroll_to_x(CAROUSEL, x);
        self.scroll_x = x;
        self.load_pictures(tx);
        preview::opened(self, tx);
    }

    fn scrolled(&mut self, x: f32, tx: &mut Tx) {
        self.scroll_x = x;
        self.load_pictures(tx);
    }

    /// Asks for the pictures of the cards on screen and a few to either side.
    fn load_pictures(&mut self, tx: &mut Tx) {
        let pitch = self.card_width() + self.card_gap();
        let width = if self.width.get() > 0.0 { self.width.get() } else { 2000.0 };
        let first = ((self.scroll_x / pitch) as usize).saturating_sub(4);
        let last = ((self.scroll_x + width) / pitch) as usize + 6;
        let near = self.shown.iter().skip(first).take(last - first);
        let near: Vec<Item> = near.filter_map(|&at| self.items.get(at)).cloned().collect();
        pictures::load(self, &near, tx);
    }

    // Acting on items.

    fn plain(&self, shift: bool) -> Option<bool> {
        (shift || self.settings.plain_text_mode == Some(true)).then_some(true)
    }

    fn paste_at(&mut self, at: usize, plain: bool, tx: &mut Tx) {
        let Some(item) = self.shown_item(at) else { return };
        let request = Request { plain_text: self.plain(plain), ..Request::on("paste", &item.id) };
        self.selected = 0;
        self.close_then(tx, move |s, tx| {
            call(s, tx, request, |s, reply, tx| {
                // The reason would be lost with the drawer closed.
                if let Err(Failure::Refused(reason)) = reply {
                    s.show(tx);
                    s.say(reason, tx);
                }
            });
        });
    }

    /// Return: pastes, or only copies when Paste Automatically is off.
    fn activate(&mut self, plain: bool, tx: &mut Tx) {
        if self.settings.paste_automatically != Some(false) {
            self.paste_at(self.selected, plain, tx);
        } else if let Some(id) = self.selected_id() {
            self.copy(&id, plain, tx);
            self.close(tx);
        }
    }

    fn copy(&mut self, id: &str, plain: bool, tx: &mut Tx) {
        let request = Request { plain_text: self.plain(plain), ..Request::on("copy", id) };
        call(self, tx, request, |s, reply, tx| {
            if s.answer(reply, tx).is_some() {
                s.say("Copied", tx);
            }
        });
    }

    /// Copies something other than the item itself, such as a colour's RGB form. Only the daemon
    /// writes to the clipboard, so this adds the text to the history too.
    fn copy_text(&mut self, text: &str, tx: &mut Tx) {
        let request = Request { text: Some(text.into()), ..Request::new("addText") };
        call(self, tx, request, |s, reply, tx| {
            if s.answer(reply, tx).is_some() {
                s.say("Copied", tx);
            }
        });
    }

    fn add_to_stack(&mut self, id: &str, tx: &mut Tx) {
        self.send(Request::on("stackPush", id), tx);
    }

    fn pin(&mut self, item: &str, board: &str, on: bool, tx: &mut Tx) {
        let command = if on { "pin" } else { "unpin" };
        let request = Request { pinboard: Some(board.into()), ..Request::on(command, item) };
        self.send(request, tx);
    }

    fn is_in(&self, item: &str, board: &str) -> bool {
        let name = self.boards.iter().find(|b| b.id == board).map(|b| &b.name);
        self.item(item).zip(name).is_some_and(|(item, name)| item.pinboards.contains(name))
    }

    fn toggle_pin(&mut self, item: &str, board: &str, tx: &mut Tx) {
        let on = !self.is_in(item, board);
        self.pin(item, board, on, tx);
    }

    /// Cmd+P: the Pinboard on show, else the first, else a new one.
    fn quick_pin(&mut self, tx: &mut Tx) {
        let Some(item) = self.selected_id() else { return };
        match self.board.clone().or_else(|| self.boards.first().map(|board| board.id.clone())) {
            Some(board) => self.toggle_pin(&item, &board, tx),
            None => self.ask(Dialog::NewBoard(Some(item))),
        }
    }

    /// Delete takes a card off the Pinboard on show, or out of the history.
    fn remove_selected(&mut self, tx: &mut Tx) {
        let Some(item) = self.selected_id() else { return };
        match self.board.clone() {
            Some(board) => self.pin(&item, &board, false, tx),
            None => self.send(Request::on("delete", &item), tx),
        }
    }

    fn change(&mut self, settings: Settings, tx: &mut Tx) {
        call(self, tx, Request::change(settings), Self::took_settings);
    }

    // Dialogs.

    pub fn ask(&mut self, dialog: Dialog) {
        let mut form = Form { color: "#0A84FF".into(), ..Form::default() };
        match &dialog {
            Dialog::Rename(id) => {
                let title = self.item(id).and_then(|item| item.custom_title.clone());
                form.title = TextEdit::new(title.unwrap_or_default());
            }
            Dialog::Edit(id) => {
                let Some(item) = self.item(id).filter(|item| item.is_text()) else { return };
                form.title = TextEdit::new(item.custom_title.clone().unwrap_or_default());
                form.text = TextEdit::new(item.text_content.clone().unwrap_or_default());
            }
            Dialog::New => form.board.clone_from(&self.board),
            Dialog::EditBoard(id) => {
                let Some(board) = self.boards.iter().find(|board| board.id == *id) else { return };
                form.title = TextEdit::new(board.name.clone());
                form.color = board.color_hex.to_uppercase();
            }
            Dialog::NewBoard(_) | Dialog::Clear => {}
        }
        self.form = form;
        self.menu = None;
        self.dialog = Some(dialog);
    }

    /// Whether the dialog's fields can be saved.
    pub fn can_save(&self) -> bool {
        match &self.dialog {
            Some(Dialog::NewBoard(_) | Dialog::EditBoard(_)) => {
                !self.form.title.text.trim().is_empty()
            }
            Some(Dialog::New) => !self.form.text.text.trim().is_empty(),
            _ => true,
        }
    }

    pub fn save(&mut self, tx: &mut Tx) {
        if !self.can_save() {
            return;
        }
        let Some(dialog) = self.dialog.take() else { return };
        let form = std::mem::take(&mut self.form);
        let title = form.title.text.trim().to_owned();
        match dialog {
            Dialog::Rename(id) => self.rename(&id, &title, tx),
            Dialog::Edit(id) => {
                let Some(item) = self.item(&id) else { return };
                let text = form.text.text.clone();
                let retitled = item.custom_title.as_deref().unwrap_or_default() != title;
                let edited = item.text_content.as_ref() != Some(&text);
                if retitled {
                    self.rename(&id, &title, tx);
                }
                if edited {
                    self.send(Request { text: Some(text), ..Request::on("editText", &id) }, tx);
                }
            }
            Dialog::New => {
                let request = Request {
                    text: Some(form.text.text.clone()),
                    title: (!title.is_empty()).then_some(title),
                    pinboard: form.board.clone(),
                    // Keep whatever the user has copied.
                    no_clipboard: Some(true),
                    ..Request::new("addText")
                };
                self.send(request, tx);
            }
            Dialog::NewBoard(item) => {
                let request = Request {
                    title: Some(title),
                    color: Some(form.color.clone()),
                    ..Request::new("pinboardCreate")
                };
                call(self, tx, request, move |s, reply, tx| {
                    let board = s.answer(reply, tx).and_then(|reply| reply.pinboard);
                    if let Some((item, board)) = item.zip(board) {
                        s.pin(&item, &board.id, true, tx);
                    }
                });
            }
            Dialog::EditBoard(id) => {
                let Some(board) = self.boards.iter().find(|board| board.id == id).cloned() else {
                    return;
                };
                if board.name != title {
                    let rename = Request::board("pinboardRename", &id);
                    self.send(Request { title: Some(title), ..rename }, tx);
                }
                if !board.color_hex.eq_ignore_ascii_case(&form.color) {
                    self.recolor(&id, &form.color, tx);
                }
            }
            Dialog::Clear => {}
        }
    }

    /// An empty title goes back to the kind's name.
    fn rename(&mut self, id: &str, title: &str, tx: &mut Tx) {
        let request = Request::on("rename", id);
        let request = if title.is_empty() {
            Request { clear_title: Some(true), ..request }
        } else {
            Request { title: Some(title.into()), ..request }
        };
        self.send(request, tx);
    }

    fn recolor(&mut self, board: &str, color: &str, tx: &mut Tx) {
        let request = Request::board("pinboardColor", board);
        self.send(Request { color: Some(color.into()), ..request }, tx);
    }

    /// `to` is the Pinboard's new place, counting from 0.
    fn move_board(&mut self, board: &str, to: usize, tx: &mut Tx) {
        let request = Request::board("pinboardMove", board);
        self.send(Request { position: Some(to as i64 + 1), ..request }, tx);
    }

    fn clear_history(&mut self, everything: bool, tx: &mut Tx) {
        self.dialog = None;
        self.send(Request { include_pinned: Some(everything), ..Request::new("clear") }, tx);
    }

    fn toggle_kind(&mut self, kind: Kind, tx: &mut Tx) {
        self.filter.kind = (self.filter.kind != Some(kind)).then_some(kind);
        self.start_over(tx);
    }

    /// The Dock's left, right and bottom insets on the display of this size.
    fn dock_on(&self, size: (f32, f32)) -> [f32; 3] {
        let same = |a: f32, b: f32| (a - b).abs() < 1.0;
        let found = self.dock.iter().find(|(of, _)| same(of[0], size.0) && same(of[1], size.1));
        found.map_or([0.0; 3], |(_, insets)| *insets)
    }
}
