// The graphics as colors: the palettes, the textures of a labyrinth (walls, objects, floor and ceiling), the sky, and
// the graphics of the dungeon map (automap) and the portrait for the 2D view.

using System;
using System.Image;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;
using Ambermoon.Data.Legacy;
using Ambermoon.Data.Legacy.Serialization;
using Ambermoon.Data.Legacy.ExecutableData;

/// The color of a palette (a graphic of 32 x 1 RGBA pixels) as 0xAARRGGBB, always opaque.
uint32 PaletteColor(Graphic palette, int index)
{
    if (index < 0 || index * 4 + 2 >= palette.Data.Length)
        return 0xff000000;
    uint32 r = palette.Data[index * 4];
    uint32 g = palette.Data[index * 4 + 1];
    uint32 b = palette.Data[index * 4 + 2];
    return 0xff000000 | (r << 16) | (g << 8) | b;
}

/// The 32 colors of a palette.
uint32[] PaletteColors(Graphic palette)
{
    var colors = new uint32[32];
    for (var i = 0; i < 32; i += 1)
        colors[i] = PaletteColor(palette, i);
    return colors;
}

/// An image of an indexed graphic: color `transparentIndex` (-1: none) and `secondTransparentIndex` (-1: none) are
/// transparent.
Image IndexedImage(Graphic graphic, uint32[] colors, int transparentIndex, int secondTransparentIndex)
{
    var image = Image.Create(Math.Max(1, graphic.Width), Math.Max(1, graphic.Height));
    int count = Math.Min(graphic.Width * graphic.Height, graphic.Data.Length);
    for (var i = 0; i < count; i += 1)
    {
        int index = graphic.Data[i];
        if (index == transparentIndex || index == secondTransparentIndex)
            image.Pixels[i] = 0;
        else
            image.Pixels[i] = colors[index & 31];
    }
    return image;
}

/// The automap types of the graphics of Automap_graphics: the graphic of a type is 24 + the type, with this many frames
/// (0: none).
int AutomapGraphicFrames(AutomapType type)
{
    if (type == AutomapType.None || type == AutomapType.Wall || type == AutomapType.Invalid)
        return 0;
    if (type < AutomapType.Door)
        return 4;
    if (type == AutomapType.GotoPoint)
        return 8;
    return 1;
}

/// The graphics that do not depend on the map.
struct GameGraphics
{
    /// The palettes of Palettes.amb by their number (1-based).
    Dictionary<uint32, Graphic> Palettes;
    Graphic UIPalette;
    Graphic AutomapPalette;
    /// 9 sky gradients (1 x 72 RGBA): night, twilight and day of each world; empty if the executable could not be read.
    Graphic[] SkyGradients;
    /// The graphics of Automap_graphics (the frames side by side) in the colors of the automap.
    List<Image> Automap;
    /// The 16 pieces of the walls of the dungeon map (8 x 8, by the walls around them).
    Image[] AutomapWalls;
    /// Thalion's portrait (for the player in the 2D view when it is not shown as on the dungeon map).
    Optional<Image> Portrait;

    static GameGraphics Load(GameData gameData)
    {
        var graphics = GameGraphics
        {
            Palettes = Dictionary<uint32, Graphic>.Create(),
            UIPalette = _GrayPalette(),
            AutomapPalette = _AutomapFallbackPalette(),
            SkyGradients = new Graphic[0],
            Automap = List<Image>.Create(),
            AutomapWalls = new Image[16]
        };
        if (gameData.Files.TryGet("Palettes.amb") is FileContainer palettes)
        {
            foreach (var number in palettes.Numbers())
            {
                var reader = DataReader.FromData(palettes.Files[number].ToArray());
                graphics.Palettes[(uint32)number] = ReadPalette(ref reader);
            }
        }
        if (ExecutableData.FromGameData(gameData) is ExecutableData executable && executable.BuiltinPalettes.Length >= 2 &&
            executable.BuiltinPalettes[0].Data != null)
        {
            graphics.UIPalette = executable.BuiltinPalettes[0];
            graphics.AutomapPalette = executable.BuiltinPalettes[1];
            bool skies = executable.SkyGradients.Length == 9;
            foreach (var sky in executable.SkyGradients)
                skies = skies && sky.Data != null && sky.Data.Length >= 4;
            if (skies)
                graphics.SkyGradients = executable.SkyGradients;
        }
        graphics._LoadAutomap(gameData);
        graphics._MakeAutomapWalls();
        if (gameData.Files.TryGet("Portraits.amb") is FileContainer portraits && portraits.Files.TryGet(2) is DataReader portrait)
        {
            var reader = DataReader.FromData(portrait.ToArray());
            var info = GraphicInfo { Width = 32, Height = 34, GraphicFormat = GraphicFormat.Palette5Bit, Alpha = true };
            if (GraphicReader.ReadGraphic(ref reader, info) is Graphic graphic)
                graphics.Portrait = IndexedImage(graphic, PaletteColors(graphics.UIPalette), 0, -1);
        }
        return graphics;
    }

