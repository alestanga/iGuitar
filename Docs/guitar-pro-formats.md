# Guitar Pro file formats - implementation reference

Read-only parsing of `.gp3`, `.gp4`, `.gp5`, `.gpx` (and the GPIF XML shared with `.gp`)
for a tablature renderer + playback engine.

This document is a synthesis of the behaviour of the reference implementations
(pyGuitarPro, alphaTab), the publicly reverse-engineered GP4 layout description
(DGuitar / docs.rs `guitarpro` crate notes) and inspection of real GPX/GP7 files.
Guitar Pro is a closed format; there is no official specification. Where sources
disagree the disagreement is called out explicitly.

Conventions used below:

- All binary integers are **little-endian**.
- `u8`/`i8` = unsigned/signed 1-byte integer, `i16`, `i32`, `f64` = IEEE-754 double.
- `bool` = one byte, 0 = false, non-zero = true.
- `strByte(n)` = `u8 size` followed by **exactly `n` bytes**; only the first
  `size` bytes are the string, the rest is padding.
- `strInt()` = `i32 size` followed by `size` bytes.
- `strIntByte()` = `i32 count` followed by `strByte(count - 1)` (i.e. the first
  integer is the field length + 1, the byte is the actual string length).
- Ticks: Guitar Pro uses **960 ticks per quarter note**. All durations can be
  expressed with that constant.

---

## 1. Overview

### 1.1 `.gp3`, `.gp4`, `.gp5` - binary formats

Guitar Pro 3/4/5 files are a single sequential binary stream:

1. a 30-byte, versioned header string (`FICHIER GUITAR PRO v5.10`, `... v4.06`, ...),
2. song metadata and global settings,
3. one global list of measure headers (time signatures, repeats, markers, keys),
4. one record per track (name, tuning, MIDI channel, ...),
5. the musical body: for every measure, for every track, the voices/beats/notes.

There is no index, no chunk table and no explicit beat/note count: the reader
must know every field in order. Version differences are handled with
`if version >= ...` branches. Clipboard variants (`CLIPBOARD GP 5.0`, ...) share
the layout but start with clipboard metadata.

Known version strings:

| Prefix | Meaning |
|---|---|
| `FICHIER GUITAR PRO v3.00` | GP3 |
| `FICHIER GUITAR PRO v4.00`, `v4.06`, `FICHIER GUITAR PRO L4.06` | GP4 |
| `FICHIER GUITAR PRO v5.00`, `v5.10` | GP5 |
| `CLIPBOARD GUITAR PRO 4.0 [c6]`, `CLIPBOARD GP 5.0/5.1/5.2` | clipboard copy |

Text strings are 8-bit. The reference implementations default to
**Windows-1252** (`cp1252`); some files are Latin-1. The encoding must be a
parameter of the reader.

### 1.2 `.gpx` - Guitar Pro 6, and the GPIF XML shared with GP7/8

`.gpx` (Guitar Pro 6) is **not** a ZIP. It is a custom container whose first four
bytes are `BCFZ` (compressed) or `BCFS` (uncompressed). Inside is a sector-based
file system holding:

| File | Purpose |
|---|---|
| `score.gpif` | the whole score as XML (the GPIF format) |
| `misc.xml` | display hints (preferred track count, ...) - ignore for v1 |
| `BinaryStylesheet` | binary key/value display settings - ignore for v1 |
| `PartConfiguration`, `LayoutConfiguration` | per-part / layout view settings - ignore for v1 |

Guitar Pro 7/8 (`.gp`) keep the same idea but use a **normal ZIP** archive:

| Entry | Purpose |
|---|---|
| `VERSION` | archive format version, literally `7.0` (even in GP8 files) |
| `Content/score.gpif` | the score XML (GPIF, extended) |
| `Content/BinaryStylesheet`, `Content/PartConfiguration`, `Content/LayoutConfiguration`, `Content/Preferences.json`, `Content/ScoreViews/*.gpsv` | display/UI data - ignore for v1 |

`score.gpif` is UTF-8 XML with a `<GPIF>` root. The score is stored as flat
ID-indexed tables (`Tracks`, `MasterBars`, `Bars`, `Voices`, `Beats`, `Notes`,
`Rhythms`) that reference each other by id. A reader therefore needs two
passes: collect by id, then resolve references (section 4).

Container detection must be by **magic bytes**, not extension:

| First bytes | Format |
|---|---|
| `BCFZ` / `BCFS` | GPX (GP6) container |
| `PK\x03\x04` | ZIP; inspect entries - `Content/score.gpif` + `VERSION` means GP7/8, but any GPIF ZIP should be accepted |
| `u8 length` + `FICHIER GUITAR PRO` | GP3/4/5 |

### 1.3 "GPX 1.0 vs 2.0"

There is no official version number for GPX. In practice two GPIF generations
exist, and tools informally call them GPX 1.0 and 2.0:

- **GPIF 1 (Guitar Pro 6, `.gpx`)**: BCFZ/BCFS container, no `VERSION` entry.
  XML has no `<GPVersion>` and no `<Encoding>`; the track model uses
  `<Instrument ref="...">`, staff-level `Properties`, and percussion
  `Element`/`Variation` numbers.
- **GPIF 2 (Guitar Pro 7/8, `.gp`)**: ZIP container with `VERSION`.
  XML starts with `<GPVersion>7` (or `8.1.3` ...), `<GPRevision>` and
  `<Encoding><EncodingDescription>GP7/GP8</EncodingDescription>`.
  New elements were added over time: `<Transpose>`, `<Sounds>`,
  `<MidiConnection>`, `<PlaybackState>`, `<PartSounding>`, `<Fermata>`,
  `<Directions>`, `InstrumentSet` articulations, and more.

Practical rule: do not branch on a "GPX version". Sniff the container, then
parse the XML leniently - unknown elements are simply skipped. `isGp6`-style
differences (fingering defaults, percussion mapping) can be inferred from the
presence of `GPVersion`/`Encoding` or from the `Element`/`Variation` properties.

---

## 2. Binary layout of GP3 / GP4 / GP5

### 2.1 Complete read order (checklist)

```
version string (strByte 30)
[clipboard metadata if version starts with "CLIPBOARD"]
score information (8 strings in GP3, 9 strings in GP4/5)
notice lines
[GP3/GP4] global triplet-feel bool
[GP4/GP5] lyrics
[GP5.1+] RSE master effect
[GP5] page setup
[GP5] tempo name, tempo, [GP5.1+] hide tempo
[GP3/GP4] key i32
[GP5] key i8
[GP4] octave i8   /  [GP5] octave i32
64 MIDI channels
[GP5] 19 direction shorts
[GP5] master reverb i32
measure count i32
track count i32
measure headers (measure count records)
tracks (track count records)
for each measure header, for each track: measure body
[GP3 writer appends a trailing i32 0 - do not require EOF]
```

### 2.2 Version string

`strByte(30)`: one length byte, then 30 bytes of ASCII (NUL-padded if shorter).
Parse `major.minor` after `FICHIER GUITAR PRO v` (e.g. `5.10` -> (5, 1, 0)).
`4.06`/`L4.06` -> (4, 0, 6). The sub-version matters: GP5.0 and GP5.1 differ in
several places (marked *5.1+* below).

