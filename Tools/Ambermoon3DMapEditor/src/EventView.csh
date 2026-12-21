// The event editor (a port of AmbermoonUIEventEditor): the events of the map as blocks in columns, one column per event
// chain (from the start of the chain along the next events), the events a branch goes to in a column next to it, and
// events that nothing leads to in columns of their own. Blocks are moved with the mouse (to another place of a chain or
// to the right of the last column for a new chain), new events come from the list of event types (a double click, or
// dragged into the view), a double click on a block edits its values.
//
// Sizes are those of the original at its default zoom (3); zoom 1 and 2 show small blocks with only the type, zoom 4
// doubles everything.

using System;
using System.Drawing;
using System.Graphics;
using System.Image;
using System.Ui;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;
using Ambermoon.Data.Descriptions;

const int BlockWidth = 180;
const int BlockTitleHeight = 24;
const int BlockLineHeight = 16;
const int BlockFooterHeight = 4;
const int HorizontalGap = 8;
const int VerticalGap = 4;
const int ArrowWidth = 4;
const int ColumnWidth = HorizontalGap + ArrowWidth + BlockWidth + ArrowWidth;
const int SmallBlockHeight = 3 * BlockTitleHeight;
const int ColumnHeaderHeight = 20;

enum ColumnKind : int32
{
    Chain,
    Branch,
    Unconnected
}

/// A column of blocks: the ids of its events from top to bottom.
struct EventColumn
{
    ColumnKind Kind;
    /// Chains: the 1-based number of the chain.
    int Chain;
    /// Branches: the id of the event that branches to it, and the row it starts at.
    int Parent;
    int Offset;
    List<int> Ids;
    /// The top of each block and its height (in the sizes of zoom 3).
    List<int> Tops;
    List<int> Heights;
}

/// The state of the event editor.
struct EventEditor
{
    int Zoom;
    int Selected;          // id of the selected event (-1: none)
    // dragging a block (or a new event from the list of types)
    int Drag;              // id of the block the button went down on (-1: none)
    bool DragNew;
    EventType DragType;
    bool Dragging;
    int PressX;
    int PressY;
    int GrabX;             // where the block was taken (in the sizes of zoom 3, from its top left corner)
    int GrabY;
    double LastClickTime;
    int LastClickId;
    // the list of event types
    string Filter;
    int TypeSelection;
    // the dialogs
    bool ShowEdit;
    bool EditCreate;
    int EditId;
    uint8[] EditData;
    bool EditNewChain;
    bool HasDropPlace;
    Place DropPlace;
    bool ShowDelete;
    // the layout of the frame
    List<EventColumn> Columns;
    Rect ViewArea;
    double ViewScale;      // pixels per unit of the sizes of zoom 3

    static EventEditor Create()
    {
        return EventEditor
        {
            Zoom = 3, Selected = -1, Drag = -1, LastClickId = -1, Filter = "", TypeSelection = -1,
            EditData = new uint8[12], Columns = List<EventColumn>.Create(), ViewArea = Rect.Create(0, 0, 0, 0), ViewScale = 1.0
        };
    }

    /// Forgets the selection and what is going on (after the map changed).
    void Reset()
    {
        Selected = -1;
        Drag = -1;
        Dragging = false;
        DragNew = false;
        ShowEdit = false;
        ShowDelete = false;
        LastClickId = -1;
    }
}

/// The lines of the values of an event ("Name: value").
List<string> ValueLines(Event e)
{
    var lines = List<string>.Create();
    if (EventDescriptions.Get(e.Type) is not EventDescription description)
        return lines;
    foreach (var slot in description.Slots)
    {
        var value = EventDescriptions.Value(slot);
        if (value.Hidden || (value.Condition != null && !value.Condition(e)))
            continue;
        // a copy that is not stored: the display mapping of the original is used once, here every time
        var copy = value;
        copy.Slot = -1;
        if (copy.DisplayNameMapping != null)
            copy.SetDisplayName(copy.DisplayNameMapping(e, copy));
        string text = EventDescriptions.ValueText(e, copy).Trim().ToString();
        if (text.EndsWith(","))
            text = text.Substring(0, text.Length - 1);
        int equals = text.IndexOf('=');
        if (equals > 0)
            text = text.Substring(0, equals) + ": " + text.Substring(equals + 1);
        else
            text = copy.DisplayName() + ": " + text;
        lines.Add(text);
    }
    return lines;
}

