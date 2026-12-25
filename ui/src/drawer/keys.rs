//! Keyboard shortcuts of the drawer. `mods.cmd` is Cmd on macOS and Ctrl elsewhere.

use rune::{Key, KeyEvent, Tx};

use super::{Dialog, Drawer, Menu};
use crate::shortcuts::Action;

/// Handles a key press and says whether it was one of the drawer's. Runs before a focused search
/// field, which gets what this leaves.
pub fn press(s: &mut Drawer, event: &KeyEvent, tx: &mut Tx) -> bool {
    // Dialogs and menus have their own keys.
    if !s.open || s.dialog.is_some() || s.menu.is_some() {
        return false;
    }
    let typing = tx.text_focused();
    let shift = event.mods.shift;
    if let Some(key) = tx.physical_key()
        && let Some((action, card)) = s.keys.pressed(key, event.mods)
    {
        // Space and Option with a letter are for typing.
        let types = !event.mods.cmd && !event.mods.ctrl;
        return !(typing && types) && run(s, action, card, false, typing, tx);
    }
    if event.mods.alt {
        return false;
    }
    if event.mods.cmd {
        return command(s, event, shift, typing, tx);
    }
    match &event.key {
        Key::Escape if s.previewing => s.previewing = false,
        Key::Escape if s.search_visible() => s.stop_search(tx),
        Key::Escape => s.close(tx),
        Key::Enter => s.activate(shift, tx),
        Key::Up => s.start_search("", tx),
        Key::Down if typing => {
            s.searching = false;
            tx.blur();
        }
        _ if typing => return false,
        Key::Left => s.step(-1, tx),
        Key::Right | Key::Down => s.step(1, tx),
        Key::Tab => s.step_board(if shift { -1 } else { 1 }, tx),
        Key::Backspace | Key::Delete => s.remove_selected(tx),
        Key::Text(text) => return character(s, text, shift, tx),
        _ => return false,
    }
    true
}

/// Does what a shortcut stands for. `card` counts from 1.
fn run(
    s: &mut Drawer,
    action: Action,
    card: usize,
    plain: bool,
    typing: bool,
    tx: &mut Tx,
) -> bool {
    match (action, s.selected_id()) {
        (Action::QuickPaste, _) => s.paste_at(card - 1, plain, tx),
        (Action::QuickLook, _) => s.preview(!s.previewing, tx),
        (Action::Search, _) => s.start_search("", tx),
        (Action::PreviousPinboard, _) => s.step_board(-1, tx),
        (Action::NextPinboard, _) => s.step_board(1, tx),
        (Action::PasteStack, _) => s.toggle_stack(tx),
        (Action::Copy, Some(id)) if !typing => s.copy(&id, false, tx),
        (Action::Edit, Some(id)) => s.ask(Dialog::Edit(id)),
        (Action::Rename, Some(id)) => s.ask(Dialog::Rename(id)),
        (Action::New, _) => s.ask(Dialog::New),
        (Action::Pin, _) => s.quick_pin(tx),
        _ => return false,
    }
    true
}

fn character(s: &mut Drawer, text: &str, shift: bool, tx: &mut Tx) -> bool {
    let mut characters = text.chars();
    let (Some(c), None) = (characters.next(), characters.next()) else { return false };
    match c {
        ' ' if s.keys.is_default(Action::QuickLook) => s.preview(!s.previewing, tx),
        '/' => s.start_search("", tx),
        '1'..='9' => s.paste_at(c as usize - '1' as usize, shift, tx),
        c if c.is_alphabetic() => s.start_search(text, tx),
        _ => return false,
    }
    true
}

fn command(s: &mut Drawer, event: &KeyEvent, shift: bool, typing: bool, tx: &mut Tx) -> bool {
    let c = match &event.key {
        // In the search field these move the caret, as everywhere.
        Key::Left if !typing => {
            s.step_board(-1, tx);
            return true;
        }
        Key::Right if !typing => {
            s.step_board(1, tx);
            return true;
        }
        Key::Command(c) => *c,
        Key::Text(text) => text.chars().next().unwrap_or_default(),
        _ => return false,
    };
    // With Shift held a layout may report "!" for the 1 key.
    let c = tx.key_base().filter(|_| shift).unwrap_or(c).to_ascii_lowercase();
    let action = match c {
        '1'..='9' => Action::QuickPaste,
        'f' => Action::Search,
        '[' => Action::PreviousPinboard,
        ']' => Action::NextPinboard,
        'c' if shift => Action::PasteStack,
        'c' => Action::Copy,
        'e' => Action::Edit,
        'r' => Action::Rename,
        'n' => Action::New,
        'p' => Action::Pin,
        ',' => {
            s.open_settings(tx);
            return true;
        }
        _ => return false,
    };
    let card = c.to_digit(10).unwrap_or_default() as usize;
    s.keys.is_default(action) && run(s, action, card, shift, typing, tx)
}

impl Drawer {
    pub(super) fn toggle_menu(&mut self, menu: Menu) {
        self.submenu = None;
        self.menu = (self.menu.as_ref() != Some(&menu)).then_some(menu);
    }
}
