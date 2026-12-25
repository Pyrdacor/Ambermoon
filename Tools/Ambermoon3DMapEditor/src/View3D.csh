// The 3D view in the window and the movement of the player with the keys of the original editor: W and S forward and
// backward, A and D to the side (also while moving forward), Q and E turning; the arrow keys move and turn as well.

using System;
using System.Drawing;
using System.Graphics;
using System.Image;
using System.Ui;
using Ambermoon;
using Ambermoon.Data;

/// The 3D view: an area of the height (0: down to the bottom) with the rendered image.
void DrawMapView3D(Ui ui, ref Editor editor, int height)
{
    var area = ui.Area("view3d", 0, height);
    if (ui.Hovered() && ui.Input().MousePressed)
        editor.ViewFocus = true;
    var canvas = ui.Canvas();
    var clip = canvas.Clip.Intersect(area);
    if (clip.IsEmpty())
        return;
    int pixelSize = Math.Max(1, editor.Settings.PixelSize);
    int width = Math.Max(1, area.Width / pixelSize);
    int h = Math.Max(1, area.Height / pixelSize);
    editor.Renderer.Render(width, h, editor.Map, editor.Labdata, ref editor.Textures, editor.Settings, editor.Player, AnimationFrame(ref editor));
    canvas.DrawImage(editor.Renderer.Frame, Rect.Create(0, 0, width, h), Rect.Create(area.X, area.Y, width * pixelSize, h * pixelSize));
    if (editor.ViewFocus)
        canvas.StrokeRect(area, 1, Color.FromRgb(90, 140, 220));
}

/// One decimal place ("12.5").
string Fixed1(double value)
{
    int64 tenths = (int64)Math.Round(value * 10.0);
    string sign = tenths < 0 ? "-" : "";
    if (tenths < 0)
        tenths = -tenths;
    return $"{sign}{tenths / 10}.{tenths % 10}";
}

/// The position of the player as the original shows it.
string PlayerText(ref Editor editor)
{
    return $"X: {Fixed1(1.0 + editor.Player.X)}, Y: {Fixed1(1.0 + editor.Player.Y)}, Dir: {DirectionName(PlayerDirection(editor.Player.Angle))}";
}

void _Turn(ref Editor editor, double amount)
{
    double angle = editor.Player.Angle + amount;
    double full = 2.0 * Math.PI;
    while (angle < 0.0)
        angle += full;
    while (angle >= full)
        angle -= full;
    editor.Player.Angle = angle;
}

void _Move(ref Editor editor, double forward, double side)
{
    double s = Math.Sin(editor.Player.Angle);
    double c = Math.Cos(editor.Player.Angle);
    double x = editor.Player.X + s * forward + c * side;
    double y = editor.Player.Y - c * forward + s * side;
    MovePlayer(ref editor.Player, editor.Map, editor.Labdata, editor.Settings, x, y);
}

/// Moves the player while keys are held (the steps of the original came every 20 ms) and a view has the focus (the last
/// click was in the 3D or the 2D view, so typing into a text box does not move); returns whether keys are held.
bool HandleMovement(Ui ui, ref Editor editor)
{
    var input = ui.Input();
    double now = input.Time;
    double elapsed = Math.Min(0.1, Math.Max(0.0, now - editor.LastMoveTime));
    editor.LastMoveTime = now;
    if (input.Ctrl || input.Alt || !editor.ViewFocus)
        return false;
    bool w = input.IsDown(Key.W) || input.IsDown(Key.Up);
    bool s = input.IsDown(Key.S) || input.IsDown(Key.Down);
    bool a = input.IsDown(Key.A);
    bool d = input.IsDown(Key.D);
    bool q = input.IsDown(Key.Q) || input.IsDown(Key.Left);
    bool e = input.IsDown(Key.E) || input.IsDown(Key.Right);
    if (!w && !s && !a && !d && !q && !e)
        return false;
    double ticks = elapsed / 0.02;
    double speed = (editor.Settings.SpeedBoost ? 0.15 : 0.075) * ticks;
    double forward = (w ? 1.0 : 0.0) - (s ? 1.0 : 0.0);
    double side = (d ? 1.0 : 0.0) - (a ? 1.0 : 0.0);
    double turn = (e ? 1.0 : 0.0) - (q ? 1.0 : 0.0);
    if (forward != 0.0 && side != 0.0)
        speed *= Math.Sqrt(0.5);
    if (turn != 0.0)
        _Turn(ref editor, turn * TurnSpeed * ticks);
    // one after the other, so that the player slides along a wall
    if (forward != 0.0)
        _Move(ref editor, forward * speed, 0.0);
    if (side != 0.0)
        _Move(ref editor, 0.0, side * speed);
    return true;
}