int _BlockHeight(Event e)
{
    return BlockTitleHeight + ValueLines(e).Count() * BlockLineHeight + BlockFooterHeight;
}

/// The columns of the events of the map.
void LayoutEvents(ref Editor editor)
{
    var map = editor.Map;
    var columns = List<EventColumn>.Create();
    var shown = HashSet<int>.Create();
    var chainStarts = HashSet<int>.Create();
    foreach (var id in map.EventList)
        chainStarts.Add(id);
    for (var c = 0; c < map.EventList.Count(); c += 1)
    {
        var column = EventColumn { Kind = ColumnKind.Chain, Chain = c + 1, Parent = -1, Ids = List<int>.Create() };
        _Follow(ref map, ref column, map.EventList[c], shown);
        columns.Add(column);
        _AddBranchColumns(ref map, columns, columns.Count() - 1, shown, chainStarts);
    }
    // the events nothing leads to: each event that is no next event of another one starts a column
    var targets = HashSet<int>.Create();
    foreach (var id in map.EventIds)
    {
        if (!shown.Contains(id) && map.Events.NextOf(id) >= 0)
            targets.Add(map.Events.NextOf(id));
    }
    foreach (var id in map.EventIds)
    {
        if (shown.Contains(id) || targets.Contains(id))
            continue;
        var column = EventColumn { Kind = ColumnKind.Unconnected, Parent = -1, Ids = List<int>.Create() };
        _Follow(ref map, ref column, id, shown);
        columns.Add(column);
        _AddBranchColumns(ref map, columns, columns.Count() - 1, shown, chainStarts);
    }
    // what is left are circles without a start
    foreach (var id in map.EventIds)
    {
        if (shown.Contains(id))
            continue;
        var column = EventColumn { Kind = ColumnKind.Unconnected, Parent = -1, Ids = List<int>.Create() };
        _Follow(ref map, ref column, id, shown);
        columns.Add(column);
    }

    // the positions: blocks one below the other, branch columns starting at the height of the block that branches
    var rows = Dictionary<int, int>.Create();   // id -> row
    var tops = Dictionary<int, int>.Create();   // id -> top
    for (var c = 0; c < columns.Count(); c += 1)
    {
        var column = columns[c];
        column.Tops = List<int>.Create();
        column.Heights = List<int>.Create();
        int row = 0;
        int top = ColumnHeaderHeight + VerticalGap;
        if (column.Kind == ColumnKind.Branch)
        {
            if (rows.TryGet(column.Parent) is int parentRow)
                row = parentRow;
            if (tops.TryGet(column.Parent) is int parentTop)
                top = parentTop;
        }
        column.Offset = row;
        foreach (var id in column.Ids)
        {
            int height = _BlockHeight(map.Events.Get(id));
            if (editor.Events.Zoom < 3)
            {
                top = ColumnHeaderHeight + VerticalGap + row * (SmallBlockHeight + VerticalGap);
                height = SmallBlockHeight;
            }
            column.Tops.Add(top);
            column.Heights.Add(height);
            rows[id] = row;
            tops[id] = top;
            top += height + VerticalGap;
            row += 1;
        }
        columns[c] = column;
    }
    editor.Events.Columns = columns;
}

// the events from `start` along the next events, until one that is shown already
void _Follow(ref Map map, ref EventColumn column, int start, HashSet<int> shown)
{
    int id = start;
    while (id >= 0 && !shown.Contains(id))
    {
        shown.Add(id);
        column.Ids.Add(id);
        id = map.Events.NextOf(id);
    }
}

