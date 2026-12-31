<div align="center">

<img src="assets/wokyintosh-icon.png" width="180" alt="Wokyintosh app icon">

# Wokyintosh

### A retro Macintosh-inspired system monitor for macOS.

A small native macOS dashboard for live system stats, weather, and Now Playing — designed to feel at home on a retro Mac-inspired setup.

[**Download Wokyintosh 1.1.0**](https://github.com/connectjunkie/wokyintosh/releases/tag/v1.1.0)

</div>

> **This is a fork** by Justin Clarke-Salt of the original [Wokyintosh](https://github.com/SalarFarahani/Wokyintosh) by Salar Farahani. The download links point to this fork's release, which is signed and notarized.

<p align="center">
  <img src="assets/wokyintosh-dashboard-light.png" alt="Wokyintosh dashboard in light mode">
  <br>
  <img src="assets/wokyintosh-dashboard-dark.png" alt="Wokyintosh dashboard in dark mode">
</p>

---

## Why I built Wokyintosh

After several months of owning a **Wokyis M5 Retro Dock Station**, I still couldn't find the dashboard/widget I actually wanted for its display — not even a paid one.

So I decided to build it myself.

With the help of **ChatGPT** and a vibe-coding approach, that idea became **Wokyintosh**: a small native macOS system monitor designed around the kind of retro dashboard I wanted to see on my own setup.

It started as a personal project for my M5 Retro Dock Station, but I decided to make it public in case other Mac users were looking for something similar.

> Wokyintosh — A Mac System Monitor for Team Wokyis, by Salar Farahani ;-)

## Features

- Live CPU usage
- Live RAM usage
- SSD usage
- Network activity
- Apple Music Now Playing
- Spotify Now Playing
- Xcode development view: live activity, build progress, last build and test results
- Album artwork
- Local weather
- Automatic light / dark appearance following macOS
- Optional launch at login (**Wokyintosh** menu → **Launch at Login**)
- Short classic-Mac-inspired startup screen
- Retro Macintosh-inspired interface
- Native macOS app built with AppKit + WebKit

## Download

### Latest release

**[Download Wokyintosh 1.1.0](https://github.com/connectjunkie/wokyintosh/releases/tag/v1.1.0)**

Requires **macOS 13 Ventura or later** on a Mac with Apple silicon.

### Installation

1. Download `Wokyintosh-1.1.0-macOS.zip` from the latest release.
2. Extract the ZIP.
3. Move `Wokyintosh.app` to your Applications folder.
4. Open Wokyintosh.

### Signed and notarized

This fork's releases are signed with Justin Clarke-Salt's Apple Developer ID and **notarized by Apple**, so macOS opens them without a Gatekeeper workaround. The first time, macOS may ask you to confirm that you want to open an app downloaded from the internet.

## Permissions

Wokyintosh may request:

- **Location** — used to display local weather.
- **Automation access** — used to read Now Playing information from Apple Music or Spotify.
- **Accessibility access** (only if you use Xcode) — used to read the activity, scheme and run destination from the Xcode toolbar. While Xcode is open its view replaces Now Playing. Build and test results are read from Xcode's DerivedData folder.

## Privacy

Wokyintosh is designed to run locally on your Mac.

- System statistics are read locally.
- No Wokyintosh account is required.
- Wokyintosh does not include analytics.
- Weather uses your approximate location when permission is granted.
- Playback information is read locally through macOS automation.

## Build from source

If you'd rather build Wokyintosh yourself:

1. Clone or download this repository.
2. Run `Build Wokyintosh.command`.
3. The resulting app will be created at `build/Wokyintosh.app`.

The current build workflow uses Apple's Command Line Tools and does not require the full Xcode application.

## Built with

- Swift
- AppKit
- WebKit / WKWebView
- Core Location
- Native macOS system APIs
- AppleScript integration for Apple Music and Spotify
- ChatGPT-assisted vibe coding

## Roadmap

Some ideas for future versions:

- User-configurable settings
- Manual theme controls
- Better display and window controls
- More dashboard customization
- Easier installation and distribution
- Further UI polish

## Feedback

Found a bug or have an idea?

Use [GitHub Issues](https://github.com/connectjunkie/wokyintosh/issues).

Bug reports, feature requests, and suggestions are welcome.

## License

Wokyintosh is released under the [MIT License](LICENSE). The changes in this fork, by Justin Clarke-Salt, are released under the same license.

---

<div align="center">

Made for macOS by **Salar Farahani**

Fork maintained by **Justin Clarke-Salt**

</div>
