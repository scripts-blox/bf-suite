--[[
    arquivo: bf_suite.lua
    linguagem: Luau (Roblox)
    alvo: Blox Fruits (build viva)
    executor: getgenv + HttpGet. writefile/fireproximityprompt opcionais.
    ui: framework própria, sem dependência externa.
]]

if getgenv().BF_SUITE_ALIVE then
    pcall(function() getgenv().BF_SUITE_UNLOAD() end)
    task.wait(0.35)
end
getgenv().BF_SUITE_ALIVE = true

local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VirtualUser       = game:GetService("VirtualUser")
local StarterGui        = game:GetService("StarterGui")
local TweenService      = game:GetService("TweenService")
local UserInputService  = game:GetService("UserInputService")
local RunService        = game:GetService("RunService")
local HttpService       = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local Camera      = workspace.CurrentCamera
local RNG         = Random.new(os.clock() * 1e6)

-- ============================================================
-- CONFIG
-- ============================================================
local CONFIG = {
    safe_mode         = true,
    tick_rate         = 0.20,
    attack_rate       = 0.12,
    walk_speed        = 32,
    tp_cooldown       = 1.10,
    tp_max_delta      = 220,
    jitter            = 0.35,
    render_distance   = 300,
    chest_radius      = 250,
    fruit_radius      = 400,
    attack_radius     = 55,
    bring_radius      = 90,
    bring_max         = 4,
    quest_cooldown    = 90,
    stats_cooldown    = 2.0,
    invoke_min_gap    = 0.35,
    session_limit_min = 45,
    watchdog_enabled  = true,
    auto_farm         = false,
    auto_quest        = false,
    auto_chest        = false,
    auto_fruit        = false,
    auto_attack       = false,
    bring_mobs        = false,
    esp_enemies       = false,
    esp_chests        = false,
    esp_fruits        = false,
    anti_afk          = true,
    auto_stats        = false,
    stat_target       = "Melee",
    esp_refresh       = 0.60,
    scan_ttl          = 0.25,
}

local CONFIG_PATH = "BF_Suite/config_v4.json"

local function save_config()
    if not writefile then return end
    pcall(function()
        if isfolder and not isfolder("BF_Suite") then makefolder("BF_Suite") end
        writefile(CONFIG_PATH, HttpService:JSONEncode(CONFIG))
    end)
end

local function load_config()
    if not readfile or not isfile or not isfile(CONFIG_PATH) then return end
    pcall(function()
        for k, v in pairs(HttpService:JSONDecode(readfile(CONFIG_PATH))) do
            if CONFIG[k] ~= nil and type(CONFIG[k]) == type(v) then CONFIG[k] = v end
        end
    end)
end
load_config()

-- ============================================================
-- UTIL
-- ============================================================
local function jitter(base)
    return math.max(0.05, base + (RNG:NextNumber() * 2 - 1) * base * CONFIG.jitter)
end

local rate_table = {}
local function rate_ok(key, gap)
    local now = os.clock()
    if rate_table[key] and now - rate_table[key] < gap then return false end
    rate_table[key] = now
    return true
end

local char_cache = { char = nil, hrp = nil, hum = nil, stamp = 0 }
local function get_char()
    local now = os.clock()
    if char_cache.hrp and char_cache.hrp.Parent and now - char_cache.stamp < 0.35 then
        return char_cache.char, char_cache.hrp, char_cache.hum
    end
    local c = LocalPlayer.Character
    local hrp = c and c:FindFirstChild("HumanoidRootPart")
    local hum = c and c:FindFirstChildOfClass("Humanoid")
    if not (hrp and hum) then
        char_cache = { char = nil, hrp = nil, hum = nil, stamp = now }
        return nil
    end
    char_cache = { char = c, hrp = hrp, hum = hum, stamp = now }
    return c, hrp, hum
end

local function dist(a, b) return (a - b).Magnitude end

-- ============================================================
-- MOVIMENTO
-- ============================================================
local last_tp = 0
local function move_to(pos)
    local _, hrp, hum = get_char()
    if not hrp or not hum or hum.Health <= 0 then return false end
    local d = dist(hrp.Position, pos)

    if CONFIG.safe_mode or d < 60 then
        hum.WalkSpeed = CONFIG.walk_speed
        hum:MoveTo(pos)
        return true
    end

    if os.clock() - last_tp < jitter(CONFIG.tp_cooldown) then return false end
    if d > CONFIG.tp_max_delta then return false end
    pcall(function() hrp.CFrame = CFrame.new(pos + Vector3.new(0, 5, 0)) end)
    last_tp = os.clock()
    return true
end

-- ============================================================
-- REMOTES / SCAN
-- ============================================================
local Remotes = {}
local function resolve_remotes()
    local rs = ReplicatedStorage:FindFirstChild("Remotes")
    if not rs then return false end
    for _, name in ipairs({ "CommF_", "CommE_", "CommF", "CommE" }) do
        local r = rs:FindFirstChild(name)
        if r and r:IsA("RemoteFunction") then
            if name:sub(1, 5) == "CommF" then Remotes.F = r else Remotes.E = r end
        end
    end
    return Remotes.F ~= nil
end

local function invoke(remote, key, ...)
    if not remote then return nil end
    if not rate_ok("inv_" .. tostring(key), CONFIG.invoke_min_gap) then return nil end
    local ok, res = pcall(function(...) return remote:InvokeServer(...) end, ...)
    if ok then return res end
    return nil
end

local scan_cache = { enemies = { t = 0, d = {} }, chests = { t = 0, d = {} }, fruits = { t = 0, d = {} } }

