# Ambermoon3DMapEditor

An editor for the 3D maps of Ambermoon (indoor maps, towns with a sky, dungeons): a port of
`AmbermoonTools/Ambermoon3DMapEditor` (WinForms and OpenGL) to CShift with `System.Ui`, together with the block
editor for events of `AmbermoonUIEventEditor`. It is made for Windows and Linux (X11). The 3D view is drawn by a
software renderer of its own, so no graphics library is needed. It is not built for the Amiga: the renderer computes
with doubles (emulated on a 68000), and the m68k backend of CShift 0.59 cannot branch over the large
`ExecutableData._Fill` of Ambermoon.Data.Legacy (more than 32 KB of code).

```
Ambermoon3DMapEditor [game data folder [map index]]
```

The game data is the folder with the files of the game (`Amberfiles` of an installation, or the extracted files); it
needs the 3D files (`2Lab_data.amb`, `2Wall3D.amb`, `2Object3D.amb`, `2Overlay3D.amb`, `Floors.amb`, ...). The last
folder is remembered (`.Ambermoon3DMapEditor.cfg` in the home folder, `%APPDATA%` on Windows).

## The window

- **Map** menu: open game data, open a map (a list of all 3D maps with a filter), a new map (index, indoor/town/dungeon,
  world, size, labyrinth data, a map border around it), save (into the game data), save the map data to a file of its
  own, quit. Quitting, closing the window and opening another map ask first when there are unsaved changes.
- **Edit** menu: undo and redo (Ctrl+Z, Ctrl+Y; 128 steps, for the map and the labyrinth data).
- Three pages: **Map** (F5/F6 go back), **Events** (F5) and **Assets** (F6).

### Map

- **3D view** (square like the view of the game): the floor, the ceiling or the sky, the walls and the objects with
  their textures and animations, as the original editor draws them (the animations as the game shows them: 8 frames a
  second, objects without animation in 3D show their middle frame, wave animations go forth and back). After a click
  into the 3D or the 2D view the keys move the player: W/S forward and back, A/D to the side (also while moving
  forward), Q/E turn; the arrow keys move and turn as well, Space switches to fast movement. Walls and objects block
  the player unless the side bar says otherwise.
- **2D view**: the map as the dungeon map of the game shows it (walls joined to each other, the symbols of the automap
  types) or with the textures of the walls and objects; the events (the number of their chain), what blocks the party
  or a class of monsters, the grid and the player. Ctrl+wheel zooms. The status line shows the block under the mouse.
- **Side bar**: the tools, the walls and the objects of the labyrinth data to paint with, the event chains (a click
  chooses one for the event tool), what the views show, and the properties of the map (flags, world, palette, music,
  town background, labyrinth data).

| Tool | Left button | Right button |
|---|---|---|
| Player | puts the player on the block | turns the player to the block |
| Wall | puts the chosen wall on the block (also while dragging) | empties the block |
| Object | puts the chosen object on the block | empties the block |
| Map border | makes the block map border | empties the block |
| Eraser | empties the block, its event stays | also removes the event |
| Event | gives the block the chosen event chain | removes the event of the block |
| Picker | takes the wall, the object or the event of the block | |

### Events

The events of the map as blocks, as in AmbermoonUIEventEditor: a column per event chain (the chain number and its
automap type above it), the events of a branch (doors, chests, conditions, decisions, dice rolls) in a column right of
their chain with a line to the event they branch from, events that no chain reaches at the end.

- A click selects an event, a double click (or **Edit...**) opens its values: every value of the event type with the
  names of the descriptions (types, items, flags, the events of branches, ...). The type can be changed.
- **Dragging a block** moves the event to another place: into a chain (between two events or at its end), to the
  start of a chain, or right of the last column for a new chain. What pointed at the event (the event before it,
  branches) points at its next event afterwards. The place where it lands is marked green, invalid places (an event
  that cannot start a chain, ...) are not taken.
- **New events**: a double click on a type of the list on the left, or dragging the type into the view.
- **Delete** (or the Delete key) removes the selected event; a chain without events is removed, the blocks that used it
  lose their event and the later chains get a number one lower (on blocks and map objects).
- A right click on a block: edit, delete, or show the blocks of the map that use the chain. The selected chain gets an
  automap type (the symbol on the dungeon map) in the panel on the left.
- Ctrl+wheel or the slider zooms (small blocks with the values as a tooltip, up to large text).

### Assets

The labyrinth data of the map (shared by all maps that use it: the page says how many):

- **Walls**: the texture (with a browser of all wall textures of the game data), the automap type, the color on the
  minimap, the flags (blocks sight, blocks all movement, transparency, auto poison, which class can pass), the overlays
  (textures of `2Overlay3D.amb` drawn over the wall). Add a wall (a copy of the selected one); the last wall can be
  removed when no block of a map with this labyrinth data uses it.
- **Objects**: the automap type and up to 8 parts (position in the block and height, the object texture).
- **Object textures**: the texture of `2Object3D.amb`, the animation frames, the size of the texture and in the world,
  the flags and the color on the minimap. A change applies to all parts of objects that use the texture.
- **Labyrinth**: the wall height, the combat background, the textures and colors of the floor and the ceiling.

A change whose textures do not exist (a texture index without a texture, an overlay outside of its wall) is undone with
a message.

## Saving

Save writes the map into its container (`2Map_data.amb` or `3Map_data.amb`; maps 300-399 are in `3Map_data.amb`) and
makes sure that the container of the map texts has a file for it. If the labyrinth data changed, it is written into
`2Lab_data.amb` and `3Lab_data.amb` (the game has the same data in both).

A map or labyrinth data that is not changed is written as it was read, byte for byte: the bytes the reader of the
libraries drops are kept (the 320 bytes of the character references when they are the same, the bytes after the end
of a map, goto point names of 16 characters, object parts that refer to a later object texture with the same values).

## Different from the original

- The 3D view is drawn by a software renderer (perspective-correct textures, a depth buffer), not with OpenGL.
- The original editor could neither make new maps nor save them (New, Save and Save as said "Not implemented yet"),
  and its walls and objects could only be looked at, not placed. Its event editor was a window with the control of
  AmbermoonUIEventEditor; here it is a page of the window, and all changes (blocks, events, labyrinth data) can be
  undone and redone.
- Movement keys only act after a click into a view, so typing into a text box does not move the player.
- A and D always move to the side (the original turned with them while W or S was held), and turning is slower
  (0.04 instead of 0.1 per step of 20 ms).

## Tests

`cshiftc test Ambermoon3DMapEditor` runs the tests of the event changes (moving, deleting, branches). Two modes help
to test with the game data, without a window:

```
Ambermoon3DMapEditor --verify <game data> [save]
Ambermoon3DMapEditor --screenshot <png> <game data> <map> [map|events|assets] [steps...]
```

`--verify` reads every 3D map with its labyrinth data and writes them again, which must give the same bytes; with
`save` every map is also saved into the game data (use a copy!) and read again. `--screenshot` draws the page into a
PNG after steps of input: `x,y` a click, `r:x,y` a right click, `x,y-x2,y2` a drag, `key:Name` a key press,
`hold:Name:frames` a key held for frames of 20 ms. With the German 1.20 data and the French data of the bug fixing
release all 84 3D maps are written and saved byte for byte.