### 2.3 Clipboard (only for `CLIPBOARD ...` version strings)

- GP4: `startMeasure i32`, `stopMeasure i32`, `startTrack i32`, `stopTrack i32`.
- GP5: the four GP4 values, then `startBeat i32`, `stopBeat i32`,
  `subBarCopy i32`.

Normal song files have nothing here.

### 2.4 Score information

Each string is a `strIntByte()`.

| # | GP3 | GP4 / GP5 |
|---|---|---|
| 1 | title | title |
| 2 | subtitle | subtitle |
| 3 | artist | artist |
| 4 | album | album |
| 5 | words / author | words |
| 6 | copyright | music |
| 7 | tabbed by | copyright |
| 8 | instructions | tabbed by |
| 9 | - | instructions |

Then the notice block: `i32 lineCount` followed by `lineCount` x `strIntByte()`.

### 2.5 Global fields after the metadata

| Field | GP3 | GP4 | GP5 |
|---|---|---|---|
| triplet feel | `bool` (global, eighth if true) | `bool` | - (per measure) |
| lyrics | - | `i32 trackChoice`, 5 x (`i32 startingMeasure`, `strInt()`) | same as GP4 |
| RSE master | - | - | 5.1+: `i32 volume` (0-200), `i32 reserved`, 11 x `i8` EQ (10 bands + gain) |
| page setup | - | - | see 2.6 |
| tempo name | - | - | `strIntByte()` |
| tempo (BPM, quarter) | `i32` | `i32` | `i32` |
| hide tempo | - | - | 5.1+: `bool` |
| key | `i32` (root only) | `i32` | `i8` (root) |
| octave | - | `i8` | `i32` |
| MIDI channels | 64 records | 64 records | 64 records |
| directions | - | - | 19 x `i16` |
| master reverb | - | - | `i32` |
| measure count | `i32` | `i32` | `i32` |
| track count | `i32` | `i32` | `i32` |

EQ volumes are stored negated and scaled by 10 (`value = -stored / 10`).

### 2.6 Page setup (GP5)

```
i32 pageWidth, i32 pageHeight
i32 marginLeft, i32 marginRight, i32 marginTop, i32 marginBottom
i32 scoreSizeProportion
i16 headerFooterElements    (bit flags)
strIntByte title, subtitle, artist, album, words, music, wordsAndMusic,
           copyrightLine1, copyrightLine2, pageNumberFormat
```

### 2.7 MIDI channels (64 records)

For each of 4 ports x 16 channels:

```
i32 instrument (MIDI program, -1 on the percussion channel means 0)
i8  volume, i8 balance, i8 chorus, i8 reverb, i8 phaser, i8 tremolo
2 bytes padding
```

Channel index 9 (10th channel) is percussion. A track stores 1-based channel
numbers pointing into this table; Guitar Pro's own files store the program on
the channel, not on the track.

### 2.8 Directions (GP5)

19 x `i16`, each a **1-based measure number**, `-1` = absent, in this order:

```
Coda, Double Coda, Segno, Segno Segno, Fine,
Da Capo, Da Capo al Coda, Da Capo al Double Coda, Da Capo al Fine,
Da Segno, Da Segno al Coda, Da Segno al Double Coda, Da Segno al Fine,
Da Segno Segno, Da Segno Segno al Coda, Da Segno Segno al Double Coda,
Da Segno Segno al Fine, Da Coda, Da Double Coda
```

These are the navigation marks needed for a full playback-order implementation.

### 2.9 Measure headers

One record per measure, shared by all tracks. Measure numbers are 1-based.

#### GP3 / GP4 (identical layout)

```
flags u8
if flags & 0x01: i8 numerator
if flags & 0x02: i8 denominator (a note value: 1,2,4,8,16,32)
                (0x04) repeat open (no extra data)
if flags & 0x08: i8 repeatClose
if flags & 0x10: u8 repeatAlternative  (ending number, see below)
if flags & 0x20: marker: strIntByte title, 4-byte color (r,g,b,0)
if flags & 0x40: i8 keyRoot, i8 keyType (0 = major, 1 = minor)
                (0x80) double bar (no extra data)
```

Missing numerator/denominator/key are inherited from the previous header.
GP3/GP4 have no padding, no beam bytes and no per-measure triplet feel.

`repeatAlternative` is stored as the **ending number** (1, 2, ...). Expand it
against the previously seen endings of the current repeat group, e.g.
`mask = (1 << ending) - 1` XOR already-seen bits. The result is a bitmask where
bit 0 = first ending. Real files contain dirty values, so only bits that occur
inside the repeat group should be used.

#### GP5

```
if not first measure: u8 padding (always 0)
flags u8
if flags & 0x01: i8 numerator
if flags & 0x02: i8 denominator
                (0x04) repeat open
if flags & 0x08: i8 repeatClose
if flags & 0x20: marker (strIntByte + 4-byte color)
if flags & 0x40: i8 keyRoot, i8 keyType
if flags & 0x10: u8 repeatAlternative   (raw bitmask!)
                (0x80) double bar
if (flags & 0x03) != 0: 4 x u8 time-signature beams
if (flags & 0x10) == 0: u8 padding (always 0)
u8 tripletFeel   (0 = none, 1 = eighth, 2 = sixteenth)
```

GP5 stores the alternate-ending **bitmask directly** (bit 0 = ending 1).
After reading, GP5 repeat semantics: `repeatClose = stored - 1` when
`stored >= 0` (see 2.18). Note the field order differs from GP3/4: marker/key come before
the alternate-ending byte, and the beam/pad/triplet bytes come last.

The two padding conventions are equivalent: GP5 pads *before* every header
except the first, so a reader may alternatively consume one pad *after* every
header. Both consume the same total number of bytes, but only the
"pad-before" reading is exactly what the file contains.

### 2.10 Tracks

```
flags u8
strByte(40) name
i32 stringCount
7 x i32 tuning values     (only the first stringCount are meaningful)
i32 port
i32 channel               (1-based index into the channel table)
i32 effectChannel         (1-based)
i32 fretCount
i32 offset                (capo fret)
4-byte color              (r, g, b, 0)
--- GP5 only from here ---
i16 settings flags
u8  autoAccentuation
u8  MIDI bank
u8  humanize
i32 clefTranspose
i32 clefTransposeSecondary
i32 unknown               (often -1 or 100)
12 bytes unknown          (commonly 1 2 3 4 5 6 7 8 9 10 255 3)
i32 rseInstrument, i32 rseUnknown, i32 rseSoundBank
    if v5.0: i16 rseEffectNumber + u8 pad
    else:    i32 rseEffectNumber
if v5.1+: 4 x i8 equalizer (3 bands + gain)
          strIntByte rseEffectName
          strIntByte rseEffectCategory
```

Flags (first byte):

| Bit | GP3/4 | GP5 |
|---|---|---|
| 0x01 | percussion track | percussion track |
| 0x02 | 12-stringed guitar | 12-stringed guitar |
| 0x04 | banjo | banjo |
| 0x08 | - | visible in multi-track view |
| 0x10 | - | solo |
| 0x20 | - | mute |
| 0x40 | - | RSE enabled |
| 0x80 | - | show tuning in header |

