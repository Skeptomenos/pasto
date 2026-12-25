//! Starts the `pasto` daemon that ships with this program: next to it, or in the resources of
//! Pasto.app, where `rune bundle` puts it. Where they are installed apart, the user starts it.

use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;

static CHILD: Mutex<Option<Child>> = Mutex::new(None);

pub fn start_if_bundled(socket: &Path) {
    let Some(program) = std::env::current_exe().ok().and_then(|own| bundled(&own)) else { return };
    if UnixStream::connect(socket).is_ok() {
        return;
    }
    match Command::new(&program).arg("daemon").stdin(Stdio::null()).spawn() {
        Ok(child) => *CHILD.lock().unwrap() = Some(child),
        Err(error) => eprintln!("pasto-ui: can't start {}: {error}", program.display()),
    }
}

/// The daemon that came with the program at `own`.
fn bundled(own: &Path) -> Option<PathBuf> {
    let folder = own.parent()?;
    let places = [folder.join("pasto"), folder.with_file_name("Resources").join("pasto")];
    places.into_iter().find(|program| program.is_file())
}

/// Ends the daemon this process started, if any.
pub fn stop() {
    if let Some(mut child) = CHILD.lock().unwrap().take() {
        // SIGTERM lets it finish writing; `Child::kill` would not.
        let ended = Command::new("kill").arg(child.id().to_string()).status();
        if ended.is_ok_and(|status| status.success()) {
            child.wait().ok();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_the_daemon_beside_the_program_or_in_the_app_bundle() {
        let root = std::env::temp_dir().join(format!("pasto-ui-bundled-{}", std::process::id()));
        let contents = root.join("Pasto.app/Contents");
        std::fs::create_dir_all(contents.join("MacOS")).unwrap();
        std::fs::create_dir_all(contents.join("Resources")).unwrap();
        let own = contents.join("MacOS/pasto-ui");
        assert_eq!(bundled(&own), None);
        std::fs::write(contents.join("Resources/pasto"), "").unwrap();
        assert_eq!(bundled(&own), Some(contents.join("Resources/pasto")));
        std::fs::write(contents.join("MacOS/pasto"), "").unwrap();
        assert_eq!(bundled(&own), Some(contents.join("MacOS/pasto")));
        std::fs::remove_dir_all(root).unwrap();
    }
}
