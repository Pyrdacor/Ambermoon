// The 3D view: a software rasterizer that draws the labyrinth as the original editor draws it with OpenGL (the same
// camera, projection and geometry): the floor and the ceiling (or the sky), the walls of the blocks next to open
// blocks, and the objects as billboards, with a depth buffer and transparent pixels left out.

using System;
using System.Image;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;

const double PlayerSize = 0.6;
const double RefWallHeight = 0.666015625; // 341 / 512
const double NearPlane = 0.1;
const double FarPlane = 40.0;
const double TurnSpeed = 0.04;

/// What the 3D and the 2D view show (the settings of the original editor and a few more for the 2D view).
struct ViewSettings
{
    bool SpeedBoost;
    bool ShowFloor;
    bool ShowFloorTexture;
    bool ShowCeiling;
    bool ShowCeilingTexture;
    bool ShowWalls;
    bool ShowWallTextures;
    bool ShowObjects;
    bool ShowObjectTextures;
    bool NoWallClip;
    bool NoObjectClip;
    /// 1: every pixel, 2: every second pixel (faster on big windows).
    int PixelSize;
    // 2D view
    bool ShowPlayer;
    bool ShowAsAutomap;
    bool ShowBlockingModes;
    /// The travel class whose blocking is shown: 0 the party, 1 to 15 the monsters.
    int BlockingClass;
    bool ShowEvents;
    bool ShowGrid;
    int Zoom;
    bool Animate;

    static ViewSettings Create()
    {
        return ViewSettings
        {
            ShowFloor = true, ShowFloorTexture = true, ShowCeiling = true, ShowCeilingTexture = true, ShowWalls = true,
            ShowWallTextures = true, ShowObjects = true, ShowObjectTextures = true, PixelSize = 1,
            ShowPlayer = true, ShowAsAutomap = true, ShowEvents = true, Zoom = 2, Animate = true
        };
    }
}

/// Where the party is: the position in blocks (the middle of block x is x + 0.5) and the view angle (0: up, clockwise
/// in radians).
struct Player
{
    double X;
    double Y;
    double Angle;
}

/// The frame of an object texture at a frame of the animation, as the game shows it: objects without animation in 3D
/// show their middle frame, a wave animation goes forth and back (RenderMap3D.MapObject of Ambermoon.net).
int ObjectFrame(ObjectInfo info, int tick)
{
    int frames = Math.Max(1, (int)info.NumAnimationFrames);
    if (frames <= 1)
        return 0;
    if ((info.Flags & TileFlags.No3DAnimation) != TileFlags.None)
        return frames / 2;
    int frame = tick % frames;
    if ((info.Flags & TileFlags.WaveAnimation) != TileFlags.None && (tick / frames) % 2 == 1)
        return frames - frame - 1;
    return frame;
}

/// The 8 directions of the original ("Up" ... "UpLeft"), from the view angle.
int PlayerDirection(double angle)
{
    double segment = Math.PI / 8.0;
    for (var d = 1; d < 8; d += 1)
    {
        if (angle >= (2 * d - 1) * segment && angle < (2 * d + 1) * segment)
            return d;
    }
    return 0;
}

string DirectionName(int direction)
{
    string[] names = ["Up", "UpRight", "Right", "DownRight", "Down", "DownLeft", "Left", "UpLeft"];
    return names[direction & 7];
}

/// The block as the original editor stores it: 255 the map border, 0 empty, 1-100 an object, 101 and more a wall
/// (100 + the wall); 255 outside of the map.
int BlockCode(Map map, int x, int y)
{
    if (x < 0 || y < 0 || x >= map.Width || y >= map.Height)
        return 255;
    var block = map.Blocks[x + y * map.Width];
    if (block.MapBorder)
        return 255;
    if (block.ObjectIndex != 0)
        return (int)block.ObjectIndex;
    if (block.WallIndex != 0)
        return 100 + (int)block.WallIndex;
    return 0;
}

