# Pasto rewrite contract (Blood + Rune)

Targets: Linux/Wayland and macOS 15+ on Apple Silicon, from the same code. The Swift app under `PestoClipboard/` is the behavioural
reference and is not modified.

| Part | Path | Language | Owns |
| --- | --- | --- | --- |
| `pasto` | `core/` | Blood 0.0.22 | store, commands, capture, socket server, CLI, MCP |
| `pasto-ui` | `ui/` | Rust + Rune (pinned rev) | drawer, cards, search, preview, stack, modals, settings |

`pasto-ui` never opens the database or the clipboard. It only talks to the socket.

## Paths

- Store: `$PASTO_STORE_PATH`, else
  - Linux: `${XDG_DATA_HOME:-~/.local/share}/pasto/pasto.sqlite`
  - macOS: `~/Library/Application Support/Pasto/history.sqlite`. Never `pasto.sqlite`: on a
    case-insensitive volume that is the Swift app's Core Data store, `Pasto.sqlite`.
- Socket: `$PASTO_SOCKET_PATH`, else (mode 0600, parent 0700)
  - Linux: `$XDG_RUNTIME_DIR/pasto/pasto.sock`
  - macOS: `~/Library/Application Support/Pasto/pasto.sock`, as in the Swift app. Refuse to start
    with a clear message if the Swift app is already listening there.
- Tests always set both variables to a temporary directory. Never touch the real clipboard in tests.

## Wire format

One JSON object per line, then a one-line JSON reply, then close: the same as
`PastoIPCProtocol.swift` / `PastoIPCTransport.swift`. Keys are camelCase, absent optionals are
omitted, dates are ISO 8601 UTC with whole seconds, IDs are lowercase UUIDs. Requests are capped
at 32 MiB. Commands, fields, messages and errors match `PastoCommandExecutor.swift`, replacing
macOS-only wording where it does not apply.

### Additions for the UI

| Command | Request | Reply |
| --- | --- | --- |
| `settingsGet` | none | `settings` object |
| `settingsSet` | `settings` object holding only changed keys | full `settings` object |
| `thumbnail` | `targets: [id]` | `rawImageBase64` (PNG or JPEG, longest side at most 560 px) |
| `editText` | `targets: [id]`, `text` | `item` |
| `pinboardMove` | `pinboard`, `position` (1-based) | `pinboards` |
| `stackRemove` | `targets: [id]` | `stack` |
| `stackMove` | `targets: [id]`, `position` (1-based) | `stack` |
| `subscribe` | none | connection stays open; one `{"event": ...}` line per change |

Events: `itemsChanged`, `pinboardsChanged`, `stackChanged`, `settingsChanged`, `openDrawer`,
`closeDrawer`. They carry no payload; the UI re-reads what it needs. `openDrawer` fails with a
clear error when no UI is subscribed.

Items also carry `sourceAppColorHex` (optional). `settings` uses the key names, defaults and
clamps in `SettingsManager.swift` and `Constants.swift`, plus `linkPreviewsEnabled` (default `true`):
when it's off, Pasto never opens a copied link. `shortcuts` lists the changed shortcuts as
`name=chord`, such as `search=alt+k`; the daemon only keeps them, and `ui/src/shortcuts.rs` has the
names.

## Platform mapping

| Need | macOS (Blood, `objc` package) | Linux |
| --- | --- | --- |
| Watch and read clipboard | `NSPasteboard` change count, every 0.5 s | `wl-paste --watch`, `wl-paste` |
| Write clipboard | `NSPasteboard` with the Pasto marker type | `wl-copy` |
| Skip passwords | concealed types, as in `ClipboardMonitor.swift` | `x-kde-passwordManagerHint` = `secret` |
| Frontmost app | `NSWorkspace` | `hyprctl activewindow -j`; absent when unavailable |
| Paste keystroke | `CGEvent` Cmd+V, needs Accessibility permission | `wtype`, 150 ms after the drawer closes |
| OCR | Vision | `tesseract` when installed |
| Drawer | Rune non-activating `NSPanel` | Rune `wlr-layer-shell` |
| Open shortcut | Rune global shortcut, Shift+Cmd+V | Hyprland bind running `pasto open` |
| Primary modifier | Cmd | Ctrl |

macOS code lives in files of its own, selected per target, so neither platform links the other's
libraries. On macOS, `pasto import-legacy` copies history from the Swift app's `Pasto.sqlite`,
opened read-only and never modified.

Commands are run with argument lists, never through a shell. Clipboard content goes over stdin,
never in arguments. All platform calls sit behind Blood services so tests can replace them.

## Checks

- Blood: `blood check && blood lint && blood test`
- Rune: `cargo clippy --all-targets -- -D warnings && cargo test`, plus headless `--snap` renders
- Source `~/.local/opt/pasto-env.sh` first. Run one heavy build at a time.
- macOS from Linux: `blood build pasto.main --target macos-arm64 --emit ir` and
  `cargo check --target aarch64-apple-darwin`. These only prove it compiles. Anything not run on a
  real Mac is reported as untested.
