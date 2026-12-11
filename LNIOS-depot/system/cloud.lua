local component = require("component")
local computer = require("computer")
local filesystem = require("filesystem")
local internet = require("internet")
local term = require("term")
local JSON = require("System.json")
local Crypto = require("System.crypto")

local Cloud = {}
local ROOT = "/LNI/Users"
local MAX_FILE_SIZE = 524288
local API_URL = ""
local token
local keys

local function trim(value)
  return tostring(value or ""):match("^%s*(.-)%s*$")
end

local function readLine(prompt, masked)
  io.write(prompt)
  local value = term.read(nil, nil, nil, nil, masked and "*" or nil)
  io.write("\n")
  if type(value) ~= "string" then return nil end
  return trim(value)
end

local function request(path, payload, authenticated)
  if not component.isAvailable("internet") then
    return nil, "Une carte Internet est nécessaire pour le compte cloud."
  end
  local body
  local encoded, encodedBody = pcall(JSON.encode, payload or {})
  if not encoded then return nil, tostring(encodedBody) end
  body = encodedBody
  local headers = {["Content-Type"] = "application/json"}
  if authenticated then
    if not token then return nil, "Session cloud expirée." end
    headers.Authorization = "Bearer " .. token
  end
  local ok, response, requestError = pcall(internet.request,
    API_URL .. path, body, headers, "POST")
  if not ok then return nil, tostring(response) end
  if not response then return nil, tostring(requestError or "Le serveur cloud ne répond pas.") end
  local chunks, total = {}, 0
  local readOk, readError = pcall(function()
    for chunk in response do
      if type(chunk) == "string" then
        total = total + #chunk
        if total > MAX_FILE_SIZE * 2 then error("Réponse cloud trop volumineuse.") end
        chunks[#chunks + 1] = chunk
      end
    end
  end)
  if not readOk then return nil, tostring(readError) end
  local decoded, decodeError = JSON.decode(table.concat(chunks))
  if not decoded then return nil, "Réponse JSON cloud invalide : " .. tostring(decodeError) end
  if decoded.ok ~= true then return nil, tostring(decoded.error or "Requête cloud refusée.") end
  return decoded.data or {}
end

local function ensureDirectory(path)
  if filesystem.exists(path) then
    if filesystem.isDirectory(path) then return true end
    return nil, "Le chemin existe mais n'est pas un dossier : " .. path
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

local function ensureParent(path)
  local parent = filesystem.path(path)
  if not parent or parent == "" then return true end
  return ensureDirectory(parent)
end

local function validRelativePath(path)
  if type(path) ~= "string" or #path == 0 or #path > 240
    or path:match("^/") or path:match("\\") or path:match("[%c]")
    or path:sub(1, 7) == "config/" then
    return false
  end
  for segment in path:gmatch("[^/]+") do
    if segment == "." or segment == ".." or segment:sub(1, 1) == "." then return false end
  end
  return true
end

local function collectFiles(path, relative, files, depth)
  if depth > 16 then return nil, "Dossier trop imbriqué : " .. path end
  local iterator, listError = filesystem.list(path)
  if not iterator then return nil, tostring(listError or "Lecture du dossier impossible : " .. path) end
  for entry in iterator do
    local name = entry:gsub("/$", "")
    if name ~= "." and name ~= ".." and name ~= "config" and name:sub(1, 1) ~= "." then
      local fullPath = path == "/" and ("/" .. name) or (path .. "/" .. name)
      local relativePath = relative == "" and name or (relative .. "/" .. name)
      if filesystem.isDirectory(fullPath) then
        local ok, collectError = collectFiles(fullPath, relativePath, files, depth + 1)
        if not ok then return nil, collectError end
      elseif validRelativePath(relativePath) then
        local size = filesystem.size(fullPath)
        if not size then return nil, "Taille illisible : " .. fullPath end
        if size > MAX_FILE_SIZE then
          return nil, relativePath .. " dépasse la limite de synchronisation de "
            .. MAX_FILE_SIZE .. " octets."
        end
        files[#files + 1] = {path = relativePath, fullPath = fullPath, size = size}
      end
    end
  end
  return true
end

local function readLocalFile(path)
  local file, openError = io.open(path, "rb")
  if not file then return nil, openError end
  local contents, readError = file:read("*a")
  local closed, closeError = file:close()
  if contents == nil then return nil, readError or "Lecture impossible." end
  if not closed then return nil, closeError or "Fermeture impossible." end
  return contents
end

local function writeLocalFile(path, contents)
  local parentOk, parentError = ensureParent(path)
  if not parentOk then return nil, parentError end
  local file, openError = io.open(path, "wb")
  if not file then return nil, openError end
  local written, writeError = file:write(contents)
  local closed, closeError = file:close()
  if not written then return nil, writeError end
  if not closed then return nil, closeError end
  return true
end

local function syncFiles()
  local metadata, listError = request("/v1/files/list", {}, true)
  if not metadata then return nil, listError end
  local remote = {}
  for _, item in ipairs(metadata.items or {}) do
    if validRelativePath(item.path) and type(item.version) == "number"
      and type(item.digest) == "string" then
      remote[item.path] = item
    end
  end

  local files = {}
  if not filesystem.exists(ROOT) then
    local created, createError = ensureDirectory(ROOT)
    if not created then return nil, createError end
  end
  local collected, collectError = collectFiles(ROOT, "", files, 0)
  if not collected then return nil, collectError end
  table.sort(files, function(left, right) return left.path < right.path end)

  local localPaths = {}
  for _, file in ipairs(files) do localPaths[file.path] = true end
  local completed = 0
  for _, file in ipairs(files) do
    local contents, readError = readLocalFile(file.fullPath)
    if not contents then return nil, "Lecture de " .. file.path .. " impossible : " .. tostring(readError) end
    local digest, digestError = Crypto.digest(keys, file.path, contents)
    if not digest then return nil, "Empreinte de " .. file.path .. " impossible : " .. tostring(digestError) end
    local remoteFile = remote[file.path]
    if not remoteFile then
      local envelope, sealError = Crypto.seal(keys, file.path, contents)
      if not envelope then return nil, "Chiffrement de " .. file.path .. " impossible : " .. tostring(sealError) end
      local saved, saveError = request("/v1/files/put", {
        path = file.path, expectedVersion = JSON.null, digest = digest, envelope = envelope
      }, true)
      if not saved then return nil, "Envoi de " .. file.path .. " impossible : " .. tostring(saveError) end
    elseif remoteFile.digest ~= digest then
      local downloaded, downloadError = request("/v1/files/get", {path = file.path}, true)
      if not downloaded then return nil, "Récupération du conflit " .. file.path .. " impossible : " .. tostring(downloadError) end
      local remoteContents, decryptError = Crypto.open(keys, file.path, downloaded.envelope)
      if not remoteContents then return nil, "Déchiffrement de " .. file.path .. " impossible : " .. tostring(decryptError) end
      local remoteDigest, remoteDigestError = Crypto.digest(keys, file.path, remoteContents)
      if not remoteDigest then return nil, tostring(remoteDigestError) end
      if remoteDigest ~= remoteFile.digest then return nil, "Empreinte cloud invalide pour " .. file.path end
      local conflictPath = file.fullPath .. ".cloud-" .. tostring(downloaded.version or remoteFile.version)
      if not filesystem.exists(conflictPath) then
        local savedConflict, conflictError = writeLocalFile(conflictPath, remoteContents)
        if not savedConflict then return nil, "Sauvegarde du conflit impossible : " .. tostring(conflictError) end
      end
      local envelope, sealError = Crypto.seal(keys, file.path, contents)
      if not envelope then return nil, "Chiffrement de " .. file.path .. " impossible : " .. tostring(sealError) end
      local saved, saveError = request("/v1/files/put", {
        path = file.path, expectedVersion = remoteFile.version, digest = digest, envelope = envelope
      }, true)
      if not saved then return nil, "Résolution du conflit " .. file.path .. " impossible : " .. tostring(saveError) end
    end
    completed = completed + 1
    if completed % 5 == 0 then print("Synchronisation : " .. completed .. "/" .. #files .. " fichiers") end
  end

  for path, item in pairs(remote) do
    if not localPaths[path] then
      local downloaded, downloadError = request("/v1/files/get", {path = path}, true)
      if not downloaded then return nil, "Téléchargement de " .. path .. " impossible : " .. tostring(downloadError) end
      local contents, decryptError = Crypto.open(keys, path, downloaded.envelope)
      if not contents then return nil, "Déchiffrement de " .. path .. " impossible : " .. tostring(decryptError) end
      local digest, digestError = Crypto.digest(keys, path, contents)
      if not digest then return nil, tostring(digestError) end
      if digest ~= item.digest then return nil, "Empreinte cloud invalide pour " .. path end
      local saved, saveError = writeLocalFile(ROOT .. "/" .. path, contents)
      if not saved then return nil, "Enregistrement de " .. path .. " impossible : " .. tostring(saveError) end
      completed = completed + 1
    end
  end
  print("Synchronisation terminée : " .. completed .. " fichier(s) vérifié(s).")
  return true
end

local function authenticate()
  local loaded, settings = pcall(require, "system.cloud-config")
  if not loaded or type(settings) ~= "table" or type(settings.apiUrl) ~= "string"
    or not settings.apiUrl:match("^https://[%w%.%-]+")
    or settings.apiUrl:find("replace%-with") then
    return nil, "Configure d'abord l'adresse HTTPS du Worker dans system/cloud-config.lua."
  end
  API_URL = settings.apiUrl:gsub("/+$", "")
  if not component.isAvailable("data") then
    return nil, "Une Data Card OpenSecurity tier 3 est requise."
  end
  local deviceId, deviceName = Crypto.deviceIdentity(computer.address())
  if not deviceId then return nil, deviceName end

  term.clear()
  print("LeNoobInconnu OS - Compte cloud")
  print("1. Créer un compte avec un code d'achat à usage unique")
  print("2. Se connecter")
  local choice = readLine("Choix : ")
  local username, password, filePassphrase, account
  if choice == "1" then
    local invite = readLine("Code d'achat : ")
    username = readLine("Nom du compte : ")
    password = readLine("Mot de passe (12 caractères minimum) : ", true)
    local confirmation = readLine("Confirmer le mot de passe : ", true)
    if password ~= confirmation then return nil, "Les mots de passe ne correspondent pas." end
    filePassphrase = readLine("Phrase distincte de chiffrement des fichiers (12 caractères minimum) : ", true)
    local passphraseConfirmation = readLine("Confirmer la phrase de chiffrement : ", true)
    if type(filePassphrase) ~= "string" or #filePassphrase < 12 then
      return nil, "La phrase de chiffrement doit contenir au moins 12 caractères."
    end
    if filePassphrase ~= passphraseConfirmation then
      return nil, "Les phrases de chiffrement ne correspondent pas."
    end
    if filePassphrase == password then
      return nil, "La phrase de chiffrement doit être différente du mot de passe du compte."
    end
    account, settings = request("/v1/account/register", {
      inviteCode = invite, username = username, password = password,
      deviceId = deviceId, deviceName = deviceName
    }, false)
  elseif choice == "2" then
    username = readLine("Nom du compte : ")
    password = readLine("Mot de passe : ", true)
    account, settings = request("/v1/account/login", {
      username = username, password = password, deviceId = deviceId, deviceName = deviceName
    }, false)
  else
    return nil, "Choix invalide."
  end
  if not account then return nil, settings end
  if choice == "2" then
    filePassphrase = readLine("Phrase de chiffrement des fichiers (différente du mot de passe) : ", true)
    if type(filePassphrase) ~= "string" or #filePassphrase < 12 then
      return nil, "La phrase de chiffrement doit contenir au moins 12 caractères."
    end
    if filePassphrase == password then
      return nil, "La phrase de chiffrement doit être différente du mot de passe du compte."
    end
  end
  token = account.token
  print("Calcul de la clé privée des fichiers ; cela peut prendre un moment...")
  local derived, deriveError = Crypto.deriveKeys(filePassphrase, account.fileSalt)
  password = nil
  filePassphrase = nil
  if not derived then return nil, deriveError end
  keys = derived
  print("PC enregistré sous le nom " .. deviceName .. ".")
  print("Compte connecté. Synchronisation des fichiers personnels...")
  local synced, syncError = syncFiles()
  if not synced then return nil, syncError end
  return true
end

function Cloud.authenticate()
  local ok, authenticated, authError = pcall(authenticate)
  if not ok then return nil, "Erreur du compte cloud : " .. tostring(authenticated) end
  if not authenticated then return nil, authError end
  return true
end

function Cloud.sync()
  if not token or not keys then return nil, "Aucun compte cloud connecté." end
  return syncFiles()
end

function Cloud.listDevices()
  if not token then return nil, "Aucun compte cloud connecté." end
  local result, requestError = request("/v1/devices/list", {}, true)
  if not result then return nil, requestError end
  return result.items or {}
end

function Cloud.revokeDevice(deviceId)
  if not token then return nil, "Aucun compte cloud connecté." end
  return request("/v1/devices/revoke", {deviceId = deviceId}, true)
end

function Cloud.restoreDevice(deviceId)
  if not token then return nil, "Aucun compte cloud connecté." end
  return request("/v1/devices/restore", {deviceId = deviceId}, true)
end

return Cloud
