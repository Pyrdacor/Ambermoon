// The page of the event editor: the list of event types (EventBrowserControl of the original), the chain of the
// selected event, the view of the blocks; and the dialogs to create and edit an event (EventEditForm) and to delete one.

using System;
using System.Drawing;
using System.Graphics;
using System.Ui;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;
using Ambermoon.Data.Descriptions;

/// The event types for maps, in the order of the descriptions.
List<EventType> MapEventTypes()
{
    var types = List<EventType>.Create();
    foreach (var type in EventDescriptions.Types())
    {
        if (type == EventType.Invalid)
            continue;
        if (EventDescriptions.Get(type) is EventDescription description && description.AllowMaps)
            types.Add(type);
    }
    return types;
}

void DrawEventsPage(Ui ui, ref Editor editor)
{
    using (ui.Row())
    {
        using (ui.Column(260))
        {
            _DrawEventBrowser(ui, ref editor);
            _DrawSelectedEvent(ui, ref editor);
        }
        using (ui.Column(0))
        {
            DrawEventView(ui, ref editor);
        }
    }
    DrawBlockMenu(ui, ref editor);
    if (ui.Input().Pressed(Key.Delete) && editor.Events.Selected >= 0 && !editor.Events.ShowEdit)
        editor.Events.ShowDelete = true;
    if (editor.Events.ShowEdit)
        EditEventDialog(ui, ref editor);
    if (editor.Events.ShowDelete)
        DeleteEventDialog(ui, ref editor);
}

void _DrawEventBrowser(Ui ui, ref Editor editor)
{
    using (ui.Panel("Map events"))
    {
        using (ui.Row())
        {
            ui.Label("Filter");
            ui.TextBox("eventfilter", ref editor.Events.Filter);
        }
        var types = MapEventTypes();
        string filter = editor.Events.Filter.Trim().ToString().ToLower();
        var input = ui.Input();
        using (ui.Scroll("eventtypes", 260))
        {
            for (var i = 0; i < types.Count(); i += 1)
            {
                string name = types[i].ToString();
                if (filter.Length > 0 && !name.ToLower().Contains(filter))
                    continue;
                using (ui.Id(i))
                {
                    if (ui.ListItem(name, editor.Events.TypeSelection == i))
                    {
                        bool doubleClick = editor.Events.TypeSelection == i && input.Time - editor.Events.LastClickTime < 0.4 && editor.Events.LastClickId == -2;
                        editor.Events.TypeSelection = i;
                        editor.Events.LastClickTime = input.Time;
                        editor.Events.LastClickId = -2;
                        if (doubleClick)
                            AddEventOfType(ref editor, types[i]);
                    }
                    if (input.MousePressed && ui.Hovered())
                    {
                        editor.Events.PressX = input.MouseX;
                        editor.Events.PressY = input.MouseY;
                    }
                    // dragged out of the list: a new event that is dropped into the view
                    if (ui.Held() && !editor.Events.Dragging &&
                        Math.Abs(input.MouseX - editor.Events.PressX) + Math.Abs(input.MouseY - editor.Events.PressY) > 8)
                    {
                        editor.Events.TypeSelection = i;
                        editor.Events.Dragging = true;
                        editor.Events.DragNew = true;
                        editor.Events.DragType = types[i];
                        editor.Events.Drag = -1;
                        editor.Events.GrabX = BlockWidth / 2;
                        editor.Events.GrabY = BlockTitleHeight / 2;
                    }
                }
            }
        }
        if (ui.Button("Add") && editor.Events.TypeSelection >= 0 && editor.Events.TypeSelection < types.Count())
            AddEventOfType(ref editor, types[editor.Events.TypeSelection]);
        ui.Text("Double click or drag a type into the view to add an event.");
    }
}

