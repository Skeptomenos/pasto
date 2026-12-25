//! First-run setup: what Pasto is, how to open it, and the settings worth choosing now.

use rune::{Color, El, Icon, ScrollSpec, TextStyle, Tx, col, el, icon, row, text};

use super::{Preferences, pages};
use crate::icons;
use crate::platform::Platform;
use crate::theme::{BLUE, Theme, dot, hex};
use crate::wire::Settings;

const PAGES: usize = 3;
const BODY: TextStyle = TextStyle::new(13.0, 400.0).lh(19.0);

pub fn view(s: &Preferences, page: usize, theme: &Theme) -> El {
    let content = match page {
        0 => welcome(s, theme),
        1 => shortcuts(s, theme),
        _ => choices(s, theme),
    };
    let dots = (0..PAGES).map(|at| dot(if at == page { BLUE } else { theme.ink(0.18) }, 8.0));
    let back = (page > 0).then(|| {
        theme.button("back", "Back", |s: &mut Preferences| {
            s.setup = s.setup.map(|page| page.saturating_sub(1));
        })
    });
    let last = page + 1 >= PAGES;
    let next = theme
        .primary(
            "next",
            if last { "Get Started" } else { "Next" },
            move |s: &mut Preferences, tx: &mut Tx| {
                if last { s.finish_setup(tx) } else { s.setup = Some(page + 1) }
            },
        )
        .default_button();
    let footer = row()
        .w_full()
        .px(20.0)
        .h(56.0)
        .items_center()
        .child(row().w(110.0).children(back))
        .child(row().grow(1.0).justify_center().gap(8.0).children(dots))
        .child(row().w(110.0).justify_end().child(next));
    col()
        .w_full()
        .h_full()
        .child(
            col()
                .key(format!("setup-{page}"))
                .w_full()
                .grow(1.0)
                .min_h(0.0)
                .scroll(ScrollSpec::default())
                .items_center()
                .px(40.0)
                .pt(26.0)
                .pb(12.0)
                .child(col().w(500.0).items_center().gap(18.0).child(content.w_full())),
        )
        .child(theme.rule())
        .child(footer)
}

fn badge(glyph: &'static Icon) -> El {
    el().size(56.0, 56.0)
        .radius(14.0)
        .continuous_corners()
        .gradient(BLUE, hex("#5856D6"))
        .center()
        .child(icon(glyph, 30.0).color(Color::WHITE))
}

fn heading(glyph: &'static Icon, title: &str, detail: &str, theme: &Theme) -> El {
    headed(badge(glyph), title, detail, theme)
}

fn headed(picture: El, title: &str, detail: &str, theme: &Theme) -> El {
    col()
        .w_full()
        .items_center()
        .gap(8.0)
        .child(picture)
        .child(
            text(title.to_owned())
                .font(TextStyle::new(20.0, 700.0).lh(26.0))
                .color(theme.text)
                .mt(4.0),
        )
        .child(
            text(detail.to_owned())
                .font(BODY)
                .color(theme.muted)
                .align(rune::Align::Center)
                .max_w(420.0)
                .wrap(),
        )
}

fn feature(glyph: &'static Icon, tint: Color, title: &str, detail: &str, theme: &Theme) -> El {
    row()
        .w_full()
        .gap(12.0)
        .items_center()
        .child(
            el().size(32.0, 32.0)
                .radius(8.0)
                .continuous_corners()
                .fill(tint.alpha(0.16))
                .center()
                .child(icon(glyph, 18.0).color(tint)),
        )
        .child(
            col()
                .grow(1.0)
                .min_w(0.0)
                .gap(1.0)
                .child(text(title.to_owned()).font(TextStyle::new(13.0, 600.0)).color(theme.text))
                .child(
                    text(detail.to_owned())
                        .font(TextStyle::new(12.0, 400.0).lh(16.0))
                        .color(theme.muted)
                        .w_full()
                        .wrap(),
                ),
        )
}

