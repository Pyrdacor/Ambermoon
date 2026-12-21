// The state of the editor: the game data, the 3D map and its labyrinth data that are edited, the player of the 3D
// view, the tools, and the history for undo and redo.
//
// The map and the labyrinth data are always read from their bytes (never shared with the caches of the MapManager),
// and the history keeps them as bytes as well: a step back reads them again, which gives copies that share nothing.

using System;
using System.IO;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;
using Ambermoon.Data.Legacy;
using Ambermoon.Data.Legacy.Serialization;

enum Tool : int32
{
    Player,
    Wall,
    Object,
    Border,
    Eraser,
    Event,
    Picker
}

enum Page : int32
{
    Map,
    Events,
    Assets
}

/// A state of the map and its labyrinth data as they are stored.
struct Snapshot
{
    uint8[] Map;
    uint8[] Labdata;
}

const int HistorySize = 128;

struct Editor
{
    // ---- game data ----
    string GameDataPath;
    bool GameDataLoaded;
    GameData GameData;
    MapManager Maps;
    GameGraphics Graphics;
    /// The 3D maps of the game data (index and name) for the open dialog.
    List<uint32> MapIndices;
    List<string> MapNames;
    /// The numbers of the labyrinth data files of 2Lab_data.amb.
    List<int> LabdataIndices;

    // ---- the map ----
    bool MapLoaded;
    Map Map;
    Labdata Labdata;
    LabTextures Textures;
    /// The data of the map as it was read or saved last (empty for a new map).
    uint8[] OriginalMapData;
    /// The labyrinth data as it was read or saved last.
    uint8[] OriginalLabdata;
    /// The container the map belongs to (2 or 3 for 2Map_data.amb, 3Map_data.amb).
    int MapFile;

    // ---- history ----
    List<Snapshot> Undo;
    List<Snapshot> Redo;
    int ChangeCounter;
    int SavedAtChange;
    /// The field that was changed last (several changes of it in a row are one step of the history).
    string LastChange;

    // ---- the views ----
    Page Page;
    Player Player;
    ViewSettings Settings;
    Renderer Renderer;
    double Time;
    double LastMoveTime;
    Tool Tool;
    int SelectedWall;     // 1-based (0: none)
    int SelectedObject;   // 1-based (0: none)
    int LastEvent;        // the event (1-based number of the chain) the event tool gives a block
    int HoverX;
    int HoverY;           // the block under the mouse in the 2D view (-1: none)
    bool Painting;
    /// The last click was in the 3D or the 2D view: the keys move the player.
    bool ViewFocus;

    // ---- dialogs ----
    bool ShowOpenGameData;
    bool ShowOpenFile;
    bool ShowOpenMap;
    bool ShowNewMap;
    bool ShowSaveFile;
    bool ShowUnsaved;
    bool ShowMessage;
    string Message;
    int PendingAction;    // after the unsaved changes dialog: 1 open map, 2 new map, 3 quit, 4 open game data
    string FilePath;
    string MapFilter;
    int DialogSelection;
    int DialogIndex;
    int DialogType;       // new map: 0 indoor, 1 town with a sky, 2 dungeon
    int DialogWorld;
    int DialogWidth;
    int DialogHeight;
    int DialogLabdata;
    bool DialogBorder;
    bool Quit;
    string Status;

    // ---- the pages for events and assets ----
    EventEditor Events;
    AssetEditor Assets;

    static Editor Create()
    {
        return Editor
        {
            GameDataPath = "",
            MapIndices = List<uint32>.Create(),
            MapNames = List<string>.Create(),
            LabdataIndices = List<int>.Create(),
            OriginalMapData = new uint8[0],
            OriginalLabdata = new uint8[0],
            Undo = List<Snapshot>.Create(),
            Redo = List<Snapshot>.Create(),
            LastChange = "",
            Settings = ViewSettings.Create(),
            Renderer = Renderer.Create(),
            Tool = Tool.Player,
            SelectedWall = 1,
            SelectedObject = 1,
            HoverX = -1,
            HoverY = -1,
            Message = "",
            FilePath = "",
            MapFilter = "",
            DialogWidth = 30,
            DialogHeight = 30,
            DialogBorder = true,
            Status = "",
            Events = EventEditor.Create(),
            Assets = AssetEditor.Create()
        };
    }

