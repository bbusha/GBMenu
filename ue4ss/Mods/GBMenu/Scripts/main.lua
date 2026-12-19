--[[
  main.lua — GBMenu bootstrap.

  GB Menu: a Ground Branch–native mod menu built on the ModMenu UMG shell.
  Every feature talks to the game through compat.lua (alias-aware, cached,
  gracefully degrading), so a game patch that renames a property only needs
  one line in compat.lua.

  Insert / Delete toggle the menu. Console: gbmenu.
]]

local ModMenu = require("ModMenu.ModMenu")

-- ── Hot-reload generation bump ───────────────────────────────────────────────
-- Ctrl+R re-runs this file in the same Lua state. Loops created by an older
-- generation of main.lua see the bumped counter and retire themselves
-- (see Compat.Loop), so nothing double-fires after a reload.
_G.GBMenuGen = (_G.GBMenuGen or 0) + 1

-- ── Make our own Scripts folder requirable, whatever package.path looks like ─
do
    local src = debug.getinfo(1, "S").source or ""
    local dir = src:match("^@?(.*)[/\\][^/\\]*$")
    if dir ~= nil and dir ~= "" and dir ~= "." then
        package.path = dir .. "/?.lua;" .. package.path
    end
end

-- ── Resolve our sibling modules (package.path layout differs between setups) ─
local function tryRequire(names)
    for _, n in ipairs(names) do
        local ok, m = pcall(require, n)
        if ok and m ~= nil then return m end
    end
    return nil
end

local prefixes = { "", "GBMenu.", "GBMenu.Scripts." }

local Compat, Config, Catalog
for _, p in ipairs(prefixes) do
    Compat = tryRequire({ p .. "compat" })
    if Compat then
        Config = tryRequire({ p .. "config" })
        Catalog = tryRequire({ p .. "catalog" })
        break
    end
end

if Compat == nil then
    error("[GBMenu] could not require compat.lua — check Scripts folder layout")
end

-- Make Compat able to resolve its siblings too (feature modules require them
-- by bare name; if that fails they fall back to these globals).
_G.GBMenuCompat = Compat
_G.GBMenuConfig = Config
_G.GBMenuCatalog = Catalog

-- ── Toggle keys ──────────────────────────────────────────────────────────────
-- Insert AND Delete both toggle the menu. UE4SS Key-table naming varies
-- between builds — pick whichever members exist, fall back to F7, and log
-- what resolved so a rename shows up in UE4SS.log instead of silently.
local function pickKey(names)
    for _, n in ipairs(names) do
        local k = Key[n]
        if k ~= nil then return k, n end
    end
    return nil, nil
end
local insKey, insName = pickKey({ "INS", "INSERT", "Insert" })
local delKey, delName = pickKey({ "DEL", "DELETE", "Delete" })

-- ── Init ─────────────────────────────────────────────────────────────────────
ModMenu.Init({
    title = "GB Menu — Ground Branch",
    instanceId = "GBMenu",
    theme = "dark",
    key = insKey or Key.F7,
    keyHint = (insName ~= nil and delName ~= nil) and (insName .. "/" .. delName)
        or (insName or "F7"),
    dock = "left",
    consoleCommand = "gbmenu",
    tabs = { "Player", "Weapons", "AI", "Loadout", "World", "Game", "Visuals", "Info" },
    fontTitle = 15,
    fontSection = 11,
    fontItem = 9,
    fontHint = 8,
    fontDropdown = 9,
})

-- Second toggle key (ModMenu wires exactly one — wire Delete ourselves).
if delKey ~= nil and delKey ~= insKey then
    RegisterKeyBind(delKey, function() ModMenu.Toggle() end)
end
Compat.Log("toggle keys: " .. tostring(insName or "F7") .. " + " .. tostring(delName or "-"))

-- Console: `gbdiag` re-runs the lookup-chain probe on demand (see Compat.Diag).
pcall(function()
    RegisterConsoleCommandHandler("gbdiag", function() Compat.Diag(true) end)
end)

-- Route Compat.Status() into the Info tab status label.
Compat.SetStatusFn(function(msg)
    pcall(function()
        ModMenu.SetLabel("Info", "status", msg)
    end)
end)

Compat.Log("v" .. Compat.MOD_VERSION .. " starting — " .. Compat.VersionString())

-- ── Feature modules ─────────────────────────────────────────────────────────
local featureNames = { "player", "weapon", "ai", "loadout", "map", "game", "visuals", "info" }
local loaded = {}
for _, p in ipairs(prefixes) do
    for _, fname in ipairs(featureNames) do
        if loaded[fname] == nil then
            local mod = tryRequire({ p .. "features." .. fname })
            if mod ~= nil then
                loaded[fname] = mod
            end
        end
    end
end

local order = { "info", "player", "weapon", "ai", "loadout", "map", "game", "visuals" }
for _, fname in ipairs(order) do
    local mod = loaded[fname]
    if mod ~= nil then
        local ok, err = pcall(mod.Build, ModMenu)
        if not ok then
            Compat.Log("feature '" .. fname .. "' failed: " .. tostring(err))
        end
    else
        Compat.Log("feature '" .. fname .. "' not found")
    end
end