struct Renderer
{
    Image Frame;
    /// 1 / distance of the pixel (0: nothing drawn).
    double[] Depth;
    int Width;
    int Height;
    // the camera
    double _camX;
    double _camZ;
    double _eye;
    double _cos;
    double _sin;
    double _focalX;
    double _focalY;
    // a polygon in view space (x, y, z) with texture coordinates, and after clipping
    double[] _x;
    double[] _y;
    double[] _z;
    double[] _u;
    double[] _v;
    int _count;
    double[] _cx;
    double[] _cy;
    double[] _cz;
    double[] _cu;
    double[] _cv;
    // the projected polygon: screen position, 1/distance and the texture coordinates divided by the distance
    double[] _sx;
    double[] _sy;
    double[] _w;
    double[] _uw;
    double[] _vw;

    static Renderer Create()
    {
        return Renderer
        {
            Frame = Image.Create(1, 1), Depth = new double[1], Width = 1, Height = 1,
            _x = new double[4], _y = new double[4], _z = new double[4], _u = new double[4], _v = new double[4],
            _cx = new double[8], _cy = new double[8], _cz = new double[8], _cu = new double[8], _cv = new double[8],
            _sx = new double[8], _sy = new double[8], _w = new double[8], _uw = new double[8], _vw = new double[8]
        };
    }

    void _Resize(int width, int height)
    {
        width = Math.Max(1, width);
        height = Math.Max(1, height);
        if (width == Width && height == Height)
            return;
        Width = width;
        Height = height;
        Frame = Image.Create(width, height);
        Depth = new double[width * height];
    }

    /// Draws the view of the player into [Frame] (`width` x `height` pixels).
    void Render(int width, int height, Map map, Labdata labdata, ref LabTextures textures, ViewSettings settings, Player player,
                int animationFrame)
    {
        _Resize(width, height);
        var pixels = Frame.Pixels;
        for (var i = 0; i < pixels.Length; i += 1)
        {
            pixels[i] = 0xff000000;
            Depth[i] = 0.0;
        }

        double wallHeight = (labdata.WallHeight == 0 ? 400.0 : (double)labdata.WallHeight) / 512.0;
        // the projection of the original: a field of view of 0.26 pi and the aspect ratio 341 / wall height, stretched
        // over the view
        double aspect = 341.0 / (labdata.WallHeight == 0 ? 400.0 : (double)labdata.WallHeight);
        double f = 1.0 / Math.Tan(0.13 * Math.PI);
        _focalX = f / aspect * (double)Width / 2.0;
        _focalY = f * (double)Height / 2.0;
        _camX = player.X;
        _camZ = player.Y;
        _eye = 0.5 * RefWallHeight;
        _cos = Math.Cos(player.Angle);
        _sin = Math.Sin(player.Angle);

        bool sky = (map.Flags & MapFlags.Sky) != MapFlags.None;
        if (settings.ShowCeiling)
        {
            if (sky)
            {
                if (textures.Sky is Image skyImage)
                    _DrawSky(skyImage);
                else
                    _DrawPlane(map, wallHeight, false, null, textures.Colors[labdata.CeilingColorIndex & 31]);
            }
            else
            {
                Optional<Image> ceiling = settings.ShowCeilingTexture ? textures.Ceiling : null;
                _DrawPlane(map, wallHeight, false, ceiling, textures.Colors[labdata.CeilingColorIndex & 31]);
            }
        }
        if (settings.ShowFloor)
        {
            Optional<Image> floor = settings.ShowFloorTexture ? textures.Floor : null;
            _DrawPlane(map, 0.0, true, floor, textures.Colors[labdata.FloorColorIndex & 31]);
        }

        int range = (int)FarPlane + 1;
        int x0 = Math.Max(0, (int)player.X - range);
        int x1 = Math.Min(map.Width - 1, (int)player.X + range);
        int y0 = Math.Max(0, (int)player.Y - range);
        int y1 = Math.Min(map.Height - 1, (int)player.Y + range);
        if (settings.ShowWalls)
        {
            for (var y = y0; y <= y1; y += 1)
            {
                for (var x = x0; x <= x1; x += 1)
                {
                    int code = BlockCode(map, x, y);
                    if (code > 100 && code != 255 && code - 101 < labdata.Walls.Count())
                        _DrawWall(map, labdata, ref textures, settings, x, y, code - 101, wallHeight);
                }
            }
        }
        if (settings.ShowObjects)
        {
            for (var y = y0; y <= y1; y += 1)
            {
                for (var x = x0; x <= x1; x += 1)
                {
                    int code = BlockCode(map, x, y);
                    if (code >= 1 && code <= 100 && code - 1 < labdata.Objects.Count())
                        _DrawObject(labdata, ref textures, settings, x, y, labdata.Objects[code - 1], animationFrame);
                }
            }
        }
    }