    bool Dirty()
    {
        return MapLoaded && ChangeCounter != SavedAtChange;
    }

    // ---- game data ----

    /// Loads the game data of a folder (the folder Amberfiles of an installation, or a folder with the files).
    /// @error files are missing.
    Error<void> LoadGameData(string path)
    {
        var gameData = GameData.Create(LoadPreference.PreferExtracted, false);
        try gameData.Load(path);
        foreach (var name in ["2Map_data.amb", "2Lab_data.amb", "Palettes.amb", "2Wall3D.amb", "3Wall3D.amb", "2Object3D.amb",
                              "3Object3D.amb", "2Overlay3D.amb", "3Overlay3D.amb", "Floors.amb"])
        {
            if (!gameData.Files.ContainsKey(name))
                return error($"The file {name} was not found in '{path}'.");
        }
        Maps = try MapManager.Create(gameData);
        GameData = gameData;
        GameDataPath = path;
        GameDataLoaded = true;
        Graphics = GameGraphics.Load(gameData);
        MapLoaded = false;
        _ListMaps();
        return;
    }

    void _ListMaps()
    {
        MapIndices.Clear();
        MapNames.Clear();
        foreach (var index in Maps.MapIndices())
        {
            if (Maps.GetMap(index) is not Optional<Map> found)
                continue;
            if (found is not Map map)
                continue;
            if (map.Type != MapType.Map3D)
                continue;
            MapIndices.Add(index);
            string name = map.Name();
            MapNames.Add(name.Length == 0 ? $"{index:D3}" : $"{index:D3} {name}");
        }
        LabdataIndices.Clear();
        if (GameData.Files.TryGet("2Lab_data.amb") is FileContainer labdata)
        {
            foreach (var number in labdata.Numbers())
            {
                if (labdata.Files[number].Size() > 0)
                    LabdataIndices.Add(number);
            }
            LabdataIndices.Sort();
        }
    }

    // the data of a subfile of a container of the game data (empty if there is none)
    uint8[] Subfile(string name, int number)
    {
        if (GameData.Files.TryGet(name) is FileContainer container && container.Files.TryGet(number) is DataReader reader)
            return reader.ToArray();
        return new uint8[0];
    }

    // ---- maps ----

    /// Opens a 3D map of the game data.
    /// @error the map is missing, no 3D map or its labyrinth data is damaged.
    Error<void> OpenMap(uint32 index)
    {
        int file = 0;
        uint8[] data = new uint8[0];
        for (var f = 1; f <= 3 && file == 0; f += 1)
        {
            var bytes = Subfile($"{f}Map_data.amb", (int)index);
            if (bytes.Length > 0)
            {
                file = f;
                data = bytes;
            }
        }
        if (file == 0)
            return error($"There is no map {index}.");
        if (data.Length < 3 || data[2] != (uint8)MapType.Map3D)
            return error($"Map {index} is no 3D map.");
        var map = try _ReadMap(index, data);
        var texts = Subfile($"{file}Map_texts.amb", (int)index);
        if (texts.Length > 0)
            MapReader.ReadMapTexts(ref map, DataReader.FromData(texts));
        var labdataBytes = Subfile("2Lab_data.amb", (int)map.TilesetOrLabdataIndex);
        var labdata = try ReadLabdataBytes(labdataBytes);
        _SetMap(map, file, labdata);
        OriginalMapData = data;
        OriginalLabdata = labdataBytes;
        return;
    }

    static Error<Map> _ReadMap(uint32 index, uint8[] data)
    {
        var reader = DataReader.FromData(data);
        return MapReader.ReadMap(index, ref reader, null);
    }

    // the number of bytes the reader of maps reads of the data (-1 if it cannot be read)
    static int _MapLength(uint32 index, uint8[] data)
    {
        var reader = DataReader.FromData(data);
        if (MapReader.ReadMap(index, ref reader, null) is error)
            return -1;
        return reader.Position;
    }

    Error<Labdata> ReadLabdataBytes(uint8[] data)
    {
        if (data.Length == 0)
            return error("The labyrinth data of the map does not exist.");
        var reader = DataReader.FromData(data);
        return LabdataReader.ReadLabdata(ref reader, GameData);
    }

