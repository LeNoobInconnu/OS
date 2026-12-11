local component = require("component")
local internet = require("internet")
local JSON = require("System.json")

local Remote = {}
local MAX_RESPONSE_BYTES = 1048576

local function apiBaseUrl()
  local loaded, settings = pcall(require, "System.cloud-config")
  if not loaded or type(settings) ~= "table" or type(settings.apiUrl) ~= "string"
    or not settings.apiUrl:match("^https://[%w%.%-]+/?$")
    or settings.apiUrl:find("replace%-with") then
    return nil, "Configure une URL HTTPS valide dans System/cloud-config.lua."
  end
  return settings.apiUrl:gsub("/+$", "")
end

function Remote.post(path, payload, token)
  if type(path) ~= "string" or not path:match("^/api/[a-z0-9/_%-]+$") then
    return nil, "Route API invalide."
  end
  if not component.isAvailable("internet") then
    return nil, "Une carte Internet est nécessaire pour contacter le serveur LNI OS."
  end
  local base, urlError = apiBaseUrl()
  if not base then return nil, urlError end
  local encoded, body = pcall(JSON.encode, payload or {})
  if not encoded then return nil, "Requête JSON invalide : " .. tostring(body) end
  local headers = {["Content-Type"] = "application/json"}
  if token then headers.Authorization = "Bearer " .. token end
  local requested, response, requestError = pcall(internet.request,
    base .. path, body, headers, "POST")
  if not requested then return nil, tostring(response) end
  if not response then return nil, tostring(requestError or "Le serveur ne répond pas.") end
  local chunks, total = {}, 0
  local readOk, readError = pcall(function()
    for chunk in response do
      if type(chunk) == "string" then
        total = total + #chunk
        if total > MAX_RESPONSE_BYTES then error("Réponse serveur trop volumineuse.") end
        chunks[#chunks + 1] = chunk
      end
    end
  end)
  if not readOk then return nil, tostring(readError) end
  local decoded, result, decodeError = pcall(JSON.decode, table.concat(chunks))
  if not decoded or type(result) ~= "table" then
    return nil, "Réponse JSON serveur invalide : " .. tostring(decodeError or result)
  end
  if result.success ~= true then
    return nil, tostring(result.error or "Requête serveur refusée.")
  end
  if type(result.data) ~= "table" then return nil, "Réponse serveur incomplète." end
  return result.data
end

return Remote
