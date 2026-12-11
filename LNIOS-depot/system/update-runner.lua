local ROOT = "/LNI"
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local filesystem = require("filesystem")
local shell = require("shell")

local updates = {
  {
    name = "main.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/main.lua",
    target = ROOT .. "/main.lua",
    temporary = ROOT .. "/.update-main.lua",
    backup = ROOT .. "/.backup-main.lua"
  },
  {
    name = "system/gui.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/system/gui.lua",
    target = ROOT .. "/System/gui.lua",
    temporary = ROOT .. "/.update-gui.lua",
    backup = ROOT .. "/.backup-gui.lua"
  },
  {
    name = "system/config.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/system/config.lua",
    target = ROOT .. "/System/config.lua",
    temporary = ROOT .. "/.update-config.lua",
    backup = ROOT .. "/.backup-config.lua"
  },
  {
    name = "system/store.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/system/store.lua",
    target = ROOT .. "/System/store.lua",
    temporary = ROOT .. "/.update-store.lua",
    backup = ROOT .. "/.backup-store.lua"
  },
  {
    name = "system/license.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/system/license.lua",
    target = ROOT .. "/System/license.lua",
    temporary = ROOT .. "/.update-license.lua",
    backup = ROOT .. "/.backup-license.lua"
  },
  {
    name = "system/account.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/system/account.lua",
    target = ROOT .. "/System/account.lua",
    temporary = ROOT .. "/.update-account.lua",
    backup = ROOT .. "/.backup-account.lua"
  },
  {
    name = "apis/system.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/apis/system.lua",
    target = ROOT .. "/APIs/system.lua",
    temporary = ROOT .. "/.update-api.lua",
    backup = ROOT .. "/.backup-api.lua"
  },
  {
    name = "system/update-runner.lua",
    url = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/system/update-runner.lua",
    target = ROOT .. "/System/update-runner.lua",
    temporary = ROOT .. "/.update-runner-new.lua",
    backup = ROOT .. "/.backup-runner.lua"
  }
}
local commitMarker = ROOT .. "/.update-committed"

local function fail(message)
  error("Mise à jour : " .. message, 0)
end

local function removeFile(path)
  if filesystem.exists(path) then
    local ok, err = filesystem.remove(path)
    if not ok then fail("impossible de supprimer " .. path .. " : " .. tostring(err)) end
  end
end

local function restoreInterruptedUpdate()
  local committed = filesystem.exists(commitMarker)
  for _, update in ipairs(updates) do
    if filesystem.exists(update.backup) then
      if not committed and filesystem.exists(update.target) then removeFile(update.target) end
      if not committed or not filesystem.exists(update.target) then
        local restored, err = filesystem.rename(update.backup, update.target)
        if not restored then fail("impossible de restaurer " .. update.name .. " : " .. tostring(err)) end
      else
        removeFile(update.backup)
      end
    end
  end
  removeFile(commitMarker)
end

restoreInterruptedUpdate()