local function collect_enemies()
    local list = {}
    local folder = workspace:FindFirstChild("Enemies")
    if not folder then return list end
    for _, m in ipairs(folder:GetChildren()) do
        if m:IsA("Model") then
            local hum = m:FindFirstChildOfClass("Humanoid")
            local hrp = m:FindFirstChild("HumanoidRootPart")
            if hum and hrp and hum.Health > 0 and not Players:GetPlayerFromCharacter(m) then
                table.insert(list, { model = m, hum = hum, hrp = hrp, pos = hrp.Position })
            end
        end
    end
    return list
end

local function collect_named(keyword, folders)
    local list, seen = {}, {}
    for _, folder in ipairs(folders) do
        if folder then
            for _, m in ipairs(folder:GetChildren()) do
                if not seen[m] and (m:IsA("Model") or m:IsA("Tool"))
                    and m.Name:lower():find(keyword, 1, true) then
                    seen[m] = true
                    local root = m.PrimaryPart or m:FindFirstChild("Handle")
                    if root then table.insert(list, { model = m, pos = root.Position }) end
                end
            end
        end
    end
    return list
end

local function cached(bucket, builder)
    local c = scan_cache[bucket]
    local now = os.clock()
    if now - c.t > CONFIG.scan_ttl then c.d = builder(); c.t = now end
    return c.d
end

local function nearest(list, from, max_d)
    local best, best_d = nil, max_d or math.huge
    for _, e in ipairs(list) do
        local d = dist(from, e.pos)
        if d < best_d then best, best_d = e, d end
    end
    return best, best_d
end

local function get_chests()
    return cached("chests", function()
        return collect_named("chest", { workspace:FindFirstChild("Chests"), workspace })
    end)
end

local function get_fruits()
    return cached("fruits", function()
        return collect_named("fruit", { workspace:FindFirstChild("Fruits"), workspace })
    end)
end

-- ============================================================
-- UI FRAMEWORK
-- ============================================================
local T = {
    bg      = Color3.fromRGB(13, 13, 17),
    panel   = Color3.fromRGB(20, 20, 26),
    row     = Color3.fromRGB(27, 27, 35),
    hover   = Color3.fromRGB(35, 35, 45),
    stroke  = Color3.fromRGB(44, 44, 57),
    text    = Color3.fromRGB(234, 237, 244),
    sub     = Color3.fromRGB(134, 139, 158),
    accent  = Color3.fromRGB(124, 92, 255),
    accent2 = Color3.fromRGB(0, 198, 255),
    danger  = Color3.fromRGB(255, 84, 96),
    good    = Color3.fromRGB(58, 216, 132),
    font    = Enum.Font.Gotham,
    bold    = Enum.Font.GothamBold,
}

local function corner(p, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r or 8)
    c.Parent = p
    return c
end

local function stroke(p, color, th)
    local s = Instance.new("UIStroke")
    s.Color = color or T.stroke
    s.Thickness = th or 1
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    s.Parent = p
    return s
end

local function tween(inst, props, time, style, dir)
    local tw = TweenService:Create(inst,
        TweenInfo.new(time or 0.2, style or Enum.EasingStyle.Quint, dir or Enum.EasingDirection.Out), props)
    tw:Play()
    return tw
end

local function gradient(parent, c1, c2, rot)
    local g = Instance.new("UIGradient")
    g.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, c1),
        ColorSequenceKeypoint.new(1, c2),
    })
    g.Rotation = rot or 0
    g.Parent = parent
    return g
end

