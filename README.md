# Sangeet Box

A local music player and library manager built with SwiftUI, SwiftData, and AVAudioEngine.

## Features

- Import and organize local audio, manage playlists, and play through a queue with shuffle, repeat, and EQ.
- Continue local audio playback in the background with lock-screen and Control Center controls.
- Add lyrics manually in track tags and view them from the player.
- Keep a bounded 512 MB cache for eligible direct-audio links; Spotify and YouTube streams are not cached.
- Review byte-identical local audio copies and choose which copy to keep.
- Keep Home focused on listening shortcuts and playlists, with Library focused on your saved collection.
- Search saved tracks and official YouTube Music results together in Library; YouTube search requires a search key saved in Settings.
- Look up track metadata and artwork through Apple's iTunes Search API.
- Share individual tracks and playlists as text, including approved Spotify or YouTube links when available; audio files and local file paths are not shared.
- Discover and link to music through official Spotify and YouTube integrations.

## How to Open in Xcode

1. Unzip `SangeetBox.zip`.
2. Open **Terminal** and install XcodeGen (if you don't have it yet):
   ```bash
   brew install xcodegen
   ```
3. Generate the `.xcodeproj` and open it:
   ```bash
   cd ~/Downloads/SangeetBox
   xcodegen generate
   open SangeetBox.xcodeproj
   ```
4. In Xcode, click the **SangeetBox** project in the left sidebar → **Signing & Capabilities** → select your **Team** (Apple ID Personal Team).
5. Pick an iOS Simulator or your iPhone and press **Cmd + R** to run!
