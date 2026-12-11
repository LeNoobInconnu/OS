local Notepad = {
  shortName = "Notes",
  symbol = "TXT"
}

function Notepad.createState()
  return {
    filename = "notes.txt",
    text = "",
    mode = "text",
    message = "Nouveau document"
  }
end

local function save(state, api)
  local saved, saveError = api.writeData(state.filename, state.text)
  state.message = saved and "Document enregistré." or tostring(saveError)
end

local function open(state, api)
  local contents, readError = api.readData(state.filename)
  if not contents then
    state.message = tostring(readError or "Document introuvable.")
    return
  end
  state.text = contents
  state.message = "Document ouvert."
end

function Notepad.draw(gui, window, state)
  local x, y, width, height = window.x, window.y, window.width, window.height
  local nameButtonWidth = math.min(12, math.max(7, math.floor((width - 10) / 4)))
  gui:createButton(x + 2, y + 2, nameButtonWidth,
    state.mode == "filename" and "[Nom*]" or "[Nom]", state.mode == "filename")
  gui:createButton(x + 3 + nameButtonWidth, y + 2, nameButtonWidth, "[Ouvrir]", false)
  gui:createButton(x + 4 + nameButtonWidth * 2, y + 2, nameButtonWidth, "[Enregistrer]", false)
  gui:text(x + 2, y + 3, state.filename .. (state.mode == "filename" and "_" or ""),
    0x9FE5FF, nil, width - 4)

  local lines = {}
  for line in (state.text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  local visible = math.max(1, height - 8)
  local first = math.max(1, #lines - visible + 1)
  for index = 1, visible do
    local line = lines[first + index - 1]
    if line then gui:text(x + 2, y + 4 + index, line, 0xFFFFFF, nil, width - 4) end
  end
  gui:text(x + 2, y + height - 2, state.message or "Tapez pour modifier le document.",
    0x9FE5FF, nil, width - 4)
end

function Notepad.onTouch(window, x, y, api)
  local state = window.state
  local width = window.width
  local nameButtonWidth = math.min(12, math.max(7, math.floor((width - 10) / 4)))
  if y == 2 and x >= 2 and x < 2 + nameButtonWidth then
    state.mode = "filename"
    state.message = "Saisissez le nom du fichier, puis cliquez sur Ouvrir ou Enregistrer."
  elseif y == 2 and x >= 3 + nameButtonWidth and x < 3 + nameButtonWidth * 2 then
    state.mode = "text"
    open(state, api)
  elseif y == 2 and x >= 4 + nameButtonWidth * 2 and x < 4 + nameButtonWidth * 3 then
    state.mode = "text"
    save(state, api)
  elseif y >= 5 and y < window.height - 2 then
    state.mode = "text"
  end
end

function Notepad.onKey(window, char, code, api)
  local state = window.state
  if code == 60 then
    open(state, api)
  elseif code == 61 then
    save(state, api)
  elseif char == 13 or code == 28 then
    if state.mode == "filename" then
      state.mode = "text"
    else
      state.text = state.text .. "\n"
    end
  elseif char == 8 or code == 14 then
    if state.mode == "filename" then
      state.filename = unicode.sub(state.filename, 1, math.max(0, unicode.len(state.filename) - 1))
    else
      state.text = unicode.sub(state.text, 1, math.max(0, unicode.len(state.text) - 1))
    end
  elseif type(char) == "number" and char >= 32 and char <= 0x10FFFF then
    if state.mode == "filename" then
      if unicode.len(state.filename) < 64 then state.filename = state.filename .. unicode.char(char) end
    elseif #state.text < 65536 then
      state.text = state.text .. unicode.char(char)
    else
      state.message = "Limite du document atteinte (64 Ko)."
    end
  end
end

return Notepad
