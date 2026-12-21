// The assets page: the walls, the objects and the object textures of the labyrinth data, and its floor and ceiling.
//
// The labyrinth data is shared by every map that uses it. Each change is a step of the history; afterwards the labyrinth
// data is read again from its bytes, which makes its graphics (a change whose texture does not exist is undone).

using System;
using System.Drawing;
using System.Graphics;
using System.Image;
using System.Ui;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;

enum AssetKind : int32
{
    Walls,
    Objects,
    Textures,
    Labyrinth
}

/// The state of the assets page.
struct AssetEditor
{
    AssetKind Kind;
    int Wall;       // 0-based
    int Object;     // 0-based
    int Info;       // 0-based
    int TravelClass; // 0 the party, 1-14 the monster classes
    bool ShowTextureBrowser;
    bool TexturesLoaded;
    /// All wall textures of the game data for the browser (index i is texture i + 1).
    List<Image> WallTextures;

    static AssetEditor Create()
    {
        return AssetEditor { WallTextures = List<Image>.Create() };
    }

    /// Starts again for another map.
    void Reset()
    {
        Wall = 0;
        Object = 0;
        Info = 0;
        ShowTextureBrowser = false;
        TexturesLoaded = false;
        WallTextures = List<Image>.Create();
    }

    /// Keeps the selections inside the lists of the labyrinth data (after undo and redo).
    void Clamp(ref Labdata labdata)
    {
        Wall = Math.Max(0, Math.Min(Wall, labdata.Walls.Count() - 1));
        Object = Math.Max(0, Math.Min(Object, labdata.Objects.Count() - 1));
        Info = Math.Max(0, Math.Min(Info, labdata.ObjectInfos.Count() - 1));
    }
}

/// The assets page.
void DrawAssetsPage(Ui ui, ref Editor editor)
{
    using (ui.Row())
    {
        using (ui.Column(240))
        {
            int kind = (int)editor.Assets.Kind;
            ui.Radio("Walls", ref kind, (int)AssetKind.Walls);
            ui.Radio("Objects", ref kind, (int)AssetKind.Objects);
            ui.Radio("Object textures", ref kind, (int)AssetKind.Textures);
            ui.Radio("Labyrinth (floor, ceiling)", ref kind, (int)AssetKind.Labyrinth);
            editor.Assets.Kind = (AssetKind)kind;
            ui.Separator();
            _DrawAssetList(ui, ref editor);
        }
        using (ui.Column(0))
        {
            using (ui.Scroll("assetdetails", 0))
            {
                ui.Note($"Labyrinth data {editor.Map.TilesetOrLabdataIndex}: changes apply to every map that uses it ({editor.MapsWithLabdata().Count()} maps).");
                switch (editor.Assets.Kind)
                {
                    case AssetKind.Walls:
                        _DrawWall(ui, ref editor);
                        break;
                    case AssetKind.Objects:
                        _DrawObject(ui, ref editor);
                        break;
                    case AssetKind.Textures:
                        _DrawObjectInfo(ui, ref editor);
                        break;
                    case AssetKind.Labyrinth:
                        _DrawLabyrinth(ui, ref editor);
                        break;
                }
            }
        }
    }
    if (editor.Assets.ShowTextureBrowser)
        _TextureBrowser(ui, ref editor);
}

void _DrawAssetList(Ui ui, ref Editor editor)
{
    var labdata = editor.Labdata;
    using (ui.Scroll("assetlist", 0))
    {
        switch (editor.Assets.Kind)
        {
            case AssetKind.Walls:
                for (var i = 0; i < labdata.Walls.Count(); i += 1)
                {
                    using (ui.Id(i))
                    {
                        var wall = labdata.Walls[i];
                        if (ui.ListItem($"Wall {i + 1}: texture {wall.TextureIndex}", editor.Assets.Wall == i))
                            editor.Assets.Wall = i;
                    }
                }
                break;
            case AssetKind.Objects:
                for (var i = 0; i < labdata.Objects.Count(); i += 1)
                {
                    using (ui.Id(i))
                    {
                        var obj = labdata.Objects[i];
                        if (ui.ListItem($"Object {i + 1}: {obj.SubObjects.Count()} parts", editor.Assets.Object == i))
                            editor.Assets.Object = i;
                    }
                }
                break;
            case AssetKind.Textures:
                for (var i = 0; i < labdata.ObjectInfos.Count(); i += 1)
                {
                    using (ui.Id(i))
                    {
                        if (ui.ListItem(_InfoText(labdata, i), editor.Assets.Info == i))
                            editor.Assets.Info = i;
                    }
                }
                break;
            case AssetKind.Labyrinth:
                break;
        }
    }
}

