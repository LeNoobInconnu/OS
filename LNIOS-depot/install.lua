local component = require("component")
local computer = require("computer")
local event = require("event")
local filesystem = require("filesystem")
local shell = require("shell")
local unicode = require("unicode")

local gpu = component.gpu
local ROOT = "/LNI"
local STAGING = ROOT .. "/Temp/installer-staging"
local BACKUP = ROOT .. "/Temp/installer-backup"
local BASE_URL = "https://raw.githubusercontent.com/LeNoobInconnu/OS/main/LNIOS-depot/"

local files = {
  {source = "main.lua", target = "main.lua"},
  {source = "README.txt", target = "README.txt"},
  {source = "system/config.lua", target = "System/config.lua"},
  {source = "system/gui.lua", target = "System/gui.lua"},
  {source = "system/license.lua", target = "System/license.lua"},
  {source = "system/account.lua", target = "System/account.lua"},
  {source = "system/store.lua", target = "System/store.lua"},
  {source = "system/update-runner.lua", target = "System/update-runner.lua"},
  {source = "system/remote.lua", target = "System/remote.lua"},
  {source = "system/cloud.lua", target = "System/cloud.lua"},
  {source = "system/crypto.lua", target = "System/crypto.lua"},
  {source = "system/json.lua", target = "System/json.lua"},
  {source = "system/cloud-config.lua", target = "System/cloud-config.lua"},
  {source = "apis/system.lua", target = "APIs/system.lua"},
  {source = "apps/calculator.lua", target = "Apps/calculator.lua"},
  {source = "storeapps/notepad/manifest.lua", target = "Apps/notepad/manifest.lua"},
  {source = "storeapps/notepad/main.lua", target = "Apps/notepad/main.lua"},
  {source = "storeapps/notepad/manifest.lua", target = "StoreApps/notepad/manifest.lua"},
  {source = "storeapps/notepad/main.lua", target = "StoreApps/notepad/main.lua"}
}

local text = {
  fr = {
    title = "Bienvenue dans LNI OS",
    language = "Choisissez votre langue",
    french = "Français",
    english = "English",
    version = "Choisissez une version",
    install = "LNI OS 1  —  Installer",
    locked2 = "LNI OS 2  —  Verrouillée",
    locked3 = "LNI OS 3  —  Verrouillée",
    account = "Créer votre compte",
    username = "Nom d'utilisateur",
    display = "Nom affiché",
    password = "Mot de passe (12 caractères minimum)",
    confirm = "Confirmer le mot de passe",
    license = "Activation de LNI OS",
    licenseLabel = "Licence :",
    next = "Continuer",
    back = "Retour",
    starting = "Installation de LNI OS",
    phase = {"Préparation", "Vérification licence", "Copie des fichiers système",
      "Installation interface", "Installation App Store", "Création compte", "Finalisation"},
    complete = "Installation terminée.",
    restart = "Redémarrer",
    error = "Installation interrompue : ",
    required = "Tous les champs sont obligatoires.",
    usernameError = "Le nom doit contenir 3 à 32 lettres, chiffres, _ ou -.",
    passwordError = "Le mot de passe doit contenir au moins 12 caractères.",
    passwordMismatch = "Les mots de passe ne correspondent pas.",
    licenseError = "Format attendu : LNI-XXXX-XXXX-XXXX.",
    click = "Cliquez sur un champ, saisissez les valeurs, puis sélectionnez Continuer.",
    exit = "Échap pour quitter"
  },
  en = {
    title = "Welcome to LNI OS",
    language = "Choose your language",
    french = "Français",
    english = "English",
    version = "Choose a version",
    install = "LNI OS 1  —  Install",
    locked2 = "LNI OS 2  —  Locked",
    locked3 = "LNI OS 3  —  Locked",
    account = "Create your account",
    username = "Username",
    display = "Display name",
    password = "Password (12 characters minimum)",
    confirm = "Confirm password",
    license = "Activate LNI OS",
    licenseLabel = "License:",
    next = "Continue",
    back = "Back",
    starting = "Installing LNI OS",
    phase = {"Preparation", "License verification", "Copying system files",
      "Installing interface", "Installing App Store", "Creating account", "Finalizing"},
    complete = "Installation complete.",
    restart = "Restart",
    error = "Installation stopped: ",
    required = "All fields are required.",
    usernameError = "Use 3 to 32 letters, digits, _ or -.",
    passwordError = "The password must contain at least 12 characters.",
    passwordMismatch = "Passwords do not match.",
    licenseError = "Expected format: LNI-XXXX-XXXX-XXXX.",
    click = "Click a field, enter its value, then select Continue.",
    exit = "Press Escape to quit"
  }
}

