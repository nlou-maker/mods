# YT-MP3

A small Mac app that turns a YouTube link into an MP3 in the Music app, with the
song name, artist, album details and cover art filled in.

1. Copy a YouTube link, then open **YT-MP3**. The link is filled in for you.
2. Click **Download**.
3. The song is saved to `~/Downloads` and added to Music. A popup shows the song,
   artist and album.

## What it fills in

| Detail | Where it comes from |
|---|---|
| Song name and artist | The video title, split at " - ". Tags like "(Official Video)" or "(Lyrics)" are removed. |
| Album, album artist, year, genre, track number | [MusicBrainz](https://musicbrainz.org), a free, open music database |
| Cover art | The official album cover from the [Cover Art Archive](https://coverartarchive.org), or the video thumbnail (cropped square) if there isn't one |

The album lookup only uses the artist's own albums, EPs and singles, not
compilations, live records or remixes. If there's no confident match, it leaves
the song as it is rather than guessing. The only thing sent to MusicBrainz is the
song name and artist.

## Setup

You need [Homebrew](https://brew.sh) and the Xcode Command Line Tools (for
`python3`). Then:

```bash
brew install yt-dlp ffmpeg deno
bash build.sh
```

`build.sh` compiles the app, adds its icon and helper, signs it, and installs it
as `/Applications/YT-MP3.app`. Give it another folder to install somewhere else:
`bash build.sh ~/Applications`.

The first time you use it, macOS asks to let YT-MP3 control Music. Click **OK**.
It asks again after each rebuild.

## Files

| File | What it is |
|---|---|
| `YT-MP3.applescript` | The app: asks for the link, runs `yt-dlp`, adds the song to Music |
| `mbtag.py` | Looks up album details on MusicBrainz and writes them into the MP3 with `ffmpeg` |
| `build.sh` | Builds and installs the app |
| `icon/icon.svg` | The app icon |
| `icon/make-icon.sh`, `icon/matte.py` | Turn the SVG into a macOS `.icns` icon with transparent corners |

Only download what you have the right to keep.
