--[[
  features/loadout.lua — Loadout tab.

  Kit-file browser (every .kit the game ships), inventory equip/unequip,
  item spawn by catalog class, refill/drop actions. Catalog + classes come
  from catalog.lua (runtime discovery, so new patch items just appear).
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")
local Catalog = _G.GBMenuCatalog or require("catalog")

local M = {}

local catalogScanned = false

local function ensureCatalog()
    if catalogScanned then return end
    catalogScanned = true
    Compat.Status("scanning kits...")
    Catalog.ScanKits()
    local n = 0
    for _ in pairs(Catalog.Items()) do n = n + 1 end
    Compat.Status("catalog: " .. n .. " items")
end

-- Populate helpers — shared by the buttons and the background Tick below, so
-- the menu fills every dropdown itself and the buttons are just manual
-- refresh. invOptions returns nil while there is no character (main menu);
-- callers keep their placeholders in that case.
local function kitOptions()
    local opts = Catalog.KitFiles()
    if #opts == 0 then
        opts = { { label = "(no kits found)", value = "" } }
    end
    return opts
end

local function invOptions()
    local char = Compat.Char()
    if char == nil then return nil end
    local list = Compat.InvItems(char)
    local opts = {}
    for i = 1, #list do
        local it = list[i]
        local nm = Compat.Get(it, "ItemAssetName")
        if nm == nil then
            local okn, n = pcall(function() return it:GetName() end)
            nm = okn and n or ("item" .. i)
        end
        local slot = Compat.Get(it, "InventorySlot")
        table.insert(opts, {
            label = Compat.ToStr(nm) .. (slot and (" [" .. tostring(slot) .. "]") or ""),
            value = tostring(i),
        })
    end
    if #opts == 0 then
        table.insert(opts, { label = "(empty)", value = "" })
    end
    return opts
end

function M.Build(ModMenu)
    -- ── Kit files ───────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "L_Kits",
        title = "Kit files",
        tab = "Loadout",
        items = {
            {
                type = "dropdown",
                id = "kitFile",
                label = "Kit",
                searchable = true,
                placeholder = "Select kit...",
                maxVisible = 10,
                options = { "— scan first —" },
                onChange = function(v)
                    Config.Set("loadout", "kitFile", v)
                end,
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "scanKits", label = "Scan kits", variant = "secondary",
                      onClick = function()
                          ensureCatalog()
                          local opts = kitOptions()
                          ModMenu.SetOptions("L_Kits", "kitFile", opts,
                            Config.Get("loadout", "kitFile", nil))
                          Compat.Status("kit list refreshed")
                      end },
                    { type = "button", id = "applyKit", label = "Apply kit", variant = "primary",
                      onClick = function()
                          local sel = ModMenu.Get("L_Kits", "kitFile")
                          if sel == nil or sel == "" or sel == "— scan first —" then
                            Compat.Status("pick a kit first"); return
                          end
                          local lib = Compat.KitLib()
                          if lib == nil then Compat.Status("no kit library"); return end
                          local pc = Compat.PC()
                          if pc == nil then Compat.Status("no player controller"); return end
                          -- Try path conventions until LoadKitFile yields a JSON object.
                          local stem = sel:match("^(.+)%.kit$") or sel
                          local candidates = { sel, "GroundBranch/" .. sel, "/Game/GroundBranch/" .. sel,
                                                 "GroundBranch/Content/" .. sel }
                          local kitJson = nil
                          local kitErr = nil
                          for _, cand in ipairs(candidates) do
                            local ok, r1, r2 = pcall(function() return lib:LoadKitFile(cand) end)
                            if not ok and kitErr == nil then kitErr = r1 end
                            if ok then
                              -- LoadKitFile(Filename, OutKitJsonObj, ReturnValue):
                              -- UE4SS returns the return value + out-params in
                              -- binding order; pick whichever slot holds the JSON
                              -- object (table/userdata) and ignore booleans.
                              local pick = nil
                              if r1 ~= nil and type(r1) ~= "boolean" then pick = r1 end
                              if pick == nil and r2 ~= nil and type(r2) ~= "boolean" then pick = r2 end
                              if pick ~= nil then
                                kitJson = pick
                                break
                              end
                            end
                          end
                          local applied = Compat.Call(pc, "SetLoadout", stem, kitJson)
                          local how = "SetLoadout"
                          if not applied then
                            -- Fallback: GBCheatManager:SetKit(KitName) — plain
                            -- FString, no JSON. Compat.Cheat constructs a real
                            -- GBCheatManager when the PC only has the engine one.
                            local okk, how2 = Compat.Cheat("SetKit", stem)
                            applied = okk
                            how = "SetKit via " .. tostring(how2)
                          end
                          Compat.Status("apply '" .. stem .. "' via " .. how ..
                            " -> " .. tostring(applied) ..
                            (kitJson ~= nil and " (json)" or " (no json)") ..
                            (kitErr ~= nil and (" loadkit err: " .. tostring(kitErr)) or ""))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "reapply", label = "Reapply loadout",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "ServerReapplyCharLoadout")
                      end },
                    { type = "button", id = "reinit", label = "Reinit loadouts",
                      onClick = function()
                          local pc = Compat.PC()
                          if pc == nil then return end
                          Compat.Call(pc, "ReInitLoadouts")
                      end },
                },
            },
        },
    })

    -- ── Inventory ───────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "L_Inv",
        title = "Inventory",
        tab = "Loadout",
        items = {
            {
                type = "dropdown",
                id = "invItem",
                label = "Item",
                searchable = true,
                placeholder = "Select item...",
                maxVisible = 10,
                options = { "— refresh —" },
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "invRefresh", label = "Refresh", variant = "secondary",
                      onClick = function()
                          local opts = invOptions()
                          if opts == nil then Compat.Status("no character"); return end
                          ModMenu.SetOptions("L_Inv", "invItem", opts, nil)
                          Compat.Status("inventory refreshed")
                      end },
                    { type = "button", id = "invEquipR", label = "Equip R", variant = "primary",
                      onClick = function() M.EquipSelected("right", ModMenu) end },
                    { type = "button", id = "invEquipL", label = "Equip L",
                      onClick = function() M.EquipSelected("left", ModMenu) end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "invDrop", label = "Drop selected", variant = "danger",
                      onClick = function()
                          local char = Compat.Char()
                          if char == nil then return end
                          local list = Compat.InvItems(char)
                          local sel = ModMenu.Get("L_Inv", "invItem")
                          local idx = tonumber(sel)
                          if idx == nil or idx < 1 or idx > #list then
                            Compat.Status("pick an item first"); return
                          end
                          local it = list[idx]
                          local ok = Compat.Call(it, "DoDropFrom",
                            it:K2_GetActorLocation(), it:K2_GetActorRotation(),
                            nil, nil, nil)
                          Compat.Status("drop -> " .. tostring(ok))
                      end },
                    { type = "button", id = "invRefill", label = "Refill selected",
                      onClick = function()
                          local char = Compat.Char()
                          if char == nil then return end
                          local list = Compat.InvItems(char)
                          local idx = tonumber(ModMenu.Get("L_Inv", "invItem"))
                          if idx == nil or idx < 1 or idx > #list then return end
                          local ok = Compat.Call(list[idx], "Refill")
                          Compat.Status("refill -> " .. tostring(ok))
                      end },
                },
            },
        },
    })

    -- ── Spawn from catalog ─────────────────────────────────────────────────
    ModMenu.Register({
        id = "L_Spawn",
        title = "Spawn item",
        tab = "Loadout",
        collapsible = true,
        items = {
            {
                type = "dropdown",
                id = "cat",
                label = "Category",
                -- Categories come from catalog.ORDER (runtime discovery: a
                -- patch adding a bucket shows up here automatically).
                options = (function()
                    local list = { "All" }
                    local ok, _, order = pcall(function() return Catalog.Categories() end)
                    if ok and type(order) == "table" then
                        for _, c in ipairs(order) do table.insert(list, c) end
                    else
                        for _, c in ipairs({ "Weapon", "Clothing", "Ammo", "Magazine",
                            "Grenade", "Optic", "NVG", "Attachment", "Gear", "Other" }) do
                            table.insert(list, c)
                        end
                    end
                    return list
                end)(),
                default = "Weapon",
                onChange = function(v) M.FillCatalog(ModMenu, v) end,
            },
            {
                type = "dropdown",
                id = "spawnItem",
                label = "Item",
                searchable = true,
                placeholder = "Select item...",
                maxVisible = 12,
                options = { "— scan first —" },
            },
            {
                type = "row",
                items = {
                    { type = "button", id = "spawnScan", label = "Scan catalog", variant = "secondary",
                      onClick = function()
                          ensureCatalog()
                          Catalog.ScanClasses()
                          M.FillCatalog(ModMenu, ModMenu.Get("L_Spawn", "cat") or "Weapon")
                      end },
                    { type = "button", id = "spawnGo", label = "Spawn", variant = "primary",
                      onClick = function()
                          local sel = ModMenu.Get("L_Spawn", "spawnItem")
                          if sel == nil or sel == "" then Compat.Status("pick an item"); return end
                          local char = Compat.Char()
                          if char == nil then Compat.Status("no character"); return end
                          local cls = Catalog.ClassFor(sel)
                          if cls == nil then
                            Compat.Status("class not found for " .. sel .. " (try Scan catalog)")
                            return
                          end
                          -- SpawnInvItem(InvItemClass, InvItemOwner) -> item
                          -- is a GBInvItem function — call it on the CDO
                          -- (the character itself doesn't carry the method).
                          local cdo = Compat.CDO("GBInvItem")
                          if cdo == nil then Compat.Status("no GBInvItem CDO"); return end
                          local ok, item = Compat.Call(cdo, "SpawnInvItem", cls, char)
                          item = Compat.Unwrap(item)
                          if ok and item ~= nil then
                            Compat.Status("spawned " .. sel)
                            -- Auto-equip firearms.
                            if Compat.IsA(item, Compat.Class("GBFirearm")) then
                              M.TryEquip(item, "right", char)
                            end
                          else
                            Compat.Status("spawn failed: " .. tostring(item))
                          end
                      end },
                },
            },
        },
    })
end

-- ── helpers ──────────────────────────────────────────────────────────────────

function M.FillCatalog(ModMenu, cat)
    Config.Set("loadout", "cat", cat)
    ensureCatalog()
    local opts
    if cat == "All" then
        opts = Catalog.AllOptions()
    else
        opts = Catalog.OptionsFor(cat)
    end
    if #opts == 0 then
        opts = { { label = "(empty)", value = "" } }
    end
    ModMenu.SetOptions("L_Spawn", "spawnItem", opts, nil)
end

-- ── Background populate ─────────────────────────────────────────────────────
-- Called by main.lua's 1s refresh loop while the menu is open. Fills the kit
-- dropdown and the spawn catalog immediately (disk data — works even at the
-- main menu), and refreshes the inventory dropdown whenever the game-state
-- token changes (character spawned, weapon equipped/unequipped, ...). The
-- player never has to press a scan button; the buttons above remain as a
-- manual refresh.
local kitsFilled = false
local spawnFilled = false
local lastTok = nil

function M.Tick(ModMenu)
    if not kitsFilled then
        kitsFilled = true
        ModMenu.SetOptions("L_Kits", "kitFile", kitOptions(),
            Config.Get("loadout", "kitFile", nil))
    end
    if not spawnFilled then
        spawnFilled = true
        local cat = Config.Get("loadout", "cat", nil)
        M.FillCatalog(ModMenu, (cat ~= nil and cat) or "Weapon")
    end
    local tok = Compat.StateToken()
    if tok ~= lastTok then
        lastTok = tok
        if tok ~= "nochar" then
            local opts = invOptions()
            if opts ~= nil then
                ModMenu.SetOptions("L_Inv", "invItem", opts, nil)
            end
        end
    end
end

function M.TryEquip(item, hand, char)
    if char == nil then char = Compat.Char() end
    if char == nil or item == nil then return false end
    local ok = Compat.CallTry(char, "SetEquipped", {
        { hand == "right" and "RightHand" or "LeftHand", item, nil },
        { hand == "right" and 1 or 0, item, nil },
        { hand == "right" and "Right" or "Left", item, nil },
    })
    return ok
end

function M.EquipSelected(hand, ModMenu)
    local char = Compat.Char()
    if char == nil then Compat.Status("no character"); return end
    local list = Compat.InvItems(char)
    local idx = tonumber(ModMenu.Get("L_Inv", "invItem"))
    if idx == nil or idx < 1 or idx > #list then
        Compat.Status("pick an item first"); return
    end
    local it = list[idx]
    local ok = M.TryEquip(it, hand, char)
    Compat.Status("equip " .. hand .. " -> " .. tostring(ok))
end

return M