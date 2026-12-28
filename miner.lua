-- miner.lua  Mining-Turtle fuer CC: Tweaked (Minecraft 1.21.1)
-- Version 0.4: Haupttunnel, Seitengaenge, Erzadern, Fackeln, Rueckkehr zur Kiste
--
-- Aufbau im Spiel: Turtle direkt neben eine Kiste stellen. Sie sucht die Kiste
-- selbst und arbeitet immer von der Kiste weg.

local VERSION = "0.4"
local CONFIG_FILE = "miner_config.lua"

----------------------------------------------------------------------
-- Konfiguration
----------------------------------------------------------------------

local DEFAULT_CONFIG = [==[
-- Einstellungen fuer miner.lua. Bearbeiten mit: edit miner_config.lua
-- Eintraege sind IDs ("mod:name"), Tags ("#mod:name") oder Muster mit "*".
return {
  -- Diese Steine werden behalten, auch wenn sie unter "wegwerfen" fallen.
  behalten = {
    "xycraft_world:kivi",
    "minecraft:andesite",
    "minecraft:dripstone_block",
    "minecraft:pointed_dripstone",
  },

  -- Das wird weggeworfen. Erze werden nie weggeworfen.
  wegwerfen = {
    "#c:stones", "#c:cobblestones",
    "minecraft:stone", "minecraft:cobblestone", "minecraft:mossy_cobblestone",
    "minecraft:deepslate", "minecraft:cobbled_deepslate",
    "minecraft:granite", "minecraft:diorite", "minecraft:tuff",
    "minecraft:calcite", "minecraft:basalt", "minecraft:smooth_basalt",
    "minecraft:blackstone", "minecraft:netherrack",
    "create:asurine", "create:crimsite", "create:limestone", "create:ochrum",
    "create:scorchia", "create:scoria", "create:veridium",
  },

  -- Diesen Bloecken folgt die Turtle, bis die Ader leer ist.
  erze = {
    "#c:ores", "xycraft_world:*_ore_*",
    "minecraft:raw_iron_block", "minecraft:raw_copper_block", "minecraft:raw_gold_block",
    "minecraft:amethyst_block", "minecraft:amethyst_cluster",
  },
  ader_limit = 128,         -- hoechstens so viele Bloecke pro Ader

  -- Diese Bloecke baut die Turtle niemals ab. Maschinen, Lager, Kabel und
  -- Rohre erkennt das Skript zusaetzlich von selbst.
  nie_abbauen = {
    "#c:chests", "#c:barrels", "#c:shulker_boxes", "#c:budding_blocks",
    "minecraft:chest", "minecraft:trapped_chest", "minecraft:ender_chest",
    "minecraft:barrel", "minecraft:budding_amethyst",
    "computercraft:turtle_normal", "computercraft:turtle_advanced",
    "computercraft:computer_normal", "computercraft:computer_advanced",
  },

  -- Treibstoff, der erste Eintrag wird bevorzugt.
  treibstoff = { "minecraft:charcoal", "minecraft:coal" },
  treibstoff_ziel = 2000,   -- so weit tankt sie mindestens, fuer lange Strecken mehr

  fackeln = { "minecraft:torch" },
  fackel_anzahl = 64,       -- so viele nimmt sie aus der Kiste mit
  fackel_abstand = 10,      -- alle so viele Felder eine Fackel, 0 = keine

  -- Tunnelmasse (ab Hoehe 3 fliegt die Turtle ueber deinem Kopf)
  haupttunnel_laenge = 50,
  haupttunnel_hoehe = 5,
  seitengang_laenge = 16,
  seitengang_hoehe = 5,
  seitengang_abstand = 3,   -- 3 = zwischen zwei Gaengen bleiben 2 Bloecke stehen
  waende_pruefen = true,    -- false = schneller, uebersieht aber Erze in den Waenden
}
]==]

local function loadTable(text, name)
  local fn, err = load(text, "@" .. name, "t", {})
  if not fn then return nil, err end
  local ok, result = pcall(fn)
  if not ok then return nil, result end
  if type(result) ~= "table" then return nil, name .. " gibt keine Tabelle zurueck" end
  return result
end

