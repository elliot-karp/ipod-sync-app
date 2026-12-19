# iPod Sync

[![CI](https://github.com/elliot-karp/ipod-sync-app/actions/workflows/ci.yml/badge.svg)](https://github.com/elliot-karp/ipod-sync-app/actions/workflows/ci.yml)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20(Apple%20Silicon)-111318)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138)
![License](https://img.shields.io/badge/license-MIT-1ED760)

A native, self-contained macOS SwiftUI application (`iPod Sync.app`) and CLI (`ipodsync-cli`) for syncing Spotify playlists, local audio, and bookmarked podcasts directly onto **iPod 4th Generation (`M9268` / `A1059`)** and classic Click-Wheel iPods — with no Finder sync, Apple Music, Python, Electron, or Homebrew setup required.

---

## Features

- **Direct-on-iPod `iTunesDB` Engine (`IPodCore`)**
  - Reads and writes unsigned binary `iTunesDB` databases directly on the mounted iPod volume, including bootstrapping freshly restored **0-song** iPods from scratch.
  - Prevents macOS `AMPDeviceDiscoveryAgent` from auto-unmounting iPods that have *"Enable disk use"* disabled via `DiskArbitration`.
  - Creates timestamped `iTunesDB` safety backups in `~/Library/Application Support/iPod Sync/Backups/` before every write.
  - Supports **4th-Gen Podcast Bookmarking** (`rememberPlaybackPosition = 1`, `skipWhenShuffling = 1`) and **1-click Back Up to Mac** organized automatically into playlist folders.

- **Spotify OAuth 2.0 PKCE Browser (`SpotifyAudioKit`)**
  - Read-only PKCE browser sign-in (`http://127.0.0.1:8888/callback`) — no `CLIENT_SECRET` required.
  - Browse **Liked Songs** and personal playlists with `O(1)` **`✓ On iPod`** deduplication (`iPod_Control/iTunes/ipodsync-meta.json`).
  - **1:1 Playlist Mirroring** keeps linked Spotify playlists in sync without deleting tracks from `All Songs` or modifying custom iPod playlists.

- **Parallel 4th-Gen Audio Pipeline & Built-In Player**
  - Decoupled parallel ISRC/title matcher feeding a multi-worker downloader with automatic candidate fallback, failure reasons, and 1-click retry.
  - Encodes YouTube's high-bitrate Opus master stream directly into 4th-Gen bulletproof **`192 kbps` CBR `44.1 kHz` LAME MP3** (`-b:a 192k -q:a 0` with `-1.5 dB` peak headroom and ID3v2.3 metadata) for glitch-free playback on 2004 Click-Wheel decoders.
  - Built-in audio player (`AVPlayer`) to preview and scrub any song or podcast directly off the connected iPod.
  - Built-in **GitHub Releases self-updater** and in-place **`yt-dlp` engine updater** (`⌘,` -> **Updates**).

---

## Install

1. Download **`iPod Sync.dmg`** from the [**Latest Release**](https://github.com/elliot-karp/ipod-sync-app/releases/latest).
2. Drag **iPod Sync** into **Applications**.
3. On first launch, if macOS says *“iPod Sync” Not Opened*, click **Done**, then open **System Settings → Privacy & Security → Open Anyway** (only needed once — future updates install automatically inside the app):

![How to Open First Time](Resources/How%20to%20Open%20First%20Time.png)

---

## Build from Source

### Prerequisites
- macOS 14+ (Apple Silicon `arm64`)
- Xcode 16+ / Swift 6.0 toolchain

### 1. Helper Binaries (`yt-dlp` & `ffmpeg`)
Place standalone `yt-dlp` and static `arm64` `ffmpeg` binaries in `Resources/bin/` before bundling a standalone `.app`/`.dmg` (development builds and `swift test` also fall back to `/opt/homebrew/bin`):

```bash
mkdir -p Resources/bin
curl -L https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos -o Resources/bin/yt-dlp
curl -L "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffmpeg.zip" -o /tmp/ffmpeg.zip
unzip -o /tmp/ffmpeg.zip -d Resources/bin && chmod +x Resources/bin/yt-dlp Resources/bin/ffmpeg
```

### 2. Spotify Developer App Setup (Optional for Custom Builds)
1. Create an app at [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) and add Redirect URI:
   ```text
   http://127.0.0.1:8888/callback
   ```
2. Save your 32-character Client ID to `.spotify-client-id` (gitignored) so `bundle.sh` stamps it into `Info.plist`, or configure it at runtime in `Settings` (`⌘,`):
   ```bash
   echo "YOUR_SPOTIFY_CLIENT_ID" > .spotify-client-id
   ```

### 3. Test & Package
```bash
# Run unit test suite (IPodCoreTests & SpotifyAudioKitTests)
swift test

# Build release .app and .dmg -> build/iPod Sync.app & build/iPod Sync.dmg
./scripts/make-dmg.sh
open "build/iPod Sync.app"
```

---

## CLI (`ipodsync-cli`)

```bash
swift build -c release --product ipodsync-cli

.build/release/ipodsync-cli status
.build/release/ipodsync-cli list --playlists
.build/release/ipodsync-cli add-music --playlist "Road Trip" ~/Music/*.m4a
.build/release/ipodsync-cli add-podcasts ~/Downloads/Podcasts/*.mp3
.build/release/ipodsync-cli organize-backup ~/Documents/ipod-backup
.build/release/ipodsync-cli eject
```

---

## Architecture

| Target | Path | Responsibility |
| :--- | :--- | :--- |
| **`IPodCore`** | `Sources/IPodCore` | Binary `iTunesDB` parser/writer, `SysInfo`/USB model detection, `DiskArbitration` mount guard, `Play Counts`, podcast flags, atomic backups |
| **`SpotifyAudioKit`** | `Sources/SpotifyAudioKit` | OAuth 2.0 PKCE loopback auth, Spotify Web API pagination, ISRC/duration YouTube matching, `ffmpeg -f ipod` normalization |
| **`IPodSync`** | `Sources/IPodSync` | Native SwiftUI macOS interface, live appendable sync queue, built-in audio player, GitHub Releases & `yt-dlp` self-updater |
| **`ipodsync-cli`** | `Sources/ipodsync-cli` | Headless CLI for scripting imports, podcast syncing, backup organization, and safe eject |

---

## Acknowledgments & License

- Binary `iTunesDB` serialization and USB/SysInfo hardware tables in `IPodCore` are adapted from [iPod Pro Max](https://github.com/stephenrobles/iPod-Pro-Max) by Stephen Robles (MIT License).
- Released under the [MIT License](LICENSE).
