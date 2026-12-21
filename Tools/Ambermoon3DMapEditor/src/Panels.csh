// The side bar of the map page (tools, walls, objects, events, what the views show, the properties of the map) and the
// dialogs.

using System;
using System.IO;
using System.Drawing;
using System.Graphics;
using System.Image;
using System.Ui;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;
using Ambermoon.Data.Legacy.Serialization;

string ToolHelp(Tool tool)
{
    switch (tool)
    {
        case Tool.Player: return "Left: put the player on the block, right: look at the block";
        case Tool.Wall: return "Left: put the chosen wall on the block, right: empty the block";
        case Tool.Object: return "Left: put the chosen object on the block, right: empty the block";
        case Tool.Border: return "Left: make the block map border, right: empty the block";
        case Tool.Eraser: return "Left: empty the block (keeps its event), right: also remove the event";
        case Tool.Event: return "Left: give the block the chosen event, right: remove its event";
        case Tool.Picker: return "Click: take the wall, object or event of the block";
    }
    return "";
}

/// The text of the status line of the map page.
string StatusText(ref Editor editor)
{
    if (editor.HoverX >= 0)
        return BlockText(ref editor, editor.HoverX, editor.HoverY);
    return ToolHelp(editor.Tool);
}

List<string> AutomapTypeNames()
{
    var names = List<string>.Create();
    for (var i = 0; i <= (int)AutomapType.GotoPoint; i += 1)
        names.Add(EnumText((AutomapType)(uint16)i, false));
    return names;
}

/// A line about an event chain (1-based): its number, the first event and the automap type.
string ChainText(ref Editor editor, int chain)
{
    var map = editor.Map;
    if (chain < 1 || chain > map.EventList.Count())
        return $"{chain:X2}: <none>";
    var e = map.Events.Get(map.EventList[chain - 1]);
    var type = editor.EventAutomapType(chain);
    string automap = type == AutomapType.None ? "" : $" [{EnumText(type, false)}]";
    return $"{chain:X2}: {e.Type}{automap}";
}

// a grid of images to choose from (1-based); returns the chosen one or 0
int _ImageGrid(Ui ui, string id, List<Image> images, List<Rect> sources, int selected, int columns, int cellWidth, int cellHeight)
{
    int count = images.Count();
    if (count == 0)
        return 0;
    int rows = (count + columns - 1) / columns;
    var area = ui.Area(id, columns * cellWidth, rows * cellHeight);
    var input = ui.Input();
    int hovered = 0;
    if (ui.Hovered() && input.MouseX >= area.X && input.MouseY >= area.Y)
    {
        int cx = (int)((int64)(input.MouseX - area.X) * columns / Math.Max(1, area.Width));
        int cy = (int)((int64)(input.MouseY - area.Y) * rows / Math.Max(1, area.Height));
        int index = 1 + cx + cy * columns;
        if (cx < columns && index <= count)
            hovered = index;
    }
    var canvas = ui.Canvas();
    canvas.FillRect(area, Color.FromRgb(30, 30, 30));
    var font = ui.Font();
    for (var i = 0; i < count; i += 1)
    {
        var cell = CellRect(area, columns, rows, i % columns, i / columns);
        var inner = Rect.Create(cell.X + 2, cell.Y + 2, cell.Width - 4, cell.Height - 4);
        canvas.DrawImage(images[i], sources[i], inner);
        canvas.Text(font, cell.X + 3, cell.Y + 2, (i + 1).ToString(), Color.White());
        if (i + 1 == selected)
            canvas.StrokeRect(cell, 2, Color.FromRgb(255, 230, 0));
        else if (i + 1 == hovered)
            canvas.StrokeRect(cell, 1, Color.FromRgb(200, 200, 200));
    }
    if (ui.Clicked() && hovered > 0)
        return hovered;
    return 0;
}

void _ToolRadio(Ui ui, ref Editor editor, string label, Tool tool)
{
    int value = (int)editor.Tool;
    if (ui.Radio(label, ref value, (int)tool))
        editor.Tool = tool;
    ui.Tooltip(ToolHelp(tool));
}

