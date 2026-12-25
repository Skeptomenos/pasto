//! Blocking socket client. Nothing here runs on the UI thread; see `link.rs`.

use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

use rune_json::Value;

use crate::wire::{Event, Request, Response};

/// Replies hold base64 images, so they can outgrow the 32 MiB request cap by a third.
const MAX_REPLY_BYTES: u64 = 64 << 20;
const REPLY_TIMEOUT: Duration = Duration::from_secs(20);
const FIRST_RETRY: Duration = Duration::from_millis(250);
const LAST_RETRY: Duration = Duration::from_secs(2);

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Failure {
    /// Nothing is listening on the socket.
    Offline,
    /// The daemon answered with an error, or its answer made no sense.
    Refused(String),
}

impl std::fmt::Display for Failure {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Offline => f.write_str("Pasto's background service isn't running"),
            Self::Refused(reason) => f.write_str(reason),
        }
    }
}

pub fn socket_path() -> PathBuf {
    if let Some(path) = std::env::var_os("PASTO_SOCKET_PATH").filter(|p| !p.is_empty()) {
        return path.into();
    }
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/nonexistent".into());
    Path::new(&runtime).join("pasto/pasto.sock")
}

/// Sends one command and waits for its reply.
pub fn request(socket: &Path, request: &Request) -> Result<Response, Failure> {
    let mut stream = UnixStream::connect(socket).map_err(|_| Failure::Offline)?;
    let lost = |e: std::io::Error| Failure::Refused(format!("Lost the connection to Pasto: {e}"));
    stream.set_read_timeout(Some(REPLY_TIMEOUT)).map_err(lost)?;
    stream.set_write_timeout(Some(REPLY_TIMEOUT)).map_err(lost)?;
    stream.write_all(&line(request)?).map_err(lost)?;

    let mut reply = String::new();
    BufReader::new(stream.take(MAX_REPLY_BYTES)).read_line(&mut reply).map_err(lost)?;
    if reply.is_empty() {
        return Err(Failure::Refused("Pasto closed the connection without answering".into()));
    }
    parse_response(&reply)
}

fn line(request: &Request) -> Result<Vec<u8>, Failure> {
    let mut bytes =
        rune_json::to_vec(&request.to_json()).map_err(|e| Failure::Refused(e.to_string()))?;
    bytes.push(b'\n');
    Ok(bytes)
}