string _InfoText(Labdata labdata, int index)
{
    var info = labdata.ObjectInfos[index];
    return $"Texture {index + 1}: {info.TextureIndex} ({info.TextureWidth}x{info.TextureHeight})";
}

// ---- helpers ----

// an image in a box of the given size (the whole image, scaled)
void _Preview(Ui ui, string id, Image image, Rect source, int width, int height)
{
    var area = ui.Area(id, width, height);
    var canvas = ui.Canvas();
    canvas.FillRect(area, Color.FromRgb(40, 40, 40));
    if (source.Width > 0 && source.Height > 0)
    {
        // keep the aspect ratio
        int w = area.Width;
        int h = (int)((int64)source.Height * w / source.Width);
        if (h > area.Height)
        {
            h = area.Height;
            w = (int)((int64)source.Width * h / source.Height);
        }
        canvas.DrawImage(image, source, Rect.Create(area.X, area.Y, w, h));
    }
}

// the 32 colors of the palette of the map to choose one from; returns whether the color changed
bool _ColorPicker(Ui ui, ref Editor editor, string id, ref int color)
{
    var colors = editor.Textures.Colors;
    var area = ui.Area(id, 32 * 14, 2 * 14);
    var input = ui.Input();
    var canvas = ui.Canvas();
    int columns = 16;
    for (var i = 0; i < 32; i += 1)
    {
        var cell = CellRect(area, columns, 2, i % columns, i / columns);
        uint32 argb = i < colors.Length ? colors[i] : 0xff000000;
        canvas.FillRect(cell, Color.FromArgb(argb | 0xff000000));
        if (i == color)
            canvas.StrokeRect(cell, 2, Color.FromRgb(255, 230, 0));
    }
    if (ui.Clicked() && input.MouseX >= area.X && input.MouseY >= area.Y)
    {
        int cx = (int)((int64)(input.MouseX - area.X) * columns / Math.Max(1, area.Width));
        int cy = (int)((int64)(input.MouseY - area.Y) * 2 / Math.Max(1, area.Height));
        int chosen = cx + cy * columns;
        if (cx < columns && cy < 2 && chosen != color)
        {
            color = chosen;
            return true;
        }
    }
    return false;
}

bool _TileFlag(Ui ui, string label, ref TileFlags flags, TileFlags flag)
{
    bool value = (flags & flag) != TileFlags.None;
    if (!ui.Checkbox(label, ref value))
        return false;
    flags = value ? flags | flag : flags & ~flag;
    return true;
}

// whether the party (class 0) or a monster class (1-14) can pass (the bits from 8 up: walk, horse = monsters, ...)
bool _TravelFlag(Ui ui, ref Editor editor, ref TileFlags flags)
{
    var classes = List<string>.Create();
    classes.Add("Party");
    for (var i = 1; i <= 14; i += 1)
        classes.Add($"Monsters {i}");
    bool changed = false;
    using (ui.Row())
    {
        ui.Label("Can pass");
        using (ui.Column(140))
        {
            ui.ComboBox("travelclass", ref editor.Assets.TravelClass, classes);
        }
        var flag = (TileFlags)((uint32)1 << (8 + editor.Assets.TravelClass));
        changed = _TileFlag(ui, "yes", ref flags, flag);
    }
    return changed;
}

/// Writes the changed labyrinth data back (the change was begun before) and makes its graphics again.
void _LabdataEdited(ref Editor editor)
{
    editor.LabdataChangedNow();
}

// ---- walls ----