/// The side bar of the map page.
void DrawSideBar(Ui ui, ref Editor editor)
{
    using (ui.Scroll("side", 0))
    {
        using (ui.Panel("Tools"))
        {
            using (ui.Columns(2))
            {
                _ToolRadio(ui, ref editor, "Player", Tool.Player);
                _ToolRadio(ui, ref editor, "Wall", Tool.Wall);
                _ToolRadio(ui, ref editor, "Object", Tool.Object);
                _ToolRadio(ui, ref editor, "Map border", Tool.Border);
                _ToolRadio(ui, ref editor, "Eraser", Tool.Eraser);
                _ToolRadio(ui, ref editor, "Event", Tool.Event);
                _ToolRadio(ui, ref editor, "Picker", Tool.Picker);
            }
        }

        using (ui.Panel($"Walls ({editor.Labdata.Walls.Count()})"))
        {
            var sources = List<Rect>.Create();
            foreach (var image in editor.Textures.Walls)
                sources.Add(Rect.Create(0, 0, image.Width, image.Height));
            int chosen = _ImageGrid(ui, "wallgrid", editor.Textures.Walls, sources, editor.SelectedWall, 4, 64, 40);
            if (chosen > 0)
            {
                editor.SelectedWall = chosen;
                editor.Tool = Tool.Wall;
            }
        }

        using (ui.Panel($"Objects ({editor.Labdata.Objects.Count()})"))
        {
            var images = List<Image>.Create();
            var sources = List<Rect>.Create();
            foreach (var obj in editor.Labdata.Objects)
            {
                int index = obj.SubObjects.Count() == 0 ? -1 : editor.Labdata.IndexOfObjectInfo(obj.SubObjects[0].Object);
                if (index >= 0 && index < editor.Textures.Objects.Count())
                {
                    var info = obj.SubObjects[0].Object;
                    images.Add(editor.Textures.Objects[index]);
                    sources.Add(Rect.Create(0, 0, (int)info.TextureWidth, (int)info.TextureHeight));
                }
                else
                {
                    images.Add(Image.Create(1, 1));
                    sources.Add(Rect.Create(0, 0, 1, 1));
                }
            }
            int chosen = _ImageGrid(ui, "objectgrid", images, sources, editor.SelectedObject, 4, 64, 64);
            if (chosen > 0)
            {
                editor.SelectedObject = chosen;
                editor.Tool = Tool.Object;
            }
        }

        using (ui.Panel($"Events ({editor.Map.EventList.Count()})"))
        {
            using (ui.Scroll("chains", 140))
            {
                for (var i = 1; i <= editor.Map.EventList.Count(); i += 1)
                {
                    using (ui.Id(i))
                    {
                        if (ui.ListItem(ChainText(ref editor, i), editor.LastEvent == i))
                        {
                            editor.LastEvent = i;
                            editor.Tool = Tool.Event;
                        }
                    }
                }
            }
            if (ui.Button("Edit events... (F5)"))
                editor.Page = Page.Events;
        }

        DrawSettings3D(ui, ref editor);
        DrawSettings2D(ui, ref editor);
        DrawMapProperties(ui, ref editor);
    }
}

void DrawSettings3D(Ui ui, ref Editor editor)
{
    using (ui.Panel("3D view"))
    {
        using (ui.Columns(2))
        {
            ui.Checkbox("Floor", ref editor.Settings.ShowFloor);
            ui.Checkbox("Floor texture", ref editor.Settings.ShowFloorTexture);
            ui.Checkbox("Ceiling / sky", ref editor.Settings.ShowCeiling);
            ui.Checkbox("Ceiling texture", ref editor.Settings.ShowCeilingTexture);
            ui.Checkbox("Walls", ref editor.Settings.ShowWalls);
            ui.Checkbox("Wall textures", ref editor.Settings.ShowWallTextures);
            ui.Checkbox("Objects", ref editor.Settings.ShowObjects);
            ui.Checkbox("Object textures", ref editor.Settings.ShowObjectTextures);
            ui.Checkbox("Through walls", ref editor.Settings.NoWallClip);
            ui.Checkbox("Through objects", ref editor.Settings.NoObjectClip);
            ui.Checkbox("Speed boost", ref editor.Settings.SpeedBoost);
            bool coarse = editor.Settings.PixelSize == 2;
            if (ui.Checkbox("Coarse pixels", ref coarse))
                editor.Settings.PixelSize = coarse ? 2 : 1;
            ui.Tooltip("Draws every second pixel: faster in big windows");
        }
    }
}

