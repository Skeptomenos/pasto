//! The card carousel and the six kinds of card.

use rune::{Align, Color, El, PointerPress, SurfaceFit, TextStyle, Tx, col, el, icon, row, text};

use super::view::{CARDS_X, ringed};
use super::{CAROUSEL, Drawer, Menu};
use crate::highlight::{self, Token};
use crate::model::{Kind, age, matches_in, prefers_light_text};
use crate::theme::{Theme, dot, hex};
use crate::wire::Item;
use crate::{icons, model};

/// Long text is cut here: a card shows far less.
const PREVIEW_CHARS: usize = 600;
const RADIUS: f32 = 16.0;

/// The ID of the item a drag carries.
pub struct Dragged(pub String);

pub fn carousel(s: &Drawer, theme: &Theme) -> El {
    let theme = *theme;
    let (width, gap) = (s.card_width(), s.card_gap());
    let cards = row().key("strip").h_full().gap(gap).virtual_cols(
        s.shown.len(),
        width,
        |s: &Drawer, at| s.shown_item(at).map_or("", |item| item.id.as_str()).into(),
        move |s: &Drawer, at| match s.shown_item(at) {
            Some(item) => card(s, item, at, &theme),
            None => el(),
        },
    );
    row()
        .key(CAROUSEL)
        .role("listbox")
        .label("Clipboard items")
        .w_full()
        .grow(1.0)
        .min_h(0.0)
        .px(CARDS_X)
        .pt(6.0)
        .pb(14.0)
        .scroll_x()
        .scroll_x_wheel(true)
        .on_scroll_offset_state(|s: &mut Drawer, at, tx| {
            s.width.set(at.viewport[0]);
            s.scrolled(at.offset[0], tx);
        })
        .child(cards)
}

/// What a card's parts need to know.
struct Card<'a> {
    s: &'a Drawer,
    item: &'a Item,
    theme: &'a Theme,
    kind: Kind,
    compact: bool,
    /// `Ctrl+3` on the third card.
    chord: Option<String>,
}

fn card(s: &Drawer, item: &Item, at: usize, theme: &Theme) -> El {
    let chord = (at < 9).then(|| s.platform.chord(&format!("mod+{}", at + 1)));
    let card = Card { s, item, theme, kind: Kind::of(item), compact: s.compact(), chord };
    let selected = at == s.selected;
    let (id, id_menu) = (item.id.clone(), item.id.clone());
    let face = card
        .face()
        .h_full()
        .role("option")
        .label(card.description())
        .checked(selected)
        .hit()
        .hover_border(theme.ink(if theme.dark { 0.24 } else { 0.18 }))
        .on_press(move |s: &mut Drawer, tx: &mut Tx| {
            s.select(at);
            s.searching &= tx.text_focused();
        })
        .on_double_press(move |s: &mut Drawer, tx: &mut Tx| {
            let plain = tx.mods().shift;
            s.paste_at(at, plain, tx);
        })
        .on_secondary_press(move |s: &mut Drawer, point: PointerPress, _| {
            s.select(at);
            s.toggle_menu(Menu::Card(id_menu.clone(), point));
        })
        .drag_payload(Dragged(id.clone()))
        .drag_preview(move |s: &Drawer| drag_preview(s, &id));
    ringed(face, RADIUS, selected).h_full()
}

/// A small version of the card under the pointer while it is dragged.
fn drag_preview(s: &Drawer, id: &str) -> El {
    let Some(item) = s.item(id) else { return el() };
    let color = item.header_color(&s.boards);
    let ink = if prefers_light_text(color) { Color::WHITE } else { Color::BLACK.alpha(0.86) };
    row()
        .h(34.0)
        .max_w(230.0)
        .px(11.0)
        .gap(7.0)
        .items_center()
        .radius(10.0)
        .fill(color)
        .shadow(4.0, 14.0, Color::BLACK.alpha(0.30))
        .child(icon(icons::of(Kind::of(item)), 15.0).color(ink))
        .child(
            text(item.header_title().to_owned())
                .font(TextStyle::new(12.5, 600.0))
                .color(ink)
                .truncate(),
        )
}

/// Spans that mark where a search matched.
fn marks(shown: &str, query: &str, theme: &Theme) -> Vec<rune::Span> {
    let yellow = hex("#FFD60A").alpha(if theme.dark { 0.36 } else { 0.48 });
    matches_in(shown, query)
        .into_iter()
        .map(|at| rune::Span::new(at.start, at.end).bg(yellow, 1.0))
        .collect()
}

