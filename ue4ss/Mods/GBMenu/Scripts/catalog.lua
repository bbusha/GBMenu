--[[
  catalog.lua — item catalog + BP class resolution.

  Two discovery passes, both cached to disk and keyed by game version:
    1. Kit scan   — regex all loose .kit files for "Item":"BP_*" names,
                    bucket them into categories (weapons / ammo / optics /
                    grenades / gear ...). New patch weapons appear automatically.
    2. Class scan — ForEachUObject duck-type pass mapping BP short names to
                    their generated UClass (needed for SpawnInvItem etc.).
                    Falls back to GetFullName path matching.

  Everything degrades gracefully: missing categories just yield empty lists.
]]

local Compat = require("compat")

local M = {}

-- Game root: prefer a user override (Config), then walk up from the io.popen
-- cwd (the exe's Win64 dir) until a directory containing GroundBranch/Content
-- shows up, then a known-good default. Keeps the catalog working if the game
-- folder is moved, renamed, or the cwd convention changes with an update.
local function dirExists(path)
    local h = io.popen('if exist "' .. path .. '" (echo Y) else (echo N) 2>nul')
    if h == nil then return false end
    local r = h:read("*l")
    h:close()
    return r == "Y"
end

local function detectGameRoot()
    local override = nil
    pcall(function()
        local Cfg = _G.GBMenuConfig
        if Cfg ~= nil then override = Cfg.Get("catalog", "root", nil) end
    end)
    if override ~= nil and override ~= "" then
        override = tostring(override):gsub("\\", "/")
        if override:sub(-1) ~= "/" then override = override .. "/" end
        return override
    end
    local h = io.popen("cd")
    if h ~= nil then
        local line = h:read("*l")
        h:close()
        if line ~= nil and line ~= "" then
            local dir = line:gsub("\\", "/"):gsub("/$", "")
            for _ = 1, 5 do
                if dirExists(dir .. "/GroundBranch/Content") then
                    return dir .. "/"
                end
                local parent = dir:match("^(.*)/[^/]+$")
                if parent == nil or parent == "" or parent == dir then break end
                dir = parent
            end
        end
    end
    return "C:/Games/GROUND.BRANCH.v1.1.0/"
end

local function detectKitRoot(gameRoot)
    local candidates = {
        gameRoot .. "GroundBranch/Content/GroundBranch/",
        gameRoot .. "Content/GroundBranch/",
        gameRoot .. "GroundBranch/Content/",
    }
    for _, c in ipairs(candidates) do
        if dirExists(c) then return c end
    end
    return candidates[1]
end

local GAME_ROOT = detectGameRoot()
local KIT_ROOT = detectKitRoot(GAME_ROOT)
local CACHE_FILE = "GBMenu_catalog_cache.txt"

-- cmd's dir/if-exist want backslash paths (forward slashes silently match
-- nothing under /s). Normalize once, here.
local function toCmdPath(p)
    return (tostring(p):gsub("/", "\\"))
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Kit scan (names only)
-- ─────────────────────────────────────────────────────────────────────────────
local items = {}          -- shortName -> true
local categories = {}     -- shortName -> category string
local kitsScanned = false

