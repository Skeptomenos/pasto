//! The drawer's dialogs: Pinboards, renaming, writing and editing text, clearing the history.

use rune::{Color, El, Key, KeyEvent, ScrollSpec, TextStyle, Tx, col, el, row, text, text_input};

use super::{Dialog, Drawer, menus};
use crate::theme::{FIELD, PINBOARD_COLORS, RED, Theme, dot, hex};

const TITLE: TextStyle = TextStyle::new(14.0, 600.0);
const HINT: TextStyle = TextStyle::new(11.0, 400.0).lh(15.0);

pub fn view(s: &Drawer, dialog: &Dialog, theme: &Theme, layer: &mut Vec<El>) -> El {
    let (width, content) = match dialog {
        Dialog::Rename(id) => (380.0, rename(s, id, theme)),
        Dialog::Edit(_) => (480.0, writing(s, "Edit Clipboard Item", None, theme)),
        Dialog::New => {
            let place = menus::destination(s, theme, layer);
            (480.0, writing(s, "New Text Item", Some(place), theme))
        }
        Dialog::NewBoard(item) => (300.0, board(s, "New Pinboard", item.as_deref(), theme)),
        Dialog::EditBoard(_) => (300.0, board(s, "Edit Pinboard", None, theme)),
        Dialog::Clear => (360.0, clear(theme)),
    };
    let dialog = col()
        .key("dialog")
        .role("dialog")
        .hit()
        .w(width)
        .padding(18.0)
        .gap(14.0)
        .radius(14.0)
        .continuous_corners()
        .fill(theme.dialog())
        .border(1.0, theme.panel_edge)
        .shadow(12.0, 32.0, Color::BLACK.alpha(if theme.dark { 0.55 } else { 0.28 }))
        .modal(true, |s: &mut Drawer| s.dialog = None)
        .on_key_preview(|s: &mut Drawer, event: &KeyEvent, tx: &mut Tx| {
            // Return alone starts a new line in the text editor.
            let save = event.key == Key::Enter && event.mods.cmd && s.dialog != Some(Dialog::Clear);
            if save {
                s.save(tx);
            }
            save
        })
        .child(content);
    col()
        .key("dialog-place")
        .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
        .center()
        .fill(Color::BLACK.alpha(if theme.dark { 0.30 } else { 0.14 }))
        .child(dialog)
        .transition(rune::Transition::opacity())
}

fn heading(title: &str, theme: &Theme) -> El {
    text(title.to_owned()).font(TITLE).color(theme.text)
}

fn buttons(s: &Drawer, save: &str, lead: Option<El>, theme: &Theme) -> El {
    row()
        .w_full()
        .gap(8.0)
        .items_center()
        .children(lead)
        .child(el().grow(1.0))
        .child(theme.button("cancel", "Cancel", |s: &mut Drawer| s.dialog = None))
        .child(
            theme
                .primary("save", save, |s: &mut Drawer, tx: &mut Tx| s.save(tx))
                .default_button()
                .disabled(!s.can_save())
                .opacity(if s.can_save() { 1.0 } else { 0.45 }),
        )
}

fn rename(s: &Drawer, id: &str, theme: &Theme) -> El {
    let kind = s.item(id).map_or("Text", |item| crate::model::Kind::of(item).name());
    let field = theme
        .field("title", &s.form.title, &format!("{kind} (leave empty to reset)"))
        .w_full()
        .autofocus()
        .on_edit(|s: &mut Drawer| &mut s.form.title)
        .on_submit(|s: &mut Drawer, tx: &mut Tx| s.save(tx));
    let clear = (!s.form.title.text.is_empty()).then(|| {
        theme.button("clear-title", "Clear Title", |s: &mut Drawer, tx: &mut Tx| {
            s.form.title = rune::TextEdit::default();
            s.save(tx);
        })
    });
    col()
        .w_full()
        .gap(14.0)
        .child(
            col()
                .w_full()
                .gap(8.0)
                .child(heading("Rename Clipboard Item", theme))
                .child(field)
                .child(
                    text("Shown in the card's header. Search finds it too.")
                        .font(HINT)
                        .color(theme.muted)
                        .w_full()
                        .wrap(),
                ),
        )
        .child(buttons(s, "Save", clear, theme))
}