    /// The palette of a map (1-based number); a gray one if there is none.
    Graphic Palette(uint32 number)
    {
        if (Palettes.TryGet(number) is Graphic palette)
            return palette;
        return _GrayPalette();
    }

    /// The image of an automap graphic (24 + type for the automap types), if there is one.
    Optional<Image> AutomapGraphic(int index)
    {
        if (index < 0 || index >= Automap.Count())
            return null;
        return Automap[index];
    }

    // the graphics of Automap_graphics (as GraphicProvider of Ambermoon.net reads them): the borders of the map, the pins
    // and the symbols of the automap types
    void _LoadAutomap(GameData gameData)
    {
        if (gameData.Files.TryGet("Automap_graphics") is not FileContainer container)
            return;
        if (container.Files.TryGet(1) is not DataReader file)
            return;
        var reader = DataReader.FromData(file.ToArray());
        if (reader.Size() < 0x100)
            return;
        reader.Position = 0x100;
        var colors = PaletteColors(AutomapPalette);
        _Read(ref reader, colors, 4, 32, 32, GraphicFormat.Palette3Bit, 1, false); // corners
        _Read(ref reader, colors, 4, 16, 32, GraphicFormat.Palette3Bit, 1, false); // top border
        _Read(ref reader, colors, 2, 32, 32, GraphicFormat.Palette3Bit, 1, false); // right border
        _Read(ref reader, colors, 4, 16, 32, GraphicFormat.Palette3Bit, 1, false); // bottom border
        _Read(ref reader, colors, 2, 32, 32, GraphicFormat.Palette3Bit, 1, false); // left border
        _Read(ref reader, colors, 10, 16, 16, GraphicFormat.Palette5Bit, 1, true); // pins
        for (var i = 0; i < 7; i += 1)                                             // riddlemouth ... monster
            _Read(ref reader, colors, 1, 16, 16, GraphicFormat.Palette5Bit, 4, true);
        _Read(ref reader, colors, 9, 16, 16, GraphicFormat.Palette5Bit, 1, true);  // door closed ... person
        _Read(ref reader, colors, 1, 16, 16, GraphicFormat.Palette5Bit, 8, true);  // goto point
    }

    void _Read(ref DataReader reader, uint32[] colors, int count, int width, int height, GraphicFormat format, int frames, bool alpha)
    {
        var info = GraphicInfo { Width = width, Height = height, GraphicFormat = format, Alpha = alpha };
        for (var i = 0; i < count; i += 1)
        {
            var image = Image.Create(width * frames, height);
            for (var f = 0; f < frames; f += 1)
            {
                if (GraphicReader.ReadGraphic(ref reader, info) is not Graphic graphic)
                    continue;
                var frame = IndexedImage(graphic, colors, alpha ? 0 : -1, -1);
                for (var y = 0; y < height; y += 1)
                {
                    for (var x = 0; x < width; x += 1)
                        image.Pixels[y * image.Width + f * width + x] = frame.Pixels[y * width + x];
                }
            }
            Automap.Add(image);
        }
    }

    // the pieces of the walls of the dungeon map (UIElementProvider of Ambermoon.net): end pieces, corners, T-crossings,
    // then the crossing, the vertical and horizontal piece and the single wall; '6' is the background, '7' the wall
    void _MakeAutomapWalls()
    {
        string[] rows = [
            "67766776666666666666666666666666", "67766776677777776777777677777776", "67766776677777776777777677777776",
            "67766776677666666776677666666776", "67766776677666666776677666666776", "67777776677777776776677677777776",
            "67777776677777776776677677777776", "66666666666666666776677666666666",
            "66666666666666666776677667766776", "67777777777777766776677777766776", "67777777777777766776677777766776",
            "67766666666667766776666666666776", "67766666666667766776666666666776", "67766777777667766777777777777776",
            "67766777777667766777777777777776", "67766776677667766666666666666666",
            "67766776677667766666666667766776", "77766777677667777777777777766776", "77766777677667777777777777766776",
            "66666666677666666666666666666776", "66666666677666666666666666666776", "77777777677667777776677777766776",
            "77777777677667777776677777766776", "66666666677667766776677667766776",
            "67766776677667766666666677777777", "77766777677667767777777777777777", "77766777677667767777777777666677",
            "66666666677667766666666677666677", "66666666677667766666666677666677", "77766777677667767777777777666677",
            "77766777677667767777777777777777", "67766776677667766666666677777777"
        ];
        uint32 background = PaletteColor(AutomapPalette, 6);
        uint32 wall = PaletteColor(AutomapPalette, 7);
        for (var piece = 0; piece < 16; piece += 1)
        {
            var image = Image.Create(8, 8);
            int group = piece / 4;
            int column = piece % 4;
            for (var y = 0; y < 8; y += 1)
            {
                string row = rows[group * 8 + y];
                for (var x = 0; x < 8; x += 1)
                    image.Pixels[y * 8 + x] = row[column * 8 + x] == '7' ? wall : background;
            }
            AutomapWalls[piece] = image;
        }
    }