    /// Makes a new 3D map (type 0 indoor, 1 town with a sky, 2 dungeon) with the labyrinth data of a file of
    /// 2Lab_data.amb.
    /// @error the labyrinth data cannot be read.
    Error<void> NewMap(uint32 index, int type, World world, int width, int height, int labdataIndex, bool border)
    {
        var labdataBytes = Subfile("2Lab_data.amb", labdataIndex);
        var labdata = try ReadLabdataBytes(labdataBytes);
        var map = Map.Create(index);
        map.Type = MapType.Map3D;
        map.World = world;
        map.Width = width;
        map.Height = height;
        map.TilesetOrLabdataIndex = (uint32)labdataIndex;
        map.PaletteIndex = 1;
        map.Flags = MapFlags.Automapper | MapFlags.CanRest | MapFlags.CanUseMagic;
        if (type == 0)
        {
            map.Flags = map.Flags | MapFlags.Indoor;
            map.MusicIndex = (uint32)Song.DontLookBach;
        }
        else if (type == 1)
        {
            map.Flags = map.Flags | MapFlags.Outdoor | MapFlags.Sky;
            map.MusicIndex = (uint32)Song.PloddingAlong;
            map.LabyrinthBackgroundIndex = 1 + (uint32)world;
        }
        else
        {
            map.Flags = map.Flags | MapFlags.Dungeon | MapFlags.NoSleepUntilDawn;
            map.MusicIndex = (uint32)Song.SapphireFireballsOfPureLove;
        }
        map.Blocks = new MapBlock[width * height];
        if (border)
        {
            for (var y = 0; y < height; y += 1)
            {
                for (var x = 0; x < width; x += 1)
                {
                    if (x == 0 || y == 0 || x == width - 1 || y == height - 1)
                        map.Blocks[x + y * width] = MapBlock { MapBorder = true };
                }
            }
        }
        _SetMap(map, index >= 300 && index < 400 ? 3 : 2, labdata);
        OriginalMapData = new uint8[0];
        OriginalLabdata = labdataBytes;
        ChangeCounter = 1; // a new map is not saved yet
        return;
    }

    void _SetMap(Map map, int file, Labdata labdata)
    {
        Map = map;
        Labdata = labdata;
        Textures = LabTextures.Create(labdata, map, ref Graphics);
        MapFile = file;
        MapLoaded = true;
        Undo.Clear();
        Redo.Clear();
        ChangeCounter = 0;
        SavedAtChange = 0;
        LastChange = "";
        HoverX = -1;
        HoverY = -1;
        Painting = false;
        ViewFocus = true;
        Player = StartPosition(map);
        SelectedWall = labdata.Walls.Count() > 0 ? 1 : 0;
        SelectedObject = labdata.Objects.Count() > 0 ? 1 : 0;
        LastEvent = 0;
        Events.Reset();
        Assets.Reset();
    }

    /// The data of the map as it is stored. The 320 bytes of the character references are taken from the original data
    /// when the writer gives the same references (unused references can hold data the reader drops).
    /// @error the map cannot be written.
    Error<uint8[]> MapData()
    {
        var writer = new DataWriter();
        try MapWriter.WriteMap(Map, ref writer);
        var data = writer.ToArray();
        if (OriginalMapData.Length >= 332 && data.Length >= 332 && _SameCharacters(OriginalMapData, data))
            Array.Copy(OriginalMapData, 12, data, 12, 320);
        // the bytes after the data (the one that makes the size even, more in some maps) can have any value in the
        // files of the game: they are kept while the data has the same size
        if (OriginalMapData.Length > 0)
        {
            int length = _MapLength(Map.Index, data);
            if (length >= 0 && length < OriginalMapData.Length && _MapLength(Map.Index, OriginalMapData) == length)
            {
                var kept = new uint8[OriginalMapData.Length];
                Array.Copy(data, 0, kept, 0, length);
                Array.Copy(OriginalMapData, length, kept, length, OriginalMapData.Length - length);
                data = kept;
            }
            // the names of the goto points can have bytes after their end (the reader drops them): they are kept while
            // the goto points are the same
            var reader = DataReader.FromData(data);
            var originalReader = DataReader.FromData(OriginalMapData);
            if (MapReader.ReadGotoPoints(ref reader) is MapGotoPoints written &&
                MapReader.ReadGotoPoints(ref originalReader) is MapGotoPoints read && _SameGotoPoints(written.GotoPoints, read.GotoPoints))
                Array.Copy(OriginalMapData, read.Offset, data, written.Offset, 2 + read.GotoPoints.Count() * 20);
        }
        return data;
    }

