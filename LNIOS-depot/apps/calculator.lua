local Calculator = {
  id = "calculator",
  name = "Calculatrice",
  shortName = "Calculatrice",
  symbol = "CAL",
  version = "1.0",
  description = "Calculatrice simple avec les quatre operations."
}

function Calculator.createState()
  return {display = "0", accumulator = nil, operator = nil, replaceDisplay = true}
end

function Calculator.draw(gui, window, state)
  local x, y, width = window.x, window.y, window.width
  gui:text(x + 2, y + 2, "Calculatrice", 0x9FE5FF, nil, width - 4)
  gui:fill(x + 2, y + 3, width - 4, 1, 0x10273C)
  gui:text(x + width - 3 - #state.display, y + 3, state.display, 0xFFFFFF, 0x10273C, width - 6)

  local keys = {
    {"7", "8", "9", "/"},
    {"4", "5", "6", "*"},
    {"1", "2", "3", "-"},
    {"C", "0", ".", "+"},
    {"=", "", "", ""}
  }
  local gridWidth = width - 4
  local buttonWidth = math.max(1, math.floor(gridWidth / 4))
  for row, values in ipairs(keys) do
    for column, label in ipairs(values) do
      if label ~= "" then
        local buttonX = x + 2 + (column - 1) * buttonWidth
        local cellWidth = column == 4 and (x + width - 2 - buttonX) or buttonWidth
        gui:createButton(buttonX, y + 4 + (row - 1) * 2, cellWidth, "[" .. label .. "]", false)
      end
    end
  end
end

local function calculate(state)
  local current = tonumber(state.display)
  if not current or state.accumulator == nil or not state.operator then return end
  if state.operator == "+" then
    current = state.accumulator + current
  elseif state.operator == "-" then
    current = state.accumulator - current
  elseif state.operator == "*" then
    current = state.accumulator * current
  elseif state.operator == "/" then
    if current == 0 then
      state.display = "Erreur: division par zero"
      state.accumulator, state.operator = nil, nil
      state.replaceDisplay = true
      return
    end
    current = state.accumulator / current
  end
  state.display = tostring(current)
  state.accumulator, state.operator = nil, nil
  state.replaceDisplay = true
end

local function press(state, key)
  if key:match("^%d$") then
    if state.replaceDisplay or state.display == "0" or state.display:sub(1, 7) == "Erreur:" then
      state.display = key
    else
      state.display = state.display .. key
    end
    state.replaceDisplay = false
  elseif key == "." then
    if state.replaceDisplay then state.display, state.replaceDisplay = "0", false end
    if not state.display:find(".", 1, true) then state.display = state.display .. "." end
  elseif key == "C" then
    state.display, state.accumulator, state.operator, state.replaceDisplay = "0", nil, nil, true
  elseif key == "=" then
    calculate(state)
  else
    local value = tonumber(state.display)
    if value then
      if state.accumulator ~= nil and state.operator then
        if state.replaceDisplay then
          state.operator = key
          return
        end
        calculate(state)
      end
      state.accumulator = tonumber(state.display) or value
      state.operator = key
      state.replaceDisplay = true
    end
  end
end

function Calculator.onTouch(window, x, y)
  local row = math.floor((y - 4) / 2) + 1
  if row < 1 or row > 5 then return end
  local gridWidth = window.width - 4
  local buttonWidth = math.max(1, math.floor(gridWidth / 4))
  local column = math.floor((x - 2) / buttonWidth) + 1
  if column < 1 or column > 4 then return end
  local keys = {
    {"7", "8", "9", "/"},
    {"4", "5", "6", "*"},
    {"1", "2", "3", "-"},
    {"C", "0", ".", "+"},
    {"=", "", "", ""}
  }
  local key = keys[row][column]
  if key and key ~= "" then press(window.state, key) end
end

return Calculator
