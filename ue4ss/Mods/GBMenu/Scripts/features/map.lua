--[[
  features/map.lua — World tab.

  Gravity, time of day, moon phase, date, weather readouts, sun/moon light
  scaling, day-night cycle, fog, camera FOV/distance, water level, spectator
  NVG modes. All through GBSky / GBFunctionLibrary / GBPlayerCameraManager /
  GBPlayerSettings / GBCheatManager.
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")

local M = {}

local loops = {}

function M.Build(ModMenu)
    -- ── Gravity ────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "M_Grav",
        title = "Gravity",
        tab = "World",
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "grav", label = "Gravity", default = -980,
                      min = -4000, max = 0, integer = true, labelWidth = 56 },
                    { type = "button", id = "gravSet", label = "Set", variant = "primary",
                      onClick = function()
                          local gfl = Compat.GFL()
                          if gfl == nil then Compat.Status("no function library"); return end
                          local v = ModMenu.Get("M_Grav", "grav") or -980
                          local ok = Compat.Call(gfl, "SetGlobalGravity", Compat.WCO(), v)
                          Compat.Status("gravity -> " .. tostring(v) .. " (" .. tostring(ok) .. ")")
                      end },
                    { type = "button", id = "gravReset", label = "Reset", variant = "secondary",
                      onClick = function()
                          local gfl = Compat.GFL()
                          if gfl == nil then return end
                          Compat.Call(gfl, "ResetGlobalGravity", Compat.WCO())
                          Compat.Status("gravity reset")
                      end },
                },
            },
            { type = "label", label = "Negative = downward. -980 is Earth normal." },
        },
    })

    -- ── Time & weather ──────────────────────────────────────────────────────
    ModMenu.Register({
        id = "M_Time",
        title = "Time & weather",
        tab = "World",
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "tod", label = "TimeOfDay #", default = 0,
                      min = 0, max = 8, integer = true, labelWidth = 72 },
                    { type = "button", id = "todSet", label = "Set", variant = "primary",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then Compat.Status("no sky actor"); return end
                          local v = math.floor(ModMenu.Get("M_Time", "tod") or 0)
                          local ok = Compat.Call(sky, "SetInitialTimeOfDay", v)
                          Compat.Status("time of day -> " .. v .. " (" .. tostring(ok) .. ")")
                      end },
                    { type = "button", id = "todInfo", label = "Read",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then Compat.Status("no sky actor"); return end
                          local v = Compat.Get(sky, "InitialTimeOfDay")
                          Compat.Status("InitialTimeOfDay = " .. tostring(v))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "moon", label = "Moon phase #", default = 0,
                      min = 0, max = 8, integer = true, labelWidth = 72 },
                    { type = "button", id = "moonSet", label = "Set",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          local v = math.floor(ModMenu.Get("M_Time", "moon") or 0)
                          Compat.Call(sky, "SetMoonPhaseIndex", v)
                      end },
                    { type = "button", id = "moonInfo", label = "Read",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then Compat.Status("no sky actor"); return end
                          local gfl = Compat.GFL()
                          local idx = Compat.Get(sky, "MoonPhaseIndex")
                          local phase = "?"
                          if gfl ~= nil then
                            local ok, p = pcall(function()
                              return gfl:GetMoonPhaseByDate(sky.ReplicatedDate)
                            end)
                            if ok and p ~= nil then phase = string.format("%.2f", p) end
                          end
                          Compat.Status("moon idx " .. tostring(idx) .. " phase " .. tostring(phase))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "cycleStart", label = "Start day cycle",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          Compat.Call(sky, "StartCycle")
                      end },
                    { type = "button", id = "cycleEnd", label = "Stop day cycle",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          Compat.Call(sky, "EndCycle")
                      end },
                },
            },
            {
                type = "button", id = "weatherInfo", label = "Weather report",
                onClick = function()
                    local sky = Compat.Sky()
                    if sky == nil then Compat.Status("no sky actor"); return end
                    local cloud = Compat.Get(sky, "CloudCover")
                    local rain = Compat.Get(sky, "RainAmount")
                    local fog = Compat.Get(sky, "FogAmount")
                    local wind = Compat.Get(sky, "WindAmount")
                    local vis = Compat.Get(sky, "WeatherVisibility")
                    Compat.Status(string.format("cloud %s | rain %s | fog %s | wind %s | vis %s",
                        tostring(cloud), tostring(rain), tostring(fog), tostring(wind), tostring(vis)))
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "fogDist", label = "Fog view", default = 10000,
                      min = 1000, max = 100000, integer = true, labelWidth = 56 },
                    { type = "button", id = "fogSet", label = "Set fog distance",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          Compat.Set(sky, "FogViewDistance", ModMenu.Get("M_Time", "fogDist"))
                      end },
                },
            },
        },
    })

    -- ── Light scaling ──────────────────────────────────────────────────────
    ModMenu.Register({
        id = "M_Light",
        title = "Light scaling",
        tab = "World",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "sunScale", label = "Sunlight", default = 1,
                      min = 0, max = 5, labelWidth = 56 },
                    { type = "button", id = "sunSet", label = "Set",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          Compat.Call(sky, "SetSunlightScaling", ModMenu.Get("M_Light", "sunScale"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "moonScale", label = "Moonlight", default = 1,
                      min = 0, max = 5, labelWidth = 56 },
                    { type = "button", id = "moonScaleSet", label = "Set",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          Compat.Call(sky, "SetMoonlightScaling", ModMenu.Get("M_Light", "moonScale"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "skyScale", label = "Skylight", default = 1,
                      min = 0, max = 5, labelWidth = 56 },
                    { type = "button", id = "skySet", label = "Set",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          Compat.Call(sky, "SetSkylightScalingOverride", ModMenu.Get("M_Light", "skyScale"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "nvgMult", label = "NVG mult", default = 1,
                      min = 0, max = 10, labelWidth = 56 },
                    { type = "button", id = "nvgMultSet", label = "Set",
                      onClick = function()
                          local sky = Compat.Sky()
                          if sky == nil then return end
                          Compat.Set(sky, "GlobalNVGMultiplier", ModMenu.Get("M_Light", "nvgMult"))
                      end },
                },
            },
        },
    })

    -- ── Camera ─────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "M_Cam",
        title = "Camera",
        tab = "World",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "fov", label = "FOV", default = 80,
                      min = 50, max = 120, integer = true, labelWidth = 40 },
                    { type = "button", id = "fovSet", label = "Set FOV", variant = "primary",
                      onClick = function()
                          local ps = Compat.PlayerSettings()
                          if ps == nil then Compat.Status("no player settings"); return end
                          Compat.Set(ps, "FOVDefault", ModMenu.Get("M_Cam", "fov"))
                          Compat.Call(ps, "UpdateFOVDefault")
                          Compat.Call(ps, "ApplySettings")
                      end },
                    { type = "button", id = "fovInfo", label = "Read FOV",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          local ok, fov = pcall(function() return pc:GetPlayerFOV() end)
                          Compat.Status("current FOV = " .. (ok and tostring(fov) or "?"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "shoulderDist", label = "Shoulder", default = 80,
                      min = 0, max = 300, integer = true, labelWidth = 56 },
                    { type = "button", id = "shoulderSet", label = "Set",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          local cm = Compat.Get(pc, "PlayerCameraManager")
                          if cm == nil then Compat.Status("no camera manager"); return end
                          Compat.Set(cm, "ShoulderCamDistance", ModMenu.Get("M_Cam", "shoulderDist"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "eyeBias", label = "Eye bias", default = 0,
                      min = -10, max = 10, labelWidth = 52 },
                    { type = "button", id = "eyeSet", label = "Set",
                      onClick = function()
                          local ps = Compat.PlayerSettings()
                          if ps == nil then return end
                          Compat.Set(ps, "EyeBias", ModMenu.Get("M_Cam", "eyeBias"))
                          Compat.Call(ps, "ApplySettings")
                      end },
                    { type = "button", id = "eyeReset", label = "Reset FOV",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "ResetFOV")
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "camClip", label = "Clip radius", default = 20,
                      min = 2, max = 100, integer = true, labelWidth = 60 },
                    { type = "button", id = "camClipSet", label = "Set",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          local cm = Compat.Get(pc, "PlayerCameraManager")
                          if cm == nil then return end
                          Compat.Set(cm, "CameraClippingRadius", ModMenu.Get("M_Cam", "camClip"))
                      end },
                },
            },
        },
    })

    -- ── Misc world ────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "M_Misc",
        title = "World misc",
        tab = "World",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "waterLevel", label = "Water lvl", default = 0,
                      min = 0, max = 4, integer = true, labelWidth = 60 },
                    { type = "button", id = "waterSet", label = "Set water",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          local cm = Compat.Get(pc, "CheatManager")
                          if cm == nil then return end
                          Compat.Call(cm, "SetWaterLevel", math.floor(ModMenu.Get("M_Misc", "waterLevel") or 0))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "specNVG", label = "Spec NVG", default = 0,
                      min = 0, max = 4, integer = true, labelWidth = 60 },
                    { type = "button", id = "specNVGSet", label = "Set mode",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          local v = math.floor(ModMenu.Get("M_Misc", "specNVG") or 0)
                          Compat.Call(pc, "SetSpectatorNightVisionMode", v)
                      end },
                    { type = "button", id = "specNVGInfo", label = "Read modes",
                      onClick = function()
                          local pawn = Compat.PC()
                          if pawn == nil then return end
                          local spec = nil
                          pcall(function()
                            local found = nil
                            ForEachUObject(function(obj)
                              if found ~= nil then return end
                              local ok, modes = pcall(function() return obj.SpectatorNightVisionModes end)
                              if ok and modes ~= nil and #modes > 0 then found = obj end
                            end)
                            spec = found
                          end)
                          if spec == nil then Compat.Status("no spectator pawn"); return end
                          local modes = spec.SpectatorNightVisionModes
                          local parts = {}
                          for i = 1, #modes do table.insert(parts, Compat.ToStr(modes[i])) end
                          Compat.Status("NVG modes: " .. table.concat(parts, ", "))
                      end },
                },
            },
            {
                type = "button", id = "levelInfo", label = "Level / mission info",
                onClick = function()
                    local gfl = Compat.GFL()
                    local gs = Compat.GS()
                    local level = "?"
                    if gfl ~= nil then
                        local ok, l = pcall(function() return gfl:GetLevelName(Compat.WCO()) end)
                        if ok and l ~= nil then level = Compat.ToStr(l) end
                    end
                    local mission = "?"
                    if gs ~= nil then
                        local ok, m = pcall(function() return gs:GetMissionName() end)
                        if ok and m ~= nil then mission = Compat.ToStr(m) end
                    end
                    Compat.Status("level: " .. level .. " | mission: " .. mission)
                end,
            },
        },
    })
end

return M