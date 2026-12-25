//! The five settings pages.

use rune::{El, FileDialogOptions, Icon, ScrollSpec, TextStyle, Tx, col, el, icon, row, text};
use rune_kit::{Menu as Popup, MenuItem};

use super::{HISTORY_LIMITS, Menu, Preferences, Tab};
use crate::platform::Platform;
use crate::shortcuts::Action;
use crate::theme::{BLUE, GREEN, ORANGE, PINBOARD_COLORS, RED, Theme, dot, hex, round};
use crate::wire::{Pinboard, Request, Settings};
use crate::{icons, model};

const NAME: TextStyle = TextStyle::new(13.0, 500.0);
const HINT: TextStyle = TextStyle::new(11.5, 400.0).lh(16.0);
/// The daemon's name for each sort order and auto-delete interval, and what the menu says.
const SORTS: [&str; 2] = ["Recently Used", "Date Added"];
const INTERVALS: [(&str, &str); 7] = [
    ("never", "Never"),
    ("oneHour", "1 hour"),
    ("threeHours", "3 hours"),
    ("twelveHours", "12 hours"),
    ("oneDay", "1 day"),
    ("sevenDays", "7 days"),
    ("thirtyDays", "30 days"),
];

pub fn view(s: &Preferences, theme: &Theme, layer: &mut Vec<El>) -> El {
    if !s.online {
        return col().h_full().center().child(theme.nothing(
            &icons::PLUG,
            "Pasto Isn't Running",
            "Settings live with the background service, which isn't answering. Start Pasto and this \
             reconnects by itself.",
        ));
    }
    let sections = match s.tab {
        Tab::General => general(s, theme),
        Tab::Shortcuts => shortcuts(s, theme),
        Tab::Pinboards => pinboards(s, theme, layer),
        Tab::Rules => rules(s, theme, layer),
        Tab::Storage => storage(s, theme, layer),
    };
    col()
        .key(format!("settings-{}", s.tab.name()))
        .h_full()
        .scroll(ScrollSpec::default())
        .px(22.0)
        .py(20.0)
        .gap(20.0)
        .children(sections)
}

fn section(title: &str, theme: &Theme, rows: Vec<El>) -> El {
    let mut card = col()
        .w_full()
        .radius(10.0)
        .continuous_corners()
        .fill(theme.ink(if theme.dark { 0.04 } else { 0.025 }))
        .border(1.0, theme.line);
    for (at, line) in rows.into_iter().enumerate() {
        if at > 0 {
            card = card.child(theme.rule());
        }
        card = card.child(line.w_full().px(14.0).py(11.0));
    }
    col()
        .w_full()
        .gap(8.0)
        .child(text(title.to_owned()).font(TextStyle::new(13.0, 600.0)).color(theme.text))
        .child(card)
}

fn hint(words: &str, theme: &Theme) -> El {
    text(words.to_owned()).font(HINT).color(theme.muted).w_full().wrap()
}

pub fn toggle(
    key: &str,
    (name, detail): (&str, &str),
    on: Option<bool>,
    theme: &Theme,
    set: impl Fn(&mut Preferences, bool, &mut Tx) + 'static,
) -> El {
    let words = col()
        .grow(1.0)
        .min_w(0.0)
        .gap(2.0)
        .child(text(name.to_owned()).font(NAME).color(theme.text).w_full().wrap())
        .child(hint(detail, theme));
    row().gap(14.0).items_center().child(words).child(theme.switch(
        key,
        name,
        on == Some(true),
        set,
    ))
}

/// A toggle that only changes one setting.
macro_rules! setting {
    ($s:ident, $theme:ident, $field:ident, $name:literal, $detail:expr) => {
        toggle(stringify!($field), ($name, $detail), $s.settings.$field, $theme, |s, on, tx| {
            s.change(Settings { $field: Some(on), ..Settings::default() }, tx)
        })
    };
}