GP5 second flag word (`i16`): 0x0001 tablature, 0x0002 standard notation,
0x0004 diagrams below notation, 0x0008 rhythm with tab, 0x0010 force
horizontal beams, 0x0020 force channels 11-16, 0x0040 diagram list on top,
0x0080 diagrams in score, 0x0200 auto let-ring, 0x0400 auto brush,
0x0800 extend rhythmic inside tab.

Padding rules for GP5:

- one zero byte *before* the flags of track 1 (all tracks in GP5.0),
- after the whole track list: 2 zero bytes in GP5.0, 1 in GP5.1+.

Tuning values are MIDI note numbers, **string 1 (first value) = highest-pitched
string**, descending to the lowest string. A standard guitar is
`64 59 55 50 45 40` (E4 B3 G3 D3 A2 E2).

### 2.11 Measures, voices and beats

Measures are stored **time-wise**: for measure header 1 all tracks, then
header 2 all tracks, etc. Each track gets one measure per header.

- GP3/GP4: one voice per measure.
- GP5: two voices per measure, followed by a `u8 lineBreak`
  (0 = none, 1 = break, 2 = protect).

```
voice := i32 beatCount, then beatCount beats
```

### 2.12 A beat

```
flags u8
if flags & 0x40: u8 status       (0 empty, 1 normal, 2 rest)
duration byte(s)                (see below)
if flags & 0x02: chord diagram
if flags & 0x04: strIntByte text
if flags & 0x08: beat effects
if flags & 0x10: mix table change
u8 stringFlags
for every string whose bit is set: one note (in string 1..N order)
--- GP5 only ---
i16 display flags
if display flags & 0x0800: u8 breakSecondary
```

Duration:

```
i8 n  ->  duration value = 1 << (n + 2)   (-2 = whole, -1 = half, 0 = quarter, ...)
isDotted = flags & 0x01
if flags & 0x20: i32 tuplet            (only when the tuplet flag is set)
```

Tuplet integer mapping (enters : times): 3 = 3:2, 5 = 5:4, 6 = 6:4, 7 = 7:4,
9 = 9:8, 10 = 10:8, 11 = 11:8, 12 = 12:8, 13 = 13:8.

`stringFlags` bit for string `s` (1 = highest string): `1 << (7 - s)`, i.e.
string 1 = 0x40, string 6 = 0x02, string 7 = 0x01. Notes are read in string
order 1..N (highest to lowest).

Beat status matters for timing: `rest` occupies its duration, `empty` occupies
0 ticks.

#### GP5 display flags (`i16`)

| Bit | Meaning |
|---|---|
| 0x0001 | break beams |
| 0x0002 | beam direction down |
| 0x0004 | force beams |
| 0x0008 | beam direction up |
| 0x0010 / 0x0020 / 0x0040 / 0x0100 | ottava 8va / 8vb / 15ma / 15mb |
| 0x0200 / 0x0400 | tuplet bracket start / end |
| 0x0800 | break secondary beams (an extra byte follows) |
| 0x1000 | break secondary tuplet |
| 0x2000 | force tuplet bracket |

These are notation/display hints only.

### 2.13 A note

#### GP3 / GP4

```
flags u8
if flags & 0x20: u8 noteType      (1 normal, 2 tie, 3 dead; 0 = rest)
if flags & 0x01: i8 duration, i8 tuplet    (time-independent duration)
if flags & 0x10: i8 dynamic               (velocity = 16 * dynamic - 1)
if flags & 0x20: i8 fret                  (ignored/resolved when tie)
if flags & 0x80: i8 leftFinger, i8 rightFinger
if flags & 0x08: note effects
```

Flags: 0x01 time-independent duration, 0x02 heavy accent (GP4 only),
0x04 ghost note, 0x08 effects present, 0x10 dynamic, 0x20 type + fret,
0x40 accentuated, 0x80 fingering.

#### GP5

```
flags u8
if flags & 0x20: u8 noteType
if flags & 0x10: i8 dynamic
if flags & 0x20: i8 fret
if flags & 0x80: i8 leftFinger, i8 rightFinger
if flags & 0x01: f64 durationPercent     (usually 1.0)
u8 flags2                                (always present; 0x02 = swap accidentals)
if flags & 0x08: note effects
```

Flags: 0x01 duration percent, 0x02 heavy accentuated, 0x04 ghost,
0x08 effects, 0x10 dynamic, 0x20 type + fret, 0x40 accentuated, 0x80 fingering.

The GP3/4 per-note duration/tuplet fields **do not exist in GP5**; durations
live on the beat. GP5 adds `durationPercent` and the `flags2` byte.

Notes with a negative fret on a stringed staff are dead notes; clamp frets to
0..99. When `noteType == tie`, the fret byte is meaningless and the real fret
must be resolved from the previous non-tied note on the same string, searching
back through beats and measures within the same voice.

Velocity mapping: `velocity = 15 + 16 * (dynamic - 1)` = `16 * dynamic - 1`
(ppp = 15 ... fff = 127, forte = 95). Default velocity when the dynamic flag is
absent: 95 (forte).

### 2.14 Note effects

#### GP3 - single flags byte

```
flags u8
0x01 bend:        bend
0x02 hammer/pull: (flag only)
0x04 slide:       (no data; implies a shift slide)
0x08 let ring:    (flag only)
0x10 grace note:  grace
```

Read order of payload: bend, then grace.

#### GP4 / GP5 - two flags bytes

```
flags1 u8, flags2 u8
flags1 0x01 bend          -> bend
flags1 0x02 hammer/pull   (flag only)
flags1 0x08 let ring      (flag only)
flags1 0x10 grace note    -> grace
flags2 0x01 staccato      (flag only)
flags2 0x02 palm mute     (flag only)
flags2 0x04 tremolo pick  -> u8 (1 = 8th, 2 = 16th, 3 = 32nd)
flags2 0x08 slide        -> GP4: i8 slide enum; GP5: u8 bitfield
flags2 0x10 harmonic    -> harmonic
flags2 0x20 trill       -> i8 fret, i8 period (1 = 16th, 2 = 32nd, 3 = 64th)
flags2 0x40 vibrato      (flag only)
```

Payload read order: bend, grace, tremolo picking, slides, harmonic, trill.

Bend (all versions):

```
i8 type (0 none, 1 bend, 2 bend+release, 3 bend+release+bend, 4 prebend,
         5 prebend+release, 6 dip, 7 dive, 8 release up, 9 inverted dip,
         10 return, 11 release down)
i32 value
i32 pointCount
pointCount x { i32 position, i32 value, bool vibrato }
```

`position` is 0..60 (sixtieths of the note duration), `value` is in
quarter-tones (25 = one semitone, 100 = one whole tone).

Grace note:

```
GP3/GP4: i8 fret, u8 dynamic, u8 duration, i8 transition
GP5:     u8 fret, u8 dynamic, u8 transition, u8 duration, u8 flags
```

`duration` is encoded as `1 << (7 - stored)`: stored 3 -> 16 (16th),
2 -> 32 (32nd), 1 -> 64 (64th); treat it as a short ornamental note value.
GP5 flags: 0x01 dead, 0x02 on-beat (otherwise before the beat).
Transition: 0 none, 1 slide, 2 bend, 3 hammer.

