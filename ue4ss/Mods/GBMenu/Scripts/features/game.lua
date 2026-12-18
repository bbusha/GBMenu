--[[
  features/game.lua — Game tab.

  Round stages, game/player stats, cheat manager passthrough, game-mode
  commands, server chat/voice, flow control (ready room / play area /
  spectate), team info.
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")
local UEHelpers = require("UEHelpers")

local M = {}

function M.Build(ModMenu)
    -- ── Round & flow ───────────────────────────────────────────────────────
    ModMenu.Register({
        id = "G_Round",
        title = "Round & flow",
        tab = "Game",
        items = {
            {
                type = "row",
                items = {
                    { type = "button", id = "readyRoom", label = "Ready room",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "ServerEnterReadyRoom")
                      end },
                    { type = "button", id = "playArea", label = "Play area",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "ServerEnterPlayArea")
                      end },
                    { type = "button", id = "spectate", label = "Spectate",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "Spectate")
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "allReady", label = "Everyone ready", variant = "secondary",
                      onClick = function()
                          local gm = Compat.GM()
                          if gm == nil then return end
                          Compat.Call(gm, "SendEveryoneToReadyRoom")
                      end },
                    { type = "button", id = "allPlay", label = "Everyone play", variant = "secondary",
                      onClick = function()
                          local gm = Compat.GM()
                          if gm == nil then return end
                          Compat.Call(gm, "SendEveryoneToPlayArea")
                      end },
                    { type = "button", id = "allSpec", label = "All spectate",
                      onClick = function()
                          local gm = Compat.GM()
                          if gm == nil then return end
                          Compat.Call(gm, "MakeEveryoneSpectate")
                      end },
                },
            },
            { type = "separator" },
            {
                type = "row",
                items = {
                    { type = "button", id = "stageInfo", label = "Round stage info",
                      onClick = function()
                          local gs = Compat.GS()
                          if gs == nil then Compat.Status("no game state"); return end
                          local ok, stage = pcall(function() return gs:GetRoundStage() end)
                          local stageName = "?"
                          if ok and stage ~= nil then
                            local okn, nm = pcall(function() return stage:GetName() end)
                            stageName = okn and Compat.ToStr(nm) or "object"
                          end
                          local t = "?"
                          local okt, tv = pcall(function() return gs:GetRoundStageTime() end)
                          if okt and tv ~= nil then t = string.format("%.0f", tv) end
                          local cls = Compat.Get(gs, "CurrentRoundStageClass")
                          local clsName = "?"
                          if cls ~= nil then
                            local okc, cn = pcall(function() return cls:GetName() end)
                            clsName = okc and Compat.ToStr(cn) or "?"
                          end
                          Compat.Status(string.format("stage %s | class %s | time %s",
                            stageName, clsName, t))
                      end },
                    { type = "button", id = "resetActors", label = "Reset actors", variant = "warning",
                      onClick = function()
                          local gs = Compat.GS()
                          if gs == nil then return end
                          Compat.Call(gs, "ResetActors")
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "stageIdx", label = "Stage #", default = 0,
                      min = 0, max = 12, integer = true, labelWidth = 52 },
                    { type = "button", id = "stageSet", label = "Set round stage",
                      onClick = function()
                          local gm = Compat.GM()
                          if gm == nil then return end
                          local classes = Compat.Get(gm, "RoundStageClasses")
                          if classes == nil then Compat.Status("no stage classes"); return end
                          local idx = math.floor(ModMenu.Get("G_Round", "stageIdx") or 0) + 1
                          if idx < 1 or idx > #classes then
                            Compat.Status("stage # out of range (0.." .. (#classes - 1) .. ")")
                            return
                          end
                          local ok = Compat.Call(gm, "SetRoundStage", classes[idx])
                          Compat.Status("set round stage -> " .. tostring(ok))
                      end },
                    { type = "button", id = "stageList", label = "List stages",
                      onClick = function()
                          local gm = Compat.GM()
                          if gm == nil then return end
                          local classes = Compat.Get(gm, "RoundStageClasses")
                          if classes == nil then Compat.Status("no stage classes"); return end
                          local parts = {}
                          for i = 1, #classes do
                            local okn, nm = pcall(function() return classes[i]:GetName() end)
                            table.insert(parts, i - 1 .. ":" .. (okn and Compat.ToStr(nm) or "?"))
                          end
                          Compat.Status("stages: " .. table.concat(parts, ", "))
                      end },
                },
            },
        },
    })

    -- ── Stats ──────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "G_Stats",
        title = "Stats",
        tab = "Game",
        items = {
            {
                type = "row",
                items = {
                    { type = "textinput", id = "statKey", label = "Stat key", default = "",
                      placeholder = "e.g. Kills", labelWidth = 56 },
                    { type = "button", id = "statGet", label = "Read game stat",
                      onClick = function()
                          local gs = Compat.GS()
                          if gs == nil then return end
                          local k = ModMenu.Get("G_Stats", "statKey")
                          if k == nil or k == "" then Compat.Status("enter a stat key"); return end
                          local ok, v = pcall(function() return gs:GetGameStatValue(k) end)
                          local ok2, vi = pcall(function() return gs:GetGameStatValueAsInt(k) end)
                          Compat.Status(string.format("%s = %s (int %s)", k,
                            ok and Compat.ToStr(v) or "?", ok2 and tostring(vi) or "?"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "textinput", id = "statKey2", label = "Adjust key", default = "",
                      placeholder = "stat key", labelWidth = 56 },
                    { type = "number", id = "statDelta", label = "Delta", default = 1,
                      min = -99, max = 99, integer = true, labelWidth = 44 },
                    { type = "button", id = "statAdjust", label = "Adjust",
                      onClick = function()
                          local gs = Compat.GS()
                          if gs == nil then return end
                          local k = ModMenu.Get("G_Stats", "statKey2")
                          if k == nil or k == "" then return end
                          local d = math.floor(ModMenu.Get("G_Stats", "statDelta") or 0)
                          local ok = Compat.Call(gs, "AdjustGameStat", k, d)
                          Compat.Status("adjust " .. k .. " " .. tostring(d) .. " -> " .. tostring(ok))
                      end },
                },
            },
            { type = "separator" },
            {
                type = "row",
                items = {
                    { type = "button", id = "livesMinus", label = "Lives -1",
                      onClick = function()
                          local ps = Compat.PS()
                          if ps == nil then return end
                          Compat.Call(ps, "AdjustLives", -1)
                      end },
                    { type = "button", id = "livesPlus", label = "Lives +1",
                      onClick = function()
                          local ps = Compat.PS()
                          if ps == nil then return end
                          Compat.Call(ps, "AdjustLives", 1)
                      end },
                    { type = "button", id = "livesInfo", label = "Lives info",
                      onClick = function()
                          local ps = Compat.PS()
                          if ps == nil then return end
                          local ok, l = pcall(function() return ps:GetLives() end)
                          local team = Compat.Get(ps, "TeamId")
                          local el = "?"
                          local okel, els = pcall(function() return ps:GetTeamElementLetter() end)
                          if okel and els ~= nil then el = Compat.ToStr(els) end
                          Compat.Status(string.format("lives %s | team %s (%s)",
                            ok and tostring(l) or "?", tostring(team), el))
                      end },
                },
            },
            {
                type = "button", id = "playerStats", label = "Player stat report",
                onClick = function()
                    local ps = Compat.PS()
                    if ps == nil then Compat.Status("no player state"); return end
                    local cs = "?"
                    local okcs, v = pcall(function() return ps:GetCallSign() end)
                    if okcs and v ~= nil then cs = Compat.ToStr(v) end
                    local ping = "?"
                    local okp, p = pcall(function() return ps:GetPingInMillisecond() end)
                    if okp and p ~= nil then ping = string.format("%.0f", p) end
                    -- Try common stat names.
                    local kills = "?"
                    for _, name in ipairs({ "Kills", "kills", "Frag", "Frags" }) do
                        local okk, kv = pcall(function() return ps:GetTotalStatValue(name) end)
                        if okk and kv ~= nil and kv ~= 0 then kills = tostring(kv) break end
                    end
                    Compat.Status(string.format("callsign %s | ping %sms | kills %s",
                        cs, ping, kills))
                end,
            },
        },
    })

    -- ── Cheats ─────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "G_Cheats",
        title = "Cheats & commands",
        tab = "Game",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "textinput", id = "cheatStr", label = "Cheat", default = "",
                      placeholder = "ServerCheat string", labelWidth = 48 },
                    { type = "button", id = "cheatGo", label = "Send cheat", variant = "primary",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          local s = ModMenu.Get("G_Cheats", "cheatStr")
                          if s == nil or s == "" then return end
                          local ok = Compat.Call(pc, "ServerCheat", s)
                          Compat.Status("cheat '" .. s .. "' -> " .. tostring(ok))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "textinput", id = "cmdStr", label = "Command", default = "",
                      placeholder = "game command", labelWidth = 60 },
                    { type = "textinput", id = "cmdParams", label = "Params", default = "",
                      placeholder = "params", labelWidth = 52 },
                    { type = "button", id = "cmdGo", label = "Run",
                      onClick = function()
                          local pc = Compat.PC()
                          local gm = Compat.GM()
                          if pc == nil or gm == nil then return end
                          local c = ModMenu.Get("G_Cheats", "cmdStr")
                          local p = ModMenu.Get("G_Cheats", "cmdParams") or ""
                          if c == nil or c == "" then return end
                          local ok, res = pcall(function()
                            return gm:GameCommand(pc, c, p)
                          end)
                          Compat.Status("command '" .. c .. "' -> " .. tostring(ok and res or res))
                      end },
                },
            },
            {
                type = "button", id = "cmdList", label = "List game-mode commands",
                onClick = function()
                    local gm = Compat.GM()
                    if gm == nil then return end
                    local cmds = Compat.Get(gm, "GameModeCommands")
                    if cmds == nil or #cmds == 0 then Compat.Status("no commands"); return end
                    local parts = {}
                    for i = 1, #cmds do
                        local c = cmds[i]
                        local handled = Compat.Get(c, "HandledCommands")
                        if handled ~= nil then
                            for j = 1, #handled do
                                table.insert(parts, Compat.ToStr(handled[j]))
                            end
                        else
                            local okn, nm = pcall(function() return c:GetName() end)
                            table.insert(parts, okn and Compat.ToStr(nm) or "?")
                        end
                    end
                    Compat.Status("commands: " .. table.concat(parts, ", "))
                end,
            },
            { type = "separator" },
            {
                type = "row",
                items = {
                    { type = "button", id = "sayTeam", label = "Team chat",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "SayTeam", ModMenu.Get("G_Cheats", "cheatStr") or "hello")
                      end },
                    { type = "button", id = "sayGlobal", label = "Global chat",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "Say", ModMenu.Get("G_Cheats", "cheatStr") or "hello")
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "emote", label = "Emote",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "PlayEmote", ModMenu.Get("G_Cheats", "cheatStr") or "")
                      end },
                    { type = "button", id = "voice", label = "Voice",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "ServerPlayVoice",
                            UEHelpers.FindOrAddFName(ModMenu.Get("G_Cheats", "cheatStr") or ""), false)
                      end },
                },
            },
        },
    })
end

return M