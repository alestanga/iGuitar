# TuxGuitar `.tg` format (2.x)

Reference notes for the reader in `Sources/iGuitar/Formats/TGReader.swift`.
The authoritative schema ships with TuxGuitar as
`common/TuxGuitar-lib/src/test/resources/tuxguitar_20.xsd`.

## Container

Since TuxGuitar 2.0 a `.tg` file is a ZIP archive containing:

- `version.txt` - e.g. `TuxGuitar_file_format 2.0`
- `content.xml` - a UTF-8 XML document

Older TuxGuitar 1.x files use a proprietary binary layout and are not supported.

## XML skeleton

```xml
<TuxGuitarFile>
  <TGVersion major="1" minor="6" revision="6"/>
  <TGSong>
    <name/> <artist/> <album/> <author/> <date/> <copyright/>
    <writer/> <transcriber/> <comments/>
    <TGChannel> ... </TGChannel>            <!-- 1..16 -->
    <TGMeasureHeader> ... </TGMeasureHeader> <!-- one per measure -->
    <TGTrack> ... </TGTrack>                <!-- one per track -->
  </TGSong>
</TuxGuitarFile>
```

## Semantics worth knowing

- **Measure headers are shared** by all tracks. A header carries time
  signature, tempo, repeats, alternative endings, marker, triplet feel and
  line breaks. `timeSignature` may be omitted: re-use the previous measure's
  value.
- **Tempo** is `<tempo base="...">120</tempo>`: BPM counted in `base` note
  values (default quarter). `dotted="true"` is possible.
- **Strings** (`TGString`) are MIDI note numbers ordered from string 1
  (highest pitch, e.g. 64 = high E) to string N (lowest, 40 = low E). A note's
  `string` attribute is 1-based in that order.
- **Tracks**: `channelId` refers to a `TGChannel`; a channel with `bank` 128 is
  a percussion channel. `offset` transposes playback (capo-like, -24..24).
- **Ticks**: `<preciseStart>` is measured in TuxGuitar units where one quarter
  note is 2,882,880 and a whole note is 11,531,520. Positions are 1-based in
  quarter notes: the first beat of a measure starts at one quarter, so the
  offset of a beat inside its measure is
  `preciseStart - firstBeatPreciseStart`.
- **Duration**: `<duration value="4">` is a quarter note (`1` whole, `2` half,
  `8` eighth...). `dotted="dotted"` or `"doubleDotted"` adds dots, and
  `<divisionType enters="3" times="2"/>` is a triplet-style tuplet.
- **Voices**: each `TGBeat` holds up to two `<voice>` elements (the second is
  often `empty="true"`). Notes live inside voices.
- **Notes**: `value` is the fret, `velocity` 0..127, `tiedNote="true"` means the
  note continues a previous one. Effect elements (`hammer`, `slide`, `bend`,
  `harmonic`, `grace`, `trill`, ...) appear as children.
- **Percussion tracks**: the drum key is stored in the note's fret field.

## Example

From TuxGuitar's own demo file:

```xml
<TGMeasure>
  <clef>treble</clef>
  <keySignature>0</keySignature>
  <TGBeat>
    <preciseStart>2882880</preciseStart>
    <voice>
      <duration value="1"><divisionType enters="1" times="1"/></duration>
      <note string="6" value="0" velocity="95"/>
    </voice>
    <voice empty="true">
      <duration value="4"><divisionType enters="1" times="1"/></duration>
    </voice>
  </TGBeat>
</TGMeasure>
```

This is a whole note on the low E string, with an empty second voice.