local function create_window()
    local gui = Instance.new("ScreenGui")
    gui.Name = "BF_Suite_UI"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    gui.DisplayOrder = 999
    gui.Parent = (gethui and gethui()) or LocalPlayer:WaitForChild("PlayerGui")

    local conns = {}

    local root = Instance.new("Frame")
    root.Size = UDim2.fromOffset(640, 420)
    root.Position = UDim2.new(0.5, -320, 0.5, -210)
    root.BackgroundColor3 = T.bg
    root.BorderSizePixel = 0
    root.ClipsDescendants = true
    root.Parent = gui
    corner(root, 14)
    stroke(root, T.stroke, 1)

    -- header
    local header = Instance.new("Frame")
    header.Size = UDim2.new(1, 0, 0, 58)
    header.BackgroundTransparency = 1
    header.Parent = root

    local logo = Instance.new("Frame")
    logo.Size = UDim2.fromOffset(32, 32)
    logo.Position = UDim2.fromOffset(18, 13)
    logo.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    logo.BorderSizePixel = 0
    logo.Parent = header
    corner(logo, 9)
    gradient(logo, T.accent, T.accent2, 45)

    local logo_txt = Instance.new("TextLabel")
    logo_txt.Size = UDim2.fromScale(1, 1)
    logo_txt.BackgroundTransparency = 1
    logo_txt.Text = "BF"
    logo_txt.TextColor3 = Color3.fromRGB(255, 255, 255)
    logo_txt.Font = T.bold
    logo_txt.TextSize = 15
    logo_txt.Parent = logo

    local title = Instance.new("TextLabel")
    title.Position = UDim2.fromOffset(60, 12)
    title.Size = UDim2.new(0, 300, 0, 18)
    title.BackgroundTransparency = 1
    title.Text = "BLOX FRUITS SUITE"
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.TextColor3 = T.text
    title.Font = T.bold
    title.TextSize = 14
    title.Parent = header

    local sub = Instance.new("TextLabel")
    sub.Position = UDim2.fromOffset(60, 30)
    sub.Size = UDim2.new(0, 300, 0, 16)
    sub.BackgroundTransparency = 1
    sub.Text = "v4.0  ·  safe mode  ·  by smith"
    sub.TextXAlignment = Enum.TextXAlignment.Left
    sub.TextColor3 = T.sub
    sub.Font = T.font
    sub.TextSize = 11
    sub.Parent = header

    -- barra de gradiente animada
    local bar = Instance.new("Frame")
    bar.Size = UDim2.new(1, -36, 0, 2)
    bar.Position = UDim2.new(0, 18, 0, 54)
    bar.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    bar.BorderSizePixel = 0
    bar.Parent = header
    corner(bar, 2)
    local bar_grad = gradient(bar, T.accent, T.accent2, 0)
    table.insert(conns, RunService.RenderStepped:Connect(function()
        if not bar.Parent then return end
        bar_grad.Offset = Vector2.new(math.sin(os.clock() * 0.9) * 0.18, 0)
    end))

    -- botões do header
    local function header_btn(text, x, color)
        local b = Instance.new("TextButton")
        b.Size = UDim2.fromOffset(26, 26)
        b.Position = UDim2.fromOffset(x, 16)
        b.BackgroundColor3 = T.row
        b.BorderSizePixel = 0
        b.Text = text
        b.TextColor3 = color or T.sub
        b.Font = T.bold
        b.TextSize = 14
        b.AutoButtonColor = false
        b.Parent = header
        corner(b, 8)
        b.MouseEnter:Connect(function() tween(b, { BackgroundColor3 = T.hover }, 0.12) end)
        b.MouseLeave:Connect(function() tween(b, { BackgroundColor3 = T.row }, 0.12) end)
        return b
    end

    local minimize_btn = header_btn("–", 552, T.text)
    local close_btn    = header_btn("×", 586, T.danger)

    -- sidebar
    local sidebar = Instance.new("Frame")
    sidebar.Size = UDim2.new(0, 156, 1, -74)
    sidebar.Position = UDim2.fromOffset(14, 64)
    sidebar.BackgroundColor3 = T.panel
    sidebar.BorderSizePixel = 0
    sidebar.Parent = root
    corner(sidebar, 11)
    stroke(sidebar, T.stroke, 1)

    local side_layout = Instance.new("UIListLayout")
    side_layout.Padding = UDim.new(0, 4)
    side_layout.SortOrder = Enum.SortOrder.LayoutOrder
    side_layout.Parent = sidebar

    local side_pad = Instance.new("UIPadding")
    side_pad.PaddingTop = UDim.new(0, 8)
    side_pad.PaddingLeft = UDim.new(0, 8)
    side_pad.PaddingRight = UDim.new(0, 8)
    side_pad.Parent = sidebar

    -- content
    local content = Instance.new("Frame")
    content.Size = UDim2.new(1, -190, 1, -74)
    content.Position = UDim2.fromOffset(180, 64)
    content.BackgroundTransparency = 1
    content.Parent = root

    -- status bar
    local status = Instance.new("Frame")
    status.Size = UDim2.new(1, -36, 0, 26)
    status.Position = UDim2.new(0, 18, 1, -34)
    status.BackgroundColor3 = T.panel
    status.BorderSizePixel = 0
    status.Parent = root
    corner(status, 8)
    stroke(status, T.stroke, 1)

    local status_dot = Instance.new("Frame")
    status_dot.Size = UDim2.fromOffset(6, 6)
    status_dot.Position = UDim2.fromOffset(10, 10)
    status_dot.BackgroundColor3 = T.good
    status_dot.BorderSizePixel = 0
    status_dot.Parent = status
    corner(status_dot, 3)

    local status_txt = Instance.new("TextLabel")
    status_txt.Position = UDim2.fromOffset(24, 0)
    status_txt.Size = UDim2.new(1, -30, 1, 0)
    status_txt.BackgroundTransparency = 1
    status_txt.Text = "pronto"
    status_txt.TextXAlignment = Enum.TextXAlignment.Left
    status_txt.TextColor3 = T.sub
    status_txt.Font = T.font
    status_txt.TextSize = 11
    status_txt.Parent = status

    -- toasts
    local toasts = Instance.new("Frame")
    toasts.Size = UDim2.fromOffset(260, 220)
    toasts.Position = UDim2.new(1, -276, 1, -234)
    toasts.BackgroundTransparency = 1
    toasts.Parent = gui

    local toast_layout = Instance.new("UIListLayout")
    toast_layout.Padding = UDim.new(0, 6)
    toast_layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
    toast_layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    toast_layout.SortOrder = Enum.SortOrder.LayoutOrder
    toast_layout.Parent = toasts

    local function notify(title_txt, body, color)
        local t = Instance.new("Frame")
        t.Size = UDim2.new(1, 0, 0, 48)
        t.BackgroundColor3 = T.panel
        t.BorderSizePixel = 0
        t.BackgroundTransparency = 1
        t.Parent = toasts
        corner(t, 9)
        stroke(t, color or T.accent, 1)

        local accent_line = Instance.new("Frame")
        accent_line.Size = UDim2.new(0, 3, 1, -16)
        accent_line.Position = UDim2.fromOffset(8, 8)
        accent_line.BackgroundColor3 = color or T.accent
        accent_line.BorderSizePixel = 0
        accent_line.Parent = t
        corner(accent_line, 2)

        local tt = Instance.new("TextLabel")
        tt.Position = UDim2.fromOffset(18, 7)
        tt.Size = UDim2.new(1, -26, 0, 16)
        tt.BackgroundTransparency = 1
        tt.Text = title_txt
        tt.TextXAlignment = Enum.TextXAlignment.Left
        tt.TextColor3 = T.text
        tt.Font = T.bold
        tt.TextSize = 12
        tt.Parent = t

        local tb = Instance.new("TextLabel")
        tb.Position = UDim2.fromOffset(18, 24)
        tb.Size = UDim2.new(1, -26, 0, 16)
        tb.BackgroundTransparency = 1
        tb.Text = body
        tb.TextXAlignment = Enum.TextXAlignment.Left
        tb.TextColor3 = T.sub
        tb.Font = T.font
        tb.TextSize = 11
        tb.Parent = t

        t.Position = UDim2.new(0, 20, 0, 0)
        tween(t, { Position = UDim2.new(0, 0, 0, 0), BackgroundTransparency = 0 }, 0.25)
        task.delay(3.5, function()
            if not t.Parent then return end
            tween(t, { Position = UDim2.new(0, 20, 0, 0), BackgroundTransparency = 1 }, 0.2)
            task.wait(0.22)
            if t.Parent then t:Destroy() end
        end)
    end

    -- drag
    local dragging, drag_start, start_pos = false, nil, nil
    header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging, drag_start, start_pos = true, input.Position, root.Position
        end
    end)
    table.insert(conns, UserInputService.InputChanged:Connect(function(input)
        if not dragging then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch then
            local d = input.Position - drag_start
            root.Position = UDim2.new(
                start_pos.X.Scale, start_pos.X.Offset + d.X,
                start_pos.Y.Scale, start_pos.Y.Offset + d.Y)
        end
    end))
    table.insert(conns, UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))

    -- minimizar
    local minimized = false
    minimize_btn.MouseButton1Click:Connect(function()
        minimized = not minimized
        sidebar.Visible = not minimized
        content.Visible = not minimized
        status.Visible = not minimized
        tween(root, { Size = minimized and UDim2.fromOffset(640, 58) or UDim2.fromOffset(640, 420) }, 0.28)
    end)

    -- api
    local api = { gui = gui, root = root, notify = notify }
    local pages = {}

    local function activate(entry)
        for _, p in ipairs(pages) do
            p.page.Visible = false
            tween(p.btn, { BackgroundColor3 = T.panel, TextColor3 = T.sub }, 0.15)
            tween(p.marker, { Size = UDim2.new(0, 3, 0, 0) }, 0.15)
        end
        entry.page.Visible = true
        tween(entry.btn, { BackgroundColor3 = T.row, TextColor3 = T.text }, 0.15)
        tween(entry.marker, { Size = UDim2.new(0, 3, 0, 18) }, 0.18)
    end

    function api.tab(name, order)
        local btn = Instance.new("TextButton")
        btn.Size = UDim2.new(1, 0, 0, 34)
        btn.BackgroundColor3 = T.panel
        btn.BorderSizePixel = 0
        btn.Text = "  " .. name
        btn.TextXAlignment = Enum.TextXAlignment.Left
        btn.TextColor3 = T.sub
        btn.Font = T.font
        btn.TextSize = 12
        btn.AutoButtonColor = false
        btn.LayoutOrder = order or 0
        btn.Parent = sidebar
        corner(btn, 8)

        local marker = Instance.new("Frame")
        marker.Size = UDim2.new(0, 3, 0, 0)
        marker.Position = UDim2.fromOffset(0, 17)
        marker.BackgroundColor3 = T.accent
        marker.BorderSizePixel = 0
        marker.Parent = btn
        corner(marker, 2)

        local page = Instance.new("ScrollingFrame")
        page.Size = UDim2.fromScale(1, 1)
        page.BackgroundTransparency = 1
        page.BorderSizePixel = 0
        page.ScrollBarThickness = 3
        page.ScrollBarImageColor3 = T.stroke
        page.CanvasSize = UDim2.new(0, 0, 0, 0)
        page.AutomaticCanvasSize = Enum.AutomaticSize.Y
        page.Visible = false
        page.Parent = content

        local page_layout = Instance.new("UIListLayout")
        page_layout.Padding = UDim.new(0, 6)
        page_layout.SortOrder = Enum.SortOrder.LayoutOrder
        page_layout.Parent = page

        local page_pad = Instance.new("UIPadding")
        page_pad.PaddingRight = UDim.new(0, 6)
        page_pad.PaddingBottom = UDim.new(0, 8)
        page_pad.Parent = page

        local entry = { btn = btn, page = page, marker = marker }
        table.insert(pages, entry)

        btn.MouseButton1Click:Connect(function() activate(entry) end)

        local tab_api = { page = page }

        function tab_api.section(label, order)
            local head = Instance.new("TextLabel")
            head.Size = UDim2.new(1, 0, 0, 22)
            head.BackgroundTransparency = 1
            head.Text = string.upper(label)
            head.TextXAlignment = Enum.TextXAlignment.Left
            head.TextColor3 = T.sub
            head.Font = T.bold
            head.TextSize = 10
            head.LayoutOrder = order or 0
            head.Parent = page

            local sec = {}

            function sec.toggle(opts)
                local row = Instance.new("Frame")
                row.Size = UDim2.new(1, 0, 0, 42)
                row.BackgroundColor3 = T.row
                row.BorderSizePixel = 0
                row.LayoutOrder = opts.order or 0
                row.Parent = page
                corner(row, 9)

                local lbl = Instance.new("TextLabel")
                lbl.Position = UDim2.fromOffset(12, 0)
                lbl.Size = UDim2.new(1, -80, 1, 0)
                lbl.BackgroundTransparency = 1
                lbl.Text = opts.name
                lbl.TextXAlignment = Enum.TextXAlignment.Left
                lbl.TextColor3 = T.text
                lbl.Font = T.font
                lbl.TextSize = 12
                lbl.Parent = row

                local pill = Instance.new("Frame")
                pill.Size = UDim2.fromOffset(40, 22)
                pill.Position = UDim2.new(1, -52, 0.5, -11)
                pill.BackgroundColor3 = opts.default and T.accent or T.hover
                pill.BorderSizePixel = 0
                pill.Parent = row
                corner(pill, 11)

                local knob = Instance.new("Frame")
                knob.Size = UDim2.fromOffset(16, 16)
                knob.Position = opts.default and UDim2.new(1, -19, 0, 3) or UDim2.fromOffset(3, 3)
                knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
                knob.BorderSizePixel = 0
                knob.Parent = pill
                corner(knob, 8)

                local state = opts.default and true or false

                local function paint()
                    tween(pill, { BackgroundColor3 = state and T.accent or T.hover }, 0.18)
                    tween(knob, { Position = state and UDim2.new(1, -19, 0, 3) or UDim2.fromOffset(3, 3) },
                        0.2, Enum.EasingStyle.Back)
                end

                local hit = Instance.new("TextButton")
                hit.Size = UDim2.fromScale(1, 1)
                hit.BackgroundTransparency = 1
                hit.Text = ""
                hit.Parent = row

                hit.MouseEnter:Connect(function() tween(row, { BackgroundColor3 = T.hover }, 0.12) end)
                hit.MouseLeave:Connect(function() tween(row, { BackgroundColor3 = T.row }, 0.12) end)
                hit.MouseButton1Click:Connect(function()
                    state = not state
                    paint()
                    if opts.callback then
                        local ok, err = pcall(opts.callback, state)
                        if not ok then warn("[BF] toggle " .. opts.name .. ": " .. tostring(err)) end
                    end
                end)

                paint()
                return row
            end

            function sec.button(opts)
                local btn = Instance.new("TextButton")
                btn.Size = UDim2.new(1, 0, 0, 38)
                btn.BackgroundColor3 = T.row
                btn.BorderSizePixel = 0
                btn.Text = opts.name
                btn.TextColor3 = T.text
                btn.Font = T.bold
                btn.TextSize = 12
                btn.AutoButtonColor = false
                btn.LayoutOrder = opts.order or 0
                btn.Parent = page
                corner(btn, 9)

                btn.MouseEnter:Connect(function() tween(btn, { BackgroundColor3 = T.hover }, 0.12) end)
                btn.MouseLeave:Connect(function() tween(btn, { BackgroundColor3 = T.row }, 0.12) end)
                btn.MouseButton1Click:Connect(function()
                    if opts.callback then
                        local ok, err = pcall(opts.callback)
                        if not ok then warn("[BF] button " .. opts.name .. ": " .. tostring(err)) end
                    end
                end)
                return btn
            end

            function sec.slider(opts)
                local row = Instance.new("Frame")
                row.Size = UDim2.new(1, 0, 0, 54)
                row.BackgroundColor3 = T.row
                row.BorderSizePixel = 0
                row.LayoutOrder = opts.order or 0
                row.Parent = page
                corner(row, 9)

                local lbl = Instance.new("TextLabel")
                lbl.Position = UDim2.fromOffset(12, 7)
                lbl.Size = UDim2.new(1, -70, 0, 16)
                lbl.BackgroundTransparency = 1
                lbl.Text = opts.name
                lbl.TextXAlignment = Enum.TextXAlignment.Left
                lbl.TextColor3 = T.text
                lbl.Font = T.font
                lbl.TextSize = 12
                lbl.Parent = row

                local val_lbl = Instance.new("TextLabel")
                val_lbl.Position = UDim2.new(1, -60, 0, 7)
                val_lbl.Size = UDim2.fromOffset(48, 16)
                val_lbl.BackgroundTransparency = 1
                val_lbl.Text = tostring(opts.default or opts.min)
                val_lbl.TextXAlignment = Enum.TextXAlignment.Right
                val_lbl.TextColor3 = T.accent2
                val_lbl.Font = T.bold
                val_lbl.TextSize = 12
                val_lbl.Parent = row

                local track = Instance.new("Frame")
                track.Size = UDim2.new(1, -24, 0, 5)
                track.Position = UDim2.new(0, 12, 0, 36)
                track.BackgroundColor3 = T.hover
                track.BorderSizePixel = 0
                track.Parent = row
                corner(track, 3)

                local fill = Instance.new("Frame")
                fill.Size = UDim2.new(0, 0, 1, 0)
                fill.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
                fill.BorderSizePixel = 0
                fill.Parent = track
                corner(fill, 3)
                gradient(fill, T.accent, T.accent2, 0)

                local knob = Instance.new("Frame")
                knob.Size = UDim2.fromOffset(14, 14)
                knob.AnchorPoint = Vector2.new(0.5, 0.5)
                knob.Position = UDim2.new(0, 0, 0.5, 0)
                knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
                knob.BorderSizePixel = 0
                knob.Parent = track
                corner(knob, 7)

                local value = opts.default or opts.min
                local dragging_slider = false

                local function apply(v, fire)
                    value = math.clamp(v, opts.min, opts.max)
                    local a = (value - opts.min) / (opts.max - opts.min)
                    fill.Size = UDim2.new(a, 0, 1, 0)
                    knob.Position = UDim2.new(a, 0, 0.5, 0)
                    val_lbl.Text = tostring(math.floor(value * 10 + 0.5) / 10)
                    if fire and opts.callback then
                        local ok, err = pcall(opts.callback, value)
                        if not ok then warn("[BF] slider: " .. tostring(err)) end
                    end
                end

                local hit = Instance.new("TextButton")
                hit.Size = UDim2.new(1, 0, 0, 22)
                hit.Position = UDim2.new(0, 0, 0, 27)
                hit.BackgroundTransparency = 1
                hit.Text = ""
                hit.Parent = row

                hit.MouseButton1Down:Connect(function() dragging_slider = true end)
                table.insert(conns, UserInputService.InputEnded:Connect(function(input)
                    if input.UserInputType == Enum.UserInputType.MouseButton1
                        or input.UserInputType == Enum.UserInputType.Touch then
                        dragging_slider = false
                    end
                end))
                table.insert(conns, UserInputService.InputChanged:Connect(function(input)
                    if not dragging_slider then return end
                    if input.UserInputType ~= Enum.UserInputType.MouseMovement
                        and input.UserInputType ~= Enum.UserInputType.Touch then return end
                    local abs, size = track.AbsolutePosition, track.AbsoluteSize
                    local rel = (input.Position.X - abs.X) / math.max(size.X, 1)
                    apply(opts.min + rel * (opts.max - opts.min), true)
                end))

                apply(value, false)
                return row
            end

            return sec
        end

        return tab_api
    end

    function api.select(index)
        if pages[index] then activate(pages[index]) end
    end

    function api.set_status(text, color)
        status_txt.Text = text
        status_dot.BackgroundColor3 = color or T.good
    end

    close_btn.MouseButton1Click:Connect(function()
        if getgenv().BF_SUITE_UNLOAD then getgenv().BF_SUITE_UNLOAD() end
    end)

    function api.destroy()
        for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
        conns = {}
        gui:Destroy()
    end

    return api