local function loadConfig()
  local defaults = assert(loadTable(DEFAULT_CONFIG, "Standardwerte"))
  if not fs.exists(CONFIG_FILE) then
    local f = assert(fs.open(CONFIG_FILE, "w"))
    f.write(DEFAULT_CONFIG)
    f.close()
    print(CONFIG_FILE .. " wurde angelegt.")
    return defaults
  end
  local f = assert(fs.open(CONFIG_FILE, "r"))
  local text = f.readAll()
  f.close()
  local config, err = loadTable(text, CONFIG_FILE)
  if not config then error("Fehler in der Config: " .. tostring(err), 0) end
  for key, value in pairs(defaults) do
    if config[key] == nil then
      config[key] = value
    elseif type(config[key]) ~= type(value) then
      error("Config: '" .. key .. "' hat den falschen Typ", 0)
    end
  end
  return config
end

local config = loadConfig()

-- Prueft ein Item oder einen Block (Name und Tags) gegen eine Config-Liste.
local function matches(thing, list)
  for _, entry in ipairs(list) do
    if entry:sub(1, 1) == "#" then
      if thing.tags and thing.tags[entry:sub(2)] then return true end
    elseif entry:find("*", 1, true) then
      local pattern = "^" .. entry:gsub("[%-%.%+%?%(%)%[%]%^%$%%]", "%%%0"):gsub("%*", ".*") .. "$"
      if thing.name:find(pattern) then return true end
    elseif thing.name == entry then
      return true
    end
  end
  return false
end

-- Gilt immer, egal was in der Config steht. Das sind Bloecke mit Inhalt oder
-- Funktion, die CC: Tweaked nicht als Peripheriegeraet erkennt.
local ALWAYS_PROTECTED = {
  "#c:chests", "#c:barrels", "#c:shulker_boxes", "#c:budding_blocks",
  "minecraft:budding_amethyst", "minecraft:spawner", "minecraft:trial_spawner",
  "minecraft:vault", "minecraft:enchanting_table", "minecraft:beacon",
  "#minecraft:beds", "#minecraft:all_signs", "#minecraft:banners", "#minecraft:beehives",
  "computercraft:*",
  "*cable*", "*pipe*", "*conduit*", "*_duct", "*_tube", "*conveyor*",
  "*transporter*", "*_conductor", "create:*shaft*", "create:*cogwheel*",
}
local PERIPHERAL_SIDE = { forward = "front", up = "top", down = "bottom" }

-- "side" ist die Richtung, in der der Block liegt. Alles mit Inventar, Tank
-- oder Energiespeicher meldet sich dort als Peripheriegeraet.
local function isProtected(block, side)
  return peripheral.isPresent(PERIPHERAL_SIDE[side])
    or matches(block, ALWAYS_PROTECTED)
    or matches(block, config.nie_abbauen)
end

local function isOre(block, side)
  return matches(block, config.erze) and not isProtected(block, side)
end

local function isTrash(item)
  if item.tags and item.tags["c:ores"] then return false end
  return matches(item, config.wegwerfen) and not matches(item, config.behalten)
end

----------------------------------------------------------------------
-- Position und Bewegung
----------------------------------------------------------------------
-- Start ist x=0, y=0, z=0. Richtung 0 zeigt von der Kiste weg (+z),
-- 1 ist rechts (+x), 2 zeigt zur Kiste (-z), 3 ist links (-x).

local pos = { x = 0, y = 0, z = 0, dir = 0 }
local DX = { [0] = 0, 1, 0, -1 }
local DZ = { [0] = 1, 0, -1, 0 }

local function turnRight()
  assert(turtle.turnRight())
  pos.dir = (pos.dir + 1) % 4
end

local function turnLeft()
  assert(turtle.turnLeft())
  pos.dir = (pos.dir + 3) % 4
end

local function face(dir)
  local diff = (dir - pos.dir) % 4
  if diff == 3 then
    turnLeft()
  else
    for _ = 1, diff do turnRight() end
  end
end

local SIDES = {
  forward = { move = turtle.forward, inspect = turtle.inspect, dig = turtle.dig, detect = turtle.detect },
  up = { move = turtle.up, inspect = turtle.inspectUp, dig = turtle.digUp, detect = turtle.detectUp },
  down = { move = turtle.down, inspect = turtle.inspectDown, dig = turtle.digDown, detect = turtle.detectDown },
}