fn general(s: &Preferences, theme: &Theme) -> Vec<El> {
    let mut behaviour = vec![setting!(
        s,
        theme,
        paste_automatically,
        "Paste automatically",
        "Paste straight into the app you came from when you open a card"
    )];
    if s.platform == Platform::Mac && s.settings.paste_automatically != Some(false) {
        behaviour.push(permission(s, theme));
    }
    behaviour.push(setting!(
        s,
        theme,
        plain_text_mode,
        "Plain text mode",
        "Leave out fonts, colors and links when you paste text"
    ));
    behaviour.push(setting!(
        s,
        theme,
        sound_effects_enabled,
        "Sound effects",
        "Play a quiet sound when you paste"
    ));
    vec![
        section(
            "Startup",
            theme,
            vec![toggle(
                "launch_at_login",
                ("Launch at login", "Start Pasto when you log in"),
                s.settings.launch_at_login,
                theme,
                Preferences::set_launch_at_login,
            )],
        ),
        section("Behavior", theme, behaviour),
        section(
            "Appearance",
            theme,
            vec![
                setting!(
                    s,
                    theme,
                    use_transparent_background,
                    "Translucent drawer",
                    "Let the desktop show through the drawer a little"
                ),
                setting!(
                    s,
                    theme,
                    compact_mode,
                    "Compact mode",
                    "Use smaller cards to fit more on screen"
                ),
            ],
        ),
        section("Command Line and Agents", theme, agents(s, theme)),
        section(
            "Setup",
            theme,
            vec![
                row()
                    .gap(14.0)
                    .items_center()
                    .child(hint("Go through the first-run setup again.", theme).grow(1.0))
                    .child(theme.button("run-setup", "Run Setup", |s: &mut Preferences| {
                        s.setup = Some(0);
                    })),
            ],
        ),
    ]
}

/// Whether macOS lets Pasto press Cmd+V, and what to do if not.
pub fn permission(s: &Preferences, theme: &Theme) -> El {
    let trusted = s.status.accessibility_trusted;
    let (glyph, color, title, detail) = if trusted {
        (
            &icons::SHIELD,
            GREEN,
            "Pasto can paste for you",
            "The Accessibility permission is on.".to_owned(),
        )
    } else {
        (
            &icons::WARNING,
            ORANGE,
            "Pasto needs the Accessibility permission to paste",
            "1. Open Privacy & Security → Accessibility.\n2. Turn on Pasto. If it is already on, \
             turn it off and on again.\n3. Come back here. This updates by itself."
                .to_owned(),
        )
    };
    let words = col()
        .grow(1.0)
        .min_w(0.0)
        .gap(3.0)
        .child(text(title).font(NAME).color(theme.text).w_full().wrap())
        .child(hint(&detail, theme));
    let open = |s: &mut Preferences, tx: &mut Tx| s.open_permission_settings(tx);
    let button = if trusted {
        theme.button("open-permission", "Open Settings", open)
    } else {
        theme.primary("open-permission", "Open System Settings", open)
    };
    let line = row().key("permission").gap(12.0).items_center();
    let line = line.child(icon(glyph, 20.0).color(color));
    if trusted {
        line.child(words).child(button)
    } else {
        // The steps need the whole width.
        line.items_start().child(words.items_start().child(button.mt(6.0)))
    }
}

fn agents(s: &Preferences, theme: &Theme) -> Vec<El> {
    let mut rows = vec![setting!(
        s,
        theme,
        mcp_http_server_enabled,
        "MCP server",
        "Let coding agents on this computer read and add to your clipboard history"
    )];
    if s.settings.mcp_http_server_enabled == Some(true) {
        let endpoint = s.endpoint();
        let running = s.status.mcp_http_endpoint.is_some();
        let copy = |key: &str, label: &str, words: String| {
            theme.button(key, label, move |s: &mut Preferences, tx: &mut Tx| {
                s.copy_text(&words, tx);
            })
        };
        let json = format!(
            "{{\n  \"mcpServers\": {{\n    \"pasto\": {{\n      \"type\": \"http\",\n      \
             \"url\": \"{endpoint}\"\n    }}\n  }}\n}}"
        );
        let toml = format!("[mcp_servers.pasto]\nurl = \"{endpoint}\"");
        rows.push(
            col()
                .gap(10.0)
                .child(
                    row()
                        .w_full()
                        .gap(8.0)
                        .items_center()
                        .child(dot(if running { GREEN } else { ORANGE }, 8.0))
                        .child(
                            text(endpoint.clone())
                                .font(TextStyle::new(12.0, 500.0).mono())
                                .color(theme.text)
                                .grow(1.0)
                                .truncate()
                                .selectable(true),
                        )
                        .child(text("Port").font(HINT).color(theme.muted))
                        .child(
                            theme
                                .field("port", &s.port, "19845")
                                .w(72.0)
                                .on_edit(|s: &mut Preferences| &mut s.port)
                                .on_submit(Preferences::apply_port)
                                .on_focus_lost(Preferences::apply_port),
                        ),
                )
                .child(
                    row()
                        .gap(8.0)
                        .child(copy("copy-endpoint", "Copy URL", endpoint))
                        .child(copy("copy-json", "Copy MCP JSON", json))
                        .child(copy("copy-toml", "Copy Codex TOML", toml)),
                ),
        );
        rows.push(setting!(
            s,
            theme,
            mcp_http_allow_remote,
            "Allow other computers",
            "Accept connections from your network and Tailscale, not only from this computer"
        ));
    }
    rows.push(hint("Run pasto help in a terminal to see what the command line can do.", theme));
    rows
}

