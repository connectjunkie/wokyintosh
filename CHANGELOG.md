# Changelog

## 1.1.0 — 2026-12

First release of the fork by Justin Clarke-Salt.

### Added
- Xcode view with live activity, build progress and the last build and test results
- Launch at Login menu item
- Full-screen dashboard on the Wokyis display
- Bundled ChicagoFLF font

### Changed
- Memory usage matches Activity Monitor
- The network meter uses a logarithmic scale
- Playback controls are drawn as icons
- Releases are signed with a Developer ID and notarized by Apple
- The bundle identifier is now `com.clarkesalt.wokyintosh`

### Fixed
- Crash when the CPU tick counters wrap
- Incorrect track times in locales that use a decimal comma
- Overlapping weather lookups, and slow recovery after starting offline
- Now Playing stalls caused by slow artwork or an unresponsive player
- Blank dashboard after the web content process stops

## 1.0.0 — 2026-09

Initial public release.

### Added
- Native macOS application shell
- Live CPU, RAM, SSD and network monitoring
- Apple Music and Spotify Now Playing support
- Album artwork
- Local weather
- Automatic system-based light/dark appearance
- Retro Macintosh-inspired dashboard
- Short startup sequence
- Wokyintosh app icon

### Notes
- Requires macOS 13 or later.
- This release is ad-hoc signed and is not Apple-notarized.