void _DrawSelectedEvent(Ui ui, ref Editor editor)
{
    int id = editor.Events.Selected;
    using (ui.Panel("Selected event"))
    {
        if (id < 0 || !editor.Map.EventIds.Contains(id))
        {
            ui.Note("Click a block to select it.");
        }
        else
        {
            int index = editor.Map.EventIds.IndexOf(id);
            var e = editor.Map.Events.Get(id);
            ui.Label($"Event {index + 1:X4}: {e.Type}");
            using (ui.Row())
            {
                if (ui.Button("Edit..."))
                    OpenEditDialog(ref editor, id);
                if (ui.Button("Delete"))
                    editor.Events.ShowDelete = true;
            }
            int chain = editor.Map.EventList.IndexOf(id) + 1;
            if (chain > 0)
            {
                ui.Label($"Starts chain {chain:X2}");
                var names = AutomapTypeNames();
                int type = (int)editor.EventAutomapType(chain);
                using (ui.Row())
                {
                    ui.Label("Dungeon map");
                    if (type < names.Count() && ui.ComboBox("chainautomap", ref type, names))
                    {
                        editor.BeginChange();
                        while (editor.Map.EventAutomapTypes.Count() < editor.Map.EventList.Count())
                            editor.Map.EventAutomapTypes.Add(AutomapType.None);
                        editor.Map.EventAutomapTypes[chain - 1] = (AutomapType)(uint16)type;
                    }
                }
                int uses = 0;
                foreach (var block in editor.Map.Blocks)
                {
                    if ((int)block.MapEventId == chain)
                        uses += 1;
                }
                ui.Note($"{uses} block(s) use this chain.");
                if (ui.Button("Use it on the map"))
                {
                    editor.LastEvent = chain;
                    editor.Tool = Tool.Event;
                    editor.Page = Page.Map;
                }
            }
        }
    }
    using (ui.Panel("View"))
    {
        using (ui.Row())
        {
            ui.Label("Zoom");
            ui.Slider("eventzoom", ref editor.Events.Zoom, 1, 4);
        }
        ui.Text("Drag a block to another place of a chain, or to the right of the last column for a new chain. Ctrl+wheel zooms.");
    }
}

// ---- adding and editing ----

/// Adds an event of a type: with a dialog for its values (and whether it starts a new chain) where it has some.
void AddEventOfType(ref Editor editor, EventType type)
{
    OpenCreateDialog(ref editor, type, false, Place { Kind = PlaceKind.NewChain, Other = -1 });
}

void OpenCreateDialog(ref Editor editor, EventType type, bool hasPlace, Place place)
{
    var description = EventDescriptions.Get(type) is EventDescription d ? d : EventDescription { Slots = new int[0] };
    if (!description.AllowAsFirst && editor.Map.EventIds.Count() == 0)
    {
        ShowError(ref editor, "The chosen event can not be inserted as a first block and there are no other blocks available. Place a block of a different event type first.");
        return;
    }
    editor.Events.EditCreate = true;
    editor.Events.EditId = -1;
    editor.Events.EditData = DefaultEventBytes(type);
    editor.Events.HasDropPlace = hasPlace;
    editor.Events.DropPlace = place;
    editor.Events.EditNewChain = description.AllowOnlyAsFirst || (hasPlace && place.Kind == PlaceKind.NewChain);
    editor.Events.ShowEdit = true;
}

void OpenEditDialog(ref Editor editor, int id)
{
    editor.Events.EditCreate = false;
    editor.Events.EditId = id;
    editor.Events.EditData = EventBytes(editor.Map.Events.Get(id));
    editor.Events.ShowEdit = true;
}

// the event of the dialog is put into the map
void _FinishCreate(ref Editor editor)
{
    var data = editor.Events.EditData;
    var e = ParseEventData(data);
    var description = EventDescriptions.Get(e.Type) is EventDescription d ? d : EventDescription { Slots = new int[0] };
    Place place;
    if (editor.Events.EditNewChain || description.AllowOnlyAsFirst)
        place = Place { Kind = PlaceKind.NewChain, Other = -1 };
    else if (editor.Events.HasDropPlace && editor.Events.DropPlace.Kind != PlaceKind.NewChain)
        place = editor.Events.DropPlace;
    else if (editor.Events.Selected >= 0 && editor.Map.EventIds.Contains(editor.Events.Selected))
        place = Place { Kind = PlaceKind.After, Other = editor.Events.Selected };
    else
    {
        // at the end of the last chain
        int last = -1;
        if (editor.Map.EventList.Count() > 0)
        {
            last = editor.Map.EventList[editor.Map.EventList.Count() - 1];
            int guard = 0;
            while (editor.Map.Events.NextOf(last) >= 0 && guard < 1000)
            {
                last = editor.Map.Events.NextOf(last);
                guard += 1;
            }
        }
        if (last < 0)
        {
            if (!description.AllowAsFirst)
            {
                ShowError(ref editor, "This event cannot start a chain, and there is no chain to add it to.");
                return;
            }
            place = Place { Kind = PlaceKind.NewChain, Other = -1 };
        }
        else
            place = Place { Kind = PlaceKind.After, Other = last };
    }
    if (place.Kind == PlaceKind.NewChain && editor.Map.EventList.Count() >= 255)
    {
        ShowError(ref editor, "The map has the most event chains it can have (255).");
        return;
    }
    editor.BeginChange();
    int id = AddEvent(ref editor.Map, e);
    Insert(ref editor.Map, id, place);
    editor.Events.Selected = id;
    editor.Status = $"Added a {e.Type} event.";
}