    // whether the written goto points `a` are the read ones `b`
    static bool _SameGotoPoints(List<GotoPoint> a, List<GotoPoint> b)
    {
        if (a.Count() != b.Count())
            return false;
        for (var i = 0; i < a.Count(); i += 1)
        {
            var p = a[i];
            var q = b[i];
            // the writer keeps 15 characters of a name (the original 16 without an end), which the reader trims
            string name = q.Name.Length > 15 ? q.Name.Substring(0, 15).Trim().ToString() : q.Name;
            if (p.X != q.X || p.Y != q.Y || p.Direction != q.Direction || p.Index != q.Index || p.Name != name)
                return false;
        }
        return true;
    }

    // whether the used character references (up to the first empty one) are the same
    static bool _SameCharacters(uint8[] a, uint8[] b)
    {
        for (var i = 0; i < 32; i += 1)
        {
            int at = 12 + i * 10;
            bool emptyA = a[at] == 0;
            bool emptyB = b[at] == 0;
            if (emptyA != emptyB)
                return false;
            if (emptyA)
                return true;
            for (var j = 0; j < 10; j += 1)
            {
                if (a[at + j] != b[at + j])
                    return false;
            }
        }
        return true;
    }

    /// The labyrinth data as it is stored.
    uint8[] LabdataData()
    {
        var writer = new DataWriter();
        LabdataReader.WriteLabdata(Labdata, ref writer);
        var data = writer.ToArray();
        _KeepInfoReferences(data, OriginalLabdata);
        return data;
    }

    // The writer lets a part of an object refer to the first object info with its values. Where the original data
    // refers to another object info with the same values, that reference is kept (unchanged data stays the same).
    static void _KeepInfoReferences(uint8[] data, uint8[] original)
    {
        const int objectSize = 2 + 8 * 8;
        const int infoSize = 14;
        if (data.Length < 10 || original.Length < 10)
            return;
        int objects = _Word(data, 8);
        if (objects != _Word(original, 8))
            return;
        int infoStart = 10 + objects * objectSize;
        if (data.Length < infoStart + 2 || original.Length < infoStart)
            return;
        int infos = _Word(data, infoStart);
        if (data.Length < infoStart + 2 + infos * infoSize)
            return;
        for (var o = 0; o < objects; o += 1)
        {
            for (var n = 0; n < 8; n += 1)
            {
                int at = 10 + o * objectSize + 2 + n * 8 + 6;
                int written = _Word(data, at);
                int kept = _Word(original, at);
                if (written == kept || written == 0 || kept == 0 || kept > infos)
                    continue;
                bool same = true;
                for (var i = 0; i < infoSize && same; i += 1)
                    same = data[infoStart + 2 + (written - 1) * infoSize + i] == data[infoStart + 2 + (kept - 1) * infoSize + i];
                if (same)
                {
                    data[at] = original[at];
                    data[at + 1] = original[at + 1];
                }
            }
        }
    }

    static int _Word(uint8[] data, int at)
    {
        return ((int)data[at] << 8) | (int)data[at + 1];
    }

    /// Whether the labyrinth data differs from the one that was read or saved.
    bool LabdataChanged()
    {
        return !SameBytes(LabdataData(), OriginalLabdata);
    }

