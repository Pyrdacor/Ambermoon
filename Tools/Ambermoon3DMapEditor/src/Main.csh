// Ambermoon3DMapEditor: an editor for the 3D maps of Ambermoon (a port of Ambermoon3DMapEditor of
// https://github.com/Pyrdacor/Ambermoon, AmbermoonTools, with System.Ui of CShift, and of the block editor for events of
// AmbermoonUIEventEditor).
//
//   Ambermoon3DMapEditor [game data folder [map index]]
//   Ambermoon3DMapEditor --screenshot <png> <game data folder> <map index> [map|events|assets] [steps]
//   Ambermoon3DMapEditor --verify <game data folder> [save]

using System;
using System.Graphics;
using System.Image;
using System.Diagnostics;
using System.IO;
using System.Ui;
using Ambermoon;
using Ambermoon.Data;

// ---- the configuration: the last folder of the game data ----

string ConfigPath()
{
    string folder = "";
    if (Process.GetEnv("APPDATA") is string appData)
        folder = appData;
    else if (Process.GetEnv("HOME") is string home)
        folder = home;
    return folder.Length == 0 ? ".Ambermoon3DMapEditor.cfg" : Path.Combine(folder, ".Ambermoon3DMapEditor.cfg");
}

string LoadConfig()
{
    if (File.ReadAllText(ConfigPath()) is string text)
        return text.Trim().ToString();
    return "";
}

void SaveConfig(string gameDataPath)
{
    _ = File.WriteAllText(ConfigPath(), gameDataPath);
}

// ---- the window ----

string Title(ref Editor editor)
{
    if (!editor.MapLoaded)
        return "Ambermoon 3D Map Editor";
    string name = editor.Map.Name();
    return $"Ambermoon 3D Map Editor - Map {editor.Map.Index}{(name.Length > 0 ? " " + name : "")}{(editor.Dirty() ? " *" : "")}";
}

void Save(ref Editor editor)
{
    if (!editor.MapLoaded)
        return;
    bool labdata = editor.LabdataChanged();
    if (editor.SaveToGameData() is error e)
        ShowError(ref editor, e.Message);
    else
        editor.Status = $"Saved map {editor.Map.Index} to {editor.MapFile}Map_data.amb" +
                        (labdata ? $" and labyrinth data {editor.Map.TilesetOrLabdataIndex} to 2Lab_data.amb and 3Lab_data.amb" : "");
}

bool AnyDialog(ref Editor editor)
{
    return editor.ShowOpenGameData || editor.ShowOpenMap || editor.ShowNewMap || editor.ShowSaveFile || editor.ShowUnsaved ||
           editor.ShowMessage || editor.Events.ShowEdit || editor.Events.ShowDelete || editor.Assets.ShowTextureBrowser;
}

void HandleKeys(Ui ui, ref Editor editor)
{
    var input = ui.Input();
    // the modifiers held at the key press count (a quick Ctrl+S within one frame is not lost)
    var ctrl = KeyModifiers.Ctrl;
    var ctrlShift = KeyModifiers.Ctrl | KeyModifiers.Shift;
    if (input.Pressed(Key.O, ctrl) && editor.GameDataLoaded)
        RunAction(ref editor, 1, false);
    if (input.Pressed(Key.N, ctrl) && editor.GameDataLoaded)
        RunAction(ref editor, 2, false);
    if (input.Pressed(Key.Q, ctrl))
        RunAction(ref editor, 3, false);
    if (!editor.MapLoaded || AnyDialog(ref editor))
        return;
    if (input.Pressed(Key.S, ctrl))
        Save(ref editor);
    if (input.Pressed(Key.S, ctrlShift))
        _OpenSaveFile(ref editor);
    if (input.Pressed(Key.Z, ctrl))
        editor.DoUndo();
    if (input.Pressed(Key.Y, ctrl))
        editor.DoRedo();
    var none = KeyModifiers.None;
    if (input.Pressed(Key.F5, none))
        editor.Page = editor.Page == Page.Events ? Page.Map : Page.Events;
    if (input.Pressed(Key.F6, none))
        editor.Page = editor.Page == Page.Assets ? Page.Map : Page.Assets;
    if (editor.Page == Page.Map && editor.ViewFocus)
    {
        // the keys of the original editor (only while a view has the focus: they are letters)
        if (input.Pressed(Key.G, none)) editor.Settings.ShowGrid = !editor.Settings.ShowGrid;
        if (input.Pressed(Key.Space, none)) editor.Settings.SpeedBoost = !editor.Settings.SpeedBoost;
    }
}

