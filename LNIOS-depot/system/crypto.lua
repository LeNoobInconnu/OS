local component = require("component")

local Crypto = {}
local ITERATIONS = 120000
local card

local function isCallable(value)
  if type(value) == "function" then return true end
  local metatable = getmetatable(value)
  return type(metatable) == "table" and type(metatable.__call) == "function"
end

local function getCard()
  if card then return card end
  if not component.isAvailable("data") then
    return nil, "Une Data Card OpenSecurity tier 3 est nécessaire."
  end
  card = component.data
  if not isCallable(card.sha256) or not isCallable(card.encrypt)
    or not isCallable(card.decrypt) or not isCallable(card.random) then
    return nil, "La Data Card ne fournit pas les fonctions cryptographiques requises."
  end
  return card
end

local function xorBytes(value, byte)
  local result = {}
  for index = 1, #value do
    local current, mask, output, bitValue = value:byte(index), byte, 0, 1
    for _ = 1, 8 do
      if current % 2 ~= mask % 2 then output = output + bitValue end
      current, mask, bitValue = math.floor(current / 2), math.floor(mask / 2), bitValue * 2
    end
    result[index] = string.char(output)
  end
  return table.concat(result)
end

local function xorStrings(left, right)
  local result = {}
  for index = 1, #left do
    local a, b, output, bitValue = left:byte(index), right:byte(index), 0, 1
    for _ = 1, 8 do
      if a % 2 ~= b % 2 then output = output + bitValue end
      a, b, bitValue = math.floor(a / 2), math.floor(b / 2), bitValue * 2
    end
    result[index] = string.char(output)
  end
  return table.concat(result)
end

local function hmac(key, message, data)
  if #key > 64 then key = data.sha256(key) end
  key = key .. string.rep("\0", 64 - #key)
  return data.sha256(xorBytes(key, 0x5c) .. data.sha256(xorBytes(key, 0x36) .. message))
end

local function derive(password, salt, data)
  local result = hmac(password, salt .. "\0\0\0\1", data)
  local current = result
  for iteration = 2, ITERATIONS do
    current = hmac(password, current, data)
    result = xorStrings(result, current)
  end
  local encryptionKey = result
  local authenticationKey = hmac(encryptionKey, "LeNoobInconnuOS file authentication", data)
  return encryptionKey, authenticationKey
end

local function constantTimeEqual(left, right)
  if #left ~= #right then return false end
  local difference = 0
  for index = 1, #left do
    if left:byte(index) ~= right:byte(index) then difference = difference + 1 end
  end
  return difference == 0
end

function Crypto.deriveKeys(password, encodedSalt)
  local data, cardError = getCard()
  if not data then return nil, cardError end
  if type(password) ~= "string" or #password < 12 then
    return nil, "La phrase de chiffrement doit contenir au moins 12 caractères."
  end
  local salt = data.decode64(encodedSalt)
  if type(salt) ~= "string" or #salt < 16 then return nil, "Sel de chiffrement invalide." end
  local encryptionKey, authenticationKey = derive(password, salt, data)
  return {
    encryption = encryptionKey,
    authentication = authenticationKey,
    data = data,
    maxBytes = isCallable(data.getLimit) and data.getLimit() or 0
  }
end

function Crypto.deviceIdentity(address)
  local data, cardError = getCard()
  if not data then return nil, cardError end
  if type(address) ~= "string" or address == "" then
    return nil, "Adresse matérielle du PC indisponible."
  end
  local digest = data.sha256("LeNoobInconnuOS device v1\0" .. address)
  if type(digest) ~= "string" then
    return nil, "La Data Card n'a pas produit une empreinte matérielle valide."
  end
  local deviceId
  if #digest == 32 then
    local hex = {}
    for index = 1, #digest do hex[index] = string.format("%02X", digest:byte(index)) end
    deviceId = table.concat(hex)
  elseif #digest == 64 and digest:match("^[%x]+$") then
    deviceId = digest:upper()
  else
    return nil, "La Data Card n'a pas produit une empreinte matérielle valide."
  end
  return deviceId, "PC-" .. deviceId:sub(1, 8)
end

function Crypto.digest(keys, path, contents)
  if keys.maxBytes > 0 and #contents + #path + 72 > keys.maxBytes then
    return nil, "Le fichier dépasse la limite de calcul de la Data Card."
  end
  return keys.data.encode64(hmac(keys.authentication, "digest\0" .. path .. "\0" .. contents, keys.data))
end

function Crypto.seal(keys, path, contents)
  if keys.maxBytes > 0 and #contents + #path + 128 > keys.maxBytes then
    return nil, "Le fichier dépasse la limite de la Data Card (" .. keys.maxBytes .. " octets)."
  end
  local iv = keys.data.random(16)
  if type(iv) ~= "string" or #iv ~= 16 then return nil, "La Data Card n'a pas produit de vecteur aléatoire valide." end
  local encrypted, encryptError = keys.data.encrypt(contents, keys.encryption, iv)
  if type(encrypted) ~= "string" then return nil, tostring(encryptError or "Chiffrement impossible.") end
  local tag = hmac(keys.authentication, "file\0" .. path .. "\0" .. iv .. encrypted, keys.data)
  return {
    version = 1,
    iv = keys.data.encode64(iv),
    payload = keys.data.encode64(encrypted),
    tag = keys.data.encode64(tag)
  }
end

function Crypto.open(keys, path, envelope)
  if type(envelope) ~= "table" or envelope.version ~= 1
    or type(envelope.iv) ~= "string" or type(envelope.payload) ~= "string"
    or type(envelope.tag) ~= "string" then
    return nil, "Format de fichier cloud invalide."
  end
  local iv = keys.data.decode64(envelope.iv)
  local encrypted = keys.data.decode64(envelope.payload)
  local receivedTag = keys.data.decode64(envelope.tag)
  if type(iv) ~= "string" or #iv ~= 16 or type(encrypted) ~= "string"
    or type(receivedTag) ~= "string" then
    return nil, "Fichier cloud corrompu."
  end
  if keys.maxBytes > 0 and #encrypted + #path + 128 > keys.maxBytes then
    return nil, "Le fichier dépasse la limite de la Data Card."
  end
  local expectedTag = hmac(keys.authentication, "file\0" .. path .. "\0" .. iv .. encrypted, keys.data)
  if not constantTimeEqual(receivedTag, expectedTag) then
    return nil, "Authentification du fichier cloud échouée."
  end
  local contents, decryptError = keys.data.decrypt(encrypted, keys.encryption, iv)
  if type(contents) ~= "string" then return nil, tostring(decryptError or "Déchiffrement impossible.") end
  return contents
end

return Crypto
