<div align="center">

<img src="assets/PastoIcon.png" width="132" alt="Pasto App Icon" />

# Pasto

### Everything you copy — color-coded, searchable, and scriptable right at the bottom of your Mac.

<p>
  <a href="https://github.com/Skeptomenos/pasto/releases/latest">
    <img src="https://img.shields.io/badge/%E2%AC%87%20Download%20DMG-Pasto%20v0.5.5-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download Pasto DMG" />
  </a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B%20Universal-1D2438?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14+ Universal" />
  <img src="https://img.shields.io/badge/CLI%20%2B%20MCP-pasto%20Unix%20Socket-30D158?style=for-the-badge&logo=gnubash&logoColor=white" alt="pasto CLI + MCP" />
  <img src="https://img.shields.io/badge/Privacy-100%25%20On--Device-FF9F0A?style=for-the-badge" alt="100% On-Device" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-5856D6?style=for-the-badge" alt="MIT License" />
  </a>
</p>

<br />

<img src="assets/readme/hero-showcase.png" width="100%" alt="Pasto Bottom Drawer Hero Showcase" />

</div>

<br />

## Why Pasto?

Most clipboard managers give you a cramped text dropdown. **Pasto** turns your Mac's clipboard into a tactile, visual workspace docked effortlessly across the bottom of your active display — combining the fluid card aesthetic of [Paste](https://pasteapp.io) with native speed, complete offline privacy, and a first-class Unix-socket CLI (`pasto`) for developers and AI agents.

---

## Six Smart Visual Card Types

Every copy automatically transforms into a `16pt` continuous-corner card tinted after its source macOS application, complete with native app icon badges and rich semantic previews:

| Card Type | What Pasto Shows Automatically |
| :--- | :--- |
| 🟡 **Text & Rich Text** | Clean normalized typography, preserved bold/italic/color runs, search keyword highlights, and live character counts. |
| 🔵 **Code Snippets** | Automatic language/code heuristics with monospaced syntax highlighting and line + character metrics. |
| 🟢 **Web Links** | Background `LinkPresentation` OpenGraph title and hero image previews with clean domain badges. |
| 🔴 **Images + Vision OCR** | Full-bleed Retina thumbnails, floating pixel-dimension pills (`2400 × 1800`), and **on-device Apple Vision OCR** so text inside screenshots is searchable. |
| 🟣 **Color Swatches** | Full-card color swatches (`#HEX`, `rgb()`, `hsl()`) with automatic WCAG luminance contrast for foreground labels. |
| 🔷 **Files & Folders** | Native `QuickLookThumbnailing` previews, Finder icons, file counts, and shortened parent paths. |

<br />

## Colored Pinboards & Instant Power Search

Organize permanent snippets, design tokens, links, and recurring replies into color-coded **Pinboards** — drag any card onto a Pinboard tab, cycle tabs from the keyboard, or press `⌘F` (or simply start typing) to filter across text, custom titles, URLs, filenames, source apps, and **OCR text inside screenshots**.

<div align="center">
  <img src="assets/readme/dark-search-showcase.png" width="100%" alt="Pasto Dark Mode Power Search and Pinboards" />
</div>

<br />

## Quick Look Preview & Sequential Paste Stack

Press `Space` on any card to inspect full scrollable code, extract OCR text from screenshots in one click, or copy `HEX` / `RGB` / `HSL` values. Press `⇧⌘C` to open **Paste Stack** — copy multiple items in sequence and paste them back one by one into forms, PRs, or spreadsheets.

<div align="center">
  <img src="assets/readme/bento-quicklook-stack.png" width="100%" alt="Pasto Quick Look and Paste Stack" />
</div>

<br />

## Built for Terminals, Scripts & AI Agents (`pasto` CLI)

Unlike closed GUI clipboard apps, Pasto ships with **`pasto`** — a sub-millisecond CLI powered by a local Unix domain socket (`~/Library/Application Support/Pasto/pasto.sock`) when `Pasto.app` is running, with automatic direct Core Data SQLite fallback when offline.

<div align="center">
  <img src="assets/readme/bento-cli-settings.png" width="100%" alt="Pasto CLI and Native macOS Settings" />
</div>

