//! What the views need to know about an item, and how Power Search filters the history.

use rune::{Color, LocalTime};

use crate::codec::parse_iso8601;
use crate::wire::{Item, Pinboard};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Text,
    Link,
    Image,
    File,
    Color,
    Code,
}

impl Kind {
    pub const ALL: [Self; 6] =
        [Self::Text, Self::Link, Self::Image, Self::File, Self::Color, Self::Code];

    /// Kinds added by a newer daemon show as text.
    pub fn of(item: &Item) -> Self {
        Self::ALL.into_iter().find(|k| k.wire_name() == item.kind).unwrap_or(Self::Text)
    }

    pub fn wire_name(self) -> &'static str {
        match self {
            Self::Text => "text",
            Self::Link => "link",
            Self::Image => "image",
            Self::File => "file",
            Self::Color => "color",
            Self::Code => "code",
        }
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::Text => "Text",
            Self::Link => "Link",
            Self::Image => "Image",
            Self::File => "File",
            Self::Color => "Color",
            Self::Code => "Code",
        }
    }

    fn header_color(self) -> &'static str {
        match self {
            Self::Text => "#EEB516",
            Self::Link => "#0A84FF",
            Self::Image => "#F23B3B",
            Self::File => "#007AFF",
            Self::Color => "#5856D6",
            Self::Code => "#282A36",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum When {
    Today,
    Yesterday,
    Week,
    Month,
}

impl When {
    pub const ALL: [Self; 4] = [Self::Today, Self::Yesterday, Self::Week, Self::Month];

    pub fn name(self) -> &'static str {
        match self {
            Self::Today => "Today",
            Self::Yesterday => "Yesterday",
            Self::Week => "Last week",
            Self::Month => "Last month",
        }
    }

    fn matches(self, then: i64, now: i64, zone: &impl Fn(i64) -> LocalTime) -> bool {
        let day = |epoch: i64| {
            let local = zone(epoch * 1000);
            (epoch + i64::from(local.offset)).div_euclid(86_400)
        };
        match self {
            Self::Today => day(then) == day(now),
            Self::Yesterday => day(then) == day(now) - 1,
            Self::Week => then >= now - 7 * 86_400,
            Self::Month => then >= now - 30 * 86_400,
        }
    }
}

/// The filter chips and query of Power Search.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Filter {
    pub query: String,
    pub pinned: bool,
    pub kind: Option<Kind>,
    /// A source app's name.
    pub app: Option<String>,
    pub when: Option<When>,
}

impl Filter {
    pub fn has_chips(&self) -> bool {
        self.pinned || self.kind.is_some() || self.app.is_some() || self.when.is_some()
    }

    pub fn is_active(&self) -> bool {
        !self.query.trim().is_empty() || self.has_chips()
    }

    /// The indices of the items to show, in history order.
    pub fn apply(&self, items: &[Item], board: Option<&str>, now: i64) -> Vec<usize> {
        let query = fold(self.query.trim());
        let matches = |item: &Item| {
            board.is_none_or(|board| item.pinboards.iter().any(|name| name == board))
                && (!self.pinned || item.is_pinned)
                && self.kind.is_none_or(|kind| Kind::of(item) == kind)
                && self.app.as_ref().is_none_or(|app| item.source_app_name.as_ref() == Some(app))
                && self.when.is_none_or(|when| {
                    parse_iso8601(&item.created_at)
                        .is_some_and(|then| when.matches(then, now, &LocalTime::at))
                })
                && (query.is_empty() || searchable(item).any(|text| fold(text).contains(&query)))
        };
        items.iter().enumerate().filter(|(_, item)| matches(item)).map(|(i, _)| i).collect()
    }
}

/// The same fields as the Swift app's search predicate.
fn searchable(item: &Item) -> impl Iterator<Item = &str> {
    [
        &item.text_content,
        &item.custom_title,
        &item.link_title,
        &item.detected_url,
        &item.source_app_name,
        &item.ocr_text,
    ]
    .into_iter()
    .filter_map(Option::as_deref)
    .chain(item.file_paths.iter().flatten().map(String::as_str))
}

/// Lowercase without common Latin accents, so "cafe" finds "Café".
fn fold(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    text.chars().flat_map(char::to_lowercase).map(unaccented).collect()
}

fn unaccented(c: char) -> char {
    match c {
        'à'..='å' | 'ā' | 'ă' | 'ą' => 'a',
        'ç' | 'ć' | 'č' => 'c',
        'è'..='ë' | 'ē' | 'ė' | 'ę' | 'ě' => 'e',
        'ì'..='ï' | 'ī' | 'į' => 'i',
        'ñ' | 'ń' | 'ň' => 'n',
        'ò'..='ö' | 'ō' | 'ő' => 'o',
        'ù'..='ü' | 'ū' | 'ů' | 'ű' => 'u',
        'ý' | 'ÿ' => 'y',
        'š' | 'ś' => 's',
        'ž' | 'ź' | 'ż' => 'z',
        c => c,
    }
}