void _OpenSaveFile(ref Editor editor)
{
    editor.FilePath = Path.Combine(editor.GameDataPath, $"{editor.Map.Index:D3}.map");
    editor.ShowSaveFile = true;
}

void DrawMenu(Ui ui, ref Editor editor)
{
    using (ui.MenuBar())
    {
        using (ui.Menu("Map"))
        {
            if (ui.MenuItem("Open game data..."))
                RunAction(ref editor, 4, false);
            if (editor.GameDataLoaded)
            {
                if (ui.MenuItem("Open map...", "Ctrl+O"))
                    RunAction(ref editor, 1, false);
                if (ui.MenuItem("New map...", "Ctrl+N"))
                    RunAction(ref editor, 2, false);
            }
            if (editor.MapLoaded)
            {
                if (ui.MenuItem("Save", "Ctrl+S"))
                    Save(ref editor);
                if (ui.MenuItem("Save map to a file...", "Ctrl+Shift+S"))
                    _OpenSaveFile(ref editor);
            }
            if (ui.MenuItem("Quit", "Ctrl+Q"))
                RunAction(ref editor, 3, false);
        }
        if (editor.MapLoaded)
        {
            using (ui.Menu("Edit"))
            {
                if (ui.MenuItem($"Undo ({editor.Undo.Count()})", "Ctrl+Z"))
                    editor.DoUndo();
                if (ui.MenuItem($"Redo ({editor.Redo.Count()})", "Ctrl+Y"))
                    editor.DoRedo();
            }
            using (ui.Menu("View"))
            {
                if (ui.MenuItem("Map", "F5/F6"))
                    editor.Page = Page.Map;
                if (ui.MenuItem("Events", "F5"))
                    editor.Page = Page.Events;
                if (ui.MenuItem("Assets", "F6"))
                    editor.Page = Page.Assets;
                if (ui.MenuItem(editor.Settings.ShowGrid ? "Hide grid" : "Show grid", "G"))
                    editor.Settings.ShowGrid = !editor.Settings.ShowGrid;
                if (ui.MenuItem(editor.Settings.SpeedBoost ? "Normal speed" : "Fast movement", "Space"))
                    editor.Settings.SpeedBoost = !editor.Settings.SpeedBoost;
                if (ui.MenuItem("Player to the start position"))
                    editor.Player = StartPosition(editor.Map);
            }
        }
    }
}

void _DrawMapPage(Ui ui, ref Editor editor, int windowWidth, int windowHeight)
{
    const int sideBarWidth = 310;
    int viewHeight = Math.Max(160, windowHeight - 120);
    // the 3D view is square like the one of the game (at most as high as the 2D view)
    int view3D = Math.Max(120, Math.Min(viewHeight, (windowWidth - sideBarWidth - 40) / 2));
    using (ui.Row())
    {
        using (ui.Column(0))
        {
            DrawMapView3D(ui, ref editor, view3D);
            ui.Label(PlayerText(ref editor));
            ui.Text("Click the 3D or the 2D view, then: W/S forward and back, A/D to the side, Q/E turn (also the arrow keys), Space fast.");
        }
        using (ui.Column(0))
        {
            DrawMapView2D(ui, ref editor, viewHeight);
            ui.Note(editor.Status.Length > 0 ? editor.Status : StatusText(ref editor));
            if (editor.HoverX >= 0)
                editor.Status = "";
        }
        using (ui.Column(sideBarWidth))
        {
            DrawSideBar(ui, ref editor);
        }
    }
}