local state = {
  step = 1,
  language = "fr",
  focus = 1,
  username = "",
  displayName = "",
  password = "",
  confirmation = "",
  licenseKey = "",
  message = ""
}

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
  return ensureDirectory(filesystem.path(path))
end

local function removePath(path)
  if not filesystem.exists(path) then return true end
  return filesystem.remove(path)
end

local function screenBase(title)
  local width, height = gpu.getResolution()
  gpu.setBackground(0x10273C)
  gpu.fill(1, 1, width, height, " ")
  gpu.setBackground(0x07549A)
  gpu.fill(1, 1, width, 3, " ")
  gpu.setForeground(0xFFFFFF)
  gpu.set(2, 2, title)
  gpu.setBackground(0x153B5A)
  local cardWidth = math.min(64, width - 4)
  local cardX = math.floor((width - cardWidth) / 2) + 1
  local cardY = math.max(5, math.floor((height - 17) / 2))
  gpu.fill(cardX, cardY, cardWidth, math.min(17, height - cardY - 2), " ")
  return width, height, cardX, cardY, cardWidth
end

local function button(x, y, width, label, background)
  gpu.setBackground(background or 0x1675C5)
  gpu.fill(x, y, width, 1, " ")
  gpu.setForeground(0xFFFFFF)
  gpu.set(x + math.max(1, math.floor((width - unicode.len(label)) / 2)), y, label)
end

local function drawWizard()
  local t = text[state.language]
  local width, height, cardX, cardY, cardWidth = screenBase(t.title)
  local center = cardX + math.floor(cardWidth / 2)
  gpu.setBackground(0x153B5A)
  gpu.setForeground(0x9FE5FF)
  gpu.set(center - math.floor(unicode.len(t.title) / 2), cardY + 1, t.title)
  if state.step == 1 then
    gpu.setForeground(0xFFFFFF)
    gpu.set(center - math.floor(unicode.len(t.language) / 2), cardY + 4, t.language)
    button(center - 18, cardY + 8, 16, t.french, state.language == "fr" and 0x1675C5 or 0x204D70)
    button(center + 2, cardY + 8, 16, t.english, state.language == "en" and 0x1675C5 or 0x204D70)
  elseif state.step == 2 then
    gpu.setForeground(0xFFFFFF)
    gpu.set(center - math.floor(unicode.len(t.version) / 2), cardY + 4, t.version)
    button(center - 24, cardY + 7, 48, t.install)
    gpu.setForeground(0x748AA0)
    gpu.set(center - math.floor(unicode.len(t.locked2) / 2), cardY + 10, t.locked2)
    gpu.set(center - math.floor(unicode.len(t.locked3) / 2), cardY + 12, t.locked3)
  elseif state.step == 3 then
    gpu.setForeground(0xFFFFFF)
    gpu.set(center - math.floor(unicode.len(t.account) / 2), cardY + 3, t.account)
    local labels = {t.username, t.display, t.password, t.confirm}
    local values = {state.username, state.displayName, state.password, state.confirmation}
    for index = 1, #labels do
      local y = cardY + 5 + (index - 1) * 2
      gpu.setForeground(0xB9E4FF)
      gpu.set(cardX + 3, y, labels[index])
      gpu.setBackground(state.focus == index and 0x07549A or 0x204D70)
      gpu.fill(cardX + 3, y + 1, cardWidth - 6, 1, " ")
      gpu.setForeground(0xFFFFFF)
      local value = index >= 3 and string.rep("*", unicode.len(values[index])) or values[index]
      gpu.set(cardX + 4, y + 1, unicode.sub(value, 1, cardWidth - 8))
    end
    button(center - 10, cardY + 14, 20, t.next)
  elseif state.step == 4 then
    gpu.setForeground(0xFFFFFF)
    gpu.set(center - math.floor(unicode.len(t.license) / 2), cardY + 4, t.license)
    gpu.setForeground(0xB9E4FF)
    gpu.set(cardX + 4, cardY + 7, t.licenseLabel)
    gpu.setBackground(0x07549A)
    gpu.fill(cardX + 3, cardY + 9, cardWidth - 6, 1, " ")
    gpu.setForeground(0xFFFFFF)
    gpu.set(cardX + 4, cardY + 9, unicode.sub(state.licenseKey, 1, cardWidth - 8))
    button(center - 10, cardY + 13, 20, t.next)
  end
  gpu.setBackground(0x153B5A)
  gpu.setForeground(state.message ~= "" and 0xFFB4B4 or 0xB9E4FF)
  local footer = state.message ~= "" and state.message or t.click
  gpu.set(cardX + 2, math.min(height - 2, cardY + 16), unicode.sub(footer, 1, cardWidth - 4))
  gpu.setForeground(0x748AA0)
  gpu.set(2, height, t.exit)
  gpu.setBackground(0x10273C)
