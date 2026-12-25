//! The menu bar icon on macOS.

use std::cell::RefCell;

use rune::{Tray, TrayError, TrayEvent, TrayIcon, TrayItem, TraySpec};

use crate::drawer::{Dialog, Drawer};
use crate::shell::Shell;
use crate::wire::Settings;

const ICON: &[u8] = include_bytes!("../assets/menu-bar.png");
const PAUSED: &[u8] = include_bytes!("../assets/menu-bar-paused.png");

thread_local! {
    // The status item lives on the main thread for as long as the app runs.
    static TRAY: RefCell<Option<Tray>> = const { RefCell::new(None) };
}

/// The pictures have twice the 18 points that the menu bar shows.
fn icon(paused: bool) -> Result<TrayIcon, TrayError> {
    let png = if paused { PAUSED } else { ICON };
    Ok(TrayIcon::from_png(png)?.point_size(18.0, 18.0).template(true))
}

pub fn show(shell: &Shell) {
    let icon = match icon(false) {
        Ok(icon) => icon,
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

/// Keeps the icon and the menu's checkmark in step with the setting.
pub fn set_paused(paused: bool) {
    TRAY.with_borrow(|tray| {
        if let Some(tray) = tray {
            tray.set_menu(menu(paused));
            if let Err(error) = icon(paused).and_then(|icon| tray.set_icon(icon)) {
                eprintln!("pasto-ui: menu bar icon: {error:?}");
            }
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
