//! Named states for `--scene`, with fixed data.

use rune::Tx;

use super::{Link, Menu, Platform, StackPanel};
use crate::client::Signal;
use crate::fake::Fake;
use crate::link::{Linked, call};
use crate::wire::Request;

type Scene = (&'static str, fn(&mut StackPanel));

pub const ALL: &[Scene] = &[
    ("stack", |s| fill(s, &[1, 2, 4, 0, 3])),
    ("stack-empty", |s| fill(s, &[])),
    ("stack-paused", |s| {
        fill(s, &[]);
        call(s, &mut Tx::default(), Request::new("stackStop"), StackPanel::took);
    }),
    ("stack-undo", |s| {
        fill(s, &[1, 2, 4, 5]);
        s.paste_next(&mut Tx::default());
    }),
    ("stack-join", |s| {
        fill(s, &[1, 2, 4]);
        s.menu = Some(Menu::Join);
    }),
    ("stack-more-mac", |s| {
        fill(s, &[1, 2, 4]);
        s.platform = Platform::Mac;
        s.menu = Some(Menu::More);
    }),
];

/// Queues these items of the sample history.
pub fn fill(s: &mut StackPanel, items: &[usize]) {
    let tx = &mut Tx::default();
    let fake = Fake::sample();
    let ids = items.iter().map(|&at| fake.items[at].id.clone()).collect();
    s.link = Link::Fake(std::rc::Rc::new(fake.into()));
    s.pictures.start(std::sync::Arc::new(|| {}));
    s.pictures.wait = true;
    s.open = true;
    s.heard(Signal::Online, tx);
    s.send(Request { targets: Some(ids), ..Request::new("stackPush") }, tx);
}