-- Bucket rules, first match wins. Lua patterns have no alternation operator,
-- so each rule carries plain-string lists instead:
--   pat = optional Lua pattern, pre = anchored prefix list,
--   has = substring list (matched case-insensitively vs the lowercased name).
local RULES = {
    { cat = "Magazine", has = { "magazine", "mag_" } },
    { cat = "Ammo",     has = { "fmj", "acp" }, pat = "^BP_%d+%d*x%d*mm" },
    { cat = "Grenade",
      pre = { "BP_M67", "BP_MK13", "BP_M83", "BP_IRStrobe", "BP_An_M84", "BP_M18", "BP_RG" },
      has = { "breachingcharge", "irstrobe" } },
    { cat = "Optic",
      pre = { "BP_EOTech", "BP_PSO", "BP_Vortex", "BP_Aimpoint", "BP_Specter", "BP_TRIJICON",
              "BP_ELCHAN", "BP_ACOG", "BP_Coyo", "BP_Deltapoint", "BP_T1", "BP_MRO", "BP_3x",
              "BP_OKP7", "BP_MicroT2", "BP_EXP3" },
      has = { "scope", "holo", "rmr", "optic", "trijicon", "docter", "binoculars", "micro",
              "reddot" } },
    { cat = "NVG", has = { "nvg" } },
    { cat = "Attachment",
      pre = { "BP_Magpul", "BP_RAIL", "BP_RailCover", "BP_Surefire", "BP_AN_PEQ",
              "BP_Counterweight", "BP_Suppressor", "BP_Muzzle", "BP_Grip", "BP_Bipod",
              "BP_Laser", "BP_PEQ", "BP_Brake", "BP_Flash", "BP_KAG", "BP_DBAL",
              "BP_TacLight", "BP_Zenitco", "BP_FUG" },
      has = { "grip", "rail", "light", "compensator", "hider", "suppressor", "muzzle",
              "brake", "flash", "dbal", "kag", "1913", "riser" } },
    { cat = "Gear",
      pre = { "BP_Pouch", "BP_Holster", "BP_Ammo", "BP_Plate", "BP_Carrier", "BP_Vest",
              "BP_Rig", "BP_Backpack", "BP_Radio", "BP_ComTac", "BP_Watch", "BP_Patch",
              "BP_Knife", "BP_Canteen", "BP_Bandolier", "BP_Med", "BP_IFAK",
              "BP_Battlebelt", "BP_LBV" },
      has = { "pouch", "holster", "vest", "rig", "plate", "armour", "armor", "harness",
              "lbv", "lbc", "watch", "pack", "pockets", "bracelet", "bags", "equipment",
              "battlebelt", "chestrig" } },
    { cat = "Weapon",
      pre = { "BP_M1", "BP_M4", "BP_M16", "BP_M500", "BP_AK", "BP_G3", "BP_FAL", "BP_FN",
              "BP_MP5", "BP_MP7", "BP_MP9", "BP_UMP", "BP_MK46", "BP_Mk46", "BP_Mk12",
              "BP_Mk18", "BP_Mk25", "BP_M1014", "BP_Mossberg", "BP_M1911", "BP_M17",
              "BP_G19", "BP_SVD", "BP_RPK", "BP_PKM", "BP_M14", "BP_M24", "BP_M110",
              "BP_SCAR", "BP_HK416", "BP_416", "BP_MCX", "BP_LVAW", "BP_Galil", "BP_AUG",
              "BP_ASM", "BP_AS_", "BP_F88", "BP_Henry", "BP_Winchester", "BP_Remington",
              "BP_Beretta", "BP_Sig", "BP_P320", "BP_P80", "BP_M9", "BP_Glock", "BP_Kard",
              "BP_Type", "BP_QBZ", "BP_Vz", "BP_SKS", "BP_M1Garand", "BP_Mini14",
              "BP_Moskito" } },
}

-- Worn/face gear — checked after the rules above (anything matched here is
-- clothing). "sirt" = the game's own typo for Shirt; keep it.
local CLOTHES = { "head", "torso", "pants", "shirt", "sirt", "tshirt", "tanktop", "jersey",
    "gloves", "boots", "mask", "balaclava", "helmet", "jacket", "coat", "trousers",
    "jeans", "sneakers", "shoes", "belt", "hoodie", "sweater", "cardigan", "chinos",
    "sweatpants", "shorts", "chicom", "scarf", "beret", "bandana", "keffiyeh",
    "shemagh", "beard", "hair", "glasses", "sunglasses", "goggles", "eyeshield",
    "hat", "cap", "mitch2000", "arm", "body", "hands", "sleeve" }