end

-- ============================================================
-- ESP
-- ============================================================
local esp_state = {}
local function destroy_esp(inst)
    local s = esp_state[inst]
    if not s then return end
    pcall(function() s.hl:Destroy() end)
    pcall(function() s.bb:Destroy() end)
    esp_state[inst] = nil
end

local function create_esp(inst, color, text)
    local hl = Instance.new("Highlight")
    hl.Name = "BF_ESP"
    hl.Adornee = inst
    hl.FillColor = color
    hl.OutlineColor = color
    hl.FillTransparency = 0.65
    hl.OutlineTransparency = 0.1
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    hl.Parent = inst

    local bb = Instance.new("BillboardGui")
    bb.Name = "BF_ESP_LABEL"
    bb.Size = UDim2.fromOffset(140, 26)
    bb.StudsOffset = Vector3.new(0, 3.2, 0)
    bb.AlwaysOnTop = true
    bb.Parent = inst

    local lbl = Instance.new("TextLabel")
    lbl.Size = UDim2.fromScale(1, 1)
    lbl.BackgroundTransparency = 1
    lbl.TextColor3 = color
    lbl.TextStrokeTransparency = 0.35
    lbl.TextScaled = true
    lbl.Font = T.bold
    lbl.Text = text
    lbl.Parent = bb

    esp_state[inst] = { hl = hl, bb = bb, label = lbl }
