# YTMSC Mobile

A cross-platform Flutter app for downloading music from **YouTube Music** and **SoundCloud** for offline listening, with automatic **MP3 conversion**, **1:1 cover art cropping**, and **ID3v2 metadata tagging**.

## Features

- **YouTube Music & SoundCloud support** — download single tracks or full albums/playlists from a single link.
- **Automatic MP3 conversion** — transcodes downloaded audio streams to MP3 using FFmpeg.
- **Clean ID3v2 metadata** — automatically parses and embeds track title, artist, album artist, album name, and track number.
- **Square cover art (`1:1`)** — fetches native square artwork from YouTube Music or center-crops video thumbnails into high-res square covers.
- **Download queue** — live progress tracking, retry handling, and status overview for queued, completed, and failed items.
- **Cross-platform storage** — saves directly to user-selected directories on Android and exposes downloaded tracks in the iOS **Files** app (`On My iPhone → YTMSC`).

## Tech Stack

- **Flutter / Dart**
- `youtube_explode_dart` + InnerTube API fallbacks
- `ffmpeg_kit_flutter_new_audio` for audio transcoding & ID3 tagging
- `image` for cover art processing

## Building

### Android
```bash
flutter pub get
flutter build apk --release --split-per-abi
```

### iOS (Unsigned IPA)
```bash
flutter pub get
cd ios && pod install && cd ..
flutter build ios --release --no-codesign
mkdir -p Payload && cp -r build/ios/iphoneos/Runner.app Payload/
zip -r ytmsc_mobile-unsigned.ipa Payload
```

Unsigned `.ipa` builds are also generated automatically via GitHub Actions on every push to `main`.

## Disclaimer

This project is intended for personal, educational, and offline archival use only. Please respect copyright laws and the terms of service of the respective platforms.
