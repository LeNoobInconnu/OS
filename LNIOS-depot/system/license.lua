local computer = require("computer")
local filesystem = require("filesystem")
local serialization = require("serialization")
local Crypto = require("System.crypto")
local Remote = require("System.remote")

local License = {}
local ROOT = "/LNI"
local LICENSE_PATH = ROOT .. "/Config/license.key"
local LOG_PATH = ROOT .. "/Logs/license.log"
local OS_VERSION = "1"
local criticalFiles = {
  "main.lua",
  "System/gui.lua",
  "System/config.lua",
  "System/store.lua",
  "System/update-runner.lua",
  "System/license.lua",
  "System/account.lua",
  "System/remote.lua",
  "APIs/system.lua"
}

local function hash(value)
  local result = 5381
  for index = 1, #value do
    result = (result * 33 + value:byte(index)) % 2147483647
  end
  return string.format("%08x", result)
end

local function keyIsValid(key)
  return type(key) == "string"
    and key:upper():match("^LNI%-%w%w%w%w%-%w%w%w%w%-%w%w%w%w$") ~= nil
end

local function machineIdentity()
  return Crypto.deviceIdentity(computer.address())
end

local function ensureDirectory(path)
  if filesystem.exists(path) then
    if not filesystem.isDirectory(path) then return nil, "Le chemin n'est pas un dossier : " .. path end
    return true
  end
  local parent = path:match("^(.*)/[^/]+$")
  if parent and parent ~= "" and parent ~= path then
    local created, createError = ensureDirectory(parent)
    if not created then return nil, createError end
  end
  local created, createError = filesystem.makeDirectory(path)
  if not created then return nil, createError end
  return true
end

local function log(code, message)
  local created, createError = ensureDirectory(ROOT .. "/Logs")
  if not created then return nil, createError end
  local file, openError = io.open(LOG_PATH, "a")
  if not file then return nil, openError end
  local written, writeError = file:write(os.date("%Y-%m-%d %H:%M:%S"), " ",
    code, " ", tostring(message), "\n")
  file:close()
  if not written then return nil, writeError end
  return true
end

local function fileHash(relativePath)
  local path = ROOT .. "/" .. relativePath
  local file, openError = io.open(path, "rb")
  if not file then return nil, openError end
  local contents, readError = file:read("*a")
  file:close()
  if not contents then return nil, readError end
  return hash(contents)
end

local function integritySnapshot()
  local integrity = {}
  for _, relativePath in ipairs(criticalFiles) do
    local checksum, checksumError = fileHash(relativePath)
    if not checksum then return nil, "ERR-006", relativePath .. " : " .. tostring(checksumError) end
    integrity[relativePath] = checksum
  end
  return integrity
end