    /// Saves the map and, if it changed, its labyrinth data into the game data.
    /// @error a file cannot be written.
    Error<void> SaveToGameData()
    {
        var data = try MapData();
        int index = (int)Map.Index;
        try ReplaceSubfile(Path.Combine(GameDataPath, $"{MapFile}Map_data.amb"), index, data);
        // the game loads the texts of every map: the container of the texts must have a file for it (empty or not)
        var textsPath = Path.Combine(GameDataPath, $"{MapFile}Map_texts.amb");
        if (File.Exists(textsPath))
            try EnsureSubfileCount(textsPath, index);
        var labdata = LabdataData();
        if (!SameBytes(labdata, OriginalLabdata))
        {
            int labdataIndex = (int)Map.TilesetOrLabdataIndex;
            // 3Lab_data.amb has the same data as 2Lab_data.amb
            try ReplaceSubfile(Path.Combine(GameDataPath, "2Lab_data.amb"), labdataIndex, labdata);
            var third = Path.Combine(GameDataPath, "3Lab_data.amb");
            if (File.Exists(third))
                try ReplaceSubfile(third, labdataIndex, labdata);
            OriginalLabdata = labdata;
        }
        OriginalMapData = data;
        SavedAtChange = ChangeCounter;
        LastChange = "";
        // the game data on disk changed: read it again for the list of maps
        var reloaded = GameData.Create(LoadPreference.PreferExtracted, false);
        if (reloaded.Load(GameDataPath) is not error)
        {
            GameData = reloaded;
            if (MapManager.Create(reloaded) is MapManager maps)
                Maps = maps;
            _ListMaps();
        }
        return;
    }

    /// Saves the data of the map into a file of its own.
    /// @error the file cannot be written.
    Error<void> SaveToFile(string path)
    {
        var data = try MapData();
        if (File.WriteAllBytes(path, data) is error)
            return error($"Could not write '{path}'.");
        return;
    }

    // ---- history ----

    Snapshot TakeSnapshot()
    {
        var writer = new DataWriter();
        // a map that cannot be written (it can always be written as the editor keeps the automap types) keeps the bytes
        // it was read from
        var mapData = MapWriter.WriteMap(Map, ref writer) is error ? OriginalMapData : writer.ToArray();
        return Snapshot { Map = mapData, Labdata = LabdataData() };
    }

    void _Restore(Snapshot snapshot)
    {
        if (_ReadMap(Map.Index, snapshot.Map) is Map map)
        {
            map.Texts = Map.Texts;
            Map = map;
        }
        if (!SameBytes(snapshot.Labdata, LabdataData()) && ReadLabdataBytes(snapshot.Labdata) is Labdata labdata)
            Labdata = labdata;
        Textures = LabTextures.Create(Labdata, Map, ref Graphics);
        Events.Reset();
        Assets.Clamp(ref Labdata);
    }

    /// Remembers the state before a change (one step of the history) and counts the change.
    void BeginChange()
    {
        BeginChangeOf("");
    }

    /// Like [BeginChange], but further changes of the same field (`key`, not empty) right after it are the same step.
    void BeginChangeOf(string key)
    {
        if (key.Length > 0 && key == LastChange && Redo.Count() == 0 && Undo.Count() > 0)
            return;
        LastChange = key;
        Undo.Add(TakeSnapshot());
        if (Undo.Count() > HistorySize)
            Undo.RemoveAt(0);
        Redo.Clear();
        ChangeCounter += 1;
    }

    void DoUndo()
    {
        if (Undo.Count() == 0)
            return;
        Redo.Add(TakeSnapshot());
        var snapshot = Undo[Undo.Count() - 1];
        Undo.RemoveAt(Undo.Count() - 1);
        _Restore(snapshot);
        ChangeCounter -= 1;
        LastChange = "";
    }

    void DoRedo()
    {
        if (Redo.Count() == 0)
            return;
        Undo.Add(TakeSnapshot());
        var snapshot = Redo[Redo.Count() - 1];
        Redo.RemoveAt(Redo.Count() - 1);
        _Restore(snapshot);
        ChangeCounter += 1;
        LastChange = "";
    }

    // ---- labyrinth data ----

    /// Makes the graphics of the labyrinth data again after a change; a change whose textures cannot be read is undone.
    /// Returns whether the change stays.
    bool LabdataChangedNow()
    {
        var result = ReadLabdataBytes(LabdataData());
        if (result is Labdata labdata)
        {
            Labdata = labdata;
            Textures = LabTextures.Create(Labdata, Map, ref Graphics);
            return true;
        }
        Message = result is error e ? $"The change cannot be used: {e.Message}" : "The change cannot be used.";
        ShowMessage = true;
        if (Undo.Count() > 0)
        {
            var snapshot = Undo[Undo.Count() - 1];
            Undo.RemoveAt(Undo.Count() - 1);
            _Restore(snapshot);
            ChangeCounter -= 1;
            LastChange = "";
        }
        return false;
    }