Harmonic:

```
GP4: i8 type   1 natural, 3 tapped, 4 pinch, 5 semi,
               15 artificial +5, 17 artificial +7, 22 artificial +12
GP5: i8 type
     1 natural
     2 artificial: u8 semitone, i8 accidental, u8 octave
     3 tapped:     u8 fret
     4 pinch
     5 semi
```

Slides:

```
GP4: i8  -2 into from above, -1 into from below, 0 none, 1 shift, 2 legato,
         3 out down, 4 out up
GP5: u8 bitfield
     0x01 shift, 0x02 legato, 0x04 out down, 0x08 out up,
     0x10 into from below, 0x20 into from above
```

### 2.15 Beat effects

#### GP3 - one flags byte

```
flags u8
0x01 vibrato (applies to notes)     (flag only)
0x02 beat vibrato                  (flag only)
0x04 natural harmonic for all notes of the beat
0x08 artificial harmonic for all notes
0x10 fade in                       (flag only)
0x20 slap/tremolo:
        u8 slapValue    (0 = tremolo bar follows, else 1 tap / 2 slap / 3 pop)
        if slapValue == 0: i32 tremoloBarValue
        else:              i32 (ignored)
0x40 beat stroke: i8 strokeDown, i8 strokeUp
```

#### GP4 / GP5 - two flags bytes

```
flags1 u8, flags2 u8
flags1 0x02 vibrato, 0x10 fade in, 0x20 slap effect, 0x40 stroke
flags2 0x01 rasgueado, 0x02 pick stroke, 0x04 tremolo bar

if slap:        i8 slapEffect (0 none, 1 tapping, 2 slapping, 3 popping)
if tremolo bar: bend structure (same as note bend)
if stroke:      i8 strokeDown, i8 strokeUp
                (GP5 swaps the meaning: the first byte is strokeUp - the
                 reference implementations read down/up for GP3/4 and up/down
                 for GP5)
if pick stroke: i8 direction (0 none, 1 up, 2 down)
```

Stroke speed values 1..6 map to 128th, 64th, 32nd, 16th, 8th, quarter.

### 2.16 Mix table change

#### GP3

```
i8 instrument, volume, balance, chorus, reverb, phaser, tremolo
i32 tempo
for each changed value among volume, balance, chorus, reverb, phaser,
tremolo (in that order): i8 duration
if tempo >= 0: i8 tempoDuration
```

`-1` means "unchanged". Tempo `-1` means no change; tempo is an absolute BPM.

#### GP4

Same as GP3, then:

```
u8 flags   (0x01 volume all tracks, 0x02 balance, 0x04 chorus, 0x08 reverb,
            0x10 phaser, 0x20 tremolo)
```

#### GP5

```
i8 instrument
i32 rseInstrument, i32 rseUnknown, i32 rseSoundBank, i32 rseEffectNumber
    (v5.0: rseEffectNumber is i16 + 1 pad byte)
if v5.0: u8 pad
i8 volume, balance, chorus, reverb, phaser, tremolo
strIntByte tempoName
i32 tempo
durations: i8 for each changed value of volume..tremolo
if tempo changed: i8 tempoDuration, [5.1+] bool hideTempo
u8 flags   (as GP4 plus 0x40 use RSE, 0x80 show wah)
i8 wahValue  (-1 off/none, -2 off, 0..100 on)
[5.1+] strIntByte rseEffectName, strIntByte rseEffectCategory
```

For playback the important part is: instrument change, volume, and **tempo**.

### 2.17 Chord diagrams

A chord starts with a `bool`, present when the beat flag 0x02 is set.

- `0` = old GP3-style diagram:
  `strIntByte name`, `i32 firstFret`, and if firstFret != 0,
  6 x `i32` fret per string (7 in GP4.06 per alphaTab - sources disagree).
- `1` = new GP4/GP5-style diagram (GP4 layout; GP5 uses the same with a
  slightly different name field):

```
bool sharp
3 bytes padding
u8   root
u8   chordType
u8   extension
i32  bass
i32  tonality
bool add
strByte(22) name
u8   fifth, ninth, eleventh
i32  firstFret
7 x i32 fret
u8   barreCount
5 x u8 barreFret
5 x u8 barreStart
5 x u8 barreEnd
7 x bool omission
1 byte padding
7 x i8 fingering
bool show
```

Chord diagrams are annotations - not needed to render tablature or play back,
so v1 can skip the fields but must still consume exactly the right bytes.

Chord type values: 0 major, 1 7, 2 maj7, 3 6, 4 minor, 5 m7, 6 mM7, 7 m6,
8 sus2, 9 sus4, 10 7sus2, 11 7sus4, 12 dim, 13 aug, 14 power.

### 2.18 Repeats - semantics

- `repeatOpen` marks the start of a repeated section.
- GP3/4: the stored `repeatClose` byte is the number of **extra** repeats, i.e.
  a value of 1 means play the section twice in total.
- GP5: the stored byte is the **total** repeat count, i.e. a value of 2 means
  play twice in total (`repeatClose = stored - 1`).
- `repeatAlternative` marks a measure as belonging to alternate endings
  (bitmask). On the first pass play ending 1, on the second pass ending 2, ...

### 2.19 Enumerations

Duration value -> ticks (960 per quarter):

| value | note | ticks |
|---|---|---|
| 1 | whole | 3840 |
| 2 | half | 1920 |
| 4 | quarter | 960 |
| 8 | eighth | 480 |
| 16 | 16th | 240 |
| 32 | 32nd | 120 |
| 64 | 64th | 60 |
| 128 | 128th | 30 |

Time is `3840 / value`, + 50% for a dot, then multiplied by
`tuplet.times / tuplet.enters`.

Key signature: root `-8..8` (C = 0, G = 1, D = 2, ..., F = -1, Bb = -2, ...),
type 0 = major, 1 = minor.

Other enums: note type (1 normal, 2 tie, 3 dead), beat status
(0 empty, 1 normal, 2 rest), triplet feel (0 none, 1 eighth, 2 sixteenth),
harmonic types as above, bend types as above.

---

## 3. The essential model for view + playback

### 3.1 Timing model

- Quarter note = 960 ticks.
- Measure length = `numerator * (3840 / denominatorNoteValue)`. For 4/4:
  4 * 960 = 3840.
- Measure start times are cumulative from measure 1.
- A beat starts at the accumulated position within its voice; a voice starts
  at the measure start. `empty` beats add 0, `rest` and `normal` beats add
  their duration.
- Beat duration = base duration (from the duration byte) with dot and tuplet
  applied. Note-level `durationPercent` (GP5/GPX) shortens the sounding part of
  the note, not the beat position.
- Triplet feel: a playback-time transformation of pairs of notes (eighth or
  sixteenth swing). Do not change stored durations; apply when scheduling.

### 3.2 Fields needed