    // whether the faces of a wall next to this block are drawn: next to objects, empty blocks and walls that can be
    // seen through or walked through
    static bool _ObjectOrNonBlocking(Map map, Labdata labdata, int x, int y)
    {
        int code = BlockCode(map, x, y);
        if (code <= 100)
            return true;
        if (code == 255 || code - 101 >= labdata.Walls.Count())
            return false;
        var flags = (uint32)labdata.Walls[code - 101].Flags;
        return (flags & (uint32)TileFlags.Transparency) != 0 || (flags & 0x180) == 0x100;
    }

    void _DrawWall(Map map, Labdata labdata, ref LabTextures textures, ViewSettings settings, int x, int y, int wallIndex, double top)
    {
        var wall = labdata.Walls[wallIndex];
        Optional<Image> texture = null;
        if (settings.ShowWallTextures && wallIndex < textures.Walls3D.Count())
            texture = textures.Walls3D[wallIndex];
        uint32 color = textures.Colors[wall.ColorIndex & 31];
        double left = (double)x;
        double right = left + 1.0;
        double far = (double)y;
        double near = far + 1.0;
        // only the faces that look towards the camera
        if (y < map.Height - 1 && _camZ > near && _ObjectOrNonBlocking(map, labdata, x, y + 1))
            _WallFace(left, near, right, near, top, texture, color);
        if (x > 0 && _camX < left && _ObjectOrNonBlocking(map, labdata, x - 1, y))
            _WallFace(left, far, left, near, top, texture, color);
        if (y > 0 && _camZ < far && _ObjectOrNonBlocking(map, labdata, x, y - 1))
            _WallFace(right, far, left, far, top, texture, color);
        if (x < map.Width - 1 && _camX > right && _ObjectOrNonBlocking(map, labdata, x + 1, y))
            _WallFace(right, near, right, far, top, texture, color);
    }

    // a face of a wall from (ax, az) on the left to (bx, bz) on the right as seen from outside, the texture of 128 x 80
    // pixels over it
    void _WallFace(double ax, double az, double bx, double bz, double top, Optional<Image> texture, uint32 color)
    {
        _SetWorld(0, ax, top, az, 0.0, 0.0);
        _SetWorld(1, bx, top, bz, 128.0, 0.0);
        _SetWorld(2, bx, 0.0, bz, 128.0, 80.0);
        _SetWorld(3, ax, 0.0, az, 0.0, 80.0);
        _count = 4;
        _DrawPolygon(texture, color);
    }

    // a vertex in world space (x right, y up, z down on the map) into view space
    void _SetWorld(int i, double x, double y, double z, double u, double v)
    {
        double dx = x - _camX;
        double dz = z - _camZ;
        _x[i] = dx * _cos + dz * _sin;
        _y[i] = y - _eye;
        _z[i] = dz * _cos - dx * _sin;
        _u[i] = u;
        _v[i] = v;
    }

    void _SetView(int i, double x, double y, double z, double u, double v)
    {
        _x[i] = x;
        _y[i] = y;
        _z[i] = z;
        _u[i] = u;
        _v[i] = v;
    }

