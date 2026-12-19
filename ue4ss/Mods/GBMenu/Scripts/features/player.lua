--[[
  features/player.lua — Player tab.

  Health, stamina, arm strength, sway, movement, drowning, fall damage,
  ragdoll, stance, NVG — all as GB-native tuning (every property below is a
  real GBCharacter/GBCharacterMovement field, not a generic trainer value).
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")

local M = {}

local originals = {}  -- key -> original value (for restore)

local function store(key, obj, prop)
    if originals[key] == nil then
        local v = Compat.Get(obj, prop)
        if v ~= nil then originals[key] = v end
    end
    return originals[key]
end

-- Scale a list of numeric properties on obj by factor (originals stored once).
local function scaleProps(obj, names, factor, storeKey)
    if obj == nil then return 0 end
    local n = 0
    for _, prop in ipairs(names) do
        local v = Compat.Get(obj, prop)
        if v ~= nil and type(v) == "number" then
            local base = store(storeKey .. "." .. prop, obj, prop)
            if base ~= nil then
                Compat.Set(obj, prop, base * factor)
                n = n + 1
            end
        end
    end
    return n
end

local function restoreProps(obj, names, storeKey)
    if obj == nil then return end
    for _, prop in ipairs(names) do
        local base = originals[storeKey .. "." .. prop]
        if base ~= nil then Compat.Set(obj, prop, base) end
    end
end

local SPEED_PROPS = {
    "MaxWalkSpeedForward", "MaxWalkSpeedForwardLeftRight", "MaxWalkSpeedBackward",
    "MaxWalkSpeedLeftRight", "MaxRunSpeedForward", "MaxWalkSpeedForwardCrouched",
    "MaxWalkSpeedForwardLeftRightCrouched", "MaxWalkSpeedBackwardCrouched",
    "MaxWalkSpeedLeftRightCrouched", "MaxRunSpeedForwardLeftRight", "MaxRunSpeedBackward",
    "MaxRunSpeedLeftRight", "MaxRunSpeedForwardCrouched", "MaxRunSpeedForwardLeftRightCrouched",
    "MaxRunSpeedBackwardCrouched", "MaxRunSpeedLeftRightCrouched", "MaxRunSpeedForwardReady",
    "MaxRunSpeedForwardLeftRightReady", "MaxRunSpeedBackwardReady", "MaxRunSpeedLeftRightReady",
    "MaxRunSpeedForwardCrouchedReady", "MaxRunSpeedForwardLeftRightCrouchedReady",
    "MaxRunSpeedBackwardCrouchedReady", "MaxRunSpeedLeftRightCrouchedReady",
    "MaxRunSpeedForwardEngaged", "MaxRunSpeedForwardLeftRightEngaged", "MaxRunSpeedBackwardEngaged",
    "MaxRunSpeedLeftRightEngaged", "MaxRunSpeedForwardCrouchedEngaged",
    "MaxRunSpeedForwardLeftRightCrouchedEngaged", "MaxRunSpeedBackwardCrouchedEngaged",
    "MaxRunSpeedLeftRightCrouchedEngaged", "MaxSprintSpeed", "MaxSprintSpeedCrouched",
    "MaxWalkSpeedProne", "MaxRunSpeedProne",
}

local STAMINA_PROPS = {
    "StaminaGainIdle", "StaminaGainWalking", "StaminaGainRunning",
    "StaminaLossWalking", "StaminaLossRunning", "StaminaLossSprinting", "StaminaLossJump",
    "StaminaLossControlledBreathing", "StaminaLossCrouchToStanding", "StaminaLossGoToProne",
    "StaminaLossGetUpFromProne", "StaminaLossLean", "StaminaInstantLossLeanSpam",
    "StaminaInstantLossRunSpam", "StaminaInstantLossSprintSpam",
}

local ARM_PROPS = {
    "ArmStrengthGainUnarmed", "ArmStrengthGainIdle", "ArmStrengthGainWalking",
    "ArmStrengthGainRunning", "ArmStrengthLossIdle", "ArmStrengthLossIdleEngaged",
    "ArmStrengthLossWalking", "ArmStrengthLossWalkingEngaged", "ArmStrengthLossRunning",
    "ArmStrengthLossRunningEngaged", "ArmStrengthLossSprinting", "ArmStrengthLossJump",
    "ArmStrengthLossJumpEngaged", "ArmStrengthLossCrouchToStanding", "ArmStrengthLossGoToProne",
    "ArmStrengthLossGetUpFromProne", "ArmStrengthLossLean", "ArmStrengthInstantLossLeanSpam",
    "ArmStrengthInstantLossRunSpam", "ArmStrengthInstantLossSprintSpam",
}

local SWAY_PROPS = {
    "ArmSwayScaleReady", "ArmSwayScaleReadyCrouched",
    "ArmSwayScaleEngaged", "ArmSwayScaleEngagedCrouched",
}

local loops = {}

-- ── God mode ─────────────────────────────────────────────────────────────────
-- The 400 ms health lock alone lost to a damage burst (evidence: spine_02
-- 75 + follow-up, Health -58/100 -> DeathState 0->1 — the state machine
-- committed before the lock could react). God mode now layers four methods,
-- each logged so the evidence says which one actually held:
--   1. the built-in cheat — the dump shows Engine.CheatManager:God (native,
--      no params; this engine fork's take on the classic GodMode cheat), and
--      GBCheatManager inherits it, so the usual cheat dispatch serves it;
--   2. pool scaling — MaxHealth 100000 while god is on: even a burst can't
--      dip the pool toward the death threshold (deterministic backstop);
--   3. the damage hook below — zero the damage at the source;
--   4. the health lock + hit/death watchdog (proven; still runs).
local GOD_POOL = 100000
-- God() is a toggle; track whether THIS generation turned it on, so the
-- off-branch can't flip it the wrong way after a config-persisted load.
local godCheatOn = false

-- ── Damage hook: GBCharacter:ModifyDamageTaken ──────────────────────────────
-- Dump param layout: Int AppliedDamage [o:0], Int Damage [o:4], Momentum
-- [o:8], HitInfo [o:14], EventInstigator, DamageCauser, DamageType -> bool
-- ReturnValue. While god is on and the victim is the player's character,
-- zero the incoming damage. Registered once per module generation; hooks
-- from stale generations (hot-reload) no-op via the gen guard — same
-- pattern as Compat.Loop.
local godHookGen = _G.GBMenuGen or 0
local godHookDiag = false
local godHookZeroTried = false
local godHookFires = 0
local godHookGateLog = false

-- RegisterHook handlers receive RemoteUnrealParam wrappers (UE4SS 4.0:
-- :get(), per CheatManagerEnablerMod; older builds: :Get(...)). Raw values
-- pass through untouched.
local function hookUnwrap(v)
    if type(v) ~= "userdata" then return v end
    if v.get ~= nil then
        local ok, r = pcall(function() return v:get() end)
        if ok and r ~= nil then return r end
    end
    if v.Get ~= nil then
        local ok, r = pcall(function() return v.Get(v) end)
        if ok and r ~= nil then return r end
        local ok2, r2 = pcall(function() return v.Get() end)
        if ok2 and r2 ~= nil then return r2 end
    end
    return v
end

-- Victim gate: only the player's character gets zeroed — bots and enemies
-- keep taking damage. Identity first; full-name compare as the fallback for
-- distinct userdata wrappers around the same UObject.
local function isPlayerVictim(victim)
    local pc = Compat.Char()
    if victim == nil or pc == nil then return false end
    if victim == pc then return true end
    local ok1, n1 = pcall(function() return victim:GetFullName() end)
    local ok2, n2 = pcall(function() return pc:GetFullName() end)
    return (ok1 and ok2) and n1 ~= nil and n1 == n2
end

if type(RegisterHook) == "function" then
    local okh = pcall(function()
        RegisterHook("/Script/GroundBranch.GBCharacter:ModifyDamageTaken",
            function(self, ...)
                -- Pre-gate breadcrumb: prove the hook fires AT ALL. Round 1
                -- registered clean but never logged — either C++-internal
                -- calls bypass script hooks, or the victim gate rejected.
                -- First 3 fires log with the victim's full name.
                godHookFires = godHookFires + 1
                if godHookFires <= 3 then
                    local vname = "?"
                    local uv = hookUnwrap(self)
                    if uv ~= nil then
                        local okn, n = pcall(function() return uv:GetFullName() end)
                        if okn and n ~= nil then vname = Compat.ToStr(n) end
                    end
                    Compat.Log("[god] hook fire #" .. godHookFires ..
                        " victim=" .. vname)
                end
                if (_G.GBMenuGen or 0) ~= godHookGen then return end
                if loops.god == nil then return end
                if not isPlayerVictim(hookUnwrap(self)) then
                    if not godHookGateLog then
                        godHookGateLog = true
                        Compat.Log("[god] hook: non-player victim — skipped")
                    end
                    return
                end
                local args = { ... }
                -- Breadcrumb: parameter shapes on the first god-mode hit —
                -- shows which arg carries the damage and whether it is a
                -- writable wrapper or a read-only value.
                if not godHookDiag then
                    godHookDiag = true
                    local parts = {}
                    for i = 1, #args do
                        parts[i] = i .. ":" .. type(args[i]) .. "=" .. tostring(args[i])
                    end
                    Compat.Log("[god] hook args (" .. #args .. "): " ..
                        table.concat(parts, " | "))
                end
                -- Best-effort zero of the two damage ints (AppliedDamage,
                -- Damage — the dump's param order); first write-back shape
                -- that answers wins. Logged once.
                if not godHookZeroTried then
                    godHookZeroTried = true
                    for _, idx in ipairs({ 1, 2 }) do
                        local v = args[idx]
                        local how = nil
                        if type(v) == "userdata" then
                            if v.set ~= nil then
                                local oks = pcall(function() return v:set(0) end)
                                if oks then how = "set(0)" end
                            elseif v.Set ~= nil then
                                local okS = pcall(function() return v:Set(0) end)
                                if okS then how = "Set(0)" end
                            end
                        end
                        Compat.Log("[god] hook zero arg" .. idx .. " (" ..
                            type(v) .. "): " .. (how or "no write-back"))
                    end
                end
            end)
    end)
    Compat.Log("[god] damage hook registered: " .. tostring(okh))
end

function M.Build(ModMenu)
    local function char() return Compat.Char() end
    local function moveComp()
        local c = char()
        if c == nil then return nil end
        local mc = Compat.Get(c, "GBMovementComponent")
        if mc ~= nil then return mc end
        return Compat.GetComponent(c, Compat.Class("GBCharacterMovement"))
    end

    local function setHealth(hp)
        local c = char()
        if c == nil then return end
        local max = Compat.Get(c, "MaxHealth") or 100
        Compat.Set(c, "Health", math.min(hp, max))
    end

    -- ── Vitals ────────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "P_Vitals",
        title = "Vitals",
        tab = "Player",
        items = {
            {
                type = "checkbox",
                id = "god",
                label = "God mode (built-in God + damage hook)",
                default = Config.GetBool("player", "god", false),
                onChange = function(on)
                    Config.SetBool("player", "god", on)
                    if loops.god then loops.god:stop() loops.god = nil end
                    if on then
                        local c = char()
                        if c == nil then
                            Compat.Status("god: no character"); return
                        end
                        -- Layer 1: the built-in cheat. Engine.CheatManager:God
                        -- (native, no params) — GBCheatManager inherits it, so
                        -- the usual cheat dispatch serves it. The log says
                        -- which path answered; if the engine honors god natively
                        -- the damage hook never has to catch anything.
                        local okGod, howGod = Compat.Cheat("God")
                        Compat.Log("[god] built-in God cheat: ok=" .. tostring(okGod) ..
                            " via " .. tostring(howGod))
                        godCheatOn = (okGod == true)
                        -- Layer 2: pool scaling. A burst took Health to -58/100
                        -- (evidence) — a 100k pool can't dip toward the death
                        -- threshold, so the DeathState machine can't fire
                        -- mid-burst even if the hook's write-back doesn't take.
                        store("godmax.MaxHealth", c, "MaxHealth")
                        store("godmax.Health", c, "Health")
                        Compat.Set(c, "MaxHealth", GOD_POOL)
                        Compat.Set(c, "Health", GOD_POOL)
                        -- Layer 4: health lock + hit/death watchdog (the proven
                        -- loop: tops Health back up, logs every hit bone/damage
                        -- via GetLastTakeHitInfo, logs DeathState flips, and
                        -- attempts an un-death when the state machine flips).
                        local lastDeath = nil
                        local lastHitSig = nil
                        local dropLogged = false
                        local poolReLogged = false
                        loops.god = Compat.Loop(400, function()
                            local cc = char()
                            if cc == nil then return end
                            -- Pool re-assert: the game re-syncs MaxHealth to
                            -- 100 mid-mission (evidence: 100000/100000 at
                            -- god-on, 100 by the first hit — the game mode
                            -- overwrites it). Fight it back every tick so a
                            -- damage burst can't out-damage the pool.
                            local mx = Compat.Get(cc, "MaxHealth")
                            if type(mx) == "number" and mx < GOD_POOL then
                                Compat.Set(cc, "MaxHealth", GOD_POOL)
                                if not poolReLogged then
                                    poolReLogged = true
                                    Compat.Log("[god] pool re-assert: MaxHealth " ..
                                        tostring(mx) .. " -> " .. GOD_POOL)
                                end
                                mx = GOD_POOL
                            end
                            local max = (type(mx) == "number" and mx > 0) and mx or 100
                            local hp = Compat.Get(cc, "Health")
                            -- Hit diagnostics: last hit's bone + damage (headshot?).
                            local oki, info = pcall(function() return cc:GetLastTakeHitInfo() end)
                            if oki and info ~= nil then
                                local bone, dmg = "?", "?"
                                local okb, bn = pcall(function() return info.BoneName end)
                                if okb and bn ~= nil then bone = Compat.ToStr(bn) end
                                local okd, dm = pcall(function() return info.Damage end)
                                if okd and dm ~= nil then dmg = tostring(dm) end
                                local sig = bone .. ":" .. dmg
                                if sig ~= lastHitSig then
                                    lastHitSig = sig
                                    Compat.Log("[god] last hit: bone=" .. bone .. " damage=" .. dmg)
                                end
                            end
                            -- Death-state watchdog: log flips, then try the un-death.
                            local okd2, ds = pcall(function() return cc:GetDeathState() end)
                            local dsv = (okd2 and ds ~= nil) and tostring(ds) or nil
                            if dsv ~= nil and dsv ~= tostring(lastDeath) then
                                Compat.Log("[god] DeathState " .. tostring(lastDeath) ..
                                    " -> " .. dsv ..
                                    " (health=" .. tostring(hp) .. "/" .. tostring(max) ..
                                    ", last hit " .. tostring(lastHitSig) .. ")")
                                lastDeath = ds
                                if dsv ~= "0" and dsv ~= "NotDead" then
                                    local okw = Compat.Set(cc, "DeathState", 0)
                                    Compat.Log("[god] un-death attempt: set DeathState=0 ok=" ..
                                        tostring(okw))
                                end
                            end
                            -- Damage-chip detection: did the health lock catch anything?
                            if type(hp) == "number" then
                                if hp < max then
                                    if not dropLogged then
                                        dropLogged = true
                                        Compat.Log("[god] took damage: health " ..
                                            tostring(hp) .. "/" .. tostring(max))
                                    end
                                else
                                    dropLogged = false
                                end
                            end
                            Compat.Set(cc, "Health", max)
                        end)
                        Compat.Status("god mode on — God cheat " .. tostring(okGod) ..
                            ", pool " .. tostring(GOD_POOL) .. ", damage hook armed")
                    else
                        -- Layer 2 undo: restore the real pool.
                        local c = char()
                        if c ~= nil then
                            local bm = originals["godmax.MaxHealth"]
                            local bh = originals["godmax.Health"]
                            if bm ~= nil then Compat.Set(c, "MaxHealth", bm) end
                            Compat.Set(c, "Health", bh or Compat.Get(c, "MaxHealth") or 100)
                        end
                        -- Layer 1 undo: flip the built-in cheat back off —
                        -- only if THIS generation turned it on.
                        if godCheatOn then
                            local okGod, howGod = Compat.Cheat("God")
                            Compat.Log("[god] God cheat off: ok=" .. tostring(okGod) ..
                                " via " .. tostring(howGod))
                            godCheatOn = false
                        end
                        Compat.Status("god mode off")
                    end
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "hpSet", label = "HP", default = 100,
                      min = 1, max = 999, integer = true, labelWidth = 36 },
                    { type = "button", id = "hpApply", label = "Set", variant = "success",
                      onClick = function() setHealth(ModMenu.Get("P_Vitals", "hpSet")) end },
                    { type = "button", id = "hpMax", label = "Max", variant = "secondary",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Set(c, "Health", Compat.Get(c, "MaxHealth") or 100)
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "maxHp", label = "MaxHP", default = 100,
                      min = 10, max = 999, integer = true, labelWidth = 48 },
                    { type = "button", id = "maxHpApply", label = "Apply",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Set(c, "MaxHealth", ModMenu.Get("P_Vitals", "maxHp"))
                      end },
                },
            },
            { type = "label", id = "pVitalsInfo", label = "—" },
            {
                type = "button", id = "pVitalsRefresh", label = "Refresh vitals",
                onClick = function()
                    local c = char()
                    if c == nil then
                        ModMenu.SetLabel("P_Vitals", "pVitalsInfo", "no character")
                        return
                    end
                    local hp = Compat.Get(c, "Health") or "?"
                    local mx = Compat.Get(c, "MaxHealth") or "?"
                    local st = Compat.Get(c, "Stamina") or "?"
                    local arm = Compat.Get(c, "ArmStrength") or "?"
                    local wt = "?"
                    local okw, w = pcall(function() return c:GetTotalItemWeight() end)
                    if okw and w ~= nil then wt = string.format("%.1f", w) end
                    ModMenu.SetLabel("P_Vitals", "pVitalsInfo",
                        string.format("HP %s/%s  STA %s  ARM %s  WT %s",
                            tostring(hp), tostring(mx), tostring(st), tostring(arm), tostring(wt)))
                end,
            },
        },
    })

    -- ── Stamina & Arms ──────────────────────────────────────────────────────
    ModMenu.Register({
        id = "P_Stamina",
        title = "Stamina & arms",
        tab = "Player",
        items = {
            {
                type = "checkbox",
                id = "infStam",
                label = "Infinite stamina (no drain)",
                default = Config.GetBool("player", "infStam", false),
                onChange = function(on)
                    Config.SetBool("player", "infStam", on)
                    local c = char()
                    if c == nil then return end
                    if on then
                        scaleProps(c, STAMINA_PROPS, 0, "stam")
                        loops.stam = Compat.Loop(300, function()
                            local cc = char()
                            if cc == nil then return end
                            local mx = Compat.Get(cc, "MaxStamina")
                            if mx ~= nil then Compat.Set(cc, "Stamina", mx) end
                        end)
                    else
                        if loops.stam then loops.stam:stop() loops.stam = nil end
                        restoreProps(c, STAMINA_PROPS, "stam")
                    end
                end,
            },
            {
                type = "checkbox",
                id = "infArm",
                label = "Infinite arm strength",
                default = Config.GetBool("player", "infArm", false),
                onChange = function(on)
                    Config.SetBool("player", "infArm", on)
                    local c = char()
                    if c == nil then return end
                    if on then
                        scaleProps(c, ARM_PROPS, 0, "arm")
                        loops.arm = Compat.Loop(300, function()
                            local cc = char()
                            if cc == nil then return end
                            local mx = Compat.Get(cc, "MaxArmStrength")
                            if mx ~= nil then Compat.Set(cc, "ArmStrength", mx) end
                        end)
                    else
                        if loops.arm then loops.arm:stop() loops.arm = nil end
                        restoreProps(c, ARM_PROPS, "arm")
                    end
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "maxStam", label = "MaxSta", default = 100,
                      min = 10, max = 999, integer = true, labelWidth = 52 },
                    { type = "button", id = "maxStamApply", label = "Apply",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Set(c, "MaxStamina", ModMenu.Get("P_Stamina", "maxStam"))
                          Compat.Set(c, "Stamina", ModMenu.Get("P_Stamina", "maxStam"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "maxArm", label = "MaxArm", default = 100,
                      min = 10, max = 999, integer = true, labelWidth = 52 },
                    { type = "button", id = "maxArmApply", label = "Apply",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Set(c, "MaxArmStrength", ModMenu.Get("P_Stamina", "maxArm"))
                          Compat.Set(c, "ArmStrength", ModMenu.Get("P_Stamina", "maxArm"))
                      end },
                },
            },
            {
                type = "checkbox",
                id = "fastBreath",
                label = "Fast breath recovery",
                default = false,
                onChange = function(on)
                    local c = char()
                    if c == nil then return end
                    Compat.Set(c, "ControlBreathRecoveryScale", on and 4 or 1)
                end,
            },
        },
    })

    -- ── Sway & stability ─────────────────────────────────────────────────────
    ModMenu.Register({
        id = "P_Sway",
        title = "Sway & stability",
        tab = "Player",
        items = {
            {
                type = "checkbox",
                id = "zeroSway",
                label = "Zero weapon sway",
                default = Config.GetBool("player", "zeroSway", false),
                onChange = function(on)
                    Config.SetBool("player", "zeroSway", on)
                    local c = char()
                    if c == nil then return end
                    if on then
                        scaleProps(c, SWAY_PROPS, 0, "sway")
                    else
                        restoreProps(c, SWAY_PROPS, "sway")
                    end
                end,
            },
            {
                type = "checkbox",
                id = "flatSway",
                label = "Fast sway settle (flatten)",
                default = false,
                onChange = function(on)
                    local c = char()
                    if c == nil then return end
                    if on then
                        Compat.Set(c, "FlattenSwayDuration", 0.05)
                    else
                        Compat.Set(c, "FlattenSwayDuration", store("swayflat", c, "FlattenSwayDuration"))
                    end
                end,
            },
            { type = "separator" },
            {
                type = "button", id = "noSwayCheat", label = "Cheat: No sway",
                onClick = function()
                    local ok, how = Compat.Cheat("NoSway")
                    Compat.Status("no sway -> " .. tostring(ok) .. " (" .. tostring(how) .. ")")
                end,
            },
            {
                type = "button", id = "noRecoilCheat", label = "Cheat: No recoil",
                onClick = function()
                    local ok, how = Compat.Cheat("NoRecoil")
                    Compat.Status("no recoil -> " .. tostring(ok) .. " (" .. tostring(how) .. ")")
                end,
            },
            {
                type = "button", id = "noTargetCheat", label = "Cheat: Notarget",
                onClick = function()
                    local ok, how = Compat.Cheat("NoTarget")
                    Compat.Status("notarget -> " .. tostring(ok) .. " (" .. tostring(how) .. ")")
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "swayScale", label = "Sway x", default = 1,
                      min = 0, max = 5, labelWidth = 48 },
                    { type = "button", id = "swayApply", label = "Apply",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          local f = ModMenu.Get("P_Sway", "swayScale") or 1
                          scaleProps(c, SWAY_PROPS, f, "swaycustom")
                      end },
                },
            },
        },
    })

    -- ── Movement ─────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "P_Move",
        title = "Movement",
        tab = "Player",
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "speedMul", label = "Speed x", default = 1,
                      min = 0.25, max = 4, labelWidth = 56 },
                    { type = "button", id = "speedApply", label = "Apply", variant = "primary",
                      onClick = function()
                          local mc = moveComp()
                          if mc == nil then return end
                          local raw = ModMenu.Get("P_Move", "speedMul")
                          local f = raw or 1
                          local n = scaleProps(mc, SPEED_PROPS, f, "speed")
                          Compat.Status(("speed x%.2f on %d props (raw=%s)"):format(f, n, tostring(raw)))
                      end },
                    { type = "button", id = "speedReset", label = "Reset", variant = "secondary",
                      onClick = function()
                          local mc = moveComp()
                          if mc == nil then return end
                          restoreProps(mc, SPEED_PROPS, "speed")
                          Compat.Status("speed reset")
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "jumpMul", label = "Jump x", default = 1,
                      min = 0.25, max = 5, labelWidth = 48 },
                    { type = "button", id = "jumpApply", label = "Apply",
                      onClick = function()
                          local mc = moveComp()
                          if mc == nil then return end
                          local f = ModMenu.Get("P_Move", "jumpMul") or 1
                          local v = store("hop", mc, "HopZVelocity")
                          if v ~= nil then Compat.Set(mc, "HopZVelocity", v * f) end
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "mantleH", label = "Mantle h", default = 150,
                      min = 50, max = 400, integer = true, labelWidth = 56 },
                    { type = "button", id = "mantleApply", label = "Apply",
                      onClick = function()
                          local mc = moveComp()
                          if mc == nil then return end
                          Compat.Set(mc, "MantleMaxHeight", ModMenu.Get("P_Move", "mantleH"))
                      end },
                },
            },
            {
                type = "checkbox",
                id = "ladders",
                label = "Ladders enabled",
                default = true,
                onChange = function(on)
                    local mc = moveComp()
                    if mc == nil then return end
                    Compat.Set(mc, "bCanClimbLadders", on)
                end,
            },
            { type = "separator" },
            {
                type = "button", id = "teleportUp", label = "Teleport up 300",
                onClick = function()
                    local c = char()
                    if c == nil then return end
                    Compat.OffsetLocation(c, 0, 0, 300)
                end,
            },
            {
                type = "button", id = "teleportDown", label = "Teleport down 300",
                onClick = function()
                    local c = char()
                    if c == nil then return end
                    Compat.OffsetLocation(c, 0, 0, -300)
                end,
            },
        },
    })

    -- ── Drowning & fall ─────────────────────────────────────────────────────
    ModMenu.Register({
        id = "P_Env",
        title = "Drowning & fall",
        tab = "Player",
        collapsible = true,
        items = {
            {
                type = "checkbox",
                id = "infBreath",
                label = "Infinite breath (no drowning)",
                default = false,
                onChange = function(on)
                    local c = char()
                    if c == nil then return end
                    if on then
                        Compat.Set(c, "MaxUnderWaterTime", 9999)
                        Compat.Set(c, "DrowningDamagePerSecond", 0)
                    else
                        Compat.Set(c, "MaxUnderWaterTime", store("uw", c, "MaxUnderWaterTime"))
                        Compat.Set(c, "DrowningDamagePerSecond", store("drown", c, "DrowningDamagePerSecond"))
                    end
                end,
            },
            {
                type = "checkbox",
                id = "noFall",
                label = "No fall / crush damage",
                default = false,
                onChange = function(on)
                    local c = char()
                    if c == nil then return end
                    if on then
                        Compat.Set(c, "MinSafeFallSpeed", 99999)
                        Compat.Set(c, "DeathFallSpeed", 99999)
                        Compat.Set(c, "CrushingDamageFactor", 0)
                    else
                        Compat.Set(c, "MinSafeFallSpeed", store("msf", c, "MinSafeFallSpeed"))
                        Compat.Set(c, "DeathFallSpeed", store("dfs", c, "DeathFallSpeed"))
                        Compat.Set(c, "CrushingDamageFactor", store("cdf", c, "CrushingDamageFactor"))
                    end
                end,
            },
            {
                type = "button", id = "ragdoll", label = "Ragdoll",
                variant = "warning",
                onClick = function()
                    local c = char()
                    if c == nil then return end
                    Compat.Call(c, "TriggerRagdoll")
                end,
            },
            {
                type = "button", id = "unragdoll", label = "Get up (unragdoll)",
                onClick = function()
                    local c = char()
                    if c == nil then return end
                    Compat.Call(c, "SetRagdollPhysics")
                end,
            },
        },
    })

    -- ── Stance & NVG ────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "P_Stance",
        title = "Stance & night vision",
        tab = "Player",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "button", id = "goProne", label = "Prone",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Call(c, "Prone", true)
                      end },
                    { type = "button", id = "goCrouch", label = "Crouch",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Call(c, "UnProne", true, false)
                      end },
                    { type = "button", id = "goStand", label = "Stand",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Call(c, "UnProne", false, false)
                      end },
                    { type = "button", id = "goMantle", label = "Mantle",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Call(c, "Mantle")
                      end },
                },
            },
            {
                type = "button", id = "nvgToggle", label = "Toggle night vision",
                variant = "info",
                onClick = function()
                    local c = char()
                    if c == nil then return end
                    local ok = Compat.Call(c, "ToggleNightVision")
                    Compat.Status("NVG toggle: " .. tostring(ok))
                end,
            },
            {
                type = "button", id = "nvgStatus", label = "NVG status",
                onClick = function()
                    local nvg = Compat.NVGStatus()
                    if nvg == nil then
                        Compat.Status("NVG status actor: none")
                        return
                    end
                    local on = Compat.Get(nvg, "bHasNVGEnabledTag")
                    Compat.Status("NVG enabled tag: " .. tostring(on))
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "leanSpeed", label = "Lean spd", default = 1,
                      min = 0.1, max = 10, labelWidth = 56 },
                    { type = "button", id = "leanApply", label = "Apply",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          Compat.Set(c, "LeanInterpSpeed", ModMenu.Get("P_Stance", "leanSpeed"))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "nvgBounce", label = "NVG bounce", default = 1,
                      min = 0, max = 5, labelWidth = 72 },
                    { type = "button", id = "nvgBounceApply", label = "Apply",
                      onClick = function()
                          local c = char()
                          if c == nil then return end
                          local f = ModMenu.Get("P_Stance", "nvgBounce") or 1
                          for _, p in ipairs({ "NVGBounce_WalkMultiplier", "NVGBounce_RunMultiplier", "NVGBounce_SprintMultiplier" }) do
                            local v = store("nvgb." .. p, c, p)
                            if v ~= nil then Compat.Set(c, p, v * f) end
                          end
                      end },
                },
            },
        },
    })
end

return M