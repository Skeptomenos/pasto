# Pasto's interface

The drawer, the Paste Stack and the settings window, in Rust with [Rune](https://github.com/anomalyco/rune).
It runs on macOS 15 or later (Apple silicon) and on Linux with Wayland. The `pasto` daemon in
`../core` owns the clipboard and the history; this program only talks to its socket, as described in
[`CONTRACT.md`](../docs/rewrite/CONTRACT.md).

## Hyprland

Add these lines to your Hyprland config, with any keys you like:

```
exec-once = pasto daemon
exec-once = pasto-ui
bind = SUPER SHIFT, V, exec, pasto open
```

Or, where the config is `hyprland.lua`:

```lua
hl.on("hyprland.start", function() hl.exec_cmd("pasto-ui") end)
hl.bind("SUPER + SHIFT + V", hl.dsp.exec_cmd("pasto open"))
```

If `pasto` is in the same folder as `pasto-ui`, `pasto-ui` starts the daemon itself.

## Shortcuts

| macOS | Linux | Action |
| :--- | :--- | :--- |
| `⇧⌘V` | your `pasto open` bind | Open or close the drawer, or move to the next Pinboard (a setting) |
| `⇧⌘C` | `Ctrl+Shift+C` in the drawer | Open or close the Paste Stack |
| `←` `→` | the same | Move between cards |
| `Tab`, `⌘[` `⌘]` | `Tab`, `Ctrl+[` `Ctrl+]` | Switch Pinboards |
| `↩`, `⇧↩` | `Enter`, `Shift+Enter` | Paste, or paste as plain text |
| `⌘1` – `⌘9` | `Ctrl+1` – `Ctrl+9` | Paste that card |
| `Space` | the same | Quick Look |
| `⌘F`, `/` or a letter | `Ctrl+F`, `/` or a letter | Search |
| `⌘C` | `Ctrl+C` | Copy without pasting |
| `⌘E`, `⌘R`, `⌘N` | `Ctrl+E`, `Ctrl+R`, `Ctrl+N` | Edit, rename, new text item |
| `⌘P`, `⌫` | `Ctrl+P`, `Backspace` | Pin, or unpin (deletes in Clipboard) |
| `⌘,`, `Esc` | `Ctrl+,`, `Esc` | Settings; close the preview, search or drawer |

Everything but the arrows, `Tab`, `↩`, `⌫`, `Esc` and `⌘,` can be changed in Settings → Shortcuts:
click the keys and press new ones.

## Working on it

```sh
cargo test                                          # drives every surface against a fake daemon
cargo clippy --all-targets -- -D warnings
./snap.sh /tmp/shots dark                           # every scene as a PNG
./snap.sh /tmp/shots light home stack general-mac   # only these
```

None of these open a window or touch the clipboard. Scenes are in each surface's `scenes.rs`; those
ending in `-mac` show the macOS wording on any system. `scripts/drawer.json` walks through the
drawer, and `--at` picks the moment to look at:

```sh
target/debug/pasto-ui --window drawer --scene home --size 1440x900 \
  --script scripts/drawer.json --at 3.2 --snap /tmp/drag.png
```

## Pasto.app

On a Mac, build the daemon to `../core/pasto`, then run this here:

```sh
MACOSX_DEPLOYMENT_TARGET=15.0 rune bundle
```

`rune` is the CLI in the Rune repository. With a custom `CARGO_TARGET_DIR`, also pass
`--bin-path "$CARGO_TARGET_DIR/release/pasto-ui"`.

The app gets an ad-hoc signature, and macOS then forgets the Accessibility permission with every
build. It keeps it for apps signed with a certificate. The daemon has to be signed first, because
it's in `Contents/Resources`, the only place `rune bundle` puts extra files:

```sh
sign() { codesign --force --options runtime --timestamp --sign "Developer ID Application" "$@"; }
sign --identifier com.pasto.app.daemon Pasto.app/Contents/Resources/pasto
sign Pasto.app
```