end

local function sync_esp(desired)
    for inst in pairs(esp_state) do
        if not desired[inst] then destroy_esp(inst) end
    end
    for inst, data in pairs(desired) do
        local s = esp_state[inst]
        if s then
            if s.label.Text ~= data.text then s.label.Text = data.text end
        else
            create_esp(inst, data.color, data.text)
        end
    end
end

local function esp_pass()
    local _, hrp = get_char()
    local desired = {}
    if not hrp then sync_esp(desired); return end

    if CONFIG.esp_enemies then
        for _, e in ipairs(cached("enemies", collect_enemies)) do
            local d = dist(hrp.Position, e.pos)
            if d <= CONFIG.render_distance then
                desired[e.model] = { color = T.danger,
                    text = string.format("%s  %dm", e.model.Name, math.floor(d)) }
            end
        end
    end
    if CONFIG.esp_chests then
        for _, c in ipairs(get_chests()) do
            local d = dist(hrp.Position, c.pos)
            if d <= CONFIG.chest_radius then
                desired[c.model] = { color = Color3.fromRGB(255, 200, 60),
                    text = string.format("Chest  %dm", math.floor(d)) }
            end
        end
    end
    if CONFIG.esp_fruits then
        for _, f in ipairs(get_fruits()) do
            local d = dist(hrp.Position, f.pos)
            if d <= CONFIG.fruit_radius then
                desired[f.model] = { color = T.accent2,
                    text = string.format("%s  %dm", f.model.Name, math.floor(d)) }
            end
        end
    end

    sync_esp(desired)
