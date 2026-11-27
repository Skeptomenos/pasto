# CLAUDE.md

Ownership-ID: Personal

This file provides guidance for AI coding agents working on this repository.

## Project Overview

Pesto Clipboard (Paste Edition) is a macOS clipboard manager built with SwiftUI, AppKit, and Core Data, redesigned with Paste's (`pasteapp.io`) signature bottom-docked Liquid Glass drawer, colored Pinboards, rich visual cards, Power Search, Quick Look preview, and Paste Stack.

## Project Generation (XcodeGen)

The `.xcodeproj` and `.entitlements` are generated from `PestoClipboard/project.yml` and are gitignored:

```bash
make generate       # Generate .xcodeproj from PestoClipboard/project.yml
make build-debug    # Build Debug configuration
make build          # Build Release configuration
make test           # Run full unit & integration test suite
```

## Architecture

### Core Models (`PestoClipboard/PestoClipboard/Models/`)
- `PersistenceController.swift` — Programmatic Core Data schema (`ClipboardItem`, `ClipboardItemContent`, `Pinboard`) with automatic lightweight migration and store recovery.
- `ClipboardItem.swift` — Core Data item storing text, RTF, multi-format images, file URLs, source app metadata (`sourceAppBundleID`, `sourceAppName`, `sourceAppColorHex`), custom title, detected URL/color, OpenGraph link metadata, and Vision OCR text.
- `Pinboard.swift` — Named, color-coded collections (`PinboardColor` 10-swatch palette) with many-to-many `items` relationship.
- `PasteCardKind.swift` — Semantic card classification (`.text`, `.link`, `.image`, `.file`, `.color`, `.code`) and `HistoryDateFilter`.
- `ClipboardItemDecorator.swift` — MainActor UI wrapper with lazy thumbnail, link preview, and QuickLook file thumbnail loading/cleanup.

### Services & Utilities (`Services/`, `Utilities/`)
- `ClipboardMonitor.swift` — Polls `NSPasteboard.general`, filters self/password-manager/ignored-app copies, captures frontmost app metadata via `SourceAppHelper`, generates Retina thumbnails, and feeds `PasteStackManager` when active.
- `ClipboardHistoryManager.swift` — Core Data CRUD for history items and Pinboards, duplicate move-to-top, pruning (preserving pinned items), and multi-field search.
- `MetadataEnrichmentService.swift` — Native `LinkPresentation` (`LPMetadataProvider`) link title/preview fetching, `Vision` (`VNRecognizeTextRequest`) image OCR, and `QuickLookThumbnailing` file previews.
- `SourceAppHelper.swift` — Captures frontmost app info, caches app icons, and extracts vibrant brand header colors from macOS app icons.
- `PasteStackManager.swift` — Sequential FIFO paste queue (`⇧⌘C`) with reorder, reverse, undo, paste-next, and paste-all.
- `ColorParser.swift` & `CodeDetector.swift` — CSS/Hex/RGB/HSL color parsing with WCAG contrast calculation, and code heuristic detection + monospaced syntax highlighting.

### Views (`Views/`)
- `StatusBar/FloatingPanel.swift`, `StatusBarController.swift`, `EventMonitorManager.swift` — Full-width bottom-docked drawer panel with slide-up/down animation, top-edge height resizing, and screen-sharing privacy (`sharingType`).
- `PasteDrawer/TopBarView.swift`, `PowerSearchBar.swift`, `PinboardPopoverViews.swift` — Centered Pinboard tabs with drag-and-drop pinning, expandable Power Search capsule with smart filter chips, and overflow controls.
- `Cards/PasteCardView.swift`, `CardBodyViews.swift`, `CardCarouselView.swift`, `CardContextMenu.swift` — Signature `16pt` Paste cards for all 6 content kinds, horizontal carousel with vertical-scroll-wheel bridge, zero-delay click/double-click, drag-and-drop (`PasteDragSession`), and context menu.
- `Preview/QuickLookPreviewView.swift`, `QuickLookWindowController.swift` — Floating `Space` Quick Look preview synced with arrow-key selection.
- `PasteStack/PasteStackView.swift`, `PasteStackPanelController.swift` — Floating sequential Paste Stack HUD.
- `Modals/ItemModalsController.swift`, `HistoryPopover/EditWindowController.swift` — Rename (`⌘R`), New Text Item (`⌘N`), and Edit (`⌘E`) modals.
- `Preferences/PreferencesView.swift`, `Onboarding/` — 5-tab Paste settings (`General`, `Shortcuts`, `Pinboards`, `Rules & Privacy`, `Storage`) and setup wizard.

## Concurrency Note

`SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` is set on the `PestoClipboard` target in `PestoClipboard/project.yml`. Mark pure background helpers `nonisolated` explicitly.
