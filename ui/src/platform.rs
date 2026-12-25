//! What differs between Linux and macOS. State carries a `Platform` so scenes can show either
//! system's wording; anything that calls the system uses `cfg` where it does so.

use std::path::{Path, PathBuf};
use std::sync::LazyLock;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[cfg_attr(not(any(test, debug_assertions)), allow(dead_code))]
pub enum Platform {
    Linux,
    Mac,
}

impl Platform {
    pub const HERE: Self = if cfg!(target_os = "macos") { Self::Mac } else { Self::Linux };

    /// Labels a chord written as `mod+shift+v`: `⇧⌘V` on macOS, `Ctrl+Shift+V` elsewhere.
    pub fn chord(self, chord: &str) -> String {
        let (modifiers, key) = chord.rsplit_once('+').unwrap_or(("", chord));
        let has = |name: &str| modifiers.split('+').any(|m| m == name);
        let mac = self == Self::Mac;
        let mut label = String::new();
        // Each system lists modifiers in its own order.
        let order: &[(&str, &str)] = if mac {
            &[("shift", "⇧"), ("mod", "⌘")]
        } else {
            &[("mod", "Ctrl+"), ("shift", "Shift+")]
        };
        for (name, shown) in order {
            if has(name) {
                label.push_str(shown);
            }
        }
        match key {
            "left" => label.push('←'),
            "right" => label.push('→'),
            "enter" => label.push_str(if mac { "↩" } else { "Enter" }),
            "delete" => label.push_str(if mac { "⌫" } else { "Backspace" }),
            "escape" => label.push_str("Esc"),
            "space" => label.push_str("Space"),
            "tab" => label.push_str("Tab"),
            key => label.push_str(&key.to_uppercase()),
        }
        label
    }

    pub fn reveal_label(self) -> &'static str {
        match self {
            Self::Linux => "Show in File Manager",
            Self::Mac => "Reveal in Finder",
        }
    }
}

/// The line that opens the drawer from Hyprland, in the language its config is written in.
pub fn hyprland_bind() -> &'static str {
    static LUA: LazyLock<bool> = LazyLock::new(|| {
        let config = std::env::var_os("XDG_CONFIG_HOME").filter(|dir| !dir.is_empty());
        let config =
            config.map(PathBuf::from).or_else(|| Some(std::env::home_dir()?.join(".config")));
        config.is_some_and(|dir| dir.join("hypr/hyprland.lua").is_file())
    });
    if *LUA {
        r#"hl.bind("SUPER + SHIFT + V", hl.dsp.exec_cmd("pasto open"))"#
    } else {
        "bind = SUPER SHIFT, V, exec, pasto open"
    }
}

/// The time in Unix seconds.
pub fn now() -> i64 {
    std::time::UNIX_EPOCH.elapsed().map_or(0, |since| since.as_secs() as i64)
}

/// `$PASTO_SOCKET_PATH`, else the platform's default.
pub fn socket_path() -> PathBuf {
    let set = |name| std::env::var_os(name).filter(|value| !value.is_empty());
    if let Some(path) = set("PASTO_SOCKET_PATH") {
        return path.into();
    }
    let base = set(if cfg!(target_os = "macos") { "HOME" } else { "XDG_RUNTIME_DIR" });
    default_socket_path(Platform::HERE, Path::new(&base.unwrap_or_else(|| "/nonexistent".into())))
}

/// `base` is `$HOME` on macOS and `$XDG_RUNTIME_DIR` on Linux.
fn default_socket_path(platform: Platform, base: &Path) -> PathBuf {
    base.join(match platform {
        Platform::Linux => "pasto/pasto.sock",
        Platform::Mac => "Library/Application Support/Pasto/pasto.sock",
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chords_read_as_each_system_writes_them() {
        assert_eq!(Platform::Mac.chord("mod+shift+v"), "⇧⌘V");
        assert_eq!(Platform::Linux.chord("mod+shift+v"), "Ctrl+Shift+V");
        assert_eq!(Platform::Mac.chord("mod+1"), "⌘1");
        assert_eq!(Platform::Linux.chord("mod+1"), "Ctrl+1");
        assert_eq!(Platform::Mac.chord("shift+enter"), "⇧↩");
        assert_eq!(Platform::Linux.chord("space"), "Space");
    }

    #[test]
    fn default_sockets_match_the_contract() {
        assert_eq!(
            default_socket_path(Platform::Linux, Path::new("/run/user/1000")),
            Path::new("/run/user/1000/pasto/pasto.sock")
        );
        assert_eq!(
            default_socket_path(Platform::Mac, Path::new("/Users/sam")),
            Path::new("/Users/sam/Library/Application Support/Pasto/pasto.sock")
        );
    }
}
