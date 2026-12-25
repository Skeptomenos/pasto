//! The shortcuts people can change: how they are stored, what they are called, and which ones
//! can't be used.
//!
//! Defaults go by the letter a key types, as in every app. A chosen shortcut goes by the key itself,
//! so it is the one that was pressed on any keyboard layout.

use rune::{Mods, PhysicalKeyCode, Shortcut};

use crate::platform::Platform;
use crate::wire::Settings;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    OpenDrawer,
    PasteStack,
    /// Stands for the cards 1 to 9: the modifiers are kept and the digit picks the card.
    QuickPaste,
    QuickLook,
    Search,
    PreviousPinboard,
    NextPinboard,
    New,
    Edit,
    Rename,
    Pin,
    Copy,
}

impl Action {
    pub const ALL: [Self; 12] = [
        Self::OpenDrawer,
        Self::PasteStack,
        Self::QuickPaste,
        Self::QuickLook,
        Self::Search,
        Self::PreviousPinboard,
        Self::NextPinboard,
        Self::New,
        Self::Edit,
        Self::Rename,
        Self::Pin,
        Self::Copy,
    ];

    /// Its name in the settings, and its default.
    fn stored(self) -> (&'static str, &'static str) {
        match self {
            Self::OpenDrawer => ("openDrawer", "mod+shift+v"),
            Self::PasteStack => ("pasteStack", "mod+shift+c"),
            Self::QuickPaste => ("quickPaste", "mod+1"),
            Self::QuickLook => ("quickLook", "space"),
            Self::Search => ("search", "mod+f"),
            Self::PreviousPinboard => ("previousPinboard", "mod+["),
            Self::NextPinboard => ("nextPinboard", "mod+]"),
            Self::New => ("newItem", "mod+n"),
            Self::Edit => ("edit", "mod+e"),
            Self::Rename => ("rename", "mod+r"),
            Self::Pin => ("pin", "mod+p"),
            Self::Copy => ("copy", "mod+c"),
        }
    }

    pub fn name(self) -> &'static str {
        self.stored().0
    }

    pub fn title(self) -> &'static str {
        match self {
            Self::OpenDrawer => "Open or close the drawer",
            Self::PasteStack => "Open or close the Paste Stack",
            Self::QuickPaste => "Paste card 1 to 9",
            Self::QuickLook => "Quick Look",
            Self::Search => "Search",
            Self::PreviousPinboard => "Previous Pinboard",
            Self::NextPinboard => "Next Pinboard",
            Self::New => "New text item",
            Self::Edit => "Edit text",
            Self::Rename => "Rename",
            Self::Pin => "Pin to a Pinboard",
            Self::Copy => "Copy without pasting",
        }
    }

    /// Whether it works in every app. Only macOS lets Pasto have such shortcuts.
    fn is_global(self) -> bool {
        cfg!(target_os = "macos") && matches!(self, Self::OpenDrawer | Self::PasteStack)
    }

    fn default(self) -> Option<Shortcut> {
        self.stored().1.parse().ok()
    }
}

/// The shortcuts that were changed.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Keymap(Vec<(Action, Shortcut)>);

impl Keymap {
    /// Entries read `name=chord`. Any that this version doesn't know are left out.
    pub fn new(settings: &Settings) -> Self {
        let entries = settings.shortcuts.iter().flatten();
        Self(
            entries
                .filter_map(|entry| {
                    let (name, chord) = entry.split_once('=')?;
                    let action = Action::ALL.into_iter().find(|action| action.name() == name)?;
                    Some((action, chord.parse().ok()?))
                })
                .collect(),
        )
    }

    fn stored(&self) -> Vec<String> {
        self.0.iter().map(|(action, chord)| format!("{}={chord}", action.name())).collect()
    }

    /// What to store once `action` has this shortcut, or its default again.
    pub fn with(&self, action: Action, chord: Option<Shortcut>) -> Vec<String> {
        let mut new = self.clone();
        new.0.retain(|(at, _)| *at != action);
        // Choosing the default is the same as never having changed it.
        new.0.extend(chord.filter(|c| Some(c) != action.default().as_ref()).map(|c| (action, c)));
        new.stored()
    }

    fn chosen(&self, action: Action) -> Option<&Shortcut> {
        self.0.iter().find(|(at, _)| *at == action).map(|(_, chord)| chord)
    }

    pub fn is_default(&self, action: Action) -> bool {
        self.chosen(action).is_none()
    }

    #[cfg_attr(not(target_os = "macos"), allow(dead_code))]
    fn chord(&self, action: Action) -> Option<Shortcut> {
        self.chosen(action).cloned().or_else(|| action.default())
    }

