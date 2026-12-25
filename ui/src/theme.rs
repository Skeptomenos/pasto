//! Colours for light and dark, and the small controls every surface shares.

use rune::{Color, El, Icon, IntoPressHandler, TextEdit, TextStyle, el, icon, row, text};
use rune_kit::Kit;

// Linear light, as Rune keeps colours: #0A84FF, #FF453A, #30D158 and #FF9F0A.
pub const BLUE: Color = Color { r: 0.0030, g: 0.2307, b: 1.0000, a: 1.0 };
pub const RED: Color = Color { r: 1.0000, g: 0.0595, b: 0.0423, a: 1.0 };
pub const GREEN: Color = Color { r: 0.0296, g: 0.6376, b: 0.0976, a: 1.0 };
pub const ORANGE: Color = Color { r: 1.0000, g: 0.3467, b: 0.0030, a: 1.0 };

pub const PINBOARD_COLORS: [(&str, &str); 10] = [
    ("Red", "#FF453A"),
    ("Orange", "#FF9F0A"),
    ("Yellow", "#FFD60A"),
    ("Green", "#30D158"),
    ("Mint", "#00C7BE"),
    ("Blue", "#0A84FF"),
    ("Indigo", "#5856D6"),
    ("Purple", "#BF5AF2"),
    ("Pink", "#FF2D55"),
    ("Gray", "#8E8E93"),
];

pub fn hex(hex: &str) -> Color {
    rune::hex(hex).unwrap_or(BLUE)
}

#[derive(Clone, Copy)]
pub struct Theme {
    pub dark: bool,
    pub text: Color,
    pub muted: Color,
    pub faint: Color,
    /// The drawer, preview and Paste Stack.
    pub panel: Color,
    pub panel_edge: Color,
    /// Cards, menus and dialogs.
    pub surface: Color,
    pub code: Color,
    pub line: Color,
    pub shadow: Color,
    pub window: Color,
    pub sidebar: Color,
}

impl Theme {
    pub fn new(dark: bool) -> Self {
        let ink = if dark { Color::WHITE } else { Color::BLACK };
        if dark {
            Self {
                dark,
                text: ink.alpha(0.92),
                muted: ink.alpha(0.60),
                faint: ink.alpha(0.42),
                panel: Color::srgb_u8(27, 28, 30),
                panel_edge: ink.alpha(0.14),
                surface: Color::srgb_u8(37, 38, 43),
                code: Color::srgb_u8(31, 33, 43),
                line: ink.alpha(0.10),
                shadow: Color::BLACK.alpha(0.42),
                window: Color::srgb_u8(30, 31, 34),
                sidebar: Color::srgb_u8(37, 38, 42),
            }
        } else {
            Self {
                dark,
                text: ink.alpha(0.88),
                muted: ink.alpha(0.56),
                faint: ink.alpha(0.42),
                panel: Color::srgb_u8(245, 245, 243),
                panel_edge: ink.alpha(0.10),
                surface: Color::WHITE,
                code: Color::srgb_u8(246, 247, 251),
                line: ink.alpha(0.09),
                shadow: Color::BLACK.alpha(0.20),
                window: Color::WHITE,
                sidebar: Color::srgb_u8(246, 247, 247),
            }
        }
    }

    /// The text colour at `alpha`, for tints and hover fills.
    pub fn ink(&self, alpha: f32) -> Color {
        if self.dark { Color::WHITE.alpha(alpha) } else { Color::BLACK.alpha(alpha) }
    }

    /// Menus come from rune-kit; this gives them these colours.
    pub fn kit(&self) -> Kit {
        let mut kit = Kit::neutral(self.dark);
        kit.c.layer_01 = if self.dark { Color::srgb_u8(44, 45, 50) } else { Color::WHITE };
        kit.c.text_base = self.text;
        kit
    }

    /// A blue button. `key` names it for scripts and focus.
    pub fn primary<M>(&self, key: &str, label: &str, on_press: impl IntoPressHandler<M>) -> El {
        button(key, label, Color::WHITE)
            .fill(BLUE)
            .hover_fill(Color::srgb_u8(41, 148, 255))
            .on_press(on_press)
    }

    pub fn button<M>(&self, key: &str, label: &str, on_press: impl IntoPressHandler<M>) -> El {
        button(key, label, self.text)
            .fill(self.ink(0.08))
            .hover_fill(self.ink(0.13))
            .on_press(on_press)
    }

