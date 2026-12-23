-- Unified Item Customization Panel
-- Handles both accessories and playermodels with type detection
-- Uses in-world dummy preview for both types

local PANEL = {}

-- The skin and bodygroup pickers are the same control as the shop's category strip: a row
-- of buttons, one of which is selected. All three now paint through PS.Theme.PaintSelectable
-- (ledger/client/ui/cl_theme_paint.lua), which is also what the theme editor's mockup calls - so the
-- preview cannot drift from the real thing.

-- Global table to store pending saved data that arrives before panel is created
PS_PendingCustomizationData = PS_PendingCustomizationData or {}

-- ============================================================================
-- PREVIEW OVERRIDE
-- ============================================================================
--
-- Previewing a playermodel's skin and bodygroups is client-only: the server hears nothing until
-- Apply. But skin and bodygroups are networked on the player entity, so a client-side SetSkin or
-- SetBodygroup is overwritten by the server's values on the next update, and the preview never
-- stayed on screen. It only appeared after Apply, once the server had the new values.
--
-- So the values the player has actually changed are set again on the local player right before
-- it is drawn, every frame while there are any. Only those: values the panel merely loaded are
-- the server's own and need nothing.
--
-- The hook exists only while there is something to apply, so it costs nothing the rest of the
-- time, and it only ever touches the local player.
local previewOverride = nil   -- { skin = n or nil, bodygroups = { [id] = value } }

local function ApplyPreviewOverride(ply)
    if ply ~= LocalPlayer() or not previewOverride then return end
    if previewOverride.skin then ply:SetSkin(previewOverride.skin) end
    for id, val in pairs(previewOverride.bodygroups) do ply:SetBodygroup(id, val) end
end

local function SetPreviewOverride(kind, id, val)
    if not previewOverride then
        previewOverride = { bodygroups = {} }
        hook.Add("PrePlayerDraw", "PS_CustomizationPreviewOverride", ApplyPreviewOverride)
    end
    timer.Remove("PS_CustomizationPreviewOverride")

    if kind == "skin" then
        previewOverride.skin = val
    else
        previewOverride.bodygroups[id] = val
    end
end

-- Drops the override. After Apply it is held a moment longer (keepFor seconds), so the player
-- does not flash back to the old look in the gap before the server's new values arrive.
local function ClearPreviewOverride(keepFor)
    local function Clear()
        previewOverride = nil
        hook.Remove("PrePlayerDraw", "PS_CustomizationPreviewOverride")
    end

    if keepFor and keepFor > 0 and previewOverride then
        timer.Create("PS_CustomizationPreviewOverride", keepFor, 1, Clear)
    else
        timer.Remove("PS_CustomizationPreviewOverride")
        Clear()
    end
end

-- The panel is split across files (refactor stage 6); the parts included above vgui.Register
-- below add their methods to this same table, and two of them use the preview override.
PS._internal = PS._internal or {}
PS._internal.CustomizationPanel = PANEL
PS._internal.SetPreviewOverride = SetPreviewOverride
PS._internal.ClearPreviewOverride = ClearPreviewOverride

-- ============================================================================
-- HELPER FUNCTIONS
-- ============================================================================

-- Get current slider values based on item type
function PANEL:GetSliderValues()
    if self.itemType == "accessory" then
        -- Accessories: position/scale/rotation data
        local result = {
            scale = math.Clamp(self.scaleSlider and self.scaleSlider:GetValue() or 1, 0.1, 2),
            offset = {
                math.Clamp(self.offsetXSlider and self.offsetXSlider:GetValue() or 0, -30, 30),
                math.Clamp(self.offsetYSlider and self.offsetYSlider:GetValue() or 0, -30, 30),
                math.Clamp(self.offsetZSlider and self.offsetZSlider:GetValue() or 0, -30, 30)
            },
            ang = {
                math.Clamp(self.pitchSlider and self.pitchSlider:GetValue() or 0, -180, 180),
                math.Clamp(self.yawSlider and self.yawSlider:GetValue() or 0, -180, 180),
                math.Clamp(self.rollSlider and self.rollSlider:GetValue() or 0, -180, 180)
            }
        }

        -- Add color if color mixer exists
        if self.accessoryColorMixer then
            local col = self.accessoryColorMixer:GetColor()
            result.color = {r = col.r, g = col.g, b = col.b, a = col.a}
        end

        return result
    elseif self.itemType == "playermodel" then
        -- Playermodels: bodygroup/skin/color data
        local mods = {
            skin = self._skinValue or 0,
            bodygroups = {},
            playercolor = nil
        }
        
        if self._bodygroupValues then
            for bgID, value in pairs(self._bodygroupValues) do
                mods.bodygroups[bgID] = value
            end
        end
        
        if self.colorMixer then
            local col = self.colorMixer:GetColor()
            mods.playercolor = {col.r, col.g, col.b}
            
            if PS and PS.Config and PS.Config.Debug then
                print(string.format("[PS PANEL] Playercolor from mixer: R=%d G=%d B=%d", col.r, col.g, col.b))
            end
        end
        
        return mods
    elseif self.itemType == "trail" then
        -- Trails: just color data
        local result = {}
        if self.trailColorMixer then
            local col = self.trailColorMixer:GetColor()
            result.color = {r = col.r, g = col.g, b = col.b, a = col.a}
        end
        return result
    end
    
    return {}
