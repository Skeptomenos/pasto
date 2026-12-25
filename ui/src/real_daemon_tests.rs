//! This program's client against the real `pasto` daemon. It needs the built program, so it only
//! runs on request:
//!
//! `PASTO_TEST_DAEMON=../core/pasto cargo test real_daemon -- --ignored`
//!
//! macOS only: there the daemon can use a pasteboard of its own (`PASTO_PASTEBOARD`). On Linux it
//! would record what the user copies. `paste` and `stackPop` with `pasteOnPop` are left out, because
//! they press keys.

use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc;
use std::time::Duration;

use crate::client::{Failure, Signal, request, subscribe};
use crate::codec::from_base64;
use crate::wire::{Event, Item, Request, Response, Settings};

struct Daemon {
    child: Child,
    root: PathBuf,
}

impl Daemon {
    fn start() -> Self {
        let program = std::env::var_os("PASTO_TEST_DAEMON").expect("PASTO_TEST_DAEMON isn't set");
        let program = std::fs::canonicalize(program).unwrap();
        // Short, because a socket path may only have 103 bytes.
        let root = PathBuf::from(format!("/tmp/pasto-ui-real-{}", std::process::id()));
        std::fs::create_dir(&root).unwrap();
        let run = |args: &[&str]| {
            let mut command = Command::new(&program);
            command
                .args(args)
                .env("PASTO_SOCKET_PATH", root.join("p.sock"))
                .env("PASTO_STORE_PATH", root.join("h.sqlite"))
                .env("PASTO_PASTEBOARD", format!("pasto-ui-real-{}", std::process::id()))
                .stdin(Stdio::null())
                .stdout(Stdio::null());
            command
        };
        // Creates the store, so that MCP can be turned off before the daemon takes its usual port.
        assert!(run(&["status"]).status().unwrap().success());
        let sql = r#"INSERT OR REPLACE INTO settings VALUES('settings','{"mcpHTTPServerEnabled":false}')"#;
        let turned_off = Command::new("sqlite3").arg(root.join("h.sqlite")).arg(sql).status();
        assert!(turned_off.unwrap().success());
        let child = run(&["daemon"]).spawn().unwrap();
        let daemon = Self { child, root };
        for _ in 0..100 {
            if request(&daemon.socket(), &Request::new("status")).is_ok() {
                return daemon;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        panic!("the daemon didn't start");
    }

    fn socket(&self) -> PathBuf {
        self.root.join("p.sock")
    }

    fn ask(&self, asked: Request) -> Response {
        request(&self.socket(), &asked).unwrap_or_else(|e| panic!("{}: {e}", asked.command))
    }

    fn items(&self) -> Vec<Item> {
        self.ask(Request { limit: Some(0), ..Request::new("list") }).items.unwrap()
    }

    fn add(&self, text: &str) -> Item {
        self.ask(Request { text: Some(text.into()), ..Request::new("addText") }).item.unwrap()
    }
}

impl Drop for Daemon {
    fn drop(&mut self) {
        Command::new("kill").arg(self.child.id().to_string()).status().ok();
        self.child.wait().ok();
        std::fs::remove_dir_all(&self.root).ok();
    }
}

fn events(socket: &Path) -> mpsc::Receiver<Signal> {
    let (heard, signals) = mpsc::channel();
    let socket = socket.to_owned();
    std::thread::spawn(move || subscribe(&socket, |signal| heard.send(signal).is_ok()));
    signals
}

fn wait_for(signals: &mpsc::Receiver<Signal>, wanted: Signal) {
    loop {
        match signals.recv_timeout(Duration::from_secs(5)) {
            Ok(signal) if signal == wanted => return,
            Ok(_) => {}
            Err(_) => panic!("{wanted:?} never came"),
        }
    }
}

#[test]
#[ignore = "needs the built pasto program in PASTO_TEST_DAEMON"]
#[cfg_attr(not(target_os = "macos"), allow(unreachable_code))]
fn real_daemon_understands_this_client() {
    #[cfg(not(target_os = "macos"))]
    panic!("only safe on macOS; see the top of this file");

    let d = Daemon::start();
    let signals = events(&d.socket());
    wait_for(&signals, Signal::Online);
    // The daemon doesn't confirm a subscription, so give it time to arrive.
    std::thread::sleep(Duration::from_millis(300));

    // Items
    let first = d.add("Grüße, 世界\nline two");
    wait_for(&signals, Signal::Event(Event::Items));
    let link = d.add("https://pasto.invalid/page");
    let color = d.add("#5856D6");
    let kinds: Vec<_> = d.items().into_iter().map(|i| i.kind).collect();
    assert_eq!(kinds, ["color", "link", "text"]);
    assert_eq!(first.text_content.as_deref(), Some("Grüße, 世界\nline two"));
    assert_eq!(color.color.unwrap().hex, "#5856D6");
    assert_eq!(link.detected_url.as_deref(), Some("https://pasto.invalid/page"));
    let title = Request { title: Some("Hello".into()), ..Request::on("rename", &first.id) };
    assert_eq!(d.ask(title).item.unwrap().custom_title.as_deref(), Some("Hello"));
    let clear = Request { clear_title: Some(true), ..Request::on("rename", &first.id) };
    assert_eq!(d.ask(clear).item.unwrap().custom_title, None);
    let edit = Request { text: Some("edited".into()), ..Request::on("editText", &first.id) };
    assert_eq!(d.ask(edit).item.unwrap().text_content.as_deref(), Some("edited"));
    d.ask(Request { plain_text: Some(true), ..Request::on("copy", &first.id) });
    assert_eq!(d.items()[0].id, first.id, "a copied item moves to the top");

    // Pictures, as the cards and Quick Look load them
    let picture = concat!(env!("CARGO_MANIFEST_DIR"), "/../assets/PastoIcon.png");
    let add = Request {
        image_path: Some(picture.into()),
        no_clipboard: Some(true),
        ..Request::new("addImage")
    };
    let image = d.ask(add).item.unwrap();
    assert!(image.image_width.unwrap() > 0);
    let thumbnail = d.ask(Request::on("thumbnail", &image.id)).raw_image_base64.unwrap();
    assert!(!from_base64(&thumbnail).unwrap().is_empty());
    let full = Request { include_raw_data: Some(true), ..Request::on("get", &image.id) };
    let full = from_base64(&d.ask(full).raw_image_base64.unwrap()).unwrap();
    assert_eq!(full, std::fs::read(picture).unwrap());

    // Pinboards
    let create = Request {
        title: Some("Test board".into()),
        color: Some("#FF9F0A".into()),
        ..Request::new("pinboardCreate")
    };
    let board = d.ask(create).pinboard.unwrap();
    wait_for(&signals, Signal::Event(Event::Pinboards));
    let pin =
        |command| Request { pinboard: Some(board.id.clone()), ..Request::on(command, &first.id) };
    assert_eq!(d.ask(pin("pin")).item.unwrap().pinboards, ["Test board"]);
    let rename =
        Request { title: Some("Renamed".into()), ..Request::board("pinboardRename", &board.id) };
    assert_eq!(d.ask(rename).pinboard.unwrap().name, "Renamed");
    let recolor =
        Request { color: Some("#30D158".into()), ..Request::board("pinboardColor", &board.id) };
    assert_eq!(d.ask(recolor).pinboard.unwrap().color_hex, "#30D158");
    let to_front = Request { position: Some(1), ..Request::board("pinboardMove", &board.id) };
    assert_eq!(d.ask(to_front).pinboards.unwrap()[0].id, board.id);
    assert!(d.ask(pin("unpin")).item.unwrap().pinboards.is_empty());
    d.ask(Request::board("pinboardDelete", &board.id));
    let left = d.ask(Request::new("pinboardsList")).pinboards.unwrap();
    assert!(left.iter().all(|b| b.id != board.id));

    // Paste Stack
    d.ask(Request::new("stackStart"));
    wait_for(&signals, Signal::Event(Event::Stack));
    let ids = vec![first.id.clone(), link.id.clone(), color.id.clone()];
    d.ask(Request { targets: Some(ids), ..Request::new("stackPush") });
    let stack = |r| d.ask(r).stack.unwrap().items.into_iter().map(|i| i.id).collect::<Vec<_>>();
    let up = Request { position: Some(1), ..Request::on("stackMove", &color.id) };
    assert_eq!(stack(up), [&*color.id, &*first.id, &*link.id]);
    assert_eq!(stack(Request::new("stackReverse")), [&*link.id, &*first.id, &*color.id]);
    assert_eq!(stack(Request::on("stackRemove", &first.id)), [&*link.id, &*color.id]);
    assert_eq!(stack(Request::new("stackUndo")).len(), 3);
    assert_eq!(stack(Request::new("stackPop")), [&*first.id, &*color.id]);
    let all = Request { separator: Some("comma".into()), ..Request::new("stackPasteAll") };
    assert!(stack(all).is_empty());
    d.ask(Request::new("stackClear"));
    assert!(!d.ask(Request::new("stackStop")).stack.unwrap().is_active);

    // Settings: what's read back can be sent, and one change leaves the rest alone
    let before = d.ask(Request::new("settingsGet")).settings.unwrap();
    assert_eq!(d.ask(Request::change(before.clone())).settings.unwrap(), before);
    let change = Settings {
        history_limit: Some(750),
        auto_delete_interval: Some("sevenDays".into()),
        sort_order: Some("Date Added".into()),
        ignored_apps: Some(vec!["org.example.App".into()]),
        link_previews_enabled: Some(false),
        shortcuts: Some(vec!["search=alt+k".into()]),
        ..Settings::default()
    };
    let mut wanted = before;
    wanted.merge(change.clone());
    assert_eq!(d.ask(Request::change(change)).settings.unwrap(), wanted);
    wait_for(&signals, Signal::Event(Event::Settings));

    // The drawer is told to open and close
    d.ask(Request::new("openDrawer"));
    wait_for(&signals, Signal::Event(Event::OpenDrawer));
    d.ask(Request::new("closeDrawer"));
    wait_for(&signals, Signal::Event(Event::CloseDrawer));

    // Errors, deleting, and noticing that the daemon is gone
    let refused = request(&d.socket(), &Request::on("get", "ffffffff"));
    assert!(matches!(refused, Err(Failure::Refused(_))));
    d.ask(Request::on("delete", &image.id));
    d.ask(Request { include_pinned: Some(true), ..Request::new("clear") });
    assert!(d.items().is_empty());
    assert_eq!(d.ask(Request::new("status")).status.unwrap().item_count, 0);
    drop(d);
    wait_for(&signals, Signal::Offline);
}