| Format | Tracks | Measures | Beats | Notes |
|---|---|---|---|---|
| GP3/4/5 | track name, string tunings + count, percussion flag, MIDI port/channel/program, fret count, capo | header: time signature, repeat open/close, alternate ending, marker, key, double bar, triplet feel (GP5) | status, duration+dots+tuplet, text, chord, beat effects, mix table (tempo/volume), display flags (GP5) | string, fret, type (normal/tie/dead), velocity, effects (bend, slide, hammer, harmonic, palm mute, let ring, staccato, vibrato, trill, tremolo picking, grace, fingering) |
| GPX | Name, Color, tuning (Pitches, lowest first), capo, instrument program/bank/channels, percussion via InstrumentSet, lyrics | Time, Repeat, AlternateEndings, Key, TripletFeel, Section, Anacrusis, tempo automations | Rhythm ref, Notes refs, Dynamic, GraceNotes, Tremolo, Chord, FreeText, Properties, XProperties | String (0-based from highest), Fret, Velocity, Tie destination, harmonic, slide, bend, palm mute, let ring, hammer, fingering, Element/Variation or InstrumentArticulation |

### 3.3 Playback semantics that matter

1. **Pitch**: `midi = tuning[string] + fret` (capo is stored but is generally
   not added by readers; tuning values already reflect the played strings).
   For non-stringed GPX tracks derive pitch from the `Midi` number or
   `ConcertPitch`.
2. **Ties**: a tie destination does not retrigger; extend the previous note on
   the same string. Resolve across measures.
3. **Hammer-on / pull-off**: mark legato; play without a new attack (or with
   reduced velocity) and connect to the next note on the same string.
4. **Bends / whammy**: pitch offset over time from the bend points; needed for
   realistic playback, can be reduced to a pitch-bend curve.
5. **Slides**: pitch glide to the next note; shift vs legato differ in
   re-attack.
6. **Harmonics**: natural harmonic pitch = open string + harmonic fret delta;
   artificial = fretted note + interval. For v1 at minimum raise the pitch by
   the harmonic value.
7. **Palm mute / let ring / staccato / vibrato / tremolo picking / trill**:
   shape note length and articulation in the synth.
8. **Dynamics**: velocity from the dynamic value (`15 + 16*(n-1)`); accents
   and ghost notes adjust it.
9. **Tempo**: song tempo plus mix-table tempo changes (GP3-5) or master-track
   tempo automations (GPX), applied at their position in the played sequence.
10. **Repeat expansion**: build the sequence of master bars actually played,
    honouring repeat start/end/count and alternate endings (and optionally
    Coda/Segno/Da Capo directions).
11. **Percussion**: GP3-5 drum tracks use the fret byte as a MIDI drum key
    (channel 10); GPX uses the articulation's output MIDI number and staff line.
12. **Triplet feel**: swing pairs of notes by 2/3 + 1/3.

### 3.4 Which effects are musically relevant

Must-have for playback: duration/tuplet/dot, tie, hammer/pull, bend/whammy,
slide, harmonic, palm mute, let ring, staccato, vibrato, tremolo picking, trill,
grace note, dead/ghost note, accents/dynamics, tempo changes.

Nice-to-have for display only: chord diagrams, lyrics, text, markers, directions,
beam/display flags, fingering.

---

## 4. GPX / GPIF XML structure

### 4.1 Container

**BCFZ** (GP6 `.gpx`): after the 4-byte `BCFZ` magic:

- a 32-bit little-endian expected decompressed size,
- a bit stream, read MSB-first within each byte:
  - 1 bit flag: `1` = back-reference, `0` = literal run.
  - back-reference: 4-bit `wordSize`, then `offset` and `size`, each read as
    `wordSize` bits **LSB-first**; copy `min(offset, size)` bytes from
    `outputLength - offset` to the end of the output.
  - literal run: 2-bit count (LSB-first), then that many raw bytes (8 bits
    MSB-first each).
  - repeat until the expected length is produced.
- The decompressed stream starts with the 4 bytes `BCFS`.

**BCFS sector file system** (uncompressed payload):

- 0x1000-byte sectors; the first sector is empty.
- Walk sector by sector; an entry starts with `i32 type` (2 = file).
- File entry: filename at +0x04 (127 bytes, NUL-terminated ASCII),
  file size `i32` at +0x8C, sector index list at +0x94 (`i32` each, terminated
  by 0). Data is the concatenation of those absolutely-addressed 0x1000-byte
  sectors, truncated to the file size.

For the ZIP variant simply unzip. Read `score.gpif` (match the basename
case-insensitively), optionally `VERSION` (informational only).

### 4.2 XML skeleton and ID graph

```
<GPIF>
  [GPVersion, GPRevision, Encoding]
  <Score> ... </Score>
  <MasterTrack> <Tracks> 0 1 </Tracks> <Automations> ... </Automations> [<Anacrusis/>] </MasterTrack>
  <Tracks>  <Track id="0"> ... </Track> ... </Tracks>
  <MasterBars> <MasterBar> <Bars> 0 1 </Bars> ... </MasterBar> ... </MasterBars>
  <Bars>   <Bar id="0"> <Voices> 0 -1 -1 -1 </Voices> ... </Bar> ... </Bars>
  <Voices> <Voice id="0"> <Beats> 0 1 2 </Beats> </Voice> ... </Voices>
  <Beats>  <Beat id="0"> <Rhythm ref="0"/> <Notes> 0 1 </Notes> ... </Beat> ... </Beats>
  <Notes>  <Note id="0"> <Properties> ... </Properties> </Note> ... </Notes>
  <Rhythms><Rhythm id="0"> <NoteValue>Quarter</NoteValue> ... </Rhythm> ... </Rhythms>
  [<Assets> <Asset id="..."> ... </Asset> </Assets>]
</GPIF>
```

Reference graph:

- `MasterTrack/Tracks` -> track ids, defining track order.
- `MasterBar/Bars` -> one bar id per **staff**, flattened in track order
  (a grand-staff track contributes two bar ids). `-1` = missing.
- `Bar/Voices` -> voice ids (GP writes 4 slots, `-1` = empty).
- `Voice/Beats` -> beat ids.
- `Beat/Rhythm @ref` -> rhythm id.
- `Beat/Notes` -> note ids (`-1` = none).
- `Beat/Chord` -> chord-diagram item id (text content).
- Every id is a string but always numeric; `-1` is the null reference.
  Ids can be repeated/shared - clone objects when attaching them.

### 4.3 `<Score>`

| Element | Meaning |
|---|---|
| `Title`, `SubTitle`, `Artist`, `Album`, `Words`, `Music`, `WordsAndMusic`, `Copyright`, `Tabber`, `Instructions`, `Notices` | metadata (usually CDATA) |
| `FirstPageHeader/Footer`, `PageHeader/Footer` | HTML templates - ignore v1 |
| `ScoreSystemsDefaultLayout`, `ScoreSystemsLayout` | layout - ignore v1 |
| `PageSetup` | page size/margins - ignore v1 |

### 4.4 `<MasterTrack>`

| Element | Meaning |
|---|---|
| `Tracks` | whitespace-separated track ids, in display order |
| `Anacrusis` | first master bar is a pickup/anacrusis |
| `Automations/Automation` | score-wide automations (tempo, sync points, ...) |
| `RSE` | sounds - ignore v1 |

`Automation` children:

| Element | Value |
|---|---|
| `Type` | `Tempo`, `SyncPoint`, `Sound`, `SustainPedal`, or DSP params |
| `Linear` | `true`/`false` - ramp to next value |
| `Bar` | master bar index (0-based) |
| `Position` | ratio 0..1 within the bar |
| `Value` | tempo: `"BPM reference"` (e.g. `120 2`); text for `Sound`; structured for `SyncPoint` |
| `Text` | optional display text (`Moderate`, ...) |
| `Visible` | show in score |

Tempo conversion: `bpm = value * references[reference]` with
`references = [_, 0.5, 1.0, 1.5, 2.0, 3.0]` indexed 1..5 (anything else -> 2).
So `120 2` = 120 BPM.

### 4.5 `<Tracks>` / `<Track id="...">`

Relevant children:

| Element | Meaning |
|---|---|
| `Name`, `ShortName` | track/staff names |
| `Color` | `"R G B"` (0-255) |
| `Instrument @ref` | instrument name; ends with `-gs`/`GrandStaff` -> two staves |
| `InstrumentSet` | `Name`, `Type` (`drumKit` = percussion), `LineCount`, `Elements/Element` with `Articulations/Articulation` (`Name`, `InputMidiNumbers`, `OutputMidiNumber`, `StaffLine`, `Noteheads`, `TechniqueSymbol`, `TechniquePlacement`) |
| `NotationPatch` | `LineCount`, notation articulations |
| `GeneralMidi` / `MidiConnection` / `MIDISettings` | `Program`, `Port`, `PrimaryChannel`, `SecondaryChannel`; `table="Percussion"` on `GeneralMidi` marks drums |
| `Sounds/Sound` | `Name`, `Label`, `Path`, `Role`, `MIDI/Program`, `MIDI/MSB`, `MIDI/LSB` (bank = MSB<<7 \| LSB) |
| `PlaybackState` | `Default`, `Solo`, `Mute` |
| `PartSounding` | `NominalKey`, `TranspositionPitch` |
| `Transpose` | `Chromatic`, `Octave` |
| `Lyrics` | `Line/Text` (full verse text) + `Line/Offset` (start bar) |
| `Properties/Property name=...` | `Tuning`, `DiagramCollection`, `ChordCollection`, `CapoFret` |
| `Staves/Staff` | `Properties/Property` with the same names - tuning/capo can appear here or on the track, in both GPIF generations |
| `Automations` | track automations (volume, pan, sound changes, sustain pedal) |
| `RSE` | channel strip, effects - ignore v1 |

Tuning property:

```xml
<Property name="Tuning">
  <Pitches>40 45 50 55 59 64</Pitches>   <!-- MIDI notes, LOWEST string first -->
  <Label>Standard</Label>                 <!-- optional -->
  <Flat/>                                <!-- optional: prefer flat spelling -->
</Property>
```

`Pitches` is **lowest string first** - the opposite order of the GP3-5 binary
tuning table. Capo: `<Property name="CapoFret"><Fret>0</Fret></Property>`.

Chord diagram collection:

```xml
<Property name="DiagramCollection"><Items>
  <Item id="0" name="Am">
    <Diagram stringCount="6" baseFret="0">
      <Fret string="0" fret="0"/> ...
      <Fingering><Position finger="Index" fret="1"/></Fingering>
      <Property name="ShowName" value="true"/>
      <Property name="ShowDiagram" value="true"/>
      <Property name="ShowFingering" value="false"/>
    </Diagram>
  </Item>
</Items></Property>
```

`string` is 0-based from the highest string; `baseFret` is added to the fret.

### 4.6 `<MasterBars>` / `<MasterBar>`

One per measure, in order. Children:

| Element | Meaning |
|---|---|
| `Time` | `"4/4"`, `"6/8"` - numerator/denominator |
| `FreeTime` | free time signature |
| `DoubleBar` | double bar line |
| `Section` | `Letter` + `Text` (marker) |
| `Repeat @start @end @count` | repeat open/close; `count` = total plays |
| `AlternateEndings` | space-separated 1-based ending numbers, e.g. `"1 2"` -> bitmask `0b11` |
| `Bars` | bar ids for this master bar, one per staff |
| `TripletFeel` | `NoTripletFeel`, `Triplet8th`, `Triplet16th`, `Dotted8th`, `Dotted16th`, `Scottish8th`, `Scottish16th` |
| `Key` | `AccidentalCount` (-8..8), `Mode` (`Major`/`Minor`), `TransposeAs` |
| `Fermatas/Fermata` | `Type` (Short/Medium/Long), `Length`, `Offset` (`n/d`) |
| `Directions` | `Target` (Coda, DoubleCoda, Segno, SegnoSegno, Fine) and `Jump` (DaCapo, DaCapoAlCoda, ..., DaCoda, DaDoubleCoda) |
| `XProperties` | layout/beaming internals - ignore v1 |

### 4.7 `<Bars>` / `<Bar id="...">`

| Element | Meaning |
|---|---|
| `Clef` | `Neutral`, `G2`, `F4`, `C4`, `C3` |
| `Ottavia` | clef octave (`8va`, `8vb`, `15ma`, `15mb`) |
| `SimileMark` | `Simple`, `FirstOfDouble`, `SecondOfDouble` |
| `Voices` | voice ids; `-1` placeholders |
| `XProperties` | display scale, ... - ignore |

### 4.8 `<Voices>` / `<Voice id="...">`

Only `Beats`: whitespace-separated beat ids.

### 4.9 `<Beats>` / `<Beat id="...">`

| Element | Meaning |
|---|---|
| `Rhythm @ref` | duration (see 4.11) |
| `Notes` | note ids, `-1` = none |
| `Dynamic` | `PPP` ... `FFF` |
| `GraceNotes` | `OnBeat` / `BeforeBeat` |
| `Tremolo` | `1/2`, `1/4`, `1/8` (tremolo picking marks) |
| `Chord` | chord diagram item id |
| `FreeText` | beat text |
| `Fadding` | `FadeIn`, `FadeOut`, `VolumeSwell` (sic - the GPIF element is misspelled) |
| `Hairpin` | `Crescendo` / `Decrescendo` |
| `Arpeggio` | `Up` / `Down` |
| `Legato @origin="true"` | hammer-on origin |
| `Lyrics/Line` | syllable text |
| `Whammy` and `Properties/Property` | whammy bar, brush, pick stroke, slap/pop, vibrato, rasgueado, barre, ... |
| `Ottavia`, `Slashed`, `DeadSlapped`, `Golpe`, `Wah`, `Timer` | display/playback details |
| `XProperties` | beaming modes etc. - ignore v1 |

Brush/pick/slap etc. are stored as `Property name="..."`:

```xml
<Property name="Brush"><Direction>Up</Direction></Property>
<Property name="PickStroke"><Direction>Down</Direction></Property>
<Property name="Slapped"><Enable/></Property>
<Property name="Popped"><Enable/></Property>
<Property name="VibratoWTremBar"><Strength>Wide</Strength></Property>
```

### 4.10 `<Notes>` / `<Note id="...">`

