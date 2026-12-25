//! An in-memory stand-in for the daemon, for scenes and tests. Not compiled into releases.
//! Messages and errors follow `PastoCommandExecutor.swift`.

use std::collections::HashMap;

use crate::codec;
use crate::wire::{Event, Item, Pinboard, Request, Response, Settings, Stack, Status, WireColor};

/// Friday 3 July 2026, 09:41 UTC: "now" in every scene.
pub const NOW: i64 = 1_783_071_660;

static PHOTO: &[u8] = include_bytes!("../assets/sample/photo.png");
static MAP: &[u8] = include_bytes!("../assets/sample/map.png");

const NOTE: &str = "Friday Product Design Sync\n\nKeep everything you copy organized across \
Pinboards. Use Power Search (Ctrl+F) to filter by Link, Image, Code, or Source App, and press \
Space for Quick Look.";

const CODE: &str = "@MainActor\nstruct PasteDrawer: View {\n  @State var board: Pinboard?\n\n  \
var body: some View {\n    CardCarouselView()\n      .padding(.bottom, 12)\n  }\n}";

#[derive(Default)]
pub struct Fake {
    pub items: Vec<Item>,
    pub boards: Vec<Pinboard>,
    pub stack: Vec<Item>,
    pub stack_active: bool,
    /// macOS lets the daemon press Cmd+V.
    pub trusted: bool,
    popped: Vec<Item>,
    pub settings: Settings,
    pictures: HashMap<String, &'static [u8]>,
    events: Vec<Event>,
    next_id: u32,
    /// Every command received, in order, for tests to check.
    pub log: Vec<Request>,
}

fn id(n: u32) -> String {
    format!("{:08x}-0000-4000-8000-{n:012x}", 0x46f2_0600_u32.wrapping_add(n * 0x0101_0101))
}

/// A made-up icon for a sample app, as an SVG: a white tile with a shape on it.
pub fn app_icon(app: &str) -> String {
    const COLORS: [&str; 6] = ["#34C759", "#FF9F0A", "#0A84FF", "#BF5AF2", "#FF453A", "#00C7BE"];
    const SHAPES: [&str; 4] = [
        r#"<circle cx="32" cy="32" r="15"/>"#,
        r#"<path d="M32 14 50 32 32 50 14 32z"/>"#,
        r#"<path d="M17 20h30v6H17zm0 9h30v6H17zm0 9h20v6H17z"/>"#,
        r#"<path d="M32 16 49 46H15z"/>"#,
    ];
    let sum: usize = app.bytes().map(usize::from).sum();
    let (color, shape) = (COLORS[sum % COLORS.len()], SHAPES[sum % SHAPES.len()]);
    format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><rect x="4" y="4" width="56" height="56" rx="13" fill="#FFF" stroke="#000" stroke-opacity=".12"/><g fill="{color}">{shape}</g></svg>"##
    )
}

pub fn default_settings() -> Settings {
    Settings {
        launch_at_login: Some(false),
        check_for_updates_automatically: Some(true),
        paste_automatically: Some(true),
        plain_text_mode: Some(false),
        is_paused: Some(false),
        has_completed_onboarding: Some(true),
        use_transparent_background: Some(true),
        compact_mode: Some(false),
        drawer_height: Some(306),
        show_during_screen_sharing: Some(true),
        sound_effects_enabled: Some(false),
        cycle_pinboards_on_repeat_shortcut: Some(false),
        menu_bar_click_opens_popover_list: Some(false),
        plain_text_paste_shortcut_enabled: Some(false),
        mcp_http_server_enabled: Some(true),
        mcp_http_port: Some(19845),
        mcp_http_allow_remote: Some(false),
        capture_text: Some(true),
        capture_images: Some(true),
        capture_files: Some(true),
        history_limit: Some(500),
        sort_order: Some("Recently Used".into()),
        auto_delete_interval: Some("never".into()),
        ignored_apps: Some(vec![]),
        ignore_remote_clipboard: Some(true),
        ignore_password_managers: Some(true),
        link_previews_enabled: Some(true),
        shortcuts: Some(vec![]),
    }
}