    void _DrawObject(Labdata labdata, ref LabTextures textures, ViewSettings settings, int x, int y, LabdataObject obj, int animationFrame)
    {
        if (obj.SubObjects.Count() == 0)
            return;
        uint32 color = textures.Colors[obj.SubObjects[0].Object.ColorIndex & 31];
        double scale = (double)labdata.WallHeight / (341.0 * 512.0);
        foreach (var sub in obj.SubObjects)
        {
            var info = sub.Object;
            bool floor = (info.Flags & TileFlags.Floor) != TileFlags.None;
            double topY;
            if (floor)
                topY = (double)Math.Max(1, Math.Min(340, (int)sub.Z)) * scale;
            else
            {
                double top = (double)sub.Z + (double)info.TextureHeight;
                if (top + 0.00001 < 341.0)
                    top = (double)sub.Z + (double)info.MappedTextureHeight;
                topY = top * scale;
            }
            // the position in view space
            double wx = (double)x + (double)sub.X / 512.0;
            double wz = (double)y + (double)sub.Y / 512.0;
            double dx = wx - _camX;
            double dz = wz - _camZ;
            double vx = dx * _cos + dz * _sin;
            double vy = topY - _eye;
            double vz = dz * _cos - dx * _sin;

            int infoIndex = labdata.IndexOfObjectInfo(info);
            Optional<Image> texture = null;
            if (settings.ShowObjectTextures && infoIndex >= 0 && infoIndex < textures.Objects.Count())
                texture = textures.Objects[infoIndex];
            double u0 = (double)(ObjectFrame(info, animationFrame) * (int)info.TextureWidth);
            double u1 = u0 + (double)info.TextureWidth;
            double v1 = (double)info.TextureHeight;
            double width = (double)info.MappedTextureWidth / 512.0;
            double height = (double)info.MappedTextureHeight / 512.0;
            double left = vx - 0.5 * width;
            double right = left + width;
            if (floor)
            {
                double nearZ = vz + 0.5 * height;
                double farZ = nearZ - height;
                if (sub.Z > 255)
                {
                    _SetView(0, left, vy, nearZ, u0, 0.0);
                    _SetView(1, right, vy, nearZ, u1, 0.0);
                    _SetView(2, right, vy, farZ, u1, v1);
                    _SetView(3, left, vy, farZ, u0, v1);
                }
                else
                {
                    _SetView(0, left, vy, farZ, u0, 0.0);
                    _SetView(1, right, vy, farZ, u1, 0.0);
                    _SetView(2, right, vy, nearZ, u1, v1);
                    _SetView(3, left, vy, nearZ, u0, v1);
                }
            }
            else
            {
                double bottom = vy - height;
                _SetView(0, left, vy, vz, u0, 0.0);
                _SetView(1, right, vy, vz, u1, 0.0);
                _SetView(2, right, bottom, vz, u1, v1);
                _SetView(3, left, bottom, vz, u0, v1);
            }
            _count = 4;
            _DrawPolygon(texture, color);
        }
    }

