--[[
  compat.lua — version-robust access layer for GBMenu.

  Everything that touches game objects goes through here:
    * class lookup   (Compat.Class)      — StaticFindObject with alias fallback
    * property get   (Compat.Get)        — pcall + alias retry
    * property set   (Compat.Set)        — pcall + alias retry
    * function call   (Compat.Call)      — pcall + alias retry
    * singleton refs  (Compat.PC/Char/...) — cached, auto-invalidated on level change
    * timers          (Compat.Loop)      — self-rescheduling, generational stop
    * logging/status  (Compat.Log/Status)

  If a game patch renames a property/function/class, add ONE line to the alias
  tables below — features keep working without touching the feature modules.
]]

local UEHelpers = require("UEHelpers")

local Compat = {}

Compat.MOD_NAME = "GBMenu"
Compat.MOD_VERSION = "1.0.5"

-- ─────────────────────────────────────────────────────────────────────────────
-- Alias tables — the ONLY file to edit when a patch renames something.
-- Format: class-scoped map, old name -> new name.
-- ─────────────────────────────────────────────────────────────────────────────
Compat.CLASS_ALIAS = {
    -- "GBOldClassName" = "GBNewClassName",
}

Compat.PROP_ALIAS = {
    -- Example: GBCharacter = { OldHealth = "Health" },
}

Compat.FUNC_ALIAS = {
    -- Example: GBKytController = { OldFreeze = "Freeze" },
}

-- ─────────────────────────────────────────────────────────────────────────────
-- Logging / status line
-- ─────────────────────────────────────────────────────────────────────────────
local statusFn = nil

function Compat.SetStatusFn(fn)
    statusFn = fn
end

-- Evidence mirror: UE4SS.log flushes on its own schedule and can lose the
-- tail (diag/selfcheck bursts) when the game exits. Every line is also
-- appended here — open/write/close per line, so even a crash keeps it.
-- (Normal io cwd = GroundBranch/Binaries/Win64; a different launch method
-- can change it — the F: machine produced no evidence file at all — so
-- try the known cwd shapes and keep the first that opens.)
local EVIDENCE_PATH = nil
do
    local candidates = {
        "ue4ss/Mods/GBMenu/GBMenu_evidence.log", -- cwd = Binaries\Win64
        "Mods/GBMenu/GBMenu_evidence.log",       -- cwd = ue4ss\
        "GBMenu_evidence.log",                   -- cwd = Mods\GBMenu
    }
    for _, p in ipairs(candidates) do
        local f = io.open(p, "w")
        if f ~= nil then
            f:write("=== GBMenu evidence log — " .. os.date("!%Y-%m-%d %H:%M:%S") .. " UTC ===\n")
            f:close()
            EVIDENCE_PATH = p
            break
        end
    end
end

local function evidence(msg)
    if EVIDENCE_PATH == nil then return end
    local f = io.open(EVIDENCE_PATH, "a")
    if f ~= nil then
        f:write(tostring(msg) .. "\n")
        f:close()
    end
end

function Compat.Log(msg)
    local line = "[GBMenu] " .. tostring(msg)
    print(line)
    evidence(line)
end

function Compat.Status(msg)
    Compat.Log(msg)
    if statusFn then
        local ok, err = pcall(statusFn, tostring(msg))
        if not ok then
            Compat.Log("status fn err: " .. tostring(err))
        end
    end
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Class lookup
-- ─────────────────────────────────────────────────────────────────────────────
local classCache = {}

function Compat.Class(shortName)
    if shortName == nil then return nil end
    shortName = Compat.CLASS_ALIAS[shortName] or shortName
    local cached = classCache[shortName]
    if cached ~= nil then
        if cached == false then return nil end
        local ok, valid = pcall(function() return cached:IsValid() end)
        if ok and valid then return cached end
        classCache[shortName] = nil
    end
    -- Ground Branch classes first, then Engine (PlayerController,
    -- CharacterMovement, GameModeBase, ...), then a verbatim full path when
    -- one was passed ("/Game/Foo.BP_Foo_C"). StaticFindObject hands back
    -- invalid placeholders rather than erroring — hence the IsValid gate.
    local paths
    if shortName:find("/", 1, true) ~= nil then
        paths = { shortName }
    else
        paths = { "/Script/GroundBranch." .. shortName, "/Script/Engine." .. shortName }
    end
    for _, path in ipairs(paths) do
        local ok, cls = pcall(StaticFindObject, path)
        if ok and cls ~= nil then
            local valid = pcall(function() return cls:IsValid() end)
            if valid then
                classCache[shortName] = cls
                return cls
            end
        end
    end
    classCache[shortName] = false
    return nil
end

-- CDO of a BlueprintFunctionLibrary (for static calls like GBFunctionLibrary.*)
local cdoCache = {}
function Compat.CDO(className)
    local cached = cdoCache[className]
    if cached ~= nil then
        if cached == false then return nil end
        local ok, valid = pcall(function() return cached:IsValid() end)
        if ok and valid then return cached end
        cdoCache[className] = nil
    end
    local ok, obj = pcall(StaticFindObject, "/Script/GroundBranch.Default__" .. className)
    if ok and obj ~= nil then
        local valid = pcall(function() return obj:IsValid() end)
        if valid then
            cdoCache[className] = obj
            return obj
        end
    end
    cdoCache[className] = false
    return nil
end

function Compat.KSM()
    local ok, ksm = pcall(UEHelpers.GetKismetSystemLibrary)
    if ok then return ksm end
    return nil
end

function Compat.GFL()
    return Compat.CDO("GBFunctionLibrary")
end

function Compat.KitLib()
    return Compat.CDO("GBKitFunctionLibrary")
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Safe property / function access
-- ─────────────────────────────────────────────────────────────────────────────
local function aliasTablesFor(obj)
    -- Collect every alias map (they are class-scoped; try them all).
    local maps = {}
    for _, m in pairs(Compat.PROP_ALIAS) do table.insert(maps, m) end
    return maps
end

-- RemoteUnrealParam wrappers: function return values and some property reads
-- come back as lazy wrappers (userdata, no UObject methods — tostring shows
-- "RemoteUnrealParam: 0x..."). .Get() resolves them; loop in case of nested
-- wrappers. Everything else (numbers, strings, tables, FName/FString) passes
-- through untouched. Real UObjects answer GetFullName with a lazy thunk
-- (non-nil); wrappers have no methods at all, hence the detection trick.
function Compat.Unwrap(v)
    for _ = 1, 3 do
        if type(v) ~= "userdata" then return v end
        if v.GetFullName ~= nil then return v end
        local g
        local okg, r = pcall(function() return v.Get(v) end)
        if okg and r ~= nil then g = r end
        if g == nil then
            local okg2, r2 = pcall(function() return v.Get() end)
            if okg2 and r2 ~= nil then g = r2 end
        end
        if g == nil or g == v then return v end
        v = g
    end
    return v