// the values of an event description in the dialog; returns whether one changed
bool _ValueEditors(Ui ui, ref Editor editor, uint8[] data)
{
    var e = ParseEventData(data);
    if (EventDescriptions.Get(e.Type) is not EventDescription description)
    {
        ui.Note("Events of this type have no description and cannot be edited.");
        return false;
    }
    bool changed = false;
    int dataIndex = 1;
    int count = 0;
    foreach (var slot in description.Slots)
    {
        var value = EventDescriptions.Value(slot);
        bool bits = value.Kind == DescriptionKind.TenBits || value.Kind == DescriptionKind.TwelveBits;
        if (bits)
            dataIndex = value.ByteOffset;
        if (dataIndex >= 10)
            break;
        int start = dataIndex;
        int current;
        if (bits)
            current = value.ReadBits(data);
        else
        {
            int at = dataIndex;
            current = value.Read(data, ref at);
        }
        // move behind the value as the writer does (on a copy, the same value)
        var scratch = data.Clone();
        value.Write(scratch, ref dataIndex, (uint16)(current & 0xffff));

        if (value.Hidden || (value.Condition != null && !value.Condition(e)))
            continue;
        count += 1;
        string name = value.DisplayNameMapping != null ? value.DisplayNameMapping(e, value) : value.DisplayName();
        int newValue = current;
        using (ui.Id(slot))
        {
            if (_ValueEditor(ui, ref editor, value, name, ref newValue))
            {
                int at = start;
                value.Write(data, ref at, (uint16)(newValue & 0xffff));
                changed = true;
                e = ParseEventData(data);
            }
        }
    }
    if (count == 0)
        ui.Note("This event has no values.");
    return changed;
}

// the editor of one value; returns whether it changed
bool _ValueEditor(Ui ui, ref Editor editor, ValueDescription value, string name, ref int number)
{
    if (value.Type == ValueType.Bool)
    {
        bool on = number != 0;
        if (ui.Checkbox(name, ref on))
        {
            number = on ? 1 : 0;
            return true;
        }
        return false;
    }
    if (value.Type == ValueType.EventIndex)
    {
        var items = List<string>.Create();
        items.Add("none");
        for (var i = 0; i < editor.Map.EventIds.Count(); i += 1)
            items.Add($"{i + 1:X4}: {editor.Map.Events.TypeOf(editor.Map.EventIds[i])}");
        int selected = number == 0xffff || number >= editor.Map.EventIds.Count() ? 0 : number + 1;
        using (ui.Row())
        {
            ui.Label(name);
            if (ui.ComboBox("eventindex", ref selected, items))
            {
                number = selected == 0 ? 0xffff : selected - 1;
                return true;
            }
        }
        return false;
    }
    if (value.Kind == DescriptionKind.Enum && value.Flags)
    {
        var allowed = value.AllowedValues();
        var names = value.AllowedValueNames();
        bool changed = false;
        ui.Label(name);
        using (ui.Columns(2))
        {
            for (var i = 0; i < allowed.Length; i += 1)
            {
                int bit = (int)allowed[i];
                if (bit == 0)
                    continue;
                bool on = (number & bit) == bit;
                using (ui.Id(i))
                {
                    if (ui.Checkbox(i < names.Length && names[i].Length > 0 ? names[i] : $"0x{bit:x4}", ref on))
                    {
                        number = on ? number | bit : number & ~bit;
                        changed = true;
                    }
                }
            }
        }
        return changed;
    }
    if (value.Kind == DescriptionKind.Enum)
    {
        var allowed = value.AllowedValues();
        var names = value.AllowedValueNames();
        var items = List<string>.Create();
        int selected = -1;
        for (var i = 0; i < allowed.Length; i += 1)
        {
            items.Add($"{allowed[i]}: {(i < names.Length ? names[i] : "")}");
            if ((int)allowed[i] == number)
                selected = i;
        }
        if (selected < 0)
        {
            items.Add($"{number}: (not allowed)");
            selected = items.Count() - 1;
        }
        using (ui.Row())
        {
            ui.Label(name);
            int before = selected;
            if (ui.ComboBox("enum", ref selected, items) && selected != before && selected < allowed.Length)
            {
                number = (int)allowed[selected];
                return true;
            }
        }
        return false;
    }
    if ((value.Type == ValueType.Flag8 || value.Type == ValueType.Flag16) && value.FlagDescriptions != null)
    {
        bool changed = false;
        ui.Label(name);
        using (ui.Columns(2))
        {
            for (var i = 0; i < value.FlagDescriptions.Length; i += 1)
            {
                int bit = 1 << (value.FlagDescriptionOffset + i);
                bool on = (number & bit) != 0;
                using (ui.Id(i))
                {
                    if (ui.Checkbox(value.FlagDescriptions[i], ref on))
                    {
                        number = on ? number | bit : number & ~bit;
                        changed = true;
                    }
                }
            }
        }
        return changed;
    }
    // a number
    int min = 0;
    int max = 255;
    switch (value.Type)
    {
        case ValueType.SByte:
            min = Math.Max(-128, ValueDescription.AsSignedWord(value.MinValue));
            max = Math.Min(127, ValueDescription.AsSignedWord(value.MaxValue));
            if (min > max)
            {
                min = -128;
                max = 127;
            }
            break;
        case ValueType.Word:
        case ValueType.Flag16:
            min = value.MinValue;
            max = value.MaxValue == 0 ? 0xffff : value.MaxValue;
            break;
        case ValueType.TenBits:
            max = 1023;
            break;
        case ValueType.TwelveBits:
            max = 4095;
            break;
        default:
            min = value.MinValue;
            max = Math.Min(255, value.MaxValue == 0 ? 255 : value.MaxValue);
            break;
    }
    if (value.Kind == DescriptionKind.TenBits)
        max = 1023;
    if (value.Kind == DescriptionKind.TwelveBits)
        max = 4095;
    if (min > max)
        min = 0;
    int shown = number;
    if (value.Type == ValueType.SByte && shown > 127)
        shown -= 256;
    using (ui.Row())
    {
        ui.Label(name);
        using (ui.Column(110))
        {
            if (ui.IntBox("number", ref shown, min, max))
            {
                number = shown & 0xffff;
                return true;
            }
        }
    }
    return false;
}

