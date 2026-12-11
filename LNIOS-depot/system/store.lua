local filesystem = require("filesystem")

local Store = {}
local manifestFields = {"name", "author", "description", "version", "minOSVersion", "category"}

-- Noms des fenêtres système : une application ne doit pas pouvoir les imiter.
Store.reservedIds = {
  system = true, folders = true, settings = true, terminal = true,
  updater = true, store = true, catalog = true
}

local function manifestEnvironment()
  local safeTable, safeString, safeMath = {}, {}, {}
  for key, value in pairs(table) do safeTable[key] = value end
  for key, value in pairs(string) do safeString[key] = value end
  for key, value in pairs(math) do safeMath[key] = value end
  return {
    assert = assert,
    error = error,
    ipairs = ipairs,
    pairs = pairs,
    next = next,
    tonumber = tonumber,
    tostring = tostring,
    type = type,
    table = safeTable,
    string = safeString,
    math = safeMath
  }
end

local function versionParts(value)
  if type(value) ~= "string" or not value:match("^%d+[%d%.]*$")
    or value:find("..", 1, true) or value:sub(-1) == "." then
    return nil
  end
  local parts = {}
  for part in tostring(value):gmatch("%d+") do
    parts[#parts + 1] = tonumber(part)
  end
  if #parts == 0 then return nil end
  return parts
end

local function versionAtLeast(current, required)
  local currentParts, requiredParts = versionParts(current), versionParts(required)
  if not currentParts or not requiredParts then return false end
  local count = math.max(#currentParts, #requiredParts)
  for index = 1, count do
    local actual, minimum = currentParts[index] or 0, requiredParts[index] or 0
    if actual ~= minimum then return actual > minimum end
  end
  return true
end

local function appendLog(path, message)
  local file, err = io.open(path, "a")
  if not file then return nil, err end
  local ok, writeError = file:write(os.date("%Y-%m-%d %H:%M:%S"), " ", message, "\n")
  file:close()
  if not ok then return nil, writeError end
  return true
end

local function logInvalid(logPath, id, reason)
  local message = "Manifest invalide [" .. tostring(id) .. "] : " .. tostring(reason)
  local logged, logError = appendLog(logPath, message)
  if not logged then return nil, "Impossible d'écrire le journal du Store : " .. tostring(logError) end
  return true
end

function Store.readManifest(directory, expectedId, osVersion)
  local id = expectedId or directory:match("([^/]+)/?$")
  if not id or not id:match("^[a-z0-9_-]+$") then return nil, "identifiant de dossier invalide" end
  if Store.reservedIds[id] then return nil, "identifiant réservé au système" end
  local manifestPath = directory .. "/manifest.lua"
  local mainPath = directory .. "/main.lua"
  if not filesystem.exists(manifestPath) or filesystem.isDirectory(manifestPath) then return nil, "manifest.lua manquant" end
  if not filesystem.exists(mainPath) or filesystem.isDirectory(mainPath) then return nil, "main.lua manquant" end

  local chunk, loadError = loadfile(manifestPath, "t", manifestEnvironment())
  if not chunk then return nil, "syntaxe du manifest : " .. tostring(loadError) end
  local ok, manifest = pcall(chunk)
  if not ok then return nil, "exécution du manifest : " .. tostring(manifest) end
  if type(manifest) ~= "table" then return nil, "le manifest doit retourner une table" end
  for _, field in ipairs(manifestFields) do
    if type(manifest[field]) ~= "string" or manifest[field]:match("^%s*$") then
      return nil, "champ obligatoire invalide : " .. field
    end
    if #manifest[field] > 160 or manifest[field]:find("%c") then
      return nil, "champ trop long ou non imprimable : " .. field
    end
  end
  if not versionParts(manifest.version) then return nil, "version invalide" end
  if not versionParts(manifest.minOSVersion) then return nil, "minOSVersion invalide" end
  if manifest.minOSVersion and not versionAtLeast(osVersion, manifest.minOSVersion) then
    return nil, "version minimale requise : " .. manifest.minOSVersion
  end
  if type(manifest.shortName) ~= "string" then manifest.shortName = nil end
  manifest.id = id
  local iconPath = directory .. "/icon.pic"
  manifest.icon = filesystem.exists(iconPath) and not filesystem.isDirectory(iconPath) and "icon.pic" or nil
  manifest.compatible = versionAtLeast(osVersion, manifest.minOSVersion)
  return manifest
end

function Store.scan(directory, osVersion, logPath)
  local iterator, listError = filesystem.list(directory)
  if not iterator then return nil, tostring(listError or "impossible de lire storeapps") end
  local apps, errors = {}, {}
  for entry in iterator do
    local name = entry:gsub("/$", "")
    local id = name:match("^([a-z0-9_-]+)$")
    local path = directory .. "/" .. name
    if filesystem.isDirectory(path) then
      if id then
        local manifest, manifestError = Store.readManifest(path, id, osVersion)
        if manifest and manifest.compatible then
          manifest.source = path
          apps[#apps + 1] = manifest
        else
          local reason = manifestError or "incompatible avec cette version de l'OS"
          errors[#errors + 1] = id .. " : " .. reason
          local logged, logError = logInvalid(logPath, id, reason)
          if not logged then return nil, logError end
        end
      else
        local reason = "nom de dossier invalide"
        errors[#errors + 1] = name .. " : " .. reason
        local logged, logError = logInvalid(logPath, name, reason)
        if not logged then return nil, logError end
      end
    end
  end
  table.sort(apps, function(a, b) return a.name:lower() < b.name:lower() end)
  return apps, errors
end

local function copyFile(source, target)
  local input, inputError = io.open(source, "rb")
  if not input then return nil, inputError end
  local contents, readError = input:read("*a")
  input:close()
  if not contents then return nil, readError end
  local output, outputError = io.open(target, "wb")
  if not output then return nil, outputError end
  local written, writeError = output:write(contents)
  output:close()
  if not written then return nil, writeError end
  return true
end

local function copyDirectory(source, target)
  local created, createError = filesystem.makeDirectory(target)
  if not created and not filesystem.isDirectory(target) then return nil, createError end
  local iterator, listError = filesystem.list(source)
  if not iterator then return nil, listError end
  for entry in iterator do
    local name = entry:gsub("/$", "")
    local sourcePath, targetPath = source .. "/" .. name, target .. "/" .. name
    local copied, copyError
    if filesystem.isDirectory(sourcePath) then
      copied, copyError = copyDirectory(sourcePath, targetPath)
    else
      copied, copyError = copyFile(sourcePath, targetPath)
    end
    if not copied then return nil, copyError end
  end
  return true
end

local removeDirectory
local function removePath(path)
  if filesystem.isDirectory(path) then return removeDirectory(path) end
  return filesystem.remove(path)
end

function Store.install(entry, sourceDirectory, targetDirectory, osVersion)
  if type(entry) ~= "table" or type(entry.id) ~= "string"
    or not entry.id:match("^[a-z0-9_-]+$") then
    return nil, "application invalide"
  end
  local source = sourceDirectory .. "/" .. entry.id
  local manifest, manifestError = Store.readManifest(source, entry.id, osVersion)
  if not manifest then return nil, manifestError end
  if not manifest.compatible then return nil, "version minimale requise : " .. manifest.minOSVersion end

  local temporary = targetDirectory .. "/." .. entry.id .. ".installing"
  local target = targetDirectory .. "/" .. entry.id
  local backup = targetDirectory .. "/." .. entry.id .. ".backup"
  local legacy = targetDirectory .. "/" .. entry.id .. ".lua"
  local legacyBackup = targetDirectory .. "/." .. entry.id .. ".lua.backup"
  for _, path in ipairs({temporary, backup, legacyBackup}) do
    if filesystem.exists(path) then
      local removed, removeError = removePath(path)
      if not removed then return nil, "nettoyage impossible : " .. tostring(removeError) end
    end
  end
  local copied, copyError = copyDirectory(source, temporary)
  if not copied then
    if filesystem.exists(temporary) then removePath(temporary) end
    return nil, "copie impossible : " .. tostring(copyError)
  end

  local hadLegacy = filesystem.exists(legacy)
  if hadLegacy then
    local savedLegacy, legacyError = filesystem.rename(legacy, legacyBackup)
    if not savedLegacy then
      removePath(temporary)
      return nil, "sauvegarde de l'ancienne application impossible : " .. tostring(legacyError)
    end
  end
  local hadPrevious = filesystem.exists(target)
  if hadPrevious then
    local saved, saveError = filesystem.rename(target, backup)
    if not saved then
      removePath(temporary)
      if hadLegacy then filesystem.rename(legacyBackup, legacy) end
      return nil, "sauvegarde impossible : " .. tostring(saveError)
    end
  end
  local installed, installError = filesystem.rename(temporary, target)
  if not installed then
    if hadPrevious then
      local restored, restoreError = filesystem.rename(backup, target)
      if not restored then installError = tostring(installError) .. " ; restauration impossible : " .. tostring(restoreError) end
    end
    if hadLegacy then
      local restored, restoreError = filesystem.rename(legacyBackup, legacy)
      if not restored then installError = tostring(installError) .. " ; restauration de l'ancienne application impossible : " .. tostring(restoreError) end
    end
    if filesystem.exists(temporary) then removePath(temporary) end
    return nil, "installation impossible : " .. tostring(installError)
  end
  if hadPrevious then
    local removed, removeError = removePath(backup)
    if not removed then return nil, "installée, mais sauvegarde à supprimer : " .. tostring(removeError) end
  end
  if hadLegacy then
    local removed, removeError = filesystem.remove(legacyBackup)
    if not removed then return nil, "installée, mais ancienne application à supprimer : " .. tostring(removeError) end
  end
  return manifest
end

removeDirectory = function(path)
  local iterator, listError = filesystem.list(path)
  if not iterator then return nil, listError end
  local entries = {}
  for entry in iterator do
    entries[#entries + 1] = entry:gsub("/$", "")
  end
  for _, name in ipairs(entries) do
    local child = path .. "/" .. name
    local removed, removeError
    if filesystem.isDirectory(child) then
      removed, removeError = removeDirectory(child)
    else
      removed, removeError = filesystem.remove(child)
    end
    if not removed then return nil, removeError end
  end
  return filesystem.remove(path)
end

function Store.uninstall(directory)
  if not filesystem.exists(directory) then return nil, "application introuvable" end
  if filesystem.isDirectory(directory) then return removeDirectory(directory) end
  return filesystem.remove(directory)
end

Store.versionAtLeast = versionAtLeast
return Store