// columns for the branches of the events of a column (and of those columns), right after it
void _AddBranchColumns(ref Map map, List<EventColumn> columns, int index, HashSet<int> shown, HashSet<int> chainStarts)
{
    var parent = columns[index];
    foreach (var id in parent.Ids)
    {
        int target = BranchTarget(ref map, map.Events.Get(id));
        if (target < 0 || shown.Contains(target) || chainStarts.Contains(target))
            continue;
        var column = EventColumn { Kind = ColumnKind.Branch, Parent = id, Ids = List<int>.Create() };
        _Follow(ref map, ref column, target, shown);
        columns.Add(column);
        _AddBranchColumns(ref map, columns, columns.Count() - 1, shown, chainStarts);
    }
}

int _ColumnX(int column)
{
    return HorizontalGap + column * ColumnWidth + ArrowWidth;
}

/// The column and row of an event (false if it is not shown).
bool FindBlock(ref Editor editor, int id, ref int column, ref int row)
{
    for (var c = 0; c < editor.Events.Columns.Count(); c += 1)
    {
        int r = editor.Events.Columns[c].Ids.IndexOf(id);
        if (r >= 0)
        {
            column = c;
            row = r;
            return true;
        }
    }
    return false;
}

Color _BlockColor(ref Map map, Event e)
{
    bool chainStart = map.EventList.Contains(e.Id);
    bool branch = IsBranchType(e.Type);
    if (chainStart)
        return branch ? Color.FromRgb(0xcc, 0x66, 0x00) : Color.FromRgb(0xcc, 0x44, 0x33);
    return branch ? Color.FromRgb(0xaa, 0xaa, 0x44) : Color.FromRgb(0x55, 0x77, 0x88);
}

// a text cut to the width ("...")
string _Fit(Font font, string text, int width)
{
    if (font.Measure(text) <= width)
        return text;
    string cut = text;
    while (cut.Length > 0 && font.Measure(cut + "...") > width)
        cut = cut.Substring(0, cut.Length - 1);
    return cut + "...";
}

// a rectangle in the sizes of zoom 3 on the screen
Rect _ToScreen(ref Editor editor, int x, int y, int width, int height)
{
    double s = editor.Events.ViewScale;
    var area = editor.Events.ViewArea;
    int x0 = area.X + (int)((double)x * s);
    int y0 = area.Y + (int)((double)y * s);
    int x1 = area.X + (int)((double)(x + width) * s);
    int y1 = area.Y + (int)((double)(y + height) * s);
    return Rect.Create(x0, y0, x1 - x0, y1 - y0);
}

void _DrawBlock(Canvas canvas, Font font, ref Editor editor, Event e, Rect r, int alpha, bool selected)
{
    var color = _BlockColor(ref editor.Map, e);
    var fill = Color.FromArgb(alpha, color.R, color.G, color.B);
    int radius = Math.Max(2, r.Width / 30);
    canvas.FillRoundRect(r, radius, fill);
    if (selected)
        canvas.StrokeRoundRect(r, radius, Math.Max(2, r.Width / 45), Color.Black());
    var black = Color.Black();
    string title = _Fit(font, e.Type.ToString(), r.Width - 6);
    if (editor.Events.Zoom >= 3)
    {
        double s = editor.Events.ViewScale;
        int titleHeight = (int)((double)BlockTitleHeight * s);
        canvas.Text(font, r.X + (r.Width - font.Measure(title)) / 2, r.Y + (titleHeight - font.LineHeight()) / 2, title, black);
        canvas.FillRect(Rect.Create(r.X, r.Y + titleHeight - 3, r.Width, 1), black);
        int y = r.Y + titleHeight;
        int lineHeight = (int)((double)BlockLineHeight * s);
        foreach (var line in ValueLines(e))
        {
            canvas.Text(font, r.X + 3, y + (lineHeight - font.LineHeight()) / 2, _Fit(font, line, r.Width - 6), black);
            y += lineHeight;
        }
    }
    else
        canvas.Text(font, r.X + (r.Width - font.Measure(title)) / 2, r.Y + (r.Height - font.LineHeight()) / 2, title, black);
}