-- ── Live refresh loop (1s, ALWAYS on — menu open or closed) ────────────────
-- Background work:
--   1. Game-state polling — fires the diag/selfcheck probes the moment the
--      character appears or disappears (e.g. loading into a mission).
--   2. Feature-module Tick hooks — each module refreshes its own dropdowns /
--      labels when its data appears or changes (kit list, spawn catalog,
--      inventory, equipped-weapon line, game-state line). These run with the
--      menu CLOSED too, so reopening the menu shows live data and the
--      player never has to press a "scan" button.
--   3. The vitals line (needs a live character; skipped at the menu).
local tickN = 0
Compat.Loop(1000, function()
    tickN = tickN + 1
    -- Heartbeat: one evidence line per 20 ticks proves the refresh loop is
    -- alive (and, with the phase lines above it during debug runs, where it
    -- died) without flooding UE4SS.log.
    local hb = (tickN % 20 == 1)
    if hb then Compat.Log("[tick " .. tickN .. "] alive") end
    Compat.StateToken()
    for _, fname in ipairs(order) do
        local mod = loaded[fname]
        if mod ~= nil and type(mod.Tick) == "function" then
            local ok2, err2 = pcall(mod.Tick, ModMenu)
            if not ok2 then
                Compat.Log("[tick] " .. fname .. ": " .. tostring(err2))
            end
        end
    end
    if hb then Compat.Log("[tick " .. tickN .. "] alive (post-ticks)") end
    -- Keep a vitals line fresh; the status label stays for one-shot messages.
    local pc = Compat.PC()
    local char = Compat.Char()
    if pc == nil or char == nil then return end
    local fps = "?"
    local okf, f = pcall(function() return pc:GetFPS() end)
    if okf and f ~= nil then fps = tostring(f) end
    local hp = Compat.Get(char, "Health") or "?"
    local mx = Compat.Get(char, "MaxHealth") or "?"
    local st = Compat.Get(char, "Stamina") or "?"
    pcall(function() ModMenu.SetLabel("Info", "vitals",
        string.format("FPS %s | HP %s/%s | STA %s", fps, tostring(hp), tostring(mx), tostring(st))) end)
end)

-- ── Config fallback load ────────────────────────────────────────────────────
pcall(function() Config.LoadFallbackFile() end)

-- ── Update self-heal: detect game/engine changes between sessions ──────────
-- The catalog + class caches are keyed by game build; when the build changed
-- since last run, invalidate so the next scan rediscovers everything
-- (new patch weapons/classes appear without touching the mod).
do
    local ok, curKey = pcall(function() return Compat.GameVersionKey() end)
    if ok and curKey ~= nil then
        local lastKey = Config.Get("meta", "gameVersion", nil)
        if lastKey ~= nil and lastKey ~= "" and lastKey ~= curKey then
            Compat.Status("game updated: " .. lastKey .. " -> " .. curKey .. " — caches refresh on next scan")
            pcall(function() Catalog.Invalidate() end)
        end
        if lastKey ~= curKey then
            Config.Set("meta", "gameVersion", curKey)
            Config.Save() -- flush the game-managed ini immediately
        end
    end
end

-- ── Startup self-check: catalog discovery (proves version-robustness) ──────
do
    local ok, kits = pcall(function() return Catalog.KitFiles() end)
    if ok then
        Compat.Log("catalog: " .. #kits .. " kit files under " .. Catalog.GameRoot())
    else
        Compat.Log("catalog self-check failed (kits not listed yet)")
    end
    -- Warm the item catalog (regex over the kit files) so the Loadout tab
    -- is instant, and prove the discovery pipeline end-to-end in the log.
    local ok2 = pcall(function()
        local items, cats = Catalog.ScanKits()
        local n = 0
        for _ in pairs(items) do n = n + 1 end
        Compat.Log("catalog items: " .. n .. " unique BP_* items bucketed")
        local counts = {}
        for _, cat in pairs(cats) do counts[cat] = (counts[cat] or 0) + 1 end
        local parts = {}
        for cat, c in pairs(counts) do table.insert(parts, cat .. ":" .. c) end
        table.sort(parts)
        Compat.Log("categories: " .. table.concat(parts, ", "))
    end)
    if not ok2 then
        Compat.Log("catalog item scan failed (will retry on Loadout tab)")
    end
    -- Class scan (ForEachUObject sweep) runs in the background shortly after
    -- boot so the Spawn flow resolves BP classes without any click. Deferred
    -- so it never blocks the loading screen.
    Compat.Delay(5000, function()
        local ok3, err = pcall(function() Catalog.ScanClasses() end)
        if not ok3 then Compat.Log("class scan failed: " .. tostring(err)) end
    end)
    -- Where does the game-managed config live?
    local gfl = Compat.GFL()
    if gfl ~= nil then
        local okc, path = pcall(function() return gfl:GetConfigFilename("GBMenu.ini") end)
        if okc and path ~= nil then
            Compat.Log("config: " .. Compat.ToStr(path))
        end
    end
end

Compat.Log("engine " .. Compat.EngineVersion() ..
    " | builtins: ForEachUObject=" .. tostring(type(ForEachUObject) == "function") ..
    " FindAllOf=" .. tostring(type(FindAllOf) == "function") ..
    " GameThreadDelay=" .. tostring(type(ExecuteInGameThreadWithDelay) == "function") ..
    " Key=" .. tostring(type(Key) == "table"))

Compat.Log("loaded " .. (function()
    local n = 0
    for _ in pairs(loaded) do n = n + 1 end
    return n
end)() .. " feature modules — press Insert/Delete")