end

-- ============================================================================
-- INITIALIZATION
-- ============================================================================

function PANEL:Init()
    self:SetTitle("")
    self:SetSize(450, 400)
    self:SetMinWidth(340)
    self:SetMinHeight(350)
    self:SetPos(10, ScrH() / 2 - 200)
    self:MakePopup()
    self:SetMouseInputEnabled(true)
    self:SetKeyBoardInputEnabled(true)

    -- Derma's own titlebar buttons, replaced with ours.
    --
    -- A DFrame builds a minimise, a maximise and a close and paints them with the game's skin,
    -- so this panel wore stock chrome above a themed body.
    self:ShowCloseButton(false)
    if IsValid(self.btnMaxim) then self.btnMaxim:SetVisible(false) end
    if IsValid(self.btnMinim) then self.btnMinim:SetVisible(false) end

    -- Sized around the button rather than the button squeezed into it, so there is a gap
    -- above and below at any scale. The strip was a flat 35, which is exactly IconBtn.
    self.StripH = PS.Theme.Metrics.IconBtn + PS.Theme.Metrics.Gap * 2

    -- Where content starts, measured off the strip rather than guessed.
    --
    -- The three control sections began at a hardcoded 40 or 50, which cleared a 35px strip and
    -- nothing else. Growing the strip put it straight through the first caption of each --
    -- "Player Color" came out with its top sliced off.
    self.ContentY = self.StripH + PS.Theme.Metrics.Gap

    -- And the window grows by what the strip gained, so nothing below is pushed off the end.
    self:SetTall(self:GetTall() + (self.StripH - 35))

    local close = PS.UI.IconButton(self, PS.UI.GlyphIcon("close"), "Danger", function()
        self:Close()
    end)

    local sizeSelf = close.PerformLayout
    close.PerformLayout = function(s)
        if sizeSelf then sizeSelf(s) end
        local M = PS.Theme.Metrics
        s:SetPos(self:GetWide() - M.IconBtn - M.IconInset, PS.UI.IconBtnY(self.StripH))
    end

    self.orbitRadius = 60
    self.previewEnabled = false

    -- The shared orbit camera, the same one the inspector runs. It owns the rotation, height,
    -- distance and tilt; the sliders further down and the mouse both write into it.
    self.Camera = PS.UI.Orbit("Customization", {
        rot = 0, height = 0, radius = self.orbitRadius,
        minRadius = 20, maxRadius = 300,

        OnChange = function(cam)
            if IsValid(self.cameraRotationSlider) then self.cameraRotationSlider:SetValue(cam.rot) end
            if IsValid(self.cameraYSlider)        then self.cameraYSlider:SetValue(cam.height) end
            if IsValid(self.cameraZoomSlider)     then self.cameraZoomSlider:SetValue(cam.radius) end
        end,
    })

    -- Somewhere for a drag to land.
    --
    -- The camera here is the same orbit the inspector uses and was driveable only by its
    -- sliders, because this is a window: the world behind it receives no mouse input at all.
    -- A fullscreen catcher gives the drag and the wheel somewhere to go.
    --
    -- NOT a popup, which is what puts it underneath this window rather than over it -- the same
    -- layering the loadout panel uses. Clicks on the panel reach the panel; clicks on the world
    -- reach this.
    self.Orbit = vgui.Create("DPanel")
    self.Orbit:SetSize(ScrW(), ScrH())
    self.Orbit:SetPos(0, 0)
    self.Orbit.Paint = function() end

    self.Camera:Attach(self.Orbit)

    -- Type-specific controls will be created in SetItem()
    self:SetupHooks()
end

function PANEL:Think()
    if IsValid(self.Orbit) and self.Orbit.OrbitThink then self.Orbit:OrbitThink() end
end


-- Horizontal content column that every control group lays out inside, so the margins are
-- symmetric and all the groups share one left and one right edge.
--
-- The groups had drifted to four different right edges on a 450px panel:
--   slider rows        x=20 .. 380   (width GetWide() - 90)
--   colour mixers      x=20 .. 320   (width GetWide() - 150)
--   buttons            x=20 .. 320   (width GetWide() - 150)
--   playermodel block  x=20 .. 430   (width GetWide() - 40)
--
-- Only the last was symmetric. Everything now uses this, which is that same 20/20 margin.
local CONTENT_MARGIN = 20

function PANEL:GetContentColumn()
	local panelW = self:GetWide()
	local w = math.max(150, panelW - CONTENT_MARGIN * 2)
	return math.floor((panelW - w) / 2), w
end

-- An empty PANEL:Think() used to sit here. It wasn't inert: this panel is registered on
-- DFrame, and DFrame:Think is what moves the frame while the mouse is held, so an override
-- that doesn't chain up silently disables dragging. Removed rather than stubbed — if
-- per-frame work is needed here later it has to call self.BaseClass.Think(self) first.