/// The drop place of a block whose top left corner is at (x, y) (sizes of zoom 3); `valid` false if it cannot go there.
/// `column` and `row` tell where the green mark goes.
Place _DropPlace(ref Editor editor, EventType type, int movedId, int x, int y, ref bool valid, ref int column, ref int row)
{
    var events = editor.Events;
    var map = editor.Map;
    valid = false;
    int centerX = x + BlockWidth / 2;
    int centerY = y + (events.Zoom < 3 ? SmallBlockHeight / 2 : BlockTitleHeight);
    column = Math.Max(0, (centerX - HorizontalGap / 2) / ColumnWidth);
    var description = EventDescriptions.Get(type) is EventDescription d ? d : EventDescription { Slots = new int[0] };
    if (column >= events.Columns.Count())
    {
        column = events.Columns.Count();
        row = 0;
        valid = description.AllowAsFirst && map.EventList.Count() < 255;
        return Place { Kind = PlaceKind.NewChain, Other = -1 };
    }
    var target = events.Columns[column];
    // the row: behind the blocks whose middle is above the center (the moved block left out)
    row = 0;
    int index = 0;
    int before = -1;
    int after = -1;
    for (var i = 0; i < target.Ids.Count(); i += 1)
    {
        int id = target.Ids[i];
        if (id == movedId)
            continue;
        if (centerY >= target.Tops[i] + target.Heights[i] / 2)
        {
            before = id;
            index += 1;
        }
        else if (after < 0)
            after = id;
    }
    row = index;
    // the same place again: nothing to do
    int current = target.Ids.IndexOf(movedId);
    if (current >= 0)
    {
        int prev = current > 0 ? target.Ids[current - 1] : -1;
        if (prev == before)
            return Place { Kind = PlaceKind.After, Other = before };
    }
    // a branch goes to the first block of its column: nothing goes before it, and an event does not go into its own
    // branch
    if (target.Kind == ColumnKind.Branch && (before < 0 || target.Parent == movedId))
        return Place { Kind = PlaceKind.After, Other = before };
    if (before < 0)
    {
        if (target.Kind == ColumnKind.Chain)
        {
            valid = description.AllowAsFirst && after >= 0;
            return Place { Kind = PlaceKind.ChainStart, Other = after };
        }
        valid = !description.AllowOnlyAsFirst && after >= 0;
        return Place { Kind = PlaceKind.Before, Other = after };
    }
    valid = !description.AllowOnlyAsFirst;
    return Place { Kind = PlaceKind.After, Other = before };
}

/// The view of the blocks: a scroll area that takes the rest of the page.
void DrawEventView(Ui ui, ref Editor editor)
{
    LayoutEvents(ref editor);
    int zoom = editor.Events.Zoom;
    double zoomScale = zoom == 1 ? 0.25 : zoom == 2 ? 0.5 : zoom == 4 ? 2.0 : 1.0;
    int contentWidth = (editor.Events.Columns.Count() + 1) * ColumnWidth + HorizontalGap;
    int contentHeight = 200;
    foreach (var column in editor.Events.Columns)
    {
        int last = column.Tops.Count() - 1;
        if (last >= 0)
            contentHeight = Math.Max(contentHeight, column.Tops[last] + column.Heights[last] + 40);
    }
    using (ui.ScrollArea("eventview", 0, 0))
    {
        Rect area;
        using (ui.Row())
            area = ui.Area("eventarea", (int)((double)contentWidth * zoomScale), (int)((double)contentHeight * zoomScale));
        editor.Events.ViewArea = area;
        editor.Events.ViewScale = (double)area.Width / (double)contentWidth;
        var input = ui.Input();
        bool hovered = ui.Hovered();
        _EventViewInput(ui, ref editor, input, hovered);
        _RenderEventView(ui, ref editor, input, hovered);
    }
}

// the block under the mouse (-1: none)
int _BlockAt(ref Editor editor, int mouseX, int mouseY)
{
    var events = editor.Events;
    for (var c = 0; c < events.Columns.Count(); c += 1)
    {
        var column = events.Columns[c];
        for (var r = 0; r < column.Ids.Count(); r += 1)
        {
            var rect = _ToScreen(ref editor, _ColumnX(c), column.Tops[r], BlockWidth, column.Heights[r]);
            if (rect.Contains(mouseX, mouseY))
                return column.Ids[r];
        }
    }
    return -1;
}