end

-- ============================================================
-- COMBATE / FARM
-- ============================================================
local function fast_attack()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton1(Vector2.new(0, 0), Camera.CFrame)
    end)
end

local function attack_pass()
    local _, hrp = get_char()
    if not hrp then return end
    local target = nearest(cached("enemies", collect_enemies), hrp.Position, CONFIG.attack_radius)
    if not target then return end
    pcall(function()
        local flat = Vector3.new(target.pos.X, hrp.Position.Y, target.pos.Z)
        hrp.CFrame = CFrame.lookAt(hrp.Position, flat)
    end)
    fast_attack()
end

local function bring_pass()
    local _, hrp = get_char()
    if not hrp then return end
    local moved = 0
    for _, e in ipairs(cached("enemies", collect_enemies)) do
        if moved >= CONFIG.bring_max then break end
        local d = dist(hrp.Position, e.pos)
        if d < CONFIG.bring_radius and d > 10 then
            pcall(function() e.hrp.CFrame = CFrame.new(hrp.Position + Vector3.new(0, 2, 0)) end)
            moved = moved + 1
        end
    end
end

local QUESTS = {
    { min = 1,   name = "Bandit",        lvl = 1   },
    { min = 15,  name = "Monkey",        lvl = 15  },
    { min = 30,  name = "Bloxburg",      lvl = 30  },
    { min = 60,  name = "Pirate",        lvl = 60  },
    { min = 90,  name = "Brute",         lvl = 90  },
    { min = 120, name = "Desert Bandit", lvl = 120 },
    { min = 190, name = "Snow Bandit",   lvl = 190 },
    { min = 275, name = "Marine",        lvl = 275 },
    { min = 375, name = "Sky Bandit",    lvl = 375 },
    { min = 450, name = "Fountain City", lvl = 450 },
}