-- Bewegt die Turtle ein Feld und raeumt dabei den Weg frei.
-- Rueckgabe: true, oder false und Grund ("treibstoff", "geschuetzt", "blockiert").
local function move(side)
  local s = SIDES[side]
  local digFails, waiting = 0, false
  while true do
    local moved, moveErr = s.move()
    if moved then
      if side == "up" then
        pos.y = pos.y + 1
      elseif side == "down" then
        pos.y = pos.y - 1
      else
        pos.x = pos.x + DX[pos.dir]
        pos.z = pos.z + DZ[pos.dir]
      end
      return true
    end
    if turtle.getFuelLevel() == 0 then return false, "treibstoff" end
    -- detect ist bei Luft, Wasser und Lava false.
    if s.detect() then
      local hasBlock, block = s.inspect()
      if hasBlock and isProtected(block, side) then
        return false, "geschuetzt (" .. block.name .. ")"
      end
      -- Kies faellt nach, daher wird mehrmals gegraben.
      local dug, digErr = s.dig()
      if not dug then
        digFails = digFails + 1
        if digFails >= 3 then return false, "blockiert, " .. tostring(digErr) end
        sleep(0.2)
      end
    elseif moveErr == "Movement obstructed" then
      -- Ein Spieler oder Mob steht im Weg: warten, niemals angreifen.
      if not waiting then
        print("Jemand steht im Weg, warte...")
        waiting = true
      end
      sleep(0.5)
    else
      return false, "blockiert, " .. tostring(moveErr)
    end
  end
end

-- Faehrt zu einer Position. Reihenfolge: erst Hoehe, dann x, dann z.
local function goTo(x, y, z)
  while pos.y ~= y do
    local ok, err = move(pos.y < y and "up" or "down")
    if not ok then return false, err end
  end
  if pos.x ~= x then face(pos.x < x and 1 or 3) end
  while pos.x ~= x do
    local ok, err = move("forward")
    if not ok then return false, err end
  end
  if pos.z ~= z then face(pos.z < z and 0 or 2) end
  while pos.z ~= z do
    local ok, err = move("forward")
    if not ok then return false, err end
  end
  return true
end

----------------------------------------------------------------------
-- Inventar
----------------------------------------------------------------------

local function countItem(name)
  local total = 0
  for slot = 1, 16 do
    local item = turtle.getItemDetail(slot)
    if item and item.name == name then total = total + item.count end
  end
  return total
end

local function findItem(name)
  for slot = 1, 16 do
    local item = turtle.getItemDetail(slot)
    if item and item.name == name then return slot end
  end
end

local function findEmptySlot()
  for slot = 1, 16 do
    if turtle.getItemCount(slot) == 0 then return slot end
  end
end

local function emptySlots()
  local free = 0
  for slot = 1, 16 do
    if turtle.getItemCount(slot) == 0 then free = free + 1 end
  end
  return free
end

-- Fasst angebrochene Stapel gleicher Items zusammen.
local function compact()
  for from = 16, 2, -1 do
    local item = turtle.getItemDetail(from)
    for to = 1, from - 1 do
      if not item or turtle.getItemCount(from) == 0 then break end
      local other = turtle.getItemDetail(to)
      if other and other.name == item.name and turtle.getItemSpace(to) > 0 then
        turtle.select(from)
        turtle.transferTo(to)
      end
    end
  end
  turtle.select(1)
end

-- Die Tags zu lesen dauert, deshalb merkt sich das Skript das Ergebnis je Item.
local trashCache = {}
local function isTrashSlot(slot)
  local item = turtle.getItemDetail(slot)
  if not item then return false end
  if trashCache[item.name] == nil then
    trashCache[item.name] = isTrash(turtle.getItemDetail(slot, true) or item)
  end
  return trashCache[item.name]
end

-- Der groesste Stapel Stein bleibt als Vorrat, um Fackeln Boden zu geben.
local function findStoneStock()
  local best, bestCount = nil, 0
  for slot = 1, 16 do
    local count = turtle.getItemCount(slot)
    if count > bestCount and isTrashSlot(slot) then best, bestCount = slot, count end
  end
  return best
