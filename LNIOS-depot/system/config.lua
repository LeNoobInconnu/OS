local fs = require("filesystem")
local serialization = require("serialization")

local Config = {}
local path = "/LNI/Config/settings.cfg"
local previousInstallPath = "/home/LeNoobInconnuOS/config/settings.cfg"
local legacyPath = "/home/LeNoobInconnu/config/settings.cfg"

local defaults = {
  version = "1",
  wallpaper = 0x8CCBFA,
  accent = 0x0078D7,
  username = "Administrateur",
  accountUsername = "local",
  language = "fr",
  timezoneOffset = 0,
  storeRepository = "LeNoobInconnu/OS",
  desktopIcons = {}
}

local values = {}

local function copyDefaults()
  values = {}
  for key, value in pairs(defaults) do values[key] = value end
end

function Config.load()
  copyDefaults()
  local source = fs.exists(path) and path
    or (fs.exists(path .. ".bak") and path .. ".bak")
    or (fs.exists(previousInstallPath) and previousInstallPath) or legacyPath
  if fs.exists(source) then
    local file, err = io.open(source, "r")
    if not file then return nil, err end
    local raw = file:read("*a")
    file:close()
    local ok, loaded = pcall(serialization.unserialize, raw)
    if not ok or type(loaded) ~= "table" then
      -- Fichier abîmé : le mettre de côté et démarrer avec les réglages par défaut.
      fs.remove(source .. ".corrupt")
      fs.rename(source, source .. ".corrupt")
      return true
    end
    for key, value in pairs(loaded) do
      -- La version vient toujours du code, jamais de l'ancien fichier.
      if key ~= "version" and type(value) == type(defaults[key]) then values[key] = value end
    end
  end
  return true
end

function Config.save()
  fs.makeDirectory(fs.path(path))
  local temporary, backup = path .. ".tmp", path .. ".bak"
  local file, err = io.open(temporary, "w")
  if not file then return nil, err end
  local written, writeError = file:write(serialization.serialize(values))
  file:close()
  if not written then return nil, writeError end
  if fs.exists(path) then
    fs.remove(backup)
    local saved, saveError = fs.rename(path, backup)
    if not saved then return nil, saveError end
  end
  local moved, moveError = fs.rename(temporary, path)
  if not moved then return nil, moveError end
  fs.remove(backup)
  return true
end

function Config.get(key)
  if key then return values[key] end
  return values
end

function Config.set(key, value)
  if defaults[key] == nil then return nil, "Paramètre inconnu : " .. tostring(key) end
  if key == "language" and value ~= "fr" and value ~= "en" then
    return nil, "Langue non prise en charge : " .. tostring(value)
  end
  values[key] = value
  return Config.save()
end

Config.load()
return Config
