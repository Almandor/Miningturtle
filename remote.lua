-- remote.lua  Remote control for miner.lua (CC: Tweaked, Minecraft 1.21.1)
-- Version 0.2: shows where the mining turtle is and what it does, calls it back,
--              starts new jobs with a menu
--
-- Runs on a pocket computer or computer with a wireless modem. One ender modem, in the turtle
-- or here, is enough for unlimited range. The turtle needs miner.lua 0.8 or newer,
-- for the menu 0.9.
--
-- Radio protocol, plain tables with protocol = "miner_radio":
--   turtle -> remote  kind = "status", id, name, phase, called, activity, problem,
--                     ahead, right, up (seen from the chest), fuel, ores,
--                     proposal (sizes for the menu, only while it can be started),
--                     resumable, token (of the last start it received)
--   remote -> turtle  kind = "command", to = id, command = "home", "continue" or
--                     "start" with length, side, depth, direction, token

local VERSION = "0.2"
local PROTOCOL = "miner_radio"
local COMMAND_CHANNEL = 4271   -- remote -> turtle
local STATUS_CHANNEL = 4272    -- turtle -> remote
local MODEMS = { "computercraft:wireless_modem_advanced", "computercraft:wireless_modem_normal" }
local LOST_CONTACT = 6         -- seconds without a status

local TEXTS = {
  en = {
    searching = "Looking for turtles...",
    hint = "The turtle must be in a loaded area and run miner.",
    distance = "Distance: %d blocks", other_dimension = "In another dimension",
    from_chest = "Seen from the chest:",
    ahead = "%d ahead", behind = "%d back", right = "%d right", left = "%d left",
    above = "%d up", below = "%d down", at_chest = "right beside it",
    fuel = "Fuel %s  Ores %d",
    contact = "Contact: ok", no_contact = "No contact for %s",
    sending = "Sending...", will_send = "Sent on next contact",
    home = "[H] Come home", continue = "[C] Continue", next = "[N] Next turtle", quit = "[Q] Quit",
    start = "[S] New job", go = "[Enter] Start", back = "[Q] Back",
    menu = "New job", menu_hint = "Up/down: select, type a number, left/right: change",
    replaces = "Replaces the unfinished job.",
    fields = { length = "Main tunnel", side = "Side tunnels", depth = "Depth", direction = "To" },
    directions = { away = "away", right = "right", left = "left", back = "back" },
    seen = "Seen with the chest behind you.",
  },
  de = {
    searching = "Suche Turtles...",
    hint = "Die Turtle muss in einem geladenen Gebiet sein und miner laufen.",
    distance = "Entfernung: %d Bloecke", other_dimension = "In anderer Dimension",
    from_chest = "Von der Kiste aus:",
    ahead = "%d vor", behind = "%d zurueck", right = "%d rechts", left = "%d links",
    above = "%d hoch", below = "%d tief", at_chest = "direkt daneben",
    fuel = "Treibstoff %s Erze %d",
    contact = "Kontakt: ok", no_contact = "Kein Kontakt seit %s",
    sending = "Sende...", will_send = "Wird bei Kontakt gesendet",
    home = "[H] Zurueckrufen", continue = "[C] Weitermachen", next = "[N] Naechste", quit = "[Q] Ende",
    start = "[S] Neuer Auftrag", go = "[Enter] Start", back = "[Q] Zurueck",
    menu = "Neuer Auftrag", menu_hint = "Hoch/runter: Zeile, Zahl tippen, links/rechts: aendern",
    replaces = "Ersetzt den offenen Auftrag.",
    fields = { length = "Haupttunnel", side = "Seitengaenge", depth = "Tiefe", direction = "Nach" },
    directions = { away = "geradeaus", right = "rechts", left = "links", back = "hinten" },
    seen = "Mit der Kiste im Ruecken.",
  },
}

local function findModem()
  return peripheral.find("modem", function(_, m) return m.isWireless() end)
end

local modem = findModem()
if not modem and pocket then
  -- Takes a modem from the player's inventory, if there is one.
  pcall(pocket.equipBack)
  sleep(0.5)
  modem = findModem()
end
if not modem then
  print("No wireless modem / Kein Funkmodem.")
  print("Put one into your inventory and start again.")
  return
end
modem.open(STATUS_CHANNEL)

