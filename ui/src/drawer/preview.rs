//! Quick Look: a larger view of the selected card, floating above the drawer.

use rune::{
    Color, El, LocalTime, ScrollSpec, SurfaceFit, SystemMaterial, TextStyle, Tx, col, el, icon,
    row, text,
};

use super::cards::{code_spans, cut, file_glyph, link_hero};
use super::{Dialog, Drawer, menus};
use crate::model::{self, Kind, date_label, prefers_light_text};
use crate::theme::{BLUE, Theme, dot, hex};
use crate::wire::Item;
use crate::{icons, theme};

const SIZE: (f32, f32) = (560.0, 390.0);
const RADIUS: f32 = 18.0;
/// More than this is slow to lay out and nobody reads it here.
const TEXT_CHARS: usize = 40_000;

/// `above` is how far the preview floats from the bottom of a screen of this size.
pub fn view(s: &Drawer, theme: &Theme, above: f32, screen: (f32, f32), layer: &mut Vec<El>) -> El {
    let Some(item) = s.selected_item() else { return el() };
    let kind = Kind::of(item);
    let glass = s.settings.use_transparent_background != Some(false);
    let height = SIZE.1.min(screen.1 - above - 16.0).max(200.0);
    let body = match kind {
        Kind::Text => reading(item, theme, false),
        Kind::Code => reading(item, theme, true),
        Kind::Link => link(s, item, theme),
        Kind::Image => image(s, item, theme),
        Kind::Color => color(item, theme),
        Kind::File => file(s, item, theme),
    };
    let mut card = col()
        .key("preview")
        .role("dialog")
        .label(format!("Quick Look: {}", item.header_title()))
        .hit()
        .w(SIZE.0.min(screen.0 - 32.0))
        .h(height)
        .radius(RADIUS)
        .continuous_corners()
        .clip_rounded(RADIUS)
        .fill(theme.panel.alpha(if glass { 0.94 } else { 1.0 }))
        .border(1.0, theme.panel_edge)
        .shadow(12.0, 24.0, theme.shadow)
        .child(header(s, item, kind))
        .child(body.w_full().grow(1.0).min_h(0.0))
        .child(theme.rule())
        .child(actions(s, item, theme, layer));
    if glass {
        card = card.system_material(SystemMaterial::Popover);
    }
    row()
        .key("preview-place")
        .pin(Some(0.0), None, Some(0.0), Some(above))
        .justify_center()
        .child(card)
        .transition(rune::Transition::offset(0.0, 8.0).combined(rune::Transition::opacity()))
}

/// "181 characters · 32 words · 3 lines", or what else there is to say about it.
pub fn facts(item: &Item) -> String {
    let count = |n: usize, one: &str| format!("{n} {one}{}", if n == 1 { "" } else { "s" });
    let size = (item.total_size_bytes > 0).then(|| model::byte_size(item.total_size_bytes));
    let mut parts = match Kind::of(item) {
        Kind::Text | Kind::Code => {
            let words = item.text_content.as_deref().unwrap_or_default();
            vec![
                count(words.chars().count(), "char"),
                count(words.split_whitespace().count(), "word"),
                count(if words.is_empty() { 0 } else { words.split('\n').count() }, "line"),
            ]
        }
        Kind::Image => item.dimensions().into_iter().collect(),
        Kind::Link => {
            let host = item.url_display().and_then(|url| url.split('/').next());
            host.map(str::to_owned).into_iter().collect()
        }
        Kind::Color => {
            let color = item.color.as_ref().map(|color| format!("{} · {}", color.hex, color.rgb));
            return color.unwrap_or_else(|| "Color Swatch".into());
        }
        Kind::File => vec![count(item.file_paths.as_ref().map_or(0, Vec::len), "file")],
    };
    parts.extend(size);
    parts.join(" · ")
}

