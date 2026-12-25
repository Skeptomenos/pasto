//! Handles to Pasto's surfaces, so that one can open another. Scenes and tests have none.

use rune::{AppHandle, OverlayHandle};

use crate::drawer::Drawer;
use crate::settings::Preferences;
use crate::stack::StackPanel;

#[derive(Clone)]
pub struct Shell {
    pub drawer: OverlayHandle<Drawer>,
    pub stack: OverlayHandle<StackPanel>,
    pub settings: AppHandle<Preferences>,
}

impl Shell {
    pub fn open_settings(&self) {
        self.settings.open();
        self.settings.focus();
    }

    /// The global shortcut that opens the drawer.
    #[cfg(target_os = "macos")]
    pub fn press_open(&self) {
        self.drawer.update(Drawer::shortcut);
    }

    pub fn toggle_stack(&self) {
        self.stack.update(StackPanel::toggle);
    }
}