/// Byte ranges of `text` that match `query` without regard to case, for highlighting.
pub fn matches_in(text: &str, query: &str) -> Vec<std::ops::Range<usize>> {
    let query: Vec<char> = fold(query.trim()).chars().collect();
    let chars: Vec<(usize, char)> = text
        .char_indices()
        .map(|(at, c)| (at, unaccented(c.to_lowercase().next().unwrap_or(c))))
        .collect();
    let mut found = Vec::new();
    let mut at = 0;
    while !query.is_empty() && at + query.len() <= chars.len() {
        let here = &chars[at..at + query.len()];
        if here.iter().map(|(_, c)| c).eq(&query) {
            let end = chars.get(at + query.len()).map_or(text.len(), |(end, _)| *end);
            found.push(here[0].0..end);
            at += query.len();
        } else {
            at += 1;
        }
    }
    found
}

/// Source apps in the history, for the filter menu.
pub fn source_apps(items: &[Item]) -> Vec<String> {
    let mut apps: Vec<String> =
        items.iter().filter_map(|item| item.source_app_name.clone()).collect();
    apps.sort_by_key(|name| name.to_lowercase());
    apps.dedup();
    apps
}

impl Item {
    pub fn header_title(&self) -> &str {
        self.custom_title.as_deref().unwrap_or(Kind::of(self).name())
    }

    /// The source app's colour, else its first Pinboard's, else its kind's.
    pub fn header_color(&self, boards: &[Pinboard]) -> Color {
        let board = || boards.iter().find(|board| self.pinboards.first() == Some(&board.name));
        self.source_app_color_hex
            .as_deref()
            .and_then(rune::hex)
            .or_else(|| board().and_then(|board| rune::hex(&board.color_hex)))
            .or_else(|| rune::hex(Kind::of(self).header_color()))
            .unwrap_or(Color::BLACK)
    }

    pub fn is_text(&self) -> bool {
        self.text_content.is_some()
    }

    pub fn url(&self) -> Option<&str> {
        self.detected_url.as_deref().filter(|url| {
            let url = url.to_ascii_lowercase();
            url.starts_with("http://") || url.starts_with("https://")
        })
    }

    /// `bluebottlecoffee.com/us/eng/cafes` for a link.
    pub fn url_display(&self) -> Option<&str> {
        let rest = self.url()?.split_once("://")?.1;
        let rest = rest.strip_prefix("www.").unwrap_or(rest);
        Some(rest.split(['?', '#']).next().unwrap_or(rest).trim_end_matches('/'))
    }

    pub fn dimensions(&self) -> Option<String> {
        let (width, height) = (self.image_width?, self.image_height?);
        (width > 0 && height > 0).then(|| format!("{width} × {height}"))
    }

    /// `9 lines · 149 chars` for code, `181 characters` otherwise.
    pub fn length_label(&self) -> String {
        let count = self.character_count;
        let lines = self.text_content.as_deref().map_or(1, |text| text.split('\n').count());
        match (Kind::of(self), lines, count) {
            (Kind::Code, 2.., _) => format!("{lines} lines · {count} chars"),
            (_, _, 1) => "1 character".into(),
            _ => format!("{count} characters"),
        }
    }

    /// A file card's name and where it is.
    pub fn file_labels(&self) -> (String, String) {
        let paths = self.file_paths.as_deref().unwrap_or_default();
        let name = |path: &str| path.rsplit('/').next().unwrap_or(path).to_owned();
        match paths {
            [] => ("File".into(), String::new()),
            [path] => {
                let parent = path.rsplit_once('/').map_or("", |(parent, _)| parent);
                (name(path), home_relative(if parent.is_empty() { "/" } else { parent }))
            }
            many => {
                let names: Vec<String> = many.iter().take(3).map(|path| name(path)).collect();
                (format!("{} files", many.len()), names.join(", "))
            }
        }
    }
}

pub fn home_relative(path: &str) -> String {
    let home = std::env::var("HOME").unwrap_or_default();
    match path.strip_prefix(&home) {
        Some(rest) if !home.is_empty() && (rest.is_empty() || rest.starts_with('/')) => {
            format!("~{rest}")
        }
        _ => path.into(),
    }
}

/// "just now", "3 minutes ago", or "now", "3m" when compact.
pub fn age(created_at: &str, now: i64, compact: bool) -> String {
    let Some(then) = parse_iso8601(created_at) else { return String::new() };
    let seconds = (now - then).max(0);
    let units =
        [(604_800, "week", "w"), (86_400, "day", "d"), (3600, "hour", "h"), (60, "minute", "m")];
    let unit = units.into_iter().find(|(length, ..)| seconds >= *length);
    match (unit, compact) {
        (None, true) => "now".into(),
        (None, false) => "just now".into(),
        (Some((length, _, short)), true) => format!("{}{short}", seconds / length),
        (Some((length, name, _)), false) => {
            let count = seconds / length;
            format!("{count} {name}{} ago", if count == 1 { "" } else { "s" })
        }
    }
}