fn header(s: &Drawer, item: &Item, kind: Kind) -> El {
    let color = item.header_color(&s.boards);
    let light = prefers_light_text(color);
    let ink = if light { Color::WHITE } else { Color::BLACK.alpha(0.86) };
    let faded = if light { Color::WHITE.alpha(0.82) } else { Color::BLACK.alpha(0.62) };
    let badge = match s.pictures.app_icon(item) {
        Some(image) => el().size(32.0, 32.0).pixels_fit(image.pixels(), SurfaceFit::Fit),
        None => el()
            .size(32.0, 32.0)
            .radius(8.0)
            .continuous_corners()
            .fill(ink.alpha(0.16))
            .center()
            .child(icon(icons::of(kind), 18.0).color(ink)),
    };
    let app = item.source_app_name.as_deref().map(|app| {
        text(format!("· {app}")).font(TextStyle::new(12.0, 500.0)).color(faded).truncate()
    });
    let titles = col()
        .grow(1.0)
        .min_w(0.0)
        .gap(2.0)
        .child(
            row()
                .gap(6.0)
                .items_center()
                .child(
                    text(item.header_title().to_owned())
                        .font(TextStyle::new(14.0, 600.0))
                        .color(ink)
                        .shrink()
                        .truncate(),
                )
                .children(app),
        )
        .child(
            text(format!("{} · {}", date_label(&item.created_at, LocalTime::at), facts(item)))
                .font(TextStyle::new(11.0, 400.0))
                .color(faded)
                .truncate(),
        );
    let veil = Color::BLACK.alpha(if light { 0.22 } else { 0.10 });
    let formats = item.formats.iter().flatten().take(4).map(|format| {
        el().px(6.0)
            .py(3.0)
            .radius(8.0)
            .fill(veil)
            .child(text(format.clone()).font(TextStyle::new(9.5, 700.0).mono()).color(ink))
    });
    let boards = s.boards.iter().filter(|board| item.pinboards.contains(&board.name));
    let boards = boards.map(|board| {
        dot(hex(&board.color_hex), 9.0)
            .border(1.0, Color::WHITE.alpha(0.75))
            .help(board.name.clone())
    });
    row()
        .w_full()
        .px(16.0)
        .py(12.0)
        .gap(12.0)
        .items_center()
        .fill(color)
        .child(badge)
        .child(titles)
        .child(row().gap(4.0).children(formats))
        .child(row().gap(4.0).children(boards))
        .child(
            theme::round("close-preview", &icons::CLOSE, faded, 22.0)
                .fill(veil)
                .label("Close Quick Look")
                .help("Close Quick Look (Space or Esc)")
                .on_press(|s: &mut Drawer| s.previewing = false),
        )
}

fn reading(item: &Item, theme: &Theme, code: bool) -> El {
    let shown = cut(item.text_content.as_deref().unwrap_or(&item.preview), TEXT_CHARS);
    let (style, spans) = if code {
        (TextStyle::new(12.5, 400.0).mono().lh(18.0), code_spans(shown, theme.dark))
    } else {
        (TextStyle::new(13.5, 400.0).lh(20.0), vec![])
    };
    let words = text(shown.to_owned())
        .font(style)
        .color(theme.text)
        .spans(spans)
        .w_full()
        .wrap_anywhere()
        .selectable(true);
    let page = col().key("preview-text").scroll(ScrollSpec::default()).px(18.0).py(if code {
        16.0
    } else {
        18.0
    });
    let page = page.child(words);
    if code { page.fill(theme.code) } else { page }
}

fn link(s: &Drawer, item: &Item, theme: &Theme) -> El {
    let picture = match s.pictures.thumbnail(&item.id) {
        Some(image) => el().pixels_fit(image.pixels(), SurfaceFit::Fill),
        None => link_hero(item, item.header_color(&s.boards), theme),
    };
    let picture = picture
        .w_full()
        .grow(1.0)
        .min_h(60.0)
        .radius(12.0)
        .continuous_corners()
        .clip_rounded(12.0)
        .border(1.0, theme.ink(0.08));
    let mut page = col().px(18.0).py(16.0).gap(6.0).child(picture.mb(8.0));
    if let Some(title) = &item.link_title {
        page = page.child(
            text(title.clone())
                .font(TextStyle::new(16.0, 600.0).lh(21.0))
                .color(theme.text)
                .w_full()
                .max_lines(2),
        );
    }
    let Some(url) = item.url().map(str::to_owned) else {
        return page.child(text(item.preview.clone()).font(theme::FIELD).color(theme.muted).wrap());
    };
    let address = text(url.clone())
        .font(TextStyle::new(12.0, 400.0).mono().lh(17.0))
        .color(BLUE)
        .w_full()
        .wrap_anywhere()
        .max_lines(3)
        .selectable(true);
    let open = url.clone();
    page.child(address).child(
        row()
            .gap(8.0)
            .mt(4.0)
            .child(theme.primary(
                "open-link",
                "Open in Browser",
                move |s: &mut Drawer, tx: &mut Tx| s.open_link(&open, tx),
            ))
            .child(theme.icon_label(
                "copy-url",
                &icons::COPY,
                "Copy URL",
                move |s: &mut Drawer, tx: &mut Tx| s.copy_text(&url, tx),
            )),
    )
}