    // the floor (or the ceiling) at the height: a ray per pixel to the plane, the texture repeated per block; outside of
    // the map nothing is drawn
    void _DrawPlane(Map map, double height, bool floor, Optional<Image> texture, uint32 color)
    {
        double planeY = height - _eye;
        double centerX = (double)Width / 2.0;
        double centerY = (double)Height / 2.0;
        int yStart = floor ? (int)centerY : 0;
        int yEnd = floor ? Height : (int)Math.Ceiling(centerY);
        var pixels = Frame.Pixels;
        bool textured = texture is Image;
        Image image = texture is Image t ? t : Image.Create(1, 1);
        for (var sy = yStart; sy < yEnd; sy += 1)
        {
            // the direction of the ray in view space for depth 1: (dirX, dirY, -1)
            double dirY = (centerY - ((double)sy + 0.5)) / _focalY;
            if ((floor && dirY >= -0.000001) || (!floor && dirY <= 0.000001))
                continue;
            double distance = planeY / dirY;
            if (distance > FarPlane)
                continue;
            for (var sx = 0; sx < Width; sx += 1)
            {
                double dirX = (((double)sx + 0.5) - centerX) / _focalX;
                double vx = dirX * distance;
                double vz = -distance;
                double wx = _camX + vx * _cos - vz * _sin;
                double wz = _camZ + vx * _sin + vz * _cos;
                if (wx < 0.0 || wz < 0.0 || wx >= (double)map.Width || wz >= (double)map.Height)
                    continue;
                uint32 c = color;
                if (textured)
                {
                    // the ceiling of the original runs from the right side of the map to the left
                    double u = floor ? wx : -wx;
                    double fu = u - Math.Floor(u);
                    double fv = wz - Math.Floor(wz);
                    int tx = Math.Min(image.Width - 1, (int)(fu * (double)image.Width));
                    int ty = Math.Min(image.Height - 1, (int)(fv * (double)image.Height));
                    c = image.Pixels[ty * image.Width + tx];
                }
                pixels[sy * Width + sx] = c;
            }
        }
    }

    // the sky over the upper half of the view, the gradient stretched over it
    void _DrawSky(Image sky)
    {
        int half = Height / 2;
        var pixels = Frame.Pixels;
        for (var y = 0; y < half; y += 1)
        {
            int row = Math.Min(sky.Height - 1, (int)((int64)y * sky.Height / Math.Max(1, half)));
            uint32 c = sky.Pixels[row * sky.Width];
            for (var x = 0; x < Width; x += 1)
                pixels[y * Width + x] = c;
        }
    }

    // the polygon in _x.._v (_count vertices): cut at the near plane, projected, drawn as a fan of triangles
    void _DrawPolygon(Optional<Image> texture, uint32 color)
    {
        int n = 0;
        for (var i = 0; i < _count; i += 1)
        {
            int j = (i + 1) % _count;
            double di = -_z[i];
            double dj = -_z[j];
            bool inI = di >= NearPlane;
            bool inJ = dj >= NearPlane;
            if (inI)
            {
                _cx[n] = _x[i]; _cy[n] = _y[i]; _cz[n] = _z[i]; _cu[n] = _u[i]; _cv[n] = _v[i];
                n += 1;
            }
            if (inI != inJ)
            {
                double t = (di - NearPlane) / (di - dj);
                _cx[n] = _x[i] + (_x[j] - _x[i]) * t;
                _cy[n] = _y[i] + (_y[j] - _y[i]) * t;
                _cz[n] = _z[i] + (_z[j] - _z[i]) * t;
                _cu[n] = _u[i] + (_u[j] - _u[i]) * t;
                _cv[n] = _v[i] + (_v[j] - _v[i]) * t;
                n += 1;
            }
        }
        if (n < 3)
            return;
        double centerX = (double)Width / 2.0;
        double centerY = (double)Height / 2.0;
        bool anyNear = false;
        for (var i = 0; i < n; i += 1)
        {
            double d = -_cz[i];
            if (d <= FarPlane)
                anyNear = true;
            double w = 1.0 / d;
            _sx[i] = centerX + _cx[i] * _focalX * w;
            _sy[i] = centerY - _cy[i] * _focalY * w;
            _w[i] = w;
            _uw[i] = _cu[i] * w;
            _vw[i] = _cv[i] * w;
        }
        if (!anyNear)
            return;
        for (var i = 1; i + 1 < n; i += 1)
            _Triangle(0, i, i + 1, texture, color);
    }