function PANEL:SetupHooks()
    -- Third-person camera hook
    hook.Add("ShouldDrawLocalPlayer", "PSItemCustomizationPanel_ShouldDrawLocalPlayer", function()
        return IsValid(self) and self:IsVisible()
    end)

    -- Only while the window is up and the player is alive to orbit around.
    self.Camera:Start(function()
        local ply = LocalPlayer()
        return IsValid(self) and self:IsVisible() and IsValid(ply) and ply:Alive()
    end)
end

-- Points the three camera sliders at the shared orbit.
--
-- Both builders below make their own trio -- the accessory path through CreateSliderPair, the
-- playermodel path by hand -- so this is called from each rather than duplicated in both. The
-- sliders no longer hold the camera's state; they write into it and are written back by a
-- drag, which is what makes the mouse and the sliders one control instead of two.
--
-- OnValueChanged is WRAPPED, not replaced: CreateSliderPair puts the slider/box sync in there,
-- and the playermodel path leaves it empty.
function PANEL:BindCameraSliders()
    local cam = self.Camera
    if not cam then return end

    local function bind(slider, field)
        if not IsValid(slider) then return end

        local inner = slider.OnValueChanged
        slider.OnValueChanged = function(s, val, ...)
            if inner then inner(s, val, ...) end
            cam[field] = tonumber(val) or cam[field]
        end

        -- Seeded from the camera rather than from a literal, so rebuilding the controls for a
        -- second item does not snap a camera the player has already moved back to its default.
        slider:SetValue(cam[field])
    end

    bind(self.cameraRotationSlider, "rot")
    bind(self.cameraYSlider, "height")
    bind(self.cameraZoomSlider, "radius")
end

-- ============================================================================
-- BUTTONS
-- ============================================================================

function PANEL:CreateButtons()
    local baseX, contentW = self:GetContentColumn()
    local y = self._controlsEndY or 450

    -- Apply button
    self.applyButton = self:Add("DButton")
    self.applyButton:SetText("")
    self.applyButton:SetSize(contentW, 28)
    self.applyButton:SetPos(baseX, y)
    self.applyButton.DoClick = function()
        self:ApplyCustomization()
    end
    self.applyButton.Paint = function(panel, w, h)
        PS.Theme.PaintAction(panel, w, h, PS.Theme.Action.Positive, "Save & Close")
    end
    
    y = y + 32

    -- Reset button (accessories and playermodels)
    if self.itemType == "accessory" or self.itemType == "playermodel" then
        self.resetButton = self:Add("DButton")
        self.resetButton:SetText("")
        self.resetButton:SetSize(contentW, 24)
        self.resetButton:SetPos(baseX, y)
        self.resetButton.DoClick = function()
            if self.itemType == "playermodel" then
                self:ResetPlayermodel()
            else
                self:ResetSliders()
            end
        end
        self.resetButton.Paint = function(panel, w, h)
            PS.Theme.PaintAction(panel, w, h, PS.Theme.Action.Warning, "Reset Values")
        end
        y = y + 28
    end

    -- Owner default sub-panel. Always visible — server gate rejects non-owners.
    y = y + 6
    self._ownerDivider = self:Add("DPanel")
    self._ownerDivider:SetPos(baseX, y)
    self._ownerDivider:SetSize(contentW, 1)
    self._ownerDivider.Paint = function(s, w, h)
        surface.SetDrawColor(PS.Theme.GoldDivider)
        surface.DrawRect(0, 0, w, h)
    end
    y = y + 8

    self._ownerLabel = self:Add("DLabel")
    self._ownerLabel:SetPos(baseX, y)
    self._ownerLabel:SetSize(contentW, 16)
    self._ownerLabel:SetFont("PS_Default")
    self._ownerLabel:SetTextColor(PS.Theme.GoldLabel)
    self._ownerLabel:SetText("Server Default")
    y = y + 20

    self._saveDefaultBtn = self:Add("DButton")
    self._saveDefaultBtn:SetText("")
    self._saveDefaultBtn:SetSize(contentW, 24)
    self._saveDefaultBtn:SetPos(baseX, y)
    self._saveDefaultBtn.DoClick = function()
        local mods = self:GetSliderValues()
        net.Start("PS_ItemDefault_Set")
            PS_WriteItemID(self.itemID)
            net.WriteTable(mods)
            net.WriteBool(false)
        net.SendToServer()
        notification.AddLegacy("Saved as item default.", NOTIFY_GENERIC, 3)
    end
    self._saveDefaultBtn.Paint = function(s, w, h)
        PS.Theme.PaintAction(s, w, h, PS.Theme.Action.Gold, "Save as Default")
    end
    y = y + 28

    self._clearDefaultBtn = self:Add("DButton")
    self._clearDefaultBtn:SetText("")
    self._clearDefaultBtn:SetSize(contentW, 24)
    self._clearDefaultBtn:SetPos(baseX, y)
    self._clearDefaultBtn.DoClick = function()
        net.Start("PS_ItemDefault_Set")
            PS_WriteItemID(self.itemID)
            net.WriteTable({})
            net.WriteBool(true)
        net.SendToServer()
        notification.AddLegacy("Default cleared.", NOTIFY_GENERIC, 3)
    end
    self._clearDefaultBtn.Paint = function(s, w, h)
        PS.Theme.PaintAction(s, w, h, PS.Theme.Action.Danger, "Clear Default")
    end
    y = y + 28

    -- Discard button: closes without saving and restores the live preview
    self.discardButton = self:Add("DButton")
    self.discardButton:SetText("")
    self.discardButton:SetSize(contentW, 24)
    self.discardButton:SetPos(baseX, y)
    self.discardButton.DoClick = function()
        self:Close()
    end
    self.discardButton.Paint = function(panel, w, h)
        PS.Theme.PaintAction(panel, w, h, PS.Theme.Action.Neutral, "Discard Changes")
    end
    y = y + 28

    -- Auto-size panel based on content height
    local contentHeight = y + 30 -- Add bottom padding
    self:SetTall(contentHeight)
    self:SetPos(10, ScrH() / 2 - contentHeight / 2)

