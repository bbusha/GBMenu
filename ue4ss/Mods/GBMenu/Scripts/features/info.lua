--[[
  features/info.lua — Info tab.

  Live status line (target of Compat.Status), one-shot full report, version
  info, and an optional update checker (URL fetched via io.popen curl).
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")
local Catalog = _G.GBMenuCatalog or require("catalog")

local M = {}

local UPDATE_URL_DEFAULT = ""

function M.Build(ModMenu)
    ModMenu.Register({
        id = "Info",
        title = "Status",
        tab = "Info",
        items = {
            { type = "label", id = "status", label = "Ready." },
            { type = "label", id = "vitals", label = "—" },
            { type = "label", id = "state", label = "—" },
            { type = "separator" },
            {
                type = "button", id = "fullReport", label = "Full report", variant = "primary",
                onClick = function() M.FullReport(ModMenu) end,
            },
            {
                type = "button", id = "saveReport", label = "Save report to file",
                onClick = function()
                    local txt = M.BuildReport()
                    local gfl = Compat.GFL()
                    if gfl ~= nil then
                        local ok = Compat.Call(gfl, "SaveStringToFile", "GBMenu_report.txt", txt, true)
                        Compat.Status("report saved -> GBMenu_report.txt (" .. tostring(ok) .. ")")
                    else
                        local f = io.open("GBMenu_report.txt", "w")
                        if f ~= nil then f:write(txt) f:close() end
                        Compat.Status("report saved (io fallback)")
                    end
                end,
            },
        },
    })

    ModMenu.Register({
        id = "Info_Version",
        title = "Version & updates",
        tab = "Info",
        collapsible = true,
        items = {
            { type = "label", id = "versionLabel", label = "—" },
            {
                type = "button", id = "showVersion", label = "Show game version",
                onClick = function()
                    Compat.Status("GB " .. Compat.VersionString())
                    ModMenu.SetLabel("Info_Version", "versionLabel",
                        "Game: " .. Compat.VersionString() ..
                        "\nEngine: " .. Compat.EngineVersion() ..
                        "\nMod: " .. Compat.MOD_VERSION)
                end,
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "saveConfig", label = "Save config now",
                      onClick = function()
                          Config.Save()
                          pcall(function() Config.MirrorToFile() end)
                          Compat.Status("config saved (GBMenu.ini + GBMenu_backup.ini)")
                      end },
                    { type = "button", id = "rescanCatalog", label = "Rescan catalog",
                      onClick = function()
                          pcall(function() Catalog.Invalidate() end)
                          Compat.Status("catalog invalidated — press Scan kits on Loadout tab")
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "textinput", id = "updateUrl", label = "Update URL", default = UPDATE_URL_DEFAULT,
                      placeholder = "https://.../latest.txt", labelWidth = 72 },
                    { type = "button", id = "checkUpdate", label = "Check",
                      onClick = function()
                          local url = ModMenu.Get("Info_Version", "updateUrl")
                          if url == nil or url == "" then
                            Compat.Status("set an update URL first")
                            return
                          end
                          Compat.Status("checking...")
                          local ok, handle = pcall(function()
                            return io.popen('curl -s --max-time 6 "' .. url .. '" 2>nul')
                          end)
                          if not ok or handle == nil then
                            Compat.Status("curl unavailable")
                            return
                          end
                          local remote = handle:read("*a")
                          handle:close()
                          remote = (remote or ""):gsub("%s+$", "")
                          if remote == "" then
                            Compat.Status("update check: no response")
                          elseif remote == Compat.MOD_VERSION then
                            Compat.Status("up to date (v" .. Compat.MOD_VERSION .. ")")
                          else
                            Compat.Status("update available: " .. remote .. " (have " .. Compat.MOD_VERSION .. ")")
                          end
                      end },
                },
            },
            {
                type = "label",
                label = "Update URL should serve the latest mod version as plain text.",
            },
        },
    })
end

-- ── report building ─────────────────────────────────────────────────────────

