// The 2D view of the map: as on the dungeon map of the game (automap) or with the textures of the walls and objects,
// the blocks that block a travel class, the player, and the tools that change the blocks.

using System;
using System.Drawing;
using System.Graphics;
using System.Image;
using System.Ui;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;

/// The time of a frame of the animations: the game shows 8 frames a second (8 of its 60 ticks).
const double AnimationSeconds = 8.0 / 60.0;

int AnimationFrame(ref Editor editor)
{
    return editor.Settings.Animate ? (int)(editor.Time / AnimationSeconds) : 0;
}

// the rectangle of a block in an area of `columns` x `rows` blocks
Rect CellRect(Rect area, int columns, int rows, int x, int y)
{
    int x0 = area.X + (int)((int64)area.Width * x / columns);
    int x1 = area.X + (int)((int64)area.Width * (x + 1) / columns);
    int y0 = area.Y + (int)((int64)area.Height * y / rows);
    int y1 = area.Y + (int)((int64)area.Height * (y + 1) / rows);
    return Rect.Create(x0, y0, x1 - x0, y1 - y0);
}

/// The 2D view in a scroll area of the height: the tools with the left and right button, the block under the mouse.
void DrawMapView2D(Ui ui, ref Editor editor, int height)
{
    var map = editor.Map;
    int blockSize = 16 * editor.Settings.Zoom;
    using (ui.ScrollArea("map2d", 0, height))
    {
        Rect area;
        using (ui.Row())
            area = ui.Area("mapview2d", map.Width * blockSize, map.Height * blockSize);
        var input = ui.Input();
        bool hovered = ui.Hovered();
        bool held = ui.Held();
        bool rightHeld = ui.RightHeld();
        bool clicked = ui.Clicked();
        bool rightClicked = ui.RightClicked();
        if (hovered && (input.MousePressed || input.RightPressed))
            editor.ViewFocus = true;

        editor.HoverX = -1;
        editor.HoverY = -1;
        if (hovered || held || rightHeld || clicked || rightClicked)
        {
            int bx = (int)((int64)(input.MouseX - area.X) * map.Width / Math.Max(1, area.Width));
            int by = (int)((int64)(input.MouseY - area.Y) * map.Height / Math.Max(1, area.Height));
            if (input.MouseX >= area.X && input.MouseY >= area.Y && editor.InMap(bx, by))
            {
                editor.HoverX = bx;
                editor.HoverY = by;
            }
        }
        if (hovered)
            ui.SetCursor(Cursor.Crosshair);
        if (hovered && input.Ctrl && input.Wheel != 0)
            editor.Settings.Zoom = Math.Max(1, Math.Min(4, editor.Settings.Zoom + (input.Wheel > 0 ? 1 : -1)));

        _UseTool(ref editor, input, held, rightHeld, clicked, rightClicked);
        _RenderMap2D(ui, ref editor, area);
    }
}

void _UseTool(ref Editor editor, Input input, bool held, bool rightHeld, bool clicked, bool rightClicked)
{
    int x = editor.HoverX;
    int y = editor.HoverY;
    bool left = input.MousePressed && (held || clicked);
    bool right = input.RightPressed && (rightHeld || rightClicked);
    switch (editor.Tool)
    {
        case Tool.Player:
            if (left && x >= 0)
            {
                editor.Player.X = (double)x + 0.5;
                editor.Player.Y = (double)y + 0.5;
            }
            if (right && x >= 0)
            {
                // look at the block
                double dx = (double)x + 0.5 - editor.Player.X;
                double dy = (double)y + 0.5 - editor.Player.Y;
                if (dx != 0.0 || dy != 0.0)
                {
                    double angle = Math.Atan2(dx, -dy);
                    if (angle < 0.0)
                        angle += 2.0 * Math.PI;
                    editor.Player.Angle = angle;
                }
            }
            break;
        case Tool.Wall:
        case Tool.Object:
        case Tool.Border:
        case Tool.Eraser:
            if ((left || right) && x >= 0)
            {
                editor.BeginChange();
                editor.Painting = true;
                editor.Paint(x, y, right && !left);
            }
            else if (editor.Painting && (held || rightHeld) && x >= 0)
                editor.Paint(x, y, rightHeld && !held);
            if (!held && !rightHeld)
                editor.Painting = false;
            break;
        case Tool.Event:
            if ((left || right) && x >= 0)
            {
                editor.BeginChange();
                editor.Painting = true;
                editor.SetEvent(x, y, right && !left ? 0 : editor.LastEvent);
            }
            else if (editor.Painting && (held || rightHeld) && x >= 0)
                editor.SetEvent(x, y, rightHeld && !held ? 0 : editor.LastEvent);
            if (!held && !rightHeld)
                editor.Painting = false;
            break;
        case Tool.Picker:
            if ((clicked || rightClicked) && x >= 0)
                editor.Pick(x, y);
            break;
        default:
            break;
    }
}