fn keys(chord: &str, theme: &Theme) -> El {
    el().px(8.0)
        .py(4.0)
        .radius(6.0)
        .fill(theme.ink(0.08))
        .child(text(chord.to_owned()).font(TextStyle::new(11.5, 600.0)).color(theme.text))
}

/// The keys of `action`. A press waits for new ones, and an arrow brings changed ones back.
pub fn recorder(s: &Preferences, action: Action, theme: &Theme) -> El {
    let recording = s.recording == Some(action);
    let words = if recording { "Press keys…".into() } else { s.keys.label(action, s.platform) };
    let keys = el()
        .key(format!("keys-{}", action.name()))
        .role("button")
        .label(format!("{}: {words}", action.title()))
        .help(if recording { "Esc keeps the old keys" } else { "Click to change" }.to_owned())
        .hit()
        .px(9.0)
        .py(4.0)
        .radius(6.0)
        .fill(if recording { BLUE.alpha(0.16) } else { theme.ink(0.08) })
        .hover_fill(if recording { BLUE.alpha(0.16) } else { theme.ink(0.14) })
        .border(1.0, if recording { BLUE } else { theme.ink(0.0) })
        .child(text(words).font(TextStyle::new(12.0, 600.0)).color(if recording {
            BLUE
        } else {
            theme.text
        }))
        .on_press(move |s: &mut Preferences, tx: &mut Tx| {
            s.record((s.recording != Some(action)).then_some(action), tx);
        });
    let reset = (!recording && !s.keys.is_default(action)).then(|| {
        round(&format!("reset-{}", action.name()), &icons::UNDO, theme.muted, 24.0)
            .hover_fill(theme.ink(0.08))
            .label("Use the default")
            .help("Use the default".to_owned())
            .on_press(move |s: &mut Preferences, tx: &mut Tx| s.set_shortcut(action, None, tx))
    });
    row().gap(6.0).items_center().children(reset).child(keys)
}

fn shortcuts(s: &Preferences, theme: &Theme) -> Vec<El> {
    let line = |what: &str, keys: El| {
        row()
            .gap(12.0)
            .items_center()
            .child(text(what.to_owned()).font(NAME).color(theme.text).grow(1.0))
            .child(keys)
    };
    let own = |action: Action| line(action.title(), recorder(s, action, theme));
    let mac = s.platform == Platform::Mac;
    let mut everywhere = Vec::new();
    if mac {
        everywhere.push(own(Action::OpenDrawer));
        everywhere.push(own(Action::PasteStack));
    } else {
        everywhere.push(
            col()
                .gap(8.0)
                .child(hint(
                    "Hyprland owns shortcuts that work in every app. Add a line like this to your \
             Hyprland config:",
                    theme,
                ))
                .child(
                    text("bind = SUPER SHIFT, V, exec, pasto open")
                        .font(TextStyle::new(12.0, 500.0).mono())
                        .color(theme.text)
                        .w_full()
                        .px(10.0)
                        .py(7.0)
                        .radius(7.0)
                        .fill(theme.ink(0.06))
                        .selectable(true),
                ),
        );
    }
    everywhere.push(setting!(
        s,
        theme,
        cycle_pinboards_on_repeat_shortcut,
        "Switch Pinboards on repeat",
        "Pressing the drawer's shortcut while it is open moves to the next Pinboard"
    ));
    let global = [Action::OpenDrawer, Action::PasteStack];
    let shown =
        |action: &Action| !global.contains(action) || (!mac && *action == Action::PasteStack);
    let drawer = Action::ALL.into_iter().filter(shown).map(own).collect();
    let chord = |keys: &str| s.platform.chord(keys);
    let fixed = [
        ("Move between cards", format!("{} / {}", chord("left"), chord("right"))),
        ("Paste", chord("enter")),
        ("Paste as plain text", chord("shift+enter")),
        ("Next Pinboard", chord("tab")),
        ("Search", "just type".into()),
        ("Remove or delete", chord("delete")),
        ("Settings", chord("mod+,")),
    ];
    vec![
        section("Everywhere", theme, everywhere),
        section("In the Drawer", theme, drawer),
        section(
            "Always the Same",
            theme,
            fixed.iter().map(|(what, chord)| line(what, keys(chord, theme))).collect(),
        ),
    ]
}