| Element | Meaning |
|---|---|
| `Properties/Property name="String"` | `<String>0</String>` - **0-based, 0 = highest string** |
| `Properties/Property name="Fret"` | `<Fret>3</Fret>` |
| `Velocity` | 1..127 override |
| `RelativeVelocity` | float gain |
| `Duration` | ratio (duration percent) |
| `Tie @destination` | tie destination |
| `AntiAccent` | `Normal` = ghost note |
| `LetRing` | let ring |
| `Trill` | fret (speed = 16th) |
| `Accent` | bitmask: 0x01 staccato, 0x02 staccatissimo, 0x04 heavy accent, 0x08 normal accent, 0x10 tenuto |
| `Vibrato` | `Slight` / `Wide` |
| `LeftFingering`, `RightFingering` | `P`, `I`, `M`, `A`, `C` |
| `Ornament` | `Turn`, `InvertedTurn`, `UpperMordent`, `LowerMordent` |
| `InstrumentArticulation` | index into the track's percussion articulations (GP7+) |
| `Properties/Property name="Element"/"Variation"` | GP6 percussion identification |
| `Properties/Property name="Muted"/"PalmMuted"` | `<Enable/>` |
| `Properties/Property name="HarmonicType"` | `<HType>natural/artificial/pinch/tap/semi/feedback/noharmonic</HType>` |
| `Properties/Property name="HarmonicFret"` | `<HFret>12</HFret>` |
| `Properties/Property name="Bended"` + `BendOriginValue`, `BendOriginOffset`, `BendMiddleValue`, `BendMiddleOffset1/2`, `BendDestinationValue`, `BendDestinationOffset` | bend curve; `<Float>` values, 25 = one semitone, position 0..100 % |
| `Properties/Property name="HopoOrigin"` | `<Enable/>` |
| `Properties/Property name="LeftHandTapped"` | left-hand tap |
| `Properties/Property name="Slide"` | `<Flags>` bitfield: 1 shift, 2 legato, 4 out down, 8 out up, 16 in from below, 32 in from above, 64 pick slide down, 128 pick slide up |
| `Properties/Property name="Tone"/"Octave"` | pitched (piano) notes |
| `Properties/Property name="ConcertPitch"/"TransposedPitch"` | `<Pitch><Step>C</Step><Accidental>#</Accidental><Octave>5</Octave></Pitch>` |
| `Properties/Property name="Midi"` | `<Number>60</Number>` - absolute MIDI pitch |

Note the octave convention: MIDI 60 is written as `Octave 5` (GP octave =
`midi / 12`), one higher than scientific pitch notation.

### 4.11 `<Rhythms>` / `<Rhythm id="...">`

| Element | Meaning |
|---|---|
| `NoteValue` | `Long`, `DoubleWhole`, `Whole`, `Half`, `Quarter`, `Eighth`, `16th`, `32nd`, `64th`, `128th`, `256th` |
| `PrimaryTuplet @num @den` | e.g. `num="3" den="2"` for a triplet |
| `AugmentationDot @count` | number of dots |

Duration: `NoteValue` is a plain note value (whole = 3840 ticks, half = 1920,
quarter = 960, eighth = 480, 16th = 240, ...). Each `AugmentationDot` adds
half of the previous increment (one dot = x1.5, two dots = x1.75). A
`PrimaryTuplet` then scales by `den / num` (a 3:2 triplet note lasts 2/3 of
its plain value).

### 4.12 GPIF 1 vs GPIF 2 - concrete differences to tolerate

| Aspect | GPIF 1 (GP6 `.gpx`) | GPIF 2 (GP7/8 `.gp`) |
|---|---|---|
| container | BCFZ/BCFS | ZIP + `VERSION` |
| XML header | `<GPRevision>` only | `<GPVersion>7`/`8.x`, `<GPRevision required=... recommended=...>`, `<Encoding><EncodingDescription>GP7/GP8</EncodingDescription>` |
| tuning location | `Track/Properties` and/or `Staff/Properties` | `Staff/Properties` and/or `Track/Properties` (handle both everywhere) |
| tuning name | `<Label>` inside the property | `<Name>` sibling inside `Properties` |
| chord diagrams | `DiagramCollection` on staff | `DiagramCollection`, `ChordCollection`, plus working sets |
| percussion | `Element` + `Variation` numeric ids | `InstrumentSet` articulation list + `InstrumentArticulation` index |
| transposition | `PartSounding` | `Transpose` + `PartSounding` |
| sounds / MIDI | `GeneralMidi` | `Sounds`, `MidiConnection`, `PlaybackState`, `AudioEngineState` |
| master bar key | `AccidentalCount` + `Mode` | adds `TransposeAs` |
| extras | RSE effects | `Fermata`, `Directions`, beaming XProperties, `Preferences.json`, score views |
| bugs | e.g. malformed `<MultiVoice>0></MultiVoice>` | usually well-formed |

Write the XML reader so that missing elements get defaults and unknown elements
are ignored; then one parser handles both generations.

---

## 5. Pitfalls

1. **Encoding.** GP3-5 strings are 8-bit, not UTF-8. Default to Windows-1252,
   allow Latin-1/ISO-8859-1, and never crash on invalid bytes (replace).
   GPX XML is UTF-8 (CDATA sections may contain HTML with entities).
2. **Version sub-numbers.** GP5.0 vs 5.1 (RSE master, page setup content,
   hide tempo, per-track EQ/effect strings, note padding) and GP4.00 vs 4.06
   (chord string count) differ. Branch on the parsed version tuple, not the
   extension.
3. **One global measure count.** The header holds a single measure count and
   track count; each track has the same number of measures. Build them
   yourself - do not expect per-track counts in the file.
4. **Measure body order is time-wise**, not track-wise:
   measure 1/track 1, measure 1/track 2, ... measure 2/track 1.
5. **Two voices in GP5 only.** GP4 has a single voice. GP5 always stores two
   voices per measure, even if empty (beat count 0, or a single empty beat),
   then a line-break byte.
6. **Empty vs rest beats.** `empty` takes no time, `rest` takes its duration.
   Keep empty beats in the voice (they still are beats) but add zero time when
   advancing the position.
7. **String bit order.** String 1 (highest) is the *most significant* bit
   (0x40 for a 6-string guitar), and note records are stored in string order
   1..N, not sorted by pitch.
8. **Tuning order differs between formats.** GP3-5 binary: highest string
   first. GPIF `Pitches`: lowest string first. Normalise into one internal
   order (e.g. string index 1 = highest) immediately.
9. **Tied notes.** The fret byte of a tie is meaningless. Resolve the pitch
   from the previous note on the same string in the same voice, possibly in an
   earlier measure. Do the resolution after the whole track is read.
10. **Tuplets are stored as n, not as a fraction.** In GP3-5 the beat stores
    the integer `n` (3, 5, 6, ...); in GPX the rhythm stores `num`/`den`.
    Duration multiplies by `times/enters` (`den/num` for GPX).
11. **GP5 note flag 0x01 changed meaning.** GP3/4: note-level duration+tuplet.
    GP5: a `f64` duration percent. A GP5 reader that reuses the GP3 note
    parser will desynchronise the stream.
12. **GP5 beat stroke byte order is swapped** relative to GP3/4 (up/down vs
    down/up).
13. **Padding bytes everywhere in GP5**: before each measure header (except
    the first), before track 1's flags, after the track list, inside the RSE
    instrument structure in 5.0, after the mix-table RSE in 5.0. Consume them
    exactly.
