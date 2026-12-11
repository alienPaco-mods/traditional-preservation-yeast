-- Traditional Preservation (Yeast): the Fermenting Shelf's record, one jar a culture, each on its own clock (TP Core's
-- station rule: pieces put on a station; ROADMAP section 12). It holds SHELF_JARS jars, kept in the shelf's movableData
-- (SHELF_KEY); the World steps it, the menu and Shelf Info put on, refresh and take off. Required by
-- TraditionalPreservationYeast.lua, whose Y it adds to.
-- A jar's work is a FluidAgeing age on the culture's ledger: hours at full speed at the shelf's place (frozen it
-- waits). A Fermenting Culture wants feeding: HUNGRY_HOURS of work after it was made or last refreshed it stops
-- (hungry), and OFF_HOURS after it has gone off and is only good for pouring out. Refresh Hungry feeds every hungry
-- one on the shelf at once, a list row's Refresh one jar, hungry or not (a use of flour and REFRESH_WATER_L of water
-- a jar). What it was started with sets how long it
-- takes (STARTS: plain flour and water, fruit, potato water). A Fed Culture rises in RAISE_HOURS and wants no refresh.
-- Done, a jar keeps by place as Active Culture does (CULTURE_KEEPER, from the moment it was done) and goes Spent on
-- the shelf as off it. Frost (Y.FROST): a Fermenting Culture frozen through goes hungry, on the shelf or off it; a done
-- jar takes 1/48 of its days to Spent an hour frozen, as Active Culture does; a Fed Culture rising only waits.
TraditionalPreservationYeast = TraditionalPreservationYeast or {}
local Y = TraditionalPreservationYeast
local Station = require "TraditionalPreservationCore/Station"
local Fire = require "TraditionalPreservationCore/Fire"
local Weather = require "TraditionalPreservationCore/Weather"
local FluidAgeing = require "TraditionalPreservationCore/FluidAgeing"
local Uses = require "TraditionalPreservationCore/Uses"
local Container = require "TraditionalPreservationCore/Container"
local Frost = require "TraditionalPreservationCore/Frost"
local Tiles = require "TraditionalPreservationYeast/Tiles"