```bash
# Add text, piped stdin, images, or files directly into Pasto & Pinboards
pasto add "https://github.com/Skeptomenos/pasto" --title "Pasto Repo" --pinboard "Useful Links"
cat migration.sql | pasto add --title "Prod Migration" --pinboard "Code Snippets" --create --color blue
pasto add --image ./architecture.png --title "System Diagram"

# Power Search & list from the terminal (--kind, --app, --pinboard, --since, --json)
pasto list --limit 15
pasto search "PasteDrawer" --kind code --since week
pasto list --pinboard "Code Snippets" --json

# Pipe raw clipboard content or Vision OCR text straight into shell pipelines
pasto get 1 | pbcopy
pasto get 2 --ocr

# Copy or Paste (⌘V) back into the active or named macOS application
pasto copy 1 --plain
pasto paste 1 --app Safari

# Organize cards, Pinboards & Paste Stack
pasto pin 1 "Important Notes" --create --color yellow
pasto rename 1 "Q4 Release Checklist"
pasto stack push 1 2 3 && pasto stack paste-all --sep comma
pasto status
```

### Built-In MCP Streamable HTTP Server (`http://127.0.0.1:19845/mcp`)

`Pasto.app` hosts a single, always-on **MCP Streamable HTTP** server directly in-process — all local coding agent sessions share one endpoint with zero spawned `stdio` processes, and remote agents on other servers connect seamlessly over SSH port forwards (`ssh -R 19845:127.0.0.1:19845 remote-host`) or Tailscale (delivers copied screenshots as native `image/png` vision blocks alongside Vision OCR):

```json
{
  "mcpServers": {
    "pasto": {
      "type": "http",
      "url": "http://127.0.0.1:19845/mcp"
    }
  }
}
```

---

## Download & Installation

### Option 1 — Download Prebuilt Universal DMG *(Recommended)*

1. Download **[`Pasto-0.5.5.dmg`](https://github.com/Skeptomenos/pasto/releases/latest)** (Universal `arm64` Apple Silicon + `x86_64` Intel, macOS 14 Sonoma or newer — **signed & notarized with Apple Developer ID**).
2. Open the disk image and drag **Pasto** into **Applications**.
3. Launch **Pasto** and press **`⇧⌘V`**! To enable the terminal command, click **Install `'pasto'` CLI** in **Settings → General**.

### Option 2 — Build & Install from Source

```bash
brew install xcodegen
git clone https://github.com/Skeptomenos/pasto.git
cd pasto
make install   # Builds Release Pasto.app -> /Applications & links ~/.local/bin/pasto
```

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⇧⌘V` | Toggle bottom Pasto drawer *(customizable; repeat to cycle Pinboards)* |
| `⇧⌘C` | Open / toggle **Paste Stack** |
| `←` / `→` | Navigate cards horizontally |
| `Tab` or `⌘[` / `⌘]` | Switch between **Clipboard** and **Pinboards** |
| `↩` / `⇧↩` | Paste selected card / Paste as **Plain Text** |
| `⌘1` – `⌘9` | Quick-paste card `1` through `9` |
| `Space` | Toggle **Quick Look** rich preview |
| `⌘F` or `/` or `a–z` | Activate **Power Search** |
| `⌘C` | Copy selected card without pasting |
| `⌘E` / `⌘R` / `⌘N` | Edit text item / Rename card title / New text snippet |
| `⌘P` / `⌫` | Quick-pin card / Remove from Pinboard (or delete in Clipboard) |
| `⌘,` / `Esc` | Open Settings / Dismiss preview, search, or drawer |

---

## Privacy by Design

- **100% Local On-Device Storage** — Stored in `~/Library/Application Support/Pasto/Pasto.sqlite` with owner-only (`0600`) Unix socket permissions. Zero cloud accounts, telemetry, or analytics.
- **Password Manager Protection** — Automatically skips concealed/transient entries from **1Password**, **Bitwarden**, **LastPass**, and `org.nspasteboard.ConcealedType`.
- **Screen-Sharing Privacy** — Toggle *"Show during screen sharing"* off in **Settings → Rules & Privacy** to hide the Pasto drawer, Quick Look, and Paste Stack from Zoom, Meet, Teams, and screen recordings.

---

<div align="center">
  <sub>Forked with appreciation from <a href="https://github.com/matthewpick/pesto-clipboard">matthewpick/pesto-clipboard</a> · Released under the MIT License</sub>
</div>
