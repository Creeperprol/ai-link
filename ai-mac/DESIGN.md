# AILinkMac design: "Daytime Pixel HQ"

Replaces the old dark PICO-8 look. The app is a company office building seen in cross-section on a sunny day.

## World
- **Building map (left, 232pt wide, always visible):** a pixel cross-section of a 4-storey building with a sky strip above (light blue, 2 drifting pixel clouds) and a street strip below. It replaces the tab bar. Each room is a clickable cell with its own wall colour, a tiny pixel door sign (room name, 9pt mono bold), little props, and live occupant dots (one dot per worker in that room, in the worker's CLI colour; a crimson `!` when someone is waiting).
  - Roof: `ROOF` sign + antenna; blinks green when the phone relay or LAN is on.
  - Floor 3: `MEETING` (coral) | `SERVER` (violet; Mac vitals).
  - Floor 2: project rooms (`OfficeRoom`s, teal carpet; 1 to 3 cells side by side, plus a dashed `+ ROOM` cell when fewer than 3).
  - Floor 1: `LOBBY` (sky; live tmux crew) | `HR` (sun yellow; accounts).
  - Ground: glass entrance doors + street, with the building name `AI LINK HQ`.
  - Selected room: 3pt ink outline + a small pixel "you are here" arrow. Hover: 1pt lift.
- **Room view (right):** the inside of the selected room. Header strip = the room's wall colour, with the door sign, room name in large mono, and a folder chip (project rooms) showing the room's folder; clicking it opens the folder picker.
- **Project room interior:** the existing living office floor, recoloured. Wood floor, the room's carpet colour, sunny windows with blue sky, plants, bookshelf, water cooler. Workers hired into this room walk and sit here. Chat drawer below, as today.

## Colour (bright daytime, sRGB hex)
Keep the `PixelTheme` property names; change the values. Ink outlines everywhere (2px), never grey hairlines.
- bg `#FFF4E0` (cream wall), surface `#FFFFFF`, surfaceHover `#FFF9EE`, border `#2B2340` (ink), borderBright `#2B2340`, shadow `#2B2340` at 100% (hard 3px offset)
- textPrimary `#2B2340`, textMuted `#6B6185`
- CLI: coral (Claude) `#FF6B57`, mint (Codex) `#22C07A`, sky (agy) `#3BA4FF`, lavender (other) `#9B7BFF`
- state: gold (working) `#FFB21E`, crimson (needs you) `#F23A5E`
- new room colours: `roomLobby #BDE3FF`, `roomHR #FFE27A`, `roomMeeting #FFB4A8`, `roomServer #CDBEFF`, `roomProject #A8EEDF`, `roomRoof #FFD6E8`
- new world colours: `sky #8FD3FF`, `cloud #FFFFFF`, `wood #E7A96B`, `woodDark #C9824A`, `plant #3DBA5C`, `glass #D8F1FF`, `street #8C8FA3`
- Text on any coloured fill is ink `#2B2340` (all fills above are light enough for 4.5:1). White text only on ink.
- Window is light: `.preferredColorScheme(.light)`.

## Type
`PixelTheme.mono` (system monospaced) stays the only family. Sizes: door signs 9 bold, labels 11, body 12, room title 18 heavy, building name 10 heavy. Tracking +0.5 on uppercase signs.

## Components
- PixelCard: white fill, 2px ink border, 3px hard ink offset shadow, 0 corners.
- PixelButton: filled with its tone colour, ink border + 2px offset shadow; pressed = shadow 0 and offset 2px.
- PixelBadge: tone-tinted fill (tone at 25%), ink text, 1.5px ink border.
- PixelBar: segmented 10 blocks; empty blocks `#EDE3D0`; fill green → gold → crimson.
- FolderPicker (new): see CONTRACT.md §3.

## Motion
TimelineView at most 0.14s ticks, only in the visible room interior and the building's cloud strip. Respect `accessibilityReduceMotion`: clouds and walking stop, workers sit.