end

-- Wirft unerwuenschte Steine weg, aber nie in ein Inventar hinein.
-- Der Steinvorrat bleibt, ausser "everything" ist gesetzt.
local function dropTrash(everything)
  local drop
  if not peripheral.hasType("front", "inventory") then
    drop = turtle.drop
  elseif not peripheral.hasType("top", "inventory") then
    drop = turtle.dropUp
  elseif not peripheral.hasType("bottom", "inventory") then
    drop = turtle.dropDown
  else
    return 0
  end
  compact()
  local dropped = 0
  local stock = not everything and findStoneStock()
  for slot = 1, 16 do
    if slot ~= stock and isTrashSlot(slot) then
      local count = turtle.getItemCount(slot)
      turtle.select(slot)
      if drop() then dropped = dropped + count end
    end
  end
  turtle.select(1)
  return dropped
end

----------------------------------------------------------------------
-- Kiste (die Turtle steht dafuer auf der Startposition)
----------------------------------------------------------------------

-- Sucht die Kiste rundherum und legt damit die Richtungen fest.
local function findChest()
  for _ = 1, 4 do
    if peripheral.hasType("front", "inventory") then
      pos = { x = 0, y = 0, z = 0, dir = 2 }
      return true
    end
    turnRight()
  end
  return false
end

-- turtle.suck nimmt immer den ersten belegten Platz der Kiste. Diese Funktion
-- sortiert den gesuchten Stapel deshalb nach vorne. Ist die Kiste voll, nimmt
-- die Turtle den vordersten Stapel kurz selbst (Rueckgabe: dessen Slot).
local function bringToFront(chest, slot)
  local list = chest.list()
  local side = "front"
  local parked
  if list[1] then
    local empty
    for i = 2, chest.size() do
      if not list[i] then empty = i break end
    end
    if empty then
      if chest.pushItems(side, 1, nil, empty) == 0 then return false end
    else
      parked = findEmptySlot()
      if not parked then return false end
      turtle.select(parked)
      if not turtle.suck() then return false end
    end
  end
  local moved = chest.pushItems(side, slot, nil, 1)
  return moved > 0, parked
end

-- Holt bis zu "amount" Stueck eines Items aus der Kiste.
local function takeFromChest(name, amount)
  face(2)
  local before = countItem(name)
  local chest = peripheral.wrap("front")
  if not chest or not chest.list then return 0, "keine Kiste" end
  while countItem(name) - before < amount do
    local list = chest.list()
    local first, wanted
    for i = 1, chest.size() do
      if list[i] then
        first = first or i
        if list[i].name == name then wanted = i break end
      end
    end
    if not wanted then break end

    local ready, parked = true, nil
    if wanted ~= first then
      local ok, result, slot = pcall(bringToFront, chest, wanted)
      if ok then
        ready, parked = result, slot
      else
        return countItem(name) - before, "Umsortieren: " .. tostring(result)
      end
    end
    local have = countItem(name)
    local target = findEmptySlot()
    if ready and target then
      turtle.select(target)
      turtle.suck(math.min(64, amount - (have - before)))
    end
    if parked then
      turtle.select(parked)
      turtle.drop()
    end
    if countItem(name) <= have then
      return countItem(name) - before, "Entnahme nicht moeglich"
    end
  end
  return countItem(name) - before
end

-- Legt alles in die Kiste, auf Wunsch ausser Fackeln und Steinvorrat.
-- Rueckgabe: false, wenn etwas nicht mehr passt.
local function unload(keepSupplies)
  face(2)
  local stock = keepSupplies and findStoneStock()
  local complete = true
  for slot = 1, 16 do
    local item = turtle.getItemDetail(slot)
    if item and slot ~= stock and not (keepSupplies and matches(item, config.fackeln)) then
      turtle.select(slot)
      turtle.drop()
      if turtle.getItemCount(slot) > 0 then complete = false end
    end
  end
  turtle.select(1)
  return complete
end