fn close(s: &mut Preferences) {
    s.menu = None;
}

fn flip(menu: Menu) -> impl Fn(&mut Preferences) + 'static {
    move |s| s.menu = (s.menu.as_ref() != Some(&menu)).then(|| menu.clone())
}

/// A coloured dot that opens the palette.
fn color_menu(
    s: &Preferences,
    menu: Menu,
    chosen: &str,
    pick: impl Fn(&mut Preferences, &'static str, &mut Tx) + Clone + 'static,
    theme: &Theme,
    layer: &mut Vec<El>,
) -> El {
    let key = match &menu {
        Menu::Color(id) => format!("color-of-{id}"),
        _ => "new-color".into(),
    };
    let trigger = el()
        .key(format!("{key}-button"))
        .role("button")
        .label("Choose a color")
        .hit()
        .size(26.0, 26.0)
        .radius(13.0)
        .center()
        .hover_fill(theme.ink(0.08))
        .child(dot(hex(chosen), 15.0));
    let mut popup = Popup::new(&key)
        .trigger(trigger)
        .open(s.menu.as_ref() == Some(&menu))
        .on_toggle(flip(menu))
        .on_close(close);
    for (name, color) in PINBOARD_COLORS {
        let pick = pick.clone();
        popup = popup.item(
            MenuItem::new(name)
                .lead(dot(hex(color), 10.0))
                .checked(chosen.eq_ignore_ascii_case(color))
                .on_select_tx(move |s: &mut Preferences, tx: &mut Tx| {
                    close(s);
                    pick(s, color, tx);
                }),
        );
    }
    popup.build(&theme.kit(), layer)
}

fn pinboards(s: &Preferences, theme: &Theme, layer: &mut Vec<El>) -> Vec<El> {
    let ready = !s.new_board.text.trim().is_empty();
    let create = row()
        .gap(8.0)
        .items_center()
        .child(color_menu(
            s,
            Menu::NewColor,
            &s.new_color,
            |s, color, _| s.new_color = color.into(),
            theme,
            layer,
        ))
        .child(
            theme
                .field("new-board-name", &s.new_board, "Pinboard name")
                .grow(1.0)
                .on_edit(|s: &mut Preferences| &mut s.new_board)
                .on_submit(Preferences::create_board),
        )
        .child(
            theme
                .primary("create-board", "Create", Preferences::create_board)
                .disabled(!ready)
                .opacity(if ready { 1.0 } else { 0.45 }),
        );
    let boards = if s.boards.is_empty() {
        vec![theme.nothing(
            &icons::PIN,
            "No Pinboards Yet",
            "Create one above to keep snippets, links and templates at hand.",
        )]
    } else {
        s.boards
            .iter()
            .enumerate()
            .map(|(at, board)| board_row(s, board, at, theme, layer))
            .collect()
    };
    let mut list = section("Your Pinboards", theme, boards);
    if !s.boards.is_empty() {
        list = list.child(hint("Deleting a Pinboard keeps its items in your history.", theme));
    }
    vec![section("New Pinboard", theme, vec![create]), list]
}

fn board_row(
    s: &Preferences,
    board: &Pinboard,
    at: usize,
    theme: &Theme,
    layer: &mut Vec<El>,
) -> El {
    let id = board.id.clone();
    let color = color_menu(
        s,
        Menu::Color(board.id.clone()),
        &board.color_hex,
        move |s, color, tx| {
            let request = Request::board("pinboardColor", &id);
            s.send(Request { color: Some(color.into()), ..request }, tx);
        },
        theme,
        layer,
    );
    let line = row().gap(6.0).items_center().child(color);
    if s.renaming.as_ref() == Some(&board.id) {
        return line
            .child(
                theme
                    .field("board-name", &s.name, "Pinboard name")
                    .grow(1.0)
                    .on_edit(|s: &mut Preferences| &mut s.name)
                    .on_submit(Preferences::rename_board),
            )
            .child(theme.primary("save-name", "Save", Preferences::rename_board))
            .child(theme.button("cancel-name", "Cancel", |s: &mut Preferences| s.renaming = None));
    }
    let act = |key: &str, glyph: &'static Icon, label: &str, off: bool, request: Request| {
        theme
            .round(
                &format!("{key}-{}", board.id),
                glyph,
                label,
                move |s: &mut Preferences, tx: &mut Tx| s.send(request.clone(), tx),
            )
            .disabled(off)
            .opacity(if off { 0.35 } else { 1.0 })
    };
    let to = |position: usize| Request {
        position: Some(position as i64),
        ..Request::board("pinboardMove", &board.id)
    };
    let (id, name) = (board.id.clone(), board.name.clone());
    let rename = theme.round(
        &format!("rename-{}", board.id),
        &icons::PENCIL,
        "Rename Pinboard",
        move |s: &mut Preferences, tx: &mut Tx| {
            s.renaming = Some(id.clone());
            s.name = rune::TextEdit::new(name.clone());
            tx.focus_when_shown("board-name", false);
        },
    );
    let count = board.item_count.to_string();
    line.child(text(board.name.clone()).font(NAME).color(theme.text).shrink().truncate())
        .child(
            el().px(7.0)
                .py(1.5)
                .radius(8.0)
                .fill(theme.ink(0.08))
                .child(text(count).font(TextStyle::new(11.0, 500.0)).color(theme.muted)),
        )
        .child(el().grow(1.0))
        .child(rename)
        // Positions count from 1.
        .child(act("up", &icons::UP, "Move Up", at == 0, to(at)))
        .child(act("down", &icons::DOWN, "Move Down", at + 1 == s.boards.len(), to(at + 2)))
        .child(act(
            "delete",
            &icons::TRASH,
            "Delete Pinboard",
            false,
            Request::board("pinboardDelete", &board.id),
        ))
}