fn image(s: &Drawer, item: &Item, theme: &Theme) -> El {
    let words = item.ocr_text.as_deref().filter(|words| !words.trim().is_empty());
    let picture = match (words, s.pictures.large(&item.id)) {
        (Some(words), _) if s.transcript => {
            let heading =
                text("Text in This Image").font(TextStyle::new(11.5, 600.0)).color(theme.muted);
            let words = text(words.to_owned())
                .font(TextStyle::new(13.0, 400.0).lh(19.0))
                .color(theme.text)
                .w_full()
                .wrap_anywhere()
                .selectable(true);
            col()
                .key("transcript")
                .scroll(ScrollSpec::default())
                .padding(16.0)
                .gap(8.0)
                .child(heading)
                .child(words)
        }
        (_, Some(image)) => el()
            .padding(14.0)
            .child(el().w_full().h_full().pixels_fit(image.pixels(), SurfaceFit::Fit)),
        _ => col()
            .center()
            .gap(8.0)
            .child(icon(&icons::IMAGE, 36.0).color(theme.faint))
            .child(text("Image unavailable").font(theme::FIELD).color(theme.muted)),
    };
    let fact = |label: String| {
        el().px(8.0)
            .py(4.0)
            .radius(10.0)
            .fill(theme.ink(0.06))
            .child(text(label).font(TextStyle::new(11.0, 500.0)).color(theme.muted))
    };
    let mut bar = row()
        .w_full()
        .px(14.0)
        .py(8.0)
        .gap(10.0)
        .items_center()
        .fill(theme.ink(0.03))
        .children(item.dimensions().map(fact))
        .child(fact(model::byte_size(item.total_size_bytes)))
        .child(el().grow(1.0));
    match words {
        Some(words) => {
            let words = words.to_owned();
            let label = if s.transcript { "Show Image" } else { "Select Text" };
            let glyph = if s.transcript { &icons::IMAGE } else { &icons::CURSOR };
            bar = bar
                .child(theme.icon_label("transcript-toggle", glyph, label, |s: &mut Drawer| {
                    s.transcript = !s.transcript;
                }))
                .child(theme.icon_label(
                    "copy-transcript",
                    &icons::COPY,
                    "Copy Text",
                    move |s: &mut Drawer, tx: &mut Tx| s.copy_text(&words, tx),
                ));
        }
        None => {
            let none = text("No text found in this image");
            bar = bar.child(none.font(TextStyle::new(11.0, 400.0)).color(theme.muted));
        }
    }
    col().child(picture.w_full().grow(1.0).min_h(0.0).fill(theme.ink(0.04))).child(bar)
}

fn color(item: &Item, theme: &Theme) -> El {
    let Some(color) = &item.color else { return reading(item, theme, false) };
    let fill = hex(&color.hex);
    let ink = if prefers_light_text(fill) { Color::WHITE } else { Color::BLACK.alpha(0.85) };
    let swatch = col()
        .w_full()
        .grow(1.0)
        .min_h(70.0)
        .radius(16.0)
        .continuous_corners()
        .fill(fill)
        .border(1.0, theme.ink(0.12))
        .center()
        .gap(4.0)
        .child(text(color.hex.clone()).font(TextStyle::new(24.0, 700.0).mono()).color(ink))
        .child(
            text(color.rgb.clone())
                .font(TextStyle::new(12.0, 500.0).mono())
                .color(ink.alpha(ink.a * 0.8)),
        );
    let line = |label: &str, value: &str| {
        let copied = value.to_owned();
        let button = theme
            .icon_label(
                &format!("copy-{label}"),
                &icons::COPY,
                &format!("Copy {label}"),
                move |s: &mut Drawer, tx: &mut Tx| s.copy_text(&copied, tx),
            )
            .h(24.0);
        row()
            .w_full()
            .h(36.0)
            .px(12.0)
            .items_center()
            .radius(8.0)
            .fill(theme.ink(0.05))
            .child(
                text(label.to_owned()).font(TextStyle::new(11.0, 600.0)).color(theme.muted).w(38.0),
            )
            .child(
                text(value.to_owned())
                    .font(TextStyle::new(12.5, 400.0).mono())
                    .color(theme.text)
                    .grow(1.0)
                    .truncate()
                    .selectable(true),
            )
            .child(button)
    };
    col()
        .padding(18.0)
        .gap(8.0)
        .child(swatch.mb(6.0))
        .child(line("HEX", &color.hex))
        .child(line("RGB", &color.rgb))
        .child(line("HSL", &color.hsl))
}