end

function Compat.Get(obj, prop)
    if obj == nil then return nil end
    obj = Compat.Unwrap(obj)
    local ok, v = pcall(function() return obj[prop] end)
    if ok and v ~= nil then return v end
    for _, m in pairs(Compat.PROP_ALIAS) do
        local aliased = m[prop]
        if aliased ~= nil then
            local ok2, v2 = pcall(function() return obj[aliased] end)
            if ok2 and v2 ~= nil then return v2 end
        end
    end
    return nil
end

-- Best-effort object name for failure logs.
local function oname(obj)
    if obj == nil then return "nil" end
    local ok, nm = pcall(function() return obj:GetFullName() end)
    if ok and nm ~= nil then return Compat.ToStr(nm) end
    return type(obj)
end

local reportedCallFails = {}
local reportedSetFails = {}

function Compat.Set(obj, prop, val)
    if obj == nil or val == nil then return false end
    obj = Compat.Unwrap(obj)
    local ok = pcall(function() obj[prop] = val end)
    if ok then return true end
    for _, m in pairs(Compat.PROP_ALIAS) do
        local aliased = m[prop]
        if aliased ~= nil then
            local ok2 = pcall(function() obj[aliased] = val end)
            if ok2 then return true end
        end
    end
    -- Surface the failure once instead of dying silently (log + Info status).
    if not reportedSetFails[prop] then
        reportedSetFails[prop] = true
        Compat.Status("set failed: ." .. tostring(prop) .. " on " .. oname(obj))
    end
    return false
end

function Compat.Call(obj, fn, ...)
    if obj == nil or fn == nil then return false end
    obj = Compat.Unwrap(obj)
    local f = obj[fn]
    -- NOTE: UE4SS 4.0 hands back lazy callable proxies ("TrivialObject"
    -- userdata), NOT type "function" — the old type gate rejected every
    -- single call. Gate on nil only; a genuinely missing method fails inside
    -- the pcall below with a readable error (logged).
    if f == nil then
        for _, m in pairs(Compat.FUNC_ALIAS) do
            local aliased = m[fn]
            if aliased ~= nil and obj[aliased] ~= nil then
                f = obj[aliased]
                break
            end
        end
    end
    if f == nil then
        if not reportedCallFails[fn] then
            reportedCallFails[fn] = true
            Compat.Status("call failed: no method '" .. tostring(fn) .. "' on " .. oname(obj))
        end
        return false
    end
    local results = { pcall(f, obj, ...) }
    local ok = table.remove(results, 1)
    if not ok and not reportedCallFails[fn] then
        reportedCallFails[fn] = true
        Compat.Status("call failed: '" .. tostring(fn) .. "' -> " .. tostring(results[1]))
    end
    return ok, table.unpack(results)
end

-- Call with several argument-type candidates; returns first success.
-- e.g. Compat.CallTry(obj, "SetEquipped", { "RightHand", item }, { 1, item })
function Compat.CallTry(obj, fn, argSets)
    for _, args in ipairs(argSets) do
        local ok, a, b, c, d = Compat.Call(obj, fn, table.unpack(args))
        if ok then return ok, a, b, c, d end
    end
    return false
end

-- Numeric read that survives UE4SS 4.0 proxy returns: some GB component
-- property reads come back as opaque "UObject: 0x..." proxies even though
-- the dump declares IntProperty (evidence: internal magazine Capacity
-- proxied, SetCount(cap) then failed on the marshalled UObject), while the
-- same read on GBMagazine returns a real number. Prefer the native getter,
-- fall back to the property, type-check — callers never marshal a proxy.
function Compat.Num(obj, getter, prop)
    if obj == nil then return nil end
    obj = Compat.Unwrap(obj)
    if getter ~= nil then
        local ok, v = pcall(function() return obj[getter](obj) end)
        if ok and type(v) == "number" then return v end
    end
    if prop ~= nil then
        local v = Compat.Get(obj, prop)
        if type(v) == "number" then return v end
    end
    return nil
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Cheat dispatch — the runtime CheatManager is often a plain
-- Engine.CheatManager (the game never sets CheatClass on the PC, and
-- CheatManagerEnablerMod then skips because one "already exist"), while the
-- GB cheats (NoSway/NoRecoil/InfAmmo/NoTarget/ZeroSightTo/SetKit) live on
-- GBCheatManager. Resolve: existing GBCheatManager -> construct + adopt one
-- (same StaticConstructObject pattern the enabler uses) -> console command.
-- Returns (ok, how) so the UI/log can show WHICH path served the call.
-- ─────────────────────────────────────────────────────────────────────────────
local cachedCheatCM = nil

