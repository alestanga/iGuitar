# iGuitar

An iPad app for opening and playing TuxGuitar and Guitar Pro tablature files. It is
read-only (viewer + playback) and works with touch, Apple Pencil, a trackpad or
mouse, and a hardware keyboard.

## Features

- Opens **TuxGuitar 2.x** `.tg` files (ZIP container with `version.txt` + `content.xml`).
- Opens **Guitar Pro** `.gp3`, `.gp4`, `.gp5` and `.gpx` files (Guitar Pro 6 containers,
  both BCFZ/BCFS and ZIP variants).
- Renders tablature per track: strings, fret numbers, techniques
  (hammer, slide, bend, vibrato, palm mute, harmonics, trills, tremolo picking,
  tapping/slap/pop, dead and ghost notes), chord names, beat text, repeats,
  markers, tempo and time-signature changes.
- Plays the song with a built-in plucked-string synth (no soundfont needed),
  including synthesized drums.
- Responsive layout: measures wrap to the screen width and reflow when the
  window is resized or zoomed.
- Touch: tap a beat to select it, pinch to zoom, scroll with one or two fingers,
  long-press for a context menu.
- Trackpad/mouse: scroll wheel, pinch zoom, right-click context menu, hover
  effects on standard controls.
- Hardware keyboard shortcuts.

## Building

Requirements: macOS with Xcode 15 or newer, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
cd iGuitar
xcodegen generate
open iGuitar.xcodeproj
```

Select an iPad simulator (or your iPad) and run. For a physical device set your
development team in the project's Signing & Capabilities settings. The project
targets iPadOS 17.0 and is iPad-only.

Run the unit tests with **Product > Test** (Cmd-U). Test fixtures live in
`Tests/iGuitarTests/Fixtures`.

## Keyboard shortcuts

| Key | Action |
| --- | --- |
| Space | Play / pause |
| Esc | Stop |
| Left / Right | Select previous / next beat |
| Shift + Left / Right | Seek one measure back / forward |
| Up / Down | Previous / next track |
| + / - | Zoom in / out |
| Cmd + 0 | Reset zoom |
| Cmd + O | Open a file |
| Cmd + P | Play / pause |

## Supported file formats

| Format | Reader | Notes |
| --- | --- | --- |
| `.tg` (TuxGuitar 2.x) | `TGReader` | ZIP + XML. TuxGuitar 1.x binary files are not supported. |
| `.gp3`, `.gp4`, `.gp5` | `GPReader` | One version-gated binary reader; the version is read from the file header. |
| `.gpx` (Guitar Pro 6) | `GPXReader` | GPIF XML inside a BCFZ-compressed BCFS container (plain ZIP is also accepted). |

All formats are normalized into one `Song` model (`Sources/iGuitar/Model`), so the
UI, layout and playback code are format-independent.

## Project layout

```
iGuitar/
├── project.yml                  XcodeGen project definition
├── Supporting/Info.plist        App metadata, document types and UTIs
├── Sources/iGuitar/
│   ├── App/                     App entry point
│   ├── Model/                   Format-independent Song/Track/Measure/Beat/Note model
│   ├── Formats/                 Readers: .tg, .gp3-5, .gpx, ZIP, XML, importer
│   ├── Playback/                Tempo map, event sequencing, AVAudioEngine synth
│   ├── UI/                      Main screen, transport, tablature layout + renderer
│   ├── Document/                App state and supported file types
│   └── Input/                   (reserved for additional input handling)
├── Tests/iGuitarTests/           Unit tests and fixtures
└── Docs/guitar-pro-formats.md   Detailed Guitar Pro format reference
```

## Architecture notes

**Parsing.** `SongImporter` dispatches by file extension (with content sniffing
as a fallback). Each reader walks its format's container and XML/binary stream
and fills the shared model. Tick positions are normalized to 960 ticks per
quarter note (`Timing`), which is exactly Guitar Pro's internal resolution and
divides TuxGuitar's tick unit exactly.

**Layout.** `TabLayout` is a pure geometry engine: it wraps measures into
systems, computes beat/note frames and provides hit-testing. `TablatureView`
renders the result with SwiftUI `Canvas` and handles gestures.

**Playback.** `SongTimeline` builds a tempo map from the measure headers;
`SongSequencer` flattens all tracks into note events; `PlaybackEngine` schedules
them on `AVAudioPlayerNode`s using host-time scheduling and synthesizes
plucked-string and drum buffers on demand.

## Known limitations

- Read-only: editing and saving are not implemented (v1 scope).
- Playback does not expand repeats / alternate endings yet; it plays the
  measures once, in order.
- Pickup measures (anacrusis) are not shortened.
- GPX percussion uses the `Midi` note property when present; GP6 drum
  articulation mapping is not implemented.
- The built-in synth is simple: it ignores note durations beyond the pluck
  envelope decay, and channel volume/pan from the file.
- No lyrics display yet.

## Licenses and fixture provenance

Guitar Pro and TuxGuitar are trademarks of their respective owners; this app is
an independent reader.

`Tests/iGuitarTests/Fixtures/tuxguitar_sample.tg` is the demo song from the
[TuxGuitar](https://github.com/helge17/tuxguitar) repository (LGPL), used as a
real-world parsing fixture. The `sample.gp3/gp4/gp5/gpx` fixtures are synthetic
files created for this project's tests.