fn ok(message: impl Into<String>) -> Response {
    Response { ok: true, message: Some(message.into()), ..Response::default() }
}

fn first_target(request: &Request) -> &str {
    request.targets.as_deref().and_then(<[_]>::first).map_or("", String::as_str)
}

impl Fake {
    pub fn empty() -> Self {
        Self { settings: default_settings(), ..Self::default() }
    }

    /// The history shown in the README images, then enough more to scroll.
    pub fn sample() -> Self {
        let mut fake = Self::empty();
        for (name, color) in [
            ("Useful Links", "#FF453A"),
            ("Important Notes", "#FFD60A"),
            ("Email Templates", "#30D158"),
            ("Code Snippets", "#0A84FF"),
        ] {
            fake.create_board(name, color);
        }
        let link = fake.add("link", "https://bluebottlecoffee.com/us/eng/cafes", "Messages", 0);
        link.source_app_color_hex = Some("#34C759".into());
        link.detected_url = link.text_content.clone();
        link.link_title = Some("Blue Bottle Coffee — San Francisco".into());
        link.preview = "Blue Bottle Coffee — San Francisco".into();
        link.pinboards = vec!["Useful Links".into()];
        let link = link.id.clone();
        fake.pictures.insert(link, MAP);

        let note = fake.add("text", NOTE, "Notes", 0);
        note.source_app_color_hex = Some("#EEB516".into());
        note.pinboards = vec!["Important Notes".into(), "Email Templates".into()];

        let photo = fake.add("image", "", "Photos", 0);
        photo.source_app_color_hex = Some("#F23B3B".into());
        photo.image_width = Some(2400);
        photo.image_height = Some(1800);
        photo.total_size_bytes = 1_843_200;
        photo.preview = "Image (2400 × 1800)".into();
        photo.ocr_text = Some("Sunrise over the ridge\nFriday, 06:12".into());
        let photo = photo.id.clone();
        fake.pictures.insert(photo, PHOTO);

        let code = fake.add("code", CODE, "Xcode", 0);
        code.source_app_color_hex = Some("#147EFB".into());
        code.pinboards = vec!["Code Snippets".into()];

        let color = fake.add("color", "#5856D6", "Safari", 0);
        color.source_app_color_hex = Some("#5856D6".into());
        color.color = Some(WireColor {
            hex: "#5856D6".into(),
            rgb: "rgb(88, 86, 214)".into(),
            hsl: "hsl(241, 61%, 59%)".into(),
        });
        color.pinboards = vec!["Important Notes".into()];

        let file = fake.add("file", "", "Files", 0);
        file.source_app_color_hex = Some("#007AFF".into());
        file.file_paths = Some(vec!["/home/sam/Documents/Quarterly plan.pdf".into()]);
        file.preview = "Quarterly plan.pdf".into();
        file.total_size_bytes = 248_320;

        let title = fake.add("text", "sam@example.com", "Mail", 11);
        title.custom_title = Some("Work email".into());
        let shell =
            "git switch -c feature/drawer\ncargo test --workspace && git push -u origin HEAD";
        fake.add("code", shell, "Terminal", 47);
        fake.add("link", "https://doc.rust-lang.org/book/ch04-01-ownership.html", "Firefox", 65)
            .detected_url = Some("https://doc.rust-lang.org/book/ch04-01-ownership.html".into());
        let bright = fake.add("color", "#FFE08A", "Figma", 180);
        bright.color = Some(WireColor {
            hex: "#FFE08A".into(),
            rgb: "rgb(255, 224, 138)".into(),
            hsl: "hsl(44, 100%, 77%)".into(),
        });
        let several = fake.add("file", "", "Files", 60 * 26);
        several.file_paths = Some(
            ["cover.svg", "notes.md", "budget.ods"].map(|n| format!("/home/sam/Desk/{n}")).into(),
        );
        several.preview = "3 files".into();
        for n in 1..=14 {
            let text = format!("Meeting note {n}: agree on the next step and who owns it.");
            fake.add("text", &text, "Notes", 60 * 24 * (2 + n));
        }
        fake.renumber();
        fake
    }

