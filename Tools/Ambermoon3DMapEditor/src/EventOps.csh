// Changes of the events of the map for the event editor: moving an event to another place of the chains, adding and
// deleting events, removing event chains. Events refer to each other by id (the next event) and by their index in the
// list of all events (the branches of doors, chests, conditions, decisions and dice rolls); blocks and map objects refer
// to event chains by their 1-based number.

using System;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;
using Ambermoon.Data.Descriptions;
using Ambermoon.Data.Legacy.Serialization;

const uint32 NoEvent = 0xffff;

/// The event of 12 bytes (type, 9 bytes of data, next index), without an id.
Event ParseEventData(uint8[] data)
{
    var reader = DataReader.Create(data);
    return EventReader.ParseEvent(ref reader);
}

/// The 12 bytes of an event (the next index is 0xffff).
uint8[] EventBytes(Event e)
{
    var writer = new DataWriter();
    EventWriter.WriteEventData(ref writer, e);
    var data = new uint8[12];
    data[0] = (uint8)e.Type;
    var bytes = writer.ToArray();
    Array.Copy(bytes, 0, data, 1, Math.Min(9, bytes.Length));
    data[10] = 0xff;
    data[11] = 0xff;
    return data;
}

/// The 12 bytes of a new event of a type with the default values of its description.
uint8[] DefaultEventBytes(EventType type)
{
    var data = new uint8[12];
    data[0] = (uint8)type;
    data[10] = 0xff;
    data[11] = 0xff;
    if (EventDescriptions.Get(type) is EventDescription description)
    {
        int dataIndex = 1;
        foreach (var slot in description.Slots)
        {
            var value = EventDescriptions.Value(slot);
            if (value.Kind == DescriptionKind.TenBits || value.Kind == DescriptionKind.TwelveBits)
                dataIndex = value.ByteOffset;
            if (dataIndex >= 10)
                break;
            value.Write(data, ref dataIndex, value.DefaultValue);
        }
    }
    return data;
}

/// Whether the original editor colors the event as one that branches.
bool IsBranchType(EventType type)
{
    return type == EventType.Condition || type == EventType.Decision || type == EventType.Dice100Roll;
}

/// The id of the event that an event branches to (-1: none).
int BranchTarget(ref Map map, Event e)
{
    if (!e.IsBranchEvent())
        return -1;
    uint32 index = e.AlternativeBranchEventIndex();
    if (index == NoEvent || (int)index >= map.EventIds.Count())
        return -1;
    return map.EventIds[(int)index];
}

void _SetBranch(ref Map map, int id, uint32 index)
{
    var e = map.Events.Get(id);
    e.SetAlternativeBranchEventIndex(index);
    map.Events.Set(e);
}

/// Removes an event chain (1-based): blocks and map objects that used it lose their event, those of the later chains get
/// the number one lower. Returns the number of blocks that lost their event.
int RemoveChain(ref Map map, int chain)
{
    if (chain < 1 || chain > map.EventList.Count())
        return 0;
    map.EventList.RemoveAt(chain - 1);
    if (chain - 1 < map.EventAutomapTypes.Count())
        map.EventAutomapTypes.RemoveAt(chain - 1);
    int lost = 0;
    if (map.Blocks != null)
    {
        for (var i = 0; i < map.Blocks.Length; i += 1)
        {
            var block = map.Blocks[i];
            if ((int)block.MapEventId == chain)
            {
                block.MapEventId = 0;
                lost += 1;
            }
            else if ((int)block.MapEventId > chain)
                block.MapEventId -= 1;
            map.Blocks[i] = block;
        }
    }
    for (var i = 0; i < map.CharacterReferences.Length; i += 1)
    {
        if (map.CharacterReferences[i] is CharacterReference reference && reference.Type == CharacterType.MapObject)
        {
            if ((int)reference.EventIndex == chain)
                reference.EventIndex = 0;
            else if ((int)reference.EventIndex > chain)
                reference.EventIndex -= 1;
            map.CharacterReferences[i] = reference;
        }
    }
    return lost;
}

