--[[
  features/weapon.lua — Weapon tab.

  Firing modes, zeroing, magnification, reticle, infinite ammo, muzzle velocity,
  audio radius, grenade throw speed, bolt action — all driven through the
  equipped GBFirearm / GBSightComponent / GBBarrelComponent / GBGrenade.
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")

local M = {}

local loops = {}

function M.Build(ModMenu)
    local function firearm()
        return Compat.EquippedFirearm()
    end

    local function sightOf(f)
        if f == nil then return nil end
        local s = Compat.Get(f, "CurrentSight")
        if s ~= nil then return Compat.Unwrap(s) end
        -- GetCurrentSight() returns (ok, sight) via Compat.Call — unwrap and
        -- return the component only, never the boolean.
        local ok, r = Compat.Call(f, "GetCurrentSight")
        if ok and r ~= nil then return Compat.Unwrap(r) end
        return nil
    end

    local function barrelOf(f)
        if f == nil then return nil end
        return Compat.GetComponent(f, Compat.Class("GBBarrelComponent"))
    end

    local function magComps(f)
        if f == nil then return {} end
        local out = {}
        local internal = Compat.GetComponent(f, Compat.Class("GBInternalMagazineComponent"))
        if internal ~= nil then table.insert(out, internal) end
        local external = Compat.GetComponent(f, Compat.Class("GBExternalMagazineComponent"))
        if external ~= nil then table.insert(out, external) end
        return out
    end

    local function refireAmmo()
        local f = firearm()
        if f == nil then return 0 end
        local n = 0
        for _, comp in ipairs(magComps(f)) do
            local mag = Compat.Get(comp, "Magazine")
            local target = (mag ~= nil) and mag or comp
            -- Compat.Num: getter-first + type-checked — the component's
            -- Capacity property can return an opaque proxy, and SetCount
            -- would then fail silently on the marshalled UObject.
            local cap = Compat.Num(target, "GetCapacity", "Capacity")
            if cap ~= nil then
                Compat.Call(target, "SetCount", cap)
                n = n + 1
            end
        end
        -- Refill reserves too, when the item exposes it.
        Compat.Call(f, "Refill")
        return n
    end

    -- ── Firing ──────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "W_Fire",
        title = "Firing",
        tab = "Weapons",
        items = {
            { type = "label", id = "equipped", label = "Equipped: —" },
            {
                type = "row",
                items = {
                    { type = "number", id = "modeIdx", label = "Mode #", default = 0,
                      min = 0, max = 8, integer = true, labelWidth = 52 },
                    { type = "button", id = "modeSet", label = "Set mode", variant = "primary",
                      onClick = function()
                          local f = firearm()
                          if f == nil then Compat.Status("no firearm equipped"); return end
                          local idx = ModMenu.Get("W_Fire", "modeIdx") or 0
                          local ok = Compat.Call(f, "SetFiringModeIndex", math.floor(idx))
                          if not ok then
                            ok = Compat.Call(f, "ServerSetFiringModeIndex", math.floor(idx))
                          end
                          Compat.Status("firing mode -> " .. tostring(idx) .. " (" .. tostring(ok) .. ")")
                      end },
                    { type = "button", id = "modeNext", label = "Next",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          Compat.Call(f, "ChangeFiringModeIndex", 1, false)
                      end },
                    { type = "button", id = "modePrev", label = "Prev",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          Compat.Call(f, "ChangeFiringModeIndex", -1, false)
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "textinput", id = "modeStr", label = "Mode str", default = "",
                      placeholder = "e.g. Auto", labelWidth = 64 },
                    { type = "button", id = "modeStrSet", label = "Set by string",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local s = ModMenu.Get("W_Fire", "modeStr")
                          if s == nil or s == "" then return end
                          Compat.Call(f, "SetFiringModeByString", s)
                      end },
                },
            },
            {
                type = "button", id = "modeInfo", label = "List firing modes",
                onClick = function()
                    local f = firearm()
                    if f == nil then Compat.Status("no firearm equipped"); return end
                    local ok, modes = pcall(function() return f:GetFiringModes() end)
                    if not ok or modes == nil then
                        Compat.Status("GetFiringModes failed")
                        return
                    end
                    local parts = {}
                    for i = 1, #modes do
                        local m = modes[i]
                        local nm = "?"
                        if m ~= nil then
                            local okn, n = pcall(function() return m:GetName() end)
                            if okn and n ~= nil then nm = Compat.ToStr(n) end
                        end
                        table.insert(parts, i - 1 .. ":" .. nm)
                    end
                    Compat.Status("modes: " .. table.concat(parts, ", "))
                end,
            },
            { type = "separator" },
            {
                type = "checkbox",
                id = "infAmmo",
                label = "Infinite ammo (magazine refill)",
                default = Config.GetBool("weapon", "infAmmo", false),
                onChange = function(on)
                    Config.SetBool("weapon", "infAmmo", on)
                    if loops.ammo then loops.ammo:stop() loops.ammo = nil end
                    if on then
                        loops.ammo = Compat.Loop(400, function() refireAmmo() end)
                        local okc, how = Compat.Cheat("InfAmmo")
                        Compat.Status("inf ammo: loop on, cheat " .. tostring(okc) ..
                            " via " .. tostring(how) ..
                            ((firearm() ~= nil) and "" or " (no firearm — equip a gun)"))
                    end
                end,
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "ammoInfo", label = "Ammo info",
                      onClick = function()
                          local f = firearm()
                          if f == nil then Compat.Status("no firearm equipped"); return end
                          local ok, total = pcall(function() return f:GetTotalAvailableCount() end)
                          local ok2,rof = pcall(function() return f:GetRateOfFire() end)
                          local ok3,empty = pcall(function() return f:IsEmpty() end)
                          Compat.Status(string.format("total %s | ROF %s | empty %s",
                            ok and tostring(total) or "?",
                            ok2 and tostring(rof) or "?",
                            ok3 and tostring(empty) or "?"))
                      end },
                    { type = "button", id = "boltHold", label = "Bolt hold open",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          for _, comp in ipairs(magComps(f)) do
                            Compat.Call(comp, "SetBoltHeldOpen", true)
                          end
                      end },
                    { type = "button", id = "boltClose", label = "Release bolt",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          for _, comp in ipairs(magComps(f)) do
                            Compat.Call(comp, "SetBoltHeldOpen", false)
                            Compat.Call(comp, "ChamberNextRound")
                          end
                      end },
                },
            },
        },
    })

    -- ── Optics ──────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "W_Optic",
        title = "Optics",
        tab = "Weapons",
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "zero", label = "Zero m", default = 100,
                      min = 10, max = 900, integer = true, labelWidth = 48 },
                    { type = "button", id = "zeroSet", label = "Set zero", variant = "primary",
                      onClick = function()
                          local f = firearm()
                          if f == nil then Compat.Status("no firearm equipped"); return end
                          local s = sightOf(f)
                          if s == nil then Compat.Status("no sight"); return end
                          local z = math.floor(ModMenu.Get("W_Optic", "zero") or 100)
                          local ok = Compat.Call(s, "ServerSetZeroDistance", z)
                          if not ok then
                            -- ZeroCurrentSightComp(SightComp) lives on the
                            -- FIREARM, not on the sight component.
                            ok = Compat.Call(f, "ZeroCurrentSightComp", s)
                          end
                          Compat.Status("zero -> " .. z .. "m (" .. tostring(ok) .. ")")
                      end },
                    { type = "button", id = "zeroInfo", label = "Current zero",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local s = sightOf(f)
                          if s == nil then Compat.Status("no sight"); return end
                          local z = Compat.Get(s, "ZeroDistance")
                          local d = Compat.Get(s, "DefaultZeroDistance")
                          Compat.Status("zero " .. tostring(z) .. " (default " .. tostring(d) .. ")")
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "mag", label = "Magnif x", default = 1,
                      min = 0.5, max = 40, labelWidth = 56 },
                    { type = "button", id = "magSet", label = "Set mag", variant = "primary",
                      onClick = function()
                          local f = firearm()
                          if f == nil then Compat.Status("no firearm equipped"); return end
                          local s = sightOf(f)
                          if s == nil then Compat.Status("no sight"); return end
                          local target = ModMenu.Get("W_Optic", "mag") or 1
                          local lo = Compat.Get(s, "MinMagnificationLevel")
                          local hi = Compat.Get(s, "MaxMagnificationLevel")
                          if lo ~= nil and target < lo then target = lo end
                          if hi ~= nil and target > hi then target = hi end
                          local ok = Compat.Call(s, "SetMagnificationLevel", target)
                          if not ok then
                            ok = Compat.Call(s, "ServerSetMagnificationLevel", target)
                          end
                          Compat.Status("magnification -> " .. tostring(target) .. " (" .. tostring(ok) .. ")")
                      end },
                    { type = "button", id = "magInfo", label = "Mag range",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local s = sightOf(f)
                          if s == nil then Compat.Status("no sight"); return end
                          local cur = Compat.Get(s, "MagnificationLevel")
                          local lo = Compat.Get(s, "MinMagnificationLevel")
                          local hi = Compat.Get(s, "MaxMagnificationLevel")
                          local def = Compat.Get(s, "DefaultMagnificationLevel")
                          Compat.Status(string.format("mag %.2f (range %s-%s, default %s)",
                            cur or -1, tostring(lo), tostring(hi), tostring(def)))
                      end },
                },
            },
            { type = "separator" },
            {
                type = "row",
                items = {
                    { type = "number", id = "retBright", label = "Reticle br", default = 2,
                      min = 0, max = 5, integer = true, labelWidth = 60 },
                    { type = "button", id = "retBrightSet", label = "Set",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local s = sightOf(f)
                          if s == nil then return end
                          Compat.Call(s, "ServerSetReticleBrightnessLevel",
                            math.floor(ModMenu.Get("W_Optic", "retBright") or 2))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "retColour", label = "Reticle col", default = 0,
                      min = 0, max = 8, integer = true, labelWidth = 60 },
                    { type = "button", id = "retColourSet", label = "Set",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local s = sightOf(f)
                          if s == nil then return end
                          Compat.Call(s, "ServerSetReticleColourIndex",
                            math.floor(ModMenu.Get("W_Optic", "retColour") or 0))
                      end },
                },
            },
            {
                type = "button", id = "sightLine", label = "Change sight line",
                onClick = function()
                    local f = firearm()
                    if f == nil then return end
                    Compat.Call(f, "ChangeSightLine", 1)
                end,
            },
        },
    })

    -- ── Ballistics & sound ──────────────────────────────────────────────────
    ModMenu.Register({
        id = "W_Ballistic",
        title = "Ballistics & sound",
        tab = "Weapons",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "velMul", label = "Vel x", default = 1,
                      min = 0.2, max = 3, labelWidth = 44 },
                    { type = "button", id = "velSet", label = "Apply velocity",
                      onClick = function()
                          local f = firearm()
                          if f == nil then Compat.Status("no firearm"); return end
                          local b = barrelOf(f)
                          if b == nil then Compat.Status("no barrel comp"); return end
                          local ok = Compat.Call(b, "SetVelocityModifier",
                            ModMenu.Get("W_Ballistic", "velMul") or 1)
                          Compat.Status("velocity modifier -> " .. tostring(ok))
                      end },
                    { type = "button", id = "velInfo", label = "Read velocity",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local b = barrelOf(f)
                          if b == nil then Compat.Status("no barrel comp"); return end
                          local ok, v = pcall(function() return b:GetVelocityModifier() end)
                          Compat.Status("velocity modifier = " .. (ok and tostring(v) or "?"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "audioRad", label = "Audio rad", default = 5000,
                      min = 100, max = 50000, integer = true, labelWidth = 60 },
                    { type = "button", id = "audioSet", label = "Set radius",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local b = barrelOf(f)
                          if b == nil then return end
                          Compat.Set(b, "AudioSignalRadius", ModMenu.Get("W_Ballistic", "audioRad"))
                          local md = Compat.Get(b, "MuzzleDevice")
                          if md ~= nil then
                            Compat.Set(md, "AudioSignalRadius", ModMenu.Get("W_Ballistic", "audioRad"))
                          end
                      end },
                    { type = "button", id = "audioInfo", label = "Read radius",
                      onClick = function()
                          local f = firearm()
                          if f == nil then return end
                          local b = barrelOf(f)
                          if b == nil then Compat.Status("no barrel"); return end
                          local ok, r = pcall(function() return b:GetAudioSignalRadius() end)
                          Compat.Status("audio radius = " .. (ok and tostring(r) or "?"))
                      end },
                },
            },
            { type = "separator" },
            {
                type = "row",
                items = {
                    { type = "number", id = "throwSpd", label = "Throw #", default = 2,
                      min = 0, max = 10, integer = true, labelWidth = 56 },
                    { type = "button", id = "throwMinus", label = "-",
                      onClick = function()
                          local g = M.GrenadeItem()
                          if g == nil then Compat.Status("no grenade"); return end
                          Compat.Call(g, "ChangeThrowSpeed", -1)
                      end },
                    { type = "button", id = "throwPlus", label = "+",
                      onClick = function()
                          local g = M.GrenadeItem()
                          if g == nil then Compat.Status("no grenade"); return end
                          Compat.Call(g, "ChangeThrowSpeed", 1)
                      end },
                    { type = "button", id = "throwInfo", label = "Info",
                      onClick = function()
                          local g = M.GrenadeItem()
                          if g == nil then Compat.Status("no grenade equipped"); return end
                          local cur = Compat.Get(g, "CurrentSpeed")
                          local mn = Compat.Get(g, "MinSpeed")
                          local mx = Compat.Get(g, "MaxSpeed")
                          Compat.Status(string.format("throw speed idx %s (min %s max %s)",
                            tostring(cur), tostring(mn), tostring(mx)))
                      end },
                },
            },
        },
    })