fn rules(s: &Preferences, theme: &Theme, layer: &mut Vec<El>) -> Vec<El> {
    let mac = s.platform == Platform::Mac;
    let mut sections = Vec::new();
    // Wayland has no way for an app to keep itself out of a recording.
    if mac {
        sections.push(section(
            "Screen Sharing",
            theme,
            vec![setting!(
                s,
                theme,
                show_during_screen_sharing,
                "Show during screen sharing",
                "Turn off to keep Pasto out of screen recordings and video calls"
            )],
        ));
    }
    let mut sources = vec![setting!(
        s,
        theme,
        ignore_password_managers,
        "Ignore password managers",
        "Skip anything a password manager marks as secret"
    )];
    if mac {
        sources.push(setting!(
            s,
            theme,
            ignore_remote_clipboard,
            "Ignore Universal Clipboard",
            "Skip items copied on your other Apple devices"
        ));
    }
    sections.push(section("Sensitive Sources", theme, sources));
    sections.push(section(
        "Links",
        theme,
        vec![setting!(
            s,
            theme,
            link_previews_enabled,
            "Link previews",
            "Open links you copy to get their title and picture. The website sees the visit"
        )],
    ));
    sections.push(section(
        "What to Keep",
        theme,
        vec![
            setting!(s, theme, capture_text, "Text", "Text, links, colors and code"),
            setting!(s, theme, capture_images, "Images", "Screenshots and copied pictures"),
            setting!(s, theme, capture_files, "Files", "Files copied in a file manager"),
        ],
    ));

    let ignored = s.settings.ignored_apps.clone().unwrap_or_default();
    let mut add = row().gap(8.0).items_center().child(
        theme
            .field(
                "ignore-app",
                &s.ignore,
                if mac { "App name" } else { "App name or window class" },
            )
            .grow(1.0)
            .on_edit(|s: &mut Preferences| &mut s.ignore)
            .on_submit(|s: &mut Preferences, tx: &mut Tx| {
                let app = s.ignore.text.clone();
                s.ignore_app(&app, tx);
            }),
    );
    let seen: Vec<&String> = s.apps.iter().filter(|app| !ignored.contains(app)).collect();
    if !seen.is_empty() {
        let mut recent = Popup::new("seen-apps")
            .trigger(dropdown("seen-apps-button", "From History", theme))
            .open(s.menu == Some(Menu::Apps))
            .on_toggle(flip(Menu::Apps))
            .on_close(close);
        for app in seen {
            let name = app.clone();
            recent = recent.item(MenuItem::new(app.clone()).icon(&icons::APP).on_select_tx(
                move |s: &mut Preferences, tx: &mut Tx| {
                    close(s);
                    s.ignore_app(&name, tx);
                },
            ));
        }
        add = add.child(recent.build(&theme.kit(), layer));
    }
    if mac {
        add = add.child(theme.button("choose-app", "Choose…", choose_app));
    }
    let mut rows = vec![add];
    if ignored.is_empty() {
        rows.push(hint(
            "No ignored apps. Anything you copy from an ignored app is skipped.",
            theme,
        ));
    }
    for app in ignored {
        // The Swift app stored paths of bundles.
        let name = app.rsplit('/').next().unwrap_or(&app).trim_end_matches(".app").to_owned();
        let key = format!("allow-{app}");
        rows.push(
            row()
                .gap(10.0)
                .items_center()
                .child(icon(&icons::APP, 18.0).color(theme.muted))
                .child(text(name).font(NAME).color(theme.text).grow(1.0).truncate())
                .child(theme.round(
                    &key,
                    &icons::CLOSE,
                    "Stop Ignoring",
                    move |s: &mut Preferences, tx: &mut Tx| s.allow_app(&app, tx),
                )),
        );
    }
    sections.push(section("Ignored Apps", theme, rows));
    sections
}