-- Tankt bis "target", erst aus dem Inventar, dann aus der Kiste,
-- jeweils in der Reihenfolge der Config (Holzkohle zuerst).
local function refuel(target)
  local limit = turtle.getFuelLimit()
  if limit == "unlimited" then return true end
  target = math.min(target, limit)
  local reason
  for _, name in ipairs(config.treibstoff) do
    while turtle.getFuelLevel() < target do
      local needed = math.ceil((target - turtle.getFuelLevel()) / 80)
      local slot = findItem(name)
      if not slot then
        local taken, err = takeFromChest(name, math.min(64, needed))
        reason = err or reason
        if taken == 0 then break end
        slot = findItem(name)
      end
      turtle.select(slot)
      if not turtle.refuel(needed) then break end
    end
  end
  turtle.select(1)
  return turtle.getFuelLevel() >= target, reason
end

-- Tankt nur mit dem, was die Turtle dabei hat.
local function refuelFromInventory(target)
  for _, name in ipairs(config.treibstoff) do
    while turtle.getFuelLevel() < target do
      local slot = findItem(name)
      if not slot then break end
      turtle.select(slot)
      if not turtle.refuel(math.ceil((target - turtle.getFuelLevel()) / 80)) then break end
    end
  end
  turtle.select(1)
  return turtle.getFuelLevel() >= target
end

local function takeTorches(amount)
  local total, reason = 0, nil
  for _, name in ipairs(config.fackeln) do
    total = total + countItem(name)
    if total < amount then
      local taken, err = takeFromChest(name, amount - total)
      total = total + taken
      reason = err or reason
    end
  end
  return total, reason
end

local function placeTorch(place)
  for _, name in ipairs(config.fackeln) do
    local slot = findItem(name)
    if slot then
      turtle.select(slot)
      return place()
    end
  end
  return false, "keine Fackeln"
end

----------------------------------------------------------------------
-- Selbsttest: 3 Felder vor, Fackel setzen, zurueck, ausladen
----------------------------------------------------------------------

local function report(ok, text)
  if term.isColor() then term.setTextColor(ok and colors.lime or colors.red) end
  write(ok and "[OK] " or "[FEHLER] ")
  term.setTextColor(colors.white)
  print(text)
  return ok
end

local function selfTest()
  print("miner " .. VERSION .. " Selbsttest")
  if not report(findChest(), "Kiste suchen") then
    print("Stell die Turtle direkt neben die Kiste.")
    return
  end

  local fuelOk, fuelErr = refuel(160)
  report(fuelOk, "Treibstoff: " .. tostring(turtle.getFuelLevel())
    .. (fuelErr and (" (" .. fuelErr .. ")") or ""))
  if not fuelOk then
    print("Leg Holzkohle oder Kohle in die Kiste.")
    return
  end

  local torches, torchErr = takeTorches(4)
  report(torches > 0, "Fackeln: " .. torches .. (torchErr and (" (" .. torchErr .. ")") or ""))

  local out, outErr = goTo(0, 0, 3)
  report(out, "3 Felder vor" .. (outErr and (": " .. outErr) or ""))
  if out then
    print("Weggeworfen: " .. dropTrash(true))
    if torches > 0 then
      goTo(0, 0, 2)
      face(0)
      report(placeTorch(turtle.place), "Fackel gesetzt")
    end
  end

  local back, backErr = goTo(0, 0, 0)
  if not report(back, "Zurueck an der Kiste" .. (backErr and (": " .. backErr) or "")) then
    return
  end
  report(unload(), "Alles ausgeladen")
end

----------------------------------------------------------------------
-- Mining
----------------------------------------------------------------------
-- Gegraben wird von y=1 aus, die Fackeln stehen darunter auf y=0. Laengere
-- Fahrten laufen auf job.flight, normalerweise y=2, also ueber dem Spieler.

local STOP = {}              -- Fehlerwert zum sauberen Abbrechen
local stopRequested = false
local job                    -- Masse und Fortschritt des laufenden Auftrags
local trail = {}             -- Weg vom Tunnel in die aktuelle Erzader

