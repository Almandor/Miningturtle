-- miner.lua  Mining turtle for CC: Tweaked (Minecraft 1.21.1)
-- Version 0.9.1: main tunnel, side tunnels, ore veins, torches, trips to the chest,
--              resume after a restart, sealing of lava and water, shaft down,
--              radio contact with remote.lua on a pocket computer, also to start
--
-- In the game: place the turtle directly beside a chest. It finds the chest
-- itself and always works away from it.

local VERSION = "0.9.1"
local CONFIG_FILE = "miner_config.lua"
local STATE_FILE = "miner_state"
local STARTS_FILE = "miner_starts"   -- the sizes of the last jobs, newest first
local STARTUP_FILE = "startup/miner_resume.lua"

----------------------------------------------------------------------
-- Config
----------------------------------------------------------------------

-- All settings in the order of the config file. "old" is the German name used
-- up to version 0.4, its value is carried over.
local SETTINGS = {
  { key = "language", default = "en",
    comment = { "Language of the messages: \"en\" or \"de\"." } },
  { key = "keep", old = "behalten",
    comment = { "Stones to keep, even if they are listed under \"trash\"." },
    default = {
      "xycraft_world:kivi", "minecraft:andesite",
      "minecraft:dripstone_block", "minecraft:pointed_dripstone",
    } },
  { key = "trash", old = "wegwerfen",
    comment = { "Thrown away. Ores are never thrown away." },
    default = {
      "#c:stones", "#c:cobblestones",
      "minecraft:stone", "minecraft:cobblestone", "minecraft:mossy_cobblestone",
      "minecraft:deepslate", "minecraft:cobbled_deepslate",
      "minecraft:granite", "minecraft:diorite", "minecraft:tuff",
      "minecraft:calcite", "minecraft:basalt", "minecraft:smooth_basalt",
      "minecraft:blackstone", "minecraft:netherrack",
      "create:asurine", "create:crimsite", "create:limestone", "create:ochrum",
      "create:scorchia", "create:scoria", "create:veridium",
    } },
  { key = "ores", old = "erze",
    comment = { "The turtle follows these blocks until the vein is empty." },
    default = {
      "#c:ores", "xycraft_world:*_ore_*",
      "minecraft:raw_iron_block", "minecraft:raw_copper_block", "minecraft:raw_gold_block",
      "minecraft:amethyst_block", "minecraft:amethyst_cluster",
    } },
  { key = "vein_limit", old = "ader_limit", default = 128,
    comment = { "Maximum number of blocks per vein." } },
  { key = "never_mine", old = "nie_abbauen",
    comment = {
      "Never mined. Machines, storage, common cables and pipes are always",
      "protected, even if they are not listed here.",
    },
    default = {
      "minecraft:chest", "minecraft:trapped_chest", "minecraft:ender_chest",
      "minecraft:barrel", "minecraft:budding_amethyst",
    } },
  { key = "fuels", old = "treibstoff", default = { "minecraft:charcoal", "minecraft:coal" },
    comment = { "Fuel, the first entry is preferred." } },
  { key = "min_fuel", old = "treibstoff_ziel", default = 2000,
    comment = { "Refuels at least up to this level, more for long tunnels." } },
  { key = "torches", old = "fackeln", default = { "minecraft:torch" },
    comment = { "Items used as torches." } },
  { key = "torch_count", old = "fackel_anzahl", default = 64,
    comment = { "Number of torches to take from the chest." } },
  { key = "torch_spacing", old = "fackel_abstand", default = 7,
    comment = { "A torch every so many blocks, 0 = no torches." } },
  { key = "main_length", old = "haupttunnel_laenge", default = 50,
    comment = { "Tunnel sizes. From height 3 on, the turtle travels above your head." } },
  { key = "depth", default = 0,
    comment = {
      "How many blocks below the chest the tunnel floor is. 0 = same level,",
      "otherwise at least one more than main_height and side_height.",
    } },
  { key = "main_direction", default = "auto",
    comment = {
      "\"auto\" = away from the chest. With \"north\", \"east\", \"south\" or \"west\",",
      "north is where the turtle looks when you start the script.",
      "\"right\", \"left\" and \"back\" are seen with the chest behind you.",
    } },
  { key = "main_height", old = "haupttunnel_hoehe", default = 5 },
  { key = "side_length", old = "seitengang_laenge", default = 16 },
  { key = "side_height", old = "seitengang_hoehe", default = 5 },
  { key = "side_spacing", old = "seitengang_abstand", default = 3,
    comment = { "3 = two blocks remain between neighbouring side tunnels." } },
  { key = "check_walls", old = "waende_pruefen", default = true,
    comment = { "false = faster, but misses ores and liquids in the walls." } },
  { key = "seal_liquids", default = true,
    comment = { "Removes lava and water from the tunnels and closes the walls with stone." } },
}

