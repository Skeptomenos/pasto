//! Keyboard shortcuts of the drawer. `mods.cmd` is Cmd on macOS and Ctrl elsewhere.

use rune::{Key, KeyEvent, Tx};

use super::{Dialog, Drawer, Menu};

/// Handles a key press and says whether it was one of the drawer's. Runs before a focused search
/// field, which gets what this leaves.
pub fn press(s: &mut Drawer, event: &KeyEvent, tx: &mut Tx) -> bool {
    // Dialogs and menus have their own keys.
    if !s.open || s.dialog.is_some() || s.menu.is_some() || event.mods.alt {
        return false;
    }
    let typing = tx.text_focused();
    let shift = event.mods.shift;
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

fn character(s: &mut Drawer, text: &str, shift: bool, tx: &mut Tx) -> bool {
    let mut characters = text.chars();
    let (Some(c), None) = (characters.next(), characters.next()) else { return false };
    match c {
        ' ' => s.preview(!s.previewing, tx),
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
    let selected = s.selected_id();
    match (c, selected) {
        ('1'..='9', _) => s.paste_at(c as usize - '1' as usize, shift, tx),
        ('f', _) => s.start_search("", tx),
        ('[', _) => s.step_board(-1, tx),
        (']', _) => s.step_board(1, tx),
        ('c', Some(id)) if shift => s.add_to_stack(&id, tx),
        ('c', None) if shift => s.toggle_stack(tx),
        ('c', Some(id)) if !typing => s.copy(&id, false, tx),
        ('e', Some(id)) => s.ask(Dialog::Edit(id)),
        ('r', Some(id)) => s.ask(Dialog::Rename(id)),
        ('n', _) => s.ask(Dialog::New),
        ('p', _) => s.quick_pin(tx),
        (',', _) => s.open_settings(tx),
        _ => return false,
    }
    true
}

impl Drawer {
    pub(super) fn toggle_menu(&mut self, menu: Menu) {
        self.submenu = None;
        self.menu = (self.menu.as_ref() != Some(&menu)).then_some(menu);
    }
}