void Draw(Ui ui, ref Editor editor, int windowWidth, int windowHeight)
{
    var input = ui.Input();
    // a click anywhere takes the keys from the views (the views take them back when they are clicked)
    if (input.MousePressed || input.RightPressed)
        editor.ViewFocus = false;
    HandleKeys(ui, ref editor);
    DrawMenu(ui, ref editor);

    if (!editor.MapLoaded)
    {
        ui.Label("Ambermoon 3D Map Editor");
        if (!editor.GameDataLoaded)
        {
            ui.Text("Open the game data first: the folder with the files of the game (Amberfiles).");
            if (ui.Button("Open game data..."))
                RunAction(ref editor, 4, false);
        }
        else
        {
            ui.Text($"Game data: {editor.GameDataPath}");
            using (ui.Row())
            {
                if (ui.Button("Open map..."))
                    RunAction(ref editor, 1, false);
                if (ui.Button("New map..."))
                    RunAction(ref editor, 2, false);
            }
        }
    }
    else
    {
        int page = (int)editor.Page;
        using (ui.TabBar())
        {
            ui.Tab("Map", ref page, (int)Page.Map);
            ui.Tab($"Events ({editor.Map.EventList.Count()} chains)", ref page, (int)Page.Events);
            ui.Tab($"Assets (labyrinth data {editor.Map.TilesetOrLabdataIndex})", ref page, (int)Page.Assets);
        }
        editor.Page = (Page)page;
        switch (editor.Page)
        {
            case Page.Map:
                _DrawMapPage(ui, ref editor, windowWidth, windowHeight);
                break;
            case Page.Events:
                DrawEventsPage(ui, ref editor);
                break;
            case Page.Assets:
                DrawAssetsPage(ui, ref editor);
                break;
        }
    }

    if (editor.ShowOpenGameData) OpenGameDataDialog(ui, ref editor);
    if (editor.ShowOpenMap) OpenMapDialog(ui, ref editor);
    if (editor.ShowNewMap) NewMapDialog(ui, ref editor);
    if (editor.ShowSaveFile) SaveFileDialog(ui, ref editor);
    if (editor.ShowUnsaved) UnsavedDialog(ui, ref editor);
    if (editor.ShowMessage) MessageDialog(ui, ref editor);
}

// --screenshot <png> <game data> <map> [map|events|assets] [steps...]: draws frames without a window and saves the last
// one (for tests). The steps are done one after the other: "x,y" a click, "r:x,y" a click with the right button,
// "x,y-x2,y2" a drag with the left button, "key:Name" a key press, "hold:Name:frames" a key held for frames of 20 ms.
int Screenshot(string[] args)
{
    var editor = Editor.Create();
    if (editor.LoadGameData(args[2]) is error e)
    {
        Console.WriteLine(e.Message);
        return 1;
    }
    if (args[3].ParseInt() is int index && editor.OpenMap((uint32)index) is error e2)
    {
        Console.WriteLine(e2.Message);
        return 1;
    }
    if (args.Length > 4)
    {
        if (args[4] == "events")
            editor.Page = Page.Events;
        else if (args[4] == "assets")
            editor.Page = Page.Assets;
    }
    var frames = List<Input>.Create();
    for (var i = 0; i < 2; i += 1)
        frames.Add(_TestInput(-1, -1));
    for (var a = 5; a < args.Length; a += 1)
    {
        if (!_AddSteps(frames, args[a]))
        {
            Console.WriteLine($"Unknown step '{args[a]}'.");
            return 1;
        }
    }
    for (var i = 0; i < 2; i += 1)
        frames.Add(_TestInput(-1, -1));
    var ui = Ui.Create();
    ui.SetTheme(Theme.Dark());
    Image frame = Image.Create(1, 1);
    for (var i = 0; i < frames.Count(); i += 1)
    {
        var input = frames[i];
        input.Time = (double)(i + 1) * 0.02;
        ui.Begin(input, 1280, 800, 1.0);
        editor.Time = input.Time;
        if (editor.MapLoaded && editor.Page == Page.Map && !AnyDialog(ref editor))
            HandleMovement(ui, ref editor);
        Draw(ui, ref editor, 1280, 800);
        frame = ui.End();
    }
    if (frame.Save(args[1]) is error)
    {
        Console.WriteLine("Could not save " + args[1]);
        return 1;
    }
    Console.WriteLine(PlayerText(ref editor) + " | " + StatusText(ref editor) + $" | changes: {editor.ChangeCounter}");
    return 0;
}