fn writing(s: &Drawer, title: &str, place: Option<El>, theme: &Theme) -> El {
    let length = s.form.text.text.chars().count();
    let lines = s.form.text.text.split('\n').count();
    let plural = |n: usize, one: &str| format!("{n} {one}{}", if n == 1 { "" } else { "s" });
    let count = format!("{} · {}", plural(length, "character"), plural(lines, "line"));
    let editor = text_input(&s.form.text, TextStyle::new(12.5, 400.0).mono().lh(18.0))
        .key("text")
        .label("Text")
        .color(theme.text)
        .w_full()
        .autofocus()
        .return_inserts_newline(true)
        .on_edit(|s: &mut Drawer| &mut s.form.text);
    let page = col()
        .key("text-page")
        .scroll(ScrollSpec::default())
        .w_full()
        .h(180.0)
        .padding(9.0)
        .radius(8.0)
        .fill(theme.field_fill())
        .border(1.0, theme.line)
        .child(editor.min_h(160.0));
    col()
        .w_full()
        .gap(12.0)
        .child(heading(title, theme))
        .child(
            row()
                .w_full()
                .gap(10.0)
                .items_center()
                .child(
                    theme
                        .field("title", &s.form.title, "Title (optional)")
                        .grow(1.0)
                        .on_edit(|s: &mut Drawer| &mut s.form.title)
                        .on_submit(|s: &mut Drawer, tx: &mut Tx| s.save(tx)),
                )
                .children(place),
        )
        .child(page)
        .child(buttons(
            s,
            if s.dialog == Some(Dialog::New) { "Create" } else { "Save" },
            Some(text(count).font(HINT).color(theme.muted)),
            theme,
        ))
}

fn board(s: &Drawer, title: &str, item: Option<&str>, theme: &Theme) -> El {
    let saves = item.and_then(|id| s.item(id)).map(|item| {
        // The daemon marks line breaks with an arrow; the first line is enough here.
        let line = item.preview.split(['\n', '↵']).next().unwrap_or_default().trim();
        text(format!("For “{line}”")).font(HINT).color(theme.muted).truncate().max_w_full()
    });
    let swatch = |(name, color): &(&'static str, &'static str)| {
        let chosen = s.form.color.eq_ignore_ascii_case(color);
        let (color, value) = (hex(color), *color);
        let ring = el().size(28.0, 28.0).radius(14.0).center();
        let ring = if chosen { ring.border(2.0, color) } else { ring };
        ring.key(format!("color-{name}"))
            .role("radio")
            .checked(chosen)
            .label(*name)
            .help(*name)
            .hit()
            .child(dot(color, 20.0))
            .on_press(move |s: &mut Drawer| s.form.color = value.into())
    };
    let swatches = |colors: &[(&'static str, &'static str)]| {
        row().w_full().justify_center().gap(10.0).children(colors.iter().map(swatch))
    };
    col()
        .w_full()
        .gap(14.0)
        .child(col().w_full().gap(4.0).child(heading(title, theme)).children(saves))
        .child(
            row().w_full().gap(8.0).items_center().child(dot(hex(&s.form.color), 11.0)).child(
                theme
                    .field("title", &s.form.title, "Pinboard Name")
                    .grow(1.0)
                    .autofocus()
                    .on_edit(|s: &mut Drawer| &mut s.form.title)
                    .on_submit(|s: &mut Drawer, tx: &mut Tx| s.save(tx)),
            ),
        )
        .child(
            col()
                .w_full()
                .gap(8.0)
                .child(swatches(&PINBOARD_COLORS[..5]))
                .child(swatches(&PINBOARD_COLORS[5..])),
        )
        .child(buttons(s, if title.starts_with("New") { "Create" } else { "Save" }, None, theme))
}

fn clear(theme: &Theme) -> El {
    let detail = "Items on a Pinboard are kept unless you delete everything. This can't be undone.";
    let danger = |key: &str, label: &str, everything: bool| {
        theme
            .button(key, label, move |s: &mut Drawer, tx: &mut Tx| {
                s.clear_history(everything, tx);
            })
            .fill(RED.alpha(if theme.dark { 0.24 } else { 0.14 }))
            .hover_fill(RED.alpha(0.34))
    };
    col()
        .w_full()
        .gap(16.0)
        .child(
            col()
                .w_full()
                .gap(6.0)
                .child(heading("Clear Clipboard History?", theme))
                .child(text(detail).font(FIELD.lh(18.0)).color(theme.muted).w_full().wrap()),
        )
        .child(
            row()
                .w_full()
                .gap(8.0)
                .child(danger("clear-everything", "Delete Everything", true))
                .child(el().grow(1.0))
                .child(
                    theme.button("cancel", "Cancel", |s: &mut Drawer| s.dialog = None).autofocus(),
                )
                .child(danger("clear-unpinned", "Clear Unpinned", false)),
        )
}