end

function PANEL:ResetSliders()
    if self.itemType ~= "accessory" then return end
    
    if PS and PS.Config and PS.Config.Debug then
        print("[PS RESET] ResetSliders called")
        print("[PS RESET] _syncing=" .. tostring(self._syncing) .. " _resetting=" .. tostring(self._resetting))
    end
    
    -- Suppress slider/box sync callbacks during bulk reset to prevent reentrancy
    self._resetting = true
    self._syncing = false  -- Clear any stuck sync flag
    
    -- Get default values from item's DefaultModifications or use hardcoded fallback
    local defaults = {
        scale = 1,
        offsetX = 0,
        offsetY = 0,
        offsetZ = 0,
        pitch = 0,
        yaw = 0,
        roll = 0,
        color = Color(255, 255, 255, 255)
    }

    -- Resolve via owner overrides → ITEM.DefaultModifications.
    -- offsetX/Y/Z here are slider names, not a data format — the source is always
    -- dm.offset, the {x,y,z} table.
    local dm = PS_GetItemDefault and PS_GetItemDefault(self.itemID)
    if dm then
        if PS and PS.Config and PS.Config.Debug then
            print("[PS RESET] Found defaults for " .. tostring(self.itemID))
        end
        defaults.scale = dm.scale or defaults.scale
        defaults.color = dm.color or defaults.color
        if dm.offset then
            defaults.offsetX = dm.offset[1] or dm.offset.x or defaults.offsetX
            defaults.offsetY = dm.offset[2] or dm.offset.y or defaults.offsetY
            defaults.offsetZ = dm.offset[3] or dm.offset.z or defaults.offsetZ
        end
        if dm.ang then
            defaults.pitch = dm.ang[1] or 0
            defaults.yaw   = dm.ang[2] or 0
            defaults.roll  = dm.ang[3] or 0
        end
    end

    if PS and PS.Config and PS.Config.Debug then
        print(string.format("[PS RESET] Final defaults: scale=%s offset=%s,%s,%s ang=%s,%s,%s",
            tostring(defaults.scale), tostring(defaults.offsetX), tostring(defaults.offsetY),
            tostring(defaults.offsetZ), tostring(defaults.pitch), tostring(defaults.yaw),
            tostring(defaults.roll)))
    end
    
    -- Apply default values to controls (also sync number boxes directly to avoid missed updates)
    if self.scaleSlider then self.scaleSlider:SetValue(defaults.scale) end
    if self.scaleBox then self.scaleBox:SetValue(defaults.scale) end
    if self.offsetXSlider then self.offsetXSlider:SetValue(defaults.offsetX) end
    if self.offsetXBox then self.offsetXBox:SetValue(defaults.offsetX) end
    if self.offsetYSlider then self.offsetYSlider:SetValue(defaults.offsetY) end
    if self.offsetYBox then self.offsetYBox:SetValue(defaults.offsetY) end
    if self.offsetZSlider then self.offsetZSlider:SetValue(defaults.offsetZ) end
    if self.offsetZBox then self.offsetZBox:SetValue(defaults.offsetZ) end
    if self.pitchSlider then self.pitchSlider:SetValue(defaults.pitch or 0) end
    if self.pitchBox then self.pitchBox:SetValue(defaults.pitch or 0) end
    if self.yawSlider then self.yawSlider:SetValue(defaults.yaw or 0) end
    if self.yawBox then self.yawBox:SetValue(defaults.yaw or 0) end
    if self.rollSlider then self.rollSlider:SetValue(defaults.roll or 0) end
    if self.rollBox then self.rollBox:SetValue(defaults.roll or 0) end
    if self.accessoryColorMixer then self.accessoryColorMixer:SetColor(defaults.color) end
    
    -- Re-enable callbacks
    self._resetting = false
    
    -- Verify values after setting
    if PS and PS.Config and PS.Config.Debug then
        print("[PS RESET] After set: pitch=" .. tostring(self.pitchSlider and self.pitchSlider:GetValue()) .. " yaw=" .. tostring(self.yawSlider and self.yawSlider:GetValue()) .. " roll=" .. tostring(self.rollSlider and self.rollSlider:GetValue()))
        print("[PS RESET] After set: _syncing=" .. tostring(self._syncing) .. " _resetting=" .. tostring(self._resetting))
    end
    
    -- Apply the reset values to the live preview so the model actually updates
    self:ApplyLivePreview()
end