void _DrawWall(Ui ui, ref Editor editor)
{
    int count = editor.Labdata.Walls.Count();
    using (ui.Row())
    {
        if (ui.Button("Add wall"))
        {
            editor.BeginChange();
            var copy = count > 0 ? _CopyWall(editor.Labdata.Walls[editor.Assets.Wall])
                                 : WallData { TextureIndex = 1, Flags = TileFlags.BlockSight | TileFlags.BlockAllMovement, AutomapType = AutomapType.Wall };
            editor.Labdata.Walls.Add(copy);
            if (editor.LabdataChangedNow())
                editor.Assets.Wall = editor.Labdata.Walls.Count() - 1;
            return;
        }
        int lastUses = count == 0 ? 0 : editor.UsesOf(true, count);
        if (count > 0 && lastUses == 0 && ui.Button($"Remove wall {count}"))
        {
            editor.BeginChange();
            editor.Labdata.Walls.RemoveAt(count - 1);
            editor.LabdataChangedNow();
            editor.Assets.Clamp(ref editor.Labdata);
            return;
        }
    }
    if (count == 0)
    {
        ui.Note("The labyrinth data has no walls.");
        return;
    }
    int w = editor.Assets.Wall;
    var wall = editor.Labdata.Walls[w];
    ui.Label($"Wall {w + 1}");
    ui.Note($"Used by {editor.UsesOf(true, w + 1)} blocks of the maps with this labyrinth data.");
    if (w < editor.Textures.Walls3D.Count())
    {
        var image = editor.Textures.Walls3D[w];
        _Preview(ui, "wallpreview", image, Rect.Create(0, 0, image.Width, image.Height), 256, 160);
    }

    using (ui.Row())
    {
        ui.Label("Texture");
        int texture = (int)wall.TextureIndex;
        using (ui.Column(100))
        {
            if (ui.IntBox("walltexture", ref texture, 1, 255))
            {
                editor.BeginChangeOf($"wall{w}.texture");
                wall.TextureIndex = (uint32)texture;
                _SetWall(ref editor, w, wall);
            }
        }
        if (ui.Button("Browse..."))
        {
            if (!editor.Assets.TexturesLoaded)
            {
                editor.Assets.WallTextures = AllWallTextures(editor.GameData, editor.Textures.Colors);
                editor.Assets.TexturesLoaded = true;
            }
            editor.Assets.ShowTextureBrowser = true;
        }
    }

    using (ui.Row())
    {
        ui.Label("Automap type");
        int automap = (int)wall.AutomapType;
        if (ui.ComboBox("wallautomap", ref automap, AutomapTypeNames()))
        {
            editor.BeginChange();
            wall.AutomapType = (AutomapType)(uint16)automap;
            _SetWall(ref editor, w, wall);
        }
    }

    ui.Label("Color on the minimap");
    int color = wall.ColorIndex;
    if (_ColorPicker(ui, ref editor, "wallcolor", ref color))
    {
        editor.BeginChange();
        wall.ColorIndex = (uint8)color;
        _SetWall(ref editor, w, wall);
    }

    using (ui.Panel("Flags"))
    {
        var flags = wall.Flags;
        bool changed = false;
        using (ui.Columns(2))
        {
            changed = _TileFlag(ui, "Block sight", ref flags, TileFlags.BlockSight) || changed;
            changed = _TileFlag(ui, "Block all movement", ref flags, TileFlags.BlockAllMovement) || changed;
            changed = _TileFlag(ui, "Transparency", ref flags, TileFlags.Transparency) || changed;
            changed = _TileFlag(ui, "Auto poison", ref flags, TileFlags.AutoPoison) || changed;
        }
        changed = _TravelFlag(ui, ref editor, ref flags) || changed;
        ui.Note($"Flags: {(uint32)flags:X8}");
        if (changed)
        {
            editor.BeginChange();
            wall.Flags = flags;
            _SetWall(ref editor, w, wall);
        }
    }

    using (ui.Panel("Overlays"))
    {
        _DrawOverlays(ui, ref editor, w);
    }
}

WallData _CopyWall(WallData wall)
{
    var copy = wall;
    if (wall.Overlays != null)
    {
        copy.Overlays = new OverlayData[wall.Overlays.Length];
        for (var i = 0; i < wall.Overlays.Length; i += 1)
            copy.Overlays[i] = wall.Overlays[i];
    }
    return copy;
}

void _SetWall(ref Editor editor, int index, WallData wall)
{
    editor.Labdata.Walls[index] = wall;
    _LabdataEdited(ref editor);
}