-- Wie goTo, wartet aber, statt aufzugeben. Nur fuer schon gegrabene Wege.
local function travel(x, y, z)
  while true do
    local ok, err = goTo(x, y, z)
    if ok then return end
    if err == "treibstoff" then refuelFromInventory(800) end
    if turtle.getFuelLevel() == 0 or err ~= "treibstoff" then
      print("Weg versperrt (" .. err .. "), warte...")
      sleep(5)
    end
  end
end

local function distanceHome()
  return #trail + math.abs(pos.x) + math.abs(pos.z) + math.abs(pos.y - 1) + 8
end

-- Geschaetzter Treibstoff fuer den Rest des Auftrags, mit etwas Reserve.
local function estimateFuel()
  local mainLeft = job.length - job.done
  local sidesLeft = 2 * (math.floor(job.length / job.spacing) - math.floor(job.done / job.spacing))
  local main = mainLeft * (2 * job.height - 1)
  local sides = sidesLeft * job.sideLength * (2 * job.sideHeight + 1)
  return math.ceil((main + sides) * 1.2) + 6 * job.length + 300
end

-- Wiederholt "check", bis es klappt. Bricht ab, wenn Q gedrueckt wurde.
local function waitFor(message, check)
  local shown = false
  while not check() do
    if stopRequested then return end
    if not shown then print(message) shown = true end
    sleep(5)
  end
end

-- Ausladen, tanken und Fackeln holen. "distance" ist der Weg zur Arbeitsstelle.
local function serviceAtChest(distance)
  face(2)
  waitFor("Keine Kiste gefunden, warte...", function()
    return peripheral.hasType("front", "inventory")
  end)
  waitFor("Kiste ist voll. Bitte leeren.", function() return unload(true) end)
  local minimum = 2 * distance + 200
  waitFor("Zu wenig Treibstoff. Bitte Holzkohle oder Kohle in die Kiste legen.", function()
    refuel(math.max(config.treibstoff_ziel, estimateFuel(), minimum))
    local level = turtle.getFuelLevel()
    return level == "unlimited" or level >= minimum
  end)
  if config.fackel_abstand > 0 then
    waitFor("Keine Fackeln mehr. Bitte welche in die Kiste legen.", function()
      return takeTorches(config.fackel_anzahl) > 0
    end)
  end
  compact()
  turtle.select(1)
end

-- Die Spalte davor auf dem Weg zum Start. Dort ist die Flughoehe sicher frei,
-- in der gerade bearbeiteten Spalte vielleicht noch nicht.
local function previousColumn(x, z)
  if x ~= 0 then return x - (x > 0 and 1 or -1), z end
  return 0, math.max(z - 1, 0)
end

local function goHome()
  for i = #trail, 1, -1 do travel(trail[i].x, trail[i].y, trail[i].z) end
  if pos.x ~= 0 or pos.z ~= 0 then
    travel(pos.x, 1, pos.z)
    local px, pz = previousColumn(pos.x, pos.z)
    travel(px, 1, pz)
    if px ~= 0 or pz ~= 0 then travel(0, job.flight, pz) end
    if pz ~= 0 then travel(0, job.flight, 0) end
  end
  travel(0, 0, 0)
end

-- Faehrt vom Start in die Spalte (x, z), Ankunft auf y=1.
local function goToColumn(x, z)
  if x == 0 and z == 0 then return travel(0, 1, 0) end
  local px, pz = previousColumn(x, z)
  if px ~= 0 or pz ~= 0 then
    travel(0, job.flight, 0)
    travel(0, job.flight, pz)
    travel(px, job.flight, pz)
  end
  travel(px, 1, pz)
  travel(x, 1, z)
end

-- Unterbricht die Arbeit fuer einen Gang zur Kiste und kehrt genau zurueck.
local function serviceTrip(reason)
  print("Zur Kiste: " .. reason)
  local back = { x = pos.x, y = pos.y, z = pos.z, dir = pos.dir }
  local distance = distanceHome()
  dropTrash()
  goHome()
  if stopRequested then error(STOP, 0) end
  serviceAtChest(distance)
  if stopRequested then error(STOP, 0) end
  local anchor = trail[1] or back
  goToColumn(anchor.x, anchor.z)
  for _, p in ipairs(trail) do travel(p.x, p.y, p.z) end
  travel(back.x, back.y, back.z)
  face(back.dir)