function Compat.Cheat(fn, ...)
    local function alive(cm)
        if cm == nil then return false end
        local okv, v = pcall(function() return cm:IsValid() end)
        return (okv and v) or false
    end
    -- Cached instance from an earlier cheat call.
    if cachedCheatCM ~= nil then
        if alive(cachedCheatCM) then
            local ok = Compat.Call(cachedCheatCM, fn, ...)
            if ok then return true, "cached" end
        end
        cachedCheatCM = nil
    end
    local pc = Compat.PC()
    local cm = (pc ~= nil) and Compat.Get(pc, "CheatManager") or nil
    local gbCls = Compat.Class("GBCheatManager")
    -- 1. The PC's manager already is a GBCheatManager.
    if alive(cm) and gbCls ~= nil and Compat.IsA(cm, gbCls) then
        local ok = Compat.Call(cm, fn, ...)
        if ok then
            cachedCheatCM = cm
            return true, "pcCheatManager"
        end
    end
    -- 2. Construct a GBCheatManager and adopt it as the PC's CheatManager.
    if alive(pc) and gbCls ~= nil and type(StaticConstructObject) == "function" then
        local okc, obj = pcall(function()
            return StaticConstructObject(gbCls, Compat.Unwrap(pc))
        end)
        if okc and obj ~= nil then
            obj = Compat.Unwrap(obj)
            if alive(obj) then
                pcall(function() pc.CheatManager = obj end)
                cachedCheatCM = obj
                local ok2 = Compat.Call(obj, fn, ...)
                return ok2, "constructed"
            end
        end
    end
    -- 3. Console fallback (exec cheats are console-callable by name).
    if type(ExecuteInConsole) == "function" then
        local parts = { fn }
        for i = 1, select("#", ...) do
            local a = select(i, ...)
            if type(a) == "boolean" then parts[#parts + 1] = a and "true" or "false"
            else parts[#parts + 1] = tostring(a) end
        end
        local okc2, err = pcall(ExecuteInConsole, table.concat(parts, " "))
        if okc2 then return true, "console" end
        return false, "console:" .. tostring(err)
    end
    return false, "none"
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Singleton references (cached; re-resolved when stale/invalid)
-- ─────────────────────────────────────────────────────────────────────────────
local refs = {}

local function cachedRef(key, fetch)
    local v = refs[key]
    if v ~= nil then
        local ok, valid = pcall(function() return v:IsValid() end)
        if ok and valid then return v end
        refs[key] = nil
    end
    v = fetch()
    if v ~= nil then
        local ok, valid = pcall(function() return v:IsValid() end)
        if ok and valid then
            refs[key] = v
            return v
        end
    end
    return nil
end

-- nil-out anything that isn't a live UObject (UEHelpers hands back invalid
-- placeholder objects rather than nil, so every source needs this gate).
local function valid(v)
    if v == nil then return nil end
    local ok, r = pcall(function() return v:IsValid() end)
    if ok and r then return v end
    return nil
end

-- Hierarchy-aware "all live actors of a class". FindAllOf's subclass
-- semantics vary between UE4SS builds (some do exact-class matching, which
-- misses BP subclasses like GBPlayerController), so combine it with the
-- native GameplayStatics:GetAllActorsOfClass scan (IsChildOf-aware) whenever
-- FindAllOf comes up empty.
function Compat.ActorsOfClass(shortName)
    local cls = Compat.Class(shortName)
    local out, seen = {}, {}
    local function add(a)
        a = valid(a)
        if a ~= nil and not seen[a] then
            seen[a] = true
            table.insert(out, a)
        end
    end
    local ok, found = pcall(FindAllOf, shortName)
    if ok and found ~= nil then
        for i = 1, #found do add(found[i]) end
    end
    if #out == 0 then
        local gs = valid(UEHelpers.GetGameplayStatics())
        local wco = valid(Compat.World())
        if gs ~= nil and wco ~= nil and cls ~= nil then
            local ok2, res = pcall(function() return gs:GetAllActorsOfClass(wco, cls) end)
            if ok2 and res ~= nil and type(res) == "table" then
                for i = 1, #res do add(res[i]) end
            end
        end
    end
    return out
end

function Compat.PC()
    return cachedRef("pc", function()
        local ok, pc = pcall(UEHelpers.GetPlayerController)
        pc = (ok and valid(pc)) or nil
        if pc ~= nil then return pc end
        -- FindAllOf can be exact-class-only: GB's controller is a BP subclass
        -- of APlayerController. Scan the hierarchy and prefer the local one.
        local list = Compat.ActorsOfClass("PlayerController")
        for _, a in ipairs(list) do
            local okp, isl = pcall(function() return a:IsLocalPlayerController() end)
            if okp and isl then return a end
        end
        return list[1]
    end)
end

function Compat.Char()
    return cachedRef("char", function()
        local pc = Compat.PC()
        if pc ~= nil then
            local ch = valid(Compat.Get(pc, "GBCharacter"))
            if ch ~= nil then return ch end
        end
        local ok, ch2 = pcall(UEHelpers.GetPlayer)
        if ok then ch2 = valid(ch2) end
        if ch2 ~= nil then return ch2 end
        -- Last resort: hierarchy scan for any live GBCharacter.
        local list = Compat.ActorsOfClass("GBCharacter")
        return list[1]
    end)
end

function Compat.PS()
    local pc = Compat.PC()
    if pc == nil then return nil end
    local ps = Compat.Get(pc, "GBPlayerState")
    if ps ~= nil then return ps end
    local ok, ps2 = pcall(function() return pc:GetPlayerState() end)
    if ok and ps2 ~= nil then return ps2 end
    return nil
end

function Compat.GM()
    local ok, gm = pcall(UEHelpers.GetGameModeBase)
    if ok and gm ~= nil then return gm end
    return nil
end

function Compat.GS()
    local ok, gs = pcall(UEHelpers.GetGameStateBase)
    if ok and gs ~= nil then return gs end
    return nil
end

function Compat.WS()
    local ok, ws = pcall(UEHelpers.GetWorldSettings)
    if ok and ws ~= nil then return ws end
    return nil
end

function Compat.World()
    local ok, w = pcall(UEHelpers.GetWorld)
    if ok and w ~= nil then return w end
    return nil
end

function Compat.WCO()
    return Compat.World()
end

-- GBSky actor (time of day / weather / moon / sunlight control hub).
function Compat.Sky()
    return cachedRef("sky", function()
        -- GetAllActorsOfClass lives on GameplayStatics in 4.27 (not
        -- KismetSystemLibrary); ActorsOfClass also covers the FindAllOf
        -- exact-match gap.
        local list = Compat.ActorsOfClass("GBSky")
        for _, a in ipairs(list) do
            local ok2, hasFn = pcall(function() return a.SetInitialTimeOfDay end)
            if ok2 and hasFn ~= nil then return a end
        end
        if list[1] ~= nil then return list[1] end
        -- Fallback: duck-type scan for a sky actor.
        if type(ForEachUObject) ~= "function" then
            Compat.Degraded("ForEachUObject (sky fallback scan)")
            return nil
        end
        local found = nil
        pcall(function()
            ForEachUObject(function(obj)
                if found ~= nil then return end
                local ok, nm = pcall(function() return obj:GetName() end)
                if ok and nm ~= nil then
                    -- FName userdata -> string (build-dependent).
                    local nms = Compat.ToStr(nm)
                    if nms ~= "?" and nms:find("Sky", 1, true) then
                        -- Method proxies are lazy thunks for ANY name in
                        -- UE4SS 4.0, so gate on the class instead (IsA walks
                        -- the BP -> C++ chain). Class lookup failed? Take the
                        -- first Sky-named object (old behavior).
                        local gbsky = Compat.Class("GBSky")
                        if gbsky == nil or Compat.IsA(obj, gbsky) then
                            found = obj
                        end
                    end
                end
            end)
        end)
        return found
    end)
end

-- GBPlayerNightVisionStatus actor (NVG state).
function Compat.NVGStatus()
    local gfl = Compat.GFL()
    if gfl == nil then return nil end
    local ok, res = pcall(function()
        return gfl:GetPlayerNightVisionStatusActor(Compat.WCO())
    end)
    if ok and res ~= nil then return res end
    return nil
end

-- All AI controllers (GBKytController instances incl. subclasses).
function Compat.Kyts(forceRefresh)
    if not forceRefresh and refs.kyts ~= nil then
        local alive = 0
        for _, k in ipairs(refs.kyts) do
            local ok, valid = pcall(function() return k:IsValid() end)
            if ok and valid then alive = alive + 1 end
        end
        if alive > 0 then return refs.kyts end
        refs.kyts = nil
    end
    local list = {}
    -- Source 1: FindAllOf (includes subclasses per UE4SS docs).
    local ok, found = pcall(FindAllOf, "GBKytController")
    if ok and found ~= nil then
        for i = 1, #found do
            local k = found[i]
            if k ~= nil then
                local okv, valid = pcall(function() return k:IsValid() end)
                if okv and valid then table.insert(list, k) end
            end
        end
    end
    -- Source 2: BotManager.Bots (catches anything FindAllOf missed).
    if #list == 0 then
        local gm = Compat.GM()
        if gm ~= nil then
            local bm = Compat.Get(gm, "BotManager")
            if bm ~= nil then
                local bots = Compat.Get(bm, "Bots")
                if bots ~= nil then
                    for i = 1, #bots do
                        local b = bots[i]
                        if b ~= nil then
                            local okv, valid = pcall(function() return b:IsValid() end)
                            if okv and valid then table.insert(list, b) end
                        end
                    end
                end
            end
        end
    end
    refs.kyts = list
    return list
end

-- All GBAISquad instances.
function Compat.Squads(forceRefresh)
    if not forceRefresh and refs.squads ~= nil then return refs.squads end
    local list = {}
    local ok, found = pcall(FindAllOf, "GBAISquad")
    if ok and found ~= nil then
        for i = 1, #found do
            local s = found[i]
            if s ~= nil then
                local okv, valid = pcall(function() return s:IsValid() end)
                if okv and valid then table.insert(list, s) end
            end
        end
    end
    refs.squads = list
    return list
end

-- GBPlayerSettings object (found by duck-typing; cached per world).
function Compat.PlayerSettings()
    return cachedRef("psettings", function()
        if type(ForEachUObject) ~= "function" then
            Compat.Degraded("ForEachUObject (player settings scan)")
            return nil
        end
        local found = nil
        pcall(function()
            ForEachUObject(function(obj)
                if found ~= nil then return end
                -- Gate on the class name (GBPlayerSettings) — method proxies
                -- are lazy thunks for any name, so method checks prove
                -- nothing in UE4SS 4.0.
                local okc, cn = pcall(function() return obj:GetClass():GetName() end)
                if okc and cn ~= nil and Compat.ToStr(cn):find("PlayerSettings", 1, true) then
                    found = obj
                end
            end)
        end)
        return found
    end)
end

-- All inventory items of a character, filtered by class (optional).
-- Walk a UClass's SuperStruct chain (BP class -> C++ parents -> Object).
-- Needed because inventory items are BP subclasses (BP_M4_A1_C etc.) while
-- class filters are C++ parents (GBFirearm).
local function superWalk(c, parent)
    local guard = 0
    while c ~= nil and guard < 32 do
        if c == parent then return true end
        guard = guard + 1
        local ok, s = pcall(function() return c.SuperStruct end)
        if not ok or s == nil or s == c then return false end
        c = s
    end
    return false
end

function Compat.IsA(obj, cls)
    if obj == nil or cls == nil then return false end
    -- Null-handle gate FIRST: mid-transition (menu -> Operations, mission
    -- load) a stale handle's IsA/GetClass AVs and pcall can't catch a
    -- hardware exception (the 0x10 / -1 reads). IsValid is the proven-safe
    -- probe — the same gate valid()/cachedRef use everywhere; sentinels and
    -- wrappers without IsValid fail the pcall and land here as false.
    local okv, lv = pcall(function() return obj:IsValid() end)
    if not (okv and lv) then return false end
    local ok, r = pcall(function() return obj:IsA(cls) end)
    if ok and r ~= nil then return r end
    local ok2, c = pcall(function() return obj:GetClass() end)
    if ok2 and c ~= nil then
        if c == cls then return true end
        if superWalk(c, cls) then return true end
        -- Some UE4SS builds expose IsChildOf on UClass instead.
        local ok3, k = pcall(function() return c:IsChildOf(cls) end)
        if ok3 and k ~= nil then return k end
    end
    return false
end

function Compat.InvItems(char, cls)
    if char == nil then return {} end
    local ok, list = pcall(function() return char:GetInventoryList() end)
    if not ok or list == nil then return {} end
    -- Array elements come back as RemoteUnrealParam wrappers. SINGLE-round
    -- unwrap only: multi-round Unwrap's GetFullName probe dereferenced a
    -- stale .Get() sentinel once (05:09:46 AV). The type() check is
    -- deref-safe, and this exact shape ran 04:52-04:57 without a crash.
    local function deref(v)
        if v == nil or type(v) ~= "userdata" then return v end
        if v.GetFullName ~= nil then return v end
        local okg, g = pcall(function() return v.Get(v) end)
        if okg and g ~= nil and type(g) == "userdata" then return g end
        return v
    end
    if cls == nil then
        local out = {}
        for i = 1, #list do out[i] = deref(list[i]) end
        return out
    end
    local out = {}
    for i = 1, #list do
        local item = deref(list[i])
        if item ~= nil and Compat.IsA(item, cls) then
            table.insert(out, item)
        end
    end
    return out
end

-- First equipped firearm on the character (via GBFirearm class filter).
-- A nil result fires the one-shot Diag probe, so the broken link lands in
-- UE4SS.log instead of looking like "no feature works".
-- STABILITY CACHE: the inventory list order churns (pickups shift it), so
-- the old items[1] fallback flip-flopped between carried M4 instances every
-- tick (evidence: four BP_M4_* names alternating in the modes log). Once a
-- firearm resolves, keep it while it is still in the inventory; a swap or
-- drop invalidates the cache and the chain re-resolves.
local lastGunName = nil

-- Breadcrumbs: the Operations-entry AVs (16:38:56 reading -1, omid's 0x10)
-- landed between log lines mid-transition; one marker per section so the
-- crash site always lands in GBMenu_evidence.log. Trim EFDBG once the
-- transition is proven clean.
local EFDBG = false
local efN = 0
local function efMark(s)
    if not EFDBG then return end
    efN = efN + 1
    Compat.Log("[ef" .. efN .. "] " .. s)
end

function Compat.EquippedFirearm()
    local char = Compat.Char()
    if char == nil then Compat.Diag() return nil end
    local cls = Compat.Class("GBFirearm")
    if cls == nil then Compat.Diag() return nil end
    if lastGunName ~= nil then
        local cached = Compat.InvItems(char, cls)
        for i = 1, #cached do
            if Compat.GetName(cached[i]) == lastGunName then
                efMark("cache-hit " .. tostring(lastGunName))
                return cached[i]
            end
        end
        lastGunName = nil -- cached gun left the inventory (swap/drop)
    end
    local function remember(it)
        if it ~= nil then lastGunName = Compat.GetName(it) end
        return it
    end
    -- Direct hand slots first: GBCharacter:EquippedRight/EquippedLeft are
    -- what SetEquipped writes (dump-verified ObjectProperties), while
    -- IsEquipped() on inventory items errored in-game and the old items[1]
    -- fallback can report the WRONG gun when several are carried.
    efMark("hands")
    for _, slot in ipairs({ "EquippedRight", "EquippedLeft" }) do
        local it = Compat.Get(char, slot)
        if it ~= nil then
            it = Compat.Unwrap(it)
            if Compat.IsA(it, cls) then
                efMark("resolve-hand " .. Compat.GetName(it))
                return remember(it)
            end
        end
    end
    local items = Compat.InvItems(char, cls)
    efMark("items n=" .. #items)
    for i = 1, #items do
        local it = items[i]
        local oke, eq = pcall(function() return it:IsEquipped() end)
        if oke and eq then return remember(it) end
    end
    if items[1] ~= nil then return remember(items[1]) end
    -- Firearms can also exist as world actors (equipped/holstered on the
    -- skeleton) rather than inventory entries — scan those too, preferring
    -- the equipped one, then one owned by this character.
    efMark("actorscan")
    local actors = Compat.ActorsOfClass("GBFirearm")
    efMark("actors n=" .. #actors)
    for _, a in ipairs(actors) do
        local oke, eq = pcall(function() return a:IsEquipped() end)
        if oke and eq then
            efMark("resolve " .. Compat.GetName(a))
            return remember(a)
        end
    end
    for _, a in ipairs(actors) do
        local oko, owner = pcall(function() return a:GetOwner() end)
        if oko and owner ~= nil and Compat.IsA(owner, Compat.Class("GBCharacter")) then
            efMark("resolve-owner " .. Compat.GetName(a))
            return remember(a)
        end
    end
    return nil
end

-- Component of an actor by class (GetComponentByClass → GetComponentsByClass).
-- UE4SS 4.0 can hand back a wrapper around a NULLPTR instance for a missing
-- component (evidence: internal magazine comp read back as "UObject: 0x..."
-- with "Tried calling a member function but the UObject instance is
-- nullptr"), so every candidate is IsValid-validated before it is returned —
-- dead handles become honest nils instead of proxy-reading junk.
function Compat.GetComponent(actor, cls)
    if actor == nil or cls == nil then return nil end
    actor = Compat.Unwrap(actor)
    local function valid(c)
        if c == nil then return false end
        c = Compat.Unwrap(c)
        local ok, v = pcall(function() return c:IsValid() end)
        return (ok and v) or false
    end
    local ok, comp = pcall(function() return actor:GetComponentByClass(cls) end)
    if ok and valid(comp) then return Compat.Unwrap(comp) end
    local ok2, comps = pcall(function() return actor:GetComponentsByClass(cls) end)
    if ok2 and comps ~= nil then
        for i = 1, #comps do
            if valid(comps[i]) then return Compat.Unwrap(comps[i]) end
        end
    end
    return nil
end

-- ─────────────────────────────────────────────────────────────────────────────
-- One-shot chain diagnostic — logs every link of the object-lookup chain so
-- a silent break (renamed class, exact-match FindAllOf, dead PC) shows up in
-- UE4SS.log. Auto-fires on the first failed lookup per hot-reload generation;
-- `gbdiag` in the console forces a re-run at any time.
-- ─────────────────────────────────────────────────────────────────────────────
local diagGen = nil
local diagSawChar = nil -- nil = unwatched; tracks last Char() visibility

function Compat.Diag(force)
    local gen = _G.GBMenuGen or 0
    if diagGen ~= gen then diagSawChar = nil end
    -- Flip-aware: fires on the first probe per generation AND whenever the
    -- character appears/disappears (menu <-> in-game), so the log always
    -- carries the probe for the state the player is actually in.
    local ch = Compat.Char()
    local saw = (ch ~= nil)
    if diagGen == gen and not force and diagSawChar == saw then return end
    diagGen = gen
    diagSawChar = saw
    local L = Compat.Log
    local function cnt(t) return (type(t) == "table") and #t or -1 end
    local parts = {}
    for _, cn in ipairs({ "PlayerController", "Controller", "GBPlayerController",
                          "GBKytController", "GBCharacter", "GBFirearm" }) do
        local ok, res = pcall(FindAllOf, cn)
        parts[#parts + 1] = cn .. "=" .. tostring(ok and cnt(res) or "err")
    end
    L("diag FindAllOf: " .. table.concat(parts, " "))
    local pc = Compat.PC()
    L("diag PC=" .. tostring(pc ~= nil))
    if pc ~= nil then
        local okc, cn = pcall(function() return pc:GetClass():GetFullName() end)
        L("diag PC class: " .. tostring(okc and Compat.ToStr(cn) or "?"))
    end
    L("diag Char=" .. tostring(saw))
    L("diag GFL=" .. tostring(Compat.GFL() ~= nil) ..
      " KitLib=" .. tostring(Compat.KitLib() ~= nil))
    if ch ~= nil then
        local okr, list = pcall(function() return ch:GetInventoryList() end)
        L("diag GetInventoryList=" .. tostring(okr and list ~= nil) ..
          (list ~= nil and (" n=" .. #list) or ""))
        for _, slot in ipairs({ "EquippedRight", "EquippedLeft" }) do
            local it = Compat.Get(ch, slot)
            if it == nil then
                L("diag " .. slot .. "=nil")
            else
                local okg, g = pcall(function() return it.Get(it) end)
                L("diag " .. slot .. ": type=" .. type(it) ..
                  " tostring=" .. Compat.ToStr(it) ..
                  " get=" .. tostring(okg and Compat.ToStr(Compat.Unwrap(g)) or "ERR") ..
                  " name=" .. Compat.GetName(it))
            end
        end
        local cls = Compat.Class("GBFirearm")
        L("diag Class(GBFirearm)=" .. tostring(cls ~= nil))
        if okr and list ~= nil and cls ~= nil and #list > 0 then
            -- NB: a full-list unwrap AV'd once (05:09:46 crash — ACCESS_
            -- VIOLATION reading -1: a stale/holey wrapper mid-list whose
            -- .Get() result is a sentinel). Probe element 1 only, with a
            -- tostring evidence line BEFORE each dereference so the crash
            -- site always lands in GBMenu_evidence.log. Firearm counts come
            -- from the actor scan below (fresh objects from FindAllOf).
            local raw = list[1]
            if raw ~= nil then
                L("diag item0: type=" .. type(raw) .. " tostring=" .. Compat.ToStr(raw))
                local okg, g = pcall(function() return raw.Get(raw) end)
                L("diag item0 .Get(): ok=" .. tostring(okg) .. " type=" .. type(g))
                if okg and g ~= nil then
                    local okt, gs = pcall(function() return Compat.ToStr(g) end)
                    L("diag item0 unwrapped tostring=" .. tostring(okt and gs or "?"))
                    local okf, full = pcall(function() return g:GetFullName() end)
                    L("diag item0 unwrapped GetFullName=" ..
                      tostring(okf and Compat.ToStr(full) or ("ERR:" .. tostring(full))))
                    L("diag item0 unwrapped GetName=" .. Compat.GetName(g))
                    local oke, eq = pcall(function() return g:IsEquipped() end)
                    L("diag item0 unwrapped IsEquipped ok=" .. tostring(oke) ..
                      " val=" .. tostring(eq))
                end
            end
        end
        -- Firearm ACTORS (FindAllOf) — a second possible home for the gun.
        local okfa, fa = pcall(FindAllOf, "GBFirearm")
        if okfa and fa ~= nil then
            L("diag char=" .. Compat.GetName(ch))
            local shown, eqCount = 0, 0
            for i = 1, #fa do
                local a = fa[i]
                if a ~= nil then
                    local oke, eq = pcall(function() return a:IsEquipped() end)
                    if oke and eq then eqCount = eqCount + 1 end
                    if shown < 3 then
                        shown = shown + 1
                        L("diag actor" .. i .. ": " .. Compat.GetName(a) ..
                          " equipped=" .. tostring(oke and eq) ..
                          " isaFirearm=" .. tostring(Compat.IsA(a, cls)))
                    end
                    -- Owner/instigator links: the held gun should be owned by
                    -- (or instigated by) the player character — the stable
                    -- "which gun" signal while IsEquipped / EquippedRight /
                    -- GetEquipped all resolve to nullptr-instance handles.
                    local oko, own = pcall(function() return a:GetOwner() end)
                    local oki, inst = pcall(function() return a:GetInstigator() end)
                    -- Attach parent: a held gun's root component is socketed
                    -- to the character mesh; dropped/pickup guns are not.
                    local apa = "nil"
                    local okr, rc = pcall(function() return a:GetRootComponent() end)
                    if okr and rc ~= nil then
                        local okp, p = pcall(function() return rc:GetAttachParent() end)
                        apa = (okp and p ~= nil) and Compat.GetName(p) or "nil"
                    end
                    L("diag actor" .. i .. " links: name=" .. Compat.GetName(a) ..
                      " owner=" .. ((oko and own ~= nil) and Compat.GetName(own) or "nil") ..
                      " instigator=" .. ((oki and inst ~= nil) and Compat.GetName(inst) or "nil") ..
                      " attach=" .. apa)
                end
            end
            L("diag firearm actors: " .. #fa .. " equipped=" .. eqCount)
        end
    end
    -- Character is live: run the deep chain self-check right behind the probe.
    if saw then Compat.SelfCheck() end
end

-- Deep chain self-check: property round-trips + the exact natives the cheat
-- loops depend on. Runs when the diag flips to "character visible", so
-- UE4SS.log carries a full verdict without any menu interaction.
function Compat.SelfCheck()
    local L = Compat.Log
    local pc = Compat.PC()
    local ch = Compat.Char()
    L("selfcheck: PC=" .. tostring(pc ~= nil) .. " Char=" .. tostring(ch ~= nil))
    if ch == nil then return end
    -- Property round-trip: prove Get+Set on the natives the cheats use.
    local hp = Compat.Get(ch, "Health")
    local okset = Compat.Set(ch, "Health", hp)
    L("selfcheck: Health get=" .. tostring(hp) .. " set-back=" .. tostring(okset))
    L("selfcheck: MaxHealth=" .. tostring(Compat.Get(ch, "MaxHealth")) ..
      " Stamina=" .. tostring(Compat.Get(ch, "Stamina")) ..
      " MaxStamina=" .. tostring(Compat.Get(ch, "MaxStamina")) ..
      " ArmStrength=" .. tostring(Compat.Get(ch, "ArmStrength")))
    -- CheatManager chain FIRST (no firearm needed): every cheat native
    -- (NoSway/NoRecoil/InfAmmo/NoTarget/ZeroSightTo/SetKit) hangs off it.
    -- Probing here means even a main-menu character logs the verdict.
    local cm = Compat.Get(pc, "CheatManager")
    local gbCls = Compat.Class("GBCheatManager")
    -- Null-handle gate BEFORE any method call on cm: mid-spawn (the F:
    -- machine AV'd here — EXCEPTION_ACCESS_VIOLATION reading 0x10, the
    -- ClassPrivate offset of a null UObject) the PC's CheatManager property
    -- can read back as a handle whose instance isn't live yet. IsValid is
    -- the proven-safe probe (same gate valid() uses everywhere); IsA and
    -- GetClass on a dead handle both AV, and pcall can't catch a hardware
    -- exception. Compat.Cheat's alive() gate covers the cheat-press path.
    local cmLive = false
    if cm ~= nil then
        local okv, cv = pcall(function() return cm:IsValid() end)
        cmLive = (okv and cv) or false
    end
    L("selfcheck: CheatManager=" .. tostring(cm ~= nil) ..
      " live=" .. tostring(cmLive) ..
      " | IsA GBCheatManager=" ..
      tostring(cmLive and gbCls ~= nil and Compat.IsA(cm, gbCls)) ..
      " | StaticConstructObject=" .. tostring(type(StaticConstructObject)) ..
      " ExecuteInConsole=" .. tostring(type(ExecuteInConsole)))
    if cm ~= nil and not cmLive then
        L("selfcheck: CheatManager handle not live yet (mid-spawn) — " ..
          "Compat.Cheat will construct on demand")
    elseif cmLive then
        local okc, cn = pcall(function() return cm:GetClass():GetFullName() end)
        L("selfcheck: CheatManager class=" .. tostring(okc and Compat.ToStr(cn) or "?"))
        -- Class check ONLY — no probe call. The old probe invoked NoTarget
        -- to validate the dispatch chain, but NoTarget is a toggle: every
        -- character spawn (i.e. every mission load) switched notarget ON by
        -- itself. IsA + the class name above already prove the chain; real
        -- call paths report ok/how in Status when a cheat is pressed.
        local isGB = (gbCls ~= nil) and Compat.IsA(cm, gbCls)
        L("selfcheck: cheat dispatch " ..
          (isGB and "ready (GBCheatManager)" or
           ("needs construction (not a GBCheatManager; StaticConstructObject=" ..
            tostring(type(StaticConstructObject)) .. ")")))
    end
    -- Inventory + firearm chain.
    local all = Compat.InvItems(ch)
    L("selfcheck: InvItems=" .. #all)
    local f = Compat.EquippedFirearm()
    if f == nil then
        L("selfcheck: EquippedFirearm=nil")
        return
    end
    L("selfcheck: firearm=" .. Compat.GetName(f))
    local ic = Compat.GetComponent(f, Compat.Class("GBInternalMagazineComponent"))
    local ec = Compat.GetComponent(f, Compat.Class("GBExternalMagazineComponent"))
    L("selfcheck: magComps internal=" .. tostring(ic ~= nil) ..
      " external=" .. tostring(ec ~= nil))
    if ic ~= nil then
        -- Capacity can come back as an opaque proxy on the component
        -- (evidence: "UObject: 0x..." + SetCount ok=false) — prefer the
        -- native GetCapacity and log BOTH paths so the next mismatch stays
        -- visible in the evidence file. Identity lines first: if ic itself
        -- is an unresolved wrapper, every read on it proxies.
        L("selfcheck: internal comp name=" .. Compat.GetName(ic) ..
          " type=" .. type(ic) .. " valid=" ..
          tostring((function() local o, v = pcall(function() return ic:IsValid() end) return o and v end)()) ..
          " tostring=" .. Compat.ToStr(ic))
        local okp, gp = pcall(function() return ic:GetCapacity() end)
        local cap = Compat.Num(ic, "GetCapacity", "Capacity")
        L("selfcheck: internal GetCapacity=" ..
          tostring(okp and gp or ("ERR:" .. tostring(gp))) ..
          " prop=" .. tostring(Compat.Get(ic, "Capacity")) ..
          " -> using " .. tostring(cap) ..
          " SetCount ok=" .. tostring(cap ~= nil and Compat.Call(ic, "SetCount", cap)))
    end
    if ec ~= nil then
        local mag = Compat.Get(ec, "Magazine")
        L("selfcheck: external Magazine=" .. tostring(mag ~= nil) ..
          (mag ~= nil and (" Capacity=" .. tostring(Compat.Get(mag, "Capacity"))) or ""))
    end
    local okm, m = pcall(function() return f:GetFiringModes() end)
    L("selfcheck: GetFiringModes=" .. tostring(okm and m ~= nil) ..
      (okm and m ~= nil and (" n=" .. #m) or ""))
    -- EHand probe: GBCharacter:GetEquipped(TargetHand) is the authoritative
    -- held-item accessor (the EquippedRight/Left PROPERTY reads come back
    -- as nullptr-instance handles in-game — evidence above). Log which
    -- argument form marshals so the slot path can wire to the winner.
    for _, arg in ipairs({ 0, 1, "Right", "LEFT" }) do
        local ok, v = pcall(function() return ch:GetEquipped(arg) end)
        L("selfcheck: GetEquipped(" .. tostring(arg) .. ")=" ..
          (ok and ((v ~= nil) and Compat.GetName(v) or "nil") or ("ERR:" .. tostring(v))))
    end
end

-- Cheap game-state token: changes when the character or the equipped firearm
-- changes. Feature modules poll it (1s, menu-open only) to refresh dropdowns
-- and labels in the background — no "scan" clicks needed. "nochar" at the
-- main menu.
function Compat.StateToken()
    Compat.Diag() -- flip-aware one-shot probe (no-op unless state changed)
    local ch = Compat.Char()
    if ch == nil then return "nochar" end
    local who = Compat.GetName(ch)
    local f = Compat.EquippedFirearm()
    local gun = "none"
    if f ~= nil then gun = Compat.GetName(f) end
    return who .. " | " .. gun
end

-- ─────────────────────────────────────────────────────────────────────────────
-- String coercion — UE4SS returns FString/FName/Text as userdata; ToString()
-- is the reliable conversion (same trick ModMenu's Util.ToPlainString uses).
-- ─────────────────────────────────────────────────────────────────────────────
function Compat.ToStr(v)
    if v == nil then return "nil" end
    if type(v) == "string" then return v end
    if type(v) == "userdata" or type(v) == "table" then
        local ok, s = pcall(function() return v:ToString() end)
        if ok and type(s) == "string" then return s end
        local ok2, s2 = pcall(function() return v:GetFullName() end)
        if ok2 and type(s2) == "string" then return s2 end
    end
    local s = tostring(v)
    if s:find("FString:", 1, true) == 1 or s:find("FName:", 1, true) == 1 then
        return "?"
    end
    return s
end

-- Display name for an object. GetName returns FName userdata that ToStr
-- cannot coerce in UE4SS 4.0 (every log line showed "?"), so prefer the
-- GetFullName tail — full paths marshal cleanly ("/Game/.../BP_M4_C_123"
-- -> "BP_M4_C_123").
function Compat.GetName(obj)
    if obj == nil then return "?" end
    obj = Compat.Unwrap(obj)
    -- Null-handle gate: GetFullName on a dead handle AVs (punches pcall).
    local okv, lv = pcall(function() return obj:IsValid() end)
    if not (okv and lv) then return "?" end
    local okf, full = pcall(function() return obj:GetFullName() end)
    if okf and full ~= nil then
        local s = Compat.ToStr(full)
        if s ~= nil and s ~= "?" and s ~= "nil" then
            local tail = s:match("%.([%w_]+)$") or s:match("/([%w_]+)$")
            if tail ~= nil then return tail end
            return s
        end
    end
    local okn, nm = pcall(function() return obj:GetName() end)
    if okn and nm ~= nil then
        local s = Compat.ToStr(nm)
        if s ~= nil and s ~= "?" and s ~= "nil" then return s end
    end
    return "?"
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Version info
-- ─────────────────────────────────────────────────────────────────────────────
function Compat.VersionString()
    local gfl = Compat.GFL()
    if gfl == nil then return "unknown" end
    local ok1, ver = pcall(function() return gfl:GetProjectVersion() end)
    local ok2, build = pcall(function() return gfl:GetBuildNumber() end)
    local v = (ok1 and ver) and Compat.ToStr(ver) or "?"
    local b = (ok2 and build) and Compat.ToStr(build) or "?"
    return v .. " (build " .. b .. ")"
end

-- Stable key for cache stamping: changes when the game build changes, so
-- version-keyed caches (catalog, class scan) know when to redo their work.
function Compat.GameVersionKey()
    local gfl = Compat.GFL()
    if gfl == nil then return "?" end
    local ok, v = pcall(function() return gfl:GetProjectVersion() end)
    local ok2, b = pcall(function() return gfl:GetBuildNumber() end)
    return Compat.ToStr(ok and v or "?") .. "+" .. Compat.ToStr(ok2 and b or "?")
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Environment feature detection — UE4SS builtins and engine helpers can move
-- between UE4SS / engine versions. Check before use; degrade loudly, never
-- crash a feature because one global is missing.
-- ─────────────────────────────────────────────────────────────────────────────
local reportedDegrades = {}

function Compat.HasGlobal(name)
    local t = type(_G[name])
    return t == "function" or t == "table"
end

-- Log a degradation once per key (so loops/spam don't flood the log).
function Compat.Degraded(what)
    if reportedDegrades[what] then return end
    reportedDegrades[what] = true
    Compat.Log("degraded: " .. what .. " unavailable — affected features disabled")
end

function Compat.EngineVersion()
    -- UnrealVersion userdata: method API (GetMajor/GetMinor/IsBelow/...) with
    -- field fallbacks (Major/Minor/MajorVersion/MinorVersion).
    if _G.UnrealVersion ~= nil then
        local uv = _G.UnrealVersion
        local function callOrField(fnName, fieldName)
            if type(uv[fnName]) == "function" then
                local ok, v = pcall(function() return uv[fnName](uv) end)
                if ok and v ~= nil then return v end
            end
            return uv[fieldName]
        end
        local function vstr(x)
            if x == nil then return nil end
            local t = type(x)
            if t == "string" or t == "number" then return tostring(x) end
            return Compat.ToStr(x)
        end
        local maj = vstr(callOrField("GetMajor", "Major") or callOrField("GetMajor", "MajorVersion"))
        local min = vstr(callOrField("GetMinor", "Minor") or callOrField("GetMinor", "MinorVersion"))
        if maj ~= nil and min ~= nil then
            return maj .. "." .. min
        end
        local ok, s = pcall(function()
            return uv.ToString and uv:ToString()
        end)
        if ok and s ~= nil then return Compat.ToStr(s) end
    end
    if type(GetEngineVersion) == "function" then
        local ok, v = pcall(GetEngineVersion)
        if ok and v ~= nil then return Compat.ToStr(v) end
    end
    if not reportedDegrades.engineVersion then
        reportedDegrades.engineVersion = true
        -- One-shot diagnostic: what does UnrealVersion actually expose?
        local desc = "type=" .. type(_G.UnrealVersion)
        if type(_G.UnrealVersion) == "table" then
            local keys = {}
            for k in pairs(_G.UnrealVersion) do
                if #keys < 10 then table.insert(keys, tostring(k)) end
            end
            table.sort(keys)
            desc = desc .. " keys={" .. table.concat(keys, ",") .. "}"
        end
        Compat.Log("engine version: UnrealVersion fields not found (" ..
            desc .. ", GetEngineVersion=" .. type(GetEngineVersion) .. ") — reporting unknown")
    end
    return "unknown"
end

-- Short engine key for stamping (e.g. "4.27").
function Compat.EngineKey()
    local v = Compat.EngineVersion()
    local maj, min = v:match("(%d+)%.(%d+)")
    if maj ~= nil then return maj .. "." .. min end
    return v
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Timers — self-rescheduling loops with generational stop.
-- main.lua bumps _G.GBMenuGen on every (re)load; loops created by an older
-- generation retire themselves on their next tick, so Ctrl+R hot reloads
-- never leave duplicate loops running.
-- ─────────────────────────────────────────────────────────────────────────────
function Compat.Loop(ms, fn)
    local loop = { alive = true }
    local myGen = _G.GBMenuGen or 0
    function loop:stop() loop.alive = false end
    local function step()
        if not loop.alive then return end
        if (_G.GBMenuGen or 0) ~= myGen then
            loop.alive = false
            return
        end
        local ok, err = pcall(fn)
        if not ok then
            -- SURVIVE transient errors (stale refs mid-map-change, nil
            -- frames): log each distinct error once, keep rescheduling, and
            -- only give up after a long error run. Old behaviour killed the
            -- loop on the first error — one bad frame and a cheat stayed
            -- dead until re-toggled.
            loop.errs = (loop.errs or 0) + 1
            loop.errSeen = loop.errSeen or {}
            local msg = tostring(err)
            if not loop.errSeen[msg] then
                loop.errSeen[msg] = true
                Compat.Log("[loop] " .. msg .. " (loop continues)")
            end
            if loop.errs >= 300 then
                Compat.Log("[loop] gave up after " .. loop.errs .. " errors")
                loop.alive = false
                return
            end
        end
        if loop.alive then
            ExecuteInGameThreadWithDelay(ms, step)
        end
    end
    ExecuteInGameThreadWithDelay(ms, step)
    return loop
end

function Compat.Delay(ms, fn)
    ExecuteInGameThreadWithDelay(ms, function()
        local ok, err = pcall(fn)
        if not ok then Compat.Log("[delay] " .. tostring(err)) end
    end)
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Misc helpers
-- ─────────────────────────────────────────────────────────────────────────────
function Compat.IsValid(obj)
    if obj == nil then return false end
    local ok, valid = pcall(function() return obj:IsValid() end)
    return ok and valid
end

function Compat.IsValidList(list)
    local out = {}
    for i = 1, #(list or {}) do
        if Compat.IsValid(list[i]) then table.insert(out, list[i]) end
    end
    return out
end

-- FVector helper: read location, add offset, write back. Returns ok.
function Compat.OffsetLocation(actor, dx, dy, dz)
    if actor == nil then return false end
    local ok, loc = pcall(function() return actor:K2_GetActorLocation() end)
    if not ok or loc == nil then
        ok, loc = pcall(function() return actor:GetActorLocation() end)
        if not ok or loc == nil then return false end
    end
    local wok = pcall(function()
        loc.X = loc.X + (dx or 0)
        loc.Y = loc.Y + (dy or 0)
        loc.Z = loc.Z + (dz or 0)
    end)
    if not wok then return false end
    local ok2 = pcall(function()
        actor:K2_SetActorLocation(loc, true, nil, false)
    end)
    if not ok2 then
        ok2 = pcall(function()
            actor:K2_SetActorLocation(loc, true, nil, true)
        end)
    end
    return ok2
end

-- Pretty-print an item asset name: BP_M4_A1 -> "M4 A1"
function Compat.PrettyItemName(name)
    if name == nil then return "?" end
    local s = tostring(name)
    s = s:gsub("^BP_", "")
    s = s:gsub("_", " ")
    -- Tighten common separators
    s = s:gsub("%s*%-%s*", "-")
    return s
end

return Compat