void _DrawOverlays(Ui ui, ref Editor editor, int w)
{
    var wall = _CopyWall(editor.Labdata.Walls[w]);
    int count = wall.Overlays == null ? 0 : wall.Overlays.Length;
    ui.Note("Textures of 2Overlay3D.amb drawn over the wall (the position is inside the 128x80 texture of the wall).");
    for (var i = 0; i < count; i += 1)
    {
        using (ui.Id(i))
        {
            var overlay = wall.Overlays[i];
            bool changed = false;
            using (ui.Row())
            {
                ui.Label($"{i + 1}:");
                ui.Label("Texture");
                int texture = (int)overlay.TextureIndex;
                using (ui.Column(70)) { changed = ui.IntBox("ovtexture", ref texture, 1, 255) || changed; }
                ui.Label("X");
                int x = (int)overlay.PositionX;
                using (ui.Column(60)) { changed = ui.IntBox("ovx", ref x, 0, 127) || changed; }
                ui.Label("Y");
                int y = (int)overlay.PositionY;
                using (ui.Column(60)) { changed = ui.IntBox("ovy", ref y, 0, 79) || changed; }
                ui.Label("Size");
                int width = (int)overlay.TextureWidth;
                using (ui.Column(60)) { changed = ui.IntBox("ovw", ref width, 1, 128) || changed; }
                ui.Label("x");
                int height = (int)overlay.TextureHeight;
                using (ui.Column(60)) { changed = ui.IntBox("ovh", ref height, 1, 80) || changed; }
                bool blend = overlay.Blend;
                changed = ui.Checkbox("Blend", ref blend) || changed;
                if (changed)
                {
                    editor.BeginChangeOf($"wall{w}.overlay{i}");
                    overlay.TextureIndex = (uint32)texture;
                    overlay.PositionX = (uint32)x;
                    overlay.PositionY = (uint32)y;
                    overlay.TextureWidth = (uint32)width;
                    overlay.TextureHeight = (uint32)height;
                    overlay.Blend = blend;
                    wall.Overlays[i] = overlay;
                    _SetWall(ref editor, w, wall);
                    return;
                }
                if (ui.Button("Remove"))
                {
                    editor.BeginChange();
                    if (count == 1)
                        wall.Overlays = null;
                    else
                    {
                        var overlays = new OverlayData[count - 1];
                        int n = 0;
                        for (var j = 0; j < count; j += 1)
                        {
                            if (j != i)
                            {
                                overlays[n] = wall.Overlays[j];
                                n += 1;
                            }
                        }
                        wall.Overlays = overlays;
                    }
                    _SetWall(ref editor, w, wall);
                    return;
                }
            }
        }
    }
    if (count < 255 && ui.Button("Add overlay"))
    {
        editor.BeginChange();
        var overlays = new OverlayData[count + 1];
        for (var j = 0; j < count; j += 1)
            overlays[j] = wall.Overlays[j];
        overlays[count] = count > 0 ? wall.Overlays[count - 1]
                                    : OverlayData { TextureIndex = 1, TextureWidth = 32, TextureHeight = 32, PositionX = 48, PositionY = 24 };
        wall.Overlays = overlays;
        _SetWall(ref editor, w, wall);
    }
}

void _TextureBrowser(Ui ui, ref Editor editor)
{
    using (ui.Modal("texturebrowser", "Wall textures"))
    {
        var images = editor.Assets.WallTextures;
        var sources = List<Rect>.Create();
        foreach (var image in images)
            sources.Add(Rect.Create(0, 0, image.Width, image.Height));
        int selected = 0;
        if (editor.Assets.Wall < editor.Labdata.Walls.Count())
            selected = (int)editor.Labdata.Walls[editor.Assets.Wall].TextureIndex;
        int chosen = 0;
        using (ui.Scroll("texturegrid", 480))
        {
            chosen = _ImageGrid(ui, "wallbrowser", images, sources, selected, 6, 128, 80);
        }
        if (chosen > 0 && editor.Assets.Wall < editor.Labdata.Walls.Count())
        {
            editor.BeginChange();
            var wall = editor.Labdata.Walls[editor.Assets.Wall];
            wall.TextureIndex = (uint32)chosen;
            _SetWall(ref editor, editor.Assets.Wall, wall);
            editor.Assets.ShowTextureBrowser = false;
        }
        if (ui.Button("Close") || ui.Input().Pressed(Key.Escape))
            editor.Assets.ShowTextureBrowser = false;
    }
}

// ---- objects ----

