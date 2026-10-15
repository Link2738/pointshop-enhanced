--[[
	pointshop/client/vgui/DPointShopItemCustomization_Accessory.lua
	Accessory controls: position, angle, scale and colour sliders.
	Part of PSItemCustomizationPanel; moved out of DPointShopItemCustomization.lua (refactor stage 6).
]]

local PANEL = PS._internal.CustomizationPanel

-- ============================================================================
-- ACCESSORY-SPECIFIC UI
-- ============================================================================

function PANEL:CreateAccessorySliders()
    local baseX, sliderW = self:GetContentColumn()
    local sliderH = 24
    local y = self.ContentY
    
    -- Helper function to create slider+box pair
    local function CreateSliderPair(label, min, max, default, decimals)
        if PS and PS.Config and PS.Config.Debug then
            print(string.format("[PS PANEL DEBUG] CreateSliderPair: %s | min=%s max=%s default=%s",
                label, tostring(min), tostring(max), tostring(default)))
        end

        local slider = self:Add("DNumSlider")
        slider:SetText(label)

        -- DNumSlider's caption is a DLabel with the skin's default colour, same problem as
        -- every other label here.
        slider.Label:SetTextColor(PS.Theme.Text)

        slider:SetDecimals(decimals or 2)
        slider:SetMin(min)
        slider:SetMax(max)
        slider:SetValue(default)
        slider:SetPos(baseX, y)
        slider:SetSize(sliderW - 60, sliderH)

        local box = self:Add("DNumberWang")
        box:SetDecimals(decimals or 2)
        box:SetMin(min)
        box:SetMax(max)
        box:SetValue(default)
        box:SetSize(50, sliderH)
        box:SetPos(baseX + sliderW - 50, y)
        box:SetMouseInputEnabled(true)
        box:SetKeyboardInputEnabled(true)

        -- Mouse wheel support
        box.OnMouseWheeled = function(_, delta)
            if not IsValid(box) then return true end
            local step = (decimals and decimals > 0) and (1 / (10 ^ decimals)) or 1
            box:SetValue((tonumber(box:GetValue()) or 0) + (tonumber(delta) or 0) * step)
            if box.OnValueChanged then box.OnValueChanged(box, box:GetValue()) end
            return true
        end

        -- Sync box to slider
        box.OnValueChanged = function(_, val)
            if not IsValid(self) then return end
            if self._resetting or self._syncing then return end
            self._syncing = true
            local ok, err = pcall(function()
                local v = tonumber(val) or 0
                if PS and PS.Config and PS.Config.Debug then
                    print(string.format("[PS SYNC] %s box->slider: val=%s parsed=%s", label, tostring(val), tostring(v)))
                end
                slider:SetValue(v)
                if self.previewEnabled then self:ApplyLivePreview() end
            end)
            self._syncing = false
            if not ok then print("[PS SYNC ERROR] " .. label .. " box->slider: " .. tostring(err)) end
        end

        -- Sync slider to box
        slider.OnValueChanged = function(_, val)
            if not IsValid(self) then return end
            if self._resetting or self._syncing then return end
            self._syncing = true
            local ok, err = pcall(function()
                local v = tonumber(val) or 0
                if PS and PS.Config and PS.Config.Debug then
                    print(string.format("[PS SYNC] %s slider->box: val=%s parsed=%s", label, tostring(val), tostring(v)))
                end
                if box and IsValid(box) and box.SetValue then box:SetValue(v) end
                if self.previewEnabled then self:ApplyLivePreview() end
            end)
            self._syncing = false
            if not ok then print("[PS SYNC ERROR] " .. label .. " slider->box: " .. tostring(err)) end
        end

        -- Enable preview on interaction
        slider.OnMousePressed = function()
            if IsValid(self) then
                self.previewEnabled = true
                self:ApplyLivePreview()
            end
        end

        y = y + sliderH
        return slider, box
    end
    
    -- Create offset sliders
    self.offsetXSlider, self.offsetXBox = CreateSliderPair("Offset X", -30, 30, 0, 2)
    self.offsetYSlider, self.offsetYBox = CreateSliderPair("Offset Y", -30, 30, 0, 2)
    self.offsetZSlider, self.offsetZBox = CreateSliderPair("Offset Z", -30, 30, 0, 2)

    y = y + 8

    -- Rotation sliders: Pitch, Yaw, Roll
    self.pitchSlider, self.pitchBox = CreateSliderPair("Pitch", -180, 180, 0, 1)
    self.yawSlider, self.yawBox = CreateSliderPair("Yaw", -180, 180, 0, 1)
    self.rollSlider, self.rollBox = CreateSliderPair("Roll", -180, 180, 0, 1)

    y = y + 8

    -- Scale slider
    self.scaleSlider, self.scaleBox = CreateSliderPair("Scale", 0.1, 2, 1, 2)

    y = y + 8

    -- Color picker for accessories
    local colorLabel = self:AddLabel(self, "Model Color:")
    colorLabel:SetPos(baseX, y)
    colorLabel:SetSize(sliderW, 20)
    y = y + 22

    self.accessoryColorMixer = self:Add("DColorMixer")
    self.accessoryColorMixer:SetPos(baseX, y)
    self.accessoryColorMixer:SetSize(sliderW, 150)
    self.accessoryColorMixer:SetPalette(true)
    self.accessoryColorMixer:SetAlphaBar(not self.useColor2)
    self.accessoryColorMixer:SetWangs(true)
    self.accessoryColorMixer:SetColor(Color(255, 255, 255, 255))
    self.accessoryColorMixer.ValueChanged = function(_, col)
        if not IsValid(self) then return end

        -- Same repeat-fire as the playermodel mixer: DColorMixer keeps calling this
        -- while the mouse is held regardless of movement. Skip identical values so the
        -- debug log stays readable and ApplyLivePreview isn't redone for nothing.
        local c = self.accessoryColorMixer:GetColor()
        local last = self._lastAccessoryColor
        if last and last.r == c.r and last.g == c.g and last.b == c.b and last.a == c.a then
            return
        end
        self._lastAccessoryColor = { r = c.r, g = c.g, b = c.b, a = c.a }

        self.previewEnabled = true
        self:ApplyLivePreview()
    end
    y = y + 155
    
    y = y + 8

    -- Camera controls (don't trigger preview)
    self.cameraRotationSlider, self.cameraRotationBox = CreateSliderPair("Camera Rotation", 0, 360, 0, 1)
    self.cameraRotationSlider.OnMousePressed = nil
    self.cameraRotationBox.OnValueChanged = function(_, val)
        if not IsValid(self) then return end
        val = tonumber(val) or 0
        if math.abs((tonumber(self.cameraRotationSlider:GetValue()) or 0) - val) > 1e-6 then
            self.cameraRotationSlider:SetValue(val)
        end
    end

    self.cameraYSlider, self.cameraYBox = CreateSliderPair("Camera Y", -100, 100, 0, 1)
    self.cameraYSlider.OnMousePressed = nil
    self.cameraYBox.OnValueChanged = function(_, val)
        if not IsValid(self) then return end
        val = tonumber(val) or 0
        if math.abs((tonumber(self.cameraYSlider:GetValue()) or 0) - val) > 1e-6 then
            self.cameraYSlider:SetValue(val)
        end
    end

    y = y + 8

    self.cameraZoomSlider, self.cameraZoomBox = CreateSliderPair("Camera Zoom", 20, 300, self.orbitRadius, 0)
    self.cameraZoomSlider.OnMousePressed = nil
    self.cameraZoomBox.OnValueChanged = function(_, val)
        if not IsValid(self) then return end
        val = tonumber(val) or 0
        if math.abs((tonumber(self.cameraZoomSlider:GetValue()) or 0) - val) > 1e-6 then 
            self.cameraZoomSlider:SetValue(val)
        end
    end
    
    self:BindCameraSliders()

    -- Store Y position for buttons
    self._controlsEndY = y + 32

    -- Disable all controls initially (waiting for server data)
    self:SetControlsEnabled(false)
end

