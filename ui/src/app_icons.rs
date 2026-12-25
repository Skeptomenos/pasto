//! Icons of the apps items were copied from. Finding an app and drawing its icon both happen off
//! the UI thread; until an icon is here, and for apps without one, callers show the kind's symbol.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::mpsc::{Receiver, TryRecvError, channel};

use rune::{Image, ImageCache, Waker};

const SIZE: f32 = 34.0;

enum Icon {
    Finding(Receiver<Option<PathBuf>>),
    Drawing(Image),
    Here(Image),
    Missing,
}

/// One icon for each app, by bundle ID on macOS and window class on Linux.
#[derive(Default)]
pub struct AppIcons(HashMap<String, Icon>);

impl AppIcons {
    pub fn get(&self, app: &str) -> Option<&Image> {
        match self.0.get(app)? {
            Icon::Here(image) => Some(image),
            _ => None,
        }
    }

    /// Starts looking for `app`, the first time it is asked for. `waker` leads to [`Self::poll`].
    pub fn ask(&mut self, app: &str, waker: &Waker) {
        if app.is_empty() || self.0.contains_key(app) {
            return;
        }
        let (send, found) = channel();
        self.0.insert(app.to_owned(), Icon::Finding(found));
        let (app, waker) = (app.to_owned(), waker.clone());
        // Without a thread to run on, `send` is dropped and the icon counts as missing.
        rune::task::spawn("pasto app icon", move || {
            send.send(find(&app)).ok();
            waker();
        })
        .ok();
    }

    /// Takes in what has been found and drawn. Says whether there is a new icon to show.
    pub fn poll(&mut self, cache: &ImageCache) -> bool {
        let mut new = false;
        for (app, icon) in &mut self.0 {
            if let Icon::Finding(found) = icon {
                *icon = match found.try_recv() {
                    Ok(Some(path)) => Icon::Drawing(cache.app_icon(path, SIZE)),
                    // Some apps have an icon named after them but no desktop entry. This finds
                    // nothing on macOS.
                    Ok(None) => {
                        let names = [app.as_str(), &app.to_lowercase()];
                        Icon::Drawing(cache.themed_icon(&names, None, SIZE, 2.0))
                    }
                    Err(TryRecvError::Empty) => continue,
                    Err(TryRecvError::Disconnected) => Icon::Missing,
                };
            }
            if let Icon::Drawing(image) = icon
                && image.is_ready()
            {
                let drawn = image.error().is_none();
                *icon = if drawn { Icon::Here(image.clone()) } else { Icon::Missing };
                new |= drawn;
            }
        }
        new
    }

    /// Puts an icon in place for a scene.
    #[cfg(any(test, debug_assertions))]
    pub fn place(&mut self, app: &str, image: Image) {
        self.0.insert(app.to_owned(), Icon::Here(image));
    }
}

/// The app bundle with this bundle ID. Only asks where it is; nothing is launched.
#[cfg(target_os = "macos")]
fn find(app: &str) -> Option<PathBuf> {
    use rune_objc::{AnyObject, NSString, autoreleasepool, class, msg_send};
    // SAFETY: `NSWorkspace` may be used from any thread. The URL and its path are autoreleased, so
    // they outlive their use here, and either may be nil: `path` of nil is nil, which `retain_ptr`
    // turns into `None`.
    autoreleasepool(|| unsafe {
        let id = NSString::from_str(app);
        let workspace: *mut AnyObject = msg_send![class!(NSWorkspace), sharedWorkspace];
        let url: *mut AnyObject =
            msg_send![workspace, URLForApplicationWithBundleIdentifier: id.as_objc_ptr()];
        let path: *const AnyObject = msg_send![url, path];
        NSString::retain_ptr(path).map(|path| path.to_string().into())
    })
}

/// The desktop entry of the app whose windows have this class.
#[cfg(not(target_os = "macos"))]
fn find(app: &str) -> Option<PathBuf> {
    desktop::entry(app, &desktop::data_dirs())
}

#[cfg(any(not(target_os = "macos"), test))]
mod desktop {
    use std::path::{Path, PathBuf};

    /// Where applications are described, the user's own first.
    #[cfg_attr(target_os = "macos", allow(dead_code))]
    pub fn data_dirs() -> Vec<PathBuf> {
        let set = |name| std::env::var(name).ok().filter(|value| !value.is_empty());
        let home = PathBuf::from(set("HOME").unwrap_or_default());
        let own = set("XDG_DATA_HOME").map_or_else(|| home.join(".local/share"), PathBuf::from);
        let shared = set("XDG_DATA_DIRS").unwrap_or_else(|| "/usr/local/share:/usr/share".into());
        let flatpak = own.join("flatpak/exports/share");
        [own, flatpak]
            .into_iter()
            .chain(shared.split(':').map(PathBuf::from))
            .chain(["/var/lib/flatpak/exports/share".into()])
            .collect()
    }