function M.BuildReport()
    local lines = {}
    local function add(fmt, ...) table.insert(lines, string.format(fmt, ...)) end

    add("=== GBMenu report ===")
    add("Game: %s", Compat.VersionString())
    add("Mod version: %s", Compat.MOD_VERSION)

    local gfl = Compat.GFL()
    if gfl ~= nil then
        local ok, name = pcall(function() return gfl:GetProjectName() end)
        local ok2, build = pcall(function() return gfl:GetBuildNumber() end)
        local ok3, net = pcall(function() return gfl:GetNetworkVersion() end)
        add("Project: %s | build %s | net %s",
            ok and Compat.ToStr(name) or "?", ok2 and Compat.ToStr(build) or "?",
            ok3 and tostring(net) or "?")
        local ok4, level = pcall(function() return gfl:GetLevelName(Compat.WCO()) end)
        add("Level: %s", ok4 and Compat.ToStr(level) or "?")
    end
    add("Engine: %s", Compat.EngineVersion())
    add("UE4SS API: ForEachUObject=%s FindAllOf=%s GameThreadDelay=%s",
        tostring(type(ForEachUObject) == "function"),
        tostring(type(FindAllOf) == "function"),
        tostring(type(ExecuteInGameThreadWithDelay) == "function"))

    local pc = Compat.PC()
    if pc ~= nil then
        local ok, fps = pcall(function() return pc:GetFPS() end)
        add("FPS: %s", ok and tostring(fps) or "?")
        local r = { pcall(function() return pc:GetNetInfo() end) }
        if r[1] then
            local parts = {}
            for i = 2, #r do table.insert(parts, tostring(r[i])) end
            add("Net info: %s", table.concat(parts, " | "))
        end
        local oko, fov = pcall(function() return pc:GetPlayerFOV() end)
        add("FOV: %s", oko and tostring(fov) or "?")
    end

    local char = Compat.Char()
    if char ~= nil then
        local hp = Compat.Get(char, "Health")
        local mx = Compat.Get(char, "MaxHealth")
        local st = Compat.Get(char, "Stamina")
        local arm = Compat.Get(char, "ArmStrength")
        add("Health %s/%s | stamina %s | arm %s",
            tostring(hp), tostring(mx), tostring(st), tostring(arm))
        local okw, w = pcall(function() return char:GetTotalItemWeight() end)
        add("Weight: %s", okw and string.format("%.1f", w) or "?")
        local f = Compat.EquippedFirearm()
        if f ~= nil then
            local oka, total = pcall(function() return f:GetTotalAvailableCount() end)
            add("Firearm: %s | ammo %s", Compat.GetName(f), oka and tostring(total) or "?")
        end
    end

    local ps = Compat.PS()
    if ps ~= nil then
        local ok, lives = pcall(function() return ps:GetLives() end)
        local team = Compat.Get(ps, "TeamId")
        add("Lives: %s | team %s", ok and tostring(lives) or "?", tostring(team))
    end

    local gs = Compat.GS()
    if gs ~= nil then
        local ok, stage = pcall(function() return gs:GetRoundStage() end)
        local nm = "?"
        if ok and stage ~= nil then
            local okn, n = pcall(function() return stage:GetName() end)
            nm = okn and Compat.ToStr(n) or "?"
        end
        add("Round stage: %s", nm)
    end

    local gm = Compat.GM()
    if gm ~= nil then
        local np = Compat.Get(gm, "NumPlayers")
        local ns = Compat.Get(gm, "NumSpectators")
        add("Players: %s | spectators %s", tostring(np), tostring(ns))
    end

    add("AI controllers: %d", #Compat.Kyts())
    add("Squads: %d", #Compat.Squads())

    local sky = Compat.Sky()
    if sky ~= nil then
        add("Sky: timeOfDay %s | moon %s",
            tostring(Compat.Get(sky, "InitialTimeOfDay")),
            tostring(Compat.Get(sky, "MoonPhaseIndex")))
    end

    return table.concat(lines, "\n")
end

function M.FullReport(ModMenu)
    local txt = M.BuildReport()
    Compat.Status("report generated (" .. #txt .. " chars) — see Info tab labels")
    -- Show first lines in the status label; full text goes to the log.
    Compat.Log("\n" .. txt)
    local firstLine = txt:match("^[^\n]*") or ""
    ModMenu.SetLabel("Info", "status", firstLine)
end

-- ── Background refresh ───────────────────────────────────────────────────────
-- Game-state line: main menu vs in-game, character, equipped weapon. Driven
-- by main.lua's 1s refresh loop (menu open only); changes land on the Info
-- tab without the player pressing anything.
local lastState = nil

function M.Tick(ModMenu)
    local tok = Compat.StateToken()
    local txt = (tok == "nochar") and "state: main menu (no character)"
        or ("state: " .. tok)
    if txt == lastState then return end
    lastState = txt
    pcall(function() ModMenu.SetLabel("Info", "state", txt) end)
end

return M