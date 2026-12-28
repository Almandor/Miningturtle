-- builder.lua  House building turtle for CC: Tweaked (Minecraft 1.21.1)
-- Version 0.3: house with cellar, storeys and rooms from its dimensions,
--              elevators instead of stairs, dry cellars in wet ground
--
-- In the game: place the turtle directly beside a chest with building material.
-- The house is built on the side facing away from the chest. Its front door is in
-- line with the turtle, two blocks behind it.

local VERSION = "0.3"
local CONFIG_FILE = "builder_config.lua"
local STATE_FILE = "builder_state"
local STARTUP_FILE = "startup/builder_resume.lua"

----------------------------------------------------------------------
-- Config
----------------------------------------------------------------------

-- All settings in the order of the config file. Those with "arg" can also be
-- given at the start, for example: builder start floors=3 cellar=no
local SETTINGS = {
  { key = "language", default = "en",
    comment = { "Language of the messages: \"en\" or \"de\"." } },
  { key = "width", arg = true, min = 5, default = 11,
    comment = { "Outer size of the house. Width is left to right, seen from the chest." } },
  { key = "depth", arg = true, min = 5, default = 9 },
  { key = "floors", arg = true, min = 1, default = 2,
    comment = { "Storeys above the ground." } },
  { key = "height", arg = true, min = 3, max = 9, default = 3,
    comment = { "Height of the rooms inside, 3 to 9." } },
  { key = "cellar", arg = true, default = true },
  { key = "rooms", arg = true, min = 1, default = 4,
    comment = { "Rooms per storey." } },
  { key = "distance", arg = true, min = 0, default = 2,
    comment = { "Blocks from the turtle to the front door.",
      "0 = the turtle stands in the door, then the chest blocks it." } },
  { key = "clear", arg = true, default = true, number = true, min = 1,
    comment = {
      "Clears trees, hills and old houses where the house will stand.",
      "A number clears only so many blocks above the ground, for example 8.",
      "false = faster, only for flat ground with nothing on it.",
    } },
  { key = "material", arg = true, default = "",
    comment = { "Building block, for example \"minecraft:stone_bricks\".",
      "Empty = the most common block in the chest." } },
  { key = "elevators", arg = true, default = true,
    comment = { "Elevators instead of stairs, if there are enough in the chest:",
      "one per storey, and one for the cellar." } },
  { key = "check_seconds", min = 5, default = 60,
    comment = { "Out of material or fuel: look into the chest every so many seconds." } },
  { key = "fuels", default = { "minecraft:charcoal", "minecraft:coal" },
    comment = {
      "Entries are IDs (\"mod:name\"), tags (\"#mod:name\") or patterns with \"*\".",
      "Fuel, the first entry is preferred. Only IDs here.",
    } },
  { key = "torches", default = { "minecraft:torch" },
    comment = { "Items used as torches. Without them it stays dark." } },
  { key = "glass",
    default = { "#c:glass_blocks", "#c:glass_panes", "minecraft:glass", "minecraft:glass_pane" },
    comment = { "Items used for windows. Without them the holes stay open." } },
  { key = "elevator_blocks", default = { "elevatorid:elevator_*" },
    comment = { "Elevator blocks, normally those of ElevatorMod." } },
  { key = "not_building",
    comment = { "Never chosen as building block." },
    default = {
      "*_slab", "*_stairs", "*_wall", "*_fence", "*_fence_gate", "*_door", "*_trapdoor",
      "*_button", "*_pressure_plate", "*_carpet", "*torch", "*lantern", "*_sapling",
      "*_leaves", "*_bed", "*_sign", "*_banner", "minecraft:ladder", "minecraft:tnt",
      "*:sand", "*:red_sand", "*:gravel", "*concrete_powder", "*:ice", "*anvil",
      "#c:chests", "#c:barrels", "#c:shulker_boxes", "computercraft:*",
    } },
  { key = "trash",
    comment = {
      "Thrown away when dug out, unless it is the building block.",
      "Everything else goes into the chest.",
    },
    default = {
      "minecraft:dirt", "minecraft:grass_block", "minecraft:coarse_dirt",
      "minecraft:sand", "minecraft:red_sand", "minecraft:gravel",
      "minecraft:stone", "minecraft:cobblestone", "minecraft:deepslate",
      "minecraft:cobbled_deepslate", "minecraft:granite", "minecraft:diorite",
      "minecraft:tuff",
    } },
  { key = "never_dig",
    comment = {
      "Never dug. Machines, storage, common cables and pipes are always",
      "protected, even if they are not listed here.",
    },
    default = { "minecraft:chest", "minecraft:trapped_chest", "minecraft:barrel" } },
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
    "-- Settings for builder.lua. Edit with: edit " .. CONFIG_FILE,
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
-- Reads the config. Missing settings are added to the file, the previous file
-- is kept as a backup. Returns config and a message key.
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
    local value = found[setting.key]
    if value == nil then
      outdated = true
      value = setting.default
    end
    if type(value) ~= type(setting.default)
      and not (setting.number and type(value) == "number") then
      error("Config error: '" .. setting.key .. "' must be a " .. type(setting.default), 0)
    end
    config[setting.key] = value
  end
  if config.language ~= "en" and config.language ~= "de" then
    error("Config error: language must be \"en\" or \"de\"", 0)
  end
  if not outdated then return config end

  local number = 1
  while fs.exists("builder_config.old" .. number .. ".lua") do number = number + 1 end
  local backup = "builder_config.old" .. number .. ".lua"
  writeFile(backup, text)
  writeFile(CONFIG_FILE, renderConfig(config))
  return config, "config_updated", backup
end

local config, configNews, configBackup = loadConfig()

----------------------------------------------------------------------
-- Messages
----------------------------------------------------------------------

local TEXTS = {
  config_created = { en = "%s was created.", de = "%s wurde angelegt." },
  config_updated = {
    en = "Config updated, old file: %s",
    de = "Config aktualisiert, alte Datei: %s",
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
    en = "builder %s: resuming, first back to the chest",
    de = "builder %s: mache weiter, erst zurueck zur Kiste",
  },
  nothing_to_resume = {
    en = "There is no job to resume.",
    de = "Es gibt keinen Auftrag zum Fortsetzen.",
  },
  job_exists = {
    en = "An unfinished house exists. Continue: builder resume\nForget it: builder forget",
    de = "Es gibt ein unfertiges Haus. Weiterbauen: builder resume\nVerwerfen: builder forget",
  },
  forgotten = { en = "Job deleted.", de = "Auftrag geloescht." },
  lost = {
    en = "I cannot find a clear way home. Place me back beside the chest and run: builder resume",
    de = "Ich finde keinen freien Weg zurueck. Stell mich wieder neben die Kiste und starte: builder resume",
  },
  no_fuel_here = {
    en = "No fuel. Please put charcoal or coal into the turtle.",
    de = "Kein Treibstoff. Bitte Holzkohle oder Kohle in die Turtle legen.",
  },
  resume_hint = {
    en = "Continue later with: builder resume",
    de = "Spaeter fortsetzen mit: builder resume",
  },
  no_fuel = { en = "no fuel", de = "kein Treibstoff" },
  protected = { en = "protected (%s)", de = "geschuetzt (%s)" },
  blocked = { en = "blocked, %s", de = "blockiert, %s" },
  someone_in_way = {
    en = "Someone is in the way, waiting...",
    de = "Jemand steht im Weg, warte...",
  },
  path_blocked = {
    en = "Block in the way (%s). Please remove it, waiting...",
    de = "Block im Weg (%s). Bitte entfernen, warte...",
  },
  no_chest = { en = "no chest", de = "keine Kiste" },
  sorting_failed = { en = "sorting: %s", de = "Umsortieren: %s" },
  taking_failed = { en = "could not take items", de = "Entnahme nicht moeglich" },
  wait_chest = {
    en = "No chest found, waiting...",
    de = "Keine Kiste gefunden, warte...",
  },
  wait_full = {
    en = "The chest is full. Please make some room.",
    de = "Kiste ist voll. Bitte etwas Platz machen.",
  },
  wait_fuel = {
    en = "Not enough fuel. Please put charcoal or coal into the chest. Checking regularly.",
    de = "Zu wenig Treibstoff. Bitte Holzkohle oder Kohle in die Kiste legen. Ich schaue regelmaessig nach.",
  },
  wait_choice = {
    en = "No building material found. Please put some into the chest. Checking regularly.",
    de = "Kein Baumaterial gefunden. Bitte in die Kiste legen. Ich schaue regelmaessig nach.",
  },
  wait_material = {
    en = "Out of %s, %d more needed. Checking the chest regularly.",
    de = "%s ist leer, noch %d noetig. Ich schaue regelmaessig in die Kiste.",
  },
  to_chest = { en = "To the chest: %s", de = "Zur Kiste: %s" },
  inventory_full = { en = "inventory full", de = "Inventar voll" },
  fuel_low = { en = "fuel low", de = "Treibstoff knapp" },
  get_material = { en = "fetching material", de = "Material holen" },
  stopping = {
    en = "Stopping, driving to the chest...",
    de = "Abbruch, fahre zur Kiste...",
  },
  bad_number = {
    en = "%s must be a whole number of at least %d",
    de = "%s muss eine ganze Zahl ab %d sein",
  },
  bad_maximum = { en = "%s must be at most %d", de = "%s darf hoechstens %d sein" },
  no_stairs = {
    en = "The house is too small for stairs of this height. Use more width or depth, a smaller height, or elevators.",
    de = "Das Haus ist zu klein fuer eine so hohe Treppe. Nimm mehr width oder depth, weniger height oder Aufzuege.",
  },
  bad_switch = { en = "%s must be yes or no", de = "%s muss yes oder no sein" },
  bad_clear = {
    en = "%s must be yes, no or a height like 8",
    de = "%s muss yes, no oder eine Hoehe wie 8 sein",
  },
  bad_argument = {
    en = "Unknown option: %s\nKnown: %s",
    de = "Unbekannte Angabe: %s\nBekannt: %s",
  },
  fewer_rooms = {
    en = "Only %d room(s) per storey fit.",
    de = "Es passen nur %d Raeume pro Stockwerk.",
  },
  house = {
    en = "House %d x %d, storeys: %d, height: %d, cellar: %s, rooms: %d",
    de = "Haus %d x %d, Stockwerke: %d, Hoehe: %d, Keller: %s, Raeume: %d",
  },
  yes = { en = "yes", de = "ja" },
  no = { en = "no", de = "nein" },
  press_q = {
    en = "Q = stop and drive to the chest",
    de = "Q = abbrechen und zur Kiste fahren",
  },
  no_chest_found = {
    en = "No chest found. Place the turtle directly beside the chest.",
    de = "Keine Kiste gefunden. Stell die Turtle direkt neben die Kiste.",
  },
  needs = {
    en = "Needed: %d blocks (%.1f stacks), %d glass, %d torches, about %d charcoal",
    de = "Bedarf: %d Bloecke (%.1f Stacks), %d Glas, %d Fackeln, etwa %d Holzkohle",
  },
  material = { en = "Material: %s", de = "Material: %s" },
  stock = {
    en = "Available: %d blocks, %d glass, %d torches, %d charcoal",
    de = "Vorhanden: %d Bloecke, %d Glas, %d Fackeln, %d Holzkohle",
  },
  missing = {
    en = "Missing: %d blocks, %d glass, %d torches, %d charcoal",
    de = "Es fehlen: %d Bloecke, %d Glas, %d Fackeln, %d Holzkohle",
  },
  nothing_missing = { en = "Everything is there.", de = "Es ist alles da." },
  starts_anyway = {
    en = "I start anyway. Please refill blocks and charcoal later, missing glass and torches are left out.",
    de = "Ich fange trotzdem an. Bloecke und Holzkohle bitte nachfuellen, fehlendes Glas und Fackeln lasse ich weg.",
  },
  no_material = {
    en = "There is no building material in the chest.",
    de = "In der Kiste ist kein Baumaterial.",
  },
  check_no_chest = {
    en = "No chest beside the turtle, so I cannot say what is missing.",
    de = "Neben der Turtle steht keine Kiste, darum weiss ich nicht, was fehlt.",
  },
  elevators = {
    en = "Elevators instead of stairs: %d",
    de = "Aufzuege statt Treppe: %d",
  },
  few_elevators = {
    en = "Only %d of %d elevators in the chest, building stairs.",
    de = "Nur %d von %d Aufzuegen in der Kiste, baue eine Treppe.",
  },
  wait_elevators = {
    en = "Please put %d elevators back into the chest. Checking regularly.",
    de = "Bitte wieder %d Aufzuege in die Kiste legen. Ich schaue regelmaessig nach.",
  },
  sealing = {
    en = "Water or lava in the cellar. Sealing, layer %d of %d",
    de = "Wasser oder Lava im Keller. Dichte ab, Schicht %d von %d",
  },
  draining = { en = "Draining, layer %d of %d", de = "Lege trocken, Schicht %d von %d" },
  digging = { en = "Digging, pass %d of %d", de = "Aushub, Durchgang %d von %d" },
  building = { en = "Building layer %d of %d", de = "Baue Schicht %d von %d" },
  wet = {
    en = "There was water or lava here. Please check the rooms.",
    de = "Hier war Wasser oder Lava. Bitte pruef die Raeume.",
  },
  rest_stays = {
    en = "The chest is full, the rest stays in the turtle.",
    de = "Kiste ist voll, der Rest bleibt in der Turtle.",
  },
  done = {
    en = "The house is finished. You can remove the turtle and the chest.",
    de = "Das Haus ist fertig. Du kannst die Turtle und die Kiste wegnehmen.",
  },
  help = {
    en = "builder start   build the house\nbuilder check   show needed and missing material\nbuilder map     show the floor plan\nbuilder resume  continue a stopped job\nOptions: width=11 depth=9 floors=2 height=3 rooms=4 cellar=yes elevators=yes clear=yes distance=2 material=ID\nDefaults: edit %s",
    de = "builder start   Haus bauen\nbuilder check   Bedarf und Fehlendes zeigen\nbuilder map     Grundriss zeigen\nbuilder resume  Auftrag fortsetzen\nAngaben: width=11 depth=9 floors=2 height=3 rooms=4 cellar=yes elevators=yes clear=yes distance=2 material=ID\nStandardwerte: edit %s",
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
    or matches(block, config.never_dig)
end

----------------------------------------------------------------------
-- House plan
----------------------------------------------------------------------
-- The door is x=0, z=0. The house covers x1..x2 and z=0..depth-1, the ground
-- floor starts at y=0. Every storey uses the same plan, one letter per block:
--   #  wall         W  window (wall in the cellar)   D  doorway
--   E  front door   .  floor                         T  torch on the floor
--   0  foot of the stairs, 1 to 9 the steps, climbing around in a circle
--   A  elevator in the floor, instead of the stairs
-- Every storey ends with the floor of the next one, or the roof.

local job                    -- options and progress of the current job
local plan                   -- everything calculated from the options
local homeZ = 0              -- z of the place beside the chest, 0 or less

local function set(grid, x, z, letter) grid[z][x] = letter end

-- Divides a rectangle into n rooms. Returns false if they do not fit.
local function divide(x1, z1, x2, z2, n, walls, rooms)
  if n == 1 then
    rooms[#rooms + 1] = { x1 = x1, z1 = z1, x2 = x2, z2 = z2 }
    return true
  end
  local first = math.ceil(n / 2)
  local axes = (x2 - x1 >= z2 - z1) and { "x", "z" } or { "z", "x" }
  for _, axis in ipairs(axes) do
    local from, to = z1, z2
    if axis == "x" then from, to = x1, x2 end
    local middle = from + math.floor((to - from) * first / n + 0.5)
    middle = math.max(from + 2, math.min(to - 2, middle))
    for _, offset in ipairs({ 0, 1, -1 }) do
      local p = middle + offset
      -- Rooms are at least 2 wide, and no wall may end behind the front door.
      local fits = p - from >= 2 and to - p >= 2 and not (axis == "x" and z1 == 1 and p == 0)
      if fits then
        local oldWalls, oldRooms = #walls, #rooms
        local ok
        if axis == "x" then
          walls[#walls + 1] = { axis = "x", at = p, from = z1, to = z2 }
          ok = divide(x1, z1, p - 1, z2, first, walls, rooms)
            and divide(p + 1, z1, x2, z2, n - first, walls, rooms)
        else
          walls[#walls + 1] = { axis = "z", at = p, from = x1, to = x2 }
          ok = divide(x1, z1, x2, p - 1, first, walls, rooms)
            and divide(x1, p + 1, x2, z2, n - first, walls, rooms)
        end
        if ok then return true end
        while #walls > oldWalls do walls[#walls] = nil end
        while #rooms > oldRooms do rooms[#rooms] = nil end
      end
    end
  end
  return false
end

local NEIGHBOURS = { { 0, 1 }, { 1, 0 }, { 0, -1 }, { -1, 0 } }

-- Floor where a player can walk.
local function isWalkable(letter)
  return letter == "." or letter == "D" or letter == "0" or letter == "A"
end

-- Checks that every place on the floor can be reached from the front door.
local function allReachable(grid, x1, x2, depth)
  local open, seen = { { 0, 1 } }, { ["0,1"] = true }
  if not isWalkable(grid[1][0]) then return false end
  local reached = 0
  while #open > 0 do
    local cell = table.remove(open)
    reached = reached + 1
    for _, n in ipairs(NEIGHBOURS) do
      local x, z = cell[1] + n[1], cell[2] + n[2]
      local key = x .. "," .. z
      if not seen[key] and grid[z] and isWalkable(grid[z][x]) then
        seen[key] = true
        open[#open + 1] = { x, z }
      end
    end
  end
  local total = 0
  for z = 0, depth - 1 do
    for x = x1, x2 do
      if isWalkable(grid[z][x]) then total = total + 1 end
    end
  end
  return reached == total
end

-- Puts a doorway into every inner wall, as close to its middle as possible.
local function addDoors(grid, walls)
  for _, wall in ipairs(walls) do
    local middle = (wall.from + wall.to) / 2
    local best
    for p = wall.from, wall.to do
      local a, b
      if wall.axis == "x" then
        a, b = grid[p][wall.at - 1], grid[p][wall.at + 1]
      else
        a, b = grid[wall.at - 1][p], grid[wall.at + 1][p]
      end
      if isWalkable(a) and isWalkable(b)
        and (not best or math.abs(p - middle) < math.abs(best - middle)) then
        best = p
      end
    end
    if not best then return false end
    if wall.axis == "x" then set(grid, wall.at, best, "D") else set(grid, best, wall.at, "D") end
  end
  return true
end

local function addWindows(grid, x1, x2, depth)
  -- Pairs of windows, the same from both corners.
  local function wanted(i, length)
    local d = math.min(i, length - 1 - i)
    return d >= 2 and d % 3 ~= 1
  end
  for x = x1, x2 do
    if wanted(x - x1, x2 - x1 + 1) then
      if math.abs(x) > 1 and grid[1][x] ~= "#" then set(grid, x, 0, "W") end
      if grid[depth - 2][x] ~= "#" then set(grid, x, depth - 1, "W") end
    end
  end
  for z = 0, depth - 1 do
    if wanted(z, depth) then
      if grid[z][x1 + 1] ~= "#" then set(grid, x1, z, "W") end
      if grid[z][x2 - 1] ~= "#" then set(grid, x2, z, "W") end
    end
  end
end

-- One torch for about every 9 x 9 blocks, but at least one per room.
local function addTorches(grid, rooms)
  local function nearDoor(x, z)
    for _, n in ipairs(NEIGHBOURS) do
      local letter = grid[z + n[2]][x + n[1]]
      if letter == "D" or letter == "E" then return true end
    end
    return false
  end
  for _, room in ipairs(rooms) do
    local lx, lz = room.x2 - room.x1 + 1, room.z2 - room.z1 + 1
    local nx, nz = math.ceil(lx / 9), math.ceil(lz / 9)
    for i = 1, nx do
      for j = 1, nz do
        local cx = room.x1 + (i - 0.5) * lx / nx - 0.5
        local cz = room.z1 + (j - 0.5) * lz / nz - 0.5
        local bx, bz, bestScore
        for z = math.max(room.z1, math.floor(cz) - 3), math.min(room.z2, math.ceil(cz) + 3) do
          for x = math.max(room.x1, math.floor(cx) - 3), math.min(room.x2, math.ceil(cx) + 3) do
            if grid[z][x] == "." then
              local score = math.abs(x - cx) + math.abs(z - cz) + (nearDoor(x, z) and 100 or 0)
              if not bestScore or score < bestScore then bx, bz, bestScore = x, z, score end
            end
          end
        end
        if bx then set(grid, bx, bz, "T") end
      end
    end
  end
end

-- All ways to put the stairs into a corner of the house, preferably at the back.
-- They climb around in a rectangle two blocks wide. It is long enough that the next
-- storey's stairs fit exactly above. Returns lists of cells, the foot first.
local function stairPlaces(x1, x2, depth, height)
  local places = {}
  local long = math.ceil((height + 1) / 2)
  for _, corner in ipairs({ { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } }) do
    for _, size in ipairs({ { long, 2 }, { 2, long } }) do
      local w, d = size[1], size[2]
      if w <= x2 - x1 - 1 and d <= depth - 2 then
        local x = corner[1] == 1 and x2 - w or x1 + 1
        local z = corner[2] == 1 and depth - 1 - d or 1
        local ring = {}
        for i = 0, w - 1 do ring[#ring + 1] = { x + i, z } end
        for i = 1, d - 1 do ring[#ring + 1] = { x + w - 1, z + i } end
        for i = w - 2, 0, -1 do ring[#ring + 1] = { x + i, z + d - 1 } end
        for i = d - 2, 1, -1 do ring[#ring + 1] = { x, z + i } end
        for start = 0, #ring - 1 do
          for _, direction in ipairs({ 1, -1 }) do
            local cells = {}
            for step = 0, height do cells[step] = ring[(start + direction * step) % #ring + 1] end
            places[#places + 1] = cells
          end
        end
      end
    end
  end
  return places
end

-- Tries to draw the plan with exactly this number of rooms. "way" is the way
-- between the storeys: "stairs", "elevator" or nil.
local function drawPlan(x1, x2, depth, height, count, way)
  local walls, rooms = {}, {}
  if not divide(x1 + 1, 1, x2 - 1, depth - 2, count, walls, rooms) then return end

  local function base()
    local grid = {}
    for z = 0, depth - 1 do
      grid[z] = {}
      for x = x1, x2 do
        local outside = x == x1 or x == x2 or z == 0 or z == depth - 1
        grid[z][x] = outside and "#" or "."
      end
    end
    grid[0][0] = "E"
    for _, wall in ipairs(walls) do
      for p = wall.from, wall.to do
        if wall.axis == "x" then set(grid, wall.at, p, "#") else set(grid, p, wall.at, "#") end
      end
    end
    return grid
  end

  local function finish(grid)
    if not (addDoors(grid, walls) and allReachable(grid, x1, x2, depth)) then return end
    addWindows(grid, x1, x2, depth)
    addTorches(grid, rooms)
    return grid
  end

  if way ~= "stairs" then
    local grid = base()
    if way == "elevator" then set(grid, x2 - 1, depth - 2, "A") end
    return finish(grid)
  end
  for _, cells in ipairs(stairPlaces(x1, x2, depth, height)) do
    local grid = base()
    local free = true
    for step = 0, height do
      local x, z = cells[step][1], cells[step][2]
      if grid[z][x] ~= "." then free = false end
      set(grid, x, z, tostring(step))
    end
    local result = free and finish(grid)
    if result then return result end
  end
end

-- What belongs at a place of the plan: "main", "glass", "torch" or nothing.
-- "base" is the y of the storey's lowest block, "level" the height above it.
local function kindAt(letter, base, level)
  if letter == "#" then return "main" end
  if letter == "E" then
    if base == 0 then return level >= 2 and "main" or nil end
    letter = "W"
  end
  if letter == "W" then
    -- One block of wall stays below and above the window.
    local open = base >= 0 and level >= 1 and level <= plan.storey - 3
    return open and "glass" or "main"
  end
  if letter == "D" then return level >= 2 and "main" or nil end
  if letter == "T" then return level == 0 and "torch" or nil end
  local step = tonumber(letter)
  if step and step > 0 and base < plan.topBase and level == step - 1 then return "main" end
end

-- All blocks of one layer in the order of the plan.
local function layerCells(y)
  local cells = {}
  local slab = (y + 1) % plan.storey == 0
  local stairwell = slab and y > plan.bottom and y < plan.top
  local base = math.floor((y + 1) / plan.storey) * plan.storey
  for z = 0, plan.depth - 1 do
    for x = plan.x1, plan.x2 do
      local letter = plan.grid[z][x]
      local kind
      if slab then
        local hole = stairwell and (tonumber(letter) or 0) > 0
        kind = not hole and "main" or nil
        if letter == "A" and y < plan.top then kind = "elevator" end
      else
        kind = kindAt(letter, base, y - base)
      end
      if kind then cells[#cells + 1] = { x = x, z = z, kind = kind } end
    end
  end
  return cells, slab
end

-- Rows from the corner nearest to (x, z), every second row backwards.
local function snake(x, z)
  local path = {}
  local right = x <= (plan.x1 + plan.x2) / 2
  local fromFront = z <= (plan.depth - 1) / 2
  for row = 0, plan.depth - 1 do
    local pz = fromFront and row or plan.depth - 1 - row
    for i = 0, plan.width - 1 do
      path[#path + 1] = { x = right and plan.x1 + i or plan.x2 - i, z = pz }
    end
    right = not right
  end
  return path
end

-- Sorts the blocks of a layer into a short way that starts near (x, z).
local function sortCells(cells, slab, x, z)
  if slab then
    local byPlace = {}
    for _, cell in ipairs(cells) do byPlace[cell.x .. "," .. cell.z] = cell end
    local sorted = {}
    for _, place in ipairs(snake(x, z)) do
      sorted[#sorted + 1] = byPlace[place.x .. "," .. place.z]
    end
    return sorted
  end
  -- Always the nearest block next, straight on if possible.
  local sorted, dx, dz = {}, 0, 0
  while #cells > 0 do
    local best, bestCost
    for i, cell in ipairs(cells) do
      local mx, mz = cell.x - x, cell.z - z
      local cost = math.abs(mx) + math.abs(mz)
      local straight = (mx == 0 and mz * dz > 0) or (mz == 0 and mx * dx > 0)
      if not straight then cost = cost + 0.5 end
      if not best or cost < bestCost then best, bestCost = i, cost end
    end
    local cell = table.remove(cells, best)
    dx, dz = cell.x - x, cell.z - z
    x, z = cell.x, cell.z
    sorted[#sorted + 1] = cell
  end
  return sorted
end

-- Heights the turtle digs at, from top to bottom. It clears the block above and
-- below as well. The lowest floor is dug out while it is being placed. "clear" is
-- true, false or the number of blocks to clear above the ground.
local function digPasses(clear)
  local passes = {}
  local high, low = plan.top, plan.bottom + 1
  if type(clear) == "number" then high = math.min(high, math.max(clear, 1) - 1) end
  local start = high
  while high >= low do
    local y = math.max(high - 1, low)
    local lowest = math.max(y - 1, low)
    if clear or lowest < 0 then
      passes[#passes + 1] = {
        y = y, up = y + 1 <= high, down = y - 1 >= low, first = high == start and y >= 1,
      }
    end
    high = lowest - 1
  end
  return passes
end

-- Calculates the whole house from the options. The result is always the same,
-- so only the options and the progress have to be saved.
local function makePlan(options)
  local width, depth, height = options.width, options.depth, options.height or 3
  local storey = height + 1
  local x1 = -math.floor((width - 1) / 2)
  local x2 = x1 + width - 1
  local grid
  local rooms = math.min(options.rooms, math.floor(width * depth / 9) + 1)
  local way
  if options.cellar or options.floors > 1 then way = options.lift and "elevator" or "stairs" end
  while true do
    grid = drawPlan(x1, x2, depth, height, rooms, way)
    if grid or rooms == 1 then break end
    rooms = rooms - 1
  end
  if not grid then error(t("no_stairs"), 0) end
  plan = {
    width = width, depth = depth, x1 = x1, x2 = x2, grid = grid, rooms = rooms,
    storey = storey,
    bottom = options.cellar and -storey - 1 or -1,
    top = options.floors * storey - 1,
    topBase = (options.floors - 1) * storey,
    layers = {},
  }
  plan.passes = digPasses(options.clear)
  homeZ = -(options.distance or 0)
  local x, z = 0, 0
  for y = plan.bottom, plan.top do
    local cells, slab = layerCells(y)
    cells = sortCells(cells, slab, x, z)
    local layer = { y = y, cells = cells, moves = 1 }
    for _, cell in ipairs(cells) do
      layer.moves = layer.moves + math.abs(cell.x - x) + math.abs(cell.z - z)
      x, z = cell.x, cell.z
    end
    plan.layers[#plan.layers + 1] = layer
    sleep(0)
  end
end

-- The blocks of the outer wall, once around the house.
local function outerRing()
  local ring = {}
  local function add(x, z) ring[#ring + 1] = { x = x, z = z, kind = "main" } end
  for z = 0, plan.depth - 1 do add(plan.x1, z) end
  for x = plan.x1 + 1, plan.x2 do add(x, plan.depth - 1) end
  for z = plan.depth - 2, 0, -1 do add(plan.x2, z) end
  for x = plan.x2 - 1, plan.x1 + 1, -1 do add(x, 0) end
  return ring
end

local function isOuter(x, z)
  return x == plan.x1 or x == plan.x2 or z == 0 or z == plan.depth - 1
end

-- Number of layers below the front door, including the lowest floor.
local function cellarLayers() return -plan.bottom end

-- Is block k of layer i already there? A flooded cellar gets its lowest floor and
-- its outer walls (phase "seal") before everything else.
local function isDone(i, layer, k, cell)
  if job.phase == "dig" then return false end
  if job.phase == "build" then
    if i < job.step or (i == job.step and k < job.index) then return true end
    return job.drained and layer.y < 0 and (i == 1 or isOuter(cell.x, cell.z))
  end
  local sealing = job.phase == "seal"
  if i == 1 then return not sealing or job.step > 1 or k < job.index end
  return layer.y < 0 and isOuter(cell.x, cell.z) and (not sealing or i < job.step)
end

-- What still has to be placed, and the fuel for it with some reserve.
local function remaining()
  local left = { main = 0, glass = 0, torch = 0, elevator = 0, fuel = 0 }
  for i, layer in ipairs(plan.layers) do
    for k, cell in ipairs(layer.cells) do
      if not isDone(i, layer, k, cell) then left[cell.kind] = left[cell.kind] + 1 end
    end
    if job.phase ~= "build" or i >= job.step then left.fuel = left.fuel + layer.moves end
  end
  local area = plan.width * plan.depth
  if job.phase == "dig" then left.fuel = left.fuel + (#plan.passes - job.step + 1) * area end
  if job.flooded and job.phase ~= "build" then left.fuel = left.fuel + 3 * area * cellarLayers() end
  local trip = 2 * (plan.width + plan.depth + plan.top - plan.bottom - homeZ)
  local trips = 3 + math.ceil((left.main + left.glass) / 640)
  left.fuel = math.ceil(left.fuel * 1.1) + trip * trips + 100
  return left
end

----------------------------------------------------------------------
-- Position and movement
----------------------------------------------------------------------
-- The start is x=0, y=0, z=0. Direction 0 points away from the chest (+z),
-- 1 is right (+x), 2 points to the chest (-z), 3 is left (-x).

local pos = { x = 0, y = 0, z = 0, dir = 0 }
local DX = { [0] = 0, 1, 0, -1 }
local DZ = { [0] = 1, 0, -1, 0 }

local saving = false         -- true while a job runs that can be resumed
local airOnly = false        -- true: move only through free blocks, dig nothing
local trail = {}             -- after a restart: way back to where the guess began
local otherGuesses = {}      -- after a restart: other possible positions and trails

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
local function saveState(action)
  if not saving then return end
  local text = textutils.serialize({
    pos = pos, trail = trail, job = job, action = action, others = otherGuesses,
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
  elseif side == "back" then
    p.x = p.x - DX[p.dir]
    p.z = p.z - DZ[p.dir]
  else
    p.x = p.x + DX[p.dir]
    p.z = p.z + DZ[p.dir]
  end
  return p
end

-- Takes over a finished move.
local function updatePosition(side)
  pos = nextPosition(pos, side)
  -- Other guesses follow along, their trail leads back to where they began.
  for _, guess in ipairs(otherGuesses) do
    guess.trail[#guess.trail + 1] = copyPosition(guess.pos)
    guess.pos = nextPosition(guess.pos, side)
  end
end

-- Moves one block and clears the way.
-- Returns true, or false and a reason (NO_FUEL or a readable text).
local function tryMove(side)
  local s = SIDES[side]
  local digFails, waiting = 0, false
  while true do
    local moved, moveErr = s.move()
    if moved then
      updatePosition(side)
      return true
    end
    if turtle.getFuelLevel() == 0 then return false, NO_FUEL end
    -- detect is false for air, water and lava.
    if s.detect() then
      local hasBlock, block = s.inspect()
      if hasBlock and isProtected(block, side) then
        return false, t("protected", block.name)
      end
      -- Fallen gravel may be dug away, but not at a position that is only a guess.
      local falling = hasBlock and matches(block, FALLING) and #otherGuesses == 0
      if airOnly and not falling then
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
        waiting = true
      end
      sleep(0.5)
    elseif tostring(moveErr):find("loaded") then
      if not waiting then
        say("wait_chunk")
        waiting = true
      end
      sleep(5)
    else
      return false, t("blocked", tostring(moveErr))
    end
  end
end

local function move(side)
  saveState({ move = side, fuel = turtle.getFuelLevel() })
  local ok, err = tryMove(side)
  saveState()
  return ok, err
end

-- Moves back one block without turning. Digs nothing, returns false if blocked.
local function moveBack()
  saveState({ move = "back", fuel = turtle.getFuelLevel() })
  local ok = turtle.back()
  if ok then updatePosition("back") end
  saveState()
  return ok
end

-- Drives to a position: height first, then x, then z.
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
-- Reading tags is slow, so the result is remembered per item.
local kinds = {}
local function kindOf(name, readDetail)
  if job and name == job.main then return "main" end
  if not kinds[name] then
    local item = readDetail() or { name = name }
    if matches(item, config.elevator_blocks) then
      kinds[name] = "elevator"
    elseif matches(item, config.torches) then
      kinds[name] = "torch"
    elseif matches(item, config.fuels) then
      kinds[name] = "fuel"
    elseif matches(item, config.glass) then
      kinds[name] = "glass"
    elseif matches(item, config.trash) then
      kinds[name] = "trash"
    elseif matches(item, config.not_building) then
      kinds[name] = "other"
    else
      kinds[name] = "block"
    end
  end
  return kinds[name]
end

local function slotKind(slot)
  local item = turtle.getItemDetail(slot)
  if not item then return end
  return kindOf(item.name, function() return turtle.getItemDetail(slot, true) end), item
end

local function findKind(kind)
  for slot = 1, 16 do
    if slotKind(slot) == kind then return slot end
  end
end

local function countKind(kind)
  local total = 0
  for slot = 1, 16 do
    if slotKind(slot) == kind then total = total + turtle.getItemCount(slot) end
  end
  return total
end

-- Earth or stone to fill up water and lava with. Sand would sink.
local function isFiller(slot)
  local kind, item = slotKind(slot)
  return kind == "trash" and not matches(item, FALLING)
end

local function findFiller()
  for slot = 1, 16 do
    if isFiller(slot) then return slot end
  end
  return findKind("main") or findKind("block")
end

-- Throws away dug out earth and stone, but never into an inventory. As long as
-- water may have to be filled up, enough for one layer stays in the turtle.
local function dropTrash()
  local drop
  if not peripheral.hasType("front", "inventory") then
    drop = turtle.drop
  elseif not peripheral.hasType("top", "inventory") then
    drop = turtle.dropUp
  else
    return
  end
  compact()
  local spare = 0
  if job.phase == "dig" and not job.dug then spare = 1 end
  if job.cellar and (spare == 1 or job.flooded and job.phase ~= "build") then
    spare = math.min(6, math.ceil((plan.width - 2) * (plan.depth - 2) / 64))
  end
  for slot = 1, 16 do
    if spare > 0 and isFiller(slot) then
      spare = spare - 1
    elseif slotKind(slot) == "trash" then
      turtle.select(slot)
      drop()
    end
  end
  compact()
end

----------------------------------------------------------------------
-- Chest (the turtle stands on its start position for this)
----------------------------------------------------------------------

-- Looks for the chest on all sides, which also defines the directions.
local function findChest()
  for _ = 1, 4 do
    if peripheral.hasType("front", "inventory") then
      pos = { x = 0, y = 0, z = homeZ, dir = 2 }
      return true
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
  face(2)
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

-- Counts the items in the chest: list of { name, count, kind }, most common first.
local function readChest()
  local items, byName = {}, {}
  local chest = peripheral.wrap("front")
  if not chest or not chest.list then return items end
  for slot, item in pairs(chest.list()) do
    local entry = byName[item.name]
    if not entry then
      entry = { name = item.name, count = 0, kind = kindOf(item.name, function()
        return chest.getItemDetail(slot)
      end) }
      byName[item.name] = entry
      items[#items + 1] = entry
    end
    entry.count = entry.count + item.count
  end
  table.sort(items, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return a.name < b.name
  end)
  return items
end

local function countInChest(kind)
  local total = 0
  for _, item in ipairs(readChest()) do
    if item.kind == kind then total = total + item.count end
  end
  return total
end

-- Fills up to "amount" items of a kind, the most common ones first.
local function takeKind(kind, amount)
  local missing = amount - countKind(kind)
  if missing <= 0 then return end
  for _, item in ipairs(readChest()) do
    if missing <= 0 then return end
    if item.kind == kind then
      missing = missing - takeFromChest(item.name, math.min(missing, item.count))
    end
  end
end

-- Puts everything into the chest except the kinds in "keep".
-- Returns false if something did not fit.
local function unload(keep)
  face(2)
  local complete = true
  for slot = 1, 16 do
    local kind = slotKind(slot)
    if kind and not (keep and keep[kind]) then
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

----------------------------------------------------------------------
-- Ways
----------------------------------------------------------------------
-- The house is dug from top to bottom and built from bottom to top, the turtle
-- is always above the finished part. The way to the chest leads over it, down in
-- front of the door (z=-1) and on y=1 to the place beside the chest.
--
-- With distance=0 the turtle stands in the door and the chest at z=-1. Then the way
-- leads straight down at the door while digging. Later there is a wall above the
-- door, so it leads down above the chest and backwards through the door. The turtle
-- never turns above the chest: after a restart in the middle of a turn, it could not
-- tell the sides of the chest apart.

local STOP = {}              -- error value for a clean stop
local stopRequested = false
local goingHome = false
local atHome = true          -- true: the next way starts at the chest
local target                 -- place the turtle is working at

-- A height at which the whole house is clear.
local function travelHeight()
  if job.phase == "dig" then
    local pass = plan.passes[job.step]
    return pass.first and pass.y or math.max(pass.y + 2, 1)
  end
  if job.phase ~= "build" then return 1 end
  return math.max(plan.layers[job.step].y + 1, 1)
end

-- Does the way lead through the column in front of the door?
local function goesOutside(height)
  return homeZ < 0 or job.phase == "build" and height > 2
end

-- From in front of the house (z=-1) into the house, without turning if possible.
local function enterHouse(go, y)
  return pos.dir == 2 and moveBack() or go(0, y, 0)
end

-- Drives home with the given function (travel or goTo). Returns false if "go"
-- fails. Goes to the front first: in the first pass only that way is clear.
local function goHome(go)
  local inDoor = homeZ == 0 and pos.x == 0 and pos.z == 0 and (pos.y == 0 or pos.y == 1)
  if pos.z >= 0 and not inDoor then
    local height = math.max(travelHeight(), pos.y)
    if not (go(pos.x, height, pos.z) and go(pos.x, height, 0) and go(0, height, 0)) then
      return false
    end
    if goesOutside(height) and not go(0, height, -1) then return false end
  end
  if homeZ < 0 then
    if not go(0, math.min(pos.y, 1), homeZ) then return false end
  else
    if pos.z < 0 and not (go(0, 1, -1) and enterHouse(go, 1)) then return false end
    if not go(0, 1, 0) then return false end
  end
  if not go(0, 0, homeZ) then return false end
  atHome = true
  return true
end

local travel

local function stopNow()
  goingHome = true
  goHome(travel)
  error(STOP, 0)
end

-- Shows a message once and waits a little. Q ends the job.
local function waitBriefly(waiting, key, ...)
  if stopRequested and not goingHome then stopNow() end
  if not waiting then say(key, ...) end
  sleep(3)
  return true
end

-- Like goTo, but waits instead of giving up.
function travel(x, y, z)
  local waiting = false
  while true do
    local ok, err = goTo(x, y, z)
    if ok then return true end
    if err ~= NO_FUEL then
      waiting = waitBriefly(waiting, "path_blocked", err)
    elseif not refuelFromInventory(800) and turtle.getFuelLevel() == 0 then
      waiting = waitBriefly(waiting, "no_fuel_here")
    end
  end
end

-- Removes the block on one side. Water and lava are pushed out with a block. In the
-- cellar more would flow in while digging, so there it is only noted for later.
local function clearBlock(side)
  local s = SIDES[side]
  local waiting, fails = false, 0
  local y = nextPosition(pos, side).y
  while true do
    local hasBlock, block = s.inspect()
    if not hasBlock then return end
    if matches(block, LIQUIDS) then
      job.wet = true
      if job.phase == "dig" and y < 0 and job.cellar then
        job.flooded = true
        return
      end
      local slot = findFiller()
      if not slot then return end
      turtle.select(slot)
      if s.place() then s.dig() end
      return
    end
    if isProtected(block, side) then
      waiting = waitBriefly(waiting, "path_blocked", block.name)
    elseif not s.dig() then
      fails = fails + 1
      if fails >= 3 then waiting = waitBriefly(waiting, "path_blocked", block.name) end
    end
  end
end

-- Drives to a place in the house, from the chest or from the last place.
local function goToPlace(x, y, z)
  target = { x = x, y = y, z = z }
  if atHome then
    atHome = false
    local height = travelHeight()
    travel(0, 1, homeZ)
    if goesOutside(height) then
      travel(0, 1, -1)
      travel(0, height, -1)
      if homeZ == 0 then enterHouse(travel, height) end
    end
    travel(0, height, 0)
    travel(x, height, z)
  end
  while job.phase == "dig" and pos.y > y do
    clearBlock("down")
    travel(pos.x, pos.y - 1, pos.z)
  end
  travel(x, y, z)
end

local function distanceHome()
  return plan.width + plan.depth + 2 * (plan.top - plan.bottom) - homeZ + 10
end

----------------------------------------------------------------------
-- Trips to the chest
----------------------------------------------------------------------

-- Repeats "check" until it succeeds, with a pause of config.check_seconds.
-- "message" returns the text to show. Q ends the job.
local function waitFor(message, check)
  local shown = false
  while not check() do
    if not shown then print(message()) shown = true end
    for _ = 1, config.check_seconds do
      if stopRequested then error(STOP, 0) end
      sleep(1)
    end
  end
end

local function text(key)
  return function() return t(key) end
end

-- What stays in the turtle at the chest, for each phase.
local KEEP = {
  dig = { trash = true },
  seal = { main = true, elevator = true, trash = true },
  drain = { main = true, elevator = true, trash = true },
  build = { main = true, elevator = true, glass = true, torch = true },
}

-- Loads elevators, glass, torches and building blocks for the next part of the house.
local function loadMaterial()
  local left = remaining()
  waitFor(function() return t("wait_elevators", left.elevator - countKind("elevator")) end, function()
    takeKind("elevator", left.elevator)
    return countKind("elevator") >= left.elevator
  end)
  if job.phase == "build" then
    takeKind("glass", math.min(left.glass, 128))
    takeKind("torch", math.min(left.torch, 64))
    job.glassInChest = left.glass > 0 and countInChest("glass") or 0
    job.torchesInChest = left.torch > 0 and countInChest("torch") or 0
  end

  local needed = left.main
  if needed == 0 then return end
  local before
  waitFor(function() return t("wait_material", job.main, needed) end, function()
    -- One slot stays free, and one more for blocks that have to be dug.
    local slots = emptySlots() - 2
    for slot = 1, 16 do
      if slotKind(slot) == "main" then slots = slots + 1 end
    end
    takeKind("main", math.min(needed, 64 * math.max(slots, 1)))
    local have = countKind("main")
    -- After running out, wait for a full stack or until nothing more is added.
    local enough = have >= math.min(needed, 64) or (have > 0 and have == before)
    before = have
    return enough
  end)
end

-- Unloads, refuels and loads. The turtle stands on the start position.
local function serviceAtChest()
  face(2)
  waitFor(text("wait_chest"), function()
    return peripheral.hasType("front", "inventory")
  end)
  local building = job.phase ~= "dig"
  local keep = KEEP[job.phase]
  unload(keep)
  local minimum = 2 * distanceHome() + 200
  waitFor(text("wait_fuel"), function()
    refuel(math.max(remaining().fuel, minimum))
    local level = turtle.getFuelLevel()
    return level == "unlimited" or level >= minimum
  end)
  if building then loadMaterial() end
  -- Taking material out may have made room for the rest.
  waitFor(text("wait_full"), function()
    if unload(keep) then return true end
    compact()
    return emptySlots() >= (building and 1 or 8)
  end)
  compact()
end

-- Interrupts the work for a trip to the chest and returns to the same place.
local function serviceTrip(reason)
  say("to_chest", reason)
  local back = target
  dropTrash()
  goHome(travel)
  saveState()
  serviceAtChest()
  goToPlace(back.x, back.y, back.z)
end

-- Called at every place.
local function checkpoint()
  if stopRequested then stopNow() end
  if emptySlots() == 0 then
    dropTrash()
    if emptySlots() == 0 then serviceTrip(t("inventory_full")) end
  end
  local level = turtle.getFuelLevel()
  if level ~= "unlimited" and level <= distanceHome() + 30 then
    if not refuelFromInventory(distanceHome() + 400) then serviceTrip(t("fuel_low")) end
  end
end

----------------------------------------------------------------------
-- Digging and building
----------------------------------------------------------------------

-- Is the wanted block already there, for example after a restart?
local function isBuilt(kind, block)
  if kind == "torch" then return block.name:find("torch") ~= nil end
  if kind == "glass" then return matches(block, config.glass) end
  if kind == "elevator" then return matches(block, config.elevator_blocks) end
  return block.name == job.main
end

-- Finds the item for a block. May drive to the chest. Returns nil to skip.
local function slotFor(kind)
  local slot = findKind(kind)
  if kind == "glass" or kind == "torch" then
    local inChest = kind == "glass" and job.glassInChest or job.torchesInChest
    if not slot and (inChest or 0) > 0 then
      serviceTrip(t("get_material"))
      slot = findKind(kind)
    end
    return slot
  end
  while not slot do
    serviceTrip(t("get_material"))
    slot = findKind(kind)
  end
  return slot
end

-- Places one block below the turtle. Without glass or torches the place stays empty.
local function placeBlock(kind)
  local hasBlock, block = turtle.inspectDown()
  if hasBlock and isBuilt(kind, block) then return end
  if hasBlock and matches(block, LIQUIDS) then
    job.wet = true
    if job.phase == "build" and job.cellar and pos.y - 1 < 0 and pos.y - 1 > plan.bottom then
      job.flooded = true
    end
  elseif hasBlock then
    clearBlock("down")
  end
  local waiting, tries = false, 0
  while true do
    local slot = slotFor(kind)
    if not slot then return end
    turtle.select(slot)
    if turtle.placeDown() then return end
    tries = tries + 1
    -- A torch that does not hold is left out.
    if kind == "torch" and tries >= 3 then return end
    if tries >= 3 then waiting = waitBriefly(waiting, "someone_in_way") else sleep(0.5) end
  end
end

-- The corner where a digging pass begins, close to the end of the one before.
local function passPath(number)
  local x, z = plan.x1, 0
  local path
  for _ = 1, number do
    path = snake(x, z)
    x, z = path[#path].x, path[#path].z
  end
  return path
end

-- Clears the way from the chest to the front door and the column in front of the
-- door, where the turtle goes up and down later.
local function clearFront()
  travel(0, 1, homeZ)
  for z = homeZ, -1 do
    travel(0, 1, z)
    if z > homeZ then clearBlock("down") end
  end
  local top = plan.top + 1
  if type(job.clear) == "number" then top = math.min(top, job.clear) end
  travel(0, 1, -1)
  travel(0, top, -1)
  goHome(travel)
end

local function digHouse()
  if job.clear and job.step == 1 and job.index == 1 then clearFront() end
  while job.step <= #plan.passes do
    local pass = plan.passes[job.step]
    say("digging", job.step, #plan.passes)
    local path = passPath(job.step)
    while job.index <= #path do
      local place = path[job.index]
      goToPlace(place.x, pass.y, place.z)
      checkpoint()
      if pass.up then clearBlock("up") end
      if pass.down then clearBlock("down") end
      -- Also look ahead, moving into water or lava would leave it there.
      local ahead = path[job.index + 1]
      if ahead then
        if ahead.z ~= place.z then
          face(ahead.z > place.z and 0 or 2)
        else
          face(ahead.x > place.x and 1 or 3)
        end
        clearBlock("forward")
      end
      job.index = job.index + 1
    end
    if job.step == #plan.passes then break end
    job.step, job.index = job.step + 1, 1
  end
end

-- Seals a flooded cellar: lowest floor and outer walls from bottom to top. The
-- blocks push the water out of their place, and nothing more can flow in.
local function sealCellar()
  local ring = outerRing()
  while job.step <= cellarLayers() do
    say("sealing", job.step, cellarLayers())
    local cells = job.step == 1 and plan.layers[1].cells or ring
    while job.index <= #cells do
      local cell = cells[job.index]
      goToPlace(cell.x, plan.bottom + job.step, cell.z)
      checkpoint()
      placeBlock(cell.kind)
      job.index = job.index + 1
    end
    job.step, job.index = job.step + 1, 1
  end
end

-- Removes the water inside the sealed cellar from top to bottom. First the whole
-- layer is filled up, dry gaps as well, and only then dug out again. Otherwise the
-- rest of the water would flow back at once. Layers without water are left alone.
local function drainCellar()
  local inside = {}
  for _, place in ipairs(snake(plan.x1, 0)) do
    if not isOuter(place.x, place.z) then inside[#inside + 1] = place end
  end
  local count = cellarLayers() - 1
  while job.step <= count do
    say("draining", job.step, count)
    while job.index <= 2 * #inside do
      local filling = job.index <= #inside
      if not filling and not job.filled then break end
      local place = inside[filling and job.index or 2 * #inside + 1 - job.index]
      goToPlace(place.x, 1 - job.step, place.z)
      checkpoint()
      if filling then
        local hasBlock, block = turtle.inspectDown()
        local wet = hasBlock and matches(block, LIQUIDS)
        if wet and not job.filled then
          -- First water in this layer: begin again and close the dry gaps too.
          job.filled = true
          job.index = 0
        elseif wet or (job.filled and not hasBlock) then
          while not findFiller() do serviceTrip(t("get_material")) end
          turtle.select(findFiller())
          turtle.placeDown()
        end
      else
        clearBlock("down")
      end
      job.index = job.index + 1
    end
    job.step, job.index, job.filled = job.step + 1, 1, nil
  end
end

-- Builds layer by layer. In a sealed cellar the turtle has to stay between the outer
-- walls, they are already higher than the turtle. Returns false if the cellar turns out to be flooded.
local function buildHouse()
  while true do
    local layer = plan.layers[job.step]
    say("building", job.step, #plan.layers)
    while job.index <= #layer.cells do
      local cell = layer.cells[job.index]
      if not (job.drained and layer.y < 0 and isOuter(cell.x, cell.z)) then
        goToPlace(cell.x, layer.y + 1, cell.z)
        checkpoint()
        placeBlock(cell.kind)
        if job.flooded and not job.drained then return false end
      end
      job.index = job.index + 1
    end
    if job.step == #plan.layers then return true end
    job.step, job.index = job.step + 1, 1
  end
end

-- Tests an item by placing it above the turtle and digging it up again.
local function isRealBlock(name)
  if countItem(name) == 0 and takeFromChest(name, 1) == 0 then return false end
  clearBlock("up")
  local slot = findItem(name)
  turtle.select(slot)
  if not turtle.placeUp() then return false end
  local hasBlock, block = turtle.inspectUp()
  turtle.digUp()
  return hasBlock and block.name == name
end

-- The most common block in the chest, or the one from the options. With "test"
-- the turtle places it once to be sure that it is a block.
local function chooseMaterial(test)
  if job.material ~= "" then return job.material end
  for _, item in ipairs(readChest()) do
    if (item.kind == "block" or item.kind == "trash")
      and not matches({ name = item.name }, config.not_building)
      and (not test or isRealBlock(item.name)) then
      return item.name
    end
  end
end

-- Compares the chest and the turtle with what the house needs.
-- Returns true if something is missing.
local function showStock()
  if job.main then say("material", job.main) else say("no_material") end
  local need = remaining()
  local level = turtle.getFuelLevel()
  if level == "unlimited" then level = need.fuel end
  local function stock(kind) return countInChest(kind) + countKind(kind) end
  local blocks, glass, torches, coal = stock("main"), stock("glass"), stock("torch"), stock("fuel")
  say("stock", blocks, glass, torches, coal)
  local function lack(needed, have) return math.max(0, needed - have) end
  local a, b, c = lack(need.main, blocks), lack(need.glass, glass), lack(need.torch, torches)
  local d = lack(math.ceil(lack(need.fuel, level) / 80), coal)
  if a + b + c + d == 0 then
    say("nothing_missing")
    return false
  end
  say("missing", a, b, c, d)
  return true
end

-- Chooses the material before the work begins.
local function prepare()
  unload()
  local main
  waitFor(text("wait_choice"), function()
    main = chooseMaterial(true)
    return main ~= nil
  end)
  job.main = main
  unload()
  if showStock() then say("starts_anyway") end
end

local function work()
  if not job.main then prepare() end
  saving = true
  saveState()
  if job.phase == "dig" then
    if not job.dug then
      serviceAtChest()
      digHouse()
      job.dug = true
    end
    dropTrash()
    goHome(travel)
    job.phase, job.step, job.index = job.flooded and "seal" or "build", 1, 1
    saveState()
  end
  serviceAtChest()
  while true do
    if job.phase == "seal" then
      sealCellar()
      job.phase, job.step, job.index = "drain", 1, 1
    end
    if job.phase == "drain" then
      drainCellar()
      job.phase, job.step, job.index, job.drained = "build", 2, 1, true
      dropTrash()
      target = { x = pos.x, y = pos.y, z = pos.z }
      serviceTrip(t("get_material"))
    end
    if buildHouse() then break end
    job.phase, job.step, job.index = "seal", 1, 1
  end
  goHome(travel)
end

----------------------------------------------------------------------
-- Resume after a restart
----------------------------------------------------------------------

local function enableAutostart()
  if fs.exists("startup") and not fs.isDir("startup") then
    say("no_autostart")
    return
  end
  fs.makeDir("startup")
  writeFile(STARTUP_FILE, ("shell.run(%q, \"resume\")\n"):format("/" .. shell.getRunningProgram()))
end

local function disableAutostart()
  fs.delete(STARTUP_FILE)
end

-- All possible positions after the interrupted action. Turning costs no fuel, so
-- after an interrupted turn both directions are possible.
local function expandGuess(guess, action, result)
  local function add(p, moved)
    local way = copyTrail(guess.trail)
    -- Keep the way back complete while guesses are being tried.
    if moved and guess.keepTrail then way[#way + 1] = copyPosition(guess.pos) end
    result[#result + 1] = { pos = p, trail = way }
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
  if not certain or fuel == action.fuel - 1 then add(nextPosition(guess.pos, action.move), true) end
  if not certain or fuel ~= action.fuel - 1 then add(copyPosition(guess.pos)) end
end

-- Finds the chest again. Drives home for every possible position without digging
-- anything, only the right one ends at the chest.
local function recover(state)
  local guesses = {}
  expandGuess({ pos = state.pos, trail = state.trail }, state.action, guesses)
  local others = state.others or {}
  local first = guesses[1].pos
  if job.lost or (#others == 0 and first.x == 0 and first.y == 0 and first.z == homeZ) then
    if findChest() then
      job.lost = nil
      return true
    end
    if job.lost then return false end
  end
  -- While digging, the block above may still be there and close the way home. It
  -- belongs to the house, so it can go.
  if job.phase == "dig" and #others == 0 and first.y == plan.passes[job.step].y
    and first.z >= 0 and plan.passes[job.step].up then
    for _ = 1, 20 do
      local hasBlock, block = turtle.inspectUp()
      if not hasBlock or isProtected(block, "up") or not turtle.digUp() then break end
    end
  end
  while turtle.getFuelLevel() == 0 and not refuelFromInventory(400) do
    say("no_fuel_here")
    sleep(10)
  end

  for _, other in ipairs(others) do
    other.keepTrail = true
    expandGuess(other, state.action, guesses)
  end

  airOnly, saving = true, true
  while #guesses > 0 do
    local guess = table.remove(guesses, 1)
    pos, trail, otherGuesses = guess.pos, guess.trail, guesses
    saveState()
    -- First back to where the wrong guess before this one began.
    local ok = true
    while ok and #trail > 0 do
      local p = trail[#trail]
      ok = goTo(p.x, p.y, p.z)
      if ok then trail[#trail] = nil end
    end
    ok = ok and goHome(goTo)
    if ok then
      face(2)
      ok = peripheral.hasType("front", "inventory")
    end
    if ok then
      airOnly, trail, otherGuesses = false, {}, {}
      atHome = true
      return true
    end
  end
  airOnly = false
  trail, otherGuesses = {}, {}
  job.lost = true
  return false
end

local function listenForStop()
  while true do
    local _, key = os.pullEvent("key")
    if key == keys.q and not stopRequested then
      stopRequested = true
      say("stopping")
    end
  end
end

-- Runs the job from the chest until it is done or Q is pressed.
local function runJob()
  local stopped = false
  enableAutostart()
  parallel.waitForAny(function()
    local ok, err = pcall(work)
    if not ok and err ~= STOP then error(err, 0) end
    stopped = not ok
  end, listenForStop)
  if not unload() then say("rest_stays") end
  saveState()
  disableAutostart()
  if stopped then
    if saving then say("resume_hint") end
    return
  end
  saving = false
  deleteState()
  if job.wet then say("wet") end
  say("done")
end

----------------------------------------------------------------------
-- Commands
----------------------------------------------------------------------

local SWITCHES = {
  yes = true, ["true"] = true, on = true, ja = true,
  no = false, ["false"] = false, off = false, nein = false,
}

-- Combines the config with arguments like "floors=3".
local function readOptions(arguments)
  local options, known, names = {}, {}, {}
  for _, setting in ipairs(SETTINGS) do
    if setting.arg then
      known[setting.key] = setting
      names[#names + 1] = setting.key
      options[setting.key] = config[setting.key]
    end
  end
  for _, argument in ipairs(arguments) do
    local key, value = argument:match("^%-*(%w+)=(.*)$")
    local setting = key and known[key:lower()]
    if not setting then error(t("bad_argument", argument, table.concat(names, ", ")), 0) end
    key = setting.key
    if type(setting.default) == "boolean" then
      local switch = SWITCHES[value:lower()]
      if switch == nil and not (setting.number and tonumber(value)) then
        error(t(setting.number and "bad_clear" or "bad_switch", key), 0)
      end
      if switch ~= nil then value = switch end
    end
    options[key] = value
  end
  for key, setting in pairs(known) do
    if setting.min and type(options[key]) ~= "boolean" then
      local n = tonumber(options[key])
      if not n or n < setting.min or n % 1 ~= 0 then error(t("bad_number", key, setting.min), 0) end
      if setting.max and n > setting.max then error(t("bad_maximum", key, setting.max), 0) end
      options[key] = n
    end
  end
  if options.material ~= "" and not options.material:find(":", 1, true) then
    options.material = "minecraft:" .. options.material
  end
  return options
end

-- Uses elevators if the chest in front of the turtle has one for every storey.
local function chooseElevators()
  local storeys = job.floors + (job.cellar and 1 or 0)
  if not job.elevators or storeys < 2 then return end
  local have = countInChest("elevator") + countKind("elevator")
  job.lift = have >= storeys
  if job.lift then
    say("elevators", storeys)
  elseif have > 0 then
    say("few_elevators", have, storeys)
  end
end

-- Creates job and plan and shows what is needed.
local function newJob(arguments)
  job = readOptions(arguments)
  chooseElevators()
  makePlan(job)
  pos.z = homeZ
  if plan.rooms < job.rooms then say("fewer_rooms", plan.rooms) end
  job.phase = #plan.passes > 0 and "dig" or "build"
  job.step, job.index = 1, 1
  say("house", job.width, job.depth, job.floors, job.height, t(job.cellar and "yes" or "no"), plan.rooms)
  local need = remaining()
  say("needs", need.main, need.main / 64, need.glass, need.torch, math.ceil(need.fuel / 80))
end

local function start(arguments)
  if loadState() then
    say("job_exists")
    return
  end
  readOptions(arguments)
  if not findChest() then
    say("no_chest_found")
    return
  end
  newJob(arguments)
  say("press_q")
  runJob()
end

-- Shows what the house needs and what is missing. Only turns to find the chest.
local function check(arguments)
  readOptions(arguments)
  local hasChest = findChest()
  newJob(arguments)
  if not hasChest then
    say("check_no_chest")
    return
  end
  job.main = chooseMaterial(false)
  showStock()
end

-- Shows the floor plan. The front door is at the bottom, like the turtle sees it.
local function showMap(arguments)
  job = readOptions(arguments)
  chooseElevators()
  makePlan(job)
  for z = plan.depth - 1, 0, -1 do
    local row = {}
    for x = plan.x1, plan.x2 do row[#row + 1] = plan.grid[z][x] end
    print(table.concat(row))
  end
end

local function resume()
  local state = loadState()
  if not state then
    disableAutostart()
    say("nothing_to_resume")
    return
  end
  say("resuming", VERSION)
  say("press_q")
  job = state.job
  makePlan(job)
  local found
  parallel.waitForAny(function() found = recover(state) end, listenForStop)
  saving = true
  saveState()
  if not found then
    disableAutostart()
    say("lost")
    return
  end
  runJob()
end

----------------------------------------------------------------------

local arguments = { ... }
local command = table.remove(arguments, 1)
if command == "start" then
  start(arguments)
elseif command == "check" then
  check(arguments)
elseif command == "map" then
  showMap(arguments)
elseif command == "resume" then
  resume()
elseif command == "forget" then
  deleteState()
  disableAutostart()
  say("forgotten")
else
  print("builder " .. VERSION)
  say("help", CONFIG_FILE)
end