Input _TestInput(int x, int y)
{
    var input = Input.Create();
    input.MouseX = x;
    input.MouseY = y;
    return input;
}

Optional<Key> _KeyNamed(string name)
{
    var names = Enum<Key>.Names;
    var values = Enum<Key>.Values;
    for (var i = 0; i < names.Length; i += 1)
    {
        if (names[i] == name)
            return values[i];
    }
    return null;
}

// the frames of a step of --screenshot
bool _AddSteps(List<Input> frames, string step)
{
    if (step.StartsWith("key:") || step.StartsWith("hold:"))
    {
        var parts = step.Split(':');
        if (_KeyNamed(parts[1].ToString()) is not Key key)
            return false;
        int count = 1;
        if (parts.Length > 2 && parts[2].ParseInt() is int n)
            count = Math.Max(1, n);
        for (var i = 0; i < count; i += 1)
        {
            var input = _TestInput(-1, -1);
            input.Held.Add(key);
            if (i == 0)
                input.Keys.Add(key);
            else
                input.HeldBefore.Add(key);
            frames.Add(input);
        }
        var after = _TestInput(-1, -1);
        after.HeldBefore.Add(key);
        frames.Add(after);
        return true;
    }
    bool right = step.StartsWith("r:");
    var points = (right ? step.Substring(2) : step).Split('-');
    var from = points[0].Split(',');
    var to = points[points.Length - 1].Split(',');
    if (from.Length != 2 || to.Length != 2)
        return false;
    if (from[0].ParseInt() is not int x0 || from[1].ParseInt() is not int y0 || to[0].ParseInt() is not int x1 || to[1].ParseInt() is not int y1)
        return false;
    // hover first (widgets see the mouse before the press)
    frames.Add(_TestInput(x0, y0));
    var press = _TestInput(x0, y0);
    if (right)
    {
        press.RightPressed = true;
        press.RightDown = true;
    }
    else
    {
        press.MousePressed = true;
        press.MouseDown = true;
    }
    frames.Add(press);
    for (var i = 1; i <= 4 && points.Length > 1; i += 1)
    {
        var move = _TestInput(x0 + (x1 - x0) * i / 4, y0 + (y1 - y0) * i / 4);
        move.MouseDown = true;
        frames.Add(move);
    }
    var release = _TestInput(x1, y1);
    if (right)
        release.RightReleased = true;
    else
        release.MouseReleased = true;
    frames.Add(release);
    frames.Add(_TestInput(x1, y1));
    return true;
}

// --verify <game data> [save]: reads every 3D map and its labyrinth data and writes them again, which must give the same
// bytes; with "save" every map is also saved into the game data (use a copy) and read again (for tests).
int Verify(string[] args)
{
    var editor = Editor.Create();
    if (editor.LoadGameData(args[1]) is error e)
    {
        Console.WriteLine(e.Message);
        return 1;
    }
    bool save = args.Length > 2 && args[2] == "save";
    int failures = 0;
    var indices = List<uint32>.Create();
    foreach (var index in editor.MapIndices)
        indices.Add(index);
    foreach (var index in indices)
    {
        if (editor.OpenMap(index) is error e2)
        {
            Console.WriteLine($"Map {index}: {e2.Message}");
            failures += 1;
            continue;
        }
        var original = editor.OriginalMapData;
        var originalLabdata = editor.OriginalLabdata;
        if (editor.MapData() is not uint8[] data || !SameBytes(data, original))
        {
            Console.WriteLine($"Map {index}: the written map differs from the read one{_Difference(editor.MapData(), original)}");
            failures += 1;
        }
        if (editor.LabdataChanged())
        {
            Console.WriteLine($"Map {index}: the written labyrinth data {editor.Map.TilesetOrLabdataIndex} differs from the read one" +
                              _Difference(editor.LabdataData(), originalLabdata));
            failures += 1;
        }
        if (!save)
            continue;
        if (editor.SaveToGameData() is error e3)
        {
            Console.WriteLine($"Map {index}: {e3.Message}");
            failures += 1;
            continue;
        }
        if (editor.OpenMap(index) is error e4)
        {
            Console.WriteLine($"Map {index} after saving: {e4.Message}");
            failures += 1;
            continue;
        }
        if (!SameBytes(editor.OriginalMapData, original) || !SameBytes(editor.OriginalLabdata, originalLabdata))
        {
            Console.WriteLine($"Map {index}: the saved data differs");
            failures += 1;
        }
    }
    Console.WriteLine($"{indices.Count()} maps, {failures} failures");
    return failures == 0 ? 0 : 1;
}