void EditEventDialog(Ui ui, ref Editor editor)
{
    var events = editor.Events;
    var e = ParseEventData(events.EditData);
    string title = (events.EditCreate ? "Create " : "Edit ") + e.Type.ToString() + " event";
    using (ui.Modal("editevent", title))
    {
        if (!events.EditCreate)
        {
            // the type: another type starts with its default values
            var types = MapEventTypes();
            var names = List<string>.Create();
            int selected = -1;
            for (var i = 0; i < types.Count(); i += 1)
            {
                names.Add(types[i].ToString());
                if (types[i] == e.Type)
                    selected = i;
            }
            using (ui.Row())
            {
                ui.Label("Type");
                int before = selected;
                if (ui.ComboBox("eventtype", ref selected, names) && selected != before && selected >= 0)
                    editor.Events.EditData = DefaultEventBytes(types[selected]);
            }
            ui.Separator();
        }
        using (ui.Scroll("eventvalues", 380))
        {
            _ValueEditors(ui, ref editor, editor.Events.EditData);
        }
        var description = EventDescriptions.Get(e.Type) is EventDescription d ? d : EventDescription { Slots = new int[0] };
        if (events.EditCreate && description.AllowAsFirst)
        {
            if (description.AllowOnlyAsFirst)
            {
                bool on = true;
                ui.Checkbox("Start new event chain", ref on);
                ui.Note("Events of this type always start a chain.");
            }
            else
                ui.Checkbox("Start new event chain", ref editor.Events.EditNewChain);
        }
        using (ui.Row())
        {
            if (ui.Button("OK"))
            {
                if (editor.Events.EditCreate)
                    _FinishCreate(ref editor);
                else
                {
                    editor.BeginChange();
                    ReplaceEventData(ref editor.Map, editor.Events.EditId, editor.Events.EditData);
                }
                editor.Events.ShowEdit = false;
            }
            if (ui.Button("Cancel") || ui.Input().Pressed(Key.Escape))
                editor.Events.ShowEdit = false;
        }
    }
}

void DeleteEventDialog(Ui ui, ref Editor editor)
{
    int id = editor.Events.Selected;
    if (id < 0 || !editor.Map.EventIds.Contains(id))
    {
        editor.Events.ShowDelete = false;
        return;
    }
    using (ui.Modal("deleteevent", "Delete event"))
    {
        var e = editor.Map.Events.Get(id);
        ui.Text($"Do you really want to delete this {e.Type} event?");
        int chain = editor.Map.EventList.IndexOf(id) + 1;
        if (chain > 0 && e.Next < 0)
        {
            int uses = 0;
            foreach (var block in editor.Map.Blocks)
            {
                if ((int)block.MapEventId == chain)
                    uses += 1;
            }
            ui.Text($"It is the only event of chain {chain:X2}: the chain is removed, {uses} block(s) lose their event and the later chains get a number one lower.");
        }
        using (ui.Row())
        {
            if (ui.Button("Delete") || ui.Input().Pressed(Key.Enter))
            {
                editor.BeginChange();
                int lost = DeleteEvent(ref editor.Map, id);
                editor.Events.Selected = -1;
                editor.Status = lost > 0 ? $"Deleted the event; {lost} block(s) lost their event." : "Deleted the event.";
                editor.Events.ShowDelete = false;
            }
            if (ui.Button("Cancel") || ui.Input().Pressed(Key.Escape))
                editor.Events.ShowDelete = false;
        }
    }
}
