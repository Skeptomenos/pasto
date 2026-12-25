//! Line icons on a 24-unit grid, drawn in their element's colour.

use rune::Icon;

macro_rules! icons {
    ($($name:ident = $body:literal;)*) => {$(
        pub static $name: Icon = Icon {
            name: stringify!($name),
            view: 24.0,
            body: concat!(
                r#"<g fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">"#,
                $body,
                "</g>",
            ),
        };
    )*};
}

icons! {
    SEARCH = r#"<circle cx="11" cy="11" r="7"/><path d="M20.5 20.5 16 16"/>"#;
    HISTORY = r#"<path d="M3.5 12a8.5 8.5 0 1 0 2.8-6.3L3.5 8.2"/><path d="M3.5 3.5v4.7h4.7"/><path d="M12 7.5V12l3 2"/>"#;
    PLUS = r#"<path d="M12 5v14M5 12h14"/>"#;
    MINUS = r#"<path d="M5 12h14"/>"#;
    UP = r#"<path d="m7 14 5-5 5 5"/>"#;
    CLOSE = r#"<path d="M6 6l12 12M18 6 6 18"/>"#;
    DOTS = r#"<path stroke-width="2.8" d="M5 12h.01M12 12h.01M19 12h.01"/>"#;
    FILTER = r#"<path d="M4 7h16M7 12h10M10 17h4"/>"#;
    PIN = r#"<path d="M9 3.5h6M10 3.5v6L6.5 14h11L14 9.500v-6M12 14v6.500"/>"#;
    UNPIN = r#"<path d="M9 3.5h6M14 3.500v6l3.500 4.500H12M10 8v1.500L6.500 14H12v6.500M4 4l16 16"/>"#;
    STACK = r#"<path d="m12 3 9 4.700-9 4.700-9-4.700z"/><path d="m3.500 12.200 8.500 4.400 8.500-4.400M3.500 16.500 12 21l8.500-4.500"/>"#;
    TEXT = r#"<path d="M6 3h8l5 5v13H6zM14 3v5h5M9.500 13h6M9.500 17h6"/>"#;
    LINK = r#"<path d="M10 14a4.500 4.500 0 0 0 6.400 0l3-3A4.500 4.500 0 0 0 13 4.600l-1 1"/><path d="M14 10a4.500 4.500 0 0 0-6.400 0l-3 3a4.500 4.500 0 0 0 6.400 6.400l1-1"/>"#;
    IMAGE = r#"<rect x="3" y="4" width="18" height="16" rx="2.500"/><circle cx="8.500" cy="9.500" r="1.500"/><path d="m4 17.500 5-4.500 3.500 3 3.500-4 5 5"/>"#;
    FOLDER = r#"<path d="M3 7a2 2 0 0 1 2-2h4l2.500 2.500H19a2 2 0 0 1 2 2V17a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>"#;
    PALETTE = r#"<path d="M12 3a9 9 0 1 0 0 18c1.500 0 2-1 2-2 0-1.500-1-1.500-1-2.500s.800-1.500 2-1.500h2.500A3.500 3.500 0 0 0 21 11.500C21 6.800 17 3 12 3z"/><path d="M7.500 12h.01M9.500 7.500h.01M14.500 7.500h.01"/>"#;
    CODE = r#"<path d="m8 7-5 5 5 5M16 7l5 5-5 5M13.500 5l-3 14"/>"#;
    FILE = r#"<path d="M6 3h8l5 5v13H6zM14 3v5h5"/>"#;
    COPY = r#"<rect x="8.500" y="8.500" width="12" height="12" rx="2"/><path d="M15.500 5.500v-0a2 2 0 0 0-2-2h-8a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2"/>"#;
    CLIPBOARD = r#"<rect x="5" y="4.500" width="14" height="16.500" rx="2.500"/><path d="M9 4.500V3.500h6v1M9 10h6M9 14h6"/>"#;
    PENCIL = r#"<path d="M4 20l1-4.500L16 4.500l3.500 3.500L8.500 19zM13.500 7l3.500 3.500"/>"#;
    COMPOSE = r#"<path d="M20 13v5.500a2 2 0 0 1-2 2H5.500a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2H11"/><path d="m9.500 14.500.700-3 7.800-7.800 2.300 2.300-7.800 7.800z"/>"#;
    CURSOR = r#"<path d="M8 4c2.500 0 4 1 4 3v10c0 2-1.500 3-4 3M16 4c-2.500 0-4 1-4 3M16 20c-2.500 0-4-1-4-3M9.500 12h5"/>"#;
    TRASH = r#"<path d="M4 6.500h16M9 6.500V4h6v2.500M6 6.500l1 14h10l1-14M10 11v5.500M14 11v5.500"/>"#;
    EYE = r#"<path d="M2.500 12C5 7.500 8.300 5.500 12 5.500s7 2 9.500 6.500c-2.500 4.500-5.800 6.500-9.500 6.500S5 16.500 2.500 12z"/><circle cx="12" cy="12" r="2.800"/>"#;
    COMPASS = r#"<circle cx="12" cy="12" r="9"/><path d="m15.500 8.500-2 5-5 2 2-5z"/>"#;
    GEAR = r#"<circle cx="12" cy="12" r="3.200"/><path d="M12 2.800v3M12 18.200v3M2.800 12h3M18.200 12h3M5.500 5.500l2.100 2.100M16.400 16.400l2.100 2.100M18.500 5.500l-2.100 2.100M7.600 16.400l-2.100 2.100"/>"#;
    KEYBOARD = r#"<rect x="2.500" y="6" width="19" height="12.500" rx="2.500"/><path d="M6.500 10h.01M10 10h.01M14 10h.01M17.500 10h.01M8 14.500h8"/>"#;
    SHIELD = r#"<path d="M12 3l7.500 2.800V11c0 5-3 8.500-7.500 10-4.500-1.500-7.500-5-7.500-10V5.800z"/><path d="m9 12 2.200 2.200L15.200 10"/>"#;
    DRIVE = r#"<path d="M3.500 13.500 6 6h12l2.500 7.500"/><rect x="3.500" y="13.500" width="17" height="6" rx="1.500"/><path d="M16.500 16.500h.01"/>"#;
    PLAY = r#"<path fill="currentColor" d="M8 5.500v13l10.500-6.500z"/>"#;
    PAUSE = r#"<path d="M9 6v12M15 6v12"/>"#;
    CALENDAR = r#"<rect x="3.500" y="5" width="17" height="15.500" rx="2.500"/><path d="M3.500 10h17M8 3v4M16 3v4"/>"#;
    APP = r#"<rect x="4" y="4" width="16" height="16" rx="4.500"/><path d="M8.500 12h7M12 8.500v7"/>"#;
    GRID = r#"<rect x="4" y="4" width="6.500" height="6.500" rx="1.500"/><rect x="13.500" y="4" width="6.500" height="6.500" rx="1.500"/><rect x="4" y="13.500" width="6.500" height="6.500" rx="1.500"/><rect x="13.500" y="13.500" width="6.500" height="6.500" rx="1.500"/>"#;
    CHEVRON = r#"<path d="m7 10 5 5 5-5"/>"#;
    DOWN = r#"<path d="m7 10 5 5 5-5"/>"#;
    LEFT = r#"<path d="M19 12H5M11 6l-6 6 6 6"/>"#;
    RIGHT = r#"<path d="M5 12h14M13 6l6 6-6 6"/>"#;
    SWAP = r#"<path d="M8 4v15M4.500 15.500 8 19l3.500-3.500M16 20V5M12.500 8.500 16 5l3.500 3.500"/>"#;
    UNDO = r#"<path d="M8.500 5 4 9.500 8.500 14M4.500 9.500H14a5.500 5.500 0 0 1 0 11h-3"/>"#;
    PLUG = r#"<path d="M9 3v5M15 3v5M6 8h12v3.500a6 6 0 0 1-12 0zM12 17.500V21"/>"#;
    WARNING = r#"<path d="M12 4 2.800 20h18.400zM12 10v4.500M12 17.300h.01"/>"#;
    POWER = r#"<path d="M12 3v8.500M7 6.200a8 8 0 1 0 10 0"/>"#;
}

/// The icon for a card's kind.
pub fn of(kind: crate::model::Kind) -> &'static Icon {
    use crate::model::Kind;
    match kind {
        Kind::Text => &TEXT,
        Kind::Link => &LINK,
        Kind::Image => &IMAGE,
        Kind::File => &FOLDER,
        Kind::Color => &PALETTE,
        Kind::Code => &CODE,
    }
}