-- Reset a playermodel's skin, bodygroups and player color to a clean baseline:
-- skin 0, all bodygroups 0, white color. We intentionally do NOT use the item's
-- DefaultModifications here — item defaults often ship a tinted (e.g. blue) player
-- color, whereas "reset" should give the engine-default clean slate. Like
-- ResetSliders, this only updates the controls + live preview; the player still
-- presses "Apply Customization" to persist.
function PANEL:ResetPlayermodel()
    if self.itemType ~= "playermodel" then return end

    -- Start from owner overrides → Lua DefaultModifications, fall back to engine baseline.
    local defaults = { skin = 0, bodygroups = {}, playercolor = {255, 255, 255} }
    local dm = PS_GetItemDefault and PS_GetItemDefault(self.itemID)
    if dm then
        if dm.skin       then defaults.skin        = dm.skin        end
        if dm.bodygroups then defaults.bodygroups  = dm.bodygroups  end
        if dm.playercolor then defaults.playercolor = dm.playercolor end
    end

    local ply = LocalPlayer()

    -- Skin
    self._skinValue = defaults.skin
    SetPreviewOverride("skin", nil, defaults.skin)
    if IsValid(ply) then ply:SetSkin(defaults.skin) end
    self:UpdateSkinButtonVisuals()

    -- Bodygroups: every group the panel built gets its default (0 unless overridden).
    if self.bodygroupButtons then
        for bgID in pairs(self.bodygroupButtons) do
            local val = defaults.bodygroups[bgID] or 0
            self._bodygroupValues[bgID] = val
            SetPreviewOverride("bodygroup", bgID, val)
            if IsValid(ply) then
                ply:SetBodygroup(bgID, val)
                ply:InvalidateBoneCache()
                ply:SetupBones()
            end
            self:UpdateBodygroupButtonVisuals(bgID)
        end
    end

    -- Player color (apply with the same color2-proxy awareness as the live mixer).
    local r, g, b = defaults.playercolor[1], defaults.playercolor[2], defaults.playercolor[3]
    if self.colorMixer then self:SetMixerColorQuiet(Color(r, g, b)) end
    if IsValid(ply) then
        PS:ApplyColorToPlayer(ply, Color(r, g, b, 255), self:UsesColor2())
    end
end

-- ============================================================================
-- USER ACTIONS
-- ============================================================================