14. **GP5 alternate endings are a raw bitmask; GP3/4 store an ending number**
    that must be expanded against the repeat group. Dirty values occur.
15. **Repeat count semantics differ.** GP3/4 byte = extra repeats; GP5 byte =
    total plays.
16. **Triplet feel is global in GP3/4, per measure in GP5**, and in GPX it is a
    master-bar element. It is a playback transformation, not a duration
    change.
17. **Directions (Coda/Segno/...) are measure numbers, 1-based, -1 = none.**
    Off-by-one here silently breaks navigation.
18. **Percussion tracks.** GP3-5: flag bit 0 or MIDI channel 9 (0-based!) marks
    drums; the fret byte is the drum key. GP5 RSE may store instrument ids that
    need mapping to GM keys. GPX: `GeneralMidi table="Percussion"` or
    `InstrumentSet/Type=drumKit`; notes carry `Element`/`Variation` (GP6) or an
    articulation index (GP7+).
19. **Capo.** Stored as `offset` (GP3-5) or `CapoFret` (GPX); most readers do
    not add it to the sounding pitch (tunings are treated as sounding).
    Decide once and stay consistent.
20. **Negative frets** mean dead notes; clamp for display but keep the dead
    flag.
21. **Grace notes** sit before (or on) a beat and have their own tiny duration;
    in GP5 they carry an extra flags byte that GP3/4 do not have. Don't count
    them as normal beats when building the timeline.
22. **Duration percent** (GP5/GPX) shortens the *sounding* note, not the beat
    grid.
23. **Chord diagrams have two layouts** (old vs new, GP4 vs GP5 name lengths).
    If you skip them, you must still skip exactly the right number of bytes.
24. **Trailing data.** GP3 files written by Guitar Pro end with an extra
    `i32 0`; other files may have junk. Stop after the last measure instead of
    requiring EOF.
25. **Malformed / hostile files.** Bound every count: string count (<= 32),
    measures, tracks, beat count, bend point count, tuplet, repeat count.
    A wrong byte can otherwise request a multi-gigabyte allocation.
26. **GPX is not always a ZIP and not always `Content/score.gpif`.** GP6 uses
    BCFZ with `score.gpif` at the root; match file names case-insensitively.
27. **GPIF ids are shared.** The same beat/note id can be referenced from
    several places; clone when attaching to the model.
28. **GPIF `-1` references.** Bars/Voices/Beats/Notes lists contain `-1`
    placeholders that must be skipped, and a bar's voice list can have 4 slots
    while the model only needs 2.
29. **GPIF bars are per staff, not per track.** A grand-staff track consumes two
    ids in `MasterBar/Bars`.
30. **GPIF notes without string/fret** (piano, drums) need `Midi`/`ConcertPitch`
    or percussion articulations for pitch.
31. **GPIF rests** are beats with a rhythm and no notes; empty voices may exist
    as placeholder ids.
32. **GPIF tempo automations** are score-level, positioned by bar index +
    ratio; they may be linear ramps, and may be attached to bars that do not
    exist (clamp/ignore).
33. **GPX XML can contain CDATA with HTML**, malformed XML-ish text and
    unknown elements; use a lenient parser with defaults.

---

## 6. Recommended Swift reader structure

Goal: one in-memory `Song` model, one reader per format family, one playback
preparation step.

### 6.1 Layers

```
Core
  Model/          Song, Track, Staff, Measure, Voice, Beat, Note,
                  Duration, TimeSignature, KeySignature, RepeatGroup,
                  TempoAutomation, Marker, Direction, BendPoint ...
  IO/             ByteReader (Data slice, little-endian, bounds-checked),
                  StringDecoder (configurable 8-bit code page),
                  BinaryReader for GP containers
  Playback/       TimelineBuilder (ticks -> events), RepeatExpander,
                  TempoMap, TieResolver, PercussionMap

Formats
  GuitarPro35/    GpFileReader (shared header/body), Gp3Reader, Gp4Reader,
                  Gp5Reader (version gates inside the shared body reader)
  Gpif/           GpifContainer (BCFZ/BCFS/ZIP), BcfzDecompressor,
                  GpifXmlParser (two-pass id tables)

App
  ScoreImporter    format sniffing + dispatch + normalisation
```

### 6.2 Reading pipeline

1. **Sniff**: read the first bytes. `BCFZ`/`BCFS` -> GPIF container;
   `PK` -> ZIP -> GPIF; otherwise read the length-prefixed version string and
   check `FICHIER GUITAR PRO` / `CLIPBOARD`.
2. **Parse into the shared model** (not into per-format models). GP3/4/5 go
   through one sequential reader with a `version` struct
   `(major, minor, revision)`; GPX goes through the XML parser.
3. **Normalise**: convert tunings to one order, expand repeats, resolve ties,
   fill measure start times, convert tuplets to rational durations, convert
   percussion to MIDI keys, clamp dirty values.
4. **Build the played timeline**: master-bar sequence with repeat expansion,
   tempo map (initial tempo + tempo automations), per-note events with
   articulation flags. The renderer and the synth both consume this timeline,
   so they can never disagree.

### 6.3 Design notes

- Keep the binary reader **streaming, not offset-based**: GP3-5 have no index,
  so a `ByteReader` with `readU8/readI8/readI16/readI32/readF64/readBytes(n)`
  and a current offset (for error messages) is enough. Copy `Data` slices for
  fixed-size strings.
- Model durations as a rational value (`ticks` or `(noteValue, dots,
  tupletNumerator, tupletDenominator)`) rather than a float.
- Make GP3/4/5 differences explicit, small overrides (a `GpVersion` struct with
  booleans like `hasTwoVoices`, `hasRse`, `noteHasDurationPercent`) instead of
  three duplicated parsers.
- For GPX use `XMLParser` (streaming) because score files can be several
  megabytes; collect the flat tables first and resolve references in a second
  pass. Wrap the BCFZ decompressor behind a size limit.
- Write golden tests from real files (pyGuitarPro and alphaTab test suites are
  good sources): compare measure count, note count, pitches, durations and
  total tick length. Include at least one drum track, one multi-voice file,
  one repeat/alternate-ending file and one file per GP version.
- Treat parsing as **lenient**: collect warnings (unknown enum values, dirty
  repeats, counts that exceed limits) and always return the best-effort score.

---

## Sources

- pyGuitarPro (Python reference implementation), `src/guitarpro/gp3.py`,
  `gp4.py`, `gp5.py`, `models.py`, `iobase.py`, `io.py`:
  https://github.com/Perlence/PyGuitarPro
- alphaTab (TypeScript/C#), `packages/alphatab/src/importer/Gp3To5Importer.ts`,
  `GpifParser.ts`, `GpxFileSystem.ts`, `GpxImporter.ts`:
  https://github.com/CoderLine/alphaTab
- DGuitar GP4 format description: https://dguitar.sourceforge.net/GP4format.html
- Rust `guitarpro` crate format notes (`FILE-STRUCTURE*.md`):
  https://docs.rs/crate/guitarpro/latest/source/FILE-STRUCTURE.md
- alphaTab format docs: https://alphatab.net/docs/formats/guitar-pro-6 (and
  the Guitar Pro 7/8 pages)
