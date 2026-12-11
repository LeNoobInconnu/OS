local component = require("component")
local computer = require("computer")
local event = require("event")
local filesystem = require("filesystem")
local unicode = require("unicode")
local serialization = require("serialization")
local Crypto = require("System.crypto")
local Remote = require("System.remote")

local ROOT = "/LNI"
local LICENSE_PATH = ROOT .. "/Config/license.key"
local USERS_PATH = ROOT .. "/Users/users.db"
local gpu = component.gpu

local Account = {}

local function loadSerialized(path)
  local file = io.open(path, "r")
  if not file then return nil end
  local contents = file:read("*a")
  file:close()
  if not contents then return nil end
  local ok, value = pcall(serialization.unserialize, contents)
  return ok and type(value) == "table" and value or nil
end

local function saveSerialized(path, value)
  local parent = filesystem.path(path)
  local created, createError = filesystem.makeDirectory(parent)
  if not created and not filesystem.isDirectory(parent) then
    return nil, tostring(createError or "Création du dossier impossible.")
  end
  local temporary = path .. ".tmp"
  local file, openError = io.open(temporary, "w")
  if not file then return nil, openError end
  local written, writeError = file:write(serialization.serialize(value))
  file:close()
  if not written then filesystem.remove(temporary); return nil, writeError end
  if filesystem.exists(path) then
    if filesystem.exists(path .. ".bak") then
      local removed, removeError = filesystem.remove(path .. ".bak")
      if not removed then filesystem.remove(temporary); return nil, removeError end
    end
    local saved, saveError = filesystem.rename(path, path .. ".bak")
    if not saved then filesystem.remove(temporary); return nil, saveError end
  end
  local moved, moveError = filesystem.rename(temporary, path)
  if not moved then
    if filesystem.exists(path .. ".bak") then filesystem.rename(path .. ".bak", path) end
    return nil, moveError
  end
  if filesystem.exists(path .. ".bak") then filesystem.remove(path .. ".bak") end
  return true
end

local function licenseKey()
  local license = loadSerialized(LICENSE_PATH)
  return license and license.key or nil
end

local function draw(username, displayName, password, focus, message, language)
  local width, height = gpu.getResolution()
  local english = language == "en"
  gpu.setBackground(0x10273C)
  gpu.fill(1, 1, width, height, " ")
  gpu.setBackground(0x1675C5)
  gpu.fill(1, 1, width, 3, " ")
  gpu.setForeground(0xFFFFFF)
  gpu.set(2, 2, english and "LNI OS  |  Sign in" or "LNI OS  |  Connexion")
  local cardWidth = math.min(48, width - 4)
  local cardX = math.floor((width - cardWidth) / 2) + 1
  local cardY = math.max(5, math.floor((height - 15) / 2))
  gpu.setBackground(0x153B5A)
  gpu.fill(cardX, cardY, cardWidth, 15, " ")
  gpu.setBackground(0x153B5A)
  gpu.setForeground(0x9FE5FF)
  gpu.set(math.floor((width - 5) / 2), cardY + 1, "[ LNI ]")
  gpu.setForeground(0xFFFFFF)
  gpu.set(math.floor((width - unicode.len(displayName)) / 2), cardY + 3, displayName)
  local userLabel = focus == "username" and ">" or " "
  local passLabel = focus == "password" and ">" or " "
  gpu.setBackground(focus == "username" and 0x07549A or 0x204D70)
  gpu.fill(cardX + 3, cardY + 5, cardWidth - 6, 1, " ")
  gpu.setForeground(0xFFFFFF)
  gpu.set(cardX + 4, cardY + 5,
    userLabel .. " " .. (username ~= "" and username or (english and "Username" or "Nom d'utilisateur")))
  gpu.setBackground(focus == "password" and 0x07549A or 0x204D70)
  gpu.fill(cardX + 3, cardY + 7, cardWidth - 6, 1, " ")
  gpu.setForeground(0xFFFFFF)
  gpu.set(cardX + 4, cardY + 7, passLabel .. " " .. string.rep("*", unicode.len(password)))
  gpu.setBackground(0x1675C5)
  gpu.fill(cardX + 3, cardY + 10, cardWidth - 6, 1, " ")
  gpu.setForeground(0xFFFFFF)
  local submit = english and "Sign in" or "Se connecter"
  gpu.set(cardX + math.max(4, math.floor(cardWidth / 2) - math.floor(unicode.len(submit) / 2)),
    cardY + 10, submit)
  gpu.setBackground(0x153B5A)
  gpu.setForeground(message and 0xFFB4B4 or 0xB9E4FF)
  local hint = english and "Enter to continue · Esc to quit" or "Entrée pour continuer · Échap pour quitter"
  local clipped = unicode.sub(tostring(message or hint), 1, cardWidth - 4)
  gpu.set(cardX + 2, cardY + 13, clipped)
  gpu.setBackground(0x10273C)
end

