--[[
  config.lua — GBMenu persistence.

  Primary backend: GBFunctionLibrary Config_* (game-managed .ini, survives
  updates, written next to the game's own config). Fallback: plain io.open in
  the game root. Every write is followed by Config_Save.
]]

local Compat = require("compat")

local M = {}

local FILE = "GBMenu.ini"
local BACKUP_FILE = "GBMenu_backup.ini"
local SECTION = "GBMenu"

local ioFallback = {}

-- ── read ─────────────────────────────────────────────────────────────────────
function M.Get(section, key, default)
    local gfl = Compat.GFL()
    if gfl ~= nil then
        -- Config_GetString(Filename, Section, Key) returns the string value
        -- and a bValid out-param; UE4SS may order them either way, so accept
        -- whichever slot holds the string.
        local ok, a, b = pcall(function()
            return gfl:Config_GetString(FILE, section, key)
        end)
        if ok then
            if type(a) == "string" and a ~= "" then return a end
            if type(b) == "string" and b ~= "" then return b end
        end
    end
    local v = ioFallback[section .. "." .. key]
    if v ~= nil then return v end
    return default
end

function M.GetBool(section, key, default)
    local v = M.Get(section, key, nil)
    if v == nil then return default end
    v = tostring(v):lower()
    if v == "true" or v == "1" or v == "yes" then return true end
    if v == "false" or v == "0" or v == "no" then return false end
    return default
end

function M.GetNumber(section, key, default)
    local v = tonumber(M.Get(section, key, nil))
    if v == nil then return default end
    return v
end

-- ── write ────────────────────────────────────────────────────────────────────
function M.Set(section, key, value)
    ioFallback[section .. "." .. key] = tostring(value)
    local gfl = Compat.GFL()
    if gfl ~= nil then
        pcall(function()
            gfl:Config_SetString(FILE, section, key, tostring(value))
        end)
    end
    -- Keep the human-readable io mirror fresh on every write (cheap: the
    -- menu writes a handful of keys per session).
    pcall(M.MirrorToFile)
end

function M.SetBool(section, key, value)
    M.Set(section, key, value and "true" or "false")
end

function M.SetNumber(section, key, value)
    M.Set(section, key, tostring(value))
end

function M.Save()
    local gfl = Compat.GFL()
    if gfl ~= nil then
        local ok, err = pcall(function() gfl:Config_Save(FILE) end)
        if not ok then
            Compat.Log("Config_Save: " .. tostring(err))
        end
    end
end

-- Load the io fallback from disk once (survives GFL outages between sessions).
function M.LoadFallbackFile()
    local f = io.open(BACKUP_FILE, "r")
    if f == nil then return end
    for line in f:lines() do
        local s, k, v = line:match("^%[([^%]]+)%]%.([%w_]+)%s*=%s*(.-)%s*$")
        if s and k then
            ioFallback[s .. "." .. k] = v
        end
    end
    f:close()
end

-- Mirror everything into a plain ini file as a human-readable backup.
-- (Separate filename: GFL's Config_Save owns GBMenu.ini in its own format.)
function M.MirrorToFile()
    local f = io.open(BACKUP_FILE, "w")
    if f == nil then return end
    for k, v in pairs(ioFallback) do
        local s, key = k:match("^([^.]+)%.(.+)$")
        if s and key then
            f:write(string.format("[%s].%s = %s\n", s, key, tostring(v)))
        end
    end
    f:close()
end

return M