void _DrawObject(Ui ui, ref Editor editor)
{
    int count = editor.Labdata.Objects.Count();
    using (ui.Row())
    {
        if (editor.Labdata.ObjectInfos.Count() > 0 && ui.Button("Add object"))
        {
            editor.BeginChange();
            var parts = List<ObjectPosition>.Create();
            if (count > 0)
            {
                foreach (var part in editor.Labdata.Objects[editor.Assets.Object].SubObjects)
                    parts.Add(part);
            }
            else
                parts.Add(ObjectPosition { X = 256, Y = 256, Object = editor.Labdata.ObjectInfos[0] });
            var automap = count > 0 ? editor.Labdata.Objects[editor.Assets.Object].AutomapType : AutomapType.None;
            editor.Labdata.Objects.Add(LabdataObject { AutomapType = automap, SubObjects = parts });
            if (editor.LabdataChangedNow())
                editor.Assets.Object = editor.Labdata.Objects.Count() - 1;
            return;
        }
        if (count > 0 && editor.UsesOf(false, count) == 0 && ui.Button($"Remove object {count}"))
        {
            editor.BeginChange();
            editor.Labdata.Objects.RemoveAt(count - 1);
            editor.LabdataChangedNow();
            editor.Assets.Clamp(ref editor.Labdata);
            return;
        }
    }
    if (count == 0)
    {
        ui.Note("The labyrinth data has no objects.");
        return;
    }
    int o = editor.Assets.Object;
    var obj = editor.Labdata.Objects[o];
    ui.Label($"Object {o + 1}");
    ui.Note($"Used by {editor.UsesOf(false, o + 1)} blocks of the maps with this labyrinth data.");

    using (ui.Row())
    {
        ui.Label("Automap type");
        int automap = (int)obj.AutomapType;
        if (ui.ComboBox("objectautomap", ref automap, AutomapTypeNames()))
        {
            editor.BeginChange();
            obj.AutomapType = (AutomapType)(uint16)automap;
            editor.Labdata.Objects[o] = obj;
            _LabdataEdited(ref editor);
            return;
        }
    }

    var infoNames = List<string>.Create();
    for (var i = 0; i < editor.Labdata.ObjectInfos.Count(); i += 1)
        infoNames.Add(_InfoText(editor.Labdata, i));

    using (ui.Panel($"Parts ({obj.SubObjects.Count()} of 8)"))
    {
        ui.Note("X and Y: 0 to 512 inside the block (256 is the middle), Z: the height above the floor.");
        for (var i = 0; i < obj.SubObjects.Count(); i += 1)
        {
            using (ui.Id(i))
            {
                var part = obj.SubObjects[i];
                using (ui.Row())
                {
                    bool changed = false;
                    int x = part.X;
                    int y = part.Y;
                    int z = part.Z;
                    ui.Label("X");
                    using (ui.Column(70)) { changed = ui.IntBox("partx", ref x, -32768, 32767) || changed; }
                    ui.Label("Y");
                    using (ui.Column(70)) { changed = ui.IntBox("party", ref y, -32768, 32767) || changed; }
                    ui.Label("Z");
                    using (ui.Column(70)) { changed = ui.IntBox("partz", ref z, -32768, 32767) || changed; }
                    int info = editor.Labdata.IndexOfObjectInfo(part.Object);
                    using (ui.Column(240)) { changed = ui.ComboBox("partinfo", ref info, infoNames) || changed; }
                    if (changed && info >= 0)
                    {
                        editor.BeginChangeOf($"object{o}.part{i}");
                        part.X = (int16)x;
                        part.Y = (int16)y;
                        part.Z = (int16)z;
                        part.Object = editor.Labdata.ObjectInfos[info];
                        obj.SubObjects[i] = part;
                        editor.Labdata.Objects[o] = obj;
                        _LabdataEdited(ref editor);
                        return;
                    }
                    if (obj.SubObjects.Count() > 1 && ui.Button("Remove"))
                    {
                        editor.BeginChange();
                        obj.SubObjects.RemoveAt(i);
                        editor.Labdata.Objects[o] = obj;
                        _LabdataEdited(ref editor);
                        return;
                    }
                }
            }
        }
        if (obj.SubObjects.Count() < 8 && ui.Button("Add part"))
        {
            editor.BeginChange();
            var part = obj.SubObjects.Count() > 0 ? obj.SubObjects[obj.SubObjects.Count() - 1]
                                                  : ObjectPosition { X = 256, Y = 256, Object = editor.Labdata.ObjectInfos[0] };
            obj.SubObjects.Add(part);
            editor.Labdata.Objects[o] = obj;
            _LabdataEdited(ref editor);
        }
    }
}