pub fn code_spans(code: &str, dark: bool) -> Vec<rune::Span> {
    let color = |token| {
        hex(match (token, dark) {
            (Token::Keyword, true) => "#D183E8",
            (Token::Keyword, false) => "#9B2393",
            (Token::Type, true) => "#6BDFFF",
            (Token::Type, false) => "#1C6EA4",
            (Token::Text, true) => "#FF8170",
            (Token::Text, false) => "#C41A16",
            (Token::Comment, true) => "#7F8C98",
            (Token::Comment, false) => "#5D6C79",
        })
    };
    highlight::tokens(code)
        .into_iter()
        .map(|(at, token)| rune::Span::new(at.start, at.end).color(color(token)))
        .collect()
}

pub fn cut(whole: &str, chars: usize) -> &str {
    whole.char_indices().nth(chars).map_or(whole, |(at, _)| &whole[..at])
}

impl Card<'_> {
    fn description(&self) -> String {
        let from = self.item.source_app_name.as_deref().map(|app| format!(" from {app}"));
        format!("{}{}, {}", self.item.header_title(), from.unwrap_or_default(), self.item.preview)
    }

    fn pick(&self, compact: f32, standard: f32) -> f32 {
        if self.compact { compact } else { standard }
    }

    fn face(&self) -> El {
        let body = match self.kind {
            Kind::Text => self.text_body(),
            Kind::Code => self.code_body(),
            Kind::Link => self.link_body(),
            Kind::Image => self.image_body(),
            Kind::Color => self.color_body(),
            Kind::File => self.file_body(),
        };
        col()
            .w(self.s.card_width())
            .radius(RADIUS)
            .continuous_corners()
            .clip_rounded(RADIUS)
            .fill(self.theme.surface)
            .border(0.75, self.theme.ink(if self.theme.dark { 0.10 } else { 0.08 }))
            .shadow(2.5, 8.0, Color::BLACK.alpha(if self.theme.dark { 0.28 } else { 0.10 }))
            .child(self.header())
            .child(body.w_full().grow(1.0).min_h(0.0))
    }

    fn header(&self) -> El {
        let item = self.item;
        let color = item.header_color(&self.s.boards);
        let light = prefers_light_text(color);
        let ink = if light { Color::WHITE } else { Color::BLACK.alpha(0.86) };
        let faded = if light { Color::WHITE.alpha(0.84) } else { Color::BLACK.alpha(0.64) };
        let when = age(&item.created_at, (self.s.now)(), self.compact);
        let subtitle = match &item.source_app_name {
            Some(app) => format!("{app} · {when}"),
            None => when,
        };
        let titles = col()
            .grow(1.0)
            .min_w(0.0)
            .gap(1.0)
            .child(
                text(item.header_title().to_owned())
                    .font(TextStyle::new(self.pick(12.0, 13.0), 600.0))
                    .color(ink)
                    .truncate(),
            )
            .child(
                text(subtitle)
                    .font(TextStyle::new(self.pick(10.0, 11.0), 400.0))
                    .color(faded)
                    .truncate(),
            );
        let size = self.pick(24.0, 28.0);
        let badge = match self.s.pictures.app_icon(item) {
            Some(image) => {
                el().size(size + 4.0, size + 4.0).pixels_fit(image.pixels(), SurfaceFit::Fit)
            }
            None => el()
                .size(size, size)
                .radius(size * 0.28)
                .continuous_corners()
                .fill(ink.alpha(if light { 0.20 } else { 0.12 }))
                .center()
                .child(icon(icons::of(self.kind), size * 0.58).color(ink)),
        };
        row()
            .w_full()
            .h(self.pick(36.0, 46.0))
            .pl(12.0)
            .pr(self.pick(8.0, 10.0))
            .gap(8.0)
            .items_center()
            .gradient(color.mix(Color::WHITE, 0.10), color)
            .child(titles)
            .child(badge)
    }

    fn dots(&self) -> El {
        let boards = self.s.boards.iter().filter(|board| self.item.pinboards.contains(&board.name));
        row()
            .gap(3.0)
            .items_center()
            .children(boards.take(4).map(|board| dot(hex(&board.color_hex), 6.0)))
    }

    fn chord(&self, color: Color) -> Option<El> {
        let chord = self.chord.as_ref()?;
        Some(text(chord.clone()).font(TextStyle::new(10.0, 500.0)).color(color))
    }

    /// Pinboard dots, `label` in the middle, and the quick-paste key.
    fn footer(&self, label: &str, color: Color) -> El {
        let side = || row().w(34.0).items_center();
        row()
            .w_full()
            .h(22.0)
            .px(10.0)
            .items_center()
            .child(side().child(self.dots()))
            .child(
                text(label.to_owned())
                    .font(TextStyle::new(10.5, 400.0))
                    .color(color)
                    .align(Align::Center)
                    .grow(1.0)
                    .truncate(),
            )
            .child(side().justify_end().children(self.chord(color)))
    }

    fn text_body(&self) -> El {
        let shown =
            cut(self.item.text_content.as_deref().unwrap_or(&self.item.preview), PREVIEW_CHARS);
        let size = self.pick(11.5, 12.5);
        let words = text(shown.to_owned())
            .font(TextStyle::new(size, 400.0).lh(size + 4.5))
            .color(self.theme.text)
            .spans(marks(shown, &self.s.filter.query, self.theme))
            .w_full()
            .wrap_anywhere();
        self.lines(words, self.pick(8.0, 10.0), &self.item.length_label())
    }

    fn code_body(&self) -> El {
        let shown =
            cut(self.item.text_content.as_deref().unwrap_or(&self.item.preview), PREVIEW_CHARS);
        let size = self.pick(10.5, 11.2);
        let mut spans = code_spans(shown, self.theme.dark);
        spans.extend(marks(shown, &self.s.filter.query, self.theme));
        let code = text(shown.to_owned())
            .font(TextStyle::new(size, 400.0).mono().lh(size + 4.4))
            .color(self.theme.text)
            .spans(spans)
            .w_full()
            .wrap_anywhere();
        self.lines(code, self.pick(7.0, 9.0), &self.item.length_label()).fill(self.theme.code)
    }

    /// Text that fades out above the footer.
    fn lines(&self, words: El, top: f32, label: &str) -> El {
        let window = col()
            .w_full()
            .grow(1.0)
            .min_h(0.0)
            .px(12.0)
            .pt(top)
            .clip_fade(0.0, 0.0, 0.0, 18.0)
            .child(words);
        col().child(window).child(self.footer(label, self.theme.muted))
    }

    fn link_body(&self) -> El {
        let item = self.item;
        let hero = match self.s.pictures.thumbnail(&item.id) {
            Some(image) => el().pixels_fit(image.pixels(), SurfaceFit::Fill),
            None => link_hero(item, item.header_color(&self.s.boards), self.theme),
        };
        let address = item.url_display().unwrap_or(&item.preview);
        let title = item.link_title.as_deref().unwrap_or(address);
        let line = row()
            .w_full()
            .gap(4.0)
            .items_center()
            .child(self.dots())
            .child(
                text(address.to_owned())
                    .font(TextStyle::new(self.pick(10.0, 11.0), 400.0))
                    .color(self.theme.muted)
                    .grow(1.0)
                    .truncate(),
            )
            .children(self.chord(self.theme.muted));
        let caption = col()
            .w_full()
            .px(12.0)
            .py(self.pick(7.0, 9.0))
            .gap(2.0)
            .child(
                text(title.to_owned())
                    .font(TextStyle::new(self.pick(11.5, 12.5), 600.0))
                    .color(self.theme.text)
                    .truncate(),
            )
            .child(line);
        col()
            .child(hero.w_full().grow(1.0).min_h(0.0).clip_soft(0.0))
            .child(self.theme.rule())
            .child(caption)
    }

    fn image_body(&self) -> El {
        let pill = |label: String| {
            el().px(7.0)
                .py(2.5)
                .radius(9.0)
                .fill(Color::BLACK.alpha(0.52))
                .child(text(label).font(TextStyle::new(10.5, 500.0)).color(Color::WHITE))
        };
        let size = || model::byte_size(self.item.total_size_bytes);
        let label = self.item.dimensions().unwrap_or_else(size);
        let edge = || Some(8.0);
        // In a narrow card the key's label needs the right side to itself.
        let side = if self.compact && self.chord.is_some() { Some(58.0) } else { edge() };
        let mut body = match self.s.pictures.thumbnail(&self.item.id) {
            Some(image) => el().pixels_fit(image.pixels(), SurfaceFit::Fill),
            None => el()
                .fill(self.theme.ink(0.08))
                .center()
                .child(icon(&icons::IMAGE, 30.0).color(self.theme.faint)),
        };
        body =
            body.child(row().pin(edge(), None, side, edge()).justify_center().child(pill(label)));
        if !self.item.pinboards.is_empty() {
            let dots = el().px(6.0).py(5.0).radius(8.0).fill(Color::BLACK.alpha(0.45));
            body = body.child(dots.pin(edge(), None, None, edge()).child(self.dots()));
        }
        if let Some(chord) = &self.chord {
            body = body.child(pill(chord.clone()).pin(None, None, edge(), edge()));
        }
        body
    }

    fn color_body(&self) -> El {
        let (code, rgb) = match &self.item.color {
            Some(color) => (color.hex.as_str(), color.rgb.as_str()),
            None => (self.item.preview.as_str(), ""),
        };
        let fill = rune::hex(code);
        let ink = match fill {
            Some(fill) if prefers_light_text(fill) => Color::WHITE,
            Some(_) => Color::BLACK.alpha(0.85),
            None => self.theme.text,
        };
        let line = |value: &str, style: TextStyle, color| {
            text(value.to_owned()).font(style.mono()).color(color).truncate().max_w_full()
        };
        col()
            .fill(fill.unwrap_or(self.theme.surface))
            .child(
                col()
                    .w_full()
                    .grow(1.0)
                    .center()
                    .gap(4.0)
                    .px(12.0)
                    .pt(22.0)
                    .child(line(code, TextStyle::new(self.pick(14.0, 16.0), 600.0), ink))
                    .child(line(
                        rgb,
                        TextStyle::new(self.pick(10.0, 11.0), 400.0),
                        ink.alpha(ink.a * 0.78),
                    )),
            )
            .child(self.footer("", ink.alpha(ink.a * 0.76)))
    }

    fn file_body(&self) -> El {
        let (name, place) = self.item.file_labels();
        let picture = match self.s.pictures.thumbnail(&self.item.id) {
            Some(image) => el().w_full().h_full().pixels_fit(image.pixels(), SurfaceFit::Fit),
            None => file_glyph(&name, self.pick(36.0, 58.0), self.theme),
        };
        let line = row()
            .w_full()
            .gap(4.0)
            .items_center()
            .child(self.dots())
            .child(
                text(place)
                    .font(TextStyle::new(10.5, 400.0))
                    .color(self.theme.muted)
                    .grow(1.0)
                    .truncate_middle(),
            )
            .children(self.chord(self.theme.muted));
        let caption = col()
            .w_full()
            .px(12.0)
            .pb(self.pick(7.0, 9.0))
            .gap(2.0)
            .items_center()
            .child(
                text(name)
                    .font(TextStyle::new(self.pick(11.5, 12.5), 500.0))
                    .color(self.theme.text)
                    .max_w_full()
                    .truncate_middle(),
            )
            .child(line);
        col()
            .child(el().w_full().grow(1.0).min_h(0.0).center().pt(8.0).child(picture))
            .child(caption)
    }
}