end

-- Wird auf jedem Feld aufgerufen.
local function checkpoint()
  if stopRequested then serviceTrip("Abbruch") end
  if emptySlots() <= 1 then
    dropTrash()
    if emptySlots() <= 1 then serviceTrip("Inventar voll") end
  end
  local level = turtle.getFuelLevel()
  if level ~= "unlimited" and level <= distanceHome() + 60 then
    -- Unterwegs gefundene Kohle reicht oft, um den Weg zu sparen.
    if not refuelFromInventory(distanceHome() + 700) then serviceTrip("Treibstoff knapp") end
  end
end

-- Schaut in eine Richtung und raeumt dort eine Erzader komplett aus.
local vein = 0
local function followOre(side)
  if vein >= config.ader_limit then return end
  local hasBlock, block = SIDES[side].inspect()
  if not hasBlock or not isOre(block, side) then return end
  local from = { x = pos.x, y = pos.y, z = pos.z, dir = pos.dir }
  if not move(side) then return end
  vein = vein + 1
  job.ores = job.ores + 1
  trail[#trail + 1] = from
  checkpoint()
  followOre("up")
  followOre("down")
  -- Hinter der Turtle liegt das Feld, aus dem sie kam, das spart eine Drehung.
  local dir = pos.dir
  for _, turn in ipairs(side == "forward" and { 0, 1, 3 } or { 0, 1, 2, 3 }) do
    face((dir + turn) % 4)
    followOre("forward")
  end
  trail[#trail] = nil
  travel(from.x, from.y, from.z)
  face(from.dir)
end

local function probe(side)
  vein = 0
  followOre(side)
end

local function probeWall(dir)
  if config.waende_pruefen then
    face(dir)
    probe("forward")
  end
end

-- Graebt die Spalte, in der die Turtle auf y=1 steht, und prueft die Waende.
-- Rueckgabe: false, wenn die Flughoehe dort nicht frei ist.
local function digColumn(dir, height)
  local left, right = (dir + 3) % 4, (dir + 1) % 4
  checkpoint()
  probeWall(left)
  if move("down") then
    checkpoint()
    probe("down")
    probeWall(left)
    probeWall(right)
    travel(pos.x, 1, pos.z)
  end
  probeWall(right)
  while pos.y < height - 1 and move("up") do
    checkpoint()
    probeWall(right)
  end
  local top = pos.y
  if top == height - 1 then probe("up") end
  while pos.y > 1 do
    probeWall(left)
    travel(pos.x, pos.y - 1, pos.z)
  end
  face(dir)
  return top >= job.flight
end

-- Prueft die Wand am Tunnelende ueber die ganze Hoehe.
local function checkEndWall(dir, height)
  if not config.waende_pruefen then return end
  probeWall(dir)
  if move("down") then
    probeWall(dir)
    travel(pos.x, 1, pos.z)
  end
  while pos.y < height - 1 and move("up") do
    checkpoint()
    probeWall(dir)
  end
end

-- Setzt eine Fackel unter die Turtle (die auf y=1 steht). Fehlt der Boden,
-- zum Beispiel in einer Hoehle, kommt vorher ein Stein darunter.
local function torchBelow()
  if turtle.detectDown() then return end
  local placed, err = placeTorch(turtle.placeDown)
  if not placed and err == "keine Fackeln" then
    serviceTrip("Fackeln leer")
    placed = placeTorch(turtle.placeDown)
  end
  if not placed and move("down") then
    local stone = findStoneStock()
    if stone and not turtle.detectDown() then
      turtle.select(stone)
      turtle.placeDown()
    end
    travel(pos.x, 1, pos.z)
    placed = placeTorch(turtle.placeDown)
  end
  turtle.select(1)
  if placed then
    job.torches = job.torches + 1
  else
    print("Keine Fackel moeglich bei " .. pos.x .. "/" .. pos.z)
  end
end

local function torchDue(distance)
  return distance > 0 and config.fackel_abstand > 0 and distance % config.fackel_abstand == 0
end

local function digSideTunnel(dir)
  local z, step = pos.z, DX[dir]
  local reached = 0
  travel(0, 1, z)
  face(dir)
  for i = 1, job.sideLength do
    local ok, err = move("forward")
    if not ok then
      print("Seitengang endet nach " .. (i - 1) .. ": " .. err)
      break
    end
    if not digColumn(dir, job.sideHeight) then
      print("Seitengang endet nach " .. i .. ": oben versperrt")
      travel((i - 1) * step, 1, z)
      reached = 0
      break
    end
    reached = i
    if torchDue(i) then torchBelow() end
  end
  if reached > 0 then
    face(dir)
    checkEndWall(dir, job.sideHeight)
  end
  travel(pos.x, job.flight, z)
  travel(0, job.flight, z)
end

local function mine()
  serviceAtChest(1)
  if stopRequested then error(STOP, 0) end
  travel(0, 1, 0)
  -- Feld 0 ist der Startplatz, dort liegt schon das erste Paar Seitengaenge.
  for z = 0, job.length do
    if z > 0 then
      travel(0, 1, z - 1)
      face(0)
      local ok, err = move("forward")
      if not ok then
        print("Haupttunnel endet nach " .. (z - 1) .. ": " .. err)
        break
      end
    end
    if not digColumn(0, job.height) then
      print("Haupttunnel endet nach " .. z .. ": oben versperrt")
      break
    end
    if torchDue(z) then torchBelow() end
    if z == job.length then checkEndWall(0, job.height) end
    if z % job.spacing == 0 and job.sideLength > 0 then
      print("Seitengaenge bei " .. z .. " von " .. job.length)
      digSideTunnel(3)
      digSideTunnel(1)
    end
    job.done = z
  end
  dropTrash(true)
  goHome()
end

local function listenForStop()
  while true do
    local _, key = os.pullEvent("key")
    if key == keys.q and not stopRequested then
      stopRequested = true
      print("Abbruch, fahre zur Kiste...")
    end
  end
end

local function wholeNumber(value, name, min)
  local n = tonumber(value)
  if not n or n < min or n % 1 ~= 0 then
    error(name .. " muss eine ganze Zahl ab " .. min .. " sein", 0)
  end
  return n
end

local function start(length, sideLength)
  job = {
    length = wholeNumber(length or config.haupttunnel_laenge, "Haupttunnel-Laenge", 1),
    height = wholeNumber(config.haupttunnel_hoehe, "haupttunnel_hoehe", 2),
    sideLength = wholeNumber(sideLength or config.seitengang_laenge, "Seitengang-Laenge", 0),
    sideHeight = wholeNumber(config.seitengang_hoehe, "seitengang_hoehe", 2),
    spacing = wholeNumber(config.seitengang_abstand, "seitengang_abstand", 2),
    done = -1, ores = 0, torches = 0,
  }
  job.flight = math.min(2, job.height - 1, job.sideHeight - 1)
  wholeNumber(config.fackel_abstand, "fackel_abstand", 0)
  print("miner " .. VERSION .. ": Tunnel " .. job.length .. " lang, " .. job.height .. " hoch")
  print("Seitengaenge " .. job.sideLength .. " lang, " .. job.sideHeight .. " hoch")
  print("Q = abbrechen und zur Kiste fahren")
  if not findChest() then
    print("Keine Kiste gefunden. Stell die Turtle direkt neben die Kiste.")
    return
  end
  parallel.waitForAny(function()
    local ok, err = pcall(mine)
    if not ok and err ~= STOP then error(err, 0) end
  end, listenForStop)
  if not unload() then print("Kiste ist voll, der Rest bleibt in der Turtle.") end
  print("Fertig. Erze: " .. job.ores .. ", Fackeln: " .. job.torches
    .. ", Treibstoff: " .. tostring(turtle.getFuelLevel()))
end

----------------------------------------------------------------------

local command, arg1, arg2 = ...
if command == "test" then
  selfTest()
elseif command == "start" then
  start(arg1, arg2)
else
  print("miner " .. VERSION)
  print("miner start          Mining mit den Massen der Config")
  print("miner start 6 4      Haupttunnel 6, Seitengaenge 4")
  print("miner test           Selbsttest an der Kiste")
  print("Einstellungen: edit " .. CONFIG_FILE)
end
