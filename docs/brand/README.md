# Azeroth Capital brand

![Logo](logo-dark.png)

## The mark

A **Roman "A"** with a thin left stroke and a full right one, as in classical inscriptions. A **faceted emerald** takes the place of the crossbar, and the apex **rises out of the ring of a coin**. It reads as a peak, as growth and as a coin, without chart arrows or game symbols.

The mark is generated from code: `scripts/brand/build.sh` produces the icon, the mark and the logotype as vectors. In the app, `BrandMark` (`apple/Sources/AzerothCapital/Support/Theme.swift`) draws it natively with the same geometry.

| File | Use |
|---|---|
| `icon.svg`, `icon-1024.png` | macOS icon (also `apple/Support/AppIcon.png`) |
| `mark.svg` | The mark alone, transparent background |
| `logo-dark.svg/.png` | Horizontal logotype on a dark background |
| `logo-light.svg/.png` | Horizontal logotype on a light background |

## Illustrations

Empty pages of the apps carry a small line drawing: thin gold lines, one stroke width, no fill, on a 120-unit square (a coin scale, a flask, an anvil, a satchel, a map, a ledger, a moon, a shield, a lens). They are drawn from numbers by `scripts/gen-illustrations.py`, which writes the Windows app's SVG files (`desktop/src/assets/illustrations/`) and the Mac app's copy of the same paths; `--check` (run by `scripts/test-all.sh`) fails when a copy is out of date. They take the app's gold of the theme: `#D9B866` on obsidian, `#8A6A2E`, quieter, on paper.

The Mac disk image's background (`apple/Support/dmg-background.png` and `@2x`, 660 × 400 points) is drawn by `scripts/brand/dmg-background.js`: obsidian, the line *Drag Azeroth Capital to Applications* in Cinzel, and a bronze plate under each icon's name (the Finder writes the names in black or white by the system's appearance: the plate reads with both). `scripts/build-macos.sh --dmg` lays the window out on it.

## Colours

| Name | Dark | Light | Use |
|---|---|---|---|
| Obsidian | `#0F0E0C` (page), `#191714` (cards) | `#F4F2ED` (paper), `#FFFFFF` | Surfaces |
| Gold | `#D9B866`, bright `#F0D592` | `#8A6A2E` | Brand, key figures, accents |
| Emerald | `#3CC48F` | `#17704F` | The mark's gem; **profit** |
| Red | `#F2685F` | `#B4232A` | **Loss** only |
| Coins | gold `#F2C94C`, silver `#C7CDD6`, copper `#D08A55` | `#9C7A1C`, `#7A7F87`, `#9A5A2C` | Units of amounts |

Green and red mean only gain and loss. Item quality shows as a small coloured gem beside the name, not by colouring the text.

## Typefaces

- **Cinzel** (SemiBold and Medium), for the brand only: logotype, sidebar, welcome. SIL Open Font License 1.1, included in `apple/Support/Fonts/OFL.txt`.
- **SF Pro** for the whole interface, with **tabular figures** for numbers, right-aligned in tables.
- Card titles in spaced small caps.

## Rules

- Leave clear space around the mark at least as wide as the ring's radius.
- Do not recolour the mark, separate the gem from the "A", or add shadows or outlines.
- Use `logo-light` on light backgrounds and `logo-dark` on dark ones.
- The name stays "Azeroth Capital". No Blizzard Entertainment logos, fonts or artwork are used.
