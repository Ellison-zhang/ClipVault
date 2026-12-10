# ClipVault Design Specification

**Date:** 2026-12-10  
**Platform:** macOS 14+ (Apple Silicon / Universal)  
**Tech Stack:** Pure Native Swift + AppKit + SwiftUI + System SQLite3 (zero third-party dependencies)

## 1. Goals & Background

ClipVault is a lightweight, fully local, zero-network, Spotlight/Raycast-style clipboard manager for macOS designed to replace legacy Paste.app while eliminating its failure modes:
- No CoreData `$TMPDIR/.LINKS` external-data failures after long uptimes.
- No stale persisted window frames (always opens centered on the active mouse screen).
- No silent Direct Paste failures (explicit `AXIsProcessTrusted()` detection, graceful copy fallback + HUD toast, and live permission polling).
- Clean coexistence with `PopClip`, password managers, and cross-device clipboard tools via standard `nspasteboard.org` transient/concealed filtering.
- Lossless read-only importer for existing `Paste.db` history.

## 2. Architecture

### ClipVaultCore (Library Target)
1. **ClipModels**: `ClipKind` (`text`, `code`, `link`, `color`, `image`, `file`), `ClipItem`, `ClipFilter`, `ShortcutConfig`, `AppSettings`, `ParsedColor`.
2. **ContentClassifier**: Pure functions for classifying clipboard content (color hex/rgb/hsl, URL, code snippet, plain text), generating concise summaries, and computing SHA-256 content hashes.
3. **BlobStore**: Content-addressed binary storage under `~/Library/Application Support/ClipVault/blobs/<sha256>.dat` using atomic writes within the same directory (never `$TMPDIR`).
4. **ClipDatabase**: Thread-safe SQLite3 WAL database under `~/Library/Application Support/ClipVault/clipvault.sqlite` with deduplication by `content_hash`, pinning, multi-token substring search (CJK & Latin), category filtering, retention pruning, and orphan blob cleanup.
5. **ClipboardMonitor**: Lightweight 0.35s `NSPasteboard.general.changeCount` poller with self-write suppression, transient/concealed type filtering, and ignored-app filtering.
6. **PasteEngine**: Writes selected item (full fidelity or plain text) to `NSPasteboard.general`, restores previous `frontmostApplication`, posts `⌘V` via `CGEvent` when Accessibility is granted, and returns an explicit `PasteOutcome` (`.pastedDirectly`, `.copiedOnlyNeedsAccessibility`, `.copiedOnlyByRequest`).
7. **HotKeyManager**: Carbon `RegisterEventHotKey` global shortcut handler (default `⇧⌘V`, configurable).
8. **PasteImporter**: Read-only migration tool decoding `~/Library/Application Support/Paste/Paste.db` and `.Paste_SUPPORT/_EXTERNAL_DATA` (`NSKeyedArchiver` `PasteCore.PasteboardItem` archives) into `ClipDatabase` + `BlobStore`.
9. **SettingsStore & LaunchAgentManager**: `UserDefaults` persistence and `~/Library/LaunchAgents/com.ellison.clipvault.plist` autostart management.

### ClipVault (UI Executable Target)
- **ClipVaultApp**: `NSApplicationDelegate`, menu bar status item (`NSStatusItem`), floating `NSPanel` controller, Accessibility status watcher, HUD toast overlay, and Settings window.
- **FloatingPanel**: Non-activating borderless `NSPanel` dynamically positioned on the screen containing `NSEvent.mouseLocation`, with IME-aware local keyboard monitor (`↑/↓`, `Return`, `⇧Return`, `⌘1~9`, `⌘P`, `⌘⌫`, `Tab`, `Esc`).
- **SpotlightPanelView & PreviewPaneView**: Three-part Raycast/Spotlight interface with native `NSVisualEffectView` vibrancy, search input, category pills, left history list, right rich preview pane, and bottom status/shortcut bar.
- **SettingsView**: Native tabbed settings for General, Shortcuts, Privacy/Blacklist, Storage/Retention, Accessibility guide, and one-click Paste.app history import.
