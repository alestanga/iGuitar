# Credits and third-party notices

iGuitar is an independent tablature reader. It is not affiliated with or endorsed
by TuxGuitar, Arobas Music (Guitar Pro) or any of the projects below.

## TuxGuitar

- Project: https://github.com/helge17/tuxguitar
- License: GNU Lesser General Public License (LGPL)

Used for:

- **File format specification.** The `.tg` reader was implemented from
  TuxGuitar's published XML schema (`tuxguitar_20.xsd`) and its documented data
  model. No TuxGuitar source code was copied into this project.
- **Test fixture.** `Tests/iGuitarTests/Fixtures/tuxguitar_sample.tg` is the demo
  song from the TuxGuitar repository, redistributed unchanged under the LGPL for
  interoperability testing.
- See `Docs/tg-format.md` for the format notes derived from the schema.

## pyGuitarPro

- Project: https://github.com/Perlence/PyGuitarPro
- License: GNU Lesser General Public License 3.0 (LGPL-3.0)

Used for:

- **Guitar Pro 3/4/5 binary layout.** The read order and field semantics in
  `Sources/iGuitar/Formats/GPReader.swift` were ported from pyGuitarPro's GP3/GP4/GP5
  readers (a Python implementation of the same file formats).

## alphaTab

- Project: https://github.com/CoderLine/alphaTab
- License: Mozilla Public License 2.0 (MPL-2.0)

Used for:

- **GPX container handling.** The BCFZ decompression and BCFS sector filesystem
  parsing in `Sources/iGuitar/Formats/GPXContainer.swift` follow alphaTab's
  `GpxFileSystem` implementation.

## Trademarks

- TuxGuitar is a project of its respective authors.
- Guitar Pro is a trademark of Arobas Music.

## License note

This project currently ships without its own license file. Because parts of the
Guitar Pro reader are derived from LGPL-licensed code, choosing a compatible
license (LGPL-3.0 is the simplest option) before publishing is recommended.