local function rememberUser(username, displayName)
  local database = loadSerialized(USERS_PATH) or {users = {}}
  if type(database.users) ~= "table" then database.users = {} end
  local found = false
  for _, user in ipairs(database.users) do
    if type(user) == "table" and user.username == username then
      user.displayName, user.licenseKey = displayName, nil
      found = true
      break
    end
  end
  if not found then
    database.users[#database.users + 1] = {
      username = username, displayName = displayName,
      createdAt = os.date("%Y-%m-%d %H:%M:%S")
    }
  end
  return saveSerialized(USERS_PATH, database)
end

function Account.register(username, displayName, password, key)
  if type(username) ~= "string" or not username:lower():match("^[a-z0-9_-]+$")
    or #username < 3 or #username > 32 then
    return nil, "Le nom doit contenir 3 à 32 lettres, chiffres, _ ou -."
  end
  if type(displayName) ~= "string" or displayName:match("^%s*$")
    or #displayName > 64 or displayName:find("%c") then
    return nil, "Nom affiché invalide."
  end
  if type(password) ~= "string" or #password < 12 or #password > 256 then
    return nil, "Le mot de passe doit contenir entre 12 et 256 caractères."
  end
  local machineId, machineError = Crypto.deviceIdentity(computer.address())
  if not machineId then return nil, machineError end
  local account, accountError = Remote.post("/api/user/register", {
    username = username:lower(),
    displayName = displayName,
    password = password,
    licenseKey = key,
    machineId = machineId,
    version = "1"
  })
  if not account then return nil, accountError end
  local saved, saveError = rememberUser(account.username, account.displayName)
  if not saved then return nil, "Compte créé côté serveur, mais sauvegarde locale impossible : " .. tostring(saveError) end
  Account.session = account
  return account
end

function Account.run()
  local key = licenseKey()
  local configLoaded, configModule = pcall(require, "System.config")
  local language = configLoaded and configModule.get("language") or "fr"
  local machineId, machineError = Crypto.deviceIdentity(computer.address())
  if not machineId then
    local term = require("term")
    term.clear()
    print("LNI OS - Connexion indisponible")
    print(tostring(machineError))
    io.read()
    return false
  end
  local database = loadSerialized(USERS_PATH) or {users = {}}
  local savedUser = type(database.users) == "table" and database.users[#database.users] or nil
  if type(savedUser) ~= "table" then savedUser = nil end
  local username = savedUser and savedUser.username or ""
  local displayName = savedUser and savedUser.displayName or "Bienvenue"
  local password, focus, message = "", "password", nil
  local width, height = gpu.getResolution()
  local cardWidth = math.min(48, width - 4)
  local cardX = math.floor((width - cardWidth) / 2) + 1
  local cardY = math.max(5, math.floor((height - 15) / 2))
  draw(username, displayName, password, focus, message, language)
  while true do
    local name, _, a, b = event.pull()
    if name == "touch" then
      if a >= cardX + 3 and a < cardX + cardWidth - 3 and b == cardY + 5 then
        focus = "username"
      elseif a >= cardX + 3 and a < cardX + cardWidth - 3 and b == cardY + 7 then
        focus = "password"
      elseif a >= cardX + 3 and a < cardX + cardWidth - 3 and b == cardY + 10 then
        focus = "submit"
      end
    elseif name == "key_down" then
      local char, code = a, b
      if code == 1 then return false end
      if code == 15 then
        focus = focus == "username" and "password" or "username"
      elseif char == 13 or code == 28 then
        focus = "submit"
      elseif char == 8 or code == 14 then
        if focus == "username" then username = unicode.sub(username, 1, math.max(0, unicode.len(username) - 1))
        elseif focus == "password" then password = unicode.sub(password, 1, math.max(0, unicode.len(password) - 1)) end
      elseif type(char) == "number" and char >= 32 and char ~= 127 then
        local value = unicode.char(char)
        if focus == "username" and unicode.len(username) < 32 then username = username .. value
        elseif focus == "password" and unicode.len(password) < 256 then password = password .. value end
      end
    elseif name == "screen_resized" then
      width, height = gpu.getResolution()
      cardWidth = math.min(48, width - 4)
      cardX = math.floor((width - cardWidth) / 2) + 1
      cardY = math.max(5, math.floor((height - 15) / 2))
    end
    if focus == "submit" then
      if not key then
        message = "Aucune licence locale; relance l’installateur."
      elseif username == "" or password == "" then
        message = "Saisis ton nom d’utilisateur et ton mot de passe."
      else
        message = "Vérification auprès du serveur…"
        draw(username, displayName, password, focus, message, language)
        local account, loginError = Remote.post("/api/user/login", {
          username = username:lower(),
          password = password,
          licenseKey = key,
          machineId = machineId,
          version = "1"
        })
        if account then
          local saved, saveError = rememberUser(account.username, account.displayName)
          if not saved then
            message = "Connexion acceptée, mais sauvegarde locale impossible : " .. tostring(saveError)
          else
            Account.session = account
            return true
          end
        else
          message = tostring(loginError)
        end
      end
      password, focus = "", "password"
    end
    draw(username, displayName, password, focus, message, language)
  end
end

return Account
