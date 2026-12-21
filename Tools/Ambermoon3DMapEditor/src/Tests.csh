// Tests of the changes of the events (EventOps.csh) on a small map of its own.

using System;
using Ambermoon;
using Ambermoon.Data;
using Ambermoon.Data.Enumerations;
using Ambermoon.Data.Legacy.Serialization;

// a 3D map of 4x4 blocks without events
Map _TestMap()
{
    var map = Map.Create(300);
    map.Type = MapType.Map3D;
    map.Width = 4;
    map.Height = 4;
    map.Blocks = new MapBlock[16];
    return map;
}

// adds an event of a type with its default values and returns its id
int _TestEvent(ref Map map, EventType type)
{
    return AddEvent(ref map, ParseEventData(DefaultEventBytes(type)));
}

// the types of the events of a chain (1-based) one after the other
string _ChainTypes(ref Map map, int chain)
{
    string text = "";
    int id = map.EventList[chain - 1];
    int steps = 0;
    while (id >= 0 && steps < 100)
    {
        text += (text.Length > 0 ? "," : "") + map.Events.TypeOf(id).ToString();
        id = map.Events.NextOf(id);
        steps += 1;
    }
    return text;
}

// the map written and read again
Error<Map> _WrittenAndRead(Map map)
{
    var writer = new DataWriter();
    try MapWriter.WriteMap(map, ref writer);
    var reader = DataReader.FromData(writer.ToArray());
    return MapReader.ReadMap(map.Index, ref reader, null);
}

test "the default bytes of every event type of maps are read and written the same"
{
    foreach (var type in MapEventTypes())
    {
        var data = DefaultEventBytes(type);
        var again = EventBytes(ParseEventData(data));
        for (var i = 0; i < 10; i += 1)
            Assert.Equal(data[i], again[i]);
    }
}

test "an event moves to another place of its chain"
{
    var map = _TestMap();
    int text = _TestEvent(ref map, EventType.MapText);
    int action = _TestEvent(ref map, EventType.Action);
    int teleport = _TestEvent(ref map, EventType.Teleport);
    Insert(ref map, text, Place { Kind = PlaceKind.NewChain });
    Insert(ref map, action, Place { Kind = PlaceKind.After, Other = text });
    Insert(ref map, teleport, Place { Kind = PlaceKind.After, Other = action });
    Assert.Equal("MapText,Action,Teleport", _ChainTypes(ref map, 1));

    // the teleport to the start of the chain
    Unlink(ref map, teleport);
    Insert(ref map, teleport, Place { Kind = PlaceKind.ChainStart, Other = map.EventList[0] });
    Assert.Equal("Teleport,MapText,Action", _ChainTypes(ref map, 1));

    // the first event (the teleport) after the last one
    Unlink(ref map, teleport);
    Insert(ref map, teleport, Place { Kind = PlaceKind.After, Other = action });
    Assert.Equal("MapText,Action,Teleport", _ChainTypes(ref map, 1));

    var read = try _WrittenAndRead(map);
    Assert.Equal(1, read.EventList.Count());
    Assert.Equal("MapText,Action,Teleport", _ChainTypes(ref read, 1));
}

test "deleting the only event of a chain removes the chain and renumbers the blocks"
{
    var map = _TestMap();
    int first = _TestEvent(ref map, EventType.MapText);
    int second = _TestEvent(ref map, EventType.Chest);
    Insert(ref map, first, Place { Kind = PlaceKind.NewChain });
    Insert(ref map, second, Place { Kind = PlaceKind.NewChain });
    map.Blocks[1] = MapBlock { MapEventId = 1 };
    map.Blocks[2] = MapBlock { MapEventId = 2 };
    map.Blocks[3] = MapBlock { MapEventId = 2 };

    int lost = DeleteEvent(ref map, first);
    Assert.Equal(1, lost);
    Assert.Equal(1, map.EventList.Count());
    Assert.Equal(1, map.EventAutomapTypes.Count());
    Assert.Equal(1, map.EventIds.Count());
    Assert.Equal(0, (int)map.Blocks[1].MapEventId);
    Assert.Equal(1, (int)map.Blocks[2].MapEventId);
    Assert.Equal(1, (int)map.Blocks[3].MapEventId);
    Assert.Equal("Chest", _ChainTypes(ref map, 1));
}

test "deleting an event keeps the branches pointing at the same events"
{
    var map = _TestMap();
    int unused = _TestEvent(ref map, EventType.MapText);
    int decision = _TestEvent(ref map, EventType.Decision);
    int yes = _TestEvent(ref map, EventType.Action);
    int no = _TestEvent(ref map, EventType.Teleport);
    Insert(ref map, unused, Place { Kind = PlaceKind.NewChain });
    Insert(ref map, decision, Place { Kind = PlaceKind.NewChain });
    Insert(ref map, yes, Place { Kind = PlaceKind.After, Other = decision });
    // the branch of the decision: the teleport (index 3 in the list of all events)
    var e = map.Events.Get(decision);
    e.SetAlternativeBranchEventIndex((uint32)map.EventIds.IndexOf(no));
    map.Events.Set(e);
    Assert.Equal(no, BranchTarget(ref map, map.Events.Get(decision)));

    // the event before it in the list goes: the index of the branch moves down
    DeleteEvent(ref map, unused);
    Assert.Equal(no, BranchTarget(ref map, map.Events.Get(decision)));
    Assert.Equal(2, (int)map.Events.Get(decision).AlternativeBranchEventIndex());

    // the target itself goes: the branch goes to its next event (none)
    DeleteEvent(ref map, no);
    Assert.Equal(-1, BranchTarget(ref map, map.Events.Get(decision)));

    var read = try _WrittenAndRead(map);
    Assert.Equal("Decision,Action", _ChainTypes(ref read, 1));
}

test "an event taken out of a branch lets the branch go to the next event"
{
    var map = _TestMap();
    int condition = _TestEvent(ref map, EventType.Condition);
    int text = _TestEvent(ref map, EventType.MapText);
    int teleport = _TestEvent(ref map, EventType.Teleport);
    Insert(ref map, condition, Place { Kind = PlaceKind.NewChain });
    Insert(ref map, text, Place { Kind = PlaceKind.Before, Other = teleport });
    var e = map.Events.Get(condition);
    e.SetAlternativeBranchEventIndex((uint32)map.EventIds.IndexOf(text));
    map.Events.Set(e);
    Assert.Equal(text, BranchTarget(ref map, map.Events.Get(condition)));

    Unlink(ref map, text);
    Assert.Equal(teleport, BranchTarget(ref map, map.Events.Get(condition)));
    Assert.Equal(-1, map.Events.NextOf(text));
}