    /// Adds to the end; `age` is minutes before [`NOW`].
    fn add(&mut self, kind: &str, text: &str, app: &str, age: i64) -> &mut Item {
        self.next_id += 1;
        let id = id(self.next_id);
        let has_text = !text.is_empty();
        self.items.push(Item {
            index: self.items.len() as i64 + 1,
            short_id: id[..8].into(),
            id,
            kind: kind.into(),
            content_type: if has_text { "text" } else { kind }.into(),
            created_at: codec::iso8601(NOW - age * 60),
            preview: text.replace('\n', " ↵ ").chars().take(96).collect(),
            text_content: has_text.then(|| text.into()),
            character_count: text.chars().count() as i64,
            total_size_bytes: text.len() as i64,
            source_app_name: Some(app.into()),
            source_app_bundle_id: Some(format!("sample.{app}")),
            formats: Some(vec![
                match kind {
                    "image" => "PNG",
                    "file" => "FILE",
                    _ => "TXT",
                }
                .into(),
            ]),
            ..Item::default()
        });
        self.items.last_mut().unwrap()
    }

    fn create_board(&mut self, name: &str, color: &str) -> Pinboard {
        self.next_id += 1;
        let id = id(self.next_id);
        self.boards.push(Pinboard {
            short_id: id[..8].into(),
            id,
            name: name.into(),
            color_hex: color.into(),
            ..Pinboard::default()
        });
        self.renumber();
        self.boards.last().unwrap().clone()
    }

    fn renumber(&mut self) {
        for (i, item) in self.items.iter_mut().enumerate() {
            item.index = i as i64 + 1;
            item.is_pinned = !item.pinboards.is_empty();
        }
        for (i, board) in self.boards.iter_mut().enumerate() {
            board.index = i as i64 + 1;
            board.sort_order = i as i64;
            board.item_count =
                self.items.iter().filter(|item| item.pinboards.contains(&board.name)).count()
                    as i64;
        }
    }

    fn find(&self, id: &str) -> Result<usize, String> {
        let missing = || format!("No clipboard item matching '{id}'");
        self.items.iter().position(|item| item.id == id).ok_or_else(missing)
    }

    fn find_board(&self, reference: &str) -> Result<usize, String> {
        self.boards
            .iter()
            .position(|b| b.id == reference || b.name.eq_ignore_ascii_case(reference))
            .ok_or_else(|| format!("Pinboard '{reference}' not found"))
    }

    fn stack_response(&self, message: &str) -> Response {
        let stack = Stack { is_active: self.stack_active, items: self.stack.clone() };
        Response { stack: Some(stack), ..ok(message) }
    }

    /// Runs `request` and returns its reply with the events it raised.
    pub fn execute(&mut self, request: &Request) -> (Response, Vec<Event>) {
        self.log.push(request.clone());
        let response = self
            .run(request)
            .unwrap_or_else(|error| Response { error: Some(error), ..Response::default() });
        self.renumber();
        (response, std::mem::take(&mut self.events))
    }

    fn item_changed(&mut self, at: usize, message: &str) -> Response {
        self.events.push(Event::Items);
        self.renumber();
        Response { item: Some(self.items[at].clone()), ..ok(message) }
    }