fn welcome(s: &Preferences, theme: &Theme) -> El {
    let logo = s.logo.as_ref().map(|logo| super::picture(logo, 72.0));
    col()
        .gap(22.0)
        .child(headed(
            logo.unwrap_or_else(|| badge(&icons::CLIPBOARD)),
            "Welcome to Pasto",
            "Everything you copy, as cards at the bottom of your screen.",
            theme,
        ))
        .child(
            col()
                .w_full()
                .gap(14.0)
                .child(feature(
                    &icons::GRID,
                    BLUE,
                    "A Card for Each Kind",
                    "Text, code, links, images, colors and files each look like what they are.",
                    theme,
                ))
                .child(feature(
                    &icons::PIN,
                    hex("#FF453A"),
                    "Pinboards",
                    "Keep templates, snippets and links on boards of their own color.",
                    theme,
                ))
                .child(feature(
                    &icons::SEARCH,
                    hex("#FF9F0A"),
                    "Search and Quick Look",
                    "Find items by words, kind, app or date. Press Space to see one in full.",
                    theme,
                ))
                .child(feature(
                    &icons::STACK,
                    hex("#30D158"),
                    "Paste Stack",
                    "Copy several things in a row, then paste them in the same order.",
                    theme,
                )),
        )
}

fn shortcuts(s: &Preferences, theme: &Theme) -> El {
    let line = |what: &str, chord: String| {
        row()
            .w_full()
            .h(42.0)
            .px(14.0)
            .items_center()
            .radius(10.0)
            .fill(theme.ink(0.05))
            .child(
                text(what.to_owned()).font(TextStyle::new(13.0, 500.0)).color(theme.text).grow(1.0),
            )
            .child(text(chord).font(TextStyle::new(13.0, 600.0)).color(theme.text))
    };
    let mac = s.platform == Platform::Mac;
    let detail = if mac {
        "These work in every app."
    } else {
        "Hyprland owns shortcuts that work in every app, so add this line to its config. Pick any \
         keys you like."
    };
    let mut page =
        col().gap(18.0).child(heading(&icons::KEYBOARD, "Open It Anywhere", detail, theme));
    let mut lines = col().w_full().gap(8.0);
    if mac {
        lines = lines
            .child(line("Open the drawer", s.platform.open_chord()))
            .child(line("Open the Paste Stack", s.platform.chord("mod+shift+c")));
    } else {
        lines = lines.child(
            text("bind = SUPER SHIFT, V, exec, pasto open")
                .font(TextStyle::new(12.5, 500.0).mono())
                .color(theme.text)
                .w_full()
                .px(14.0)
                .py(12.0)
                .radius(10.0)
                .fill(theme.ink(0.05))
                .selectable(true),
        );
    }
    page = page.child(lines);
    page.child(
        col()
            .w_full()
            .gap(8.0)
            .child(
                text("Then, in the drawer")
                    .font(TextStyle::new(12.0, 600.0))
                    .color(theme.muted)
                    .mt(4.0),
            )
            .child(line("Paste the first card", s.platform.chord("mod+1")))
            .child(line("Quick Look", s.platform.chord("space")))
            .child(line("Search", s.platform.chord("mod+f"))),
    )
}

fn choices(s: &Preferences, theme: &Theme) -> El {
    let mac = s.platform == Platform::Mac;
    let mut rows = vec![
        pages::toggle(
            "setup-login",
            ("Launch at login", "Start Pasto when you log in"),
            s.settings.launch_at_login,
            theme,
            Preferences::set_launch_at_login,
        ),
        pages::toggle(
            "setup-paste",
            ("Paste automatically", "Paste straight into the app you came from"),
            s.settings.paste_automatically,
            theme,
            |s, on, tx| {
                s.change(Settings { paste_automatically: Some(on), ..Settings::default() }, tx);
            },
        ),
    ];
    if mac {
        if s.settings.paste_automatically != Some(false) {
            rows.push(pages::permission(s, theme));
        }
        rows.push(pages::toggle(
            "setup-sharing",
            ("Hide during screen sharing", "Keep Pasto out of recordings and video calls"),
            Some(s.settings.show_during_screen_sharing == Some(false)),
            theme,
            |s, on, tx| {
                let change =
                    Settings { show_during_screen_sharing: Some(!on), ..Settings::default() };
                s.change(change, tx);
            },
        ));
    }
    let rows = rows
        .into_iter()
        .map(|line| line.w_full().px(14.0).py(12.0).radius(10.0).fill(theme.ink(0.05)));
    col()
        .gap(18.0)
        .child(heading(
            &icons::GEAR,
            "A Few Choices",
            "You can change these later in Settings.",
            theme,
        ))
        .child(col().w_full().gap(8.0).children(rows))
}