/// Stands in for a link's preview image.
pub fn link_hero(item: &Item, tint: Color, theme: &Theme) -> El {
    let host = item.url_display().unwrap_or_default().split('/').next().unwrap_or_default();
    let initial = host.chars().next().unwrap_or('L').to_uppercase().to_string();
    let (strong, weak) = if theme.dark { (0.24, 0.08) } else { (0.14, 0.04) };
    col()
        .center()
        .gap(7.0)
        .gradient(tint.alpha(strong), tint.alpha(weak))
        .child(
            row()
                .h(42.0)
                .px(10.0)
                .gap(4.0)
                .items_center()
                .radius(12.0)
                .continuous_corners()
                .fill(Color::WHITE.alpha(if theme.dark { 0.10 } else { 0.88 }))
                .shadow(2.0, 6.0, Color::BLACK.alpha(0.08))
                .child(icon(&icons::COMPASS, 18.0).color(tint))
                .child(text(initial).font(TextStyle::new(15.0, 700.0)).color(theme.text)),
        )
        .child(
            text(host.to_owned())
                .font(TextStyle::new(10.5, 500.0))
                .color(theme.muted)
                .max_w_full()
                .px(8.0)
                .truncate(),
        )
}

/// A sheet of paper with the file's extension.
pub fn file_glyph(name: &str, size: f32, theme: &Theme) -> El {
    let extension = name.rsplit_once('.').map_or("", |(_, extension)| extension);
    let extension = if extension.len() > 4 { "" } else { extension };
    el().size(size, size * 1.18)
        .radius(size * 0.13)
        .continuous_corners()
        .fill(if theme.dark { theme.ink(0.12) } else { Color::WHITE })
        .border(1.0, theme.ink(0.12))
        .shadow(1.5, 4.0, Color::BLACK.alpha(0.12))
        .center()
        .child(if extension.is_empty() {
            icon(&icons::FILE, size * 0.5).color(theme.muted)
        } else {
            text(extension.to_uppercase())
                .font(TextStyle::new(size * 0.22, 700.0))
                .color(theme.muted)
        })
}