// where written data differs from the read one
string _Difference(Error<uint8[]> written, uint8[] original)
{
    if (written is not uint8[] data)
        return " (it cannot be written)";
    int length = Math.Min(data.Length, original.Length);
    for (var i = 0; i < length; i += 1)
    {
        if (data[i] != original[i])
            return $" (at {i}: {data[i]:X2} instead of {original[i]:X2}, size {data.Length} instead of {original.Length})";
    }
    return $" (size {data.Length} instead of {original.Length})";
}

/// Whether the frame had input that can change what is shown: then the next frame comes at once.
bool HadInput(Input input)
{
    return input.MousePressed || input.MouseReleased || input.RightPressed || input.RightReleased || input.Keys.Count() > 0;
}

int Main(string[] args)
{
    if (args.Length >= 4 && args[0] == "--screenshot")
        return Screenshot(args);
    if (args.Length >= 2 && args[0] == "--verify")
        return Verify(args);
    var editor = Editor.Create();
    string gameDataPath = args.Length > 0 ? args[0] : LoadConfig();
    if (gameDataPath.Length > 0)
    {
        if (editor.LoadGameData(gameDataPath) is error e)
        {
            if (args.Length > 0)
                ShowError(ref editor, e.Message);
            editor.FilePath = gameDataPath;
        }
        else if (args.Length > 1 && args[1].ParseInt() is int index)
        {
            if (editor.OpenMap((uint32)index) is error e2)
                ShowError(ref editor, e2.Message);
        }
    }

    if (Window.Open("Ambermoon 3D Map Editor", 1400, 860) is not Window window)
    {
        Console.WriteLine("The window could not be opened (is there a display?).");
        return 1;
    }
    var ui = Ui.Create();
    ui.SetTheme(Theme.Dark());
    string title = "";
    while (!editor.Quit && window.Update())
    {
        // closing the window asks when there are unsaved changes (like Quit)
        window.ConfirmClose(editor.Dirty());
        ui.Begin(window);
        editor.Time = ui.Input().Time;
        if (ui.Input().CloseRequested && !editor.ShowUnsaved)
            RunAction(ref editor, 3, false);
        bool moving = false;
        if (editor.MapLoaded && editor.Page == Page.Map && !AnyDialog(ref editor))
            moving = HandleMovement(ui, ref editor);
        else
            editor.LastMoveTime = editor.Time;
        Draw(ui, ref editor, (int)((double)window.Width() / window.Scale()), (int)((double)window.Height() / window.Scale()));
        if (moving)
            ui.RequestFrame(16);
        else if (editor.MapLoaded && editor.Page == Page.Map && editor.Settings.Animate && !AnyDialog(ref editor))
            ui.RequestFrame((int)(AnimationSeconds * 1000.0));
        if (HadInput(ui.Input()))
            ui.RequestFrame(0);
        window.Show(ui);
        string newTitle = Title(ref editor);
        if (newTitle != title)
        {
            window.SetTitle(newTitle);
            title = newTitle;
        }
    }
    window.Dispose();
    return 0;
}