void DrawSettings2D(Ui ui, ref Editor editor)
{
    using (ui.Panel("2D view"))
    {
        int mode = editor.Settings.ShowAsAutomap ? 1 : 0;
        using (ui.Row())
        {
            if (ui.Radio("Textures", ref mode, 0) || ui.Radio("Dungeon map", ref mode, 1))
                editor.Settings.ShowAsAutomap = mode == 1;
        }
        using (ui.Columns(2))
        {
            ui.Checkbox("Player", ref editor.Settings.ShowPlayer);
            ui.Checkbox("Events", ref editor.Settings.ShowEvents);
            ui.Checkbox("Grid", ref editor.Settings.ShowGrid);
            ui.Checkbox("Animation", ref editor.Settings.Animate);
        }
        using (ui.Row())
        {
            ui.Label("Zoom");
            ui.Slider("zoom2d", ref editor.Settings.Zoom, 1, 4);
        }
        ui.Checkbox("Show blocking for", ref editor.Settings.ShowBlockingModes);
        var classes = List<string>.Create();
        classes.Add("Party");
        for (var i = 1; i <= 14; i += 1)
            classes.Add($"Monsters {i}");
        ui.ComboBox("blockclass", ref editor.Settings.BlockingClass, classes);
    }
}

bool _FlagCheckbox(Ui ui, ref Editor editor, string label, MapFlags flag)
{
    bool value = (editor.Map.Flags & flag) != MapFlags.None;
    if (ui.Checkbox(label, ref value))
    {
        editor.BeginChange();
        editor.Map.Flags = value ? editor.Map.Flags | flag : editor.Map.Flags & ~flag;
        return true;
    }
    return false;
}