    void _Triangle(int a, int b, int c, Optional<Image> texture, uint32 color)
    {
        double ax = _sx[a];
        double ay = _sy[a];
        double bx = _sx[b];
        double by = _sy[b];
        double cx = _sx[c];
        double cy = _sy[c];
        double area = (bx - ax) * (cy - ay) - (cx - ax) * (by - ay);
        if (area > -0.000001 && area < 0.000001)
            return;
        if (area < 0.0)
        {
            int swap = b;
            b = c;
            c = swap;
            bx = _sx[b];
            by = _sy[b];
            cx = _sx[c];
            cy = _sy[c];
            area = -area;
        }
        int minX = Math.Max(0, (int)Math.Floor(Math.Min(ax, Math.Min(bx, cx))));
        int maxX = Math.Min(Width - 1, (int)Math.Ceiling(Math.Max(ax, Math.Max(bx, cx))));
        int minY = Math.Max(0, (int)Math.Floor(Math.Min(ay, Math.Min(by, cy))));
        int maxY = Math.Min(Height - 1, (int)Math.Ceiling(Math.Max(ay, Math.Max(by, cy))));
        if (minX > maxX || minY > maxY)
            return;

        // edge functions: wa is the weight of a (from the edge b-c), wb of b, wc of c; they grow by the step per pixel
        double inv = 1.0 / area;
        double aStepX = (by - cy) * inv;
        double aStepY = (cx - bx) * inv;
        double bStepX = (cy - ay) * inv;
        double bStepY = (ax - cx) * inv;
        double cStepX = (ay - by) * inv;
        double cStepY = (bx - ax) * inv;
        double startX = (double)minX + 0.5;
        double startY = (double)minY + 0.5;
        double rowA = ((bx - startX) * (cy - startY) - (cx - startX) * (by - startY)) * inv;
        double rowB = ((cx - startX) * (ay - startY) - (ax - startX) * (cy - startY)) * inv;
        double rowC = ((ax - startX) * (by - startY) - (bx - startX) * (ay - startY)) * inv;

        double wa = _w[a];
        double wb = _w[b];
        double wc = _w[c];
        double ua = _uw[a];
        double ub = _uw[b];
        double uc = _uw[c];
        double va = _vw[a];
        double vb = _vw[b];
        double vc = _vw[c];
        bool textured = texture is Image;
        Image image = texture is Image t ? t : Image.Create(1, 1);
        int tw = image.Width;
        int th = image.Height;
        var tpixels = image.Pixels;
        var pixels = Frame.Pixels;
        var depth = Depth;
        double eps = -0.00001;

        for (var y = minY; y <= maxY; y += 1)
        {
            double ea = rowA;
            double eb = rowB;
            double ec = rowC;
            int index = y * Width + minX;
            for (var x = minX; x <= maxX; x += 1)
            {
                if (ea >= eps && eb >= eps && ec >= eps)
                {
                    double w = ea * wa + eb * wb + ec * wc;
                    if (w > depth[index])
                    {
                        uint32 pixel = color;
                        bool draw = true;
                        if (textured)
                        {
                            double u = (ea * ua + eb * ub + ec * uc) / w;
                            double v = (ea * va + eb * vb + ec * vc) / w;
                            int tx = (int)u;
                            int ty = (int)v;
                            if (tx < 0) tx = 0;
                            if (tx >= tw) tx = tw - 1;
                            if (ty < 0) ty = 0;
                            if (ty >= th) ty = th - 1;
                            pixel = tpixels[ty * tw + tx];
                            draw = (pixel & 0xff000000) != 0;
                        }
                        if (draw)
                        {
                            pixels[index] = pixel;
                            depth[index] = w;
                        }
                    }
                }
                ea += aStepX;
                eb += bStepX;
                ec += cStepX;
                index += 1;
            }
            rowA += aStepY;
            rowB += bStepY;
            rowC += cStepY;
        }
    }
}