/// Takes an event out of the flow of the events: what went to it (the events before it, the start of its chain,
/// branches) goes to its next event instead; a chain that has no event left is removed. The event itself keeps no next
/// event. Returns the number of blocks that lost their event (by a removed chain).
int Unlink(ref Map map, int id)
{
    int next = map.Events.NextOf(id);
    int index = map.EventIds.IndexOf(id);
    uint32 nextIndex = next < 0 ? NoEvent : (uint32)map.EventIds.IndexOf(next);
    foreach (var other in map.EventIds)
    {
        if (other == id)
            continue;
        if (map.Events.NextOf(other) == id)
            map.Events.SetNext(other, next);
        var e = map.Events.Get(other);
        if (index >= 0 && e.IsBranchEvent() && e.AlternativeBranchEventIndex() == (uint32)index)
            _SetBranch(ref map, other, nextIndex);
    }
    int lost = 0;
    for (var c = map.EventList.Count(); c >= 1; c -= 1)
    {
        if (map.EventList[c - 1] != id)
            continue;
        if (next >= 0)
            map.EventList[c - 1] = next;
        else
            lost += RemoveChain(ref map, c);
    }
    map.Events.SetNext(id, -1);
    return lost;
}

/// Where an event is put: a new chain, the start of a chain (before `head`), after an event, or before the first event
/// of a list that no chain starts with.
enum PlaceKind : int32
{
    NewChain,
    ChainStart,
    After,
    Before
}

struct Place
{
    PlaceKind Kind;
    /// ChainStart and Before: the event it goes before; After: the event it goes after.
    int Other;
}

/// Puts an event (that is in no flow) at a place.
void Insert(ref Map map, int id, Place place)
{
    switch (place.Kind)
    {
        case PlaceKind.NewChain:
            map.EventList.Add(id);
            map.EventAutomapTypes.Add(AutomapType.None);
            map.Events.SetNext(id, -1);
            break;
        case PlaceKind.ChainStart:
        {
            int chain = map.EventList.IndexOf(place.Other);
            map.Events.SetNext(id, place.Other);
            if (chain >= 0)
                map.EventList[chain] = id;
            break;
        }
        case PlaceKind.After:
            map.Events.SetNext(id, map.Events.NextOf(place.Other));
            map.Events.SetNext(place.Other, id);
            break;
        case PlaceKind.Before:
            map.Events.SetNext(id, place.Other);
            break;
    }
}

/// Adds an event to the list of all events (at the end, so that no branch index changes) and returns its id.
int AddEvent(ref Map map, Event e)
{
    e.Next = -1;
    int id = map.Events.Add(e);
    map.EventIds.Add(id);
    return id;
}

/// Deletes an event: it is taken out of the flow and out of the list of all events (the branch indices behind it
/// move down). Returns the number of blocks that lost their event (by a removed chain).
int DeleteEvent(ref Map map, int id)
{
    int lost = Unlink(ref map, id);
    int index = map.EventIds.IndexOf(id);
    if (index < 0)
        return lost;
    map.EventIds.RemoveAt(index);
    foreach (var other in map.EventIds)
    {
        var e = map.Events.Get(other);
        if (!e.IsBranchEvent())
            continue;
        uint32 branch = e.AlternativeBranchEventIndex();
        if (branch == NoEvent)
            continue;
        if (branch == (uint32)index)
            _SetBranch(ref map, other, NoEvent);
        else if (branch > (uint32)index)
            _SetBranch(ref map, other, branch - 1);
    }
    return lost;
}

/// Replaces the data of an event (it keeps its id, its next event and its place in the list).
void ReplaceEventData(ref Map map, int id, uint8[] data)
{
    var old = map.Events.Get(id);
    var e = ParseEventData(data);
    e.Id = id;
    e.Index = old.Index;
    e.Next = old.Next;
    map.Events.Set(e);
}