fn choose_app(_: &mut Preferences, tx: &mut Tx) {
    let options = FileDialogOptions {
        title: "Choose an app to ignore".into(),
        directory: Some("/Applications".into()),
        filters: vec![("Applications".into(), vec!["app".into()])],
        ..FileDialogOptions::default()
    };
    tx.open_file(options, |s: &mut Preferences, picked, tx| match picked {
        Ok(Some(path)) => s.ignore_app(&path.to_string_lossy(), tx),
        Ok(None) => {}
        Err(error) => s.say(format!("Can't open the file picker: {error}"), tx),
    });
}

/// A button that says what is chosen and opens a menu.
fn dropdown(key: &str, label: &str, theme: &Theme) -> El {
    row()
        .key(key)
        .role("button")
        .label(label.to_owned())
        .hit()
        .h(28.0)
        .pl(11.0)
        .pr(7.0)
        .gap(5.0)
        .items_center()
        .radius(7.0)
        .fill(theme.ink(0.08))
        .hover_fill(theme.ink(0.13))
        .child(text(label.to_owned()).font(TextStyle::new(12.0, 500.0)).color(theme.text))
        .child(icon(&icons::CHEVRON, 14.0).color(theme.muted))
}

fn choice(
    s: &Preferences,
    (menu, key): (Menu, &str),
    options: &[(&'static str, &'static str)],
    chosen: Option<&str>,
    set: fn(String) -> Settings,
    theme: &Theme,
    layer: &mut Vec<El>,
) -> El {
    let label = options.iter().find(|(value, _)| Some(*value) == chosen);
    let mut popup = Popup::new(key)
        .trigger(dropdown(&format!("{key}-button"), label.map_or("", |(_, label)| label), theme))
        .open(s.menu.as_ref() == Some(&menu))
        .on_toggle(flip(menu))
        .on_close(close);
    for &(value, label) in options {
        popup = popup.item(MenuItem::new(label).checked(Some(value) == chosen).on_select_tx(
            move |s: &mut Preferences, tx: &mut Tx| {
                close(s);
                s.change(set(value.into()), tx);
            },
        ));
    }
    popup.build(&theme.kit(), layer)
}

