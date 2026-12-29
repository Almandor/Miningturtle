-- remote.lua  Remote control for miner.lua (CC: Tweaked, Minecraft 1.21.1)
-- Version 0.1: shows where the mining turtle is and what it does, calls it back
--
-- Runs on a pocket computer with a wireless modem. One ender modem, in the turtle
-- or here, is enough for unlimited range. The turtle needs miner.lua 0.8 or newer.
--
-- Radio protocol, plain tables with protocol = "miner_radio":
--   turtle -> remote  kind = "status", id, name, phase, called, activity, problem,
--                     ahead, right, up (seen from the chest), fuel, ores
--   remote -> turtle  kind = "command", to = id, command = "home" or "continue"

local VERSION = "0.1"
local PROTOCOL = "miner_radio"
local COMMAND_CHANNEL = 4271   -- remote -> turtle
local STATUS_CHANNEL = 4272    -- turtle -> remote
local MODEMS = { "computercraft:wireless_modem_advanced", "computercraft:wireless_modem_normal" }
local LOST_CONTACT = 6         -- seconds without a status

local TEXTS = {
  en = {
    searching = "Looking for turtles...",
    hint = "The turtle must be in a loaded area and run miner 0.8.",
    distance = "Distance: %d blocks", other_dimension = "In another dimension",
    from_chest = "Seen from the chest:",
    ahead = "%d ahead", behind = "%d back", right = "%d right", left = "%d left",
    above = "%d up", below = "%d down", at_chest = "right beside it",
    fuel = "Fuel %s  Ores %d",
    contact = "Contact: ok", no_contact = "No contact for %s",
    sending = "Sending...", will_send = "Sent on next contact",
    home = "[H] Come home", continue = "[C] Continue", next = "[N] Next turtle", quit = "[Q] Quit",
  },
  de = {
    searching = "Suche Turtles...",
    hint = "Die Turtle muss in einem geladenen Gebiet sein, mit miner 0.8.",
    distance = "Entfernung: %d Bloecke", other_dimension = "In anderer Dimension",
    from_chest = "Von der Kiste aus:",
    ahead = "%d vor", behind = "%d zurueck", right = "%d rechts", left = "%d links",
    above = "%d hoch", below = "%d tief", at_chest = "direkt daneben",
    fuel = "Treibstoff %s Erze %d",
    contact = "Kontakt: ok", no_contact = "Kein Kontakt seit %s",
    sending = "Sende...", will_send = "Wird bei Kontakt gesendet",
    home = "[H] Zurueckrufen", continue = "[C] Weitermachen", next = "[N] Naechste", quit = "[Q] Ende",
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
local buttons = {}             -- screen line -> key, for clicks

local function current() return turtles[order[selected]] end

local function sendCommand(turtle)
  turtle.sentAt = os.clock()
  modem.transmit(COMMAND_CHANNEL, STATUS_CHANNEL, {
    protocol = PROTOCOL, kind = "command", to = turtle.status.id, command = turtle.pending,
  })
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
    local works = message.phase == "working" or message.phase == "parked"
    if not works or message.called == (turtle.pending == "home") then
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

local function draw()
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  buttons = {}
  local turtle = current()
  local text = TEXTS[turtle and turtle.status.language] or TEXTS.en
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

  -- Buttons at the bottom, also clickable on an advanced pocket computer.
  local lines = {}
  if turtle then
    local s = turtle.status
    if s.phase == "working" and not s.called then lines[#lines + 1] = { "h", text.home } end
    if s.called then lines[#lines + 1] = { "c", text.continue } end
    if #order > 1 then lines[#lines + 1] = { "n", text.next } end
  end
  lines[#lines + 1] = { "q", text.quit }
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

-- Returns true to quit.
local function press(key)
  local turtle = current()
  if key == "q" then return true end
  if key == "n" and #order > 0 then
    selected = selected % #order + 1
  elseif turtle and (key == "h" or key == "c") then
    turtle.pending = key == "h" and "home" or "continue"
    sendCommand(turtle)
  end
end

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
  elseif event == "mouse_click" then
    quit = press(buttons[p3])
  end
  if quit then break end
  draw()
end
term.setTextColor(colors.white)
term.clear()
term.setCursorPos(1, 1)