local quest_state = { last = 0, level = -1 }
local stats_state = { last_level = -1, pending = 0 }

local function current_quest(level)
    local pick = QUESTS[1]
    for _, q in ipairs(QUESTS) do
        if level >= q.min then pick = q end
    end
    return pick
end

local function quest_pass()
    local level = invoke(Remotes.F, "cousin", "Cousin", "Check")
    if type(level) ~= "number" then return end
    local now = os.clock()
    if level == quest_state.level and now - quest_state.last < CONFIG.quest_cooldown then return end
    local q = current_quest(level)
    invoke(Remotes.F, "startquest", "StartQuest", q.name, q.lvl)
    quest_state.last, quest_state.level = now, level
end

local function stats_pass()
    local level = invoke(Remotes.F, "cousin", "Cousin", "Check")
    if type(level) ~= "number" then return end
    if stats_state.last_level < 0 then stats_state.last_level = level; return end
    if level > stats_state.last_level then
        stats_state.pending = stats_state.pending + (level - stats_state.last_level) * 3
        stats_state.last_level = level
    end
    if stats_state.pending <= 0 then return end
    if not rate_ok("addpoint", CONFIG.stats_cooldown) then return end
    invoke(Remotes.F, "addpoint", "AddPoint", CONFIG.stat_target, 1)
    stats_state.pending = stats_state.pending - 1
end

local function farm_pass()
    local _, hrp = get_char()
    if not hrp then return end
    local target = nearest(cached("enemies", collect_enemies), hrp.Position, CONFIG.render_distance)
    if target and dist(hrp.Position, target.pos) > CONFIG.attack_radius then
        move_to(target.pos)
    end
end

local function chest_pass()
    local _, hrp = get_char()
    if not hrp then return end
    local chest = nearest(get_chests(), hrp.Position, CONFIG.chest_radius)
    if not chest then return end
    if dist(hrp.Position, chest.pos) < 12 then
        local prompt = chest.model:FindFirstChildWhichIsA("ProximityPrompt", true)
        if prompt and fireproximityprompt then pcall(fireproximityprompt, prompt) end
    else
        move_to(chest.pos)
    end
end

local function fruit_pass()
    local _, hrp = get_char()
    if not hrp then return end
    local fruit = nearest(get_fruits(), hrp.Position, CONFIG.fruit_radius)
    if not fruit then return end
    if dist(hrp.Position, fruit.pos) < 12 then
        local prompt = fruit.model:FindFirstChildWhichIsA("ProximityPrompt", true)
        if prompt and fireproximityprompt then pcall(fireproximityprompt, prompt) end
    else
        move_to(fruit.pos)
    end
end

-- ============================================================
-- UI BUILD
-- ============================================================
local win = create_window()

local farm_tab     = win:tab("Farm", 1)
local visual_tab   = win:tab("Visual", 2)
local player_tab   = win:tab("Player", 3)
local settings_tab = win:tab("Settings", 4)

local f1 = farm_tab:section("Automação")
f1.toggle({ name = "Auto Farm", default = CONFIG.auto_farm, order = 1, callback = function(s)
    CONFIG.auto_farm = s; save_config()
    win.notify("Auto Farm", s and "ativado" or "desativado", s and T.good or T.sub)
end })
f1.toggle({ name = "Auto Quest", default = CONFIG.auto_quest, order = 2, callback = function(s)
    CONFIG.auto_quest = s; save_config()
end })
f1.toggle({ name = "Auto Chest", default = CONFIG.auto_chest, order = 3, callback = function(s)
    CONFIG.auto_chest = s; save_config()
end })
f1.toggle({ name = "Auto Fruit", default = CONFIG.auto_fruit, order = 4, callback = function(s)
    CONFIG.auto_fruit = s; save_config()
end })
f1.toggle({ name = "Auto Attack", default = CONFIG.auto_attack, order = 5, callback = function(s)
    CONFIG.auto_attack = s; save_config()
end })

local f2 = farm_tab:section("Arriscado", 100)
f2.toggle({ name = "Bring Mobs", default = CONFIG.bring_mobs, order = 1, callback = function(s)
    CONFIG.bring_mobs = s; save_config()
    win.notify("Bring Mobs", s and "ligado — superfície de ban alta" or "desligado", T.danger)
end })

local v1 = visual_tab:section("ESP")
v1.toggle({ name = "Inimigos", default = CONFIG.esp_enemies, order = 1, callback = function(s)
    CONFIG.esp_enemies = s; save_config()
end })
v1.toggle({ name = "Baús", default = CONFIG.esp_chests, order = 2, callback = function(s)
    CONFIG.esp_chests = s; save_config()
end })
v1.toggle({ name = "Frutas", default = CONFIG.esp_fruits, order = 3, callback = function(s)
    CONFIG.esp_fruits = s; save_config()
end })

