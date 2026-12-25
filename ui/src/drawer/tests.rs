//! Drives the drawer with keys and the pointer against the fake daemon.

use rune::{Key, Mods, WheelEvent};

use super::*;
use crate::fake::Fake;
use crate::stage::{PLAIN, PRIMARY, SHIFT};

type Stage = crate::stage::Stage<Drawer>;

impl Stage {
    fn new() -> Self {
        Self::with(Fake::sample())
    }

    fn with(fake: Fake) -> Self {
        let mut drawer = Drawer::new(Link::Cut);
        scenes::connect(&mut drawer, fake, Platform::Linux);
        let Link::Fake(fake) = &drawer.link else { unreachable!() };
        let fake = fake.clone();
        let mut stage = Self::open(drawer, view, (1440.0, 900.0), fake);
        stage.rt.on_key = Some(key);
        stage.rt.poll = Some(Drawer::poll);
        stage
    }

    /// The ID of an item in the untouched sample history.
    fn id(at: usize) -> String {
        Fake::sample().items[at].id.clone()
    }

    fn card(at: usize) -> String {
        format!("strip/{}", Self::id(at))
    }

    fn cards_built(&self) -> usize {
        self.rt.elements().iter().filter(|element| element.role == "option").count()
    }
}

fn paste(at: usize, plain: bool) -> Request {
    Request { plain_text: plain.then_some(true), ..Request::on("paste", &Stage::id(at)) }
}

#[test]
fn arrows_choose_a_card_and_return_pastes_it_after_the_drawer_closes() {
    let mut stage = Stage::new();
    stage.press(Key::Right, PLAIN);
    stage.press(Key::Right, PLAIN);
    stage.press(Key::Left, PLAIN);
    assert_eq!(stage.rt.state.selected, 1);
    stage.press(Key::Enter, PLAIN);
    assert_eq!(stage.sent(), [paste(1, false)]);
    assert!(!stage.rt.state.open);
}

#[test]
fn shift_return_and_plain_text_mode_paste_plain() {
    let mut stage = Stage::new();
    stage.press(Key::Enter, SHIFT);
    assert_eq!(stage.sent(), [paste(0, true)]);

    let mut fake = Fake::sample();
    fake.settings.plain_text_mode = Some(true);
    let mut stage = Stage::with(fake);
    stage.press(Key::Enter, PLAIN);
    assert_eq!(stage.sent(), [paste(0, true)]);
}

#[test]
fn return_only_copies_when_automatic_pasting_is_off() {
    let mut fake = Fake::sample();
    fake.settings.paste_automatically = Some(false);
    let mut stage = Stage::with(fake);
    stage.press(Key::Enter, PLAIN);
    assert_eq!(stage.sent(), [Request::on("copy", &Stage::id(0))]);
    assert!(!stage.rt.state.open);
}

#[test]
fn digits_paste_that_card() {
    let mut stage = Stage::new();
    stage.command('3');
    assert_eq!(stage.sent(), [paste(2, false)]);

    let mut stage = Stage::new();
    stage.type_text("2");
    assert_eq!(stage.sent(), [paste(1, false)]);
}

#[test]
fn space_previews_and_escape_steps_back_out() {
    let mut stage = Stage::new();
    stage.press(Key::Text(" ".into()), PLAIN);
    assert!(stage.rt.state.previewing);
    stage.at("preview");
    // The preview follows the selection.
    stage.press(Key::Right, PLAIN);
    stage.at("preview-text");
    stage.press(Key::Escape, PLAIN);
    assert!(!stage.rt.state.previewing && stage.rt.state.open);
    stage.press(Key::Escape, PLAIN);
    assert!(!stage.rt.state.open);
}

#[test]
fn typing_searches_and_escape_clears_the_search_first() {
    let mut stage = Stage::new();
    stage.type_text("work email");
    assert_eq!(stage.rt.state.query.text, "work email");
    assert_eq!(stage.rt.state.shown, [6]);
    stage.press(Key::Enter, PLAIN);
    assert_eq!(stage.sent(), [paste(6, false)]);

    let mut stage = Stage::new();
    stage.command('f');
    stage.type_text("sunrise 12");
    assert_eq!(stage.rt.state.shown, [0; 0]);
    stage.press(Key::Escape, PLAIN);
    assert!(stage.rt.state.open && !stage.rt.state.searching);
    assert_eq!(stage.rt.state.shown.len(), 25);
}

