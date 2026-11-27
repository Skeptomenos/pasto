# Pasto

<img src="assets/app-icon.png" width="120" alt="Pasto Icon">

**Pasto** is a native macOS clipboard manager reimagined with the signature bottom-drawer shelf, rich visual cards, colored Pinboards, Power Search, Quick Look, and Paste Stack UX inspired by [Paste](https://pasteapp.io), forked from [matthewpick/pesto-clipboard](https://github.com/matthewpick/pesto-clipboard).

## Highlights

- **Slide-Up Liquid Glass Bottom Drawer (`⇧⌘V`)** — Docks cleanly across the bottom of your active display with smooth spring animations and top-edge drag resizing.
- **Rich Visual Cards** — Every copied item becomes a tactile `16pt` rounded card with a vibrant header colored after its source macOS application and displaying the app's native icon:
  - **Text & Rich Text** — Normalized typography, bold/italic/color preservation, search match highlighting, and character count footer.
  - **Code** — Automatic code snippet detection with monospaced syntax highlighting and line/character metrics.
  - **Links** — Automatic `LinkPresentation` webpage title and OpenGraph hero preview fetching with clean domain badges.
  - **Images** — Full-bleed Retina thumbnails with floating pixel-dimension capsules (`2400 × 1800`) and background on-device **Vision OCR** so text inside screenshots is searchable.
  - **Colors** — Full-bleed color swatch cards (`#HEX`, `rgb()`, `hsl()`) with automatic WCAG contrast foreground selection.
  - **Files** — Native `QuickLookThumbnailing` previews and Finder icons with shortened paths.
- **Colored Pinboards** — Organize permanent snippets, links, colors, and templates into color-coded Pinboard tabs. Drag any card directly onto a Pinboard tab or assign items to multiple Pinboards via the `Pin` context submenu.
- **Power Search & Smart Filter Chips (`⌘F` or just start typing)** — Instant search across text, custom card titles, URLs, source apps, filenames, and OCR text inside images, with one-click filter chips for **Content Type**, **Source App**, and **Date**.
- **Quick Look Preview (`Space`)** — Inspect full scrollable text/code, zoomable full-res images with one-click OCR text extraction, color format copy buttons (`HEX`/`RGB`/`HSL`), and live Left/Right arrow navigation.
- **Paste Stack (`⇧⌘C`)** — Collect multiple copies into a floating sequential queue, drag to reorder, reverse order, paste one-by-one, or paste all at once.
- **Compact Mode & Screen-Sharing Privacy** — Scale the bottom drawer down to switch automatically into Compact Mode, and toggle *"Show during screen sharing"* in Settings → Rules & Privacy to hide clipboard history from calls and recordings.
- **`pasto` Command-Line Interface** — Add items from shell pipelines, search with Power Search filters, manage Pinboards, and copy/paste directly from any terminal or agent script (communicates over a fast local Unix domain socket with automatic offline Core Data fallback).

## Command-Line Interface (`pasto`)

`make install` installs `/Applications/Pasto.app` and links `~/.local/bin/pasto` (also installable from **Settings → General → Command Line**).

```bash
# Add text, piped stdin, images, or files (with optional title & Pinboard)
pasto add "https://pasteapp.io" --title "Paste Reference" --pinboard "Useful Links"
cat query.sql | pasto add --title "Analytics Query" --pinboard "Code Snippets"
pasto add --image ./diagram.png --title "Architecture Diagram"
pasto add --file ./report.pdf

# List & Power Search (--kind, --app, --pinboard, --since, --pinned, --json)
pasto list --limit 15
pasto search "auth" --kind code --since week
pasto list --pinboard "Code Snippets" --json

# Read raw content to stdout for shell pipes (1 = newest item, or short ID / UUID)
pasto get 1 | jq .
pasto get 2 --ocr

# Copy or Paste back into the active (or named) macOS app
pasto copy 1 --plain
pasto paste 1 --app Safari

# Organize items & Pinboards
pasto pin 1 "Important Notes" --create
pasto unpin 1 "Important Notes"
pasto rename 1 "Prod Deploy Command"
pasto rm 5
pasto pinboards list
pasto pinboards create "Design Tokens" --color indigo

# Sequential Paste Stack & daemon status
pasto stack push 1 2 3
pasto stack pop
pasto status
```

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `⇧⌘V` | Show / hide bottom Paste drawer (customizable) |
| `⇧⌘C` | Open / toggle Paste Stack (or add selected card to stack) |
| `←` / `→` | Navigate cards horizontally |
| `⌘[` / `⌘]` or `⌘←` / `⌘→` or `Tab` | Switch between Clipboard and Pinboards |
| `↩` | Paste selected card into active app |
| `⇧↩` | Paste selected card as Plain Text |
| `⌘1` – `⌘9` (or `1` – `9`) | Quick Paste card 1 through 9 |
| `Space` | Toggle Quick Look rich preview |
| `⌘F` or `/` or type `a–z` | Activate Power Search |
| `⌘C` | Copy selected card without pasting |
| `⌘E` | Edit text item |
| `⌘R` | Rename card custom title |
| `⌘N` | Create new text snippet item |
| `⌘P` | Quick-pin selected card |
| `⌫` | Remove from Pinboard (in Pinboard) or delete item (in Clipboard) |
| `⌘,` | Open Settings |
| `Esc` | Close Quick Look → clear Search → hide Drawer |

## Building & Testing from Source

### Prerequisites
- macOS 14.0 (Sonoma) or later
- Xcode 15.0 or later
- [XcodeGen](https://github.com/yonaskolb/xcodegen) (`brew install xcodegen`)

### Commands

```bash
make generate      # Generate PestoClipboard.xcodeproj from PestoClipboard/project.yml
make build-debug   # Build Debug app bundle
make build         # Build Release app bundle
make test          # Run full Swift Testing suite
make install       # Build Release and copy to /Applications
make dmg           # Package distributable DMG
```

## Data Storage & Privacy

- Stored locally on-device in `~/Library/Application Support/Pasto/` (Core Data SQLite + external binary data storage).
- Password manager clipboard markers (`1Password`, `Bitwarden`, `LastPass`, `org.nspasteboard.ConcealedType`) are ignored by default.
- Completely offline — only copied HTTP/HTTPS links optionally fetch OpenGraph page titles/thumbnails directly from the target URL on your Mac.

## License

MIT License — forked from [matthewpick/pesto-clipboard](https://github.com/matthewpick/pesto-clipboard).