void DrawMapProperties(Ui ui, ref Editor editor)
{
    using (ui.Panel($"Map {editor.Map.Index}"))
    {
        string name = editor.Map.Name();
        if (name.Length > 0)
            ui.Note(name);
        ui.Note($"{editor.Map.Width} x {editor.Map.Height} blocks, saved to {editor.MapFile}Map_data.amb");
        bool texturesChanged = false;
        using (ui.Columns(2))
        {
            _FlagCheckbox(ui, ref editor, "Indoor", MapFlags.Indoor);
            _FlagCheckbox(ui, ref editor, "Outdoor", MapFlags.Outdoor);
            _FlagCheckbox(ui, ref editor, "Dungeon", MapFlags.Dungeon);
            _FlagCheckbox(ui, ref editor, "Automapper", MapFlags.Automapper);
            _FlagCheckbox(ui, ref editor, "Can rest", MapFlags.CanRest);
            if (_FlagCheckbox(ui, ref editor, "Sky", MapFlags.Sky))
                texturesChanged = true;
            _FlagCheckbox(ui, ref editor, "Sleep 8 hours", MapFlags.NoSleepUntilDawn);
            _FlagCheckbox(ui, ref editor, "Can use magic", MapFlags.CanUseMagic);
            _FlagCheckbox(ui, ref editor, "No mark/return", MapFlags.NoMarkOrReturn);
        }
        var worlds = List<string>.Create();
        worlds.Add("Lyramion");
        worlds.Add("Forest Moon");
        worlds.Add("Morag");
        int world = (int)editor.Map.World;
        using (ui.Row())
        {
            ui.Label("World");
            if (ui.ComboBox("world", ref world, worlds))
            {
                editor.BeginChange();
                editor.Map.World = (World)(uint8)world;
                texturesChanged = true;
            }
        }
        int palette = (int)editor.Map.PaletteIndex;
        using (ui.Row())
        {
            ui.Label("Palette");
            using (ui.Column(80))
            {
                if (ui.IntBox("palette", ref palette, 1, 255))
                {
                    editor.BeginChangeOf("palette");
                    editor.Map.PaletteIndex = (uint32)palette;
                    texturesChanged = true;
                }
            }
        }
        var songs = List<string>.Create();
        for (var i = 0; i < 64; i += 1)
        {
            string song = EnumText((Song)(uint8)i, false);
            if (song.Length == 0 || (i > 0 && song == i.ToString()))
                break;
            songs.Add($"{i}: {song}");
        }
        int music = (int)editor.Map.MusicIndex;
        using (ui.Row())
        {
            ui.Label("Music");
            if (music < songs.Count() && ui.ComboBox("music", ref music, songs))
            {
                editor.BeginChange();
                editor.Map.MusicIndex = (uint32)music;
            }
        }
        int background = (int)editor.Map.LabyrinthBackgroundIndex;
        using (ui.Row())
        {
            ui.Label("Town background");
            using (ui.Column(80))
            {
                if (ui.IntBox("labbackground", ref background, 0, 3))
                {
                    editor.BeginChangeOf("labbackground");
                    editor.Map.LabyrinthBackgroundIndex = (uint32)background;
                }
            }
        }
        ui.Note("Town background: 0 none, 1 Lyramion, 2 Forest Moon, 3 Morag");
        var labdataNames = List<string>.Create();
        int current = -1;
        for (var i = 0; i < editor.LabdataIndices.Count(); i += 1)
        {
            labdataNames.Add($"Labyrinth data {editor.LabdataIndices[i]}");
            if (editor.LabdataIndices[i] == (int)editor.Map.TilesetOrLabdataIndex)
                current = i;
        }
        using (ui.Row())
        {
            ui.Label("Labyrinth");
            int chosen = current;
            if (ui.ComboBox("labdata", ref chosen, labdataNames) && chosen >= 0)
                ChangeLabdata(ref editor, editor.LabdataIndices[chosen]);
        }
        if (texturesChanged)
            editor.Textures = LabTextures.Create(editor.Labdata, editor.Map, ref editor.Graphics);
    }
}

/// Lets the map use other labyrinth data (only when the current one has no unsaved changes, which would be lost).
void ChangeLabdata(ref Editor editor, int index)
{
    if (index == (int)editor.Map.TilesetOrLabdataIndex)
        return;
    if (editor.LabdataChanged())
    {
        ShowError(ref editor, "The labyrinth data has unsaved changes. Save them before the map gets other labyrinth data.");
        return;
    }
    var bytes = editor.Subfile("2Lab_data.amb", index);
    var result = editor.ReadLabdataBytes(bytes);
    if (result is error e)
    {
        ShowError(ref editor, e.Message);
        return;
    }
    if (result is Labdata labdata)
    {
        editor.BeginChange();
        editor.Map.TilesetOrLabdataIndex = (uint32)index;
        editor.Labdata = labdata;
        editor.OriginalLabdata = bytes;
        editor.Textures = LabTextures.Create(labdata, editor.Map, ref editor.Graphics);
        editor.Assets.Clamp(ref editor.Labdata);
        editor.SelectedWall = Math.Min(editor.SelectedWall, labdata.Walls.Count());
        editor.SelectedObject = Math.Min(editor.SelectedObject, labdata.Objects.Count());
    }
}

// ---- dialogs ----

void MessageDialog(Ui ui, ref Editor editor)
{
    using (ui.Modal("message", "Ambermoon 3D Map Editor"))
    {
        ui.Text(editor.Message);
        if (ui.Button("OK") || ui.Input().Pressed(Key.Enter) || ui.Input().Pressed(Key.Escape))
            editor.ShowMessage = false;
    }
}

void ShowError(ref Editor editor, string text)
{
    editor.Message = text;
    editor.ShowMessage = true;
}