fn storage(s: &Preferences, theme: &Theme, layer: &mut Vec<El>) -> Vec<El> {
    let limit = s.settings.history_limit.unwrap_or(500);
    let words = |name: &str, detail: &str| {
        col()
            .grow(1.0)
            .min_w(0.0)
            .gap(2.0)
            .child(text(name.to_owned()).font(NAME).color(theme.text))
            .child(hint(detail, theme))
    };
    let step = |key: &str, glyph, label: &str, up: bool, off: bool| {
        theme
            .round(key, glyph, label, move |s: &mut Preferences, tx: &mut Tx| s.step_limit(up, tx))
            .fill(theme.ink(0.08))
            .disabled(off)
            .opacity(if off { 0.35 } else { 1.0 })
    };
    let capacity = row()
        .gap(8.0)
        .items_center()
        .child(words(
            "Items to keep",
            "A lower limit deletes the oldest items that aren't on a Pinboard right away",
        ))
        .child(step("limit-down", &icons::MINUS, "Fewer", false, limit <= HISTORY_LIMITS.0))
        .child(
            text(limit.to_string())
                .font(TextStyle::new(13.0, 600.0))
                .color(theme.text)
                .w(44.0)
                .align(rune::Align::Center),
        )
        .child(step("limit-up", &icons::PLUS, "More", true, limit >= HISTORY_LIMITS.1));
    let sorts = SORTS.map(|name| (name, name));
    let sort = choice(
        s,
        (Menu::Sort, "sort"),
        &sorts,
        s.settings.sort_order.as_deref(),
        |value| Settings { sort_order: Some(value), ..Settings::default() },
        theme,
        layer,
    );
    let after = choice(
        s,
        (Menu::AutoDelete, "auto-delete"),
        &INTERVALS,
        s.settings.auto_delete_interval.as_deref(),
        |value| Settings { auto_delete_interval: Some(value), ..Settings::default() },
        theme,
        layer,
    );
    let danger = |key: &str, label: &str, everything: bool| {
        theme
            .button(key, label, move |s: &mut Preferences, tx: &mut Tx| {
                s.confirm_clear = false;
                let request = Request::new("clear");
                s.send(Request { include_pinned: Some(everything), ..request }, tx);
            })
            .fill(RED.alpha(if theme.dark { 0.24 } else { 0.14 }))
            .hover_fill(RED.alpha(0.34))
    };
    let clear = if s.confirm_clear {
        col().gap(10.0).child(words("Clear the history?", "This can't be undone.")).child(
            row()
                .gap(8.0)
                .child(danger("clear-unpinned", "Clear Unpinned", false))
                .child(danger("clear-everything", "Delete Everything", true))
                .child(theme.button("keep", "Cancel", |s: &mut Preferences| {
                    s.confirm_clear = false;
                })),
        )
    } else {
        row()
            .gap(14.0)
            .items_center()
            .child(words("Clear the history", "You choose whether items on Pinboards go too"))
            .child(theme.button("clear", "Clear…", |s: &mut Preferences| s.confirm_clear = true))
    };
    let pinned = s.status.pinned_count;
    let holds = format!(
        "{} item{}, {pinned} on a Pinboard",
        s.status.item_count,
        if s.status.item_count == 1 { "" } else { "s" }
    );
    let place = text(model::home_relative(&s.status.store_path))
        .font(TextStyle::new(11.5, 400.0).mono())
        .color(theme.muted)
        .w_full()
        .truncate_middle();
    vec![
        section(
            "History",
            theme,
            vec![
                capacity,
                row()
                    .gap(14.0)
                    .items_center()
                    .child(words("Sort by", "Whether using an item again moves it to the front"))
                    .child(sort),
                row()
                    .gap(14.0)
                    .items_center()
                    .child(words("Delete items after", "Items on a Pinboard are always kept"))
                    .child(after),
            ],
        ),
        section(
            "On Disk",
            theme,
            vec![col().gap(3.0).child(text(holds).font(NAME).color(theme.text)).child(place)],
        ),
        section("Clear", theme, vec![clear]),
    ]
}