local v2 = visual_tab:section("Ajustes", 100)
v2.slider({ name = "Distância de render", min = 100, max = 800, default = CONFIG.render_distance, order = 1,
    callback = function(v) CONFIG.render_distance = v; save_config() end })

local p1 = player_tab:section("Personagem")
p1.slider({ name = "WalkSpeed", min = 16, max = 80, default = CONFIG.walk_speed, order = 1,
    callback = function(v)
        CONFIG.walk_speed = v
        local _, _, hum = get_char()
        if hum and CONFIG.safe_mode then hum.WalkSpeed = v end
        save_config()
    end })
p1.toggle({ name = "Auto Stats", default = CONFIG.auto_stats, order = 2, callback = function(s)
    CONFIG.auto_stats = s; save_config()
end })
p1.toggle({ name = "Anti AFK", default = CONFIG.anti_afk, order = 3, callback = function(s)
    CONFIG.anti_afk = s; save_config()
end })

local s1 = settings_tab:section("Modo")
s1.toggle({ name = "Safe Mode (walk)", default = CONFIG.safe_mode, order = 1, callback = function(s)
    CONFIG.safe_mode = s; save_config()
    win.notify("Modo", s and "seguro — movimento por walk" or "rápido — teleporte",
        s and T.good or T.danger)
end })
s1.toggle({ name = "Watchdog de sessão", default = CONFIG.watchdog_enabled, order = 2, callback = function(s)
    CONFIG.watchdog_enabled = s; save_config()
end })
s1.button({ name = "Diagnóstico", order = 3, callback = function()
    local ok_remotes = resolve_remotes()
    local _, hrp = get_char()
    print("[BF v4] remotes:", ok_remotes and "ok" or "FALHOU")
    print("[BF v4] Enemies:", workspace:FindFirstChild("Enemies") and "ok" or "ausente")
    print("[BF v4] personagem:", hrp and "ok" or "ausente")
    win.notify("Diagnóstico", ok_remotes and "remotes ok" or "remote não resolvido",
        ok_remotes and T.good or T.danger)
end })
s1.button({ name = "Fechar script", order = 4, callback = function()
    if getgenv().BF_SUITE_UNLOAD then getgenv().BF_SUITE_UNLOAD() end
end })

win:select(1)

-- ============================================================
-- WATCHDOG + LOOPS
-- ============================================================
local session = { start = os.clock(), paused = false }

local function watchdog_pass()
    if not CONFIG.watchdog_enabled or session.paused then return end
    if os.clock() - session.start > CONFIG.session_limit_min * 60 then
        session.paused = true
        for _, k in ipairs({ "auto_farm", "auto_quest", "auto_chest", "auto_fruit",
                              "auto_attack", "bring_mobs", "auto_stats" }) do
            CONFIG[k] = false
        end
        win.notify("Pausa de segurança", "sessão longa — toggles desligados", T.danger)
        win:set_status("pausado pelo watchdog", T.danger)
    end
end

local threads = {}
local function spawn_loop(name, fn)
    threads[name] = true
    task.spawn(function()
        while threads[name] and getgenv().BF_SUITE_ALIVE do
            local ok, wait_t = pcall(fn)
            if not ok then
                warn("[BF] " .. name .. ": " .. tostring(wait_t))
                wait_t = 1
            end
            task.wait(tonumber(wait_t) or 0.2)
        end
    end)
end

spawn_loop("main", function()
    watchdog_pass()
    if CONFIG.auto_quest then quest_pass() end
    if CONFIG.auto_farm then farm_pass() end
    if CONFIG.auto_chest then chest_pass() end
    if CONFIG.auto_fruit then fruit_pass() end
    if CONFIG.bring_mobs then bring_pass() end
    if CONFIG.auto_stats then stats_pass() end
    win:set_status(string.format("sessão %dm  ·  %s",
        math.floor((os.clock() - session.start) / 60),
        CONFIG.safe_mode and "safe" or "fast"),
        session.paused and T.danger or T.good)
    return jitter(CONFIG.tick_rate)
end)

spawn_loop("attack", function()
    if CONFIG.auto_attack then attack_pass() end
    return jitter(CONFIG.attack_rate)
end)

spawn_loop("esp", function()
    esp_pass()
    return jitter(CONFIG.esp_refresh)
end)

local idle_conn = LocalPlayer.Idled:Connect(function()
    if not CONFIG.anti_afk then return end
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new(0, 0))
    end)
end)

-- ============================================================
-- UNLOAD
-- ============================================================
getgenv().BF_SUITE_UNLOAD = function()
    getgenv().BF_SUITE_ALIVE = false
    for k in pairs(threads) do threads[k] = false end
    pcall(function() idle_conn:Disconnect() end)
    for inst in pairs(esp_state) do destroy_esp(inst) end
    pcall(function() win.destroy() end)
    getgenv().BF_SUITE_UNLOAD = nil
end

-- ============================================================
-- ABERTURA
-- ============================================================
local final_size = win.root.Size
win.root.Size = UDim2.fromOffset(final_size.X.Offset, 0)
tween(win.root, { Size = final_size }, 0.35, Enum.EasingStyle.Back)

local ok_remotes = resolve_remotes()
win.notify("BF Suite v4.0", ok_remotes and "carregado" or "remote não resolvido",
    ok_remotes and T.good or T.danger)