void OpenGameDataDialog(Ui ui, ref Editor editor)
{
    using (ui.Modal("gamedata", "Open game data"))
    {
        ui.Text("The folder with the files of the game (Amberfiles of an installation, or the extracted files):");
        using (ui.Row())
        {
            ui.TextBox("gamedatapath", ref editor.FilePath);
            if (ui.Button("Browse..."))
                editor.ShowOpenFile = true;
        }
        using (ui.Row())
        {
            if (ui.Button("Open") || ui.Submitted("gamedatapath"))
            {
                string path = editor.FilePath.Trim().ToString();
                if (!Directory.Exists(path) && File.Exists(path))
                    path = Path.GetDirectory(path);
                if (editor.LoadGameData(path) is error e)
                    ShowError(ref editor, e.Message);
                else
                {
                    editor.ShowOpenGameData = false;
                    editor.DialogSelection = -1;
                    editor.ShowOpenMap = true;
                    SaveConfig(editor.GameDataPath);
                }
            }
            if (ui.Button("Cancel") || ui.Input().Pressed(Key.Escape))
                editor.ShowOpenGameData = false;
        }
    }
    if (editor.ShowOpenFile)
    {
        var result = ui.FileDialog("gamedatafile", "Choose the folder of the game data", ref editor.FilePath, FileDialogMode.Folder);
        if (result != UiDialogResult.None)
            editor.ShowOpenFile = false;
    }
}

void OpenMapDialog(Ui ui, ref Editor editor)
{
    using (ui.Modal("openmap", "Open map"))
    {
        ui.Note($"The 3D maps of {editor.GameDataPath}");
        using (ui.Row())
        {
            ui.Label("Filter");
            ui.TextBox("mapfilter", ref editor.MapFilter);
        }
        string filter = editor.MapFilter.Trim().ToString().ToLower();
        int first = -1;
        using (ui.Scroll("maplist", 300))
        {
            for (var i = 0; i < editor.MapIndices.Count(); i += 1)
            {
                if (filter.Length > 0 && !editor.MapNames[i].ToLower().Contains(filter))
                    continue;
                if (first < 0)
                    first = i;
                using (ui.Id(i))
                {
                    if (ui.ListItem(editor.MapNames[i], editor.DialogSelection == i))
                        editor.DialogSelection = i;
                }
            }
        }
        using (ui.Row())
        {
            bool open = ui.Button("Open") || ui.Input().Pressed(Key.Enter);
            int selection = editor.DialogSelection;
            if (open && selection < 0)
                selection = first;
            if (open && selection >= 0 && selection < editor.MapIndices.Count())
            {
                if (editor.OpenMap(editor.MapIndices[selection]) is error e)
                    ShowError(ref editor, e.Message);
                editor.ShowOpenMap = false;
            }
            if (ui.Button("New map..."))
            {
                editor.ShowOpenMap = false;
                OpenNewMapDialog(ref editor);
            }
            if (ui.Button("Cancel") || ui.Input().Pressed(Key.Escape))
                editor.ShowOpenMap = false;
        }
    }
}

void OpenNewMapDialog(ref Editor editor)
{
    // the first free index after the 3D maps of the main game
    int index = 300;
    while (editor.MapIndices.Contains((uint32)index) || editor.Maps.MapIndices().Contains((uint32)index))
        index += 1;
    editor.DialogIndex = index;
    editor.DialogLabdata = 0;
    editor.ShowNewMap = true;
}