end

local function drawProgress(index, progress, message)
  local t = text[state.language]
  local width, height, cardX, cardY, cardWidth = screenBase(t.starting)
  local center = cardX + math.floor(cardWidth / 2)
  gpu.setForeground(0x9FE5FF)
  gpu.set(center - math.floor(unicode.len(t.phase[index]) / 2), cardY + 4, t.phase[index])
  local barWidth = math.max(10, cardWidth - 12)
  local barX = cardX + math.floor((cardWidth - barWidth) / 2)
  gpu.setBackground(0x204D70)
  gpu.fill(barX, cardY + 8, barWidth, 1, " ")
  gpu.setBackground(0x24A0ED)
  gpu.fill(barX, cardY + 8, math.floor(barWidth * progress), 1, " ")
  gpu.setBackground(0x153B5A)
  gpu.setForeground(0xFFFFFF)
  gpu.set(cardX + 3, cardY + 10, tostring(math.floor(progress * 100)) .. "%")
  gpu.setForeground(0xB9E4FF)
  gpu.set(cardX + 3, cardY + 12, unicode.sub(tostring(message or ""), 1, cardWidth - 6))
  gpu.setBackground(0x10273C)
end

local function validateAccount()
  local t = text[state.language]
  if state.username == "" or state.displayName:match("^%s*$")
    or state.password == "" or state.confirmation == "" then return nil, t.required end
  if not state.username:lower():match("^[a-z0-9_-]+$")
    or #state.username < 3 or #state.username > 32 then return nil, t.usernameError end
  if #state.password < 12 or #state.password > 256 then return nil, t.passwordError end
  if state.password ~= state.confirmation then return nil, t.passwordMismatch end
  return true
end