    /// The maps of the game data that use the labyrinth data of the map (with the map itself as it is now).
    List<Map> MapsWithLabdata()
    {
        var maps = List<Map>.Create();
        maps.Add(Map);
        foreach (var index in MapIndices)
        {
            if (index == Map.Index)
                continue;
            if (Maps.GetMap(index) is Optional<Map> found && found is Map map && map.TilesetOrLabdataIndex == Map.TilesetOrLabdataIndex)
                maps.Add(map);
        }
        return maps;
    }

    /// The number of blocks of all maps with this labyrinth data that use a wall (`wall` true) or an object (1-based).
    int UsesOf(bool wall, int number)
    {
        int count = 0;
        foreach (var map in MapsWithLabdata())
        {
            foreach (var block in map.Blocks)
            {
                if (block.MapBorder)
                    continue;
                if (wall && block.ObjectIndex == 0 && (int)block.WallIndex == number)
                    count += 1;
                if (!wall && (int)block.ObjectIndex == number)
                    count += 1;
            }
        }
        return count;
    }

    // ---- blocks ----

    bool InMap(int x, int y)
    {
        return x >= 0 && y >= 0 && x < Map.Width && y < Map.Height;
    }

    void SetBlock(int x, int y, MapBlock block)
    {
        Map.Blocks[x + y * Map.Width] = block;
    }

    /// Uses the tool on a block (`secondary`: the right mouse button).
    void Paint(int x, int y, bool secondary)
    {
        if (!InMap(x, y))
            return;
        var block = Map.Blocks[x + y * Map.Width];
        var cleared = MapBlock { MapEventId = block.MapEventId };
        switch (Tool)
        {
            case Tool.Wall:
                if (secondary || SelectedWall < 1)
                    SetBlock(x, y, cleared);
                else
                    SetBlock(x, y, MapBlock { WallIndex = (uint32)SelectedWall, MapEventId = block.MapEventId });
                break;
            case Tool.Object:
                if (secondary || SelectedObject < 1)
                    SetBlock(x, y, cleared);
                else
                    SetBlock(x, y, MapBlock { ObjectIndex = (uint32)SelectedObject, MapEventId = block.MapEventId });
                break;
            case Tool.Border:
                SetBlock(x, y, secondary ? cleared : MapBlock { MapBorder = true, MapEventId = block.MapEventId });
                break;
            case Tool.Eraser:
                SetBlock(x, y, secondary ? MapBlock { } : cleared);
                break;
            default:
                break;
        }
    }

    /// Gives a block an event (the 1-based number of an event chain, 0: none).
    void SetEvent(int x, int y, int chain)
    {
        if (!InMap(x, y))
            return;
        var block = Map.Blocks[x + y * Map.Width];
        block.MapEventId = (uint32)chain;
        SetBlock(x, y, block);
    }

    /// Takes the wall, the object or the event of a block for the tools.
    void Pick(int x, int y)
    {
        if (!InMap(x, y))
            return;
        var block = Map.Blocks[x + y * Map.Width];
        if (block.MapBorder)
            Tool = Tool.Border;
        else if (block.ObjectIndex != 0)
        {
            SelectedObject = (int)block.ObjectIndex;
            Tool = Tool.Object;
        }
        else if (block.WallIndex != 0)
        {
            SelectedWall = (int)block.WallIndex;
            Tool = Tool.Wall;
        }
        if (block.MapEventId != 0)
            LastEvent = (int)block.MapEventId;
    }

    /// The automap type of an event chain (1-based) of the map; None if it has none.
    AutomapType EventAutomapType(int chain)
    {
        if (chain < 1 || chain > Map.EventAutomapTypes.Count())
            return AutomapType.None;
        return Map.EventAutomapTypes[chain - 1];
    }
}

/// Whether two byte arrays are equal.
bool SameBytes(uint8[] a, uint8[] b)
{
    if (a.Length != b.Length)
        return false;
    for (var i = 0; i < a.Length; i += 1)
    {
        if (a[i] != b[i])
            return false;
    }
    return true;
}