/// "3 Jul 2026 at 09:41".
pub fn date_label(created_at: &str, zone: impl Fn(i64) -> LocalTime) -> String {
    const MONTHS: [&str; 12] =
        ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    let Some(then) = parse_iso8601(created_at) else { return String::new() };
    let LocalTime { year, month, day, hour, minute, .. } = zone(then * 1000);
    format!("{day} {} {year} at {hour:02}:{minute:02}", MONTHS[month as usize - 1])
}

pub fn byte_size(bytes: i64) -> String {
    match bytes.max(0) {
        bytes @ 0..1000 => format!("{bytes} bytes"),
        bytes @ 1000..1_000_000 => format!("{} KB", (bytes + 500) / 1000),
        bytes => format!("{:.1} MB", bytes as f64 / 1e6),
    }
}

/// Whether white text reads better than black on `color` (the Swift app's threshold).
pub fn prefers_light_text(color: Color) -> bool {
    color.luminance() < 0.48
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fake::{Fake, NOW};

    fn shown(filter: Filter, board: Option<&str>) -> Vec<usize> {
        filter.apply(&Fake::sample().items, board, NOW)
    }

    #[test]
    fn filters_combine() {
        assert_eq!(shown(Filter::default(), Some("Important Notes")), [1, 4]);
        let links = Filter { kind: Some(Kind::Link), ..Filter::default() };
        assert_eq!(shown(links.clone(), None), [0, 8]);
        assert_eq!(shown(Filter { app: Some("Firefox".into()), ..links.clone() }, None), [8]);
        assert_eq!(shown(Filter { pinned: true, ..links }, None), [0]);
    }

    #[test]
    fn search_covers_text_in_images_and_file_names() {
        let find = |query: &str| shown(Filter { query: query.into(), ..Filter::default() }, None);
        assert_eq!(find("sunrise"), [2]);
        assert_eq!(find("BUDGET.ods"), [10]);
        assert_eq!(find(" work email "), [6]);
        assert_eq!(find("no such thing"), [0; 0]);
    }

    #[test]
    fn dates_follow_the_local_calendar() {
        let zone = |ms| LocalTime::at_offset(ms, 2 * 3600);
        // 23:30 UTC on 2 July is already 3 July two hours east.
        let late = NOW - (10 * 3600 + 11 * 60);
        assert!(When::Today.matches(late, NOW, &zone));
        assert!(When::Yesterday.matches(late, NOW, &|ms| LocalTime::at_offset(ms, 0)));
        assert!(!When::Week.matches(NOW - 8 * 86_400, NOW, &zone));
    }

    #[test]
    fn highlights_ignore_case_and_accents() {
        assert_eq!(matches_in("Café cafe", "cafe"), [0..5, 6..10]);
        assert_eq!(matches_in("aaaa", "aa"), [0..2, 2..4]);
        assert!(matches_in("text", " ").is_empty());
    }

    #[test]
    fn labels_match_the_swift_app() {
        let items = Fake::sample().items;
        assert_eq!(items[0].url_display(), Some("bluebottlecoffee.com/us/eng/cafes"));
        assert_eq!(
            items[3].length_label(),
            format!("9 lines · {} chars", items[3].character_count)
        );
        assert_eq!(items[2].dimensions().as_deref(), Some("2400 × 1800"));
        assert_eq!(items[5].file_labels().0, "Quarterly plan.pdf");
        assert_eq!(items[10].file_labels().0, "3 files");
        let age = |seconds, compact| age(&crate::codec::iso8601(NOW - seconds), NOW, compact);
        assert_eq!(age(20, false), "just now");
        assert_eq!(age(60, false), "1 minute ago");
        assert_eq!(age(7200, false), "2 hours ago");
        assert_eq!(age(4 * 86_400, true), "4d");
        let utc = |ms| LocalTime::at_offset(ms, 0);
        assert_eq!(date_label("2026-07-03T09:41:00Z", utc), "3 Jul 2026 at 09:41");
        assert_eq!(byte_size(248_320), "248 KB");
    }

    #[test]
    fn header_colour_falls_back_from_app_to_pinboard_to_kind() {
        let fake = Fake::sample();
        let mut item = fake.items[0].clone();
        let hex = |hex| rune::hex(hex).unwrap();
        assert_eq!(item.header_color(&fake.boards), hex("#34C759"));
        item.source_app_color_hex = None;
        assert_eq!(item.header_color(&fake.boards), hex("#FF453A"));
        item.pinboards.clear();
        assert_eq!(item.header_color(&fake.boards), hex("#0A84FF"));
        assert!(prefers_light_text(hex("#5856D6")));
        assert!(!prefers_light_text(hex("#FFE08A")));
    }
}