#[test]
fn filters_from_the_menu_become_chips_that_can_be_removed() {
    let mut stage = Stage::new();
    stage.press(Key::Text("/".into()), PLAIN);
    stage.click("filters");
    stage.click("filters-item0");
    assert!(stage.rt.state.filter.pinned);
    assert_eq!(stage.rt.state.shown, [0, 1, 3, 4]);
    stage.click("remove-pinned");
    assert_eq!(stage.rt.state.shown.len(), 25);
}

#[test]
fn tab_and_brackets_go_round_the_pinboards() {
    let mut stage = Stage::new();
    let name = |stage: &Stage| stage.rt.state.current_board().map(|board| board.name.clone());
    stage.press(Key::Tab, PLAIN);
    assert_eq!(name(&stage).as_deref(), Some("Useful Links"));
    stage.command(']');
    assert_eq!(name(&stage).as_deref(), Some("Important Notes"));
    assert_eq!(stage.rt.state.shown, [1, 4]);
    stage.command('[');
    stage.press(Key::Tab, SHIFT);
    assert_eq!(name(&stage), None);
    stage.press(Key::Tab, SHIFT);
    assert_eq!(name(&stage).as_deref(), Some("Code Snippets"));
}

#[test]
fn delete_unpins_on_a_pinboard_and_deletes_in_the_history() {
    let mut stage = Stage::new();
    stage.press(Key::Tab, PLAIN);
    let board = stage.rt.state.boards[0].id.clone();
    stage.press(Key::Backspace, PLAIN);
    let unpin = Request { pinboard: Some(board), ..Request::on("unpin", &Stage::id(0)) };
    assert_eq!(stage.sent(), [unpin]);
    assert!(stage.rt.state.shown.is_empty());

    let mut stage = Stage::new();
    stage.press(Key::Backspace, PLAIN);
    assert_eq!(stage.sent(), [Request::on("delete", &Stage::id(0))]);
    assert_eq!(stage.rt.state.items.len(), 24);
}

#[test]
fn copy_stack_and_pin_shortcuts() {
    let mut stage = Stage::new();
    stage.command('c');
    assert_eq!(stage.sent(), [Request::on("copy", &Stage::id(0))]);
    assert!(stage.rt.state.open);
    stage.press(Key::Command('c'), Mods { shift: true, ..PRIMARY });
    assert_eq!(stage.sent(), [Request::new("stackStart")]);
    stage.press(Key::Right, PLAIN);
    stage.command('p');
    let board = stage.rt.state.boards[0].id.clone();
    let pin = Request { pinboard: Some(board), ..Request::on("pin", &Stage::id(1)) };
    assert_eq!(stage.sent(), [pin]);
}

#[test]
fn rename_dialog_saves_with_return_and_escape_leaves_the_drawer_open() {
    let mut stage = Stage::new();
    stage.command('r');
    stage.type_text("Cafés");
    stage.press(Key::Enter, PLAIN);
    let rename = Request { title: Some("Cafés".into()), ..Request::on("rename", &Stage::id(0)) };
    assert_eq!(stage.sent(), [rename]);
    assert_eq!(stage.rt.state.items[0].header_title(), "Cafés");

    stage.command('r');
    stage.press(Key::Escape, PLAIN);
    assert!(stage.rt.state.dialog.is_none() && stage.rt.state.open);
    assert!(stage.sent().is_empty());
}

#[test]
fn writing_a_new_item_takes_several_lines() {
    let mut stage = Stage::new();
    stage.command('n');
    stage.type_text("one");
    stage.press(Key::Enter, PLAIN);
    stage.type_text("two");
    assert!(stage.rt.state.dialog.is_some());
    stage.press(Key::Enter, PRIMARY);
    let [added] = &stage.sent()[..] else { panic!("one command") };
    assert_eq!(added.command, "addText");
    assert_eq!(added.text.as_deref(), Some("one\ntwo"));
    assert_eq!(added.no_clipboard, Some(true));
}

