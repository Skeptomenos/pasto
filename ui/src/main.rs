//! Pasto's interface: the drawer, the Paste Stack and the settings window. The `pasto` daemon owns
//! the clipboard and the history; everything here goes through its socket.

mod app_icons;
mod client;
mod codec;
mod daemon;
mod drawer;
#[cfg(any(test, debug_assertions))]
mod fake;
mod highlight;
mod icons;
mod link;
mod model;
mod pictures;
mod platform;
#[cfg(test)]
mod real_daemon_tests;
mod settings;
mod shell;
mod stack;
#[cfg(test)]
mod stage;
mod theme;
#[cfg(target_os = "macos")]
mod tray;
mod wire;

use drawer::Drawer;
use link::Link;
use rune::{
    App, AppSpec, Display, DisplayTarget, ExclusiveZone, KeyPolicy, OutsideArea, OverlayInput,
    OverlayLevel, OverlayOptions, OverlayPlacement, OverlaySpec, ScreenEdge, WindowOptions,
};
use settings::Preferences;
use shell::Shell;
use stack::StackPanel;

/// Differs from the Swift app's `com.pasto.Pasto`, so both can be installed.
pub const APP_ID: &str = "com.pasto.app";

fn main() {
    rune::set_app_id(APP_ID);
    let mut app = App::new(settings_window())
        .init(|| Preferences::new(Link::Cut))
        .windowless()
        .accessory()
        .standard_menus()
        .float_on_open()
        .window_options(WindowOptions::default().min_size((600.0, 420.0)))
        .on_focus(Preferences::focused);
    #[cfg(target_os = "macos")]
    if !rune::is_headless() {
        app = app
            .global_shortcut("cmd+shift+v", |s, _| s.shell.iter().for_each(Shell::press_open))
            .global_shortcut("cmd+shift+c", |s, _| s.shell.iter().for_each(Shell::toggle_stack));
    }
    let drawer = app.overlay(drawer_overlay(), Drawer::new(Link::Cut));
    let stack = app.overlay(stack_overlay(), StackPanel::new(Link::Cut));
    let shell = Shell { drawer, stack, settings: app.handle() };
    // Headless runs show scenes, which bring their own data.
    if !rune::is_headless() {
        connect(&shell);
        #[cfg(target_os = "macos")]
        tray::show(&shell);
        app = app.on_quit(|_, _| daemon::stop());
    }
    app.run();
}

/// Gives each surface its own connection to the daemon and the handles of the others.
fn connect(shell: &Shell) {
    let socket = platform::socket_path();
    daemon::start_if_bundled(&socket);
    macro_rules! join {
        ($($surface:ident),*) => {$({
            let (shell, socket, handle) = (shell.clone(), socket.clone(), shell.$surface.clone());
            shell.$surface.clone().update(move |s, _| {
                s.connect(Link::live(socket, move |update| handle.update(update)), shell);
            });
        })*};
    }
    join!(drawer, stack, settings);
    // Presses on other monitors close the drawer too; on its own it sees them itself.
    let own = OutsideArea { holes: vec![[0.0, 0.0, 1e5, 1e5]], ..OutsideArea::default() };
    shell.drawer.set_outside(Some(own));
}

fn settings_window() -> AppSpec<Preferences> {
    AppSpec {
        poll: Some(Preferences::poll),
        on_key: Some(Preferences::key),
        #[cfg(any(test, debug_assertions))]
        scenes: settings::scenes::ALL,
        ..AppSpec::new(
            "Pasto Settings",
            settings::SIZE,
            || Preferences::new(Link::Cut),
            settings::view,
        )
    }
}

fn drawer_overlay() -> OverlaySpec<Drawer> {
    let options = OverlayOptions {
        placement: Some(OverlayPlacement::FullScreen),
        // On Wayland no target means the monitor in use.
        display: if cfg!(target_os = "macos") {
            DisplayTarget::UnderPointer
        } else {
            DisplayTarget::Primary
        },
        level: OverlayLevel::AboveOverlays,
        keys: KeyPolicy::Exclusive,
        input: OverlayInput::All,
        prewarm: true,
        ..OverlayOptions::default()
    };
    let spec = OverlaySpec::new("drawer", (1440.0, 900.0), drawer::view)
        .options(options)
        // Stay clear of bars instead of covering them.
        .exclusive_zone(ExclusiveZone::None)
        .on_key(drawer::key)
        .poll(Drawer::poll)
        .setup(|s, waker| s.pictures.start(waker))
        .outside("pasto-outside", |s, _, tx| s.close(tx))
        .outside_all_outputs(true)
        .on_displays(|s, _, displays, _| s.dock = displays.iter().map(dock).collect());
    #[cfg(any(test, debug_assertions))]
    let spec = spec.scenes(drawer::scenes::ALL);
    spec
}

/// A display's size, and what the Dock takes at its left, right and bottom, in points.
fn dock(display: &Display) -> ([f32; 2], [f32; 3]) {
    let points = |pixels: f64| (pixels / display.scale) as f32;
    let size = [points(display.size.0.into()), points(display.size.1.into())];
    // Elsewhere the compositor already keeps the surface clear of bars.
    if !cfg!(target_os = "macos") {
        return (size, [0.0; 3]);
    }
    let ((x, y), (width, height)) = display.work_area();
    let left = points(f64::from(x - display.position.0));
    let top = points(f64::from(y - display.position.1));
    let right = size[0] - left - points(width.into());
    let bottom = size[1] - top - points(height.into());
    (size, [left, right, bottom].map(|inset| inset.max(0.0)))
}

fn stack_overlay() -> OverlaySpec<StackPanel> {
    // The panel's own margin is part of its surface. macOS counts from under the menu bar.
    let top = if cfg!(target_os = "macos") { 36.0 } else { 0.0 };
    let spec = OverlaySpec::new("stack", stack::SIZE, stack::view)
        .options(OverlayOptions {
            level: OverlayLevel::AboveOverlays,
            keys: KeyPolicy::None,
            input: OverlayInput::Regions,
            ..OverlayOptions::default()
        })
        .edge(ScreenEdge::Top)
        .align(rune::Align::End)
        .margin(top)
        .poll(|s, _, _| s.pictures.poll())
        .setup(|s, waker| s.pictures.start(waker));
    #[cfg(any(test, debug_assertions))]
    let spec = spec.scenes(stack::scenes::ALL);
    spec
}
