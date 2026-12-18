--[[
  features/ai.lua — AI tab.

  Kythera AI tuning: freeze/debug-freeze, morale, alertness, aim deviation,
  suppression, reaction time, AI states, squad orders, AI director interval,
  world-settings visibility/hearing multipliers, bot spawning.
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")

local M = {}

local loops = {}

function M.Build(ModMenu)
    local function kyts()
        return Compat.Kyts()
    end

    local function eachKyte(fn)
        local list = kyts()
        local n = 0
        for i = 1, #list do
            local ok, err = pcall(fn, list[i])
            if not ok then Compat.Log("[ai] " .. tostring(err)) end
            n = n + 1
        end
        return n
    end

    local function worldSettings()
        local ws = Compat.WS()
        if ws ~= nil then return ws end
        -- GBWorldSettings may not be the persistent level's WorldSettings type;
        -- fall back to a duck-typed search.
        local found = nil
        pcall(function()
            ForEachUObject(function(obj)
                if found ~= nil then return end
                local ok, v = pcall(function() return obj.AIVisibilityMultiplier end)
                if ok and v ~= nil then found = obj end
            end)
        end)
        return found
    end

    -- ── Freeze & control ────────────────────────────────────────────────────
    ModMenu.Register({
        id = "A_Control",
        title = "Freeze & control",
        tab = "AI",
        items = {
            {
                type = "row",
                items = {
                    { type = "button", id = "freezeAll", label = "Freeze all", variant = "primary",
                      onClick = function()
                          local n = eachKyte(function(k) Compat.Call(k, "Freeze", 99999) end)
                          Compat.Status("frozen " .. n .. " AI")
                      end },
                    { type = "button", id = "unfreezeAll", label = "Unfreeze all", variant = "secondary",
                      onClick = function()
                          local n = eachKyte(function(k) Compat.Call(k, "UnFreeze") end)
                          Compat.Status("unfrozen " .. n .. " AI")
                      end },
                    { type = "button", id = "rescan", label = "Rescan",
                      onClick = function()
                          Compat.Kyts(true)
                          Compat.Squads(true)
                          Compat.Status("AI rescanned: " .. #kyts() .. " controllers")
                      end },
                },
            },
            {
                type = "checkbox",
                id = "debugFreeze",
                label = "Debug freeze (physics pause)",
                default = false,
                onChange = function(on)
                    eachKyte(function(k) Compat.Call(k, "DebugFreeze", on) end)
                end,
            },
            {
                type = "checkbox",
                id = "freezeOnSpawn",
                label = "Auto-freeze new AI (loop)",
                default = false,
                onChange = function(on)
                    Config.SetBool("ai", "freezeOnSpawn", on)
                    if loops.freezeLoop then loops.freezeLoop:stop() loops.freezeLoop = nil end
                    if on then
                        loops.freezeLoop = Compat.Loop(1000, function()
                            local list = Compat.Kyts()
                            for i = 1, #list do
                                local k = list[i]
                                local ok, frozen = pcall(function() return k:IsFrozen() end)
                                if ok and frozen == false then
                                    Compat.Call(k, "Freeze", 99999)
                                end
                            end
                        end)
                    end
                end,
            },
            { type = "separator" },
            {
                type = "row",
                items = {
                    { type = "number", id = "teamId", label = "Team", default = 0,
                      min = 0, max = 7, integer = true, labelWidth = 40 },
                    { type = "button", id = "spawnBot", label = "Spawn debug bot",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          local cm = Compat.Get(pc, "CheatManager")
                          if cm == nil then Compat.Status("no cheat manager"); return end
                          Compat.Call(cm, "SpawnDebugBot", math.floor(ModMenu.Get("A_Control", "teamId") or 0))
                          Compat.Delay(600, function() Compat.Kyts(true) end)
                      end },
                    { type = "button", id = "botCount", label = "Count",
                      onClick = function()
                          local list = Compat.Kyts(true)
                          Compat.Status(#list .. " AI controllers")
                      end },
                },
            },
        },
    })

    -- ── Morale & alertness ──────────────────────────────────────────────────
    ModMenu.Register({
        id = "A_Morale",
        title = "Morale & alertness",
        tab = "AI",
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "morale", label = "Morale", default = 1,
                      min = 0, max = 1, labelWidth = 52 },
                    { type = "button", id = "moraleSet", label = "Set all", variant = "primary",
                      onClick = function()
                          local v = ModMenu.Get("A_Morale", "morale") or 1
                          local n = eachKyte(function(k) Compat.Set(k, "MoraleValue", v) end)
                          Compat.Status("morale " .. tostring(v) .. " on " .. n .. " AI")
                      end },
                    { type = "button", id = "moraleInfo", label = "Read avg",
                      onClick = function()
                          local list = kyts()
                          if #list == 0 then Compat.Status("no AI"); return end
                          local sum, n = 0, 0
                          for i = 1, #list do
                            local ok, v = pcall(function() return list[i]:GetMoraleValue() end)
                            if ok and v ~= nil then sum = sum + v n = n + 1 end
                          end
                          if n == 0 then Compat.Status("no morale data"); return end
                          Compat.Status(string.format("avg morale %.2f over %d AI", sum / n, n))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "alertThresh", label = "Alert th", default = 0.5,
                      min = 0, max = 1, labelWidth = 56 },
                    { type = "button", id = "alertSet", label = "Set all",
                      onClick = function()
                          local v = ModMenu.Get("A_Morale", "alertThresh") or 0.5
                          eachKyte(function(k) Compat.Set(k, "FaceThreatAlertnessThreshold", v) end)
                          eachKyte(function(k) Compat.Set(k, "HideAlertnessThreshold", v) end)
                      end },
                },
            },
            {
                type = "button", id = "alertInfo", label = "Read alertness",
                onClick = function()
                    local list = kyts()
                    if #list == 0 then Compat.Status("no AI"); return end
                    local parts = {}
                    for i = 1, math.min(#list, 8) do
                        local ok, v = pcall(function() return list[i]:GetAlertness() end)
                        table.insert(parts, ok and string.format("%.2f", v or 0) or "?")
                    end
                    Compat.Status("alertness: " .. table.concat(parts, ", "))
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "suppMul", label = "Suppression", default = 1,
                      min = 0, max = 5, labelWidth = 72 },
                    { type = "button", id = "suppSet", label = "Set all",
                      onClick = function()
                          local v = ModMenu.Get("A_Morale", "suppMul") or 1
                          eachKyte(function(k)
                            Compat.Set(k, "DeathSuppressionMoraleMultiplier", v)
                          end)
                      end },
                },
            },
        },
    })

    -- ── Aim & reaction ──────────────────────────────────────────────────────
    ModMenu.Register({
        id = "A_Aim",
        title = "Aim & reaction",
        tab = "AI",
        collapsible = true,
        items = {
            {
                type = "checkbox",
                id = "perfectAim",
                label = "Perfect aim (no miss deviation)",
                default = false,
                onChange = function(on)
                    if on then
                        eachKyte(function(k)
                            Compat.Set(k, "AddedMissDeviation", 0)
                            Compat.Set(k, "MaxTimeDeviation", 999)
                            Compat.Set(k, "LeadError", 0)
                            Compat.Set(k, "PerfectAimRange", 99999)
                        end)
                    else
                        eachKyte(function(k)
                            Compat.Set(k, "AddedMissDeviation", 1)
                            Compat.Set(k, "MaxTimeDeviation", 1)
                            Compat.Set(k, "LeadError", 0.1)
                            Compat.Set(k, "PerfectAimRange", 500)
                        end)
                    end
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "missDev", label = "Miss dev", default = 1,
                      min = 0, max = 10, labelWidth = 56 },
                    { type = "button", id = "missSet", label = "Set all",
                      onClick = function()
                          local v = ModMenu.Get("A_Aim", "missDev") or 1
                          eachKyte(function(k) Compat.Set(k, "AddedMissDeviation", v) end)
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "reactThresh", label = "React th", default = 1,
                      min = 0, max = 10, labelWidth = 56 },
                    { type = "button", id = "reactSet", label = "Set all",
                      onClick = function()
                          local v = ModMenu.Get("A_Aim", "reactThresh") or 1
                          eachKyte(function(k)
                            Compat.Set(k, "ReacquireReactionThreshold", v)
                            Compat.Set(k, "InitialMissTargetThreshold", v)
                          end)
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "aiState", label = "State #", default = 0,
                      min = 0, max = 12, integer = true, labelWidth = 52 },
                    { type = "button", id = "stateSet", label = "Set all",
                      onClick = function()
                          local v = math.floor(ModMenu.Get("A_Aim", "aiState") or 0)
                          eachKyte(function(k) Compat.Call(k, "SetAIState", v) end)
                      end },
                    { type = "button", id = "stateInfo", label = "Read",
                      onClick = function()
                          local list = kyts()
                          if #list == 0 then Compat.Status("no AI"); return end
                          local parts = {}
                          for i = 1, math.min(#list, 8) do
                            local ok, v = pcall(function() return list[i]:GetAIState() end)
                            table.insert(parts, ok and tostring(v) or "?")
                          end
                          Compat.Status("AI states: " .. table.concat(parts, ", "))
                      end },
                },
            },
        },
    })

    -- ── Squads ─────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "A_Squads",
        title = "Squads",
        tab = "AI",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "textinput", id = "orders", label = "Orders", default = "",
                      placeholder = "e.g. Attack", labelWidth = 48 },
                    { type = "button", id = "ordersSet", label = "Set all", variant = "primary",
                      onClick = function()
                          local s = ModMenu.Get("A_Squads", "orders")
                          if s == nil or s == "" then return end
                          local squads = Compat.Squads(true)
                          local n = 0
                          for i = 1, #squads do
                            local ok = Compat.Call(squads[i], "SetSquadOrders", s)
                            if ok then n = n + 1 end
                          end
                          Compat.Status("orders '" .. s .. "' on " .. n .. "/" .. #squads .. " squads")
                      end },
                },
            },
            {
                type = "button", id = "squadInfo", label = "Squad report",
                onClick = function()
                    local squads = Compat.Squads(true)
                    if #squads == 0 then Compat.Status("no squads"); return end
                    local parts = {}
                    for i = 1, #squads do
                        local ok, orders = pcall(function() return squads[i]:GetSquadOrders() end)
                        local sz = "?"
                        local oks, size = pcall(function() return squads[i]:GetSquadSize() end)
                        if oks and size ~= nil then sz = tostring(size) end
                        table.insert(parts, string.format("#%d:%s(x%s)", i - 1,
                            ok and Compat.ToStr(orders) or "?", sz))
                    end
                    Compat.Status("squads: " .. table.concat(parts, " "))
                end,
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "ordersClear", label = "Clear searched locs",
                      onClick = function()
                        local squads = Compat.Squads()
                        for i = 1, #squads do
                            Compat.Call(squads[i], "ClearSearchedLocations")
                        end
                      end },
                },
            },
        },
    })

    -- ── World AI settings ──────────────────────────────────────────────────
    ModMenu.Register({
        id = "A_World",
        title = "World AI settings",
        tab = "AI",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "aiVis", label = "AIVis x", default = 1,
                      min = 0, max = 5, labelWidth = 52 },
                    { type = "button", id = "aiVisSet", label = "Set",
                      onClick = function()
                          local ws = worldSettings()
                          if ws == nil then Compat.Status("no world settings"); return end
                          Compat.Set(ws, "AIVisibilityMultiplier", ModMenu.Get("A_World", "aiVis"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "aiHear", label = "AIHear x", default = 1,
                      min = 0, max = 5, labelWidth = 52 },
                    { type = "button", id = "aiHearSet", label = "Set",
                      onClick = function()
                          local ws = worldSettings()
                          if ws == nil then return end
                          Compat.Set(ws, "AIHearingMultiplier", ModMenu.Get("A_World", "aiHear"))
                      end },
                },
            },
            {
                type = "checkbox",
                id = "aiGrenades",
                label = "AI use grenades",
                default = true,
                onChange = function(on)
                    local ws = worldSettings()
                    if ws == nil then return end
                    Compat.Set(ws, "bAIAllowGrenades", on)
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "directorInt", label = "Director int", default = 1,
                      min = 0.1, max = 30, labelWidth = 68 },
                    { type = "button", id = "directorSet", label = "Set",
                      onClick = function()
                          local gm = Compat.GM()
                          if gm == nil then return end
                          local dir = Compat.Get(gm, "AIDirector")
                          if dir == nil then Compat.Status("no AI director"); return end
                          Compat.Set(dir, "UpdateInterval", ModMenu.Get("A_World", "directorInt"))
                      end },
                },
            },
            {
                type = "button", id = "aiReadAll", label = "Read AI multipliers",
                onClick = function()
                    local ws = worldSettings()
                    if ws == nil then Compat.Status("no world settings"); return end
                    local v = Compat.Get(ws, "AIVisibilityMultiplier")
                    local h = Compat.Get(ws, "AIHearingMultiplier")
                    local g = Compat.Get(ws, "bAIAllowGrenades")
                    Compat.Status(string.format("vis x%s | hear x%s | grenades %s",
                        tostring(v), tostring(h), tostring(g)))
                end,
            },
        },
    })
end

return M