end

-- Find the equipped/held grenade item (GBGrenade subclass).
function M.GrenadeItem()
    local char = Compat.Char()
    if char == nil then return nil end
    local cls = Compat.Class("GBGrenade")
    if cls == nil then return nil end
    local items = Compat.InvItems(char, cls)
    for i = 1, #items do
        local oke, eq = pcall(function() return items[i]:IsEquipped() end)
        if oke and eq then return items[i] end
    end
    return items[1]
end

-- ── Background refresh ───────────────────────────────────────────────────────
-- Detects the equipped weapon and reports it plus its firing modes whenever
-- the weapon changes — the Weapons tab becomes aware of the gun without the
-- player clicking anything. Driven by main.lua's 1s refresh loop.
local lastGun = nil

function M.Tick(ModMenu)
    local f = Compat.EquippedFirearm()
    local name = "—"
    if f ~= nil then name = Compat.GetName(f) end
    if name == lastGun then return end
    lastGun = name
    pcall(function() ModMenu.SetLabel("W_Fire", "equipped", "Equipped: " .. name) end)
    if f == nil then return end
    local ok, modes = pcall(function() return f:GetFiringModes() end)
    if not ok or modes == nil then return end
    local parts = {}
    for i = 1, #modes do
        -- Elements are FiringModeData structs (BurstCount + RateOfFire —
        -- there is no name field in 1.1.0), so label by the real fields.
        local m = Compat.Unwrap(modes[i])
        local rof = Compat.Get(m, "RateOfFire")
        local burst = Compat.Get(m, "BurstCount")
        local rofv = (type(rof) == "number") and rof or 0
        parts[#parts + 1] = string.format("%d: rof %.2f%s", i - 1, rofv,
            (type(burst) == "number" and burst > 1) and (" b" .. tostring(burst)) or "")
    end
    Compat.Status(name .. ": modes: " .. table.concat(parts, ", "))
end

return M