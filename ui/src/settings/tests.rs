use rune::Key;

use super::*;
use crate::fake::Fake;
use crate::stage::{PLAIN, PRIMARY};

type Stage = crate::stage::Stage<Preferences>;

impl Stage {
    fn on(tab: Tab, fake: Fake) -> Self {
        let mut settings = Preferences::new(Link::Cut);
        scenes::connect(&mut settings, fake, Platform::Mac);
        settings.tab = tab;
        let Link::Fake(fake) = &settings.link else { unreachable!() };
        let fake = fake.clone();
        let mut stage = Self::open(settings, view, SIZE, fake);
        stage.rt.on_key = Some(Preferences::key);
        stage.rt.poll = Some(Preferences::poll);
        stage
    }

    /// The one change of settings sent since the last call.
    fn changed(&self) -> Settings {
        let sent = self.sent();
        assert_eq!(sent.len(), 1, "{sent:?}");
        assert_eq!(sent[0].command, "settingsSet");
        sent[0].settings.clone().unwrap()
    }

    fn replace(&mut self, field: &str, text: &str) {
        self.click(field);
        self.press(Key::Command('a'), PRIMARY);
        self.type_text(text);
    }
}

#[test]
fn a_switch_sends_only_its_own_setting() {
    let mut stage = Stage::on(Tab::General, Fake::sample());
    stage.click("plain_text_mode");
    assert_eq!(stage.changed(), Settings { plain_text_mode: Some(true), ..Settings::default() });
    assert_eq!(stage.rt.state.settings.plain_text_mode, Some(true));
}

#[test]
fn every_page_opens_from_the_sidebar() {
    let mut stage = Stage::on(Tab::General, Fake::sample());
    for tab in Tab::ALL {
        stage.click(&format!("page-{}", tab.name()));
        assert_eq!(stage.rt.state.tab, tab);
    }
}

#[test]
fn pinboards_can_be_made_renamed_and_deleted() {
    let mut stage = Stage::on(Tab::Pinboards, Fake::empty());
    stage.click("new-board-name");
    stage.type_text("Recipes");
    stage.press(Key::Enter, PLAIN);
    let sent = stage.sent();
    assert_eq!(sent[0].command, "pinboardCreate");
    stage.rt.update(|s, tx| s.heard(Signal::Event(Event::Pinboards), tx));
    stage.settle();
    let board = stage.rt.state.boards[0].clone();
    assert_eq!(board.name, "Recipes");

    stage.click(&format!("rename-{}", board.id));
    stage.replace("board-name", "Food");
    stage.press(Key::Enter, PLAIN);
    assert_eq!(
        stage.sent(),
        [Request { title: Some("Food".into()), ..Request::board("pinboardRename", &board.id) }]
    );
    stage.click(&format!("delete-{}", board.id));
    assert_eq!(stage.sent(), [Request::board("pinboardDelete", &board.id)]);
}

#[test]
fn an_impossible_port_is_put_back() {
    let mut stage = Stage::on(Tab::General, Fake::sample());
    stage.rt.update(|s, tx| {
        s.port = TextEdit::new("80");
        s.apply_port(tx);
    });
    assert!(stage.sent().is_empty());
    assert_eq!(stage.rt.state.port.text, "19845");
    assert!(stage.rt.state.notice.is_some());
    // The message goes away by itself.
    stage.rt.frame(5.0);
    stage.settle();
    assert!(stage.rt.state.notice.is_none());
}

#[test]
fn history_limit_steps_to_round_numbers_and_stops_at_the_ends() {
    let mut fake = Fake::sample();
    fake.settings.history_limit = Some(120);
    let mut stage = Stage::on(Tab::Storage, fake);
    stage.rt.update(|s, tx| s.step_limit(true, tx));
    assert_eq!(stage.changed().history_limit, Some(150));
    for _ in 0..5 {
        stage.rt.update(|s, tx| s.step_limit(false, tx));
    }
    assert_eq!(stage.rt.state.settings.history_limit, Some(HISTORY_LIMITS.0));
}

