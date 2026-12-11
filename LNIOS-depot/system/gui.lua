local component = require("component")
local computer = require("computer")
local filesystem = require("filesystem")
local unicode = require("unicode")
local gpu = component.gpu

local GUI = {}
GUI.__index = GUI
GUI.name = "lniGUI"

local colors = {
  black = 0x10273C,
  night = 0x8CCBFA,
  navy = 0x07549A,
  blue = 0x1675C5,
  cyan = 0x9FE5FF,
  white = 0xFFFFFF,
  panel = 0x153B5A,
  taskbar = 0x10273C,
  border = 0xB9E4FF
}

local imageLibrary
local imageLoadError
local imageLoadAttempted = false
local imageCache = {}

local function loadStoreIcon(path)
  if not imageLoadAttempted then
    imageLoadAttempted = true
    local loaded, library = pcall(require, "image")
    if loaded and type(library) == "table" and type(library.load) == "function"
      and type(library.draw) == "function" then
      imageLibrary = library
    else
      imageLoadError = loaded and "API image.load/image.draw indisponible" or tostring(library)
    end
  end
  if not imageLibrary then return nil, imageLoadError end
  if imageCache[path] then return imageCache[path] end
  local size = filesystem.size(path)
  if not size or size > 8192 then return nil, "fichier supérieur à 8 Ko ou illisible" end
  local loaded, picture = pcall(imageLibrary.load, path)
  if not loaded then return nil, tostring(picture) end
  if type(picture) ~= "table" or type(picture.width) ~= "number"
    or type(picture.height) ~= "number" or picture.width < 1 or picture.width > 4
    or picture.height < 1 or picture.height > 3 then
    return nil, "dimensions d'icône requises : 1-4 x 1-3 caractères"
  end
  imageCache[path] = picture
  return picture
end

function GUI.new()
  local width, height = gpu.getResolution()
  return setmetatable({
    gpu = gpu,
    width = width,
    height = height,
    menu = nil,
    windows = {},
    selectedIcon = nil,
    desktopBottom = math.max(1, height - 4)
  }, GUI)
end

function GUI:refreshResolution()
  self.width, self.height = gpu.getResolution()
  self.desktopBottom = math.max(1, self.height - 4)
  for _, window in ipairs(self.windows) do
    if window.maximized then
      window.x, window.y = 1, 2
      window.width = self.width
      window.height = math.max(1, self.desktopBottom - 1)
    else
      window.width = math.min(window.width, self.width)
      window.height = math.min(window.height, math.max(1, self.desktopBottom - 1))
      window.x = math.max(1, math.min(window.x, self.width - window.width + 1))
      window.y = math.max(2, math.min(window.y, self.desktopBottom - window.height + 1))
    end
  end
end

function GUI:fill(x, y, width, height, background, character)
  x, y = math.floor(x), math.floor(y)
  local left = math.max(1, x)
  local top = math.max(1, y)
  local right = math.min(self.width, x + width - 1)
  local bottom = math.min(self.height, y + height - 1)
  if right < left or bottom < top then return end
  gpu.setBackground(background or colors.black)
  gpu.fill(left, top, right - left + 1, bottom - top + 1, character or " ")
end

function GUI:text(x, y, value, foreground, background, maxWidth)
  if y < 1 or y > self.height or x > self.width then return end
  value = tostring(value or "")
  local available = maxWidth or (self.width - x + 1)
  if x < 1 then
    value = unicode.sub(value, 2 - x)
    available = available + x - 1
    x = 1
  end
  available = math.min(available, self.width - x + 1)
  if available <= 0 then return end
  value = unicode.sub(value, 1, available)
  gpu.setForeground(foreground or colors.white)
  if background then gpu.setBackground(background) end
  gpu.set(x, y, value)
end