// ---- object textures ----

// the number of parts of objects that use an object info (a part uses the first info with its values)
int _InfoUses(Labdata labdata, int index)
{
    int count = 0;
    foreach (var obj in labdata.Objects)
    {
        foreach (var part in obj.SubObjects)
        {
            if (labdata.IndexOfObjectInfo(part.Object) == index)
                count += 1;
        }
    }
    return count;
}

// replaces an object info, and with it the parts of objects that use it
void _SetObjectInfo(ref Editor editor, int index, ObjectInfo info)
{
    var labdata = editor.Labdata;
    var old = labdata.ObjectInfos[index];
    bool used = labdata.IndexOfObjectInfo(old) == index;
    labdata.ObjectInfos[index] = info;
    if (used)
    {
        for (var o = 0; o < labdata.Objects.Count(); o += 1)
        {
            var obj = labdata.Objects[o];
            for (var i = 0; i < obj.SubObjects.Count(); i += 1)
            {
                var part = obj.SubObjects[i];
                if (part.Object.Equals(old))
                {
                    part.Object = info;
                    obj.SubObjects[i] = part;
                }
            }
        }
    }
    _LabdataEdited(ref editor);
}

void _DrawObjectInfo(Ui ui, ref Editor editor)
{
    int count = editor.Labdata.ObjectInfos.Count();
    using (ui.Row())
    {
        if (ui.Button("Add texture"))
        {
            editor.BeginChange();
            var copy = count > 0 ? editor.Labdata.ObjectInfos[editor.Assets.Info]
                                 : ObjectInfo { TextureIndex = 1, NumAnimationFrames = 1, TextureWidth = 64, TextureHeight = 64,
                                                MappedTextureWidth = 256, MappedTextureHeight = 256 };
            editor.Labdata.ObjectInfos.Add(copy);
            if (editor.LabdataChangedNow())
                editor.Assets.Info = editor.Labdata.ObjectInfos.Count() - 1;
            return;
        }
        if (count > 0 && _InfoUses(editor.Labdata, count - 1) == 0 && ui.Button($"Remove texture {count}"))
        {
            editor.BeginChange();
            editor.Labdata.ObjectInfos.RemoveAt(count - 1);
            editor.LabdataChangedNow();
            editor.Assets.Clamp(ref editor.Labdata);
            return;
        }
    }
    if (count == 0)
    {
        ui.Note("The labyrinth data has no object textures.");
        return;
    }
    int n = editor.Assets.Info;
    var info = editor.Labdata.ObjectInfos[n];
    ui.Label($"Object texture {n + 1}");
    int uses = _InfoUses(editor.Labdata, n);
    if (uses == 0 && editor.Labdata.IndexOfObjectInfo(info) != n)
        ui.Note($"The same values as object texture {editor.Labdata.IndexOfObjectInfo(info) + 1}: the parts of objects use that one.");
    else
        ui.Note($"Used by {uses} parts of objects.");
    if (n < editor.Textures.Objects.Count())
    {
        var image = editor.Textures.Objects[n];
        _Preview(ui, "infopreview", image, Rect.Create(0, 0, image.Width, image.Height), 256, 160);
    }

    bool changed = false;
    int texture = (int)info.TextureIndex;
    int frames = (int)info.NumAnimationFrames;
    int width = (int)info.TextureWidth;
    int height = (int)info.TextureHeight;
    int mappedWidth = (int)info.MappedTextureWidth;
    int mappedHeight = (int)info.MappedTextureHeight;
    using (ui.Columns(4))
    {
        ui.Label("Texture (Object3D)");
        changed = ui.IntBox("infotexture", ref texture, 1, 65535) || changed;
        ui.Label("Animation frames");
        changed = ui.IntBox("infoframes", ref frames, 1, 255) || changed;
        ui.Label("Texture width");
        changed = ui.IntBox("infowidth", ref width, 1, 255) || changed;
        ui.Label("Texture height");
        changed = ui.IntBox("infoheight", ref height, 1, 255) || changed;
        ui.Label("Width in the world");
        changed = ui.IntBox("infomappedwidth", ref mappedWidth, 1, 65535) || changed;
        ui.Label("Height in the world");
        changed = ui.IntBox("infomappedheight", ref mappedHeight, 1, 65535) || changed;
    }
    var flags = info.Flags;
    using (ui.Panel("Flags"))
    {
        using (ui.Columns(2))
        {
            changed = _TileFlag(ui, "Block sight", ref flags, TileFlags.BlockSight) || changed;
            changed = _TileFlag(ui, "Block all movement", ref flags, TileFlags.BlockAllMovement) || changed;
            changed = _TileFlag(ui, "Lies on the floor", ref flags, TileFlags.Floor) || changed;
            changed = _TileFlag(ui, "Random animation start", ref flags, TileFlags.RandomAnimationStart) || changed;
            changed = _TileFlag(ui, "Wave animation", ref flags, TileFlags.WaveAnimation) || changed;
            changed = _TileFlag(ui, "No animation in 3D", ref flags, TileFlags.No3DAnimation) || changed;
            changed = _TileFlag(ui, "Auto poison", ref flags, TileFlags.AutoPoison) || changed;
        }
        changed = _TravelFlag(ui, ref editor, ref flags) || changed;
        ui.Note($"Flags: {(uint32)flags:X8}");
    }
    ui.Label("Color on the minimap");
    int color = info.ColorIndex;
    changed = _ColorPicker(ui, ref editor, "infocolor", ref color) || changed;
    if (changed)
    {
        editor.BeginChangeOf($"info{n}");
        info.TextureIndex = (uint32)texture;
        info.NumAnimationFrames = (uint32)frames;
        info.TextureWidth = (uint32)width;
        info.TextureHeight = (uint32)height;
        info.MappedTextureWidth = (uint32)mappedWidth;
        info.MappedTextureHeight = (uint32)mappedHeight;
        info.Flags = flags;
        info.ColorIndex = (uint8)color;
        _SetObjectInfo(ref editor, n, info);
    }
}