    static Graphic _GrayPalette()
    {
        var palette = Graphic.Create(32, 1, 0);
        palette.Data = new uint8[32 * 4];
        palette.IndexedGraphic = false;
        for (var i = 0; i < 32; i += 1)
        {
            var v = (uint8)(i * 8);
            palette.Data[i * 4] = v;
            palette.Data[i * 4 + 1] = v;
            palette.Data[i * 4 + 2] = v;
            palette.Data[i * 4 + 3] = 255;
        }
        return palette;
    }

    // without the executable: the brown of the dungeon map for its background (6) and walls (7)
    static Graphic _AutomapFallbackPalette()
    {
        var palette = _GrayPalette();
        palette.Data[6 * 4] = 0xaa;
        palette.Data[6 * 4 + 1] = 0x77;
        palette.Data[6 * 4 + 2] = 0x44;
        palette.Data[7 * 4] = 0x66;
        palette.Data[7 * 4 + 1] = 0x33;
        palette.Data[7 * 4 + 2] = 0x00;
        return palette;
    }
}

/// The textures of the labyrinth of a map in the colors of its palette.
struct LabTextures
{
    /// The colors of the palette of the map.
    uint32[] Colors;
    /// Per wall (wall number - 1) for the 3D view: color 0 transparent for walls with transparency, the color of the
    /// ceiling transparent in maps with a sky (the sky shows through it).
    List<Image> Walls3D;
    /// Per wall for the 2D view (only walls with transparency have transparent pixels).
    List<Image> Walls;
    /// Per object info: the frames side by side, color 0 transparent.
    List<Image> Objects;
    Optional<Image> Floor;
    Optional<Image> Ceiling;
    /// The sky (1 x 72) for maps with a sky.
    Optional<Image> Sky;

    static LabTextures Create(Labdata labdata, Map map, ref GameGraphics graphics)
    {
        var colors = PaletteColors(graphics.Palette(map.PaletteIndex));
        bool sky = (map.Flags & MapFlags.Sky) != MapFlags.None;
        var textures = LabTextures
        {
            Colors = colors,
            Walls3D = List<Image>.Create(),
            Walls = List<Image>.Create(),
            Objects = List<Image>.Create()
        };
        for (var i = 0; i < labdata.WallGraphics.Count(); i += 1)
        {
            bool transparent = i < labdata.Walls.Count() && (labdata.Walls[i].Flags & TileFlags.Transparency) != TileFlags.None;
            var graphic = labdata.WallGraphics[i];
            var image = IndexedImage(graphic, colors, transparent ? 0 : -1, -1);
            textures.Walls.Add(image);
            if (sky && !transparent)
                textures.Walls3D.Add(IndexedImage(graphic, colors, labdata.CeilingColorIndex, -1));
            else
                textures.Walls3D.Add(image);
        }
        foreach (var graphic in labdata.ObjectGraphics)
            textures.Objects.Add(IndexedImage(graphic, colors, 0, -1));
        if (labdata.FloorGraphic is Graphic floor)
            textures.Floor = IndexedImage(floor, colors, -1, -1);
        if (labdata.CeilingGraphic is Graphic ceiling && !sky)
            textures.Ceiling = IndexedImage(ceiling, colors, -1, -1);
        if (sky)
            textures.Sky = SkyImage(ref graphics, map.World);
        return textures;
    }
}

/// The sky of a world at day (as the original editor shows it: 9:00) as an image of 1 x 72 pixels.
Optional<Image> SkyImage(ref GameGraphics graphics, World world)
{
    int index = Math.Min(2, Math.Max(0, (int)world)) * 3 + 2;
    if (index >= graphics.SkyGradients.Length)
        return null;
    var gradient = graphics.SkyGradients[index];
    int height = gradient.Data.Length / 4;
    var image = Image.Create(1, Math.Max(1, height));
    for (var y = 0; y < height; y += 1)
    {
        uint32 r = gradient.Data[y * 4];
        uint32 g = gradient.Data[y * 4 + 1];
        uint32 b = gradient.Data[y * 4 + 2];
        image.Pixels[y] = 0xff000000 | (r << 16) | (g << 8) | b;
    }
    return image;
}

/// All wall textures of the game data (2Wall3D.amb, where missing 3Wall3D.amb) in the colors of a palette, for the
/// texture browser: index i is texture i + 1 (an empty image where there is none).
List<Image> AllWallTextures(GameData gameData, uint32[] colors)
{
    var images = List<Image>.Create();
    if (LabdataReader.MergedTextures(gameData, "Wall3D.amb") is not Dictionary<int, DataReader> files)
        return images;
    int last = 0;
    foreach (var key in files.Keys())
        last = Math.Max(last, key);
    var info = GraphicInfo { Width = 128, Height = 80, GraphicFormat = GraphicFormat.Texture4Bit };
    for (var i = 1; i <= last; i += 1)
    {
        Optional<Image> image = null;
        if (files.TryGet(i) is DataReader file && file.Size() > 0)
        {
            var reader = DataReader.FromData(file.ToArray());
            if (GraphicReader.ReadGraphic(ref reader, info) is Graphic graphic)
                image = IndexedImage(graphic, colors, -1, -1);
        }
        images.Add(image is Image found ? found : Image.Create(1, 1));
    }
    return images;
}
