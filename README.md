# YTMSC Mobile

An Android Flutter app for downloading music from **YouTube Music** and **SoundCloud** for offline listening, with automatic **-inf dB silence trimming**, **-14 LUFS loudness normalization**, **MP3 conversion**, **1:1 cover art cropping**, **ID3v2.3 metadata tagging**, and a **built-in Tag Editor**.

## Features

- **YouTube Music & SoundCloud support** — download single tracks or full albums/playlists from a single link, with automatic Mix/Radio (`list=RD...`) protection.
- **Audio processing** — automatically trims pure silence (`-inf dB`) at track start/end, normalizes loudness to `-14 LUFS`, and transcodes to 320 kbps MP3 via FFmpeg.
- **Clean ID3v2.3 metadata** — automatically parses and embeds track title, artist, album artist, album name, track number, and disc number.
- **Built-in Tag Editor** — rename `.mp3` files, edit existing ID3v2.3 tags in place, and replace or resize cover art (`500x500` default for hardware MP3 players, presets, `Custom` W×H, and `Fit` / `Stretch` / `Scale` modes).
- **Square cover art (`1:1`)** — fetches native square artwork from YouTube Music or center-crops video thumbnails into high-res square covers.
- **Download queue** — live progress tracking, retry handling, and status overview for queued, completed, and failed items.

## Tech Stack

- **Flutter / Dart (Android)**
- `youtube_explode_dart` + InnerTube API fallbacks
- `ffmpeg_kit_flutter_new_audio` for audio processing & MP3 transcoding
- `image` for cover art processing

## Building

```bash
flutter pub get
flutter build apk --release --split-per-abi
```

## Changelog

### v1.1.0
- **Built-in Tag Editor**: Edit downloaded `.mp3` file names, existing ID3v2.3 text frames in place, and cover art with size presets (`500x500` default, `1000x1000`, `300x300`, `Custom` W×H, `Original`) and scaling modes (`Fit`, `Stretch`, `Scale`).
- **Audio processing**: Automatic pure-silence trimming (`-inf dB`) at start/end and `-14 LUFS` loudness normalization for every downloaded track.
- **Mix/Radio protection**: Ignore YouTube Mix/Radio `list=RD...` playlists so single tracks don't trigger runaway downloads.
- **English UI & Android focus**: Full English localization and removal of legacy iOS targets/workflows.

### v1.0.0
- Initial Android release with YouTube Music & SoundCloud downloads, ID3v2.3 tagging, and queue management.

## Disclaimer

This project is intended for personal, educational, and offline archival use only. Please respect copyright laws and the terms of service of the respective platforms.
