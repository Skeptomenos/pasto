//! Thumbnails from the daemon and icons of source apps, decoded off the UI thread.

use std::collections::HashMap;

use rune::{Image, ImageCache, Tx, Waker};

use crate::app_icons::AppIcons;
use crate::codec::from_base64;
use crate::link::{Linked, call};
use crate::wire::{Item, Request};

/// Past this many, thumbnails that scrolled away are dropped.
const KEEP: usize = 120;

enum Slot {
    Asked,
    Here(Image),
    Missing,
}

#[derive(Default)]
pub struct Pictures {
    cache: Option<ImageCache>,
    waker: Option<Waker>,
    thumbnails: HashMap<String, Slot>,
    /// The image Quick Look shows, at full size.
    large: Option<(String, Slot)>,
    icons: AppIcons,
    /// Scenes decode before their only frame.
    #[cfg(any(test, debug_assertions))]
    pub wait: bool,
}

pub trait HasPictures: Linked {
    fn pictures(&mut self) -> &mut Pictures;
}

impl Pictures {
    pub fn start(&mut self, waker: Waker) {
        self.waker = Some(waker.clone());
        self.cache.get_or_insert_with(|| ImageCache::new(waker));
    }

    pub fn thumbnail(&self, id: &str) -> Option<&Image> {
        match self.thumbnails.get(id)? {
            Slot::Here(image) if image.error().is_none() => Some(image),
            _ => None,
        }
    }

    /// The full image once it is here, and its thumbnail until then.
    pub fn large(&self, id: &str) -> Option<&Image> {
        match &self.large {
            Some((of, Slot::Here(image)))
                if of == id && image.is_ready() && image.error().is_none() =>
            {
                Some(image)
            }
            _ => self.thumbnail(id),
        }
    }

    /// The source app's icon, once it is here and if the system has one.
    pub fn app_icon(&self, item: &Item) -> Option<&Image> {
        self.icons.get(item.source_app_bundle_id.as_deref()?)
    }

    fn ask_for_icon(&mut self, item: &Item) {
        let Some(app) = item.source_app_bundle_id.as_deref() else { return };
        #[cfg(any(test, debug_assertions))]
        if self.wait {
            // Scenes look the same on every computer.
            if let Some(cache) = &self.cache {
                let image = cache.load(crate::fake::app_icon(app).into_bytes());
                image.wait().ok();
                self.icons.place(app, image);
            }
            return;
        }
        if let Some(waker) = &self.waker {
            self.icons.ask(app, waker);
        }
    }

    /// Whether something new can be drawn.
    pub fn poll(&mut self) -> bool {
        self.cache.as_ref().is_some_and(|cache| self.icons.poll(cache))
    }

    /// Asks again for pictures that weren't there: link previews arrive after their item.
    pub fn retry_missing(&mut self) {
        self.thumbnails.retain(|_, slot| !matches!(slot, Slot::Missing));
    }

    fn decode(&self, base64: Option<&str>) -> Slot {
        let image = base64
            .and_then(from_base64)
            .and_then(|bytes| self.cache.as_ref().map(|cache| cache.load(bytes)));
        #[cfg(any(test, debug_assertions))]
        if let Some(image) = image.as_ref().filter(|_| self.wait) {
            image.wait().ok();
        }
        image.map_or(Slot::Missing, Slot::Here)
    }
}

/// Whether the daemon can make a picture for this item.
fn has_picture(item: &Item) -> bool {
    matches!(item.kind.as_str(), "image" | "link" | "file")
}

/// Asks for the thumbnails and app icons of `items` that aren't here yet.
pub fn load<S: HasPictures>(state: &mut S, items: &[Item], tx: &mut Tx) {
    let pictures = state.pictures();
    if pictures.thumbnails.len() > KEEP {
        pictures.thumbnails.retain(|id, _| items.iter().any(|item| item.id == *id));
    }
    for item in items {
        pictures.ask_for_icon(item);
    }
    for item in items.iter().filter(|item| has_picture(item)) {
        if state.pictures().thumbnails.contains_key(&item.id) {
            continue;
        }
        state.pictures().thumbnails.insert(item.id.clone(), Slot::Asked);
        let id = item.id.clone();
        call(state, tx, Request::on("thumbnail", &item.id), move |s, reply, _| {
            let base64 = reply.ok().and_then(|reply| reply.raw_image_base64);
            let slot = s.pictures().decode(base64.as_deref());
            s.pictures().thumbnails.insert(id, slot);
        });
    }
}

/// Asks for the whole image behind `id`.
pub fn load_large<S: HasPictures>(state: &mut S, id: &str, tx: &mut Tx) {
    let pictures = state.pictures();
    if pictures.large.as_ref().is_some_and(|(of, _)| of == id) {
        return;
    }
    pictures.large = Some((id.to_owned(), Slot::Asked));
    let request = Request { include_raw_data: Some(true), ..Request::on("get", id) };
    let id = id.to_owned();
    call(state, tx, request, move |s, reply, _| {
        let base64 = reply.ok().and_then(|reply| reply.raw_image_base64);
        let pictures = s.pictures();
        let slot = pictures.decode(base64.as_deref());
        // The selection may have moved on.
        if let Some((_, large)) = pictures.large.as_mut().filter(|(of, _)| *of == id) {
            *large = slot;
        }
    });
}
