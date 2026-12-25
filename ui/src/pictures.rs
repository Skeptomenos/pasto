//! Thumbnails from the daemon and icons of source apps, decoded off the UI thread.

use std::cell::RefCell;
use std::collections::HashMap;

use rune::{Image, ImageCache, Tx, Waker};

use crate::codec::from_base64;
use crate::link::{Linked, call};
use crate::wire::{Item, Request};

/// Past this many, thumbnails that scrolled away are dropped.
const KEEP: usize = 120;
const ICON_SIZE: f32 = 34.0;

enum Slot {
    Asked,
    Here(Image),
    Missing,
}

#[derive(Default)]
pub struct Pictures {
    cache: Option<ImageCache>,
    thumbnails: HashMap<String, Slot>,
    /// The image Quick Look shows, at full size.
    large: Option<(String, Slot)>,
    /// Filled while drawing, so only apps on screen are looked up.
    icons: RefCell<HashMap<String, Option<Image>>>,
    /// Scenes decode before their only frame.
    #[cfg(any(test, debug_assertions))]
    pub wait: bool,
}

pub trait HasPictures: Linked {
    fn pictures(&mut self) -> &mut Pictures;
}

impl Pictures {
    pub fn start(&mut self, waker: Waker) {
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

    /// The source app's icon, when the system has one.
    pub fn app_icon(&self, item: &Item) -> Option<Image> {
        #[cfg(any(test, debug_assertions))]
        if self.wait {
            return None;
        }
        let name = item.source_app_name.as_deref().unwrap_or_default();
        let id = item.source_app_bundle_id.as_deref().unwrap_or(name);
        let cache = self.cache.as_ref().filter(|_| !id.is_empty())?;
        let mut icons = self.icons.borrow_mut();
        let image =
            icons.entry(id.to_owned()).or_insert_with(|| look_up(cache, id, name)).as_ref()?;
        (image.is_ready() && image.error().is_none()).then(|| image.clone())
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

#[cfg(target_os = "linux")]
fn look_up(cache: &ImageCache, id: &str, name: &str) -> Option<Image> {
    // Window classes don't always match the icon's name: "org.mozilla.firefox", "Alacritty".
    let lower = id.to_lowercase();
    let last = lower.rsplit('.').next().unwrap_or(&lower);
    let dashed = name.to_lowercase().replace(' ', "-");
    Some(cache.themed_icon(&[id, &lower, last, &dashed], None, ICON_SIZE, 2.0))
}

/// Rune needs a path, and the daemon sends a bundle ID and name, so this looks for the name where
/// apps are installed.
#[cfg(not(target_os = "linux"))]
fn look_up(cache: &ImageCache, _id: &str, name: &str) -> Option<Image> {
    let home = std::env::var("HOME").unwrap_or_default();
    let user = format!("{home}/Applications");
    let folders = [
        "/Applications",
        "/System/Applications",
        "/System/Applications/Utilities",
        "/System/Library/CoreServices",
        &user,
    ];
    let path = folders
        .iter()
        .map(|folder| std::path::Path::new(folder).join(format!("{name}.app")))
        .find(|path| path.exists())?;
    Some(cache.app_icon(path, ICON_SIZE))
}

/// Whether the daemon can make a picture for this item.
fn has_picture(item: &Item) -> bool {
    matches!(item.kind.as_str(), "image" | "link" | "file")
}

/// Asks for the thumbnails of `items` that aren't here yet.
pub fn load<S: HasPictures>(state: &mut S, items: &[Item], tx: &mut Tx) {
    let pictures = state.pictures();
    if pictures.thumbnails.len() > KEEP {
        pictures.thumbnails.retain(|id, _| items.iter().any(|item| item.id == *id));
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