void NewMapDialog(Ui ui, ref Editor editor)
{
    using (ui.Modal("newmap", "New 3D map"))
    {
        using (ui.Row())
        {
            ui.Label("Map index");
            using (ui.Column(100))
            {
                ui.IntBox("newindex", ref editor.DialogIndex, 257, 1023);
            }
        }
        ui.Note("300-399: 3Map_data.amb, others: 2Map_data.amb");
        using (ui.Row())
        {
            ui.Radio("Indoor", ref editor.DialogType, 0);
            ui.Radio("Town (sky)", ref editor.DialogType, 1);
            ui.Radio("Dungeon", ref editor.DialogType, 2);
        }
        var worlds = List<string>.Create();
        worlds.Add("Lyramion");
        worlds.Add("Forest Moon");
        worlds.Add("Morag");
        using (ui.Row())
        {
            ui.Label("World");
            ui.ComboBox("newworld", ref editor.DialogWorld, worlds);
        }
        using (ui.Row())
        {
            ui.Label("Size");
            using (ui.Column(80)) { ui.IntBox("newwidth", ref editor.DialogWidth, 3, 255); }
            ui.Label("x");
            using (ui.Column(80)) { ui.IntBox("newheight", ref editor.DialogHeight, 3, 255); }
        }
        var labdataNames = List<string>.Create();
        foreach (var index in editor.LabdataIndices)
            labdataNames.Add($"Labyrinth data {index}");
        using (ui.Row())
        {
            ui.Label("Labyrinth");
            ui.ComboBox("newlabdata", ref editor.DialogLabdata, labdataNames);
        }
        ui.Checkbox("Map border around the map", ref editor.DialogBorder);
        bool exists = editor.Maps.MapIndices().Contains((uint32)editor.DialogIndex);
        if (exists)
            ui.Note($"Map {editor.DialogIndex} exists already.");
        using (ui.Row())
        {
            if (ui.Button("Create") && !exists && editor.DialogLabdata >= 0 && editor.DialogLabdata < editor.LabdataIndices.Count())
            {
                if (editor.NewMap((uint32)editor.DialogIndex, editor.DialogType, (World)(uint8)editor.DialogWorld, editor.DialogWidth,
                                  editor.DialogHeight, editor.LabdataIndices[editor.DialogLabdata], editor.DialogBorder) is error e)
                    ShowError(ref editor, e.Message);
                editor.ShowNewMap = false;
            }
            if (ui.Button("Cancel") || ui.Input().Pressed(Key.Escape))
                editor.ShowNewMap = false;
        }
    }
}

void UnsavedDialog(Ui ui, ref Editor editor)
{
    using (ui.Modal("unsaved", "Unsaved changes"))
    {
        ui.Text($"Map {editor.Map.Index} has changes that are not saved.");
        using (ui.Row())
        {
            int action = 0;
            if (ui.Button("Save"))
            {
                if (editor.SaveToGameData() is error e)
                    ShowError(ref editor, e.Message);
                else
                    action = editor.PendingAction;
            }
            if (ui.Button("Discard"))
                action = editor.PendingAction;
            if (ui.Button("Cancel") || ui.Input().Pressed(Key.Escape))
                editor.ShowUnsaved = false;
            if (action != 0)
            {
                editor.ShowUnsaved = false;
                RunAction(ref editor, action, true);
            }
        }
    }
}

/// Opens a map, a new map, quits or opens other game data; asks first if there are unsaved changes.
void RunAction(ref Editor editor, int action, bool confirmed)
{
    if (!confirmed && editor.Dirty())
    {
        editor.PendingAction = action;
        editor.ShowUnsaved = true;
        return;
    }
    switch (action)
    {
        case 1:
            editor.DialogSelection = -1;
            editor.ShowOpenMap = true;
            break;
        case 2:
            OpenNewMapDialog(ref editor);
            break;
        case 3:
            editor.Quit = true;
            break;
        case 4:
            editor.FilePath = editor.GameDataPath;
            editor.ShowOpenGameData = true;
            break;
        default:
            break;
    }
}

void SaveFileDialog(Ui ui, ref Editor editor)
{
    var result = ui.FileDialog("savefile", "Save the map data to a file", ref editor.FilePath, FileDialogMode.Save);
    if (result == UiDialogResult.Ok)
    {
        if (editor.SaveToFile(editor.FilePath) is error e)
            ShowError(ref editor, e.Message);
        else
            editor.Status = $"Saved to {editor.FilePath}";
    }
    if (result != UiDialogResult.None)
        editor.ShowSaveFile = false;
}