// the top left corner of the dragged block in the sizes of zoom 3
void _DragPosition(ref Editor editor, Input input, ref int x, ref int y)
{
    double s = Math.Max(0.01, editor.Events.ViewScale);
    x = (int)((double)(input.MouseX - editor.Events.ViewArea.X) / s) - editor.Events.GrabX;
    y = (int)((double)(input.MouseY - editor.Events.ViewArea.Y) / s) - editor.Events.GrabY;
}

void _EventViewInput(Ui ui, ref Editor editor, Input input, bool hovered)
{
    if (hovered && input.Ctrl && input.Wheel != 0)
        editor.Events.Zoom = Math.Max(1, Math.Min(4, editor.Events.Zoom + (input.Wheel > 0 ? 1 : -1)));

    // the button goes down on a block: select it, maybe drag it
    if (hovered && input.MousePressed)
    {
        int id = _BlockAt(ref editor, input.MouseX, input.MouseY);
        editor.Events.Selected = id;
        editor.Events.Drag = -1;
        if (id >= 0)
        {
            bool doubleClick = id == editor.Events.LastClickId && input.Time - editor.Events.LastClickTime < 0.4;
            editor.Events.LastClickId = id;
            editor.Events.LastClickTime = input.Time;
            if (doubleClick)
            {
                OpenEditDialog(ref editor, id);
                editor.Events.LastClickId = -1;
            }
            else
            {
                int column = 0;
                int row = 0;
                // the first block of a branch column stays (the branch goes to it)
                if (FindBlock(ref editor, id, ref column, ref row) && !(editor.Events.Columns[column].Kind == ColumnKind.Branch && row == 0))
                {
                    double s = Math.Max(0.01, editor.Events.ViewScale);
                    var c = editor.Events.Columns[column];
                    editor.Events.Drag = id;
                    editor.Events.DragNew = false;
                    editor.Events.DragType = editor.Map.Events.TypeOf(id);
                    editor.Events.PressX = input.MouseX;
                    editor.Events.PressY = input.MouseY;
                    editor.Events.GrabX = (int)((double)(input.MouseX - editor.Events.ViewArea.X) / s) - _ColumnX(column);
                    editor.Events.GrabY = (int)((double)(input.MouseY - editor.Events.ViewArea.Y) / s) - c.Tops[row];
                }
            }
        }
    }
    if (editor.Events.Drag >= 0 && !editor.Events.DragNew && input.MouseDown && !editor.Events.Dragging)
    {
        if (Math.Abs(input.MouseX - editor.Events.PressX) + Math.Abs(input.MouseY - editor.Events.PressY) > 6)
            editor.Events.Dragging = true;
    }
    if (editor.Events.Dragging && input.MouseReleased)
    {
        if (editor.Events.ViewArea.Contains(input.MouseX, input.MouseY) || editor.Events.DragNew)
            _Drop(ref editor, input);
        editor.Events.Dragging = false;
        editor.Events.Drag = -1;
        editor.Events.DragNew = false;
    }
    else if (!input.MouseDown && !input.MousePressed && !editor.Events.Dragging)
        editor.Events.Drag = -1;
    if (editor.Events.Dragging)
        ui.SetCursor(Cursor.Move);

    if (hovered && ui.RightClicked())
    {
        int id = _BlockAt(ref editor, input.MouseX, input.MouseY);
        if (id >= 0)
        {
            editor.Events.Selected = id;
            ui.OpenPopup("blockmenu");
        }
    }
}

void _Drop(ref Editor editor, Input input)
{
    int x = 0;
    int y = 0;
    _DragPosition(ref editor, input, ref x, ref y);
    bool valid = false;
    int column = 0;
    int row = 0;
    int moved = editor.Events.DragNew ? -1 : editor.Events.Drag;
    var place = _DropPlace(ref editor, editor.Events.DragType, moved, x, y, ref valid, ref column, ref row);
    if (!valid)
        return;
    if (editor.Events.DragNew)
    {
        if (!editor.Events.ViewArea.Contains(input.MouseX, input.MouseY))
            return;
        OpenCreateDialog(ref editor, editor.Events.DragType, true, place);
        return;
    }
    editor.BeginChange();
    int id = editor.Events.Drag;
    int lost = Unlink(ref editor.Map, id);
    Insert(ref editor.Map, id, place);
    editor.Events.Selected = id;
    editor.Status = lost > 0 ? $"Moved the event; {lost} block(s) lost the event of the removed chain." : "Moved the event.";
}