local function renderValue(value)
  if type(value) ~= "table" then
    return type(value) == "string" and ("%q"):format(value) or tostring(value)
  end
  local lines = {}
  for _, entry in ipairs(value) do
    lines[#lines + 1] = "    " .. ("%q"):format(tostring(entry)) .. ","
  end
  return "{\n" .. table.concat(lines, "\n") .. "\n  }"
end

local function renderConfig(config)
  local lines = {
    "-- Settings for miner.lua. Edit with: edit " .. CONFIG_FILE,
    "-- Entries are IDs (\"mod:name\"), tags (\"#mod:name\") or patterns with \"*\".",
    "return {",
  }
  for _, setting in ipairs(SETTINGS) do
    if setting.comment then
      lines[#lines + 1] = ""
      for _, text in ipairs(setting.comment) do lines[#lines + 1] = "  -- " .. text end
    end
    lines[#lines + 1] = "  " .. setting.key .. " = " .. renderValue(config[setting.key]) .. ","
  end
  lines[#lines + 1] = "}\n"
  return table.concat(lines, "\n")
end

local function readFile(path)
  local f = assert(fs.open(path, "r"))
  local text = f.readAll()
  f.close()
  return text
end

local function writeFile(path, text)
  local f = assert(fs.open(path, "w"))
  f.write(text)
  f.close()
end

local function parseConfig(text)
  local fn, err = load(text, "@" .. CONFIG_FILE, "t", {})
  if not fn then return nil, err end
  local ok, result = pcall(fn)
  if not ok then return nil, result end
  if type(result) ~= "table" then return nil, CONFIG_FILE .. " does not return a table" end
  return result
end

-- Reads the config. Missing settings and old German names are updated in the
-- file, the previous file is kept as a backup. Returns config and a message key.
local function loadConfig()
  local config = {}
  if not fs.exists(CONFIG_FILE) then
    for _, setting in ipairs(SETTINGS) do config[setting.key] = setting.default end
    writeFile(CONFIG_FILE, renderConfig(config))
    return config, "config_created"
  end

  local text = readFile(CONFIG_FILE)
  local found, err = parseConfig(text)
  if not found then error("Config error: " .. tostring(err), 0) end
  local outdated = false
  for _, setting in ipairs(SETTINGS) do
    local name, value = setting.key, found[setting.key]
    if value == nil then
      outdated = true
      if setting.old and found[setting.old] ~= nil then
        name, value = setting.old, found[setting.old]
      else
        value = setting.default
      end
    end
    if type(value) ~= type(setting.default) then
      error("Config error: '" .. name .. "' must be a " .. type(setting.default), 0)
    end
    config[setting.key] = value
  end
  if config.language ~= "en" and config.language ~= "de" then
    error("Config error: language must be \"en\" or \"de\"", 0)
  end
  if not outdated then return config end

  local number = 1
  while fs.exists("miner_config.old" .. number .. ".lua") do number = number + 1 end
  local backup = "miner_config.old" .. number .. ".lua"
  writeFile(backup, text)
  writeFile(CONFIG_FILE, renderConfig(config))
  return config, "config_updated", backup
end

local config, configNews, configBackup = loadConfig()

----------------------------------------------------------------------
-- Messages
----------------------------------------------------------------------

local TEXTS = {
  radio_on = {
    en = "Radio: on, this is %s",
    de = "Funk: an, ich bin %s",
  },
  radio_off = {
    en = "Radio: off, no wireless modem",
    de = "Funk: aus, kein Funkmodem",
  },
  radio_no_room = {
    en = "Both sides of the turtle are in use, no room for the modem.",
    de = "Beide Seiten der Turtle sind belegt, kein Platz fuer das Modem.",
  },
  radio_stays_on = {
    en = "Radio stays on. Any key ends the program.",
    de = "Funk bleibt an. Beliebige Taste beendet das Programm.",
  },
  called_back = {
    en = "called back by radio",
    de = "per Funk gerufen",
  },
  ready = {
    en = "Waiting for a start by radio.",
    de = "Warte auf einen Start per Funk.",
  },
  starts = {
    en = "Last starts, newest first:",
    de = "Letzte Starts, neuester zuerst:",
  },
  no_starts = {
    en = "No start remembered yet.",
    de = "Noch kein Start gemerkt.",
  },
  parked = {
    en = "Waiting at the chest. Continue by radio or with: miner resume",
    de = "Warte an der Kiste. Weiter per Funk oder mit: miner resume",
  },
  continuing = {
    en = "Continuing by radio...",
    de = "Mache weiter (per Funk)...",
  },
  at_ready = { en = "Ready to start", de = "Bereit zum Start" },
  at_parked = { en = "Waiting at the chest", de = "Wartet an der Kiste" },
  at_done = { en = "Done, at the chest", de = "Fertig, an der Kiste" },
  at_stopped = { en = "Stopped, at the chest", de = "Beendet, an der Kiste" },
  at_lost = { en = "Lost, needs you", de = "Findet nicht heim" },
  at_error = { en = "Program error", de = "Programmfehler" },
  at_home = { en = "Driving to the chest", de = "Faehrt zur Kiste" },
  at_called = { en = "Called, coming soon", de = "Gerufen, kommt gleich" },
  at_chest = { en = "Loading at the chest", de = "Laedt an der Kiste" },
  at_out = { en = "Driving to work", de = "Faehrt zur Arbeit" },
  at_shaft = { en = "Digging the shaft", de = "Graebt den Schacht" },
  at_main = { en = "Main tunnel %d/%d", de = "Haupttunnel %d/%d" },
  at_left = { en = "Left tunnel %d/%d at %d/%d", de = "Links %d/%d bei %d/%d" },
  at_right = { en = "Right tunnel %d/%d at %d/%d", de = "Rechts %d/%d bei %d/%d" },
  needs_stone = { en = "out of stone", de = "Stein ist alle" },
  wait_stone = {
    en = "No stone left to close off water or lava. Please put cobblestone into the chest.",
    de = "Kein Stein mehr zum Abdichten. Bitte Cobblestone in die Kiste legen.",
  },
  liquid_found = {
    en = "Water or lava, sealing...",
    de = "Wasser oder Lava, dichte ab...",
  },
  shaft_start = {
    en = "Shaft: %d blocks down",
    de = "Schacht: %d Bloecke nach unten",
  },
  shaft_blocked = {
    en = "Shaft ends after %d blocks: %s",
    de = "Schacht endet nach %d Bloecken: %s",
  },
  no_lid = {
    en = "No block to close the hole at the top.",
    de = "Kein Block, um das Loch oben zu schliessen.",
  },
  depth_too_small = {
    en = "depth must be 0 or at least %d",
    de = "depth muss 0 oder mindestens %d sein",
  },
  bad_direction = {
    en = "Unknown direction '%s'. Use north, east, south, west, away, right, left or back.",
    de = "Unbekannte Richtung '%s'. Moeglich: north, east, south, west, away, right, left, back.",
  },
  wait_chunk = {
    en = "Waiting for the area ahead to load...",
    de = "Warte, bis das Gebiet geladen ist...",
  },
  no_autostart = {
    en = "Note: startup is a file, no automatic resume.",
    de = "Hinweis: startup ist eine Datei, kein automatisches Fortsetzen.",
  },
  resuming = {
    en = "miner %s: resuming, first back to the chest",
    de = "miner %s: mache weiter, erst zurueck zur Kiste",
  },
  nothing_to_resume = {
    en = "There is no job to resume.",
    de = "Es gibt keinen Auftrag zum Fortsetzen.",
  },
  lost = {
    en = "I cannot find a clear way home. Place me beside the chest and run: miner resume",
    de = "Ich finde keinen freien Weg zurueck. Stell mich neben die Kiste und starte: miner resume",
  },
  no_fuel_here = {
    en = "No fuel. Please put charcoal or coal into the turtle.",
    de = "Kein Treibstoff. Bitte Holzkohle oder Kohle in die Turtle legen.",
  },
  resume_hint = {
    en = "Continue later with: miner resume",
    de = "Spaeter fortsetzen mit: miner resume",
  },
  config_created = {
    en = "%s was created.",
    de = "%s wurde angelegt.",
  },
  config_updated = {
    en = "Config updated, old file: %s",
    de = "Config aktualisiert, alte Datei: %s",
  },
  no_fuel = {
    en = "no fuel",
    de = "kein Treibstoff",
  },
  no_torches = {
    en = "no torches",
    de = "keine Fackeln",
  },
  protected = {
    en = "protected (%s)",
    de = "geschuetzt (%s)",
  },
  blocked = {
    en = "blocked, %s",
    de = "blockiert, %s",
  },
  someone_in_way = {
    en = "Someone is in the way, waiting...",
    de = "Jemand steht im Weg, warte...",
  },
  no_chest = {
    en = "no chest",
    de = "keine Kiste",
  },
  sorting_failed = {
    en = "sorting: %s",
    de = "Umsortieren: %s",
  },
  taking_failed = {
    en = "could not take items",
    de = "Entnahme nicht moeglich",
  },
  failed = {
    en = "[FAILED] ",
    de = "[FEHLER] ",
  },
  test_title = {
    en = "miner %s self test",
    de = "miner %s Selbsttest",
  },
  test_chest = {
    en = "Find chest",
    de = "Kiste suchen",
  },
  place_beside_chest = {
    en = "Place the turtle directly beside the chest.",
    de = "Stell die Turtle direkt neben die Kiste.",
  },
  test_fuel = {
    en = "Fuel: %s",
    de = "Treibstoff: %s",
  },
  add_fuel = {
    en = "Put charcoal or coal into the chest.",
    de = "Leg Holzkohle oder Kohle in die Kiste.",
  },
  test_torches = {
    en = "Torches: %d",
    de = "Fackeln: %d",
  },
  test_forward = {
    en = "3 blocks forward",
    de = "3 Felder vor",
  },
  test_dropped = {
    en = "Thrown away: %d",
    de = "Weggeworfen: %d",
  },
  test_torch_placed = {
    en = "Torch placed",
    de = "Fackel gesetzt",
  },
  test_back = {
    en = "Back at the chest",
    de = "Zurueck an der Kiste",
  },
  test_unloaded = {
    en = "Everything unloaded",
    de = "Alles ausgeladen",
  },
  path_blocked = {
    en = "Path blocked (%s), waiting...",
    de = "Weg versperrt (%s), warte...",
  },
  wait_chest = {
    en = "No chest found, waiting...",
    de = "Keine Kiste gefunden, warte...",
  },
  wait_full = {
    en = "The chest is full. Please empty it.",
    de = "Kiste ist voll. Bitte leeren.",
  },
  wait_fuel = {
    en = "Not enough fuel. Please put charcoal or coal into the chest.",
    de = "Zu wenig Treibstoff. Bitte Holzkohle oder Kohle in die Kiste legen.",
  },
  wait_torches = {
    en = "No torches left. Please put some into the chest.",
    de = "Keine Fackeln mehr. Bitte welche in die Kiste legen.",
  },
  to_chest = {
    en = "To the chest: %s",
    de = "Zur Kiste: %s",
  },
  stopped = {
    en = "stopped",
    de = "Abbruch",
  },
  inventory_full = {
    en = "inventory full",
    de = "Inventar voll",
  },
  fuel_low = {
    en = "fuel low",
    de = "Treibstoff knapp",
  },
  torch_impossible = {
    en = "Could not place a torch at %d/%d",
    de = "Keine Fackel moeglich bei %d/%d",
  },
  side_ends = {
    en = "Side tunnel ends after %d: %s",
    de = "Seitengang endet nach %d: %s",
  },
  main_ends = {
    en = "Main tunnel ends after %d: %s",
    de = "Haupttunnel endet nach %d: %s",
  },
  blocked_above = {
    en = "blocked above",
    de = "oben versperrt",
  },
  side_progress = {
    en = "Side tunnels at %d of %d",
    de = "Seitengaenge bei %d von %d",
  },
  stopping = {
    en = "Stopping, driving to the chest...",
    de = "Abbruch, fahre zur Kiste...",
  },
  whole_number = {
    en = "%s must be a whole number of at least %d",
    de = "%s muss eine ganze Zahl ab %d sein",
  },
  start_main = {
    en = "miner %s: tunnel %d long, %d high",
    de = "miner %s: Tunnel %d lang, %d hoch",
  },
  start_side = {
    en = "Side tunnels %d long, %d high",
    de = "Seitengaenge %d lang, %d hoch",
  },
  press_q = {
    en = "Q = stop and drive to the chest",
    de = "Q = abbrechen und zur Kiste fahren",
  },
  no_chest_found = {
    en = "No chest found. Place the turtle directly beside the chest.",
    de = "Keine Kiste gefunden. Stell die Turtle direkt neben die Kiste.",
  },
  rest_stays = {
    en = "The chest is full, the rest stays in the turtle.",
    de = "Kiste ist voll, der Rest bleibt in der Turtle.",
  },
  done = {
    en = "Done. Ores: %d, torches: %d, fuel: %s",
    de = "Fertig. Erze: %d, Fackeln: %d, Treibstoff: %s",
  },
  help = {
    en = "miner start      mine with the config sizes\nminer start 6 4  main tunnel 6, sides 4\nminer start 6 4 30 east  also 30 down, to the east\nminer resume     continue a stopped job\nminer last       show the last starts\nminer test       self test at the chest\nSettings: edit %s",
    de = "miner start      Mining laut Config\nminer start 6 4  Haupttunnel 6, Seiten 4\nminer start 6 4 30 east  dazu 30 tief, nach Osten\nminer resume     Auftrag fortsetzen\nminer last       letzte Starts zeigen\nminer test       Selbsttest an der Kiste\nEinstellungen: edit %s",
  },
}

local function t(key, ...)
  local text = TEXTS[key][config.language]
  return select("#", ...) > 0 and text:format(...) or text
end

local function say(key, ...)
  print(t(key, ...))
end

local NO_FUEL = t("no_fuel")
local NO_TORCHES = t("no_torches")

if configNews then say(configNews, configBackup or CONFIG_FILE) end

----------------------------------------------------------------------
-- Block and item lists
----------------------------------------------------------------------

-- Checks an item or block (name and tags) against a list from the config.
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

-- Always applies, whatever the config says. These are blocks with content or a
-- function that CC: Tweaked does not see as a peripheral.
local ALWAYS_PROTECTED = {
  "#c:chests", "#c:barrels", "#c:shulker_boxes", "#c:budding_blocks",
  "minecraft:budding_amethyst", "minecraft:spawner", "minecraft:trial_spawner",
  "minecraft:vault", "minecraft:enchanting_table", "minecraft:beacon",
  "#minecraft:beds", "#minecraft:all_signs", "#minecraft:banners", "#minecraft:beehives",
  "computercraft:*",
  "*cable*", "*pipe*", "*conduit*", "*_duct", "*_tube", "*conveyor*",
  "*transporter*", "*_conductor", "create:*shaft*", "create:*cogwheel*",
}
local LIQUIDS = { "minecraft:lava", "minecraft:water", "minecraft:bubble_column" }
local FALLING = {
  "minecraft:gravel", "minecraft:sand", "minecraft:red_sand", "minecraft:suspicious_*",
  "#c:gravels", "#c:sands", "*concrete_powder",
}
local PERIPHERAL_SIDE = { forward = "front", up = "top", down = "bottom" }

-- "side" is the direction of the block. Everything with an inventory, tank or
-- energy storage shows up there as a peripheral.
local function isProtected(block, side)
  return peripheral.isPresent(PERIPHERAL_SIDE[side])
    or matches(block, ALWAYS_PROTECTED)
    or matches(block, config.never_mine)
end

local function isOre(block, side)
  return matches(block, config.ores) and not isProtected(block, side)
end

local function isTrash(item)
  if item.tags and item.tags["c:ores"] then return false end
  return matches(item, config.trash) and not matches(item, config.keep)
end

----------------------------------------------------------------------
-- Position and movement
----------------------------------------------------------------------
-- The main tunnel starts at x=0, z=0 with its floor on y=0 and runs in direction 0
-- (+z). Direction 1 is right (+x), 2 is back (-z), 3 is left (-x). The turtle
-- parks beside the chest at x=0, y=depth, z=0, with a shaft in between.

local pos = { x = 0, y = 0, z = 0, dir = 0 }
local DX = { [0] = 0, 1, 0, -1 }
local DZ = { [0] = 1, 0, -1, 0 }


local job                    -- sizes and progress of the current job
local trail = {}             -- way from the tunnel into the current vein
local saving = false         -- true while a job runs that can be resumed
local airOnly = false        -- true: move only through free blocks, dig nothing
local currentVein            -- after a restart: the vein the turtle was in
local otherGuesses = {}      -- after a restart: other possible positions and trails

-- Height of the parking position and direction of the chest there.
local function homeHeight() return job and job.depth or 0 end
local function chestDirection() return job and job.chestDir or 2 end

local stopRequested = false  -- true: drive to the chest and stop working
local quitRequested = false  -- true: Q was pressed, the program ends there
local phase                  -- "ready", "parked", "done", "stopped", "lost", "error", nil = working
local trip                   -- "home", "chest" or "out" while not digging
local problem                -- what the turtle is waiting for right now

local function copyPosition(p)
  return { x = p.x, y = p.y, z = p.z, dir = p.dir }
end

local function copyTrail(list)
  local copy = {}
  for i, p in ipairs(list) do copy[i] = copyPosition(p) end
  return copy
end

-- Writes position and progress to disk. "action" is the turn or move that is
-- about to happen, so a restart in the middle of it can be sorted out.
local lastAction
local function saveState(action)
  lastAction = action
  if not saving then return end
  local text = textutils.serialize({
    pos = pos, trail = trail, job = job, action = action,
    recovering = airOnly, vein = currentVein, others = otherGuesses,
  })
  writeFile(STATE_FILE .. ".new", text)
  fs.delete(STATE_FILE)
  fs.move(STATE_FILE .. ".new", STATE_FILE)
end

local function loadState()
  for _, path in ipairs({ STATE_FILE, STATE_FILE .. ".new" }) do
    if fs.exists(path) then
      local state = textutils.unserialize(readFile(path))
      if type(state) == "table" and state.job then return state end
    end
  end
end

local function deleteState()
  fs.delete(STATE_FILE)
  fs.delete(STATE_FILE .. ".new")
end

local function turn(command, change)
  saveState({ turn = change })
  assert(command())
  pos.dir = (pos.dir + change) % 4
  for _, guess in ipairs(otherGuesses) do guess.pos.dir = (guess.pos.dir + change) % 4 end
  saveState()
end

local function turnRight() turn(turtle.turnRight, 1) end
local function turnLeft() turn(turtle.turnLeft, 3) end

local function face(dir)
  local diff = (dir - pos.dir) % 4
  if diff == 3 then
    turnLeft()
  else
    for _ = 1, diff do turnRight() end
  end
end

local SIDES = {
  forward = { move = turtle.forward, inspect = turtle.inspect, dig = turtle.dig,
    detect = turtle.detect, place = turtle.place },
  up = { move = turtle.up, inspect = turtle.inspectUp, dig = turtle.digUp,
    detect = turtle.detectUp, place = turtle.placeUp },
  down = { move = turtle.down, inspect = turtle.inspectDown, dig = turtle.digDown,
    detect = turtle.detectDown, place = turtle.placeDown },
}

-- The position one step further in the given direction.
local function nextPosition(from, side)
  local p = copyPosition(from)
  if side == "up" then
    p.y = p.y + 1
  elseif side == "down" then
    p.y = p.y - 1
  else
    p.x = p.x + DX[p.dir]
    p.z = p.z + DZ[p.dir]
  end
  return p
end

-- Moves one block and clears the way.
-- Returns true, or false and a reason (NO_FUEL or a readable text).
local function tryMove(side)
  local s = SIDES[side]
  local digFails, waiting = 0, false
  while true do
    local moved, moveErr = s.move()
    if moved then
      pos = nextPosition(pos, side)
      problem = nil
      -- Other guesses follow along, their trail leads back to where they began.
      for _, guess in ipairs(otherGuesses) do
        guess.trail[#guess.trail + 1] = copyPosition(guess.pos)
        guess.pos = nextPosition(guess.pos, side)
      end
      return true
    end
    if turtle.getFuelLevel() == 0 then return false, NO_FUEL end
    -- detect is false for air, water and lava.
    if s.detect() then
      local hasBlock, block = s.inspect()
      if hasBlock and isProtected(block, side) then
        return false, t("protected", block.name)
      end
      -- The lid of the shaft was placed by the turtle itself.
      local isLid = side == "up" and pos.x == 0 and pos.z == 0
        and job and job.lid == pos.y + 1
      if airOnly and not isLid and not (hasBlock and matches(block, FALLING)) then
        return false, t("blocked", block and block.name or "?")
      end
      -- Gravel keeps falling, so dig repeatedly.
      local dug, digErr = s.dig()
      if not dug then
        digFails = digFails + 1
        if digFails >= 3 then return false, t("blocked", tostring(digErr)) end
        sleep(0.2)
      end
    elseif moveErr == "Movement obstructed" then
      -- A player or mob is in the way: wait, never attack.
      if not waiting then
        say("someone_in_way")
        problem = t("someone_in_way")
        waiting = true
      end
      sleep(0.5)
    elseif tostring(moveErr):find("loaded") then
      if not waiting then
        say("wait_chunk")
        problem = t("wait_chunk")
        waiting = true
      end
      sleep(5)
    else
      return false, t("blocked", tostring(moveErr))
    end
  end
end

-- Clears the next block, defined further below.
local clearAhead

-- "free" is set for paths that are already dug, they are not inspected first.
local function move(side, free)
  if not free and not airOnly then clearAhead(side) end
  saveState({ move = side, fuel = turtle.getFuelLevel() })
  local ok, err = tryMove(side)
  saveState()
  return ok, err
end

-- Drives to a position: height first, then x, then z.
local function goTo(x, y, z)
  while pos.y ~= y do
    local ok, err = move(pos.y < y and "up" or "down", true)
    if not ok then return false, err end
  end
  if pos.x ~= x then face(pos.x < x and 1 or 3) end
  while pos.x ~= x do
    local ok, err = move("forward", true)
    if not ok then return false, err end
  end
  if pos.z ~= z then face(pos.z < z and 0 or 2) end
  while pos.z ~= z do
    local ok, err = move("forward", true)
    if not ok then return false, err end
  end
  return true
end

----------------------------------------------------------------------
-- Inventory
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

-- Merges partial stacks of the same item.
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

-- Reading tags is slow, so the result is remembered per item.
local trashCache = {}
local function isTrashSlot(slot)
  local item = turtle.getItemDetail(slot)
  if not item then return false end
  if trashCache[item.name] == nil then
    trashCache[item.name] = isTrash(turtle.getItemDetail(slot, true) or item)
  end
  return trashCache[item.name]
end

-- The largest stack of stone is kept to give torches a floor.
local function findStoneStock()
  local best, bestCount = nil, 0
  for slot = 1, 16 do
    local count = turtle.getItemCount(slot)
    if count > bestCount and isTrashSlot(slot) then best, bestCount = slot, count end
  end
  return best
end

-- Stone for closing holes, also if cobblestone is on the keep list.
local function findSealStone()
  return findStoneStock() or findItem("minecraft:cobblestone")
    or findItem("minecraft:cobbled_deepslate")
end

-- The slots with stone to keep: one stack, or two once liquids were found.
local function findStoneSlots()
  local first, keep = findStoneStock(), {}
  if not first then return keep end
  keep[first] = true
  if job and job.liquids then
    local best, bestCount = nil, 0
    for slot = 1, 16 do
      local count = turtle.getItemCount(slot)
      if slot ~= first and count > bestCount and isTrashSlot(slot) then
        best, bestCount = slot, count
      end
    end
    if best then keep[best] = true end
  end
  return keep
end

-- Throws away unwanted stone, but never into an inventory.
-- The stone stock stays unless "everything" is set.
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
  local stock = everything and {} or findStoneSlots()
  for slot = 1, 16 do
    if not stock[slot] and isTrashSlot(slot) then
      local count = turtle.getItemCount(slot)
      turtle.select(slot)
      if drop() then dropped = dropped + count end
    end
  end
  turtle.select(1)
  return dropped
end

----------------------------------------------------------------------
-- Chest (the turtle stands on its start position for this)
----------------------------------------------------------------------

-- Looks for the chest on all sides, which also defines the directions.
-- Returns the number of right turns it took, or false.
local function findChest()
  for turns = 0, 3 do
    if peripheral.hasType("front", "inventory") then
      pos = { x = 0, y = homeHeight(), z = 0, dir = chestDirection() }
      return turns
    end
    turnRight()
  end
  return false
end

-- turtle.suck always takes the first used slot of the chest, so this moves
-- the wanted stack to the front. If the chest is full, the turtle holds the
-- first stack itself for a moment (returned: its slot).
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

-- Takes up to "amount" of an item from the chest.
local function takeFromChest(name, amount)
  face(chestDirection())
  local before = countItem(name)
  local chest = peripheral.wrap("front")
  if not chest or not chest.list then return 0, t("no_chest") end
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
        return countItem(name) - before, t("sorting_failed", tostring(result))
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
      return countItem(name) - before, t("taking_failed")
    end
  end
  return countItem(name) - before
end

-- Puts everything into the chest, optionally except torches and stone stock.
-- Returns false if something did not fit.
local function unload(keepSupplies)
  face(chestDirection())
  local stock = keepSupplies and findStoneSlots() or {}
  local complete = true
  for slot = 1, 16 do
    local item = turtle.getItemDetail(slot)
    if item and not stock[slot] and not (keepSupplies and matches(item, config.torches)) then
      turtle.select(slot)
      turtle.drop()
      if turtle.getItemCount(slot) > 0 then complete = false end
    end
  end
  turtle.select(1)
  return complete
end

-- Refuels up to "target", from the inventory first, then from the chest,
-- following the order in the config (charcoal first).
local function refuel(target)
  local limit = turtle.getFuelLimit()
  if limit == "unlimited" then return true end
  target = math.min(target, limit)
  local reason
  for _, name in ipairs(config.fuels) do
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

-- Refuels only with what the turtle carries.
local function refuelFromInventory(target)
  for _, name in ipairs(config.fuels) do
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
  for _, name in ipairs(config.torches) do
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
  for _, name in ipairs(config.torches) do
    local slot = findItem(name)
    if slot then
      turtle.select(slot)
      return place()
    end
  end
  return false, NO_TORCHES
end

----------------------------------------------------------------------
-- Self test: 3 blocks forward, place a torch, return, unload
----------------------------------------------------------------------

local function report(ok, text)
  if term.isColor() then term.setTextColor(ok and colors.lime or colors.red) end
  write(ok and "[OK] " or t("failed"))
  term.setTextColor(colors.white)
  print(text)
  return ok
end

local function selfTest()
  say("test_title", VERSION)
  if not report(findChest(), t("test_chest")) then
    say("place_beside_chest")
    return
  end

  local fuelOk, fuelErr = refuel(160)
  report(fuelOk, t("test_fuel", tostring(turtle.getFuelLevel()))
    .. (fuelErr and (" (" .. fuelErr .. ")") or ""))
  if not fuelOk then
    say("add_fuel")
    return
  end

  local torches, torchErr = takeTorches(4)
  report(torches > 0, t("test_torches", torches) .. (torchErr and (" (" .. torchErr .. ")") or ""))

  local out, outErr = goTo(0, 0, 3)
  report(out, t("test_forward") .. (outErr and (": " .. outErr) or ""))
  if out then
    say("test_dropped", dropTrash(true))
    if torches > 0 then
      goTo(0, 0, 2)
      face(0)
      report(placeTorch(turtle.place), t("test_torch_placed"))
    end
  end

  local back, backErr = goTo(0, 0, 0)
  if not report(back, t("test_back") .. (backErr and (": " .. backErr) or "")) then
    return
  end
  report(unload(), t("test_unloaded"))
end

----------------------------------------------------------------------
-- Mining
----------------------------------------------------------------------
-- Digging starts from y=1, torches stand below on y=0. Longer trips use
-- job.flight, normally y=2, which is above the player's head.

local STOP = {}              -- error value for a clean stop

-- Like goTo, but waits instead of giving up. Only for paths already dug.
local function travel(x, y, z)
  while true do
    local ok, err = goTo(x, y, z)
    if ok then return true end
    if err == NO_FUEL then refuelFromInventory(800) end
    if turtle.getFuelLevel() == 0 or err ~= NO_FUEL then
      say("path_blocked", err)
      problem = t("path_blocked", err)
      sleep(5)
    end
  end
end

local function distanceHome()
  return #trail + math.abs(pos.x) + math.abs(pos.z) + math.abs(pos.y - 1) + 8 + homeHeight()
end

-- Estimated fuel for the rest of the job, with some reserve.
local function estimateFuel()
  local mainLeft = job.length - job.done
  local sidesLeft = 2 * (math.floor(job.length / job.spacing) - math.floor(job.done / job.spacing))
  local main = mainLeft * (2 * job.height - 1)
  local sides = sidesLeft * job.sideLength * (2 * job.sideHeight + 1)
  return math.ceil((main + sides) * 1.2) + 6 * (job.length + homeHeight()) + 300
end

-- Repeats "check" until it succeeds. Gives up when the turtle has to stop.
local function waitFor(message, check)
  local shown = false
  while not check() do
    if stopRequested then problem = nil return end
    if not shown then print(message) shown = true end
    problem = message
    sleep(5)
  end
  problem = nil
end

-- Unloads, refuels and fetches torches. "distance" is the way to the work.
local function serviceAtChest(distance)
  trip = "chest"
  face(chestDirection())
  waitFor(t("wait_chest"), function()
    return peripheral.hasType("front", "inventory")
  end)
  waitFor(t("wait_full"), function() return unload(true) end)
  if not findSealStone() then takeFromChest("minecraft:cobblestone", 64) end
  if job.needsStone then
    waitFor(t("wait_stone"), function()
      for _, name in ipairs({ "minecraft:cobblestone", "minecraft:cobbled_deepslate" }) do
        if countItem(name) < 128 then takeFromChest(name, 128 - countItem(name)) end
        if findSealStone() then return true end
      end
      return false
    end)
    job.needsStone = nil
  end
  local minimum = 2 * distance + 200
  waitFor(t("wait_fuel"), function()
    refuel(math.max(config.min_fuel, estimateFuel(), minimum))
    local level = turtle.getFuelLevel()
    return level == "unlimited" or level >= minimum
  end)
  if config.torch_spacing > 0 then
    waitFor(t("wait_torches"), function()
      return takeTorches(config.torch_count) > 0
    end)
  end
  compact()
  turtle.select(1)
end

-- The column before this one on the way to the start. Its flight height is
-- known to be clear, unlike in the column being dug right now.
local function previousColumn(x, z)
  if x ~= 0 then return x - (x > 0 and 1 or -1), z end
  return 0, math.max(z - 1, 0)
end

-- Drives up the shaft and closes leaks in its walls, defined further below.
local climbShaft

-- Drives home with the given function (travel or goTo). The trail shrinks on the
-- way, so it always matches the real position. Returns false if "go" fails.
local function goHome(go)
  go = go or travel
  trip = "home"
  while #trail > 0 do
    local p = trail[#trail]
    if not go(p.x, p.y, p.z) then return false end
    trail[#trail] = nil
  end
  if pos.x ~= 0 or pos.z ~= 0 then
    if not go(pos.x, 1, pos.z) then return false end
    local px, pz = previousColumn(pos.x, pos.z)
    if not go(px, 1, pz) then return false end
    if (px ~= 0 or pz ~= 0) and not go(0, job.flight, pz) then return false end
    if pz ~= 0 and not go(0, job.flight, 0) then return false end
  end
  if go == travel then climbShaft() end
  return go(0, homeHeight(), 0)
end

-- A block to close the shaft with: cobblestone, other stone or dirt.
local function findLid()
  return findItem("minecraft:cobblestone") or findSealStone() or findItem("minecraft:dirt")
end

-- Leaves the parking position. With a shaft, the turtle closes the hole above it
-- as soon as it is through and has a block for that.
local function leaveHome()
  if homeHeight() == 0 then return end
  travel(0, homeHeight() - 1, 0)
  while pos.y > job.height do
    travel(0, pos.y - 1, 0)
    local slot = findLid()
    if slot then
      job.lid = pos.y + 1
      saveState()
      turtle.select(slot)
      turtle.placeUp()
      turtle.select(1)
      return
    end
  end
  say("no_lid")
end

-- Closes the hole below the parked turtle, for when it is picked up.
local function closeShaft()
  if homeHeight() == 0 or turtle.detectDown() then return end
  if not findLid() then takeFromChest("minecraft:cobblestone", 1) end
  local slot = findLid()
  if slot then
    turtle.select(slot)
    turtle.placeDown()
    turtle.select(1)
  else
    say("no_lid")
  end
end

-- Drives from the chest into column (x, z), arriving on y=1. In the column of the
-- shaft another height can be given.
local function goToColumn(x, z, y)
  trip = "out"
  leaveHome()
  if x == 0 and z == 0 then return travel(0, y or 1, 0) end
  local px, pz = previousColumn(x, z)
  if px ~= 0 or pz ~= 0 then
    travel(0, job.flight, 0)
    travel(0, job.flight, pz)
    travel(px, job.flight, pz)
  end
  travel(px, 1, pz)
  travel(x, 1, z)
end

-- Remembers the place in a vein, so the turtle can return there.
local function rememberVein()
  if #trail > 0 then job.vein = { way = copyTrail(trail), back = copyPosition(pos) } end
end

-- Drives from the start back to the remembered place in the vein.
local function returnToVein()
  local way, back = job.vein.way, job.vein.back
  goToColumn(way[1].x, way[1].z, way[1].y)
  for _, p in ipairs(way) do
    travel(p.x, p.y, p.z)
    trail[#trail + 1] = copyPosition(p)
  end
  travel(back.x, back.y, back.z)
  face(back.dir)
  job.vein = nil
end

-- Interrupts the work for a trip to the chest and returns to the same spot.
local function serviceTrip(reason)
  say("to_chest", reason)
  local back = copyPosition(pos)
  local distance = distanceHome()
  dropTrash()
  rememberVein()
  goHome()
  if stopRequested then error(STOP, 0) end
  serviceAtChest(distance)
  if stopRequested then error(STOP, 0) end
  if job.vein then return returnToVein() end
  goToColumn(back.x, back.z, back.y)
  travel(back.x, back.y, back.z)
  face(back.dir)
end

-- Called on every block.
local function checkpoint()
  trip = nil
  if stopRequested then serviceTrip(t(quitRequested and "stopped" or "called_back")) end
  if emptySlots() <= 1 then
    dropTrash()
    if emptySlots() <= 1 then serviceTrip(t("inventory_full")) end
  end
  local level = turtle.getFuelLevel()
  if level ~= "unlimited" and level <= distanceHome() + 60 then
    -- Coal found on the way is often enough to save the trip.
    if not refuelFromInventory(distanceHome() + 700) then serviceTrip(t("fuel_low")) end
  end
end

-- Closes lava or water in front of the turtle with a stone. Fetches stone from
-- the chest if there is none left.
local wet = false            -- true if liquid was found in the current column
local function seal(side)
  if not config.seal_liquids then return end
  if not wet then say("liquid_found") end
  wet = true
  job.liquids = true
  if not findSealStone() then
    job.needsStone = true
    serviceTrip(t("needs_stone"))
  end
  for _ = 1, 3 do
    turtle.select(findSealStone() or 1)
    local placed = SIDES[side].place()
    turtle.select(1)
    if placed then return end
    sleep(0.5)
  end
end

-- Clears the block the turtle is about to enter. A turtle takes up a water source
-- it enters and leaves it behind again, so the source is replaced with a stone
-- first, which is then dug.
function clearAhead(side)
  local s = SIDES[side]
  local hasBlock, block = s.inspect()
  if hasBlock and matches(block, LIQUIDS) then
    if not config.seal_liquids then return end
    seal(side)
    hasBlock, block = s.inspect()
  end
  if hasBlock and not matches(block, LIQUIDS) and not isProtected(block, side) then s.dig() end
end

-- Looks in one direction and clears an ore vein there completely.
-- Returns the block that was there.
local vein = 0
local lookAround
local function followOre(side)
  local hasBlock, block = SIDES[side].inspect()
  if not hasBlock then return end
  if matches(block, LIQUIDS) then seal(side) end
  if vein >= config.vein_limit or not isOre(block, side) then return block end
  local from = copyPosition(pos)
  trail[#trail + 1] = from
  if move(side) then
    vein = vein + 1
    job.ores = job.ores + 1
    checkpoint()
    lookAround(side == "forward")
    travel(from.x, from.y, from.z)
  end
  trail[#trail] = nil
  face(from.dir)
  return block
end

-- Follows ore in all directions. Behind the turtle is usually the block it came
-- from, skipping it saves a turn.
function lookAround(skipBack)
  followOre("up")
  followOre("down")
  local dir = pos.dir
  for _, change in ipairs(skipBack and { 0, 1, 3 } or { 0, 1, 2, 3 }) do
    face((dir + change) % 4)
    followOre("forward")
  end
end

local function probe(side)
  vein = 0
  return followOre(side)
end

-- After a restart: finishes the vein the turtle was in, on the whole way out.
local function finishVein()
  returnToVein()
  vein = 0
  while #trail > 0 do
    lookAround(false)
    local p = trail[#trail]
    travel(p.x, p.y, p.z)
    trail[#trail] = nil
  end
  goHome()
end

-- Clears gravel and sand above the tunnel, otherwise it would fall in later.
local function clearCeiling()
  local block = probe("up")
  for _ = 1, 64 do
    if not block or not matches(block, FALLING) or isProtected(block, "up") then return end
    turtle.digUp()
    sleep(0.5)
    block = probe("up")
  end
end

local function probeWall(dir)
  if config.check_walls then
    face(dir)
    probe("forward")
  end
end

-- Makes sure there is a block below the turtle, for example after mining ore in
-- the floor or in a cave. Without a floor a torch sticks to the block in front
-- and drops as soon as the tunnel goes on.
local floorReady = false
local function ensureFloor()
  floorReady = turtle.detectDown()
  local stone = not floorReady and findStoneStock()
  if stone then
    turtle.select(stone)
    floorReady = turtle.placeDown()
    turtle.select(1)
  end
end

-- Goes through a column with liquids again. On every block the walls and the front
-- are closed before the turtle moves on, so nothing can flow back in.
local function drainColumn(dir, height)
  local function closeSides()
    for _, change in ipairs({ 3, 0, 1 }) do
      face((dir + change) % 4)
      probe("forward")
    end
  end
  checkpoint()
  closeSides()
  if move("down") then
    probe("down")
    closeSides()
    move("up")
  end
  while pos.y < height - 1 and move("up") do
    checkpoint()
    closeSides()
  end
  probe("up")
  travel(pos.x, 1, pos.z)
  wet = false
  job.washed = true
end

-- Digs the column in which the turtle stands on y=1 and checks the walls.
-- "withTorch" prepares the floor for a torch.
-- Returns false if the flight height is blocked there.
local function digColumn(dir, height, withTorch)
  floorReady = false
  local left, right = (dir + 3) % 4, (dir + 1) % 4
  checkpoint()
  probeWall(left)
  if move("down") then
    checkpoint()
    probe("down")
    probeWall(left)
    probeWall(right)
    if withTorch then ensureFloor() end
    travel(pos.x, 1, pos.z)
  end
  probeWall(right)
  while pos.y < height - 1 and move("up") do
    checkpoint()
    probeWall(right)
  end
  local top = pos.y
  if top == height - 1 then clearCeiling() end
  while pos.y > 1 do
    probeWall(left)
    travel(pos.x, pos.y - 1, pos.z)
  end
  if wet then drainColumn(dir, height) end
  face(dir)
  return top >= job.flight
end

-- Checks the wall at the end of a tunnel over its full height.
local function checkEndWall(dir, height)
  if not config.check_walls then return end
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

-- Places a torch below the turtle (which is on y=1), if there is none yet.
local function torchBelow()
  -- Water that was cut off needs a moment to drain.
  for _ = 1, 20 do
    local hasBlock, block = turtle.inspectDown()
    if not hasBlock then break end
    if not matches(block, LIQUIDS) then return end
    sleep(0.5)
  end
  if not floorReady and move("down") then
    -- There was no stone yet when the column was dug.
    ensureFloor()
    travel(pos.x, 1, pos.z)
  end
  local placed, err = false, nil
  if floorReady then
    placed, err = placeTorch(turtle.placeDown)
    if not placed and err == NO_TORCHES then
      serviceTrip(NO_TORCHES)
      placed = placeTorch(turtle.placeDown)
    end
  end
  turtle.select(1)
  if placed then
    job.torches = job.torches + 1
  else
    say("torch_impossible", pos.x, pos.z)
  end
end

local function torchDue(distance)
  return distance > 0 and config.torch_spacing > 0 and distance % config.torch_spacing == 0
end

-- Water may have washed away the last torch of the main tunnel: checks it, seen
-- from block z.
local function checkMainTorch(z)
  if not job.washed or config.torch_spacing == 0 then return end
  local last = z - z % config.torch_spacing
  if last > 0 and z - last <= 8 then
    travel(0, job.flight, z)
    travel(0, job.flight, last)
    travel(0, 1, last)
    floorReady = false
    torchBelow()
    travel(0, job.flight, last)
    travel(0, job.flight, z)
  end
end

-- Digs the side tunnel from block job.i on, the turtle stands right before it.
local function digSideTunnel(dir)
  local z, step = pos.z, DX[dir]
  local reached = job.i - 1
  travel(pos.x, 1, z)
  face(dir)
  for i = job.i, job.sideLength do
    job.i = i
    local ok, err = move("forward")
    if not ok then
      say("side_ends", i - 1, err)
      break
    end
    if not digColumn(dir, job.sideHeight, torchDue(i)) then
      say("side_ends", i, t("blocked_above"))
      travel((i - 1) * step, 1, z)
      reached = 0
      break
    end
    reached = i
    -- The last torch waits until the wall behind it is checked.
    if torchDue(i) and i < job.sideLength then torchBelow() end
    job.i = i + 1
  end
  if reached > 0 then
    face(dir)
    checkEndWall(dir, job.sideHeight)
    if torchDue(reached) then
      travel(pos.x, 1, z)
      torchBelow()
    end
  end
  travel(pos.x, job.flight, z)
  if job.washed and config.torch_spacing > 0 then
    -- Replace torches that were washed away.
    for i = reached - 1, 1, -1 do
      if torchDue(i) then
        travel(i * step, job.flight, z)
        travel(i * step, 1, z)
        floorReady = false
        torchBelow()
        travel(i * step, job.flight, z)
      end
    end
  end
  travel(0, job.flight, z)
  checkMainTorch(z)
  job.washed = nil
end

-- Digs block z of the main tunnel. Returns false if the tunnel ends here.
local function digMainColumn(z)
  if z > 0 then
    travel(0, 1, z - 1)
    face(0)
    local ok, err = move("forward")
    if not ok then
      say("main_ends", z - 1, err)
      return false
    end
  end
  if not digColumn(0, job.height, torchDue(z)) then
    say("main_ends", z, t("blocked_above"))
    return false
  end
  if z == 0 and homeHeight() > 0 then
    -- Below the shaft there is a wall behind the start as well.
    checkEndWall(2, job.height)
    travel(0, 1, z)
  end
  if z == job.length then
    checkEndWall(0, job.height)
    travel(0, 1, z)
  end
  if torchDue(z) then torchBelow() end
  return true
end

local function liquidAbove()
  local hasBlock, block = turtle.inspectUp()
  return hasBlock and matches(block, LIQUIDS)
end

-- Closes lava and water in the walls around the turtle, without looking for ore.
-- On the way home it must not start another trip to fetch stone.
local function closeLeaks(goingHome)
  for _ = 1, 4 do
    local hasBlock, block = turtle.inspect()
    if hasBlock and matches(block, LIQUIDS) and (not goingHome or findSealStone()) then
      seal("forward")
    end
    turnRight()
  end
end

-- The walls of the shaft are not searched, that takes too long. A leak shows as
-- liquid running down behind the turtle. It goes back up through the wet blocks,
-- closes their walls and returns.
local function drainShaft()
  if not config.seal_liquids or not liquidAbove() then return end
  local y, before = pos.y, wet
  while pos.y < homeHeight() - 2 and liquidAbove() and move("up") do closeLeaks() end
  while pos.y > y do
    if not move("down") then travel(0, pos.y - 1, 0) end
  end
  wet = before
end

-- Lava is slower than the turtle, so it is found on a later way home.
function climbShaft()
  if not config.seal_liquids then return end
  local before = wet
  while pos.y < homeHeight() - 2 do
    if liquidAbove() and findSealStone() and move("up") then
      closeLeaks(true)
    else
      travel(0, pos.y + 1, 0)
    end
  end
  wet = before
end

-- Digs the shaft down to the main tunnel. Everything above job.shaftY is already
-- done. Returns false if the way down is blocked.
local function digShaft()
  goToColumn(0, 0, job.shaftY)
  while pos.y >= job.height do
    job.shaftY = pos.y
    checkpoint()
    drainShaft()
    local ok, err = move("down")
    if not ok then
      say("shaft_blocked", homeHeight() - pos.y, err)
      return false
    end
  end
  while pos.y > 1 do
    local ok, err = move("down")
    if not ok then
      say("shaft_blocked", homeHeight() - pos.y, err)
      return false
    end
  end
  return true
end

-- Works from job.z, job.stage and job.i on. The turtle starts at the chest.
local function mine()
  serviceAtChest(job.z + job.i + (job.vein and #job.vein.way or 0) + 8 + homeHeight())
  if stopRequested then error(STOP, 0) end
  if job.vein then finishVein() end

  if job.z <= job.length then
    if job.stage == "shaft" then
      say("shaft_start", homeHeight())
      if digShaft() then
        job.stage = "column"
      else
        job.z = job.length + 1
      end
    elseif job.stage == "column" then
      goToColumn(0, math.max(job.z - 1, 0))
    else
      goToColumn((job.i - 1) * (job.stage == "left" and -1 or 1), job.z)
    end
  end
  -- Block 0 is the start position, the first pair of side tunnels is there.
  while job.z <= job.length do
    if job.stage == "column" then
      if not digMainColumn(job.z) then break end
      job.stage, job.i = "left", 1
    end
    if job.z % job.spacing == 0 and job.sideLength > 0 then
      if job.stage == "left" then
        say("side_progress", job.z, job.length)
        digSideTunnel(3)
        job.stage, job.i = "right", 1
      end
      digSideTunnel(1)
    end
    checkMainTorch(job.z)
    job.washed = nil
    job.done = job.z
    job.z, job.stage, job.i = job.z + 1, "column", 1
  end
  job.z, job.i = job.length + 1, 1
  -- One stack of stone goes into the chest as a supply for the next job.
  job.liquids = nil
  dropTrash()
  goHome()
end

----------------------------------------------------------------------
-- Resume after a restart
----------------------------------------------------------------------

-- "mode" is what the turtle does after a restart: "resume auto" or "standby".
local function enableAutostart(mode)
  if fs.exists("startup") and not fs.isDir("startup") then
    say("no_autostart")
    return
  end
  fs.makeDir("startup")
  writeFile(STARTUP_FILE, ("shell.run(%q, %s)\n"):format("/" .. shell.getRunningProgram(),
    mode == "standby" and '"standby"' or '"resume", "auto"'))
end

local function disableAutostart()
  fs.delete(STARTUP_FILE)
end

-- All possible positions after the interrupted action. Turning costs no fuel, so
-- after an interrupted turn both directions are possible.
local function expandGuess(guess, action, result)
  local function add(p)
    local v = guess.vein
    v = v and { way = copyTrail(v.way), back = copyPosition(v.back) }
    result[#result + 1] = { pos = p, trail = copyTrail(guess.trail), vein = v }
  end
  if not action then return add(guess.pos) end
  if action.turn then
    local after = copyPosition(guess.pos)
    after.dir = (after.dir + action.turn) % 4
    add(after)
    return add(copyPosition(guess.pos))
  end
  local fuel = turtle.getFuelLevel()
  local certain = type(fuel) == "number"
  if not certain or fuel == action.fuel - 1 then
    add(nextPosition(guess.pos, action.move))
    -- Keep the way back complete while guesses are being tried.
    if guess.keepTrail then
      local way = result[#result].trail
      way[#way + 1] = copyPosition(guess.pos)
    end
  end
  if not certain or fuel ~= action.fuel - 1 then add(copyPosition(guess.pos)) end
end

-- Finds the chest again. Drives home for every possible position without digging
-- anything, only the right one ends at the chest.
local function recover(state)
  job = state.job
  if job.lost then
    if not findChest() then return false end
    job.lost = nil
    return true
  end
  while turtle.getFuelLevel() == 0 and not refuelFromInventory(400) do
    say("no_fuel_here")
    problem = t("no_fuel_here")
    sleep(10)
  end

  local guesses = {}
  expandGuess({ pos = state.pos, trail = state.trail, vein = state.vein }, state.action, guesses)
  for _, other in ipairs(state.others or {}) do
    other.keepTrail = true
    expandGuess(other, state.action, guesses)
  end
  for _, guess in ipairs(guesses) do
    if not state.recovering and not job.vein and #guess.trail > 0 then
      guess.vein = { way = copyTrail(guess.trail), back = copyPosition(guess.pos) }
    end
  end

  airOnly, saving = true, true
  while #guesses > 0 do
    local guess = table.remove(guesses, 1)
    pos, trail, currentVein, otherGuesses = guess.pos, guess.trail, guess.vein, guesses
    saveState()
    if goHome(goTo) and findChest() then
      job.vein = job.vein or currentVein
      airOnly, currentVein, otherGuesses = false, nil, {}
      return true
    end
  end
  airOnly = false
  job.lost = true
  return false
end

----------------------------------------------------------------------
-- Radio
----------------------------------------------------------------------
local function wholeNumber(value, name, min)
  local n = tonumber(value)
  if not n or n < min or n % 1 ~= 0 then
    error(t("whole_number", name, min), 0)
  end
  return n
end

local DIRECTIONS = {
  north = 0, east = 1, south = 2, west = 3,
  n = 0, e = 1, s = 2, w = 3, nord = 0, ost = 1, sued = 2,
}
-- Seen with the chest behind you. The value is the direction of the chest, seen
-- along the main tunnel.
local FROM_CHEST = {
  auto = 2, away = 2, right = 1, back = 0, left = 3,
  weg = 2, rechts = 1, hinten = 0, links = 3,
}
local FROM_CHEST_NAMES = { [0] = "back", "right", "away", "left" }

-- Checks the sizes and returns a new job, or raises an error with a readable text.
local function newJob(length, sideLength, depth, direction)
  direction = tostring(direction or config.main_direction):lower()
  if not DIRECTIONS[direction] and not FROM_CHEST[direction] then
    error(t("bad_direction", direction), 0)
  end
  local new = {
    length = wholeNumber(length or config.main_length, "main_length", 1),
    height = wholeNumber(config.main_height, "main_height", 2),
    sideLength = wholeNumber(sideLength or config.side_length, "side_length", 0),
    sideHeight = wholeNumber(config.side_height, "side_height", 2),
    spacing = wholeNumber(config.side_spacing, "side_spacing", 2),
    -- "-40" means the same as "40": 40 blocks down.
    depth = wholeNumber(math.abs(tonumber(depth or config.depth) or -0.5), "depth", 0),
    direction = direction,
    -- Progress: block z of the main tunnel, then block i of a side tunnel.
    z = 0, stage = "column", i = 1, done = -1,
    ores = 0, torches = 0,
  }
  new.flight = math.min(2, new.height - 1, new.sideHeight - 1)
  wholeNumber(config.torch_spacing, "torch_spacing", 0)
  local minimum = math.max(new.height, new.sideHeight) + 1
  if new.depth > 0 then
    if new.depth < minimum then error(t("depth_too_small", minimum), 0) end
    new.stage, new.shaftY = "shaft", new.depth - 2
  end
  return new
end

-- The last starts. The direction is stored as seen from the chest, because after a
-- job the turtle no longer looks to where it looked at the start.
local MAX_STARTS = 5
local function loadStarts()
  local starts = fs.exists(STARTS_FILE) and textutils.unserialize(readFile(STARTS_FILE))
  if type(starts) == "table" and starts[1] then return starts end
  -- Jobs from before version 0.9 are only known while they are unfinished.
  local state = loadState()
  if not state then return {} end
  local old = state.job
  return { { length = old.length, side = old.sideLength, depth = old.depth,
    direction = FROM_CHEST_NAMES[old.chestDir] } }
end

local function rememberStart(new)
  local starts = loadStarts()
  local start = { length = new.length, side = new.sideLength, depth = new.depth,
    direction = FROM_CHEST_NAMES[new.chestDir], date = os.date("%d.%m. %H:%M") }
  local newest = starts[1]
  -- The same start again only gets a new date.
  if newest and newest.length == start.length and newest.side == start.side
    and newest.depth == start.depth and newest.direction == start.direction then
    table.remove(starts, 1)
  end
  table.insert(starts, 1, start)
  starts[MAX_STARTS + 1] = nil
  writeFile(STARTS_FILE, textutils.serialize(starts))
end

local function showStarts()
  local starts = loadStarts()
  say(starts[1] and "starts" or "no_starts")
  for _, start in ipairs(starts) do
    if start.date then print(start.date) end
    print(("  miner start %d %d %d %s"):format(start.length, start.side, start.depth, start.direction))
  end
end

-- The turtle sends its status every few seconds and listens for commands from
-- remote.lua. The same protocol is described there.

local PROTOCOL = "miner_radio"
local COMMAND_CHANNEL = 4271   -- remote -> turtle
local STATUS_CHANNEL = 4272    -- turtle -> remote
local STATUS_SECONDS = 2
local MODEMS = { "computercraft:wireless_modem_advanced", "computercraft:wireless_modem_normal" }

local modem
local proposal               -- while waiting: sizes that the menu of the remote shows
local resumable = false      -- while ready: true if there is an unfinished job
local order                  -- received while waiting: { job = ... } or { resume = true }
local lastToken              -- of the last start command, which the remote repeats

local function findModem()
  modem = peripheral.find("modem", function(_, m) return m.isWireless() end)
  if modem then modem.open(COMMAND_CHANNEL) end
  return modem
end

local function radioName()
  return os.getComputerLabel() or ("Turtle " .. os.getComputerID())
end

-- Finds the modem. If there is none yet but one lies in the turtle, it is
-- equipped on the side that does not hold the pickaxe.
local function setUpRadio()
  if not findModem() then
    local slot
    for _, name in ipairs(MODEMS) do slot = slot or findItem(name) end
    if slot then
      turtle.select(slot)
      -- Only one modem in the slot, so that a swapped tool ends up right there.
      local count, empty = turtle.getItemCount(slot), findEmptySlot()
      if count > 1 and empty then turtle.transferTo(empty, count - 1) end
      for _, equip in ipairs({ turtle.equipRight, turtle.equipLeft }) do
        if equip() then
          if turtle.getItemCount(slot) == 0 then break end
          equip()              -- that was the tool, swap it back
        end
      end
      turtle.select(1)
      sleep(0.5)               -- the modem needs a moment to show up
      if not findModem() then say("radio_no_room") end
    end
  end
  if modem then say("radio_on", radioName()) else say("radio_off") end
end

local function activity()
  if phase then return t("at_" .. phase) end
  if trip == "home" then return t("at_home") end
  if stopRequested then return t("at_called") end
  if trip then return t("at_" .. trip) end
  if job.stage == "shaft" then return t("at_shaft") end
  if job.stage == "column" then return t("at_main", math.min(job.z, job.length), job.length) end
  return t("at_" .. job.stage, math.min(job.i, job.sideLength), job.sideLength, job.z, job.length)
end

local function sendStatus()
  if not (job or phase) or not (modem or findModem()) then return end
  local status = {
    protocol = PROTOCOL, kind = "status",
    id = os.getComputerID(), name = radioName(), language = config.language,
    phase = phase or "working", called = job ~= nil and job.parked == true,
    activity = activity(), problem = problem,
    fuel = turtle.getFuelLevel(), ores = job and job.ores or 0,
    proposal = proposal, resumable = resumable, token = lastToken,
  }
  if job and phase ~= "lost" then
    -- Seen from the chest along the main tunnel.
    status.ahead, status.right, status.up = pos.z, pos.x, pos.y - homeHeight()
  end
  -- Fails if the modem was removed. Then the next call looks for one again.
  if not pcall(modem.transmit, STATUS_CHANNEL, COMMAND_CHANNEL, status) then modem = nil end
end

local function handleCommand(message)
  if type(message) ~= "table" or message.protocol ~= PROTOCOL or message.kind ~= "command"
    or message.to ~= os.getComputerID() or not (job or phase) then return end
  if message.command == "home" and not phase and not stopRequested then
    -- job.parked is saved, so the call also holds after a restart.
    job.parked, stopRequested = true, true
    saveState(lastAction)      -- a move or turn may be going on right now
  elseif message.command == "continue" and phase == "ready" and resumable then
    order = { resume = true }
  elseif message.command == "start" and message.token ~= lastToken
    and (phase == "ready" or phase == "done" or phase == "parked") then
    lastToken = message.token
    local ok, result = pcall(newJob, message.length, message.side, message.depth, message.direction)
    if ok then
      order, problem = { job = result }, nil
    else
      problem = result
    end
  elseif message.command == "continue" and job and job.parked and not quitRequested
    and (not phase or phase == "parked") then
    job.parked, stopRequested = nil, false
    saveState(lastAction)
    say("continuing")
  end
  sendStatus()
end

-- Handles keys and radio next to the work. While the turtle only waits (phase is
-- set) it returns on any key, or when the radio told it to go on.
local function listen()
  sendStatus()
  local timer = os.startTimer(STATUS_SECONDS)
  while true do
    local event, p1, _, _, message = os.pullEvent()
    if event == "timer" and p1 == timer then
      sendStatus()
      timer = os.startTimer(STATUS_SECONDS)
    elseif event == "modem_message" then
      handleCommand(message)
      if order or phase == "parked" and not job.parked then return end
    elseif event == "key" and phase then
      if p1 == keys.q then sleep(0.1) end   -- keeps the "q" off the command line
      return
    elseif event == "key" and p1 == keys.q and not quitRequested then
      stopRequested, quitRequested = true, true
      say("stopping")
    end
  end
end

-- Stays reachable by radio while there is no work. Returns on any key, or with
-- "order" set or a parked job that may continue.
local function beacon(newPhase, newProblem)
  phase, trip, problem = newPhase, nil, newProblem
  if not (modem or findModem()) then return end
  local newest = loadStarts()[1]
  proposal = newest or { length = config.main_length, side = config.side_length,
    depth = config.depth, direction = config.main_direction }
  resumable = phase == "ready" and loadState() ~= nil
  say("radio_stays_on")
  listen()
  proposal, resumable = nil, false
end

-- Works until the job is done or the turtle has to stop, then unloads.
-- Returns true if the job is done.
local function work()
  local finished = false
  parallel.waitForAny(function()
    if not stopRequested then
      local ok, err = pcall(mine)
      if not ok and err ~= STOP then
        phase, problem = "error", tostring(err)
        sendStatus()
        error(err, 0)
      end
      finished = ok
    end
    trip = "chest"
    closeShaft()
    if not unload() then say("rest_stays") end
  end, listen)
  saveState()
  return finished
end

-- Runs the job from the chest until it is done or Q is pressed. When called back
-- by radio, the turtle waits at the chest until it is told to continue.
-- Returns "done", or nil if someone ended it. "order" may hold a new job then.
local function runJob()
  saving = true
  saveState()
  enableAutostart()
  local finished
  while true do
    finished = work()
    if finished or quitRequested then break end
    if job.parked then
      say("parked")
      beacon("parked")
      if order then return end
      if job.parked then break end
      phase = nil
    end
    wet = false
  end
  disableAutostart()
  if finished then
    saving = false
    deleteState()
  else
    job.parked = nil
    saveState()
    say("resume_hint")
  end
  say("done", job.ores, job.torches, tostring(turtle.getFuelLevel()))
  if finished then return "done" end
  phase, trip = "stopped", nil
  sendStatus()
end

-- Forgets everything about the job before.
local function reset()
  phase, trip, problem = nil, nil, nil
  stopRequested, quitRequested = false, false
  saving, airOnly, wet = false, false, false
  trail, currentVein, otherGuesses = {}, nil, {}
end

-- Starts a new job at the chest. Returns what the turtle waits for afterwards
-- and a problem, if there is one.
local function start(new)
  reset()
  say("start_main", VERSION, new.length, new.height)
  say("start_side", new.sideLength, new.sideHeight)
  say("press_q")
  local turns = findChest()
  if not turns then
    say("no_chest_found")
    return "ready", t("no_chest_found")
  end
  local compass = DIRECTIONS[new.direction]
  -- The direction the turtle looked in at the start counts as north.
  new.chestDir = compass and (turns - compass) % 4 or FROM_CHEST[new.direction]
  job = new
  pos = { x = 0, y = new.depth, z = 0, dir = new.chestDir }
  rememberStart(new)
  return runJob()
end

-- "auto" is set when the startup file runs this after a restart. Returns the same
-- as start.
local function resume(auto)
  reset()
  local state = loadState()
  if not state then
    if auto then return "ready" end
    say("nothing_to_resume")
    return
  end
  say("resuming", VERSION)
  say("press_q")
  if auto and state.job.lost then
    job = state.job
    say("lost")
    return "lost"
  end
  if not auto then state.job.parked = nil end
  if state.job.parked then stopRequested = true end
  local found
  parallel.waitForAny(function() found = recover(state) end, listen)
  trail = {}
  saving = true
  saveState()
  if not found then
    -- It stays reachable, so that the remote shows how far away it is.
    say("lost")
    return "lost"
  end
  return runJob()
end

-- Waits for orders by radio and carries them out, until a key is pressed.
local function serve(waitFor, newProblem)
  while waitFor or order do
    if not order and (modem or findModem()) then
      -- After a restart a lost turtle calls for help again, others wait again.
      enableAutostart(waitFor == "lost" and "resume" or "standby")
      if waitFor == "ready" then say("ready") end
      beacon(waitFor, newProblem)
    end
    local received = order
    order = nil
    if not received then break end
    if received.job then
      waitFor, newProblem = start(received.job)
    else
      waitFor, newProblem = resume()
    end
  end
  disableAutostart()
end

----------------------------------------------------------------------

local command, arg1, arg2, arg3, arg4 = ...
if command == "last" then
  showStarts()
  return
end
if command == "start" then
  local new = newJob(arg1, arg2, arg3, arg4)
  setUpRadio()
  local waitFor, newProblem = start(new)
  -- Without a chest there is nothing to wait for, the player is right here.
  if newProblem then return end
  serve(waitFor)
elseif command == "resume" then
  setUpRadio()
  serve(resume(arg1 == "auto"))
else
  print("miner " .. VERSION)
  setUpRadio()
  if command == "test" then
    selfTest()
  else
    if command ~= "standby" then say("help", CONFIG_FILE) end
    serve("ready")
  end
end