// the automap type of a block: that of the wall or object, or that of the event of the block if it has one
AutomapType _BlockAutomapType(ref Editor editor, MapBlock block, AutomapType own)
{
    var type = editor.EventAutomapType((int)block.MapEventId);
    return type != AutomapType.None ? type : own;
}

bool _BlocksWalking(TileFlags flags)
{
    return (flags & TileFlags.BlockAllMovement) != TileFlags.None || (flags & TileFlags.AllowMovementWalk) == TileFlags.None;
}

// how a wall is shown on the dungeon map: whether it is drawn as a wall, and whether it blocks the sight
bool _WallDrawn(ref Editor editor, int x, int y, WallData wall)
{
    bool blocking = _BlocksWalking(wall.Flags);
    if (wall.AutomapType == AutomapType.Wall || blocking || (wall.Flags & TileFlags.Transparency) == TileFlags.None)
    {
        var type = _BlockAutomapType(ref editor, editor.Map.Blocks[x + y * editor.Map.Width], wall.AutomapType);
        return type == AutomapType.None || wall.AutomapType == AutomapType.Wall || type == AutomapType.Tavern ||
               type == AutomapType.Merchant || type == AutomapType.Door;
    }
    return false;
}

bool _WallBlocksSight(WallData wall)
{
    bool blocking = _BlocksWalking(wall.Flags);
    if (wall.AutomapType == AutomapType.Wall || blocking || (wall.Flags & TileFlags.Transparency) == TileFlags.None)
        return (wall.Flags & TileFlags.BlockSight) != TileFlags.None;
    return false;
}

// whether the neighbour joins the wall on the dungeon map
bool _JoinsWall(ref Editor editor, int x, int y, bool sight)
{
    int code = BlockCode(editor.Map, x, y);
    if (code == 255 || code <= 100 || code - 101 >= editor.Labdata.Walls.Count())
        return false;
    var other = editor.Labdata.Walls[code - 101];
    if (sight == _WallBlocksSight(other))
        return true;
    return _WallDrawn(ref editor, x, y, other);
}

// the piece of the wall by the walls around it (the order of the pieces of the original editor)
int _WallPiece(bool left, bool up, bool right, bool down)
{
    if (left)
    {
        if (right)
        {
            if (up)
                return down ? 12 : 8;
            return down ? 10 : 14;
        }
        if (up)
            return down ? 11 : 7;
        return down ? 5 : 3;
    }
    if (right)
    {
        if (up)
            return down ? 9 : 6;
        return down ? 4 : 1;
    }
    if (up)
        return down ? 13 : 0;
    return down ? 2 : 15;
}

void _DrawAutomapSymbol(Canvas canvas, ref Editor editor, Rect cell, AutomapType type, int frame)
{
    int frames = AutomapGraphicFrames(type);
    if (frames == 0)
        return;
    if (editor.Graphics.AutomapGraphic(24 + (int)type) is not Image image)
        return;
    int f = frames == 1 ? 0 : frame % frames;
    canvas.DrawImage(image, Rect.Create(f * 16, 0, 16, 16), Rect.Create(cell.X, cell.Y - cell.Height, cell.Width * 2, cell.Height * 2));
}

void _DrawBlocking(Canvas canvas, Rect cell, int blocked, int travelClass)
{
    if ((blocked & (1 << travelClass)) == 0)
        return;
    var red = Color.FromRgb(255, 0, 0);
    int line = Math.Max(2, cell.Width / 8);
    canvas.StrokeRect(cell, line, red);
    canvas.Line((double)cell.X, (double)cell.Y, (double)cell.Right(), (double)cell.Bottom(), (double)line, red);
    canvas.Line((double)cell.Right(), (double)cell.Y, (double)cell.X, (double)cell.Bottom(), (double)line, red);
}