    fn run(&mut self, request: &Request) -> Result<Response, String> {
        let target = first_target(request).to_owned();
        let board = request.pinboard.clone().unwrap_or_default();
        let named = || {
            let name = request.title.as_deref().unwrap_or_default().trim();
            if name.is_empty() { Err("Pinboard name cannot be empty") } else { Ok(name.to_owned()) }
        };
        Ok(match request.command.as_str() {
            "list" => Response { items: Some(self.items.clone()), ..ok("") },
            "status" => Response {
                status: Some(Status {
                    app_running: true,
                    accessibility_trusted: self.trusted,
                    item_count: self.items.len() as i64,
                    pinned_count: self.items.iter().filter(|i| i.is_pinned).count() as i64,
                    pinboard_count: self.boards.len() as i64,
                    store_path: "/home/sam/.local/share/pasto/pasto.sqlite".into(),
                    socket_path: "/run/user/1000/pasto/pasto.sock".into(),
                    mcp_http_endpoint: Some("http://127.0.0.1:19845/mcp".into()),
                    ..Status::default()
                }),
                ..ok("")
            },
            "get" | "thumbnail" => {
                let item = self.items[self.find(&target)?].clone();
                let picture = self.pictures.get(&target).map(|bytes| codec::to_base64(bytes));
                if picture.is_none() && request.command == "thumbnail" {
                    return Err("No thumbnail for this item".into());
                }
                Response { item: Some(item), raw_image_base64: picture, ..ok("") }
            }
            "copy" | "paste" => {
                let at = self.find(&target)?;
                let item = self.items.remove(at);
                self.items.insert(0, item);
                let verb = if request.command == "copy" { "Copied" } else { "Pasted" };
                self.item_changed(0, &format!("{verb} item"))
            }
            "pin" | "unpin" => {
                let at = self.find(&target)?;
                let boards = &mut self.items[at].pinboards;
                if board.is_empty() {
                    match (request.command.as_str(), self.boards.first()) {
                        ("pin", Some(first)) if boards.is_empty() => {
                            boards.push(first.name.clone())
                        }
                        ("pin", _) => {}
                        _ => boards.clear(),
                    }
                } else {
                    let name = self.boards[self.find_board(&board)?].name.clone();
                    let boards = &mut self.items[at].pinboards;
                    boards.retain(|b| *b != name);
                    if request.command == "pin" {
                        boards.push(name);
                    }
                }
                self.events.push(Event::Pinboards);
                self.item_changed(at, "Updated pins")
            }
            "rename" => {
                let at = self.find(&target)?;
                let title = request.title.clone().filter(|_| request.clear_title != Some(true));
                self.items[at].custom_title = title;
                self.item_changed(at, "Renamed item")
            }
            "editText" => {
                let at = self.find(&target)?;
                let text = request.text.clone().unwrap_or_default();
                let item = &mut self.items[at];
                item.character_count = text.chars().count() as i64;
                item.preview = text.replace('\n', " ↵ ");
                item.text_content = Some(text);
                self.item_changed(at, "Edited item")
            }
            "delete" => {
                let targets = request.targets.clone().unwrap_or_default();
                self.items.retain(|item| !targets.contains(&item.id));
                self.events.push(Event::Items);
                ok(format!("Deleted {} item(s)", targets.len()))
            }
            "clear" => {
                let everything = request.include_pinned == Some(true);
                self.items.retain(|item| item.is_pinned && !everything);
                self.events.push(Event::Items);
                ok("Cleared clipboard history")
            }
            "addText" => {
                let text = request.text.clone().filter(|t| !t.is_empty());
                let text = text.ok_or("Cannot add empty text")?;
                let title = request.title.clone();
                let pinboards = if board.is_empty() {
                    vec![]
                } else {
                    vec![self.boards[self.find_board(&board)?].name.clone()]
                };
                let item = self.add("text", &text, "Pasto", 0);
                item.custom_title = title;
                item.pinboards = pinboards;
                let item = self.items.pop().unwrap();
                self.items.insert(0, item);
                self.item_changed(0, "Added text item")
            }
            "pinboardsList" => Response { pinboards: Some(self.boards.clone()), ..ok("") },
            "pinboardCreate" => {
                let color = request.color.clone().unwrap_or_else(|| "#0A84FF".into());
                let board = self.create_board(&named()?, &color);
                self.events.push(Event::Pinboards);
                Response { pinboard: Some(board), ..ok("Created Pinboard") }
            }
            "pinboardRename" => {
                let (at, name) = (self.find_board(&board)?, named()?);
                let old = std::mem::replace(&mut self.boards[at].name, name.clone());
                for board in self.items.iter_mut().flat_map(|item| &mut item.pinboards) {
                    if *board == old {
                        *board = name.clone();
                    }
                }
                self.events.extend([Event::Pinboards, Event::Items]);
                Response { pinboard: Some(self.boards[at].clone()), ..ok("Renamed Pinboard") }
            }
            "pinboardColor" => {
                let at = self.find_board(&board)?;
                self.boards[at].color_hex = request.color.clone().unwrap_or_default();
                self.events.push(Event::Pinboards);
                Response { pinboard: Some(self.boards[at].clone()), ..ok("Updated Pinboard") }
            }
            "pinboardDelete" => {
                let board = self.boards.remove(self.find_board(&board)?);
                for item in &mut self.items {
                    item.pinboards.retain(|name| *name != board.name);
                }
                self.events.extend([Event::Pinboards, Event::Items]);
                ok(format!("Deleted Pinboard '{}'", board.name))
            }
            "pinboardMove" => {
                let board = self.boards.remove(self.find_board(&board)?);
                let to = (request.position.unwrap_or(1).max(1) as usize - 1).min(self.boards.len());
                self.boards.insert(to, board);
                self.events.push(Event::Pinboards);
                self.renumber();
                Response { pinboards: Some(self.boards.clone()), ..ok("Moved Pinboard") }
            }
            "settingsGet" => Response { settings: Some(self.settings.clone()), ..ok("") },
            "settingsSet" => {
                self.settings.merge(request.settings.clone().unwrap_or_default());
                self.events.push(Event::Settings);
                Response { settings: Some(self.settings.clone()), ..ok("") }
            }
            command if command.starts_with("stack") => self.run_stack(command, request)?,
            other => return Err(format!("Unknown command '{other}'")),
        })
    }