function PANEL:ApplyCustomization()
    local mods = self:GetSliderValues()
    
    if PS and PS.Config and PS.Config.Debug then
        print("[PS PANEL DEBUG] ApplyCustomization:")
        print("  ItemID:", self.itemID)
        print("  ItemType:", self.itemType)
        print("  Looking up PS.Items[" .. tostring(self.itemID) .. "]...")
        if PS.Items and PS.Items[self.itemID] then
            print("  Item found! UseColor2Proxy:", PS.Items[self.itemID].UseColor2Proxy)
            print("  Item name:", PS.Items[self.itemID].Name)
        else
            print("  Item NOT FOUND in PS.Items!")
        end
        PrintTable(mods)
    end
    
    -- Mark that we're applying changes (don't restore original state)
    self._applyingChanges = true
    
    -- Cleanup preview (won't restore for playermodels since _applyingChanges is true)
    self:DisablePreview(false)
    
    if PS_ApplyItemCustomization then
        PS_ApplyItemCustomization(self.itemID, self.itemType, mods)
    end

    self:Close()
end

function PANEL:OnClose()
    -- Cleanup preview (will restore original state if changes weren't applied)
    self:DisablePreview(false)

    -- The server is not told. It used to be (PS_ItemCustomization_Closed), and did nothing with
    -- it: previews never reach the server, so there is nothing there to undo.
end

-- ============================================================================
-- SETTERS / INITIALIZATION
-- ============================================================================

-- Apply a mods table directly into the panel's sliders/controls.
-- Works for both accessory and playermodel types based on self.itemType.
function PANEL:LoadModsIntoSliders(mods)
    if not mods then return end
    if self.itemType == "accessory" then
        if mods.offset then
            if self.offsetXSlider then self.offsetXSlider:SetValue(mods.offset.x or mods.offset[1] or 0) end
            if self.offsetYSlider then self.offsetYSlider:SetValue(mods.offset.y or mods.offset[2] or 0) end
            if self.offsetZSlider then self.offsetZSlider:SetValue(mods.offset.z or mods.offset[3] or 0) end
        end
        if mods.ang then
            if self.pitchSlider then self.pitchSlider:SetValue(mods.ang[1] or 0) end
            if self.yawSlider   then self.yawSlider:SetValue(mods.ang[2] or 0) end
            if self.rollSlider  then self.rollSlider:SetValue(mods.ang[3] or 0) end
        end
        if mods.scale and self.scaleSlider then self.scaleSlider:SetValue(mods.scale) end
        if mods.color and self.accessoryColorMixer then
            local col = mods.color
            self.accessoryColorMixer:SetColor(Color(
                col.r or col[1] or 255, col.g or col[2] or 255,
                col.b or col[3] or 255, col.a or col[4] or 255))
        end
    elseif self.itemType == "playermodel" then
        if mods.skin ~= nil then
            self._skinValue = mods.skin
            self:UpdateSkinButtonVisuals()
            local ply = LocalPlayer()
            if IsValid(ply) then ply:SetSkin(mods.skin) end
        end
        if mods.bodygroups and self.bodygroupButtons then
            self._bodygroupValues = self._bodygroupValues or {}
            for bgID, val in pairs(mods.bodygroups) do
                local id = tonumber(bgID) or bgID
                self._bodygroupValues[id] = val
                self:UpdateBodygroupButtonVisuals(id)
                local ply = LocalPlayer()
                if IsValid(ply) then ply:SetBodygroup(id, val) end
            end
        end
        if mods.playercolor and self.colorMixer then
            local pc = mods.playercolor
            self:SetMixerColorQuiet(Color(pc[1] or pc.r or 255, pc[2] or pc.g or 255, pc[3] or pc.b or 255))
        end
    end
    timer.Simple(0.05, function()
        if IsValid(self) and self.previewEnabled then self:ApplyLivePreview() end
    end)
end

function PANEL:SetItem(item)
    if not item then return end

    self.itemID = item.ID or item.Model or ""
    self.itemType = item.TYPE or "accessory"
    self.itemModelPath = item.Model
    self.itemBone = item.Bone
    self._itemSkinCount = item.SkinCount or 0

    -- Captured from the item table we were handed, not re-derived later. See UsesColor2.
    self.useColor2 = item.UseColor2Proxy or false

    -- Create type-appropriate controls
    if self.itemType == "accessory" then
        self:CreateAccessorySliders()
    elseif self.itemType == "playermodel" then
        self:CreatePlayermodelControls()
    elseif self.itemType == "trail" then
        self:CreateTrailControls()
    end
    
    -- Create buttons
    self:CreateButtons()
    
    -- Create loading indicator
    self.loadingLabel = self:Add("DLabel")
    self.loadingLabel:SetText("Loading customization data...")
    self.loadingLabel:SetFont("PS_DefaultBold")
    self.loadingLabel:SetTextColor(PS.Theme.Accent)
    self.loadingLabel:SizeToContents()
    self.loadingLabel:SetPos((self:GetWide() - self.loadingLabel:GetWide()) / 2, self:GetTall() / 2)

    -- Scratch owned by this label rather than one of the file-scope ones: SetTextColor keeps
    -- the table it is given, so the label reads it again on every draw and a shared scratch
    -- would be repainted out from under it by whatever painted next.
    self.loadingLabel._pulseCol = Color(0, 0, 0)
    self.loadingLabel.Think = function(lbl)
        if not IsValid(lbl) then return end
        local time = CurTime() * 2
        local alpha = math.abs(math.sin(time)) * 155 + 100
        lbl:SetTextColor(PS.Theme.Alpha(lbl._pulseCol, PS.Theme.Accent, alpha))
    end
    
    -- Resize panel to fit content
    local newHeight = (self._controlsEndY or 450) + 60
    self:SetTall(math.max(420, math.min(newHeight, ScrH() - 100)))
    -- Keep on left side, vertically centered
    self:SetPos(10, math.max(0, (ScrH() - self:GetTall()) / 2))
    
    -- Check for global pending data (for accessories, since they don't have delayed creation)
    if self.itemType == "accessory" then
        timer.Simple(0.05, function()
            if not IsValid(self) then return end
            local pendingKey = self.itemType .. "_" .. self.itemID
            if PS_PendingCustomizationData[pendingKey] then
                if PS and PS.Config and PS.Config.Debug then
                    print("[PS PANEL DEBUG] Applying global pending data to accessory sliders")
                end
                
                local mods = PS_PendingCustomizationData[pendingKey]
                PS_PendingCustomizationData[pendingKey] = nil
                self:LoadModsIntoSliders(mods)
            end
        end)
    end
    
    -- Store panel reference globally for net receiver to find
    PS_ActiveCustomizationPanels = PS_ActiveCustomizationPanels or {}
    table.insert(PS_ActiveCustomizationPanels, self)
    
    -- Request customization from server
    timer.Simple(0, function()
        if not IsValid(self) then return end

        if PS and PS.Config and PS.Config.Debug then
            print(string.format("[PS PANEL DEBUG] Requesting customization: itemID='%s' itemType='%s'",
                tostring(self.itemID), tostring(self.itemType)))
        end

        if PS_RequestItemCustomization then
            PS_RequestItemCustomization(self.itemID, self.itemType)
        end
    end)
    
    -- Timeout fallback: enable controls after 2 seconds if no server response
    timer.Simple(2, function()
        if not IsValid(self) then return end
        if not self._dataReceived then
            if PS and PS.Config and PS.Config.Debug then
                print("[PS PANEL DEBUG] Server response timeout - enabling controls with defaults")
            end
            self:SetControlsEnabled(true)
        end
    end)
    
    -- Enable preview after brief delay
    timer.Simple(0.2, function()
        if not IsValid(self) then return end
        self:EnablePreview()
        
        -- No longer waits on anything. This used to sleep 0.1s hoping the preview model had
        -- finished applying to the player, because the buttons were read off the player.
        -- They are read off the item's own model now, which is available immediately and does
        -- not depend on what the player happens to be wearing.
        if self.itemType == "playermodel" then
            self:CreateBodygroupButtons()
        end
    end)
end

-- Whether this item colours through the $color2 proxy (the player colour channel) or
-- through render modulation. The two paths are mutually exclusive and each one explicitly
-- clears the other, so picking the wrong one does not merely fail to apply a colour — it
-- actively wipes the channel the model was actually using.
--
-- Five call sites each re-derived this as `PS.Items[self.itemID].UseColor2Proxy or false`.
-- That lookup yields false on a miss, and it can miss: itemID falls back to item.Model
-- when the item table has no ID, and a model path is not a PS.Items key. A miss sends a
-- Color2Proxy model down the modulation branch, which ends in SetPlayerColor(1, 1, 1) —
-- the model turns white while the mixer still shows the correct colour, because the mixer
-- was seeded from the saved data and never touched the channel that got cleared.
--
-- The panel is handed the item table in SetItem, so it reads the flag from there and
-- treats the global lookup as a fallback rather than the source of truth.
function PANEL:UsesColor2()
    if self.useColor2 ~= nil then return self.useColor2 end
    local ITEM = PS and PS.Items and PS.Items[self.itemID]
    return (ITEM and ITEM.UseColor2Proxy) or false
end

-- Seeds the colour mixer from the player's live colour, applying nothing back.
--
-- Used when the server has no saved colour for this item. Previously the mixer just sat
-- at the white it was constructed with, so the panel claimed you were wearing white when
-- you weren't — and hitting Save wrote that white back as if you had chosen it.
--
-- Reads whichever channel the item actually uses, mirroring the split in the mixer's own
-- ValueChanged: Color2Proxy items carry their colour in the player colour, everything
-- else in render modulation.
-- Sets the mixer's displayed colour WITHOUT letting it write back to the player.
--
-- Every programmatic SetColor on a DColorMixer fires ValueChanged, and it does not stop
-- at one: the mixer's colour cube re-fires on a later frame once it has laid out, with a
-- value derived from its knob position rather than from what was set. That late fire
-- carries a different colour, so a dedupe on the last applied value does not catch it, and
-- the panel ends up pushing a colour nobody chose onto the player — which is why opening
-- the panel used to strip the model's colour while still displaying the correct numbers.
--
-- The window suppresses applies until the mixer has settled. Same idea as the _syncing and
-- _resetting flags the sliders in this file already use; genuine user input arrives well
-- after it closes.
function PANEL:SetMixerColorQuiet(col)
    if not self.colorMixer then return end

    self._colorSeeding = true
    self._lastPreviewColor = { r = col.r, g = col.g, b = col.b }
    self.colorMixer:SetColor(col)

    timer.Simple(0.2, function()
        if IsValid(self) then self._colorSeeding = false end
    end)
end

function PANEL:SeedColorMixerFromPlayer()
    if not self.colorMixer then return end

    local ply = LocalPlayer()
    if not IsValid(ply) then return end

    local col
    if self:UsesColor2() then
        local v = ply:GetPlayerColor()   -- normalized 0-1 Vector
        col = Color(
            math.Clamp(math.floor((v.x or 1) * 255), 0, 255),
            math.Clamp(math.floor((v.y or 1) * 255), 0, 255),
            math.Clamp(math.floor((v.z or 1) * 255), 0, 255)
        )
    else
        local c = ply:GetColor()
        col = Color(c.r, c.g, c.b)
    end

    self:SetMixerColorQuiet(col)
end

function PANEL:GetBoneName()
    return self.itemBone or "ValveBiped.Bip01_Head1"
end

-- ============================================================================
-- TRAIL CONTROLS
-- ============================================================================

-- A label that follows the theme.
--
-- DLabel with no SetTextColor takes its colour from the game's skin, which is a light grey
-- chosen to sit on a dark panel. That was invisible the moment a light look existed: every
-- caption in this panel -- Player Color, Skin, the bodygroup names, the camera sliders --
-- was near-white text on a near-white body.
--
-- `parent` because these go into three different containers: the panel, the scroll panel and
-- the bodygroup scroll.
function PANEL:AddLabel(parent, text, font)
    local label = parent:Add("DLabel")
    label:SetText(text)
    label:SetFont(font or "PS_Default")
    label:SetTextColor(PS.Theme.Text)
    return label
end

function PANEL:CreateTrailControls()
    local baseX, w = self:GetContentColumn()
    local y = self.ContentY

    local label = self:Add("DLabel")
    label:SetText("Trail Color")
    label:SetFont("PS_DefaultBold")
    label:SetTextColor(PS.Theme.ButtonText)
    label:SetPos(baseX, y)
    label:SizeToContents()
    y = y + 24

    self.trailColorMixer = self:Add("DColorMixer")
    self.trailColorMixer:SetPos(baseX, y)
    self.trailColorMixer:SetSize(w, 150)
    self.trailColorMixer:SetPalette(true)
    self.trailColorMixer:SetAlphaBar(false)
    self.trailColorMixer:SetColor(Color(255, 255, 255))
    y = y + 160

    self._controlsEndY = y
end

-- ============================================================================
-- LOADING STATE MANAGEMENT
-- ============================================================================

function PANEL:SetControlsEnabled(enabled)
    if enabled then
        self._dataReceived = true
    end
    
    -- Store all controls that need enabling/disabling
    local controls = {}
    
    -- Accessory controls
    if self.offsetXSlider then table.insert(controls, self.offsetXSlider) end
    if self.offsetYSlider then table.insert(controls, self.offsetYSlider) end
    if self.offsetZSlider then table.insert(controls, self.offsetZSlider) end
    if self.pitchSlider then table.insert(controls, self.pitchSlider) end
    if self.yawSlider then table.insert(controls, self.yawSlider) end
    if self.rollSlider then table.insert(controls, self.rollSlider) end
    if self.scaleSlider then table.insert(controls, self.scaleSlider) end
    if self.accessoryColorMixer then table.insert(controls, self.accessoryColorMixer) end
    if self.offsetXBox then table.insert(controls, self.offsetXBox) end
    if self.offsetYBox then table.insert(controls, self.offsetYBox) end
    if self.offsetZBox then table.insert(controls, self.offsetZBox) end
    if self.pitchBox then table.insert(controls, self.pitchBox) end
    if self.yawBox then table.insert(controls, self.yawBox) end
    if self.rollBox then table.insert(controls, self.rollBox) end
    if self.scaleBox then table.insert(controls, self.scaleBox) end
    
    -- Playermodel controls
    if self.colorMixer then table.insert(controls, self.colorMixer) end
    if self.skinButtons then
        for _, btn in pairs(self.skinButtons) do
            if IsValid(btn) then table.insert(controls, btn) end
        end
    end
    if self.bodygroupButtons then
        for _, buttonGroup in pairs(self.bodygroupButtons) do
            for _, btn in pairs(buttonGroup) do
                if IsValid(btn) then table.insert(controls, btn) end
            end
        end
    end
    
    -- Trail controls
    if self.trailColorMixer then table.insert(controls, self.trailColorMixer) end
    
    -- Camera controls (always enabled)
    local cameraControls = {
        self.cameraRotationSlider,
        self.cameraYSlider,
        self.cameraZoomSlider,
        self.cameraRotationBox,
        self.cameraYBox,
        self.cameraZoomBox
    }
    
    -- Apply enabled state
    for _, ctrl in ipairs(controls) do
        if IsValid(ctrl) then
            if enabled then
                ctrl:SetEnabled(true)
                ctrl:SetMouseInputEnabled(true)
                ctrl:SetAlpha(255)
            else
                ctrl:SetEnabled(false)
                ctrl:SetMouseInputEnabled(false)
                ctrl:SetAlpha(100)
            end
        end
    end
    
    -- Show/hide loading label
    if IsValid(self.loadingLabel) then
        self.loadingLabel:SetVisible(not enabled)
    end
end

-- ============================================================================
-- LIFECYCLE
-- ============================================================================

function PANEL:OnRemove()
    gui.EnableScreenClicker(false)

    -- The catcher is not a child of this panel -- it has to be, to sit underneath it -- so
    -- nothing removes it automatically. Left behind it would go on swallowing clicks over the
    -- whole screen for the rest of the session.
    if IsValid(self.Orbit) then self.Orbit:Remove() end

    -- Remove from global panel list
    if PS_ActiveCustomizationPanels then
        for i, panel in ipairs(PS_ActiveCustomizationPanels) do
            if panel == self then
                table.remove(PS_ActiveCustomizationPanels, i)
                break
            end
        end
    end
    
    -- Remove hooks
    hook.Remove("ShouldDrawLocalPlayer", "PSItemCustomizationPanel_ShouldDrawLocalPlayer")
    if self.Camera then self.Camera:Stop() end
    
    -- Cleanup preview
    self:DisablePreview(true)
    
    -- Reopen shop menu and restore cursor
    if PS and PS.ShopMenu and IsValid(PS.ShopMenu) then
        PS.ShopMenu:Show()
        gui.EnableScreenClicker(true)
    end
end

function PANEL:Close()
    self:Remove()
end

-- ============================================================================
-- RENDERING
-- ============================================================================

-- The strip is drawn HERE, not in PaintOver.
--
-- PaintOver runs after every child, so the strip was painting over the close button sitting in
-- it. The button was there and took the click -- it was covered, which reads as a dead corner
-- of the window rather than a missing button.
--
-- Nothing needs it on top: content starts at ContentY, which is the strip's height plus a gap,
-- so there is nothing under the strip to be drawn over.
function PANEL:Paint(w, h)
    PS.Theme.PaintPanelBody(w, h)
    PS.Theme.PaintStatusStrip(w, self.StripH or 35, "Preview enabled. Use controls to customize.")
end

include "pointshop/client/vgui/DPointShopItemCustomization_Accessory.lua"
include "pointshop/client/vgui/DPointShopItemCustomization_Playermodel.lua"
include "pointshop/client/vgui/DPointShopItemCustomization_Preview.lua"


vgui.Register("PSItemCustomizationPanel", PANEL, "DFrame")

include "pointshop/client/vgui/DPointShopItemCustomization_Net.lua"

if PS and PS.Config and PS.Config.Debug then
    print("[PointShop] Unified item customization panel loaded")
end
