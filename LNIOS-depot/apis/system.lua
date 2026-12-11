local computer = require("computer")
local filesystem = require("filesystem")

local SystemAPI = {}
local readableSettings = {
  version = true,
  wallpaper = true,
  accent = true,
  timezoneOffset = true
}

local function copyLibrary(library)
  local copy = {}
  for key, value in pairs(library) do copy[key] = value end
  return copy
end

local function readOnly(values)
  return setmetatable({}, {
    __index = values,
    __newindex = function()
      error("L'API système est en lecture seule.", 2)
    end,
    __metatable = false
  })
end

local function ensureDirectory(path)
  if filesystem.exists(path) then
    if filesystem.isDirectory(path) then return true end
    return nil, "Le chemin de données n'est pas un dossier."
  end
  local parent = filesystem.path(path)
  if parent and parent ~= "" and parent ~= path then
    local created, createError = ensureDirectory(parent)
    if not created then return nil, createError end
  end
  local created, createError = filesystem.makeDirectory(path)
  if not created and not filesystem.isDirectory(path) then return nil, createError end
  return true
end

function SystemAPI.create(manifest, config, appDirectory)
  local message
  local account = type(config.accountUsername) == "string"
    and config.accountUsername:match("^[a-z0-9_-]+$") and config.accountUsername or "local"
  local appId = type(manifest.id) == "string" and manifest.id:match("^[a-z0-9_-]+$")
    and manifest.id or "unknown"
  local dataDirectory = "/LNI/Users/" .. account .. "/Apps/" .. appId
  local api = {
    app = readOnly({
      id = manifest.id,
      name = manifest.name,
      version = manifest.version,
      category = manifest.category
    }),
    osVersion = config.version
  }

  api.getTime = function()
    return os.date("%H:%M:%S")
  end

  api.getSetting = function(key)
    if not readableSettings[key] then return nil, "Réglage non exposé par l'API." end
    local value = config[key]
    if type(value) == "table" then return nil end
    return value
  end

  api.getUptime = function()
    return computer.uptime()
  end

  api.readAsset = function(name)
    if type(name) ~= "string" or name:sub(1, 1) == "/" or name:find("\\", 1, true) then
      return nil, "Chemin de ressource invalide."
    end
    for part in name:gmatch("[^/]+") do
      if part == "." or part == ".." then return nil, "Chemin de ressource invalide." end
    end
    local path = appDirectory .. "/" .. name
    if filesystem.isDirectory(path) then return nil, "La ressource n'est pas un fichier." end
    local file, err = io.open(path, "rb")
    if not file then return nil, err end
    local contents, readError = file:read("*a")
    file:close()
    if not contents then return nil, readError end
    return contents
  end

  local function validDataName(name)
    return type(name) == "string" and #name > 0 and #name <= 64
      and name:match("^[%w_.-]+$") ~= nil and name ~= "." and name ~= ".."
      and name:sub(1, 1) ~= "."
  end

  api.readData = function(name)
    if not validDataName(name) then return nil, "Nom de fichier invalide." end
    local file, err = io.open(dataDirectory .. "/" .. name, "rb")
    if not file then return nil, err end
    local contents, readError = file:read("*a")
    file:close()
    if not contents then return nil, readError end
    if #contents > 65536 then return nil, "Fichier de données trop volumineux." end
    return contents
  end

  api.writeData = function(name, contents)
    if not validDataName(name) then return nil, "Nom de fichier invalide." end
    if type(contents) ~= "string" or #contents > 65536 then
      return nil, "Les données doivent contenir au maximum 64 Ko."
    end
    local created, createError = ensureDirectory(dataDirectory)
    if not created then
      return nil, createError or "Création du dossier de données impossible."
    end
    local temporary = dataDirectory .. "/." .. name .. ".tmp"
    local file, openError = io.open(temporary, "wb")
    if not file then return nil, openError end
    local written, writeError = file:write(contents)
    file:close()
    if not written then filesystem.remove(temporary); return nil, writeError end
    local target = dataDirectory .. "/" .. name
    if filesystem.exists(target) then
      local backup = target .. ".bak"
      if filesystem.exists(backup) then
        local removed, removeError = filesystem.remove(backup)
        if not removed then filesystem.remove(temporary); return nil, removeError end
      end
      local saved, saveError = filesystem.rename(target, backup)
      if not saved then filesystem.remove(temporary); return nil, saveError end
    end
    local moved, moveError = filesystem.rename(temporary, target)
    if not moved then
      if filesystem.exists(target .. ".bak") then filesystem.rename(target .. ".bak", target) end
      filesystem.remove(temporary)
      return nil, moveError
    end
    if filesystem.exists(target .. ".bak") then filesystem.remove(target .. ".bak") end
    return true
  end

  api.listData = function()
    if not filesystem.exists(dataDirectory) then return {} end
    local iterator, listError = filesystem.list(dataDirectory)
    if not iterator then return nil, listError end
    local names = {}
    for entry in iterator do
      local name = entry:gsub("/$", "")
      if validDataName(name) and not filesystem.isDirectory(dataDirectory .. "/" .. name) then
        names[#names + 1] = name
      end
    end
    table.sort(names)
    return names
  end

  api.removeData = function(name)
    if not validDataName(name) then return nil, "Nom de fichier invalide." end
    local path = dataDirectory .. "/" .. name
    if not filesystem.exists(path) then return true end
    return filesystem.remove(path)
  end

  api.notify = function(value)
    message = tostring(value)
    return message
  end

  api.getNotification = function()
    return message
  end

  return readOnly(api)
end

function SystemAPI.environment(api)
  local unicode = copyLibrary(require("unicode"))
  return {
    assert = assert,
    error = error,
    ipairs = ipairs,
    pairs = pairs,
    next = next,
    pcall = pcall,
    select = select,
    tonumber = tonumber,
    tostring = tostring,
    type = type,
    math = copyLibrary(math),
    string = copyLibrary(string),
    table = copyLibrary(table),
    unicode = unicode,
    api = api
  }
end

function SystemAPI.gui(gui)
  return {
    width = gui.width,
    height = gui.height,
    text = function(_, ...) return gui:text(...) end,
    fill = function(_, ...) return gui:fill(...) end,
    createButton = function(_, ...) return gui:createButton(...) end
  }
end

return SystemAPI