#[test]
fn editing_sends_only_what_changed() {
    let mut stage = Stage::new();
    stage.press(Key::Right, PLAIN);
    stage.command('e');
    stage.type_text("!");
    stage.click("save");
    let sent = stage.sent();
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].command, "editText");
    assert!(sent[0].text.as_ref().unwrap().contains('!'));
}

#[test]
fn a_new_pinboard_takes_the_item_it_was_made_for() {
    let mut stage = Stage::new();
    stage.rt.update(|s, _| s.ask(Dialog::NewBoard(Some(Stage::id(2)))));
    stage.settle();
    stage.type_text("Photos");
    stage.click("color-Pink");
    stage.click("save");
    let sent = stage.sent();
    assert_eq!(sent[0].color.as_deref(), Some("#FF2D55"));
    assert_eq!(sent[1].command, "pin");
    assert_eq!(stage.rt.state.items[2].pinboards, ["Photos"]);
}

#[test]
fn double_clicking_a_card_pastes_it() {
    let mut stage = Stage::new();
    stage.double_click(&Stage::card(3));
    assert_eq!(stage.sent(), [paste(3, false)]);
}

#[test]
fn right_clicking_a_card_opens_its_menu() {
    let mut stage = Stage::new();
    let (x, y) = stage.at(&Stage::card(1));
    stage.rt.secondary_down(x, y);
    stage.rt.secondary_up(x, y);
    stage.settle();
    assert_eq!(stage.rt.state.selected, 1);
    // Paste, Paste as Plain Text, Copy.
    stage.click("card-menu-item2");
    assert_eq!(stage.sent(), [Request::on("copy", &Stage::id(1))]);
    assert!(stage.rt.state.menu.is_none());
}

#[test]
fn dropping_a_card_on_a_tab_pins_it_there() {
    let mut stage = Stage::new();
    let board = stage.rt.state.boards[3].id.clone();
    let (from, to) = (stage.at(&Stage::card(2)), stage.at(&format!("tab-{board}")));
    stage.drag(from, to);
    let pin = Request { pinboard: Some(board), ..Request::on("pin", &Stage::id(2)) };
    assert_eq!(stage.sent(), [pin]);
    assert_eq!(stage.rt.state.drop_on, None);
}

#[test]
fn only_cards_near_the_screen_are_built_and_the_wheel_scrolls_them() {
    let mut fake = Fake::sample();
    let item = fake.items[24].clone();
    fake.items.extend((0..2000).map(|n| Item { id: format!("more-{n}"), ..item.clone() }));
    let mut stage = Stage::with(fake);
    assert_eq!(stage.rt.state.shown.len(), 2025);
    assert!(stage.cards_built() < 20, "{} cards built", stage.cards_built());

    let first = Stage::card(0);
    let before = stage.at(&first).0;
    stage.rt.wheel_event(WheelEvent::new(0.0, -120.0).at(700.0, 750.0).notch(true));
    stage.settle();
    let after = stage.rt.find(&first).map_or(f32::NEG_INFINITY, |at| at.0);
    assert!(after < before - 50.0, "{before} -> {after}");

    // The selection scrolls into view, however far away.
    stage.rt.update(|s, tx| {
        s.select(1500);
        s.reveal_selected(tx);
    });
    stage.settle();
    let (x, _) = stage.at("strip/more-1475");
    assert!((600.0..840.0).contains(&x), "selected card at {x}");
}

#[test]
fn dragging_the_top_edge_resizes_and_saves_once() {
    let mut stage = Stage::new();
    let (x, y) = stage.at("resize");
    stage.drag((x, y), (x, y - 100.0));
    assert_eq!(stage.rt.state.height(), 406.0);
    let change = Settings { drawer_height: Some(406), ..Settings::default() };
    assert_eq!(stage.sent(), [Request::change(change)]);
    stage.drag((x, y - 100.0), (x, y + 300.0));
    assert_eq!(stage.rt.state.height(), MIN_HEIGHT);
    assert!(stage.rt.state.compact());
}