local turtles, order = {}, {}  -- by id; ids in the order they were found
local selected = 1
local buttons = {}             -- screen line -> key or field number, for clicks
local menu                     -- the open start menu: { values, field, fresh }

local FIELDS = { "length", "side", "depth", "direction" }
local DIRECTIONS = { "away", "right", "back", "left" }

local function current() return turtles[order[selected]] end

local function sendCommand(turtle)
  turtle.sentAt = os.clock()
  local message = {}
  for key, value in pairs(turtle.pending) do message[key] = value end
  message.protocol, message.kind, message.to = PROTOCOL, "command", turtle.status.id
  modem.transmit(COMMAND_CHANNEL, STATUS_CHANNEL, message)
end

-- True if the status shows that the command has arrived or makes no sense any more.
local function isSettled(pending, status)
  local working = status.phase == "working"
  if pending.command == "start" then return working or status.token == pending.token end
  if pending.command == "home" then return status.called or not working end
  return not status.called and not status.resumable
end

local function receive(message, distance)
  if type(message) ~= "table" or message.protocol ~= PROTOCOL or message.kind ~= "status" then return end
  local turtle = turtles[message.id]
  if not turtle then
    turtle = {}
    turtles[message.id] = turtle
    order[#order + 1] = message.id
  end
  turtle.status, turtle.distance, turtle.seen = message, distance, os.clock()
  if turtle.pending then
    -- Repeated until the status shows that the command has arrived.
    if isSettled(turtle.pending, message) then
      turtle.pending = nil
    elseif os.clock() - turtle.sentAt >= 1 then
      sendCommand(turtle)
    end
  end
end

local function duration(seconds)
  if seconds < 60 then return ("%d s"):format(seconds) end
  if seconds < 3600 then return ("%d min"):format(seconds / 60) end
  return ("%d h"):format(seconds / 3600)
end

local function color(name)
  term.setTextColor(term.isColor() and colors[name] or colors.white)
end

-- Writes the buttons at the bottom, also clickable on an advanced computer.
local function drawButtons(lines)
  local _, height = term.getSize()
  color("lightBlue")
  for i, line in ipairs(lines) do
    local y = height - #lines + i
    term.setCursorPos(1, y)
    term.clearLine()
    term.write(line[2])
    buttons[y] = line[1]
  end
end

local function drawMenu(turtle, text)
  color("yellow")
  print(turtle.status.name)
  print(text.menu)
  print()
  for i, field in ipairs(FIELDS) do
    local value = menu.values[field]
    if field == "direction" then value = text.directions[value] or value end
    local _, y = term.getCursorPos()
    buttons[y] = i
    color(i == menu.field and "lime" or "white")
    print(("%s %-12s %s"):format(i == menu.field and ">" or " ", text.fields[field],
      value .. (i == menu.field and field ~= "direction" and "_" or "")))
  end
  print()
  color("white")
  print(text.seen)
  print()
  print(text.menu_hint)
  if turtle.status.called or turtle.status.resumable then
    print()
    color("orange")
    print(text.replaces)
  end
  drawButtons({ { "enter", text.go }, { "q", text.back } })
end

local function draw()
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  buttons = {}
  local turtle = current()
  local text = TEXTS[turtle and turtle.status.language] or TEXTS.en
  if menu then return drawMenu(turtle, text) end
  color("yellow")
  if not turtle then
    print("Miner remote " .. VERSION)
    color("white")
    print()
    print(text.searching)
    print()
    print(text.hint)
  else
    local s = turtle.status
    local age = os.clock() - turtle.seen
    local contact = age < LOST_CONTACT
    print(s.name .. (#order > 1 and (" (%d/%d)"):format(selected, #order) or ""))
    color(contact and "lime" or "red")
    print(contact and text.contact or text.no_contact:format(duration(age)))
    color("white")
    print()
    print(s.activity)
    if s.problem then
      color("orange")
      print(s.problem)
      color("white")
    end
    print()
    print(turtle.distance and text.distance:format(turtle.distance + 0.5) or text.other_dimension)
    if s.ahead then
      local parts = {}
      local function add(value, positive, negative)
        if value ~= 0 then
          parts[#parts + 1] = text[value > 0 and positive or negative]:format(math.abs(value))
        end
      end
      add(s.ahead, "ahead", "behind")
      add(s.right, "right", "left")
      add(s.up, "above", "below")
      print(text.from_chest)
      print(#parts > 0 and table.concat(parts, ", ") or text.at_chest)
    end
    print(text.fuel:format(tostring(s.fuel), s.ores))
    if turtle.pending then
      color("orange")
      print(contact and text.sending or text.will_send)
    end
  end

  local lines = {}
  if turtle then
    local s = turtle.status
    if s.phase == "working" and not s.called then lines[#lines + 1] = { "h", text.home } end
    if s.called or s.resumable then lines[#lines + 1] = { "c", text.continue } end
    if s.proposal then lines[#lines + 1] = { "s", text.start } end
    if #order > 1 then lines[#lines + 1] = { "n", text.next } end
  end
  lines[#lines + 1] = { "q", text.quit }
  drawButtons(lines)
end

local function openMenu(proposal)
  menu = { field = 1, fresh = true, values = {
    length = tostring(proposal.length), side = tostring(proposal.side),
    depth = tostring(proposal.depth),
    direction = proposal.direction == "auto" and "away" or proposal.direction,
  } }
end

local function selectField(number)
  menu.field, menu.fresh = (number - 1) % #FIELDS + 1, true
end

local function changeField(step)
  local field = FIELDS[menu.field]
  if field == "direction" then
    local index = step > 0 and 0 or 1
    for i, name in ipairs(DIRECTIONS) do
      if name == menu.values.direction then index = i end
    end
    menu.values.direction = DIRECTIONS[(index + step - 1) % #DIRECTIONS + 1]
  else
    menu.values[field] = tostring(math.max(0, (tonumber(menu.values[field]) or 0) + step))
    menu.fresh = true
  end
end

local function startJob(turtle)
  for i, field in ipairs(FIELDS) do
    if menu.values[field] == "" then return selectField(i) end
  end
  turtle.pending = { command = "start", token = os.getComputerID() .. "-" .. os.epoch("utc") }
  for field, value in pairs(menu.values) do turtle.pending[field] = value end
  menu = nil
  sendCommand(turtle)
end

-- Handles a typed character, a click or a special key in the menu.
local function pressInMenu(key)
  local field = FIELDS[menu.field]
  if type(key) == "number" then
    -- A second click on the direction changes it.
    if key == menu.field and field == "direction" then changeField(1) else selectField(key) end
  elseif key == "q" then
    menu = nil
  elseif key == "enter" then
    startJob(current())
  elseif key == "up" then
    selectField(menu.field - 1)
  elseif key == "down" then
    selectField(menu.field + 1)
  elseif key == "left" then
    changeField(-1)
  elseif key == "right" then
    changeField(1)
  elseif field ~= "direction" then
    -- The first digit replaces the old number.
    local value = menu.fresh and "" or menu.values[field]
    if key == "backspace" then
      menu.values[field], menu.fresh = menu.values[field]:sub(1, -2), false
    elseif key and key:find("^%d$") and #value < 4 then
      menu.values[field], menu.fresh = value .. key, false
    end
  end
end

-- Returns true to quit.
local function press(key)
  if menu then return pressInMenu(key) end
  local turtle = current()
  if key == "q" then return true end
  if key == "n" and #order > 0 then
    selected = selected % #order + 1
  elseif turtle and key == "s" and turtle.status.proposal then
    openMenu(turtle.status.proposal)
  elseif turtle and (key == "h" or key == "c") then
    turtle.pending = { command = key == "h" and "home" or "continue" }
    sendCommand(turtle)
  end
end

local SPECIAL_KEYS = {
  [keys.up] = "up", [keys.down] = "down", [keys.tab] = "down", [keys.left] = "left",
  [keys.right] = "right", [keys.backspace] = "backspace",
  [keys.enter] = "enter", [keys.numPadEnter] = "enter",
}

draw()
local timer = os.startTimer(1)
while true do
  local event, p1, _, p3, message, distance = os.pullEvent()
  local quit
  if event == "modem_message" then
    receive(message, distance)
  elseif event == "timer" and p1 == timer then
    timer = os.startTimer(1)
  elseif event == "char" then
    quit = press(p1:lower())
  elseif event == "key" and menu then
    pressInMenu(SPECIAL_KEYS[p1])
  elseif event == "mouse_click" then
    quit = press(buttons[p3])
  end
  if quit then break end
  draw()
end
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