    /// `⌥⌘F`, or `Ctrl+Alt+F` off macOS.
    pub fn label(&self, action: Action, platform: Platform) -> String {
        match self.chosen(action) {
            Some(chord) => chord.keycaps().join(if platform == Platform::Mac { "" } else { "+" }),
            None => platform.chord(action.stored().1),
        }
    }

    /// The label of the shortcut that pastes card `number`.
    pub fn card_label(&self, number: usize, platform: Platform) -> String {
        let first = self.label(Action::QuickPaste, platform);
        format!("{}{number}", first.strip_suffix('1').unwrap_or(&first))
    }

    /// The action whose chosen shortcut was pressed, and the number of the card for `QuickPaste`.
    pub fn pressed(&self, key: PhysicalKeyCode, mods: Mods) -> Option<(Action, usize)> {
        let pressed = Shortcut::from_physical_key(key, mods).ok()?;
        self.0.iter().find_map(|(action, chord)| {
            if *action == Action::QuickPaste {
                let number = digit(&pressed)?;
                return (chord.modifiers() == pressed.modifiers()).then_some((*action, number));
            }
            (*chord == pressed).then_some((*action, 0))
        })
    }

    /// Whether `action` can have its default back, and otherwise why not.
    pub fn check_default(&self, action: Action) -> Result<(), String> {
        action.default().map_or(Ok(()), |chord| self.check(action, chord).map(|_| ()))
    }

    /// Checks a shortcut that was pressed for `action`, and says why it can't be used.
    pub fn check(&self, action: Action, chord: Shortcut) -> Result<Shortcut, String> {
        let mods = chord.modifiers();
        let label = |chord: &Shortcut| {
            chord.keycaps().join(if cfg!(target_os = "macos") { "" } else { "+" })
        };
        let bare_space = action == Action::QuickLook && chord.to_string() == "space";
        if chord.require_modifier().is_err() && !bare_space {
            let names =
                if cfg!(target_os = "macos") { "⌘, ⌃ or ⌥" } else { "Ctrl, Alt or Super" };
            return Err(format!("Add {names} to {}", label(&chord)));
        }
        let chord = if action == Action::QuickPaste {
            if digit(&chord).is_none() {
                return Err("Press the new keys with a number from 1 to 9".into());
            }
            Shortcut::from_physical_key(PhysicalKeyCode::Digit1, mods).map_err(|e| e.to_string())?
        } else {
            chord
        };
        // Pasto itself presses Cmd+V to paste.
        let everywhere = if action.is_global() { "cvxazqwsnotpf" } else { "vxazqw," };
        let taken = everywhere
            .chars()
            .any(|key| format!("mod+{key}").parse::<Shortcut>().is_ok_and(|other| other == chord));
        if taken {
            return Err(format!("{} already has a use in most apps", label(&chord)));
        }
        let other = Action::ALL.into_iter().filter(|other| *other != action).find(|other| {
            // Without a global shortcut, opening the drawer has no keys that could clash.
            let has_keys = *other != Action::OpenDrawer || cfg!(target_os = "macos");
            has_keys
                && self.chord(*other).is_some_and(|its| clash((action, &chord), (*other, &its)))
        });
        match other {
            Some(other) => Err(format!("{} is already used: {}", label(&chord), other.title())),
            None => Ok(chord),
        }
    }
}

fn digit(chord: &Shortcut) -> Option<usize> {
    let key = chord.to_string();
    let key = key.rsplit('+').next()?;
    key.parse().ok().filter(|number| key.len() == 1 && (1..=9).contains(number))
}

fn clash(a: (Action, &Shortcut), b: (Action, &Shortcut)) -> bool {
    let cards = a.0 == Action::QuickPaste || b.0 == Action::QuickPaste;
    let both_digits = digit(a.1).is_some() && digit(b.1).is_some();
    a.1 == b.1 || cards && both_digits && a.1.modifiers() == b.1.modifiers()
}