void _RenderEventView(Ui ui, ref Editor editor, Input input, bool hovered)
{
    var canvas = ui.Canvas();
    var area = editor.Events.ViewArea;
    var clip = canvas.Clip.Intersect(area);
    if (clip.IsEmpty())
        return;
    canvas.FillRect(clip, Color.FromRgb(0xf0, 0xf0, 0xf0));
    var font = ui.Font();
    if (editor.Events.Zoom == 4)
        font = font.Zoomed(2);
    var map = editor.Map;
    var columns = editor.Events.Columns;
    double s = editor.Events.ViewScale;

    // the headers of the columns
    for (var c = 0; c < columns.Count(); c += 1)
    {
        var column = columns[c];
        string header = column.Kind == ColumnKind.Chain ? $"Chain {column.Chain:X2}" : column.Kind == ColumnKind.Branch ? "Branch" : "Unused";
        if (column.Kind == ColumnKind.Chain)
        {
            var type = editor.EventAutomapType(column.Chain);
            if (type != AutomapType.None)
                header += $" [{EnumText(type, false)}]";
        }
        var r = _ToScreen(ref editor, _ColumnX(c), 2, BlockWidth, ColumnHeaderHeight - 4);
        canvas.Text(font, r.X + 2, r.Y + (r.Height - font.LineHeight()) / 2, _Fit(font, header, r.Width), Color.FromRgb(60, 60, 60));
    }

    // the branches: a line from the block that branches to the block it goes to
    var branchColor = Color.FromRgb(0xe0, 0x80, 0x00);
    for (var c = 0; c < columns.Count(); c += 1)
    {
        var column = columns[c];
        for (var r = 0; r < column.Ids.Count(); r += 1)
        {
            int target = BranchTarget(ref map, map.Events.Get(column.Ids[r]));
            int tc = 0;
            int tr = 0;
            if (target < 0 || !FindBlock(ref editor, target, ref tc, ref tr))
                continue;
            var from = _ToScreen(ref editor, _ColumnX(c), column.Tops[r], BlockWidth, column.Heights[r]);
            var to = _ToScreen(ref editor, _ColumnX(tc), columns[tc].Tops[tr], BlockWidth, columns[tc].Heights[tr]);
            int fy = from.Y + Math.Min(from.Height / 2, (int)((double)BlockTitleHeight * s / 2.0));
            int ty = to.Y + Math.Min(to.Height / 2, (int)((double)BlockTitleHeight * s / 2.0));
            double fx = tc > c ? (double)from.Right() : (double)from.X;
            double tx = tc > c ? (double)to.X : (double)to.Right();
            canvas.Line(fx, (double)fy, tx, (double)ty, 2.0, branchColor);
            canvas.FillCircle(tx, (double)ty, 4.0, branchColor);
        }
    }

    // the blocks
    int dragged = editor.Events.Dragging && !editor.Events.DragNew ? editor.Events.Drag : -1;
    for (var c = 0; c < columns.Count(); c += 1)
    {
        var column = columns[c];
        for (var r = 0; r < column.Ids.Count(); r += 1)
        {
            int id = column.Ids[r];
            var rect = _ToScreen(ref editor, _ColumnX(c), column.Tops[r], BlockWidth, column.Heights[r]);
            if (!rect.Intersects(clip))
                continue;
            var e = map.Events.Get(id);
            if (id == dragged)
            {
                // where it was: a red mark
                int inset = Math.Max(1, (int)(4.0 * s));
                var mark = Rect.Create(rect.X + inset, rect.Y + inset, rect.Width - 2 * inset, rect.Height - 2 * inset);
                canvas.FillRoundRect(mark, 6, Color.FromArgb(128, 255, 0, 0));
                continue;
            }
            _DrawBlock(canvas, font, ref editor, e, rect, 255, id == editor.Events.Selected);
        }
    }

    // the block that is dragged and the place it would go to
    if (editor.Events.Dragging)
    {
        int x = 0;
        int y = 0;
        _DragPosition(ref editor, input, ref x, ref y);
        bool valid = false;
        int column = 0;
        int row = 0;
        int moved = editor.Events.DragNew ? -1 : editor.Events.Drag;
        var type = editor.Events.DragType;
        _DropPlace(ref editor, type, moved, x, y, ref valid, ref column, ref row);
        int height = SmallBlockHeight;
        Event shownEvent = moved >= 0 ? map.Events.Get(moved) : ParseEventData(DefaultEventBytes(type));
        if (editor.Events.Zoom >= 3)
            height = _BlockHeight(shownEvent);
        if (valid && editor.Events.ViewArea.Contains(input.MouseX, input.MouseY))
        {
            int top = ColumnHeaderHeight + VerticalGap;
            if (column < columns.Count())
            {
                var target = columns[column];
                int count = 0;
                for (var i = 0; i < target.Ids.Count(); i += 1)
                {
                    if (target.Ids[i] == moved)
                        continue;
                    if (count == row)
                        break;
                    top = target.Tops[i] + target.Heights[i] + VerticalGap;
                    count += 1;
                }
            }
            var mark = _ToScreen(ref editor, _ColumnX(column), top, BlockWidth, height);
            canvas.FillRoundRect(mark, 6, Color.FromArgb(128, 34, 139, 34));
            canvas.StrokeRoundRect(mark, 6, 2, Color.FromRgb(34, 139, 34));
        }
        var ghost = _ToScreen(ref editor, x, y, BlockWidth, height);
        _DrawBlock(canvas, font, ref editor, shownEvent, ghost, 192, false);
    }
    else if (hovered && editor.Events.Zoom < 3)
    {
        // the values of the block under the mouse
        int id = _BlockAt(ref editor, input.MouseX, input.MouseY);
        if (id >= 0)
            _DrawTooltip(canvas, font, map.Events.Get(id), input.MouseX + 12, input.MouseY + 12, clip);
    }
}