local function integrityPayload(integrity)
  local paths = {}
  for path in pairs(integrity) do paths[#paths + 1] = path end
  table.sort(paths)
  local values = {}
  for _, path in ipairs(paths) do values[#values + 1] = path .. "=" .. integrity[path] end
  return table.concat(values, "\n")
end

local function signature(license)
  return hash(license.key .. "\n" .. license.machine .. "\n" .. integrityPayload(license.integrity))
end

local function save(license)
  local created, createError = ensureDirectory(ROOT .. "/Config")
  if not created then return nil, createError end
  local temporary = LICENSE_PATH .. ".tmp"
  local backup = LICENSE_PATH .. ".backup"
  if filesystem.exists(temporary) then
    local removed, removeError = filesystem.remove(temporary)
    if not removed then return nil, removeError end
  end
  if filesystem.exists(backup) then
    local removed, removeError = filesystem.remove(backup)
    if not removed then return nil, removeError end
  end
  local file, openError = io.open(temporary, "w")
  if not file then return nil, openError end
  local written, writeError = file:write(serialization.serialize(license))
  file:close()
  if not written then
    filesystem.remove(temporary)
    return nil, writeError
  end
  local hadPrevious = filesystem.exists(LICENSE_PATH)
  if hadPrevious then
    local moved, moveError = filesystem.rename(LICENSE_PATH, backup)
    if not moved then
      filesystem.remove(temporary)
      return nil, moveError
    end
  end
  local installed, installError = filesystem.rename(temporary, LICENSE_PATH)
  if not installed then
    if hadPrevious then filesystem.rename(backup, LICENSE_PATH) end
    filesystem.remove(temporary)
    return nil, installError
  end
  if hadPrevious then
    local removed, removeError = filesystem.remove(backup)
    if not removed then return nil, removeError end
  end
  return true
end

local function read()
  local file, openError = io.open(LICENSE_PATH, "r")
  if not file then return nil, openError end
  local contents, readError = file:read("*a")
  file:close()
  if not contents then return nil, readError end
  local ok, license = pcall(serialization.unserialize, contents)
  if not ok or type(license) ~= "table" then return nil, "fichier de licence illisible" end
  return license
end

local function fail(code, message)
  local logged, logError = log(code, message)
  if not logged then message = message .. " (journalisation impossible : " .. tostring(logError) .. ")" end
  return nil, code, message
end

function License.activate(key)
  if not keyIsValid(key) then
    return fail("ERR-005", "Activation refusée : format de clé invalide.")
  end
  key = key:upper()
  local machine, machineError = machineIdentity()
  if not machine then return fail("ERR-003", tostring(machineError)) end
  local verified, verificationError = Remote.post("/api/license/activate", {
    licenseKey = key,
    machineId = machine,
    version = OS_VERSION
  })
  if not verified or verified.valid ~= true then
    return fail("ERR-005", "Activation serveur refusée : " .. tostring(verificationError or "réponse invalide"))
  end
  local integrity, code, integrityError = integritySnapshot()
  if not integrity then return fail(code, integrityError) end
  local license = {
    key = key,
    machine = machine,
    integrity = integrity,
    activatedAt = os.date("%Y-%m-%d %H:%M:%S")
  }
  license.signature = signature(license)
  local saved, saveError = save(license)
  if not saved then return fail("ERR-005", "Écriture de la licence impossible : " .. tostring(saveError)) end
  log("INFO", "Activation serveur réussie pour le PC " .. machine)
  return true
end

function License.verify(stage)
  if not filesystem.exists(LICENSE_PATH) then
    return fail("ERR-001", "Licence absente pendant " .. tostring(stage) .. ".")
  end
  local license, readError = read()
  if not license then return fail("ERR-002", tostring(readError)) end
  if not keyIsValid(license.key) or type(license.integrity) ~= "table"
    or type(license.machine) ~= "string" or type(license.signature) ~= "string" then
    return fail("ERR-002", "Fichier de licence invalide.")
  end
  local machine, machineError = machineIdentity()
  if not machine then return fail("ERR-003", tostring(machineError)) end
  if license.machine ~= machine then
    return fail("ERR-003", "Cette licence appartient à un autre PC.")
  end
  local verified, verificationError = Remote.post("/api/license/verify", {
    licenseKey = license.key,
    machineId = machine,
    version = OS_VERSION
  })
  if not verified or verified.valid ~= true then
    return fail("ERR-008", "Vérification serveur impossible ou refusée : "
      .. tostring(verificationError or "réponse invalide"))
  end
  if signature(license) ~= license.signature then
    return fail("ERR-007", "Signature locale de licence invalide.")
  end

  for _, relativePath in ipairs(criticalFiles) do
    local expected = license.integrity[relativePath]
    local actual, checksumError = fileHash(relativePath)
    if not expected or not actual then
      return fail("ERR-006", relativePath .. " : " .. tostring(checksumError or "empreinte absente"))
    end
    if actual ~= expected then
      return fail("ERR-004", "Intégrité compromise : " .. relativePath)
    end
  end
  local storeChunk, storeError = loadfile(ROOT .. "/System/store.lua")
  if not storeChunk then return fail("ERR-006", "Module Store manquant ou invalide : " .. tostring(storeError)) end
  return true
end

function License.refreshIntegrity()
  local license, readError = read()
  if not license then return nil, "ERR-001", tostring(readError) end
  local machine, machineError = machineIdentity()
  if not machine then return nil, "ERR-003", tostring(machineError) end
  if license.machine ~= machine or not keyIsValid(license.key) then
    return nil, "ERR-003", "Licence et PC incompatibles."
  end
  if type(license.integrity) ~= "table" or signature(license) ~= license.signature then
    return nil, "ERR-007", "Signature locale de licence invalide."
  end
  local integrity, code, integrityError = integritySnapshot()
  if not integrity then return nil, code, integrityError end
  license.integrity = integrity
  license.signature = signature(license)
  local saved, saveError = save(license)
  if not saved then return nil, "ERR-005", tostring(saveError) end
  return true
end

function License.showFailure(code, message)
  local term = require("term")
  term.clear()
  print("LNI OS - Licence invalide")
  print("")
  print(tostring(code) .. "  " .. tostring(message))
  print("")
  print("Le bureau reste bloqué. Appuyez sur Entrée pour revenir au shell.")
  io.read()
end

function License.activateFromConsole()
  local term = require("term")
  term.clear()
  print("Activation de LNI OS")
  print("Format attendu : LNI-XXXX-XXXX-XXXX")
  io.write("Clé de licence : ")
  local key = io.read()
  if not key then return fail("ERR-005", "Aucune clé fournie.") end
  return License.activate(key:match("^%s*(.-)%s*$"))
end

return License