/// Moves the player to (x, y) as the original editor does: not out of the map, and (unless clipping is switched off)
/// not into walls and objects that block walking; one axis may move when the other is blocked. Returns whether the
/// player moved.
bool MovePlayer(ref Player player, Map map, Labdata labdata, ViewSettings settings, double x, double y)
{
    double dx = x - player.X;
    double dy = y - player.Y;
    double max = Math.Max(Math.Abs(dx), Math.Abs(dy));
    if (max != 0.0)
    {
        dx /= max;
        dy /= max;
    }
    bool allowX = !(x < 0.5 || x >= (double)map.Width - 0.5);
    bool allowY = !(y < 0.5 || y >= (double)map.Height - 0.5);

    if (!settings.NoWallClip || !settings.NoObjectClip)
    {
        int ix = (int)Math.Floor(x + dx * PlayerSize);
        int iy = (int)Math.Floor(y + dy * PlayerSize);
        int px = (int)Math.Floor(player.X);
        int py = (int)Math.Floor(player.Y);
        int onlyX = BlockCode(map, ix, py);
        int onlyY = BlockCode(map, px, iy);
        double xMod = dx >= 0.0 ? _Mod(x + dx * PlayerSize) : 1.0 - _Mod(x + dx * PlayerSize);
        double yMod = dy >= 0.0 ? _Mod(y + dy * PlayerSize) : 1.0 - _Mod(y + dy * PlayerSize);

        if (allowX && allowY)
        {
            allowX = _Passable(labdata, settings, onlyX, xMod);
            allowY = _Passable(labdata, settings, onlyY, yMod);
        }
        else if (allowX)
        {
            if (!_Passable(labdata, settings, onlyX, xMod))
                return false;
        }
        else if (allowY)
        {
            if (!_Passable(labdata, settings, onlyY, yMod))
                return false;
        }
    }

    if (allowX)
        player.X = x;
    if (allowY)
        player.Y = y;
    return allowX || allowY;
}

// the remainder in a block as C# computes it (the sign of the dividend)
double _Mod(double value)
{
    return value - (double)(int64)value;
}

bool _Passable(Labdata labdata, ViewSettings settings, int code, double distInsideBlock)
{
    if (code == 255)
        return false;
    if (code > 0 && code <= 100)
    {
        if (settings.NoObjectClip || code - 1 >= labdata.Objects.Count())
            return true;
        var obj = labdata.Objects[code - 1];
        bool blocks = false;
        double width = 0.0;
        foreach (var sub in obj.SubObjects)
        {
            if ((sub.Object.Flags & TileFlags.BlockAllMovement) != TileFlags.None || (sub.Object.Flags & TileFlags.AllowMovementWalk) == TileFlags.None)
                blocks = true;
            width = Math.Max(width, (double)sub.Object.MappedTextureWidth / 512.0);
        }
        // eased a bit (as in the original)
        if (blocks && 2.0 * distInsideBlock > 1.0 - width * 0.45)
            return false;
    }
    else if (code > 100)
    {
        if (settings.NoWallClip || code - 101 >= labdata.Walls.Count())
            return true;
        var wall = labdata.Walls[code - 101];
        if ((wall.Flags & TileFlags.BlockAllMovement) != TileFlags.None || (wall.Flags & TileFlags.AllowMovementWalk) == TileFlags.None)
            return false;
    }
    return true;
}

/// Places the player on the first empty block of the map, looking at an empty block next to it (as the original).
Player StartPosition(Map map)
{
    var player = Player { X = 0.5, Y = 0.5 };
    for (var y = 0; y < map.Height; y += 1)
    {
        for (var x = 0; x < map.Width; x += 1)
        {
            if (BlockCode(map, x, y) != 0)
                continue;
            player.X = (double)x + 0.5;
            player.Y = (double)y + 0.5;
            if (x < map.Width - 1 && BlockCode(map, x + 1, y) == 0)
                player.Angle = Math.PI / 2.0;
            else if (x > 0 && BlockCode(map, x - 1, y) == 0)
                player.Angle = 3.0 * Math.PI / 2.0;
            else if (y < map.Height - 1 && BlockCode(map, x, y + 1) == 0)
                player.Angle = Math.PI;
            else
                player.Angle = 0.0;
            return player;
        }
    }
    return player;
}
