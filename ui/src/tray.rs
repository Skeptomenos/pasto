//! The menu bar icon on macOS.

use std::cell::RefCell;

use rune::{Tray, TrayEvent, TrayIcon, TrayItem, TraySpec};

use crate::drawer::{Dialog, Drawer};
use crate::shell::Shell;
use crate::wire::Settings;

const ICON: &[u8] = include_bytes!("../assets/menu-bar.png");

thread_local! {
    // The status item lives on the main thread for as long as the app runs.
    static TRAY: RefCell<Option<Tray>> = const { RefCell::new(None) };
}

pub fn show(shell: &Shell) {
    let icon = match TrayIcon::from_png(ICON) {
        Ok(icon) => icon.template(true),
        Err(error) => return eprintln!("pasto-ui: menu bar icon: {error:?}"),
    };
    let shell = shell.clone();
    let spec = TraySpec::new(crate::APP_ID, "Pasto", icon)
        .tooltip("Pasto")
        .menu(menu(false))
        .menu_on_primary_click(false);
    let made = Tray::new(spec, move |event| match event {
        TrayEvent::Activate { .. } => shell.press_open(),
        TrayEvent::Menu(id) => picked(&shell, &id),
        _ => {}
    });
    match made {
        Ok(tray) => TRAY.set(Some(tray)),
        Err(error) => eprintln!("pasto-ui: menu bar icon: {error:?}"),
    }
}

/// Keeps the menu's checkmark in step with the setting.
pub fn set_paused(paused: bool) {
    TRAY.with_borrow(|tray| {
        if let Some(tray) = tray {
            tray.set_menu(menu(paused));
        }
    });
}

fn menu(paused: bool) -> Vec<TrayItem> {
    vec![
        TrayItem::action("open", "Open Pasto"),
        TrayItem::action("stack", "Paste Stack"),
        TrayItem::action("new", "New Text Item…"),
        TrayItem::Separator,
        TrayItem::check("pause", "Pause Capturing", paused),
        TrayItem::Separator,
        TrayItem::action("settings", "Settings…"),
        TrayItem::action("quit", "Quit Pasto"),
    ]
}

fn picked(shell: &Shell, id: &str) {
    match id {
        "open" => shell.drawer.update(Drawer::show),
        "stack" => shell.toggle_stack(),
        "new" => shell.drawer.update(|s, tx| {
            s.show(tx);
            s.ask(Dialog::New);
        }),
        "pause" => shell.settings.update(|s, tx| {
            let paused = s.settings.is_paused != Some(true);
            s.change(Settings { is_paused: Some(paused), ..Settings::default() }, tx);
        }),
        "settings" => shell.open_settings(),
        "quit" => shell.settings.quit(),
        _ => {}
    }
}
