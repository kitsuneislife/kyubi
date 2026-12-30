-- Answers the Calamity options page with the current hub window. Deleted with src/legacy-ui.
return function(ctx)
    local hub = ctx.hub
    local Theme = hub.Theme
    local pages = hub.pages
    local createPage = hub.createPage
    local navIconAsset = hub.navIconAsset
    local createNavButton = hub.createNavButton
    local createCard = hub.createCard
    local createToggle = hub.createToggle
    local createInfoRow = hub.createInfoRow
    local createValueRow = hub.createValueRow
    local SettingsStore = require("../core/settings-store")

    -- ============================================================================
    -- UI LIBRARY, THEME MANAGER & SAVE MANAGER
    -- ============================================================================
    local Library, ThemeManager, SaveManager = (function()
        local HttpService = game:GetService("HttpService")
        local StarterGui = game:GetService("StarterGui")
        local Library = { Toggles = {}, Options = {}, Minimized = false, Scheme = {}, ToggleKeybind = nil }
        local SAVE_FILE = "KyubiCalamity.json"
        local BROKEN_FILE = "KyubiCalamity.broken.json"
        local saved, dirtyAt = {}, nil
        local fileBroken = false
        local holdSaving = 0
        local ignoreIds = {}
        local unloaders = {}
        local hubPages = {}

        if type(readfile) == "function" and type(isfile) == "function" then
            pcall(function()
                if not isfile(SAVE_FILE) then return end
                fileBroken = true -- stays so when readfile throws
                local text = readfile(SAVE_FILE)
                saved, fileBroken = SettingsStore.decode(text, function(t) return HttpService:JSONDecode(t) end)
                if fileBroken and type(writefile) == "function" then writefile(BROKEN_FILE, text) end
            end)
        end
        local function markDirty() dirtyAt = os.clock() + 1.5 end
        local function writeSaved()
            dirtyAt = nil
            if type(writefile) == "function" then
                pcall(function() writefile(SAVE_FILE, HttpService:JSONEncode(saved)) end)
            end
        end
        task.spawn(function()
            while hub.Alive do
                if dirtyAt and os.clock() >= dirtyAt then writeSaved() end
                task.wait(0.5)
            end
            if dirtyAt then writeSaved() end
            for _, fn in ipairs(unloaders) do pcall(fn) end
        end)

        local function persistable(id)
            return not ignoreIds[id] and not SettingsStore.startsActivity(id)
        end
        local function register(kind, id, obj)
            obj.Id = id
            if kind == "Toggle" then Library.Toggles[id] = obj else Library.Options[id] = obj end
            Library._all = Library._all or {}
            Library._all[#Library._all + 1] = obj
        end
        local function remember(obj, value)
            if holdSaving == 0 and obj.Id and persistable(obj.Id) then
                saved[obj.Id] = value
                markDirty()
            end
        end
        local function fire(obj, opts, value)
            if type(opts.Callback) == "function" then pcall(opts.Callback, value) end
            for _, fn in ipairs(obj._changed) do pcall(fn, value) end
        end
        local function findByOrder(body, order)
            for _, c in ipairs(body:GetChildren()) do
                if c:IsA("GuiObject") and c.LayoutOrder == order then return c end
            end
            return nil
        end
        local function shortTip(opts)
            local t = opts.Tooltip
            if type(t) == "string" and #t > 0 and #t <= 62 then return t end
            return nil
        end
        local function labelOf(opts, id)
            local t = tostring(opts.Text or id or "")
            return t
        end

        -- ---- containers ----
        local function makeContainer(body, counter, rowsOut)
            local C = { Container = body }
            local depOk = true
            C._rows = rowsOut
            local function nextOrder() counter.n = counter.n + 10 return counter.n end
            local function track(inst)
                if inst then
                    C._rows[#C._rows + 1] = inst
                    if not depOk then inst.Visible = false end
                end
                return inst
            end
            C._setDepOk = function(ok)
                depOk = ok
                for _, r in ipairs(C._rows) do r.Visible = ok end
            end

            function C:AddToggle(id, opts)
                opts = opts or {}
                local obj = { Type = "Toggle", Value = opts.Default == true, Text = opts.Text, _changed = {} }
                function obj:SetValue(v)
                    v = v == true
                    if self.Value == v then return end
                    self.Value = v
                    remember(self, v)
                    fire(self, opts, v)
                end
                function obj:OnChanged(fn) self._changed[#self._changed + 1] = fn end
                function obj:AddKeyPicker(kid, kopts)
                    local kp = { Value = "None", Type = "KeyPicker", _changed = {} }
                    function kp:SetValue() end
                    function kp:OnChanged() end
                    function kp:OnClick() end
                    if kid then Library.Options[kid] = kp end
                    return kp
                end
                function obj:AddColorPicker() return { Value = Color3.new(1, 1, 1), SetValue = function() end, OnChanged = function() end } end
                function obj:SetText(t) self.Text = t end
                obj.SetVisible = function() end
                local order = nextOrder()
                createToggle(body, labelOf(opts, id), order, function() return obj.Value end, function(v) obj:SetValue(v) end, shortTip(opts))
                track(findByOrder(body, order))
                if opts.Visible == false then local r = findByOrder(body, order) if r then r.Visible = false end end
                register("Toggle", id, obj)
                return obj
            end
            C.AddCheckbox = C.AddToggle

            function C:AddSlider(id, opts)
                opts = opts or {}
                local minV, maxV = tonumber(opts.Min) or 0, tonumber(opts.Max) or 100
                local rounding = tonumber(opts.Rounding) or 0
                local mult = 10 ^ rounding
                local function norm(v)
                    v = tonumber(v) or minV
                    if v < minV then v = minV end
                    if v > maxV then v = maxV end
                    return math.floor(v * mult + 0.5) / mult
                end
                local obj = { Type = "Slider", Value = norm(opts.Default), Min = minV, Max = maxV, Rounding = rounding, _changed = {} }
                local order = nextOrder()
                local suffix = type(opts.Suffix) == "string" and opts.Suffix:gsub("^%s+", ""):gsub("%s+$", "") or ""
                local label = labelOf(opts, id)
                if suffix ~= "" then label = label .. " (" .. suffix .. ")" end
                function obj:SetValue(v)
                    v = norm(v)
                    if self.Value == v then return end
                    self.Value = v
                    local row = findByOrder(body, order)
                    if row then
                        local box = row:FindFirstChildWhichIsA("TextBox")
                        if box then box.Text = (math.abs(v - math.floor(v)) < 0.0001) and tostring(math.floor(v)) or tostring(v) end
                    end
                    remember(self, v)
                    fire(self, opts, v)
                end
                function obj:OnChanged(fn) self._changed[#self._changed + 1] = fn end
                local step = rounding > 0 and (1 / mult) or 1
                createValueRow(body, label, function() return obj.Value end, function(v)
                    v = norm(v)
                    if v ~= obj.Value then
                        obj.Value = v
                        remember(obj, v)
                        fire(obj, opts, v)
                    end
                end, step, minV, maxV, order)
                track(findByOrder(body, order))
                register("Option", id, obj)
                return obj
            end

            function C:AddDropdown(id, opts)
                opts = opts or {}
                local multi = opts.Multi == true
                local obj = { Type = "Dropdown", Multi = multi, Values = {}, _changed = {} }
                local function setValuesRaw(list)
                    obj.Values = {}
                    for _, v in ipairs(type(list) == "table" and list or {}) do obj.Values[#obj.Values + 1] = tostring(v) end
                end
                setValuesRaw(opts.Values)
                local function resolveSingle(d)
                    if type(d) == "number" then return obj.Values[d] end
                    if type(d) == "string" and table.find(obj.Values, d) then return d end
                    return nil
                end
                if multi then
                    obj.Value = {}
                    local d = opts.Default
                    if type(d) == "table" then
                        for k, v in pairs(d) do
                            if type(k) == "number" and type(v) == "string" then obj.Value[v] = true
                            elseif v == true and type(k) == "string" then obj.Value[k] = true end
                        end
                    end
                else
                    obj.Value = resolveSingle(opts.Default)
                end

                local order = nextOrder()
                local label = labelOf(opts, id)
                local row = Instance.new("Frame")
                row.Name = "LSDropdown"
                row.Size = UDim2.new(1, 0, 0, 36)
                row.BackgroundColor3 = Theme.Surface
                row.BackgroundTransparency = 0.15
                row.BorderSizePixel = 0
                row.LayoutOrder = order
                row.Parent = body
                Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)
                local rs = Instance.new("UIStroke") rs.Color = Theme.BorderSoft rs.Thickness = 1 rs.Transparency = 0.6 rs.Parent = row
                local nameLabel = Instance.new("TextLabel")
                nameLabel.Size = UDim2.new(0.5, -12, 1, 0)
                nameLabel.Position = UDim2.fromOffset(12, 0)
                nameLabel.BackgroundTransparency = 1
                nameLabel.Text = label
                nameLabel.TextColor3 = Theme.Text
                nameLabel.Font = Enum.Font.GothamMedium
                nameLabel.TextSize = 12
                nameLabel.TextXAlignment = Enum.TextXAlignment.Left
                nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
                nameLabel.Parent = row
                local pick = Instance.new("TextButton")
                pick.Size = UDim2.new(0.5, -18, 0, 24)
                pick.Position = UDim2.new(0.5, 6, 0.5, -12)
                pick.BackgroundColor3 = Theme.Off
                pick.TextColor3 = Theme.Accent
                pick.Font = Enum.Font.GothamBold
                pick.TextSize = 11
                pick.TextTruncate = Enum.TextTruncate.AtEnd
                pick.AutoButtonColor = false
                pick.BorderSizePixel = 0
                pick.Parent = row
                Instance.new("UICorner", pick).CornerRadius = UDim.new(0, 5)

                local list = Instance.new("ScrollingFrame")
                list.Name = "LSDropdownList"
                list.BackgroundColor3 = Theme.Card
                list.BackgroundTransparency = 0.1
                list.BorderSizePixel = 0
                list.ScrollBarThickness = 3
                list.CanvasSize = UDim2.new()
                list.AutomaticCanvasSize = Enum.AutomaticSize.Y
                list.Visible = false
                list.LayoutOrder = order + 1
                list.Parent = body
                Instance.new("UICorner", list).CornerRadius = UDim.new(0, 7)
                local ll = Instance.new("UIListLayout") ll.Padding = UDim.new(0, 2) ll.Parent = list
                local lp = Instance.new("UIPadding") lp.PaddingTop = UDim.new(0, 3) lp.PaddingBottom = UDim.new(0, 3) lp.PaddingLeft = UDim.new(0, 4) lp.PaddingRight = UDim.new(0, 4) lp.Parent = list

                local function display()
                    if multi then
                        local names = {}
                        for _, v in ipairs(obj.Values) do if obj.Value[v] then names[#names + 1] = v end end
                        if #names == 0 then pick.Text = "None"
                        elseif #names <= 2 then pick.Text = table.concat(names, ", ")
                        else pick.Text = #names .. " selected" end
                    else
                        pick.Text = obj.Value or "None"
                    end
                end
                local buttons = {}
                local function rebuild()
                    for _, b in ipairs(buttons) do b:Destroy() end
                    buttons = {}
                    for i, v in ipairs(obj.Values) do
                        local b = Instance.new("TextButton")
                        b.Size = UDim2.new(1, 0, 0, 24)
                        b.LayoutOrder = i
                        b.BackgroundColor3 = Theme.Surface
                        b.BackgroundTransparency = 0.3
                        b.BorderSizePixel = 0
                        b.AutoButtonColor = false
                        b.Font = Enum.Font.GothamMedium
                        b.TextSize = 11
                        b.TextXAlignment = Enum.TextXAlignment.Left
                        b.TextTruncate = Enum.TextTruncate.AtEnd
                        b.Parent = list
                        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
                        local pad = Instance.new("UIPadding") pad.PaddingLeft = UDim.new(0, 8) pad.Parent = b
                        local function paint()
                            local on = multi and obj.Value[v] or (not multi and obj.Value == v)
                            b.Text = (multi and (on and "[x] " or "[  ] ") or "") .. v
                            b.TextColor3 = on and Theme.Accent or Theme.TextDim
                        end
                        paint()
                        b.MouseButton1Click:Connect(function()
                            if multi then
                                local nv = {}
                                for k, on in pairs(obj.Value) do if on then nv[k] = true end end
                                if nv[v] then nv[v] = nil else nv[v] = true end
                                obj:SetValue(nv)
                                for _, ob in ipairs(buttons) do ob:SetAttribute("repaint", os.clock()) end
                            else
                                obj:SetValue(v)
                                list.Visible = false
                            end
                        end)
                        b:GetAttributeChangedSignal("repaint"):Connect(paint)
                        b:SetAttribute("paint", true)
                        buttons[#buttons + 1] = b
                    end
                    local h = math.min(#obj.Values * 26 + 8, 158)
                    list.Size = UDim2.new(1, 0, 0, math.max(h, 34))
                end
                function obj:SetValue(v)
                    if multi then
                        local nv = {}
                        if type(v) == "table" then
                            for k, on in pairs(v) do
                                if type(k) == "string" and on == true then nv[k] = true
                                elseif type(k) == "number" and type(on) == "string" then nv[on] = true end
                            end
                        end
                        obj.Value = nv
                        local out = {}
                        for _, name in ipairs(obj.Values) do if nv[name] then out[#out + 1] = name end end
                        remember(obj, out)
                    else
                        if type(v) == "number" then v = obj.Values[v] end
                        if v ~= nil and not table.find(obj.Values, v) then return end
                        obj.Value = v
                        remember(obj, v)
                    end
                    display()
                    for _, b in ipairs(buttons) do b:SetAttribute("repaint", os.clock()) end
                    fire(obj, opts, obj.Value)
                end
                function obj:SetValues(newList)
                    setValuesRaw(newList)
                    if multi then
                        for k in pairs(obj.Value) do if not table.find(obj.Values, k) then obj.Value[k] = nil end end
                    elseif obj.Value ~= nil and not table.find(obj.Values, obj.Value) then
                        obj.Value = nil
                    end
                    rebuild()
                    display()
                end
                function obj:OnChanged(fn) self._changed[#self._changed + 1] = fn end
                function obj:SetText(t) nameLabel.Text = tostring(t) end
                rebuild()
                display()
                pick.MouseButton1Click:Connect(function() list.Visible = not list.Visible end)
                track(row)
                track(list)
                -- a hidden row must not leave its list open
                row:GetPropertyChangedSignal("Visible"):Connect(function() if not row.Visible then list.Visible = false end end)
                register("Option", id, obj)
                return obj
            end

            function C:AddInput(id, opts)
                opts = opts or {}
                local obj = { Type = "Input", Value = tostring(opts.Default or ""), _changed = {} }
                local order = nextOrder()
                local row = Instance.new("Frame")
                row.Size = UDim2.new(1, 0, 0, 36)
                row.BackgroundColor3 = Theme.Surface
                row.BackgroundTransparency = 0.15
                row.BorderSizePixel = 0
                row.LayoutOrder = order
                row.Parent = body
                Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)
                local nameLabel = Instance.new("TextLabel")
                nameLabel.Size = UDim2.new(0.4, -12, 1, 0)
                nameLabel.Position = UDim2.fromOffset(12, 0)
                nameLabel.BackgroundTransparency = 1
                nameLabel.Text = labelOf(opts, id)
                nameLabel.TextColor3 = Theme.Text
                nameLabel.Font = Enum.Font.GothamMedium
                nameLabel.TextSize = 12
                nameLabel.TextXAlignment = Enum.TextXAlignment.Left
                nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
                nameLabel.Parent = row
                local box = Instance.new("TextBox")
                box.Size = UDim2.new(0.6, -18, 0, 24)
                box.Position = UDim2.new(0.4, 6, 0.5, -12)
                box.BackgroundColor3 = Theme.Off
                box.Text = obj.Value
                box.PlaceholderText = tostring(opts.Placeholder or "")
                box.TextColor3 = Theme.Accent
                box.Font = Enum.Font.GothamMedium
                box.TextSize = 11
                box.ClearTextOnFocus = false
                box.BorderSizePixel = 0
                box.Parent = row
                Instance.new("UICorner", box).CornerRadius = UDim.new(0, 5)
                function obj:SetValue(v)
                    v = tostring(v or "")
                    obj.Value = v
                    box.Text = v
                    remember(obj, v)
                    fire(obj, opts, v)
                end
                function obj:OnChanged(fn) self._changed[#self._changed + 1] = fn end
                box.FocusLost:Connect(function()
                    if box.Text ~= obj.Value then obj:SetValue(box.Text) end
                end)
                track(row)
                register("Option", id, obj)
                return obj
            end

            local function addButtonRow(opts, ownerObj)
                opts = opts or {}
                local order = nextOrder()
                local baseText = tostring(opts.Text or "Button")
                local row = Instance.new("TextButton")
                row.Size = UDim2.new(1, 0, 0, 36)
                row.BackgroundColor3 = Theme.Surface
                row.BackgroundTransparency = 0.15
                row.Text = ""
                row.AutoButtonColor = false
                row.BorderSizePixel = 0
                row.LayoutOrder = order
                row.Parent = body
                Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)
                local lbl = Instance.new("TextLabel")
                lbl.Size = UDim2.new(1, -16, 1, 0)
                lbl.Position = UDim2.fromOffset(12, 0)
                lbl.BackgroundTransparency = 1
                lbl.Text = baseText
                lbl.TextColor3 = opts.Risky and Color3.fromRGB(255, 120, 120) or Theme.Accent
                lbl.Font = Enum.Font.GothamMedium
                lbl.TextSize = 12
                lbl.TextXAlignment = Enum.TextXAlignment.Left
                lbl.TextTruncate = Enum.TextTruncate.AtEnd
                lbl.Parent = row
                row.MouseEnter:Connect(function() row.BackgroundColor3 = Theme.SurfaceHover end)
                row.MouseLeave:Connect(function() row.BackgroundColor3 = Theme.Surface end)
                local btn = { Text = baseText }
                local armedAt = 0
                local needConfirm = opts.DoubleClick == true or opts.Risky == true
                row.MouseButton1Click:Connect(function()
                    if needConfirm then
                        if os.clock() - armedAt > 2.5 then
                            armedAt = os.clock()
                            lbl.Text = "Click again to confirm: " .. btn.Text
                            task.delay(2.5, function() if os.clock() - armedAt >= 2.5 then lbl.Text = btn.Text end end)
                            return
                        end
                        armedAt = 0
                        lbl.Text = btn.Text
                    end
                    if type(opts.Func) == "function" then task.spawn(function() pcall(opts.Func) end) end
                end)
                function btn:SetText(t) btn.Text = tostring(t) lbl.Text = btn.Text end
                function btn:AddButton(o2) return addButtonRow(o2, btn) end
                track(row)
                return btn
            end
            function C:AddButton(opts) return addButtonRow(opts) end

            function C:AddLabel(text, wrap)
                local order = nextOrder()
                local lbl = Instance.new("TextLabel")
                lbl.Size = UDim2.new(1, 0, 0, 20)
                lbl.AutomaticSize = Enum.AutomaticSize.Y
                lbl.BackgroundTransparency = 1
                lbl.Text = tostring(text or "")
                lbl.TextColor3 = Theme.TextDim
                lbl.Font = Enum.Font.Gotham
                lbl.TextSize = 11
                lbl.TextWrapped = true
                lbl.TextXAlignment = Enum.TextXAlignment.Left
                lbl.LayoutOrder = order
                lbl.Parent = body
                local pad = Instance.new("UIPadding") pad.PaddingLeft = UDim.new(0, 4) pad.PaddingRight = UDim.new(0, 4) pad.Parent = lbl
                local obj = { Text = lbl.Text }
                function obj:SetText(t) t = tostring(t) self.Text = t lbl.Text = t end
                function obj:AddKeyPicker(kid)
                    local kp = { Value = "None", SetValue = function() end, OnChanged = function() end, OnClick = function() end }
                    if kid then Library.Options[kid] = kp end
                    return kp
                end
                -- the real label keeps its text readable through obj.Text
                setmetatable(obj, { __index = function(_, k) if k == "Text" then return lbl.Text end end })
                rawset(obj, "Text", nil)
                track(lbl)
                return obj
            end

            function C:AddDivider(text)
                local order = nextOrder()
                local lbl = Instance.new("TextLabel")
                lbl.Size = UDim2.new(1, 0, 0, 22)
                lbl.BackgroundTransparency = 1
                lbl.Text = (text and tostring(text) ~= "") and string.upper(tostring(text)) or "-"
                lbl.TextColor3 = Theme.TextMuted
                lbl.Font = Enum.Font.GothamBold
                lbl.TextSize = 10
                lbl.TextXAlignment = Enum.TextXAlignment.Left
                lbl.LayoutOrder = order
                lbl.Parent = body
                local pad = Instance.new("UIPadding") pad.PaddingLeft = UDim.new(0, 4) pad.Parent = lbl
                track(lbl)
            end

            function C:AddStatusPill(name, text, active)
                local order = nextOrder()
                local right = createInfoRow(body, tostring(name or "Status"), tostring(text or ""), order)
                track(findByOrder(body, order))
                local pill = {}
                function pill:Set(t, a)
                    right.Text = tostring(t or "")
                    right.TextColor3 = a and Theme.On or Theme.TextDim
                end
                function pill:SetText(t) right.Text = tostring(t or "") end
                return pill
            end

            function C:AddDependencyBox()
                local D = makeContainer(body, counter, {})
                local deps = {}
                function D:SetupDependencies(list)
                    deps = list or {}
                    local function eval()
                        local ok = true
                        for _, d in ipairs(deps) do
                            local ctrl, want = d[1], d[2]
                            if type(ctrl) ~= "table" or ctrl.Value ~= want then ok = false end
                        end
                        D._setDepOk(ok)
                    end
                    for _, d in ipairs(deps) do
                        if type(d[1]) == "table" and type(d[1].OnChanged) == "function" then d[1]:OnChanged(eval) end
                    end
                    eval()
                end
                return D
            end
            return C
        end

        -- ---- tabs, pages, window ----
        local PAGE_MAP = {
            Combat = { page = "LS Combat", text = "Combat", order = 3, icon = "◆", iconKey = "Combat", names = {} },
            Automation = { page = "LS Automation", text = "Automation", order = 4, icon = "◉", iconKey = "Auto", names = {} },
            Movement = { page = "LS Movement", text = "Movement", order = 6, icon = "➤", iconKey = "Movement", names = {} },
            Visuals = { page = "LS Visuals", text = "Visuals", order = 7, icon = "◎", iconKey = "Visual", names = {} },
            Settings = { hub = "Settings", base = 100, names = {} },
        }
        local pageRecords = {}
        local function pageFor(name)
            local rec = pageRecords[name]
            if rec then return rec end
            local spec = PAGE_MAP[name] or { page = "LS " .. tostring(name), text = tostring(name), order = 30, icon = "•", names = {} }
            local page
            if spec.hub then
                page = pages[spec.hub]
                if not page then
                    page = createPage(spec.hub)
                    createNavButton(spec.hub, spec.hub == "Settings" and 99 or 5, spec.hub == "Settings" and "≡" or "◎")
                end
            else
                local nb = createNavButton(spec.page, spec.order, spec.icon)
                nb.Text = spec.text
                pcall(function()
                    local ok, asset = pcall(navIconAsset, spec.iconKey or spec.text)
                    if ok and asset then
                        local old = nb:FindFirstChild("Icon")
                        if old then old:Destroy() end
                        local img = Instance.new("ImageLabel")
                        img.Name = "Icon"
                        img.AnchorPoint = Vector2.new(0, 0.5)
                        img.Position = UDim2.new(0, -28, 0.5, 0)
                        img.Size = UDim2.fromOffset(18, 18)
                        img.BackgroundTransparency = 1
                        img.Image = asset
                        img.ImageColor3 = Theme.Accent
                        img.Parent = nb
                    end
                end)
                page = createPage(spec.page)
            end
            rec = { page = page, counter = { n = spec.base or 0 }, names = spec.names or {}, twoCol = not spec.hub }
            pageRecords[name] = rec
            return rec
        end

        local function reid()
            for _, fn in ipairs({ setthreadidentity, set_thread_identity, setidentity, setthreadcontext, set_thread_context, syn and syn.set_thread_identity }) do
                if type(fn) == "function" then pcall(fn, 8) end
            end
        end
        local function makeTab(rec)
            local T = {}
            local cardCount = rec.counter
            function T:AddGroupbox(opts)
                reid()
                opts = opts or {}
                local parent, order = rec.page, nil
                if rec.twoCol then
                    -- Fluffy layout: one row holding a left and a right column of boxes
                    if not rec.cols then
                        cardCount.n = cardCount.n + 1
                        local row = Instance.new("Frame")
                        row.Name = "LSColumns"
                        row.Size = UDim2.new(1, 0, 0, 0)
                        row.AutomaticSize = Enum.AutomaticSize.Y
                        row.BackgroundTransparency = 1
                        row.BorderSizePixel = 0
                        row.LayoutOrder = cardCount.n
                        row.Parent = rec.page
                        local rl = Instance.new("UIListLayout")
                        rl.FillDirection = Enum.FillDirection.Horizontal
                        rl.Padding = UDim.new(0, 10)
                        rl.SortOrder = Enum.SortOrder.LayoutOrder
                        rl.VerticalAlignment = Enum.VerticalAlignment.Top
                        rl.Parent = row
                        rec.cols = {}
                        for i = 1, 2 do
                            local col = Instance.new("Frame")
                            col.Name = i == 1 and "Left" or "Right"
                            col.Size = UDim2.new(0.5, -5, 0, 0)
                            col.AutomaticSize = Enum.AutomaticSize.Y
                            col.BackgroundTransparency = 1
                            col.BorderSizePixel = 0
                            col.LayoutOrder = i
                            col.Parent = row
                            local cl = Instance.new("UIListLayout")
                            cl.Padding = UDim.new(0, 10)
                            cl.SortOrder = Enum.SortOrder.LayoutOrder
                            cl.Parent = col
                            rec.cols[i] = col
                            rec.colCount = rec.colCount or {}
                            rec.colCount[i] = 0
                        end
                    end
                    local side = (tostring(opts.Side or "Left"):lower() == "right") and 2 or 1
                    parent = rec.cols[side]
                    rec.colCount[side] = rec.colCount[side] + 1
                    order = rec.colCount[side]
                else
                    cardCount.n = cardCount.n + 1
                    order = cardCount.n
                end
                local card, body = createCard(parent, tostring(opts.Name or "Options"), order)
                local desc = type(opts.Description) == "string" and opts.Description or ""
                if desc ~= "" then
                    pcall(function()
                        local header = card:FindFirstChild("Header")
                        local titleLabel = header and header:FindFirstChildWhichIsA("TextLabel")
                        if header and titleLabel then
                            header.Size = UDim2.new(1, 0, 0, 48)
                            titleLabel.Size = UDim2.new(1, -24, 0, 26)
                            local d = Instance.new("TextLabel")
                            d.Name = "Description"
                            d.Size = UDim2.new(1, -24, 0, 16)
                            d.Position = UDim2.fromOffset(14, 26)
                            d.BackgroundTransparency = 1
                            d.Text = desc
                            d.TextColor3 = Theme.TextDim
                            d.Font = Enum.Font.Gotham
                            d.TextSize = 11
                            d.TextXAlignment = Enum.TextXAlignment.Left
                            d.TextTruncate = Enum.TextTruncate.AtEnd
                            d.Parent = header
                            body.Position = UDim2.fromOffset(0, 48)
                        end
                    end)
                end
                return makeContainer(body, { n = 0 }, {})
            end
            function T:AddSubTab(name, icon, desc) reid() return makeTab(rec) end
            function T:AddSidebarTab(opts) return makeTab(rec) end
            T.AddTabbox = function() return T end
            return T
        end

        local function makeCategory()
            local Cat = {}
            function Cat:AddTab(opts)
                return makeTab(pageFor(tostring(opts and opts.Name or "Misc")))
            end
            return Cat
        end

        local Window = {}
        function Window:AddCategory(opts) return makeCategory() end
        function Window:AddTab(opts) return makeTab(pageFor(tostring(opts and opts.Name or "Misc"))) end
        function Window:SetProfile() end
        function Window:SetUsername() end
        function Window:SetScriptStatus() end
        function Window:ReportScriptHeartbeat() end
        function Window:SetFooterRight() end
        function Window:AddHomeTemplate() end
        function Window:Minimize() end

        function Library:CreateWindow(opts) return Window end
        function Library:Notify(payload)
            payload = payload or {}
            pcall(function()
                StarterGui:SetCore("SendNotification", { Title = tostring(payload.Title or "Calamity"), Text = tostring(payload.Description or ""), Duration = tonumber(payload.Time) or 4 })
            end)
        end
        -- Sets controls for the script, not for the user: nothing fn changes is written to the settings file.
        function Library:WithoutSaving(fn)
            holdSaving += 1
            pcall(fn)
            holdSaving -= 1
        end
        function Library:OnUnload(fn) unloaders[#unloaders + 1] = fn end
        function Library:Unload() end
        function Library:GetSchemeColor() return nil end
        function Library:UpdateColorsUsingRegistry() end

        -- Toggled: true while one of this script's pages is open. ActiveTab: a name from that page, rotating so every section of a multi-section page refreshes.
        local function visiblePageRec()
            for _, rec in pairs(pageRecords) do
                if rec.page and rec.page.Visible then return rec end
            end
            return nil
        end
        setmetatable(Library, {
            __index = function(_, k)
                if k == "Toggled" then return visiblePageRec() ~= nil end
                if k == "ActiveTab" then
                    local rec = visiblePageRec()
                    if not rec or #rec.names == 0 then return { Name = "" } end
                    local idx = (math.floor(os.clock() / 0.5) % #rec.names) + 1
                    return { Name = rec.names[idx] }
                end
                return nil
            end,
        })

        local ThemeManager = setmetatable({}, { __index = function() return function() end end })
        local SaveManager = setmetatable({}, { __index = function(_, k)
            if k == "SetIgnoreIndexes" then
                return function(_, list) for _, id in ipairs(list or {}) do ignoreIds[id] = true end end
            elseif k == "LoadAutoloadConfig" then
                return function()
                    Library:WithoutSaving(function()
                        for _, obj in ipairs(Library._all or {}) do
                            local v = nil
                            if persistable(obj.Id) then v = SettingsStore.check(obj, saved[obj.Id]) end
                            if v ~= nil then pcall(obj.SetValue, obj, v) end
                        end
                    end)
                    if fileBroken then
                        Library:Notify({ Title = "Kyubi", Description = "Your settings file was damaged, so defaults are in use. A copy was kept as " .. BROKEN_FILE .. ".", Time = 10 })
                    end
                end
            elseif k == "RefreshConfigList" then
                return function() return {} end
            end
            return function() end
        end })
        return Library, ThemeManager, SaveManager
    end)()

    ctx.Library = Library
    ctx.ThemeManager = ThemeManager
    ctx.SaveManager = SaveManager
end