    /// The entry that fits `class` best and names an icon. Earlier folders win a tie.
    pub fn entry(class: &str, data_dirs: &[PathBuf]) -> Option<PathBuf> {
        let mut files = Vec::new();
        for dir in data_dirs {
            let start = files.len();
            collect(&dir.join("applications"), 2, &mut files);
            files[start..].sort();
        }
        let ranked = files.into_iter().filter_map(|path| Some((rank(class, &path)?, path)));
        ranked.min_by_key(|(rank, _)| *rank).map(|(_, path)| path)
    }

    fn collect(folder: &Path, depth: usize, files: &mut Vec<PathBuf>) {
        for path in std::fs::read_dir(folder).into_iter().flatten().flatten().map(|at| at.path()) {
            if path.extension().is_some_and(|extension| extension == "desktop") {
                files.push(path);
            } else if depth > 1 && path.is_dir() {
                collect(&path, depth - 1, files);
            }
        }
    }

    /// How well an entry fits, 0 being best.
    fn rank(class: &str, path: &Path) -> Option<u8> {
        let entry = std::fs::read_to_string(path).ok()?;
        value(&entry, "Icon")?;
        let id = path.file_stem()?.to_str()?;
        let last = |name: &str| name.rsplit('.').next().unwrap_or_default().to_owned();
        if id.eq_ignore_ascii_case(class) {
            Some(0)
        } else if value(&entry, "StartupWMClass").is_some_and(|c| c.eq_ignore_ascii_case(class)) {
            Some(1)
        } else if last(id).eq_ignore_ascii_case(class) || last(class).eq_ignore_ascii_case(id) {
            // "org.gnome.Nautilus" and "nautilus", either way round.
            Some(2)
        } else {
            None
        }
    }

    /// A key of the entry itself, not of the actions listed after it.
    fn value<'a>(entry: &'a str, key: &str) -> Option<&'a str> {
        entry
            .lines()
            .map(str::trim)
            .skip_while(|line| *line != "[Desktop Entry]")
            .skip(1)
            .take_while(|line| !line.starts_with('['))
            .filter_map(|line| line.split_once('='))
            .find(|(name, _)| name.trim() == key)
            .map(|(_, value)| value.trim())
            .filter(|value| !value.is_empty())
    }
}

#[cfg(test)]
mod tests {
    use std::path::Path;
    use std::sync::Arc;
    use std::time::Duration;

    use super::*;

    #[test]
    fn a_window_class_leads_to_its_desktop_entry() {
        let root = std::env::temp_dir().join(format!("pasto-ui-icons-{}", std::process::id()));
        let (own, shared) = (root.join("own"), root.join("shared"));
        let write = |dir: &Path, name: &str, lines: &str| {
            let path = dir.join("applications").join(name);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(&path, format!("[Desktop Entry]\n{lines}\n")).unwrap();
            path
        };
        let files = write(&shared, "org.gnome.Nautilus.desktop", "Icon=files");
        let editor = write(&shared, "code.desktop", "Icon=code\nStartupWMClass=Code - OSS");
        let nested = write(&shared, "kde/okular.desktop", "Icon=okular");
        write(&shared, "firefox.desktop", "Icon=firefox");
        let browser = write(&own, "firefox.desktop", "Icon=my-firefox");
        write(&shared, "plain.desktop", "Name=Plain\n[Desktop Action new]\nIcon=new");

        let dirs = [own, shared];
        let find = |class| desktop::entry(class, &dirs);
        assert_eq!(find("org.gnome.Nautilus"), Some(files.clone()));
        assert_eq!(find("nautilus"), Some(files));
        assert_eq!(find("code - oss"), Some(editor));
        assert_eq!(find("okular"), Some(nested));
        // The user's own entry wins, and a longer class still finds it.
        assert_eq!(find("Firefox"), Some(browser.clone()));
        assert_eq!(find("org.mozilla.firefox"), Some(browser));
        // An action's icon isn't the app's.
        assert_eq!(find("plain"), None);
        assert_eq!(find("unknown"), None);
        std::fs::remove_dir_all(root).unwrap();
    }

    /// Polls until `app` is settled, and says whether there was ever something new to show.
    fn settle(icons: &mut AppIcons, app: &str) -> bool {
        let cache = ImageCache::new(Arc::new(|| {}));
        icons.ask(app, &(Arc::new(|| {}) as Waker));
        for _ in 0..2000 {
            let new = icons.poll(&cache);
            if matches!(icons.0[app], Icon::Here(_) | Icon::Missing) {
                return new;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        panic!("{app} never settled");
    }

    #[test]
    fn an_app_that_is_not_installed_has_no_icon() {
        let mut icons = AppIcons::default();
        assert!(!settle(&mut icons, "com.example.pasto-no-such-app"));
        assert!(icons.get("com.example.pasto-no-such-app").is_none());
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn a_bundle_id_leads_to_the_app_and_its_icon() {
        let finder = find("com.apple.finder");
        assert_eq!(finder, Some("/System/Library/CoreServices/Finder.app".into()));
        let mut icons = AppIcons::default();
        assert!(settle(&mut icons, "com.apple.finder"));
        assert!(icons.get("com.apple.finder").is_some());
    }
}