    /// Like [`Self::button`], led by an icon.
    pub fn icon_label<M>(
        &self,
        key: &str,
        glyph: &'static Icon,
        label: &str,
        on_press: impl IntoPressHandler<M>,
    ) -> El {
        shell(key)
            .label(label)
            .child(icon(glyph, 14.0).color(self.text))
            .child(text(label.to_owned()).font(BUTTON).color(self.text))
            .fill(self.ink(0.08))
            .hover_fill(self.ink(0.13))
            .on_press(on_press)
    }

    /// A round button with only an icon; `label` is its tooltip.
    pub fn round<M>(
        &self,
        key: &str,
        glyph: &'static Icon,
        label: &str,
        on_press: impl IntoPressHandler<M>,
    ) -> El {
        round(key, glyph, self.muted, 28.0)
            .hover_fill(self.ink(0.08))
            .help(label.to_owned())
            .label(label.to_owned())
            .on_press(on_press)
    }

    pub fn switch<S: 'static>(
        &self,
        key: &str,
        label: &str,
        on: bool,
        set: impl Fn(&mut S, bool, &mut rune::Tx) + 'static,
    ) -> El {
        let knob = el().size(18.0, 18.0).radius(9.0).fill(Color::WHITE).shadow(
            1.0,
            3.0,
            Color::BLACK.alpha(0.22),
        );
        el().key(key)
            .role("switch")
            .checked(on)
            .label(label.to_owned())
            .hit()
            .size(38.0, 22.0)
            .radius(11.0)
            .fill(if on { BLUE } else { self.ink(0.16) })
            .child(knob.absolute(if on { 18.0 } else { 2.0 }, 2.0))
            .on_press(move |s: &mut S, tx: &mut rune::Tx| set(s, !on, tx))
    }

    /// A one-line text field. Chain `on_edit` and `on_submit`.
    pub fn field(&self, key: &str, value: &TextEdit, placeholder: &str) -> El {
        rune::text_input(value, FIELD)
            .key(key)
            .single_line()
            .placeholder(placeholder.to_owned(), self.faint)
            .color(self.text)
            .px(9.0)
            .py(6.0)
            .radius(7.0)
            .fill(self.field_fill())
            .border(1.0, self.line)
            .focus_border(BLUE)
    }

    pub fn dialog(&self) -> Color {
        if self.dark { Color::srgb_u8(44, 45, 50) } else { Color::srgb_u8(250, 250, 249) }
    }

    pub fn field_fill(&self) -> Color {
        if self.dark { Color::BLACK.alpha(0.22) } else { Color::WHITE }
    }

    pub fn rule(&self) -> El {
        el().w_full().h(1.0).fill(self.line)
    }

    /// Centred icon, title and explanation for a view with nothing to show.
    pub fn nothing(&self, glyph: &'static Icon, title: &str, detail: &str) -> El {
        rune::col()
            .items_center()
            .gap(6.0)
            .px(24.0)
            .child(icon(glyph, 30.0).color(self.faint))
            .child(
                text(title.to_owned()).font(TextStyle::new(14.0, 600.0)).color(self.text).mt(2.0),
            )
            .child(
                text(detail.to_owned())
                    .font(TextStyle::new(12.0, 400.0).lh(17.0))
                    .color(self.muted)
                    .align(rune::Align::Center)
                    .max_w(420.0)
                    .wrap(),
            )
    }
}

const BUTTON: TextStyle = TextStyle::new(12.0, 500.0);
pub const FIELD: TextStyle = TextStyle::new(13.0, 400.0).lh(18.0);

fn shell(key: &str) -> El {
    row().key(key).role("button").hit().items_center().gap(6.0).h(28.0).px(11.0).radius(7.0)
}

fn button(key: &str, label: &str, color: Color) -> El {
    shell(key).label(label).child(text(label.to_owned()).font(BUTTON).color(color))
}

/// The shape of a round icon button, for menu triggers that get their press from the menu.
pub fn round(key: &str, glyph: &'static Icon, color: Color, size: f32) -> El {
    el().key(key)
        .role("button")
        .hit()
        .size(size, size)
        .radius(size / 2.0)
        .center()
        .child(icon(glyph, size * 0.55).color(color))
}

pub fn dot(color: Color, size: f32) -> El {
    el().size(size, size).radius(size / 2.0).fill(color)
}