fn parse_response(reply: &str) -> Result<Response, Failure> {
    let odd = |e: String| Failure::Refused(format!("Pasto sent a reply this app can't read: {e}"));
    let value = rune_json::parse_owned(reply).map_err(|e| odd(e.to_string()))?;
    let response = Response::from_json(&value).map_err(odd)?;
    if response.ok {
        Ok(response)
    } else {
        Err(Failure::Refused(response.error.unwrap_or_else(|| "Unknown error".into())))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Signal {
    /// Subscribed; anything read before this may be stale.
    Online,
    Offline,
    Event(Event),
}

/// Listens for events until `heard` returns false, reconnecting whenever the daemon goes away.
/// `Offline` is reported once per outage, not once per attempt.
pub fn subscribe(socket: &Path, mut heard: impl FnMut(Signal) -> bool) {
    let mut retry = FIRST_RETRY;
    let mut reported_offline = false;
    loop {
        if let Ok(events) = open_events(socket) {
            retry = FIRST_RETRY;
            reported_offline = false;
            if !heard(Signal::Online) {
                return;
            }
            for line in events.lines() {
                let Ok(line) = line else { break };
                match event(&line) {
                    Line::Event(event) => {
                        if !heard(Signal::Event(event)) {
                            return;
                        }
                    }
                    Line::Ignored => {}
                    Line::Refused => break,
                }
            }
        }
        if !reported_offline {
            reported_offline = true;
            if !heard(Signal::Offline) {
                return;
            }
        }
        std::thread::sleep(retry);
        retry = (retry * 2).min(LAST_RETRY);
    }
}

fn open_events(socket: &Path) -> std::io::Result<BufReader<UnixStream>> {
    let mut stream = UnixStream::connect(socket)?;
    let bytes =
        line(&Request::new("subscribe")).map_err(|e| std::io::Error::other(e.to_string()))?;
    stream.write_all(&bytes)?;
    Ok(BufReader::new(stream))
}

enum Line {
    Event(Event),
    /// An acknowledgement, or an event from a newer daemon.
    Ignored,
    Refused,
}

fn event(line: &str) -> Line {
    let Ok(value) = rune_json::parse_owned(line) else { return Line::Refused };
    if value.get("ok").and_then(Value::as_bool) == Some(false) {
        return Line::Refused;
    }
    match value.get("event").and_then(Value::as_str).and_then(Event::from_name) {
        Some(event) => Line::Event(event),
        None => Line::Ignored,
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::net::UnixListener;
    use std::sync::mpsc;

    use super::*;

    /// A socket path in a directory that goes away with the test.
    struct Scratch(PathBuf);

    impl Scratch {
        fn new(name: &str) -> Self {
            let dir = std::env::temp_dir().join(format!("pasto-ui-{name}-{}", std::process::id()));
            std::fs::create_dir_all(&dir).unwrap();
            Self(dir)
        }
        fn socket(&self) -> PathBuf {
            self.0.join("pasto.sock")
        }
    }

    impl Drop for Scratch {
        fn drop(&mut self) {
            std::fs::remove_dir_all(&self.0).ok();
        }
    }

    fn read_request(stream: &UnixStream) -> String {
        let mut line = String::new();
        BufReader::new(stream).read_line(&mut line).unwrap();
        line
    }

    /// Answers one connection with `reply` and returns what was asked.
    fn answer(listener: UnixListener, reply: &'static str) -> std::thread::JoinHandle<String> {
        std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let asked = read_request(&stream);
            stream.write_all(reply.as_bytes()).unwrap();
            asked
        })
    }

    #[test]
    fn a_request_is_one_line_and_its_reply_is_read() {
        let scratch = Scratch::new("request");
        let listener = UnixListener::bind(scratch.socket()).unwrap();
        let server = answer(listener, "{\"ok\":true,\"message\":\"Pasted\"}\n");
        let response = request(&scratch.socket(), &Request::on("paste", "abc")).unwrap();
        assert_eq!(response.message.as_deref(), Some("Pasted"));
        assert_eq!(server.join().unwrap(), "{\"command\":\"paste\",\"targets\":[\"abc\"]}\n");
    }

    #[test]
    fn failures_keep_the_daemons_words() {
        let scratch = Scratch::new("failure");
        let listener = UnixListener::bind(scratch.socket()).unwrap();
        let server = answer(listener, "{\"ok\":false,\"error\":\"Paste Stack is empty\"}\n");
        let failure = request(&scratch.socket(), &Request::new("stackPop")).unwrap_err();
        assert_eq!(failure, Failure::Refused("Paste Stack is empty".into()));
        server.join().unwrap();
    }

    #[test]
    fn a_reply_cut_short_is_an_error() {
        let scratch = Scratch::new("cut");
        let listener = UnixListener::bind(scratch.socket()).unwrap();
        let server = answer(listener, "{\"ok\":tr");
        let failure = request(&scratch.socket(), &Request::new("status")).unwrap_err();
        assert!(matches!(failure, Failure::Refused(_)), "{failure:?}");
        server.join().unwrap();
    }

    #[test]
    fn no_socket_means_offline() {
        let scratch = Scratch::new("offline");
        let failure = request(&scratch.socket(), &Request::new("status")).unwrap_err();
        assert_eq!(failure, Failure::Offline);
    }

    #[test]
    fn subscribe_reconnects_after_the_daemon_restarts() {
        let scratch = Scratch::new("subscribe");
        let socket = scratch.socket();
        let (tx, rx) = mpsc::channel();
        let path = socket.clone();
        let listening = std::thread::spawn(move || {
            subscribe(&path, |signal| {
                tx.send(signal).unwrap();
                signal != Signal::Event(Event::CloseDrawer)
            });
        });
        let next = || rx.recv_timeout(Duration::from_secs(10)).unwrap();
        assert_eq!(next(), Signal::Offline);

        let listener = UnixListener::bind(&socket).unwrap();
        let (mut stream, _) = listener.accept().unwrap();
        assert_eq!(read_request(&stream), "{\"command\":\"subscribe\"}\n");
        assert_eq!(next(), Signal::Online);
        stream
            .write_all(b"{\"ok\":true}\n{\"event\":\"someday\"}\n{\"event\":\"itemsChanged\"}\n")
            .unwrap();
        assert_eq!(next(), Signal::Event(Event::Items));

        drop((stream, listener));
        std::fs::remove_file(&socket).unwrap();
        assert_eq!(next(), Signal::Offline);

        let listener = UnixListener::bind(&socket).unwrap();
        let (mut stream, _) = listener.accept().unwrap();
        assert_eq!(next(), Signal::Online);
        stream.write_all(b"{\"event\":\"closeDrawer\"}\n").unwrap();
        assert_eq!(next(), Signal::Event(Event::CloseDrawer));
        listening.join().unwrap();
    }
}