#[test]
fn apps_to_ignore_are_added_once() {
    let mut stage = Stage::on(Tab::Rules, Fake::sample());
    stage.rt.update(|s, tx| s.ignore_app(" KeePassXC ", tx));
    assert_eq!(stage.changed().ignored_apps, Some(vec!["KeePassXC".to_owned()]));
    stage.rt.update(|s, tx| s.ignore_app("keepassxc", tx));
    assert!(stage.sent().is_empty());
    stage.rt.update(|s, tx| s.allow_app("KeePassXC", tx));
    assert_eq!(stage.changed().ignored_apps, Some(vec![]));
}

#[test]
fn setup_shows_once_and_is_remembered() {
    let mut fake = Fake::sample();
    fake.settings.has_completed_onboarding = Some(false);
    let mut stage = Stage::on(Tab::General, fake);
    assert_eq!(stage.rt.state.setup, Some(0));
    stage.click("next");
    stage.click("next");
    stage.click("next");
    assert_eq!(stage.rt.state.setup, None);
    assert_eq!(stage.changed().has_completed_onboarding, Some(true));
    stage.rt.update(|s, tx| s.heard(Signal::Online, tx));
    assert_eq!(stage.rt.state.setup, None);
}

#[test]
fn granting_the_permission_shows_when_the_window_is_focused_again() {
    let mut stage = Stage::on(Tab::General, Fake::sample());
    assert!(!stage.rt.state.status.accessibility_trusted);
    stage.fake.borrow_mut().trusted = true;
    stage.rt.update(|s, tx| s.focused(true, tx));
    assert!(stage.rt.state.status.accessibility_trusted);
}

#[test]
fn the_permission_button_opens_the_system_settings() {
    use rune::privacy::{SystemSettingsPane, take_open_settings_requests};
    let mut fake = Fake::sample();
    fake.settings.has_completed_onboarding = Some(false);
    let mut stage = Stage::on(Tab::General, fake);
    stage.click("next");
    stage.click("next");
    take_open_settings_requests();
    stage.click("open-permission");
    assert_eq!(take_open_settings_requests(), [SystemSettingsPane::Accessibility]);
    assert_eq!(stage.rt.state.notice, None);
}

#[test]
fn link_previews_can_be_turned_off() {
    let mut stage = Stage::on(Tab::Rules, Fake::sample());
    stage.click("link_previews_enabled");
    let off = Settings { link_previews_enabled: Some(false), ..Settings::default() };
    assert_eq!(stage.changed(), off);
}

#[test]
fn a_shortcut_is_changed_by_pressing_it() {
    let mut stage = Stage::on(Tab::Shortcuts, Fake::sample());
    let change = |keys: &[&str]| Settings {
        shortcuts: Some(keys.iter().map(|&keys| keys.into()).collect()),
        ..Settings::default()
    };
    stage.click("keys-search");
    // One that's taken is refused, and the next can be tried right away.
    stage.chord("mod+e");
    assert!(stage.sent().is_empty() && stage.rt.state.notice.is_some());
    stage.chord("alt+k");
    assert_eq!(stage.changed(), change(&["search=alt+k"]));
    assert_eq!(stage.rt.state.recording, None);

    // Space on its own is for Quick Look only, and Esc leaves things as they were.
    stage.click("keys-edit");
    stage.chord("space");
    stage.press(Key::Escape, PLAIN);
    assert!(stage.sent().is_empty() && stage.rt.state.recording.is_none());

    stage.click("reset-search");
    assert_eq!(stage.changed(), change(&[]));
    assert!(stage.rt.find("reset-search").is_none());
}

#[test]
fn leaving_the_window_stops_waiting_for_keys() {
    let mut stage = Stage::on(Tab::Shortcuts, Fake::sample());
    stage.click("keys-quickLook");
    assert!(stage.rt.state.recording.is_some());
    stage.rt.update(|s, tx| s.focused(false, tx));
    assert!(stage.rt.state.recording.is_none());
}