local function downloadFiles()
  for index, item in ipairs(files) do
    local target = STAGING .. "/" .. item.target
    local created, createError = ensureParent(target)
    if not created then return nil, createError end
    local removed, removeError = removePath(target)
    if not removed then return nil, removeError end
    drawProgress(1, index / #files / 7, "Téléchargement " .. index .. "/" .. #files .. " : " .. item.source)
    local commandOk, downloaded, downloadError = pcall(shell.execute,
      'wget -f "' .. BASE_URL .. item.source .. '" "' .. target .. '"')
    if not commandOk or not downloaded then
      return nil, "Téléchargement impossible (" .. item.source .. ") : "
        .. tostring(commandOk and downloadError or downloaded)
    end
    local size = filesystem.size(target)
    if not size or size == 0 then return nil, "Fichier vide ou illisible : " .. item.source end
    if item.source:match("%.lua$") then
      local chunk, syntaxError = loadfile(target)
      if not chunk then return nil, "Syntaxe Lua invalide (" .. item.source .. ") : " .. tostring(syntaxError) end
    end
  end
  return true
end

local function activateOnline()
  package.path = STAGING .. "/?.lua;" .. STAGING .. "/?/init.lua;" .. package.path
  local crypto = require("System.crypto")
  local remote = require("System.remote")
  local machineId, machineError = crypto.deviceIdentity(computer.address())
  if not machineId then return nil, machineError end
  local activated, activationError = remote.post("/api/license/activate", {
    licenseKey = state.licenseKey:upper(), machineId = machineId, version = "1"
  })
  if not activated or activated.valid ~= true then
    return nil, "Vérification Cloudflare refusée : " .. tostring(activationError or "réponse invalide")
  end
  return true
end

local function installFiles()
  local installed = {}
  for index, item in ipairs(files) do
    local temporary = STAGING .. "/" .. item.target
    local target = ROOT .. "/" .. item.target
    local backup = BACKUP .. "/" .. item.target
    local created, createError = ensureParent(target)
    if not created then return nil, createError, installed end
    created, createError = ensureParent(backup)
    if not created then return nil, createError, installed end
    local removed, removeError = removePath(backup)
    if not removed then return nil, removeError, installed end
    local hadPrevious = filesystem.exists(target)
    if hadPrevious then
      local saved, saveError = filesystem.rename(target, backup)
      if not saved then return nil, "Sauvegarde impossible : " .. tostring(saveError), installed end
    end
    local moved, moveError = filesystem.rename(temporary, target)
    if not moved then
      if hadPrevious then filesystem.rename(backup, target) end
      return nil, "Copie impossible : " .. tostring(moveError), installed
    end
    installed[#installed + 1] = {target = target, backup = backup, hadPrevious = hadPrevious}
    drawProgress(3, (2 + index / #files) / 7, "Installation " .. index .. "/" .. #files .. " : " .. item.target)
  end
  return true, nil, installed
end

local function rollback(installed)
  for index = #installed, 1, -1 do
    local item = installed[index]
    removePath(item.target)
    if item.hadPrevious and filesystem.exists(item.backup) then
      filesystem.rename(item.backup, item.target)
    end
  end
end

local function writeSerialized(path, value)
  local created, createError = ensureParent(path)
  if not created then return nil, createError end
  local file, openError = io.open(path, "w")
  if not file then return nil, openError end
  local written, writeError = file:write(require("serialization").serialize(value))
  file:close()
  if not written then return nil, writeError end
  return true
end

local function configureInterface()
  local serialization = require("serialization")
  local settings = {
    version = "1", language = state.language, wallpaper = 0x8CCBFA,
    accent = 0x0078D7, username = state.displayName, timezoneOffset = 0,
    storeRepository = "LeNoobInconnu/OS", desktopIcons = {}
  }
  for _, item in ipairs({
    {ROOT .. "/Config/settings.cfg", settings},
    {ROOT .. "/Config/config.cfg", {version = "1", language = state.language}},
    {ROOT .. "/Config/desktop.cfg", {icons = {}}}
  }) do
    local saved, saveError = writeSerialized(item[1], item[2])
    if not saved then return nil, saveError end
  end
  return true
end

local function installStore()
  for _, path in ipairs({ROOT .. "/Apps", ROOT .. "/StoreApps", ROOT .. "/Users",
    ROOT .. "/Temp", ROOT .. "/Config", ROOT .. "/Cache"}) do
    local created, createError = ensureDirectory(path)
    if not created then return nil, createError end
  end
  if not filesystem.exists(ROOT .. "/Apps/calculator.lua") then
    return nil, "Application Calculatrice manquante après la copie."
  end
  if not filesystem.exists(ROOT .. "/Apps/notepad/main.lua") then
    return nil, "Application Bloc-notes manquante après la copie."
  end
  if not filesystem.exists(ROOT .. "/StoreApps/notepad/main.lua") then
    return nil, "Bloc-notes du catalogue manquant après la copie."
  end
  return true
end

local function registerAccount()
  package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path
  local account = require("System.account")
  local result, registerError = account.register(
    state.username:lower(), state.displayName, state.password, state.licenseKey:upper())
  if not result then return nil, registerError end
  return true
end

local function saveLicense()
  local license = require("System.license")
  local activated, code, activationError = license.activate(state.licenseKey:upper())
  if not activated then return nil, tostring(code) .. " " .. tostring(activationError) end
  return true
end

local function runInstallation()
  local created, createError = ensureDirectory(ROOT .. "/Temp")
  if not created then return nil, createError end
  local removed, removeError = removePath(STAGING)
  if not removed then return nil, "Préparation impossible : " .. tostring(removeError) end
  removed, removeError = removePath(BACKUP)
  if not removed then return nil, "Préparation impossible : " .. tostring(removeError) end
  created, createError = ensureDirectory(STAGING)
  if not created then return nil, createError end
  created, createError = ensureDirectory(BACKUP)
  if not created then return nil, createError end

  drawProgress(1, 0, "Préparation des fichiers")
  local prepared, prepareError = downloadFiles()
  if not prepared then return nil, prepareError end

  drawProgress(2, 1 / 7, "Contact du serveur de licences")
  local verified, verifyError = activateOnline()
  if not verified then return nil, verifyError end
  drawProgress(2, 2 / 7, "Licence acceptée par le serveur")

  local copied, copyError, installed = installFiles()
  if not copied then rollback(installed); return nil, copyError end

  drawProgress(4, 4 / 7, "Enregistrement de la langue et des préférences")
  local configured, configError = configureInterface()
  if not configured then rollback(installed); return nil, configError end

  drawProgress(5, 5 / 7, "Installation des applications incluses")
  local storeInstalled, storeError = installStore()
  if not storeInstalled then rollback(installed); return nil, storeError end

  drawProgress(6, 6 / 7, "Création du compte sur le serveur")
  local registered, registerError = registerAccount()
  if not registered then rollback(installed); return nil, registerError end

  drawProgress(7, 0.98, "Enregistrement local de la licence vérifiée")
  local licensed, licenseError = saveLicense()
  if not licensed then rollback(installed); return nil, licenseError end

  for _, item in ipairs(installed) do
    if item.hadPrevious then removePath(item.backup) end
  end
  drawProgress(7, 1, text[state.language].complete)
  return true
end

local function formValues()
  if state.step == 3 then
    return {state.username, state.displayName, state.password, state.confirmation}
  elseif state.step == 4 then
    return {state.licenseKey}
  end
  return {}
end

local function focusAt(x, y)
  local _, _, cardX, cardY = screenBase("")
  if state.step == 3 then
    for index = 1, 4 do
      if y == cardY + 6 + (index - 1) * 2
        and x >= cardX + 3 then state.focus = index; return end
    end
  elseif state.step == 4 and y == cardY + 9 then
    state.focus = 1
  end
end

local function nextStep()
  local t = text[state.language]
  state.message = ""
  if state.step == 1 then
    state.step = 2
  elseif state.step == 2 then
    state.step = 3
    state.focus = 1
  elseif state.step == 3 then
    local valid, validationError = validateAccount()
    if not valid then state.message = validationError; return end
    state.step = 4
    state.focus = 1
  elseif state.step == 4 then
    if not state.licenseKey:upper():match("^LNI%-%w%w%w%w%-%w%w%w%w%-%w%w%w%w$") then
      state.message = t.licenseError
      return
    end
    state.licenseKey = state.licenseKey:upper()
    local installOk, installed, installError = pcall(runInstallation)
    if not installOk then installed, installError = nil, installed end
    if not installed then
      state.message = t.error .. tostring(installError)
      local width, height = gpu.getResolution()
      gpu.setBackground(0x153B5A)
      gpu.setForeground(0xFFB4B4)
      gpu.set(3, height - 2, unicode.sub(state.message, 1, width - 6))
      return
    end
    local _, height = gpu.getResolution()
    button(math.floor(gpu.getResolution() / 2) - 8, height - 3, 16, t.restart)
    while true do
      local name, _, x, y = event.pull()
      if name == "key_down" and (x == 28 or x == 13) then computer.shutdown(true) end
      if name == "touch" and y == height - 3 then computer.shutdown(true) end
    end
  end
end

drawWizard()
while true do
  local name, _, a, b = event.pull()
  if name == "key_down" then
    local char, code = a, b
    if code == 1 then return end
    if state.step == 1 then
      if char == 49 then state.language = "fr"; nextStep()
      elseif char == 50 then state.language = "en"; nextStep() end
    elseif state.step == 2 then
      if char == 13 or code == 28 then nextStep() end
    elseif char == 8 or code == 14 then
      local values = formValues()
      local value = values[state.focus]
      if value then
        values[state.focus] = unicode.sub(value, 1, math.max(0, unicode.len(value) - 1))
        if state.step == 3 then
          state.username, state.displayName, state.password, state.confirmation = values[1], values[2], values[3], values[4]
        else
          state.licenseKey = values[1]
        end
      end
    elseif char == 9 or code == 15 then
      local maximum = state.step == 3 and 4 or 1
      state.focus = state.focus % maximum + 1
    elseif char == 13 or code == 28 then
      if state.step == 3 and state.focus < 4 then state.focus = state.focus + 1
      elseif state.step == 3 or state.step == 4 then nextStep() end
    elseif type(char) == "number" and char >= 32 and char ~= 127 then
      local values = formValues()
      local value = values[state.focus]
      local maxLength = 128
      if state.step == 3 and (state.focus == 3 or state.focus == 4) then maxLength = 256 end
      if value and unicode.len(value) < maxLength then
        value = value .. unicode.char(char)
        if state.step == 3 then
          if state.focus == 1 then state.username = value
          elseif state.focus == 2 then state.displayName = value
          elseif state.focus == 3 then state.password = value
          else state.confirmation = value end
        else
          state.licenseKey = value
        end
      end
    end
  elseif name == "touch" then
    local width, height, cardX, cardY, cardWidth = screenBase("")
    local center = cardX + math.floor(cardWidth / 2)
    if state.step == 1 then
      if b == cardY + 8 and a < center then state.language = "fr"; nextStep()
      elseif b == cardY + 8 then state.language = "en"; nextStep() end
    elseif state.step == 2 then
      if b == cardY + 7 then nextStep() end
    elseif state.step == 3 then
      focusAt(a, b)
      if b == cardY + 14 then nextStep() end
    elseif state.step == 4 then
      focusAt(a, b)
      if b == cardY + 13 then nextStep() end
    end
  elseif name == "screen_resized" then
    gpu.setBackground(0x10273C)
  end
  drawWizard()
end
