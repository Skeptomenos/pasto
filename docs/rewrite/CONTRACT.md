# Pasto rewrite contract (Blood + Rune)

Target: Linux/Wayland first. The Swift app under `PestoClipboard/` is the behavioural
reference and is not modified.

| Part | Path | Language | Owns |
| --- | --- | --- | --- |
| `pasto` | `core/` | Blood 0.0.22 | store, commands, capture, socket server, CLI, MCP |
| `pasto-ui` | `ui/` | Rust + Rune (pinned rev) | drawer, cards, search, preview, stack, modals, settings |

`pasto-ui` never opens the database or the clipboard. It only talks to the socket.

## Paths

- Store: `$PASTO_STORE_PATH`, else `${XDG_DATA_HOME:-~/.local/share}/pasto/pasto.sqlite`
- Socket: `$PASTO_SOCKET_PATH`, else `$XDG_RUNTIME_DIR/pasto/pasto.sock` (mode 0600, parent 0700)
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
clamps in `SettingsManager.swift` and `Constants.swift`.

## Linux platform mapping

| macOS | Linux |
| --- | --- |
| NSPasteboard polling | `wl-paste --watch`; read with `wl-paste`, write with `wl-copy` |
| Concealed pasteboard types | `x-kde-passwordManagerHint` = `secret` |
| Frontmost app | `hyprctl activewindow -j`; absent when unavailable |
| Simulated Cmd+V | `wtype`, 150 ms after the drawer closes |
| Vision OCR | `tesseract` when installed |

Commands are run with argument lists, never through a shell. Clipboard content goes over stdin,
never in arguments. All platform calls sit behind Blood services so tests can replace them.

## Checks

- Blood: `blood check && blood lint && blood test`
- Rune: `cargo clippy --all-targets -- -D warnings && cargo test`, plus headless `--snap` renders
- Source `~/.local/opt/pasto-env.sh` first. Run one heavy build at a time.
