--[[
  features/visuals.lua — Visuals tab.

  Live GBPlayerSettings tuning: image quality (DLSS/Reflex/AA/sharpen/
  colour-blind), HUD elements, input feel, optics, audio. Every change calls
  ApplySettings() so the game picks it up immediately.
]]

local Compat = _G.GBMenuCompat or require("compat")
local Config = _G.GBMenuConfig or require("config")

local M = {}

local function ps()
    return Compat.PlayerSettings()
end

local function applyAndSettings()
    local p = ps()
    if p ~= nil then
        Compat.Call(p, "ApplySettings")
        Compat.Call(p, "ApplyNVIDIASettings")
    end
end

function M.Build(ModMenu)
    -- ── Image quality ──────────────────────────────────────────────────────
    ModMenu.Register({
        id = "V_Image",
        title = "Image quality",
        tab = "Visuals",
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "sharpen", label = "Sharpen %", default = 50,
                      min = 0, max = 100, integer = true, labelWidth = 60 },
                    { type = "button", id = "sharpenSet", label = "Set", variant = "primary",
                      onClick = function()
                          local p = ps()
                          if p == nil then Compat.Status("no player settings"); return end
                          Compat.Set(p, "PPSharpenPercentage", ModMenu.Get("V_Image", "sharpen"))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "dlssMode", label = "DLSS mode", default = 0,
                      min = 0, max = 6, integer = true, labelWidth = 64 },
                    { type = "button", id = "dlssSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "DLSS_Mode", math.floor(ModMenu.Get("V_Image", "dlssMode") or 0))
                          applyAndSettings()
                      end },
                    { type = "button", id = "dlssInfo", label = "Read",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Status("DLSS mode " .. tostring(Compat.Get(p, "DLSS_Mode")) ..
                            " sharp " .. tostring(Compat.Get(p, "DLSS_Sharpness")))
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "dlssSharp", label = "DLSS sharp", default = 0.5,
                      min = 0, max = 1, labelWidth = 64 },
                    { type = "button", id = "dlssSharpSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "DLSS_Sharpness", ModMenu.Get("V_Image", "dlssSharp"))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "aaMethod", label = "AA method", default = 0,
                      min = 0, max = 4, integer = true, labelWidth = 64 },
                    { type = "button", id = "aaSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "AntiAliasingMethod", math.floor(ModMenu.Get("V_Image", "aaMethod") or 0))
                          applyAndSettings()
                      end },
                },
            },
            { type = "separator" },
            {
                type = "dropdown",
                id = "cbFilter",
                label = "Colour blind",
                options = { "None", "Protanopia", "Deuteranopia", "Tritanopia" },
                default = "None",
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "cbAmount", label = "Amount", default = 1,
                      min = 0, max = 1, labelWidth = 52 },
                    { type = "button", id = "cbSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          local f = ModMenu.Get("V_Image", "cbFilter") or "None"
                          local name = (f == "None") and "" or f
                          Compat.Set(p, "ColourBlindFilterName", name)
                          Compat.Set(p, "ColourBlindFilterAmount", ModMenu.Get("V_Image", "cbAmount"))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "reflex", label = "Reflex mode", default = 0,
                      min = 0, max = 3, integer = true, labelWidth = 68 },
                    { type = "button", id = "reflexSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "Reflex_ReflexMode", math.floor(ModMenu.Get("V_Image", "reflex") or 0))
                          applyAndSettings()
                      end },
                },
            },
        },
    })

    -- ── HUD ────────────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "V_Hud",
        title = "HUD & info",
        tab = "Visuals",
        collapsible = true,
        items = {
            {
                type = "checkbox",
                id = "showFps",
                label = "Show FPS counter",
                default = false,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bShowFPS", on)
                    applyAndSettings()
                end,
            },
            {
                type = "checkbox",
                id = "showNetInfo",
                label = "Show net info",
                default = false,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bShowNetInfo", on)
                    applyAndSettings()
                end,
            },
            {
                type = "checkbox",
                id = "nameTags",
                label = "Friendly name tags",
                default = true,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bShowFriendlyNameTags", on)
                    applyAndSettings()
                end,
            },
            {
                type = "checkbox",
                id = "showArmour",
                label = "Show armour indicator",
                default = true,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bShowArmour", on)
                    applyAndSettings()
                end,
            },
            {
                type = "checkbox",
                id = "showHints",
                label = "Hints",
                default = true,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bEnableHints", on)
                    applyAndSettings()
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "chatMax", label = "Chat max", default = 10,
                      min = 1, max = 50, integer = true, labelWidth = 56 },
                    { type = "button", id = "chatSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "MaxChatMessages", math.floor(ModMenu.Get("V_Hud", "chatMax") or 10))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "chatTime", label = "Chat secs", default = 8,
                      min = 1, max = 60, integer = true, labelWidth = 60 },
                    { type = "button", id = "chatTimeSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "ChatDisplayTime", ModMenu.Get("V_Hud", "chatTime"))
                          applyAndSettings()
                      end },
                },
            },
        },
    })

    -- ── Input feel ─────────────────────────────────────────────────────────
    ModMenu.Register({
        id = "V_Input",
        title = "Input feel",
        tab = "Visuals",
        collapsible = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "sens", label = "Sensitivity", default = 1,
                      min = 0.1, max = 5, labelWidth = 68 },
                    { type = "button", id = "sensSet", label = "Set", variant = "primary",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "MouseSensitivity", ModMenu.Get("V_Input", "sens"))
                          applyAndSettings()
                          local pc = Compat.PC()
                          if pc ~= nil then
                            Compat.Call(pc, "SetTargetInputSensitivityScale",
                              ModMenu.Get("V_Input", "sens"))
                          end
                      end },
                },
            },
            {
                type = "checkbox",
                id = "invertMouse",
                label = "Invert mouse Y",
                default = false,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bInvertMouse", on)
                    applyAndSettings()
                end,
            },
            {
                type = "checkbox",
                id = "alwaysRun",
                label = "Always run",
                default = false,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bAlwaysRun", on)
                    applyAndSettings()
                end,
            },
            {
                type = "checkbox",
                id = "toggleRun",
                label = "Toggle run (instead of hold)",
                default = false,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bToggleRun", on)
                    applyAndSettings()
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "crouchType", label = "Crouch type", default = 0,
                      min = 0, max = 3, integer = true, labelWidth = 68 },
                    { type = "button", id = "crouchSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "CrouchType", math.floor(ModMenu.Get("V_Input", "crouchType") or 0))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "textinput", id = "fireMode", label = "Default fire", default = "",
                      placeholder = "e.g. Auto", labelWidth = 72 },
                    { type = "button", id = "fireModeSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          local s = ModMenu.Get("V_Input", "fireMode")
                          if s == nil or s == "" then return end
                          Compat.Set(p, "DefaultFiringMode", s)
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "checkbox",
                id = "momentaryAim",
                label = "Momentary aim",
                default = false,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bMomentaryAim", on)
                    applyAndSettings()
                end,
            },
            {
                type = "checkbox",
                id = "manualBolt",
                label = "Manual bolt action",
                default = false,
                onChange = function(on)
                    local p = ps()
                    if p == nil then return end
                    Compat.Set(p, "bManualBoltAction", on)
                    applyAndSettings()
                end,
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "freelook", label = "Freelook sens", default = 1,
                      min = 0.1, max = 5, labelWidth = 72 },
                    { type = "button", id = "freelookSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "FreeLookSensitivityScale", ModMenu.Get("V_Input", "freelook"))
                          applyAndSettings()
                      end },
                },
            },
        },
    })

    -- ── Optics & audio ─────────────────────────────────────────────────────
    ModMenu.Register({
        id = "V_Optics",
        title = "Optics & audio",
        tab = "Visuals",
        collapsible = true,
        collapsed = true,
        items = {
            {
                type = "row",
                items = {
                    { type = "number", id = "nvgExtent", label = "NVG extent", default = 1,
                      min = 0.5, max = 2, labelWidth = 64 },
                    { type = "button", id = "nvgSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "NVGVerticalScreenExtent", ModMenu.Get("V_Optics", "nvgExtent"))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "pipScope", label = "PIP scope res", default = 1,
                      min = 0.25, max = 2, labelWidth = 72 },
                    { type = "button", id = "pipSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "PIPScopeResolutionScale", ModMenu.Get("V_Optics", "pipScope"))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "optic3d", label = "3D optic %", default = 1,
                      min = 0.1, max = 1.5, labelWidth = 64 },
                    { type = "button", id = "optic3dSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "ScreenPercentageWith3dOptic", ModMenu.Get("V_Optics", "optic3d"))
                          applyAndSettings()
                      end },
                },
            },
            {
                type = "row",
                items = {
                    { type = "number", id = "audioMix", label = "Audio mix cfg", default = 0,
                      min = 0, max = 4, integer = true, labelWidth = 72 },
                    { type = "button", id = "audioMixSet", label = "Set",
                      onClick = function()
                          local p = ps()
                          if p == nil then return end
                          Compat.Set(p, "AudioMixConfig", math.floor(ModMenu.Get("V_Optics", "audioMix") or 0))
                          applyAndSettings()
                      end },
                },
            },
        },
    })
end

return M