fn file(s: &Drawer, item: &Item, theme: &Theme) -> El {
    let paths = item.file_paths.as_deref().unwrap_or_default();
    let (name, place) = item.file_labels();
    let picture = match s.pictures.thumbnail(&item.id) {
        Some(image) => el().size(64.0, 64.0).pixels_fit(image.pixels(), SurfaceFit::Fit),
        None => file_glyph(&name, 46.0, theme),
    };
    let titles = col()
        .grow(1.0)
        .min_w(0.0)
        .gap(3.0)
        .child(text(name).font(TextStyle::new(15.0, 600.0)).color(theme.text).truncate())
        .child(text(place).font(TextStyle::new(11.5, 400.0)).color(theme.muted).truncate_middle())
        .child(text(facts(item)).font(TextStyle::new(10.5, 400.0)).color(theme.faint));
    let reveal = paths.first().map(|path| {
        let path = path.clone();
        theme.icon_label(
            "reveal",
            &icons::FOLDER,
            s.platform.reveal_label(),
            move |s: &mut Drawer, tx: &mut Tx| s.reveal(&path, tx),
        )
    });
    let top = row()
        .w_full()
        .padding(16.0)
        .gap(14.0)
        .items_center()
        .fill(theme.ink(0.03))
        .child(picture)
        .child(titles)
        .children(reveal);
    let rows = paths.iter().map(|path| {
        let name = path.rsplit('/').next().unwrap_or(path);
        row()
            .w_full()
            .px(10.0)
            .py(6.0)
            .gap(10.0)
            .items_center()
            .radius(8.0)
            .fill(theme.ink(0.04))
            .child(icon(&icons::FILE, 18.0).color(theme.muted))
            .child(
                col()
                    .grow(1.0)
                    .min_w(0.0)
                    .gap(1.0)
                    .child(
                        text(name.to_owned())
                            .font(TextStyle::new(12.5, 500.0))
                            .color(theme.text)
                            .truncate(),
                    )
                    .child(
                        text(path.clone())
                            .font(TextStyle::new(10.5, 400.0))
                            .color(theme.muted)
                            .truncate_middle(),
                    ),
            )
    });
    let list = col()
        .key("files")
        .scroll(ScrollSpec::default())
        .w_full()
        .grow(1.0)
        .min_h(0.0)
        .padding(14.0)
        .gap(6.0);
    col().child(top).child(theme.rule()).child(list.children(rows))
}

fn actions(s: &Drawer, item: &Item, theme: &Theme, layer: &mut Vec<El>) -> El {
    let ask = |dialog: fn(String) -> Dialog| {
        let id = item.id.clone();
        move |s: &mut Drawer, _: &mut Tx| s.ask(dialog(id.clone()))
    };
    let id = item.id.clone();
    let edit = item
        .is_text()
        .then(|| theme.icon_label("preview-edit", &icons::COMPOSE, "Edit", ask(Dialog::Edit)));
    let pastes = s.settings.paste_automatically != Some(false);
    row()
        .w_full()
        .px(14.0)
        .py(10.0)
        .gap(8.0)
        .items_center()
        .child(menus::pin_button(s, item, theme, layer))
        .child(theme.icon_label("preview-rename", &icons::PENCIL, "Rename", ask(Dialog::Rename)))
        .children(edit)
        .child(el().grow(1.0))
        .children(pastes.then(|| {
            theme.icon_label(
                "preview-copy",
                &icons::COPY,
                "Copy",
                move |s: &mut Drawer, tx: &mut Tx| s.copy(&id, false, tx),
            )
        }))
        .child(theme.primary(
            "preview-paste",
            if pastes { "Paste" } else { "Copy" },
            |s: &mut Drawer, tx: &mut Tx| s.activate(false, tx),
        ))
}

/// What the preview needs from the daemon beyond the list.
pub fn opened(s: &mut Drawer, tx: &mut Tx) {
    let image = s.selected_item().filter(|item| Kind::of(item) == Kind::Image).cloned();
    if let Some(item) = image.filter(|_| s.previewing) {
        crate::pictures::load_large(s, &item.id, tx);
    }
}