// ---- the labyrinth ----

void _DrawLabyrinth(Ui ui, ref Editor editor)
{
    var labdata = editor.Labdata;
    bool changed = false;
    int wallHeight = (int)labdata.WallHeight;
    int combat = labdata.Flags & 0x0f;
    int floorTexture = labdata.FloorTextureIndex;
    int ceilingTexture = labdata.CeilingTextureIndex;
    using (ui.Columns(2))
    {
        ui.Label("Wall height");
        changed = ui.IntBox("wallheight", ref wallHeight, 1, 65535) || changed;
        ui.Label("Combat background (0-15)");
        changed = ui.IntBox("combatbackground", ref combat, 0, 15) || changed;
        ui.Label("Floor texture (Floors.amb, 0: color)");
        changed = ui.IntBox("floortexture", ref floorTexture, 0, 255) || changed;
        ui.Label("Ceiling texture (0: color or sky)");
        changed = ui.IntBox("ceilingtexture", ref ceilingTexture, 0, 255) || changed;
    }
    ui.Note("The reference wall height is 341 (2/3 of the 512 of a block).");
    ui.Label("Floor color");
    int floorColor = labdata.FloorColorIndex;
    changed = _ColorPicker(ui, ref editor, "floorcolor", ref floorColor) || changed;
    ui.Label("Ceiling color (in maps with a sky: the color of the walls through which the sky shows)");
    int ceilingColor = labdata.CeilingColorIndex;
    changed = _ColorPicker(ui, ref editor, "ceilingcolor", ref ceilingColor) || changed;
    if (changed)
    {
        editor.BeginChangeOf("labyrinth");
        editor.Labdata.WallHeight = (uint32)wallHeight;
        editor.Labdata.Flags = (uint16)((labdata.Flags & 0xfff0) | combat);
        editor.Labdata.CombatBackground = (uint32)combat;
        editor.Labdata.FloorTextureIndex = (uint8)floorTexture;
        editor.Labdata.CeilingTextureIndex = (uint8)ceilingTexture;
        editor.Labdata.FloorColorIndex = (uint8)floorColor;
        editor.Labdata.CeilingColorIndex = (uint8)ceilingColor;
        _LabdataEdited(ref editor);
    }
}