function GUI:createButton(x, y, width, label, selected, buttonColor)
  if width < 3 then return end
  local background = buttonColor or (selected and colors.navy or 0x204D70)
  self:fill(x, y, width, 1, background)
  local labelX = x + math.max(1, math.floor((width - unicode.len(label)) / 2))
  self:text(labelX, y, label, colors.white, background, width - 2)
end

function GUI:createMenu(x, y, width, height, appItems, powerItems, config)
  self:fill(x, y, width, height, colors.panel)
  local sidebarWidth = math.min(20, math.max(12, math.floor(width * 0.38)))
  self:fill(x, y, sidebarWidth, height, colors.taskbar)
  self:text(x + 2, y + 1, "LeNoobInconnu OS", colors.white, colors.taskbar, sidebarWidth - 3)
  local visibleApps = math.min(#appItems, 6)
  for index = 1, visibleApps do
    local item = appItems[index]
    local row = y + 3 + index
    if row < y + height - 4 then
      local saved = config and type(config.desktopIcons) == "table" and config.desktopIcons[item.action]
      if type(saved) ~= "table" then saved = nil end
      self:text(x + 2, row, saved and saved.label or item.label, colors.white, colors.taskbar, sidebarWidth - 3)
    end
  end
  self:text(x + 2, y + 10, "Raccourcis", colors.cyan, colors.taskbar, sidebarWidth - 3)
  self:fill(x + 1, y + height - 5, sidebarWidth - 2, 1, colors.border)
  for index, item in ipairs(powerItems) do
    local row = y + height - #powerItems - 1 + index
    if row < y + height then
      self:text(x + 2, row, item.label, colors.white, colors.taskbar, sidebarWidth - 3)
    end
  end

  local panelX = x + sidebarWidth + 2
  local tileWidth = math.min(13, math.max(7, math.floor((width - sidebarWidth - 5) / 2)))
  self:text(panelX, y + 1, "Bienvenue !", colors.cyan, colors.panel, width - sidebarWidth - 3)
  for index = 1, visibleApps do
    local item = appItems[index]
    local column = (index - 1) % 2
    local row = math.floor((index - 1) / 2)
    local tileX = panelX + column * (tileWidth + 1)
    local tileY = y + 3 + row * 5
    if tileY + 3 < y + height then
      local saved = config and type(config.desktopIcons) == "table" and config.desktopIcons[item.action]
      if type(saved) ~= "table" then saved = nil end
      local label = saved and saved.label or item.shortLabel
      self:fill(tileX, tileY, tileWidth, 4, colors.navy)
      local iconX = tileX + math.max(1, math.floor((tileWidth - unicode.len(item.symbol)) / 2))
      self:text(iconX, tileY, item.symbol, colors.cyan, colors.navy, tileWidth - 2)
      self:text(tileX + 1, tileY + 2, label, colors.white, colors.navy, tileWidth - 2)
    end
  end
end

local function desktopIcons(applications)
  local icons = {
    {id = "system", label = "Poste PC", shortLabel = "PC", symbol = "PC", foreground = colors.cyan},
    {id = "folders", label = "Fichiers", shortLabel = "Fichiers", symbol = "DIR", foreground = 0xFFD34E},
    {id = "terminal", label = "Terminal", shortLabel = "Terminal", symbol = ">_", foreground = 0x6CE7A2},
    {id = "settings", label = "Réglages", shortLabel = "Réglages", symbol = "CFG", foreground = colors.white},
    {id = "updater", label = "Mise à jour", shortLabel = "Actualiser", symbol = "UPD", foreground = colors.cyan},
    {id = "store", label = "LNI Store", shortLabel = "Store", symbol = "ST", foreground = colors.cyan}
  }
  for _, app in ipairs(applications or {}) do
    icons[#icons + 1] = {
      id = app.id,
      label = app.name,
      shortLabel = app.shortName or app.name,
      symbol = app.symbol or "APP",
      foreground = 0xFFFFFF
    }
  end
  return icons
end

local function iconData(icon, index, config, screenWidth, desktopBottom)
  local column = (index - 1) % 3
  local row = math.floor((index - 1) / 3)
  local saved = config and type(config.desktopIcons) == "table" and config.desktopIcons[icon.id]
  if type(saved) ~= "table" then saved = nil end
  local defaultX, defaultY = 3 + column * 14, 4 + row * 8
  local x = saved and type(saved.x) == "number" and saved.x or defaultX
  local y = saved and type(saved.y) == "number" and saved.y or defaultY
  return {
    x = math.max(1, math.min(screenWidth - 11, x)),
    y = math.max(2, math.min(desktopBottom - 5, y)),
    label = saved and type(saved.label) == "string" and saved.label or icon.label,
    hidden = saved and saved.hidden == true or false
  }
end

function GUI:snapIcon(x, y)
  local gridX, gridY = 3, 4
  local cellWidth, cellHeight = 14, 8
  local iconWidth, iconHeight = 12, 6
  local columns = math.max(1, math.floor((self.width - gridX - iconWidth) / cellWidth) + 1)
  local rows = math.max(1, math.floor((self.desktopBottom - gridY - iconHeight) / cellHeight) + 1)
  local column = math.max(0, math.min(columns - 1, math.floor((x - gridX + cellWidth / 2) / cellWidth)))
  local row = math.max(0, math.min(rows - 1, math.floor((y - gridY + cellHeight / 2) / cellHeight)))
  return gridX + column * cellWidth, gridY + row * cellHeight
end

function GUI:iconAt(x, y, config)
  local icons = desktopIcons(self.applicationIcons)
  for index, icon in ipairs(icons) do
    local data = iconData(icon, index, config, self.width, self.desktopBottom)
    if not data.hidden and x >= data.x and x < data.x + 12 and y >= data.y and y < data.y + 6 then
      return icon.id, data.x, data.y
    end
  end
end

function GUI:drawWallpaper(config)
  self:fill(1, 1, self.width, self.height, config and config.wallpaper or colors.night)
end

function GUI:drawIcons(config)
  for index, icon in ipairs(desktopIcons(self.applicationIcons)) do
    local data = iconData(icon, index, config, self.width, self.desktopBottom)
    if not data.hidden then
      local x, y = data.x, data.y
      local background = self.selectedIcon == icon.id and 0x70B9EA or 0x4A9BDD
      self:fill(x, y, 12, 6, background)
      self:fill(x + 1, y + 1, 10, 2, 0x1768A9)
      local symbolX = x + math.max(1, math.floor((10 - unicode.len(icon.symbol)) / 2)) + 1
      self:text(symbolX, y + 1, icon.symbol, icon.foreground, 0x1768A9, 10)
      local label = unicode.sub(data.label, 1, 12)
      local labelX = x + math.max(0, math.floor((12 - unicode.len(label)) / 2))
      self:text(labelX, y + 4, label, colors.white, background, 12)
    end
  end
end

function GUI:drawTitle()
  local title = "LNI OS"
  local width = unicode.len(title) + 4
  local x = math.max(1, self.width - width)
  self:fill(x, 2, width, 3, colors.navy)
  self:text(x + 2, 3, title, colors.white, colors.navy, width - 4)
end

function GUI:drawDesktop(config)
  self:refreshResolution()
  self:drawWallpaper(config)
  self:drawIcons(config)
  self:drawTitle()
end

function GUI:createDesktop(config)
  return self:drawDesktop(config)
end

function GUI:openWindow(app, title, state)
  local isStore = app == "store"
  local normalWidth = math.max(1, math.min(54, self.width - 2))
  local normalHeight = math.max(1, math.min(15, self.desktopBottom - 1))
  local width = isStore and self.width or normalWidth
  local height = isStore and math.max(1, self.desktopBottom - 1)
    or normalHeight
  local taskbarLabels = {
    system = "Poste PC",
    folders = "Fichiers",
    settings = "Réglages",
    terminal = "Terminal",
    updater = "Mise à jour",
    store = "Store",
    shortcutManager = "Raccourcis"
  }
  local window = {
    app = app,
    title = title,
    taskbarLabel = taskbarLabels[app] or title,
    state = state or {},
    x = isStore and 1 or math.max(1, math.floor((self.width - width) / 2) + 1),
    y = isStore and 2 or math.max(2, math.floor((self.desktopBottom - height) / 2)),
    width = width,
    height = height,
    minimized = false,
    maximized = isStore
  }
  if isStore then
    window.restoreGeometry = {
      x = math.max(1, math.floor((self.width - normalWidth) / 2) + 1),
      y = math.max(2, math.floor((self.desktopBottom - normalHeight) / 2)),
      width = normalWidth,
      height = normalHeight
    }
  end
  table.insert(self.windows, window)
  return window
end

function GUI:setApplicationIcons(applications)
  self.applicationIcons = applications or {}
end

function GUI:getStoreLayout(window)
  local apps = window.state.apps or {}
  local cardsPerPage = math.max(1, math.floor((window.height - 7) / 6))
  local pageCount = math.max(1, math.ceil(#apps / cardsPerPage))
  local page = math.max(1, math.min(window.state.page or 1, pageCount))
  return {
    cardTop = 5,
    cardStride = 6,
    cardsPerPage = cardsPerPage,
    page = page,
    pageCount = pageCount,
    first = (page - 1) * cardsPerPage + 1,
    last = math.min(#apps, page * cardsPerPage),
    actionX = window.width - 20,
    actionWidth = 18
  }
end

function GUI:drawAppWindow(window, config)
  if window.minimized then return end
  local x, y, width, height = window.x, window.y, window.width, window.height
  self:fill(x + 1, y + 1, width, height, colors.black)
  self:fill(x, y, width, height, colors.panel)
  self:fill(x, y, width, 1, colors.navy)
  self:text(x + 1, y, window.title, colors.white, colors.navy, width - 11)
  self:text(x + width - 9, y, "[_]", colors.white, colors.navy, 3)
  self:text(x + width - 6, y, "[□]", colors.white, colors.navy, 3)
  self:text(x + width - 3, y, "[X]", colors.white, 0x982D42, 3)

  local state = window.state
  if window.appModule then
    if not window.appError then
      local ok, failure = pcall(window.appModule.draw, window.appGui or self, window, state, window.appAPI)
      if not ok then window.appError = tostring(failure) end
    end
    if window.appError then
      self:text(x + 2, y + 2, "Cette application a planté. Fermez-la avec [X].", colors.cyan, colors.panel, width - 4)
      self:text(x + 2, y + 4, window.appError, colors.white, colors.panel, width - 4)
      return
    end
    if window.appAPI and window.appAPI.getNotification then
      local notification = window.appAPI.getNotification()
      if notification then self:text(x + 2, y + height - 2, notification, colors.cyan, nil, width - 4) end
    end
    return
  elseif window.app == "store" then
    local layout = self:getStoreLayout(window)
    local apps = state.apps or {}
    self:text(x + 2, y + 2,
      "LNI STORE  |  " .. #apps .. " applications  |  Page " .. layout.page .. "/" .. layout.pageCount,
      colors.cyan, nil, width - 22)
    self:text(x + 2, y + 3,
      (window.state.searchFocused and "Recherche: " or "Rechercher: ")
        .. (window.state.search or "") .. (window.state.searchFocused and "_" or "  (cliquer et saisir)"),
      colors.night, nil, width - 22)
    self:createButton(x + width - 16, y + 2, 14, "[Actualiser]", false, 0x176B86)
    if #apps == 0 then
      self:text(x + 2, y + 6, state.message or "Aucune application trouvee.", colors.white, nil, width - 4)
    else
      for index = layout.first, layout.last do
        local app = apps[index]
        local installed = state.installed and state.installed[app.id]
        local displayName = installed and installed.name or app.name
        local cardY = y + layout.cardTop + (index - layout.first) * layout.cardStride
        local cardColor = state.selected == index and 0x1B5480 or 0x183850
        local accentColor = state.selected == index and colors.cyan or 0x397FA8
        local actionX = x + layout.actionX
        self:fill(x + 2, cardY, width - 4, 5, cardColor)
        self:fill(x + 2, cardY, width - 4, 1, accentColor)
        self:fill(x + 2, cardY + 1, 1, 3, accentColor)
        self:fill(x + 2, cardY + 4, width - 4, 1, 0x244D68)
        local iconRendered = false
        if app.icon and app.source then
          local picture, iconError = loadStoreIcon(app.source .. "/" .. app.icon)
          if picture then
            local drawn, drawError = pcall(imageLibrary.draw, x + 4, cardY + 1, picture)
            iconRendered = drawn
            if not drawn then
              state.iconErrors = state.iconErrors or {}
              state.iconErrors[app.id] = tostring(drawError)
            else
              if state.iconErrors then state.iconErrors[app.id] = nil end
            end
          else
            state.iconErrors = state.iconErrors or {}
            state.iconErrors[app.id] = tostring(iconError)
          end
        end
        if not iconRendered then
          local iconLabel = app.icon and "[PIC]" or "[" .. unicode.sub(displayName, 1, 1) .. "]"
          self:text(x + 4, cardY + 1, iconLabel, colors.cyan, cardColor, 5)
        end
        self:text(x + 10, cardY + 1, displayName, colors.white, cardColor, layout.actionX - 12)
        local description = (installed and installed.description)
          or app.description
          or (displayName .. " pour LeNoobInconnuOS.")
        self:text(x + 4, cardY + 2, description, colors.white, cardColor, layout.actionX - 6)
        local version = (installed and installed.version) or app.version or "?"
        local category = app.category and (" | " .. app.category) or ""
        local author = app.author and (" | " .. app.author) or ""
        local details = "v" .. tostring(version) .. category .. author
          .. (installed and " | INSTALLÉE" or " | DISPONIBLE")
        self:text(x + 4, cardY + 3, details, colors.night, cardColor, layout.actionX - 6)

        self:createButton(actionX, cardY + 1, layout.actionWidth,
          installed and "[Ouvrir]" or "[Installer]", false, 0x167A4A)
        if installed then
          self:createButton(actionX, cardY + 2, layout.actionWidth, "[Mettre à jour]", false, 0x176B86)
          self:createButton(actionX, cardY + 3, layout.actionWidth, "[Désinstaller]", false, 0x8B3040)
        end
      end
    end

    local footer = state.message or (layout.page .. " / " .. layout.pageCount .. " pages")
    for id, iconError in pairs(state.iconErrors or {}) do
      footer = footer .. " | Icône " .. id .. " : " .. iconError
      break
    end
    self:text(x + 2, y + height - 2, footer, colors.cyan, nil, width - 22)
    self:createButton(x + width - 16, y + height - 2, 7, "[<]", false, 0x334A60)
    self:createButton(x + width - 8, y + height - 2, 7, "[>]", false, 0x334A60)
  end
  if window.app == "system" then
    self:text(x + 2, y + 2, "Informations du systeme", colors.cyan)
    self:text(x + 2, y + 4, "LNI OS 1  |  OpenComputers", colors.white)
    self:text(x + 2, y + 5, "Resolution : " .. self.width .. " x " .. self.height, colors.white)
    self:text(x + 2, y + 6, "Memoire libre : " .. math.floor(computer.freeMemory() / 1024) .. " Ko", colors.white)
    self:text(x + 2, y + 7, "Temps actif : " .. math.floor(computer.uptime()) .. " s", colors.white)
  elseif window.app == "folders" then
    self:text(x + 2, y + 2, "Dossier : " .. (state.path or "/LNI/Users"), colors.cyan, nil, width - 4)
    self:text(x + 2, y + 3, "[..] Retour au dossier parent", colors.white)
    for index = 1, math.min(#(state.entries or {}), height - 6) do
      local entry = state.entries[index]
      self:text(x + 3, y + 4 + index, (entry.directory and "[D] " or "[F] ") .. entry.name,
        entry.directory and colors.cyan or colors.white, nil, width - 6)
    end
    if state.message then self:text(x + 2, y + height - 2, state.message, colors.white, nil, width - 4) end
  elseif window.app == "settings" then
    self:text(x + 2, y + 2,
      config.language == "en" and "Interface settings" or "Paramètres de l'interface", colors.cyan)
    self:text(x + 2, y + 4,
      (config.language == "en" and "Language: English" or "Langue : Français")
        .. "  [click / cliquer]", colors.white, nil, width - 4)
    self:text(x + 2, y + 6,
      config.language == "en" and "Appearance: blue wallpaper  |  click to toggle"
        or "Apparence : fond bleu clair  |  cliquer pour alterner", colors.white, nil, width - 4)
    self:text(x + 2, y + 8,
      (config.language == "en" and "Network: " or "Réseau : ")
        .. (component.isAvailable("internet")
          and (config.language == "en" and "Internet detected" or "Internet détecté")
          or (config.language == "en" and "Internet unavailable" or "Internet indisponible")),
      colors.white, nil, width - 4)
    self:text(x + 2, y + 10,
      (config.language == "en" and "Account: " or "Compte : ")
        .. tostring(config.username or "—"), colors.white, nil, width - 4)
    if state.message then self:text(x + 2, y + height - 2, state.message, colors.cyan) end
  elseif window.app == "terminal" then
    self:text(x + 2, y + 2, "Terminal LNI - commandes : help, ls, pwd, date, clear", colors.cyan, nil, width - 4)
    local available = height - 5
    local first = math.max(1, #state.lines - available + 1)
    for index = first, #state.lines do
      self:text(x + 2, y + 3 + index - first, state.lines[index], colors.white, nil, width - 4)
    end
    self:text(x + 2, y + height - 2, "> " .. state.input .. "_", colors.cyan, nil, width - 4)
  elseif window.app == "updater" then
    self:text(x + 2, y + 2, "Mise à jour de LNI OS", colors.cyan, nil, width - 4)
    self:text(x + 2, y + 4, "Télécharge les fichiers officiels puis vérifie leur syntaxe.",
      colors.white, nil, width - 4)
    self:text(x + 2, y + 5, "Les fichiers actuels sont conservés en cas d'erreur.",
      colors.white, nil, width - 4)
    local buttonLabel = state.busy and "[Téléchargement en cours]"
      or (state.updated and "[Mise à jour terminée]"
      or (state.confirmUpdate and "[Confirmer la mise à jour]" or "[Vérifier et mettre à jour]")
      )
    self:createButton(x + 2, y + 7, math.min(width - 4, unicode.len(buttonLabel) + 2), buttonLabel, false)
    if state.message then self:text(x + 2, y + 9, state.message, colors.cyan, nil, width - 4) end
  elseif window.app == "shortcutManager" then
    self:text(x + 2, y + 2, "Gestion des raccourcis du bureau", colors.cyan, nil, width - 4)
    local icons = desktopIcons(self.applicationIcons)
    local visibleIcons = math.min(#icons, math.max(1, height - 7))
    for index = 1, visibleIcons do
      local icon = icons[index]
      local data = iconData(icon, index, config, self.width, self.desktopBottom)
      local marker = state.selected == icon.id and "> " or "  "
      local status = data.hidden and " (retiré)" or ""
      self:text(x + 2, y + 3 + index, marker .. data.label .. status,
        colors.white, nil, width - 4)
    end
    local shortcuts = type(config.desktopIcons) == "table" and config.desktopIcons or {}
    local selected = shortcuts[state.selected]
    local hidden = type(selected) == "table" and selected.hidden == true
    self:createButton(x + 2, y + height - 3, 16, "[Renommer]", false)
    self:createButton(x + 20, y + height - 3, 18, hidden and "[Restaurer]" or "[Retirer]", false)
  end
end

function GUI:drawContextMenu()
  local menu = self.contextMenu
  if not menu then return end
  local width = 24
  local height = #menu.items + 2
  local x = math.max(1, math.min(menu.x, self.width - width + 1))
  local y = math.max(1, math.min(menu.y, self.desktopBottom - height + 1))
  menu.x, menu.y, menu.width, menu.height = x, y, width, height
  self:fill(x, y, width, height, colors.panel)
  for index, item in ipairs(menu.items) do
    self:text(x + 1, y + index, item.label, colors.white, colors.panel, width - 2)
  end
end

function GUI:drawRenamePrompt()
  local prompt = self.renamePrompt
  if not prompt then return end
  local width = math.min(40, self.width - 2)
  local x = math.max(1, math.floor((self.width - width) / 2) + 1)
  local y = math.max(1, math.floor((self.desktopBottom - 5) / 2))
  self:fill(x, y, width, 5, colors.panel)
  self:text(x + 2, y + 1, "Nouveau nom :", colors.cyan, colors.panel, width - 4)
  self:text(x + 2, y + 2, prompt.value .. "_", colors.white, colors.panel, width - 4)
  self:text(x + 2, y + 4, "Entrée : valider  |  Échap : annuler", colors.white, colors.panel, width - 4)
end

function GUI:getTaskbarLayout()
  local status = (component.isAvailable("modem") and "WIFI" or "WIFI-")
    .. " " .. os.date("%H:%M %d/%m/%Y")
  local statusX = math.max(1, self.width - unicode.len(status) + 1)
  local startX, startWidth = 2, 14
  local nextX = startX + startWidth + 2
  local buttons = {}
  for _, window in ipairs(self.windows) do
    local label = "[" .. window.taskbarLabel .. "]"
    local buttonWidth = unicode.len(label) + 4
    if nextX + buttonWidth < statusX then
      buttons[#buttons + 1] = {
        window = window,
        label = label,
        x = nextX,
        width = buttonWidth
      }
      nextX = nextX + buttonWidth + 1
    end
  end
  return {
    y = self.height - 3,
    status = status,
    statusX = statusX,
    startX = startX,
    startWidth = startWidth,
    buttons = buttons
  }
end

function GUI:drawTaskbar()
  local layout = self:getTaskbarLayout()
  local y = layout.y
  self:fill(1, y, self.width, self.height - y + 1, colors.taskbar)
  self:fill(1, y, self.width, 1, colors.border)
  self:createButton(layout.startX, y + 1, layout.startWidth, "Démarrer", self.menu ~= nil)
  for _, button in ipairs(layout.buttons) do
    self:createButton(button.x, y + 1, button.width, button.label, not button.window.minimized)
  end

  self:text(layout.statusX, y + 1, layout.status, colors.white, colors.taskbar,
    self.width - layout.statusX + 1)
end

function GUI:draw(config)
  self:drawDesktop(config)
  for _, window in ipairs(self.windows) do
    self:drawAppWindow(window, config)
  end
  self:drawTaskbar()
  if self.menu then
    local menuWidth = math.min(54, self.width)
    local menuHeight = math.min(21, math.max(1, self.height - 4))
    local menuY = math.max(1, self.height - 3 - menuHeight)
    self.menu.x, self.menu.y = 1, menuY
    self.menu.width, self.menu.height = menuWidth, menuHeight
    self:createMenu(1, menuY, menuWidth, menuHeight, self.menu.appItems, self.menu.powerItems, config)
  end
  self:drawContextMenu()
  self:drawRenamePrompt()
end

return GUI