-- Save key in the shelf's movableData: never rename it once the mod is out. { jars = { jar ... }, nextId }; a jar is
-- { id, kind ("culture" or "fed"), jar (the jar's full type), start (STARTS), work (a FluidAgeing age), fedAt (work
-- hours at its last feed), done (hours of progress), off, keep (a FluidAgeing age on the keeper's ledger),
-- keptAtDone (keep's hours when it was done), frost (its frost record, TP Core's Frost) }.
Y.SHELF_KEY = "tpyShelf"
Y.SHELF_JARS = Tiles.JAR_SLOTS
Y.HUNGRY_HOURS = 24
Y.OFF_HOURS = 72
Y.REFRESH_FLOUR = 1
Y.REFRESH_WATER_L = 0.1
-- A start's share of the sandbox's ferment time: fruit carries wild yeast on its skin, potato water feeds it starch.
Y.STARTS = { plain = 1, fruit = 0.8, potato = 0.7 }
-- On a culture item: what it was started with, and a run taken off the shelf before it was done.
Y.START_KEY = "tpyStart"
Y.RUN_KEY = "tpyRun"
Y.WORK = { process = Y.PROCESS, rate = function(celsius) return Y.cultureRate(celsius) end }

-- The record, made on first use.
function Y.shelfOf(station)
    local movableData = Station.movableData(station)
    local record = movableData[Y.SHELF_KEY]
    if not record then
        record = { jars = {}, nextId = 1 }
        movableData[Y.SHELF_KEY] = record
    end
    return record
end

function Y.jarHours(jar)
    if jar.kind == "fed" then return Y.RAISE_HOURS end
    return Y.FERMENT_HOURS * (Y.STARTS[jar.start] or 1)
end

local function outputOf(jar)
    return jar.kind == "fed" and Y.HOPPED or Y.ACTIVE
end

-- Days the jar has kept since it was done.
function Y.jarKeptDays(jar)
    if not jar.keptAtDone then return 0 end
    return math.max(jar.keep.age - jar.keptAtDone, 0) / 24
end

function Y.jarDone(jar)
    return jar.keptAtDone ~= nil
end

-- "working", "hungry", "off", "done" or "spent".
function Y.jarState(jar)
    if jar.off then return "off" end
    if Y.jarDone(jar) then
        return Y.jarKeptDays(jar) >= Y.CULTURE_DAYS[outputOf(jar)][2] and "spent" or "done"
    end
    if jar.kind == "culture" and jar.work.age - jar.fedAt >= Y.HUNGRY_HOURS then return "hungry" end
    return "working"
end

-- A Fermenting Culture frozen through (TP Core's Frost.THROUGH_HOURS in all) goes hungry: its last feed moves back,
-- so one refresh puts it right. culture: a jar on the shelf or a run off it (fedAt, work); frost its frost record.
local function hungryIfFrozenThrough(culture, frost, hours)
    if Frost.frozenThrough(frost, hours) then culture.fedAt = math.min(culture.fedAt, culture.work.age - Y.HUNGRY_HOURS) end
end

-- What hours of frost (counted on the jar's frost record already) do to a jar: a Fermenting Culture frozen through
-- goes hungry; a done jar moves 1/48 of its days nearer Spent an hour (never past it); a Fed Culture rising and a jar
-- gone off take nothing. Also the console's TPY.frost.
function Y.frostJar(jar, hours)
    if hours <= 0 or jar.off then return end
    if Y.jarDone(jar) then
        local spentHours = Y.CULTURE_DAYS[outputOf(jar)][2] * 24
        jar.keep.age = math.min(jar.keep.age + hours / Frost.STARTER_RUIN_HOURS * spentHours,
            math.max(jar.keep.age, jar.keptAtDone + spentHours))
    elseif jar.kind == "culture" then
        hungryIfFrozenThrough(jar, jar.frost, hours)
    end
end

-- A jar's progress over the stretch just counted (its work from workWas, its keeping from keptWas): only while it is
-- fed; done part way through, its keeping starts at that point of the stretch, so a long catch-up keeps it as short
-- looks would.
local function advanceWork(jar, workWas, keptWas)
    if jar.off or Y.jarDone(jar) then return end
    local hours = Y.jarHours(jar)
    if jar.done >= hours then
        jar.keptAtDone = keptWas
        return
    end
    local fedUntil = jar.kind == "culture" and jar.fedAt + Y.HUNGRY_HOURS or math.huge
    local gain = math.max(math.min(jar.work.age, fedUntil) - workWas, 0)
    if jar.done + gain >= hours then
        local worked = jar.work.age - workWas
        local share = worked > 0 and (hours - jar.done) / worked or 1
        jar.done = hours
        jar.keptAtDone = keptWas + (jar.keep.age - keptWas) * share
        return
    end
    jar.done = jar.done + gain
    if jar.kind == "culture" and jar.work.age - jar.fedAt >= Y.OFF_HOURS then jar.off = true end
end

-- Brings one jar up to now at place: its progress (advanceWork), then its frost (Y.frostJar), so the stretch's
-- progress counts as it was.
function Y.advanceJar(jar, now, place, fire, station, ledger, keepLedger)
    local workWas, keptWas = jar.work.age, jar.keep.age
    FluidAgeing.advance(jar.work, Y.WORK, ledger, now, place)
    FluidAgeing.advance(jar.keep, Y.CULTURE_KEEPER.ageing, keepLedger, now, place)
    if station then
        FluidAgeing.noteFire(jar.work, fire, station, now)
        FluidAgeing.noteFire(jar.keep, fire, station, now)
    end
    local frozen = Frost.see(jar, "frost", Y.FROST, now, jar.work)
    advanceWork(jar, workWas, keptWas)
    if Y.frostDamage() then Y.frostJar(jar, frozen) end
end

-- Where the shelf stands: by a fire, banked embers, or a Weather place; and the fire.
function Y.shelfPlace(station)
    return Fire.placeOf(station)
end

-- Brings every jar on the shelf up to now. Returns the record, the place and the fire.
function Y.shelfNow(station, now, place, fire)
    now = now or getGameTime():getWorldAgeHours()
    if not place then place, fire = Y.shelfPlace(station) end
    local record = Y.shelfOf(station)
    local ledger, keepLedger = Y.getLedger(), Y.CULTURE_KEEPER.ledger()
    for _, jar in ipairs(record.jars) do Y.advanceJar(jar, now, place, fire, station, ledger, keepLedger) end
    record.place = place
    return record, place, fire
end

function Y.shelfRoom(record)
    return Y.SHELF_JARS - #record.jars
end

-- The culture types the shelf takes.
Y.SHELF_TAKES = { [Y.FERMENTING] = true, [Y.FED] = true }

-- A Fermenting Culture's run off the shelf (RUN_KEY): { done, fedAt, work }. Its work goes on counting wherever it
-- is, so it goes hungry, and off, off the shelf too; only its progress waits for the shelf. Made at its recipe (Y.startRun)
-- or when it comes off part way. Its frost counts from the start too (FROST_KEY).
function Y.startRun(item, now, place)
    local modData = item:getModData()
    modData[Y.RUN_KEY] = { done = 0, fedAt = 0, work = FluidAgeing.newFluidAge(Y.WORK, Y.getLedger(), now, place) }
    modData[Y.FROST_KEY] = Frost.newRecord(Y.FROST, now, place)
end

-- The run brought up to now, at the place it was last seen in (where it was made or came off), its frost with it
-- (FROST_KEY: frozen through, it went hungry off the shelf too); a fed culture's has no work, and waits frozen. Nil
-- for one never on the shelf and made before runs were kept.
local function runNow(item, now)
    local modData = item:getModData()
    local run = modData[Y.RUN_KEY]
    if run and run.work then
        FluidAgeing.advance(run.work, Y.WORK, Y.getLedger(), now, run.work.place)
        local frozen, frost = Frost.see(modData, Y.FROST_KEY, Y.FROST, now, run.work)
        if Y.frostDamage() then hungryIfFrozenThrough(run, frost, frozen) end
    end
    return run
end

-- Puts a carried culture on the shelf, as it was if it came off part way. A culture left unfed too long off the shelf
-- goes on gone off. Returns the jar, or nil when full.
function Y.putJar(record, item, now, place)
    if Y.shelfRoom(record) <= 0 or not Y.SHELF_TAKES[item:getFullType()] then return nil end
    local modData = item:getModData()
    local run = runNow(item, now)
    local work = FluidAgeing.newFluidAge(Y.WORK, Y.getLedger(), now, place)
    local fedAt = 0
    if run and run.work then
        work.age, fedAt = run.work.age, run.fedAt
    end
    local jar = {
        id = record.nextId, kind = item:getFullType() == Y.FED and "fed" or "culture", jar = Y.jarOf(item),
        start = modData[Y.START_KEY] or "plain", work = work, fedAt = fedAt, done = run and run.done or 0,
        keep = FluidAgeing.newFluidAge(Y.CULTURE_KEEPER.ageing, Y.CULTURE_KEEPER.ledger(), now, place),
    }
    if jar.kind == "culture" and work.age - fedAt >= Y.OFF_HOURS then jar.off = true end
    -- Its frost goes on from the item's record, counted from here at the shelf's place.
    jar.frost = modData[Y.FROST_KEY] and FluidAgeing.copy(modData[Y.FROST_KEY])
    Frost.see(jar, "frost", Y.FROST, now, work)
    record.nextId = record.nextId + 1
    table.insert(record.jars, jar)
    return jar
end

function Y.jarById(record, id)
    for _, jar in ipairs(record.jars) do
        if jar.id == id then return jar end
    end
end

-- Takes the jar off the record. Returns it, or nil.
function Y.takeJar(record, id)
    for index, jar in ipairs(record.jars) do
        if jar.id == id then return table.remove(record.jars, index) end
    end
end

-- The jars a refresh can feed: Fermenting Cultures neither done nor gone off.
function Y.refreshable(record)
    local jars = {}
    for _, jar in ipairs(record.jars) do
        if jar.kind == "culture" and not jar.off and not Y.jarDone(jar) then table.insert(jars, jar) end
    end
    return jars
end

-- Feeds every refreshable jar now, hungry or not (the console and tools/season_report.lua) (the record brought up to now first). Returns how many.
function Y.refreshJars(record)
    local jars = Y.refreshable(record)
    for _, jar in ipairs(jars) do jar.fedAt = jar.work.age end
    return #jars
end

-- What a jar comes off as, a new item: Active (or Hopped) Culture as old as it has kept, done; the jar as it was part
-- way, its run noted; the empty jar, gone off. place is the shelf's, where a culture's keeping goes on from.
function Y.jarOutput(jar, now, place)
    local state = Y.jarState(jar)
    if state == "off" then return instanceItem(jar.jar) end
    if state == "done" or state == "spent" then
        local culture = instanceItem(outputOf(jar))
        Y.putInJar(culture, jar.jar)
        Y.keepCulture(culture, now, place)
        culture:getModData()[Y.CULTURE_KEEPER.keepingRules.modDataKey].base = Y.jarKeptDays(jar)
        Y.keepCulture(culture, now, place)
        return culture
    end
    local item = instanceItem(jar.kind == "fed" and Y.FED or Y.FERMENTING)
    Y.putInJar(item, jar.jar)
    local modData = item:getModData()
    modData[Y.START_KEY] = jar.start ~= "plain" and jar.start or nil
    modData[Y.RUN_KEY] = jar.kind == "culture" and { done = jar.done, fedAt = jar.fedAt, work = FluidAgeing.copy(jar.work) }
        or { done = jar.done }
    modData[Y.FROST_KEY] = jar.frost and FluidAgeing.copy(jar.frost)
    Y.nameStart(item)
    return item
end

-- How a jar is doing at placeC: { state, progress (0 to 1), rate, hoursLeft (to done, if it is fed until then),
-- hungryIn, offIn (hours, at this rate; nil when it waits), keptDays, spentIn (days to Spent here, done) }.
function Y.jarStatus(jar, placeC, place)
    local state = Y.jarState(jar)
    local hours = Y.jarHours(jar)
    local rate = Y.cultureRate(placeC)
    local status = { state = state, progress = math.min(jar.done / hours, 1), rate = rate }
    if state == "done" or state == "spent" then
        status.progress = 1
        status.keptDays = Y.jarKeptDays(jar)
        local keepRate = Y.CULTURE_KEEPER.rate(place) * Y.CULTURE_KEEPER.ageing.speed()
        local left = Y.CULTURE_DAYS[outputOf(jar)][2] - status.keptDays
        status.spentIn = keepRate > 0 and left > 0 and left / keepRate or nil
        return status
    end
    if state == "off" or rate <= 0 then return status end
    status.hoursLeft = (hours - jar.done) / rate
    if jar.kind == "culture" then
        local sinceFed = jar.work.age - jar.fedAt
        if state == "hungry" then
            status.offIn = (Y.OFF_HOURS - sinceFed) / rate
        else
            status.hungryIn = (Y.HUNGRY_HOURS - sinceFed) / rate
        end
    end
    return status
end

-- A jar's look on the shelf (Tiles.JAR_LOOKS).
function Y.jarLook(jar, progress)
    local state = Y.jarState(jar)
    if state == "off" or state == "spent" then return "off" end
    if state == "done" then return jar.kind == "fed" and "fedDone" or "done" end
    if state == "hungry" then return "hungry" end
    if jar.kind == "fed" then return "fedRising" end
    if progress >= 0.5 then return "halfway" end
    if jar.start == "fruit" or jar.start == "potato" then return jar.start end
    return "fresh"
end

-- A culture item's name by what it was started with: Fermenting Culture (Fruit).
function Y.nameStart(item)
    local start = item:getModData()[Y.START_KEY]
    if not start or start == "plain" then return end
    item:setName(getText("IGUI_TraditionalPreservationYeast_Start_" .. start, getItemNameFromFullType(item:getFullType())))
    item:setCustomName(true)
end

-- What a refresh takes, a jar: flour by the use and water from anything in reach (TP Core's Uses: carried, in bags, in
-- the containers and on the floor round you; user, 2026-12-29: a bucket of water on the floor beside the flour wasn't
-- seen), the water from containers holding nothing but Water.
local FLOUR = "Base.Flour2"

-- A bucket placed on the floor keeps its fluid on its world item (B42): Container.of looks at both.
local function isWater(item)
    local container = Container.of(item)
    return container ~= nil and Container.fluidIn(container) == "Water"
end

local function waterCarried(character)
    local list, litres = Uses.itemsWhere(character, isWater), 0
    for _, item in ipairs(list) do litres = litres + Container.of(item):getAmount() end
    return list, litres
end

-- How many jars the character has the flour and water to refresh, and why not all of count: nil, "flour" or "water".
function Y.refreshesCarried(character, count)
    local byFlour = math.floor(Uses.count(character, FLOUR, true) / Y.REFRESH_FLOUR)
    local _, litres = waterCarried(character)
    local byWater = math.floor(litres / Y.REFRESH_WATER_L + 1e-6)
    local can = math.min(count, byFlour, byWater)
    local short = nil
    if can < count then short = byFlour <= byWater and "flour" or "water" end
    return can, short
end

-- Takes the flour and water for count jars.
function Y.takeRefreshSupplies(character, count)
    Uses.take(character, FLOUR, count * Y.REFRESH_FLOUR, true)
    local owed = count * Y.REFRESH_WATER_L
    for _, item in ipairs((waterCarried(character))) do
        if owed <= 0 then break end
        local container = Container.of(item)
        local taken = math.min(container:getAmount(), owed)
        container:removeFluid(taken)
        owed = owed - taken
    end
end

-- The hungry ones: what Refresh Hungry feeds.
function Y.hungryJars(record)
    local jars = {}
    for _, jar in ipairs(Y.refreshable(record)) do
        if Y.jarState(jar) == "hungry" then table.insert(jars, jar) end
    end
    return jars
end

-- The jar a list row's Refresh feeds by its id (a list row's right click), or nil if it is gone, done or off.
function Y.refreshableJar(record, id)
    for _, jar in ipairs(Y.refreshable(record)) do
        if jar.id == id then return jar end
    end
end

-- Refreshes as many hungry jars as the supplies carried allow, the hungriest first, and takes the supplies; with id
-- only that jar, hungry or not. Returns how many.
function Y.refreshWith(record, character, id)
    local jars = id and { Y.refreshableJar(record, id) } or Y.hungryJars(record)
    table.sort(jars, function(a, b) return a.work.age - a.fedAt > b.work.age - b.fedAt end)
    local count = Y.refreshesCarried(character, #jars)
    for i = 1, count do jars[i].fedAt = jars[i].work.age end
    if count > 0 then Y.takeRefreshSupplies(character, count) end
    return count
end