    fn run_stack(&mut self, command: &str, request: &Request) -> Result<Response, String> {
        let target = first_target(request);
        let in_stack = |stack: &[Item]| {
            stack
                .iter()
                .position(|item| item.id == target)
                .ok_or("That item isn't in the Paste Stack")
        };
        if command != "stackStatus" {
            self.events.push(Event::Stack);
        }
        let message = match command {
            "stackStatus" => "",
            "stackPush" => {
                for id in request.targets.iter().flatten() {
                    let item = self.items[self.find(id)?].clone();
                    self.stack.push(item);
                }
                self.stack_active = true;
                "Queued items onto Paste Stack"
            }
            "stackPop" => {
                if self.stack.is_empty() {
                    return Err("Paste Stack is empty".into());
                }
                self.popped.push(self.stack.remove(0));
                "Popped item from Paste Stack"
            }
            "stackPasteAll" => {
                if self.stack.is_empty() {
                    return Err("Paste Stack is empty".into());
                }
                self.stack.clear();
                "Joined Paste Stack items"
            }
            "stackUndo" => {
                let item = self.popped.pop().ok_or("Nothing to undo in Paste Stack")?;
                self.stack.insert(0, item);
                "Restored last Paste Stack item"
            }
            "stackClear" => {
                self.stack.clear();
                "Cleared Paste Stack"
            }
            "stackReverse" => {
                self.stack.reverse();
                "Reversed Paste Stack order"
            }
            "stackRemove" => {
                self.stack.remove(in_stack(&self.stack)?);
                "Removed item from Paste Stack"
            }
            "stackMove" => {
                let item = self.stack.remove(in_stack(&self.stack)?);
                let to = (request.position.unwrap_or(1).max(1) as usize - 1).min(self.stack.len());
                self.stack.insert(to, item);
                "Moved item in Paste Stack"
            }
            "stackStart" => {
                self.stack_active = true;
                "Started Paste Stack"
            }
            "stackStop" => {
                self.stack_active = false;
                "Stopped Paste Stack"
            }
            other => return Err(format!("Unknown command '{other}'")),
        };
        Ok(self.stack_response(message))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn now_matches_its_iso_form() {
        const ISO: &str = "2026-07-03T09:41:00Z";
        assert_eq!(codec::iso8601(NOW), ISO);
        assert_eq!(codec::parse_iso8601(ISO), Some(NOW));
    }
}