void _DrawTooltip(Canvas canvas, Font font, Event e, int x, int y, Rect clip)
{
    var lines = ValueLines(e);
    string title = e.Type.ToString();
    int width = font.Measure(title);
    foreach (var line in lines)
        width = Math.Max(width, font.Measure(line));
    int height = (lines.Count() + 1) * (font.LineHeight() + 2) + 6;
    width += 8;
    if (x + width > clip.Right())
        x = clip.Right() - width;
    if (y + height > clip.Bottom())
        y = clip.Bottom() - height;
    var r = Rect.Create(Math.Max(clip.X, x), Math.Max(clip.Y, y), width, height);
    canvas.FillRect(r, Color.FromArgb(230, 0xb0, 0xc4, 0xde));
    canvas.StrokeRect(r, 1, Color.FromRgb(80, 80, 80));
    int ty = r.Y + 3;
    canvas.Text(font, r.X + 4, ty, title, Color.Black());
    ty += font.LineHeight() + 2;
    foreach (var line in lines)
    {
        canvas.Text(font, r.X + 4, ty, line, Color.Black());
        ty += font.LineHeight() + 2;
    }
}

/// The menu of a block (right click).
void DrawBlockMenu(Ui ui, ref Editor editor)
{
    using (ui.Popup("blockmenu"))
    {
        int id = editor.Events.Selected;
        if (id >= 0)
        {
            if (ui.MenuItem("Edit..."))
                OpenEditDialog(ref editor, id);
            if (ui.MenuItem("Delete", "Del"))
                editor.Events.ShowDelete = true;
            if (editor.Map.EventList.Contains(id))
            {
                if (ui.MenuItem("Show blocks with this chain"))
                {
                    editor.LastEvent = 1 + editor.Map.EventList.IndexOf(id);
                    editor.Tool = Tool.Event;
                    editor.Page = Page.Map;
                }
            }
        }
    }
}