local function bucketOf(name)
    local lower = name:lower()
    for _, rule in ipairs(RULES) do
        if rule.pat and name:find(rule.pat) then return rule.cat end
        if rule.pre then
            for _, p in ipairs(rule.pre) do
                if name:sub(1, #p) == p then return rule.cat end
            end
        end
        if rule.has then
            for _, s in ipairs(rule.has) do
                if lower:find(s, 1, true) then return rule.cat end
            end
        end
    end
    for _, s in ipairs(CLOTHES) do
        if lower:find(s, 1, true) then return "Clothing" end
    end
    return "Other"
end

local ORDER = { "Weapon", "Clothing", "Ammo", "Magazine", "Grenade", "Optic", "NVG",
                "Attachment", "Gear", "Other" }

function M.ScanKits(force)
    if kitsScanned and not force then return items, categories end
    items = {}
    categories = {}
    local function scanDir(dir)
        local ok, iter = pcall(function()
            return io.popen('dir /b /s "' .. toCmdPath(dir) .. '*.kit" 2>nul')
        end)
        if not ok or iter == nil then
            Compat.Log("[scan] popen failed for " .. dir)
            return
        end
        local nFiles, nOpened, nMatched = 0, 0, 0
        for line in iter:lines() do
            nFiles = nFiles + 1
            local f = io.open(line, "r")
            if f ~= nil then
                nOpened = nOpened + 1
                local content = f:read("*a")
                f:close()
                -- NOTE: Lua's %w is [A-Za-z0-9] — NO underscore (unlike
                -- POSIX \w). Item names like BP_MENA_Head_02_A need [%w_].
                -- Matches ANY "Key": "BP_..." pair — kit items live under
                -- "Item", ammo under "Bullet" (future keys come for free).
                for name in content:gmatch('"%w+"%s*:%s*"(BP_[%w_]+)"') do
                    nMatched = nMatched + 1
                    if items[name] == nil then
                        items[name] = true
                        categories[name] = bucketOf(name)
                    end
                end
            end
        end
        iter:close()
        Compat.Log(string.format("[scan] %s -> %d files, %d opened, %d item refs",
            dir, nFiles, nOpened, nMatched))
    end
    -- /s is recursive: KIT_ROOT already covers DefaultLoadouts + ModKit
    -- and any other kit subdir a future patch adds.
    scanDir(KIT_ROOT)
    kitsScanned = true
    scanKey = Compat.GameVersionKey()
    return items, categories
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Class resolution (short name -> UClass)
-- ─────────────────────────────────────────────────────────────────────────────
local classMap = {}       -- BP_M4_A1 -> UClass
local classPathMap = {}   -- BP_M4_A1 -> "/Game/.../BP_M4_A1.BP_M4_A1_C"
local classScanned = false

