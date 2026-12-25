//! Connects a surface's state to the daemon without blocking the UI thread: commands go to a
//! worker, and replies come back as updates to that surface's state.

use std::path::PathBuf;
use std::sync::mpsc::{Receiver, Sender, channel};

use rune::Tx;

use crate::client::{self, Failure, Signal};
use crate::wire::{Request, Response};

pub type Reply = Result<Response, Failure>;
type Done<S> = Box<dyn FnOnce(&mut S, Reply, &mut Tx) + Send>;
type Job<S> = (Request, Done<S>);
pub type Update<S> = Box<dyn FnOnce(&mut S, &mut Tx) + Send>;

/// State that talks to the daemon through a [`Link`].
pub trait Linked: Sized + 'static {
    fn link(&self) -> &Link<Self>;
    fn heard(&mut self, signal: Signal, tx: &mut Tx);
}

pub enum Link<S> {
    /// Not connected; commands fail as if the daemon were not running.
    Cut,
    Live {
        commands: Sender<Job<S>>,
        /// Thumbnails go their own way so a screenful of them can't hold up a paste.
        pictures: Sender<Job<S>>,
    },
    #[cfg(any(test, debug_assertions))]
    Fake(std::rc::Rc<std::cell::RefCell<crate::fake::Fake>>),
}

impl<S: Linked> Link<S> {
    /// Starts the threads behind a surface. `post` runs an update on its UI thread.
    pub fn live(socket: PathBuf, post: impl Fn(Update<S>) + Clone + Send + 'static) -> Self {
        let (commands, command_jobs) = channel();
        let (pictures, picture_jobs) = channel();
        spawn("pasto commands", worker(socket.clone(), command_jobs, post.clone()));
        spawn("pasto pictures", worker(socket.clone(), picture_jobs, post.clone()));
        spawn("pasto events", move || {
            client::subscribe(&socket, |signal| {
                post(Box::new(move |state, tx| state.heard(signal, tx)));
                true
            });
        });
        Self::Live { commands, pictures }
    }
}

fn spawn(name: &str, run: impl FnOnce() + Send + 'static) {
    std::thread::Builder::new().name(name.into()).spawn(run).expect("can't start a thread");
}

fn worker<S: 'static>(
    socket: PathBuf,
    jobs: Receiver<Job<S>>,
    post: impl Fn(Update<S>) + Send + 'static,
) -> impl FnOnce() + Send + 'static {
    move || {
        for (request, done) in jobs {
            let reply = client::request(&socket, &request);
            post(Box::new(move |state, tx| done(state, reply, tx)));
        }
    }
}

/// Sends `request`; `done` gets the reply on the UI thread.
pub fn call<S: Linked>(
    state: &mut S,
    tx: &mut Tx,
    request: Request,
    done: impl FnOnce(&mut S, Reply, &mut Tx) + Send + 'static,
) {
    match state.link() {
        Link::Cut => done(state, Err(Failure::Offline), tx),
        Link::Live { commands, pictures } => {
            let picture = request.command == "thumbnail" || request.include_raw_data == Some(true);
            let queue = if picture { pictures } else { commands };
            queue.send((request, Box::new(done))).ok();
        }
        #[cfg(any(test, debug_assertions))]
        Link::Fake(fake) => {
            let (response, events) = fake.borrow_mut().execute(&request);
            let reply = match response.error.clone() {
                Some(error) => Err(Failure::Refused(error)),
                None => Ok(response),
            };
            done(state, reply, tx);
            for event in events {
                state.heard(Signal::Event(event), tx);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use std::io::{BufRead, BufReader, Write};
    use std::os::unix::net::UnixListener;
    use std::sync::mpsc;
    use std::time::Duration;

    use super::*;
    use crate::fake::Fake;
    use crate::wire::Event;

    struct Surface {
        link: Link<Surface>,
        heard: Vec<Signal>,
        items: usize,
    }

    impl Linked for Surface {
        fn link(&self) -> &Link<Self> {
            &self.link
        }
        fn heard(&mut self, signal: Signal, tx: &mut Tx) {
            self.heard.push(signal);
            if signal == Signal::Event(Event::Items) {
                call(self, tx, Request::new("list"), |s, reply, _| {
                    s.items = reply.unwrap().items.unwrap().len();
                });
            }
        }
    }

    /// Serves `fake` over a real socket and sends each event on to subscribers.
    fn serve(listener: UnixListener, mut fake: Fake) {
        let mut subscribers = Vec::new();
        for stream in listener.incoming() {
            let mut stream = stream.unwrap();
            let mut line = String::new();
            BufReader::new(&stream).read_line(&mut line).unwrap();
            let value = rune_json::parse_owned(&line).unwrap();
            let request = Request::from_json(&value).unwrap();
            if request.command == "subscribe" {
                subscribers.push(stream);
                continue;
            }
            let (response, events) = fake.execute(&request);
            writeln!(stream, "{}", rune_json::to_string(&response.to_json()).unwrap()).unwrap();
            for event in events {
                assert_eq!(event, Event::Items);
                for subscriber in &mut subscribers {
                    subscriber.write_all(b"{\"event\":\"itemsChanged\"}\n").unwrap();
                }
            }
        }
    }

    #[test]
    fn a_command_over_the_socket_is_answered_and_its_event_re_reads_the_list() {
        let dir = std::env::temp_dir().join(format!("pasto-ui-link-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let socket = dir.join("pasto.sock");
        let listener = UnixListener::bind(&socket).unwrap();
        spawn("fake daemon", move || serve(listener, Fake::sample()));

        // The test thread stands in for the UI thread and runs the updates itself.
        let (post, updates) = mpsc::channel::<Update<Surface>>();
        let link = Link::live(socket, move |update| post.send(update).unwrap());
        let mut surface = Surface { link, heard: vec![], items: 0 };
        let mut tx = Tx::default();
        let mut step = |surface: &mut Surface| {
            updates.recv_timeout(Duration::from_secs(10)).unwrap()(surface, &mut tx);
        };
        step(&mut surface);
        assert_eq!(surface.heard, [Signal::Online]);

        let first = Fake::sample().items[0].id.clone();
        call(&mut surface, &mut Tx::default(), Request::on("delete", &first), |_, reply, _| {
            assert_eq!(reply.unwrap().message.as_deref(), Some("Deleted 1 item(s)"));
        });
        while surface.items == 0 {
            step(&mut surface);
        }
        assert_eq!(surface.items, Fake::sample().items.len() - 1);
        std::fs::remove_dir_all(dir).unwrap();
    }
}