#[test]
fn pressing_beside_the_panel_closes_the_preview_and_then_the_drawer() {
    let mut stage = Stage::new();
    stage.press(Key::Text(" ".into()), PLAIN);
    let press = |stage: &mut Stage| {
        stage.rt.pointer_down(40.0, 40.0);
        stage.rt.pointer_up(40.0, 40.0);
        stage.settle();
    };
    press(&mut stage);
    assert!(stage.rt.state.open && !stage.rt.state.previewing);
    press(&mut stage);
    assert!(!stage.rt.state.open);
}

#[test]
fn the_shortcut_closes_an_open_drawer_or_moves_to_the_next_pinboard() {
    let mut stage = Stage::new();
    stage.rt.update(Drawer::shortcut);
    assert!(!stage.rt.state.open);
    stage.rt.update(Drawer::shortcut);
    assert!(stage.rt.state.open);

    let mut fake = Fake::sample();
    fake.settings.cycle_pinboards_on_repeat_shortcut = Some(true);
    let mut stage = Stage::with(fake);
    stage.rt.update(Drawer::shortcut);
    assert!(stage.rt.state.open);
    assert_eq!(stage.rt.state.board.as_ref(), Some(&stage.rt.state.boards[0].id));
}

#[test]
fn a_refused_paste_reopens_the_drawer_and_says_why() {
    let mut stage = Stage::new();
    // The daemon has dropped the item since the list was read.
    stage.fake.borrow_mut().items.remove(0);
    stage.press(Key::Enter, PLAIN);
    assert!(stage.rt.state.open);
    assert!(stage.rt.state.notice.as_ref().unwrap().contains("No clipboard item"));
}

#[test]
fn the_selection_stays_on_its_item_when_something_new_is_copied() {
    let mut stage = Stage::new();
    stage.press(Key::Right, PLAIN);
    let new = Item { id: "new".into(), ..stage.rt.state.items[7].clone() };
    stage.fake.borrow_mut().items.insert(0, new);
    stage.rt.update(|s, tx| s.heard(Signal::Event(Event::Items), tx));
    assert_eq!(stage.rt.state.selected, 2);
    assert_eq!(stage.rt.state.selected_id(), Some(Stage::id(1)));
}

#[test]
fn cards_know_their_app_icon_and_do_without_one() {
    let mut fake = Fake::sample();
    fake.items[1].source_app_bundle_id = None;
    let stage = Stage::with(fake);
    let state = &stage.rt.state;
    assert!(state.pictures.app_icon(&state.items[0]).is_some());
    assert!(state.pictures.app_icon(&state.items[1]).is_none());
}

#[test]
fn changed_shortcuts_replace_the_old_ones() {
    let mut fake = Fake::sample();
    let changed = ["search=alt+k", "quickPaste=ctrl+alt+1", "quickLook=alt+y"];
    fake.settings.shortcuts = Some(changed.map(String::from).into());
    let mut stage = Stage::with(fake);
    stage.command('f');
    assert!(!stage.rt.state.searching);
    stage.press(Key::Text(" ".into()), PLAIN);
    assert!(!stage.rt.state.previewing);
    stage.chord("alt+y");
    assert!(stage.rt.state.previewing);
    stage.chord("alt+y");
    stage.command('2');
    assert!(stage.sent().is_empty());
    stage.chord("ctrl+alt+2");
    assert_eq!(stage.sent(), [paste(1, false)]);
    stage.rt.update(Drawer::show);
    stage.settle();
    stage.chord("alt+k");
    assert!(stage.rt.state.searching);
    // While searching, Option with a letter types.
    stage.chord("alt+y");
    assert!(!stage.rt.state.previewing);
}

#[test]
fn the_drawer_opens_on_the_newest_card() {
    let mut stage = Stage::new();
    stage.press(Key::Right, PLAIN);
    assert_eq!(stage.rt.state.selected, 1);
    stage.rt.update(Drawer::close);
    stage.rt.update(|s, tx| s.heard(Signal::Event(Event::Items), tx));
    stage.rt.update(Drawer::show);
    assert_eq!(stage.rt.state.selected, 0);
}