local function tryClass(obj)
    if obj == nil then return nil end
    local ok, cls = pcall(function() return obj:GetClass() end)
    if not ok or cls == nil then return nil end
    -- UE4SS hands back FName/FString as userdata — coerce via ToStr before
    -- any string matching (GetName may be userdata OR string by build).
    local ok2, nm = pcall(function() return cls:GetName() end)
    local name = (ok2 and nm ~= nil) and Compat.ToStr(nm) or nil
    if name == nil or name == "?" then
        -- Fallback: derive the name from the full-path tail
        -- ("/Game/.../BP_M4_A1.BP_M4_A1_C" -> "BP_M4_A1_C").
        local okf, full = pcall(function() return cls:GetFullName() end)
        if okf and full ~= nil then
            local tail = Compat.ToStr(full):match("%.([%w_]+)$")
            if tail ~= nil then name = tail end
        end
    end
    if name ~= nil and name ~= "?" then
        -- UE4SS UClass names carry no "_C" suffix (that only appears in
        -- GetFullName's path); accept both conventions.
        local short = name:match("^(.*)_C$") or name
        if short:find("^BP_") then
            -- Remember the full path so ClassFor can lazily re-resolve a
            -- class whose cached object went away (StaticFindObject path).
            local okf2, full2 = pcall(function() return cls:GetFullName() end)
            if okf2 and full2 ~= nil then
                classPathMap[short] = Compat.ToStr(full2)
            end
            if classMap[short] == nil then
                classMap[short] = cls
            end
        end
    end
    return cls
end

function M.ScanClasses(force)
    if classScanned and not force then return classMap end
    if type(ForEachUObject) ~= "function" then
        Compat.Degraded("ForEachUObject (class scan)")
        return classMap
    end
    classScanned = true
    classMap = {}
    local seen = 0
    pcall(function()
        ForEachUObject(function(obj)
            seen = seen + 1
            if seen % 20000 == 0 then
                -- heartbeat so a slow scan is visible in the log
                Compat.Log("class scan: " .. seen .. " objects...")
            end
            tryClass(obj)
        end)
    end)
    scanKey = Compat.GameVersionKey()
    Compat.Log("class scan done: " .. seen .. " objects, " ..
        (function() local n = 0 for _ in pairs(classMap) do n = n + 1 end return n end)() .. " BP classes")
    return classMap
end

function M.ClassFor(name)
    if name == nil then return nil end
    if classMap[name] ~= nil then return classMap[name] end
    -- Lazy rescan if we have a path cached but lost the object.
    if classPathMap[name] ~= nil then
        local ok, cls = pcall(StaticFindObject, classPathMap[name])
        if ok and cls ~= nil then
            classMap[name] = cls
            return cls
        end
    end
    return nil
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Public API
-- ─────────────────────────────────────────────────────────────────────────────
function M.Items()
    return items
end

function M.Categories()
    return categories, ORDER
end

function M.NamesInCategory(cat)
    local out = {}
    for name in pairs(items) do
        if categories[name] == cat then table.insert(out, name) end
    end
    table.sort(out, function(a, b) return Compat.PrettyItemName(a) < Compat.PrettyItemName(b) end)
    return out
end

function M.AllNames()
    local out = {}
    for name in pairs(items) do table.insert(out, name) end
    table.sort(out, function(a, b) return Compat.PrettyItemName(a) < Compat.PrettyItemName(b) end)
    return out
end

-- Dropdown options for a category: { {label=pretty, value=name}, ... }
function M.OptionsFor(cat)
    local out = {}
    for _, name in ipairs(M.NamesInCategory(cat)) do
        table.insert(out, { label = Compat.PrettyItemName(name), value = name })
    end
    return out
end

function M.AllOptions()
    local out = {}
    for _, name in ipairs(M.AllNames()) do
        table.insert(out, { label = Compat.PrettyItemName(name), value = name })
    end
    return out
end

-- Kit files on disk (for the loadout tab): { {label, value=relpath}, ... }
function M.KitFiles()
    local out = {}
    local function scanDir(dir)
        local h = io.popen('dir /b /s "' .. toCmdPath(dir) .. '*.kit" 2>nul')
        if h == nil then return end
        for line in h:lines() do
            line = line:gsub("\\", "/")
            -- Relative to the last GroundBranch/ segment = the convention
            -- LoadKitFile expects (Content/GroundBranch-relative).
            local rel = line:gsub("^.*/GroundBranch/", "")
            table.insert(out, { label = rel, value = rel })
        end
        h:close()
    end
    scanDir(KIT_ROOT)
    table.sort(out, function(a, b) return a.label < b.label end)
    return out
end

-- ─────────────────────────────────────────────────────────────────────────────
-- Version-keyed cache — the catalog re-scans automatically when the game
-- build changes (new patch weapons show up without any mod edit).
-- ─────────────────────────────────────────────────────────────────────────────
local scanKey = nil

function M.ScanKey()
    return scanKey
end

function M.GameRoot()
    return GAME_ROOT
end

function M.IsStale()
    return scanKey ~= nil and scanKey ~= Compat.GameVersionKey()
end

function M.Invalidate()
    items = {}
    categories = {}
    classMap = {}
    classPathMap = {}
    classScanned = false
    kitsScanned = false
    scanKey = nil
end

return M