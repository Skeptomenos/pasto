//! Drives a surface in tests with keys and the pointer, against the fake daemon.

use std::cell::RefCell;
use std::rc::Rc;

use rune::{App, AppSpec, Cx, El, Env, Key, KeyEvent, Mods, Runtime, Shortcut};

use crate::fake::Fake;
use crate::wire::Request;

pub const PLAIN: Mods = Mods { cmd: false, ctrl: false, logo: false, alt: false, shift: false };
pub const SHIFT: Mods = Mods { shift: true, ..PLAIN };
/// As each platform reports its primary modifier.
pub const PRIMARY: Mods =
    Mods { cmd: true, ctrl: !cfg!(target_os = "macos"), logo: cfg!(target_os = "macos"), ..PLAIN };

pub struct Stage<S: 'static> {
    pub rt: Runtime<S>,
    pub fake: Rc<RefCell<Fake>>,
}

impl<S> Stage<S> {
    pub fn open(
        state: S,
        view: fn(&S, &mut Cx<S>) -> El,
        size: (f32, f32),
        fake: Rc<RefCell<Fake>>,
    ) -> Self {
        // Unlike `Runtime::new`, this keeps Rune's system calls, such as opening System Settings,
        // in memory.
        let rt = App::new(AppSpec::new("Test", size, || unreachable!(), view))
            .init(|| state)
            .headless_runtime(size, Env::new(true, 1.0));
        let mut stage = Self { rt, fake };
        stage.settle();
        stage.fake.borrow_mut().log.clear();
        stage
    }

    pub fn settle(&mut self) {
        for _ in 0..40 {
            self.rt.frame(1.0 / 60.0);
        }
    }

    pub fn press(&mut self, key: Key, mods: Mods) {
        self.rt.key(KeyEvent { key, mods });
        self.settle();
    }

    /// Presses a shortcut as a real keyboard does, with the key's place on it.
    pub fn chord(&mut self, keys: &str) {
        let chord: Shortcut = keys.parse().unwrap();
        let name = keys.rsplit('+').next().unwrap();
        let key = match name.chars().next() {
            _ if name == "space" => Key::Text(" ".into()),
            Some(c) if chord.modifiers().cmd => Key::Command(c),
            _ => Key::Text(name.into()),
        };
        let event = KeyEvent { key, mods: chord.modifiers() };
        self.rt.key_with(event, chord.physical_key(), name.chars().next());
        self.settle();
    }

    pub fn command(&mut self, c: char) {
        self.press(Key::Command(c), PRIMARY);
    }

    pub fn type_text(&mut self, text: &str) {
        for c in text.chars() {
            self.press(Key::Text(c.to_string()), PLAIN);
        }
    }

    pub fn at(&self, key: &str) -> (f32, f32) {
        self.rt.find(key).unwrap_or_else(|| panic!("nothing on screen is called {key}"))
    }

    pub fn click(&mut self, key: &str) {
        let at = self.at(key);
        self.rt.pointer_move(at.0, at.1);
        self.click_at(at);
        self.settle();
    }

    pub fn double_click(&mut self, key: &str) {
        let at = self.at(key);
        self.click_at(at);
        self.click_at(at);
        self.settle();
    }

    fn click_at(&mut self, (x, y): (f32, f32)) {
        self.rt.pointer_down(x, y);
        self.rt.pointer_up(x, y);
        self.rt.frame(1.0 / 60.0);
    }

    pub fn drag(&mut self, from: (f32, f32), to: (f32, f32)) {
        self.rt.pointer_move(from.0, from.1);
        self.rt.pointer_down(from.0, from.1);
        for step in 1..=10 {
            let part = step as f32 / 10.0;
            self.rt.pointer_move(from.0 + (to.0 - from.0) * part, from.1 + (to.1 - from.1) * part);
            self.rt.frame(1.0 / 60.0);
        }
        self.rt.pointer_up(to.0, to.1);
        self.settle();
    }

    /// The commands sent since the last call, without re-reads.
    pub fn sent(&self) -> Vec<Request> {
        const READS: [&str; 7] =
            ["list", "pinboardsList", "settingsGet", "stackStatus", "status", "thumbnail", "get"];
        let log = std::mem::take(&mut self.fake.borrow_mut().log);
        log.into_iter().filter(|request| !READS.contains(&request.command.as_str())).collect()
    }
}