for index, update in ipairs(updates) do
  print("Téléchargement " .. index .. "/" .. #updates .. " : " .. update.name)
  removeFile(update.temporary)
  local commandOk, downloaded, downloadError = pcall(shell.execute,
    'wget -f "' .. update.url .. '" "' .. update.temporary .. '"')
  if not commandOk or not downloaded then
    local reason = commandOk and downloadError or downloaded
    fail("téléchargement de " .. update.name .. " impossible : " .. tostring(reason or "wget a échoué"))
  end

  local size = filesystem.size(update.temporary)
  if not size or size == 0 then fail("fichier téléchargé vide : " .. update.name) end
  if update.name == "system/gui.lua" then
    local file, openError = io.open(update.temporary, "r")
    if not file then fail("impossible d'ouvrir " .. update.name .. " : " .. tostring(openError)) end
    local contents, readError = file:read("*a")
    file:close()
    if not contents then fail("impossible de lire " .. update.name .. " : " .. tostring(readError)) end

    local repairs = 0
    local replacements
    repeat
      contents, replacements = contents:gsub("return GUI%s+return GUI%s*$", "return GUI")
      repairs = repairs + replacements
    until replacements == 0
    if repairs > 0 then
      file, openError = io.open(update.temporary, "w")
      if not file then fail("impossible de corriger " .. update.name .. " : " .. tostring(openError)) end
      local written, writeError = file:write(contents)
      file:close()
      if not written then fail("impossible de corriger " .. update.name .. " : " .. tostring(writeError)) end
    end
  end
  local chunk, syntaxError = loadfile(update.temporary)
  if not chunk then fail("fichier invalide (" .. update.name .. ") : " .. tostring(syntaxError)) end
end

local backedUpFiles = {}
for _, update in ipairs(updates) do
  removeFile(update.backup)
  local existed = filesystem.exists(update.target)
  local backupOk, backupError = true, nil
  if existed then backupOk, backupError = filesystem.rename(update.target, update.backup) end
  if not backupOk then
    local restoreErrors = {}
    for index = #backedUpFiles, 1, -1 do
      local previous = backedUpFiles[index]
      local restored, restoreError = filesystem.rename(previous.backup, previous.target)
      if not restored then
        restoreErrors[#restoreErrors + 1] = previous.name .. ": " .. tostring(restoreError)
      end
    end
    local message = "impossible de sauvegarder " .. update.name .. " : " .. tostring(backupError)
    if #restoreErrors > 0 then message = message .. " | restauration impossible : " .. table.concat(restoreErrors, "; ") end
    fail(message)
  end
  if existed then backedUpFiles[#backedUpFiles + 1] = update end
end

for _, update in ipairs(updates) do
  local installed, installError = filesystem.rename(update.temporary, update.target)
  if not installed then
    local restoreErrors = {}
    for _, restoreUpdate in ipairs(updates) do
      if filesystem.exists(restoreUpdate.backup) then
        removeFile(restoreUpdate.target)
        local restored, restoreError = filesystem.rename(restoreUpdate.backup, restoreUpdate.target)
        if not restored then
          restoreErrors[#restoreErrors + 1] = restoreUpdate.name .. ": " .. tostring(restoreError)
        end
      end
    end
    local message = "installation de " .. update.name .. " impossible : " .. tostring(installError)
    if #restoreErrors > 0 then message = message .. " | restauration impossible : " .. table.concat(restoreErrors, "; ") end
    fail(message)
  end
end

local licenseChunk, licenseLoadError = loadfile(ROOT .. "/System/license.lua")
local licenseModule = licenseChunk and licenseChunk()
local refreshed, refreshCode, refreshError
if licenseModule and type(licenseModule.refreshIntegrity) == "function" then
  refreshed, refreshCode, refreshError = licenseModule.refreshIntegrity()
else
  refreshError = licenseLoadError or "fonction de mise à jour des empreintes absente"
end
if not refreshed then
  local restoreErrors = {}
  for _, update in ipairs(updates) do
    if filesystem.exists(update.backup) then
      removeFile(update.target)
      local restored, restoreError = filesystem.rename(update.backup, update.target)
      if not restored then
        restoreErrors[#restoreErrors + 1] = update.name .. ": " .. tostring(restoreError)
      end
    end
  end
  local message = "actualisation de licence impossible (" .. tostring(refreshCode or "ERR-005")
    .. ") : " .. tostring(refreshError)
  if #restoreErrors > 0 then message = message .. " | restauration impossible : " .. table.concat(restoreErrors, "; ") end
  fail(message)
end

local markerCreated, markerError = filesystem.makeDirectory(commitMarker)
if not markerCreated then
  local restoreErrors = {}
  for _, update in ipairs(updates) do
    if filesystem.exists(update.backup) then
      removeFile(update.target)
      local restored, restoreError = filesystem.rename(update.backup, update.target)
      if not restored then
        restoreErrors[#restoreErrors + 1] = update.name .. ": " .. tostring(restoreError)
      end
    end
  end
  local restoredLicense, restoreLicenseCode, restoreLicenseError = licenseModule.refreshIntegrity()
  if not restoredLicense then
    restoreErrors[#restoreErrors + 1] = "licence (" .. tostring(restoreLicenseCode or "ERR-005")
      .. "): " .. tostring(restoreLicenseError)
  end
  local message = "impossible de valider la mise à jour : " .. tostring(markerError)
  if #restoreErrors > 0 then message = message .. " | restauration impossible : " .. table.concat(restoreErrors, "; ") end
  fail(message)
end
for _, update in ipairs(updates) do removeFile(update.backup) end
removeFile(commitMarker)
print("Mise à jour terminée. Redémarrez l'ordinateur.")