void _RenderMap2D(Ui ui, ref Editor editor, Rect area)
{
    var canvas = ui.Canvas();
    var map = editor.Map;
    var labdata = editor.Labdata;
    var settings = editor.Settings;
    var font = ui.Font();
    var clip = canvas.Clip.Intersect(area);
    if (clip.IsEmpty())
        return;
    var background = Color.FromArgb(PaletteColor(editor.Graphics.AutomapPalette, 6));
    var lineColor = Color.FromArgb(PaletteColor(editor.Graphics.AutomapPalette, 7));
    canvas.FillRect(clip, background);
    int frame = AnimationFrame(ref editor);

    // the symbols reach one block up and one to the right: those blocks are drawn too
    int x0 = Math.Max(0, (int)((int64)(clip.X - area.X) * map.Width / area.Width) - 1);
    int y0 = Math.Max(0, (int)((int64)(clip.Y - area.Y) * map.Height / area.Height));
    int x1 = Math.Min(map.Width - 1, (int)((int64)(clip.Right() - area.X) * map.Width / area.Width));
    int y1 = Math.Min(map.Height - 1, (int)((int64)(clip.Bottom() - area.Y) * map.Height / area.Height) + 1);

    for (var y = y0; y <= y1; y += 1)
    {
        for (var x = x0; x <= x1; x += 1)
        {
            var cell = CellRect(area, map.Width, map.Height, x, y);
            var block = map.Blocks[x + y * map.Width];
            int code = BlockCode(map, x, y);
            if (code == 0)
                continue;
            if (code == 255)
            {
                int inset = Math.Max(1, cell.Width / 16);
                canvas.StrokeRect(Rect.Create(cell.X + inset, cell.Y + inset, cell.Width - 2 * inset, cell.Height - 2 * inset), Math.Max(2, cell.Width / 8), lineColor);
                int w = font.Measure("X");
                canvas.Text(font, cell.X + (cell.Width - w) / 2, cell.Y + (cell.Height - font.LineHeight()) / 2, "X", lineColor);
                if (settings.ShowBlockingModes)
                    _DrawBlocking(canvas, cell, 0xffff, settings.BlockingClass);
                continue;
            }
            if (code <= 100)
            {
                if (code - 1 >= labdata.Objects.Count())
                    continue;
                var obj = labdata.Objects[code - 1];
                if (settings.ShowAsAutomap)
                    _DrawAutomapSymbol(canvas, ref editor, cell, _BlockAutomapType(ref editor, block, obj.AutomapType), frame);
                else if (obj.SubObjects.Count() > 0)
                {
                    var info = obj.SubObjects[0].Object;
                    int index = labdata.IndexOfObjectInfo(info);
                    if (index >= 0 && index < editor.Textures.Objects.Count())
                    {
                        int f = ObjectFrame(info, frame);
                        canvas.DrawImage(editor.Textures.Objects[index], Rect.Create(f * (int)info.TextureWidth, 0, (int)info.TextureWidth, (int)info.TextureHeight), cell);
                    }
                }
                if (settings.ShowBlockingModes)
                {
                    bool blockAll = false;
                    int allowed = 0x7fff;
                    foreach (var sub in obj.SubObjects)
                    {
                        if ((sub.Object.Flags & TileFlags.BlockAllMovement) != TileFlags.None)
                            blockAll = true;
                        allowed = allowed & (int)(((uint32)sub.Object.Flags >> 8) & 0x7fff);
                    }
                    _DrawBlocking(canvas, cell, blockAll ? 0xffff : ~allowed & 0xffff, settings.BlockingClass);
                }
                continue;
            }
            if (code - 101 >= labdata.Walls.Count())
                continue;
            var wall = labdata.Walls[code - 101];
            if (settings.ShowAsAutomap)
            {
                if (_WallDrawn(ref editor, x, y, wall))
                {
                    bool sight = _WallBlocksSight(wall);
                    bool left = x > 0 && _JoinsWall(ref editor, x - 1, y, sight);
                    bool up = y > 0 && _JoinsWall(ref editor, x, y - 1, sight);
                    bool right = x < map.Width - 1 && _JoinsWall(ref editor, x + 1, y, sight);
                    bool down = y < map.Height - 1 && _JoinsWall(ref editor, x, y + 1, sight);
                    canvas.DrawImage(editor.Graphics.AutomapWalls[_WallPiece(left, up, right, down)], Rect.Create(0, 0, 8, 8), cell);
                }
                else
                    _DrawAutomapSymbol(canvas, ref editor, cell, _BlockAutomapType(ref editor, block, wall.AutomapType), frame);
            }
            else if (code - 101 < editor.Textures.Walls.Count())
            {
                var image = editor.Textures.Walls[code - 101];
                canvas.DrawImage(image, Rect.Create(0, 0, image.Width, image.Height), cell);
            }
            if (settings.ShowBlockingModes)
            {
                int blocked = (wall.Flags & TileFlags.BlockAllMovement) != TileFlags.None ? 0xffff : ~(int)(((uint32)wall.Flags >> 8) & 0x7fff) & 0xffff;
                _DrawBlocking(canvas, cell, blocked, settings.BlockingClass);
            }
        }
    }

    // the grid and the events of the blocks
    if (settings.ShowGrid || settings.ShowEvents)
    {
        var gridColor = Color.FromArgb(0x60, 0, 0, 0);
        for (var y = y0; y <= y1; y += 1)
        {
            for (var x = x0; x <= x1; x += 1)
            {
                var cell = CellRect(area, map.Width, map.Height, x, y);
                if (settings.ShowGrid)
                    canvas.StrokeRect(cell, 1, gridColor);
                uint32 eventId = map.Blocks[x + y * map.Width].MapEventId;
                if (settings.ShowEvents && eventId != 0)
                {
                    string text = $"{eventId:X2}";
                    int w = font.Measure(text) + 4;
                    int h = font.LineHeight() + 2;
                    var box = Rect.Create(cell.X + cell.Width - w, cell.Y + cell.Height - h, w, h);
                    bool chosen = editor.Tool == Tool.Event && (int)eventId == editor.LastEvent;
                    canvas.FillRect(box, chosen ? Color.FromArgb(0xd0, 0x10, 0x60, 0xc0) : Color.FromArgb(0xa0, 0, 0, 0));
                    canvas.Text(font, box.X + 2, box.Y + 1, text, Color.White());
                }
            }
        }
    }

    // the player
    if (settings.ShowPlayer)
    {
        int px = (int)Math.Floor(editor.Player.X);
        int py = (int)Math.Floor(editor.Player.Y);
        if (editor.InMap(px, py))
        {
            var cell = CellRect(area, map.Width, map.Height, px, py);
            int t = cell.Width;
            if (settings.ShowAsAutomap)
            {
                if (editor.Graphics.AutomapGraphic(16) is Image lower)
                    canvas.DrawImage(lower, Rect.Create(0, 0, 16, 16), Rect.Create(cell.X - t / 8, cell.Y - t, 2 * t, 2 * t));
                if (editor.Graphics.AutomapGraphic(18 + PlayerDirection(editor.Player.Angle)) is Image upper)
                    canvas.DrawImage(upper, Rect.Create(0, 0, 16, 16), Rect.Create(cell.X - t / 8, cell.Y - 3 * t, 2 * t, 2 * t));
            }
            else
            {
                canvas.FillRect(cell, Color.FromRgb(0, 128, 0));
                if (editor.Graphics.Portrait is Image portrait)
                    canvas.DrawImage(portrait, Rect.Create(0, 0, portrait.Width, portrait.Height), cell);
            }
            // the direction as a line from the middle of the block
            double cx = (double)cell.X + (double)cell.Width / 2.0;
            double cy = (double)cell.Y + (double)cell.Height / 2.0;
            double length = (double)cell.Width * 0.6;
            canvas.Line(cx, cy, cx + Math.Sin(editor.Player.Angle) * length, cy - Math.Cos(editor.Player.Angle) * length, 2.0, Color.FromRgb(255, 255, 0));
        }
    }

    // the block under the mouse
    if (editor.HoverX >= 0)
    {
        var cell = CellRect(area, map.Width, map.Height, editor.HoverX, editor.HoverY);
        canvas.StrokeRect(cell, 2, Color.FromRgb(255, 230, 0));
    }
}

/// The text about the block under the mouse in the 2D view.
string BlockText(ref Editor editor, int x, int y)
{
    var block = editor.Map.Blocks[x + y * editor.Map.Width];
    string text = $"Block {x + 1}, {y + 1}: ";
    if (block.MapBorder)
        text += "map border";
    else if (block.ObjectIndex != 0)
        text += $"object {block.ObjectIndex}";
    else if (block.WallIndex != 0)
        text += $"wall {block.WallIndex}";
    else
        text += "empty";
    if (block.MapEventId != 0)
        text += $", event {block.MapEventId:X2}";
    return text;
}