/// Has macOS send Pasto the shortcuts that work in every app, or none with `None`, so that they can
/// be pressed as new ones. Says which one it refused.
#[cfg(target_os = "macos")]
pub fn listen(shell: &crate::shell::Shell, keymap: Option<&Keymap>) -> Result<(), String> {
    use std::cell::RefCell;

    use rune::ShortcutId;

    thread_local! {
        static HELD: RefCell<Vec<(Action, Shortcut, ShortcutId)>> = const { RefCell::new(vec![]) };
    }
    let wanted: Vec<_> = [Action::OpenDrawer, Action::PasteStack]
        .into_iter()
        .filter_map(|action| Some((action, keymap?.chord(action)?)))
        .collect();
    HELD.with_borrow_mut(|held| {
        // All go before any is added: two may have swapped their keys.
        held.retain(|(action, chord, id)| {
            let keep = wanted.iter().any(|(a, c)| a == action && c == chord);
            if !keep {
                shell.settings.unregister_shortcut(*id).ok();
            }
            keep
        });
        let mut refused = Ok(());
        for (action, chord) in wanted {
            if held.iter().any(|(a, ..)| *a == action) {
                continue;
            }
            let press = move |s: &mut crate::settings::Preferences, _: &mut rune::Tx| match (
                &s.shell, action,
            ) {
                (Some(shell), Action::OpenDrawer) => shell.press_open(),
                (Some(shell), _) => shell.toggle_stack(),
                _ => {}
            };
            match shell.settings.register_shortcut(chord.clone(), press) {
                Ok(id) => held.push((action, chord, id)),
                Err(error) => {
                    refused = Err(format!("Can't use {}: {error}", chord.keycaps().concat()));
                }
            }
        }
        refused
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn keymap(entries: &[&str]) -> Keymap {
        let shortcuts = Some(entries.iter().map(|&entry| entry.into()).collect());
        Keymap::new(&Settings { shortcuts, ..Settings::default() })
    }

    fn chord(keys: &str) -> Shortcut {
        keys.parse().unwrap()
    }

    #[test]
    fn every_default_can_be_read_and_none_clash() {
        for action in Action::ALL {
            assert!(action.default().is_some(), "{action:?}");
        }
        for (action, keys) in [(Action::QuickLook, "space"), (Action::QuickPaste, "mod+1")] {
            assert_eq!(Keymap::default().check(action, chord(keys)), Ok(chord(keys)));
        }
        for (at, action) in Action::ALL.into_iter().enumerate() {
            for other in &Action::ALL[at + 1..] {
                let (a, b) = (action.default().unwrap(), other.default().unwrap());
                assert!(!clash((action, &a), (*other, &b)), "{action:?} and {other:?}");
            }
        }
    }

    #[test]
    fn changes_are_stored_and_defaults_are_not() {
        let changed = keymap(&["search=alt+k", "nonsense", "later=alt+x", "edit=what"]);
        assert_eq!(changed.stored(), ["search=alt+k"]);
        assert!(!changed.is_default(Action::Search) && changed.is_default(Action::Edit));
        let both = changed.with(Action::Pin, Some(chord("alt+p")));
        assert_eq!(both, ["search=alt+k", "pin=alt+p"]);
        assert!(changed.with(Action::Search, None).is_empty());
        assert!(changed.with(Action::Search, Some(chord("mod+f"))).is_empty());
    }

    #[test]
    fn shortcuts_that_would_get_in_the_way_are_refused() {
        let keys = keymap(&["search=alt+k"]);
        let refused = |action, keys_: &str| keys.check(action, chord(keys_)).is_err();
        assert!(refused(Action::Edit, "k") && refused(Action::Edit, "shift+k"));
        assert!(refused(Action::Edit, "space"));
        assert!(refused(Action::Edit, "alt+k") && refused(Action::Edit, "mod+v"));
        assert!(refused(Action::Edit, "mod+7") && refused(Action::QuickPaste, "alt+k"));
        assert!(!refused(Action::Edit, "mod+f") && !refused(Action::Edit, "f5"));
        assert_eq!(keys.check(Action::QuickPaste, chord("alt+4")), Ok(chord("alt+1")));
        assert!(refused(Action::OpenDrawer, "mod+c"));
        assert_eq!(refused(Action::PasteStack, "mod+s"), cfg!(target_os = "macos"));
    }

    #[test]
    fn a_chosen_shortcut_goes_by_its_key() {
        let keys = keymap(&["search=alt+k", "quickPaste=ctrl+alt+1"]);
        let alt = Mods { alt: true, ..Mods::default() };
        assert_eq!(keys.pressed(PhysicalKeyCode::KeyK, alt), Some((Action::Search, 0)));
        assert_eq!(keys.pressed(PhysicalKeyCode::KeyK, Mods::default()), None);
        let both = chord("ctrl+alt+3").modifiers();
        assert_eq!(keys.pressed(PhysicalKeyCode::Digit3, both), Some((Action::QuickPaste, 3)));
        assert_eq!(keys.pressed(PhysicalKeyCode::Digit0, both), None);
    }
}
