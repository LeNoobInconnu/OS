local unicode = require("unicode")

local JSON = {}
JSON.null = {}

local function quote(value)
  return '"' .. value:gsub('[%z\1-\31\\"]', function(character)
    local escapes = {
      ['"'] = '\\"',
      ["\\"] = "\\\\",
      ["\b"] = "\\b",
      ["\f"] = "\\f",
      ["\n"] = "\\n",
      ["\r"] = "\\r",
      ["\t"] = "\\t"
    }
    return escapes[character] or string.format("\\u%04x", character:byte())
  end) .. '"'
end

local function encode(value, stack, depth)
  if depth > 16 then error("JSON trop imbriqué") end
  if value == JSON.null then return "null" end
  local kind = type(value)
  if kind == "nil" then return "null" end
  if kind == "boolean" then return value and "true" or "false" end
  if kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then error("Nombre JSON invalide") end
    return tostring(value)
  end
  if kind == "string" then return quote(value) end
  if kind ~= "table" then error("Type JSON invalide : " .. kind) end
  if stack[value] then error("Cycle JSON détecté") end
  if next(value) == nil then return "{}" end
  stack[value] = true

  local arrayLength, isArray = 0, true
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
      isArray = false
      break
    end
    if key > arrayLength then arrayLength = key end
  end
  local result = {}
  if isArray then
    for index = 1, arrayLength do result[index] = encode(value[index], stack, depth + 1) end
    stack[value] = nil
    return "[" .. table.concat(result, ",") .. "]"
  end

  local keys = {}
  for key in pairs(value) do
    if type(key) ~= "string" then error("Les clés d'objet JSON doivent être du texte") end
    keys[#keys + 1] = key
  end
  table.sort(keys)
  for _, key in ipairs(keys) do
    result[#result + 1] = quote(key) .. ":" .. encode(value[key], stack, depth + 1)
  end
  stack[value] = nil
  return "{" .. table.concat(result, ",") .. "}"
end

function JSON.encode(value)
  return encode(value, {}, 0)
end

function JSON.decode(source)
  if type(source) ~= "string" then return nil, "La réponse JSON doit être du texte." end
  local position, length = 1, #source

  local function skipWhitespace()
    while position <= length and source:sub(position, position):match("%s") do position = position + 1 end
  end

  local function parseString()
    position = position + 1
    local result, start = {}, position
    while position <= length do
      local byte = source:byte(position)
      if byte == 34 then
        result[#result + 1] = source:sub(start, position - 1)
        position = position + 1
        return table.concat(result)
      elseif byte == 92 then
        result[#result + 1] = source:sub(start, position - 1)
        position = position + 1
        local escape = source:sub(position, position)
        local simple = {['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t"}
        if simple[escape] then
          result[#result + 1] = simple[escape]
          position = position + 1
        elseif escape == "u" then
          local hex = source:sub(position + 1, position + 4)
          if #hex ~= 4 or not hex:match("^%x%x%x%x$") then error("Échappement Unicode invalide") end
          local codepoint = tonumber(hex, 16)
          position = position + 5
          if codepoint >= 0xD800 and codepoint <= 0xDBFF then
            if source:sub(position, position + 1) ~= "\\u" then error("Paire Unicode invalide") end
            local lowHex = source:sub(position + 2, position + 5)
            local low = tonumber(lowHex, 16)
            if not low or low < 0xDC00 or low > 0xDFFF then error("Paire Unicode invalide") end
            codepoint = 0x10000 + (codepoint - 0xD800) * 0x400 + low - 0xDC00
            position = position + 6
          elseif codepoint >= 0xDC00 and codepoint <= 0xDFFF then
            error("Caractère Unicode isolé")
          end
          result[#result + 1] = unicode.char(codepoint)
        else
          error("Échappement JSON invalide")
        end
        start = position
      elseif byte < 32 then
        error("Caractère de contrôle interdit")
      else
        position = position + 1
      end
    end
    error("Chaîne JSON non terminée")
  end

  local function parseNumber()
    local start = position
    if source:sub(position, position) == "-" then position = position + 1 end
    local first = source:sub(position, position)
    if first == "0" then
      position = position + 1
      if source:sub(position, position):match("%d") then error("Zéro JSON avec chiffres initiaux") end
    elseif first:match("[1-9]") then
      repeat position = position + 1 until not source:sub(position, position):match("%d")
    else
      error("Nombre JSON invalide")
    end
    if source:sub(position, position) == "." then
      position = position + 1
      if not source:sub(position, position):match("%d") then error("Fraction JSON invalide") end
      repeat position = position + 1 until not source:sub(position, position):match("%d")
    end
    local exponent = source:sub(position, position)
    if exponent == "e" or exponent == "E" then
      position = position + 1
      local sign = source:sub(position, position)
      if sign == "+" or sign == "-" then position = position + 1 end
      if not source:sub(position, position):match("%d") then error("Exposant JSON invalide") end
      repeat position = position + 1 until not source:sub(position, position):match("%d")
    end
    local number = tonumber(source:sub(start, position - 1))
    if not number then error("Nombre JSON invalide") end
    return number
  end

  local parseValue
  local function parseArray(depth)
    position = position + 1
    skipWhitespace()
    local result = {}
    if source:sub(position, position) == "]" then position = position + 1; return result end
    while true do
      result[#result + 1] = parseValue(depth + 1)
      skipWhitespace()
      local separator = source:sub(position, position)
      if separator == "]" then position = position + 1; return result end
      if separator ~= "," then error("Tableau JSON mal formé") end
      position = position + 1
      skipWhitespace()
    end
  end

  local function parseObject(depth)
    position = position + 1
    skipWhitespace()
    local result = {}
    if source:sub(position, position) == "}" then position = position + 1; return result end
    while true do
      if source:sub(position, position) ~= '"' then error("Clé d'objet JSON invalide") end
      local key = parseString()
      if result[key] ~= nil then error("Clé JSON dupliquée") end
      skipWhitespace()
      if source:sub(position, position) ~= ":" then error("Objet JSON sans séparateur") end
      position = position + 1
      result[key] = parseValue(depth + 1)
      skipWhitespace()
      local separator = source:sub(position, position)
      if separator == "}" then position = position + 1; return result end
      if separator ~= "," then error("Objet JSON mal formé") end
      position = position + 1
      skipWhitespace()
    end
  end

  parseValue = function(depth)
    if depth > 16 then error("JSON trop imbriqué") end
    skipWhitespace()
    local token = source:sub(position, position)
    if token == '"' then return parseString() end
    if token == "{" then return parseObject(depth) end
    if token == "[" then return parseArray(depth) end
    if token == "-" or token:match("%d") then return parseNumber() end
    if source:sub(position, position + 3) == "true" then position = position + 4; return true end
    if source:sub(position, position + 4) == "false" then position = position + 5; return false end
    if source:sub(position, position + 3) == "null" then position = position + 4; return JSON.null end
    error("Valeur JSON invalide")
  end

  local ok, value = pcall(function()
    local result = parseValue(0)
    skipWhitespace()
    if position <= length then error("Données après la valeur JSON") end
    return result
  end)
  if not ok then return nil, tostring(value) end
  return value
end

return JSON
