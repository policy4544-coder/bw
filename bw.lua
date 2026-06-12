--[[
    no name. black & white. simple.

    integrity contract (do not break):
      - ZERO metamethod hooks. no hookmetamethod(__namecall/__index), no hookfunction,
        no getrawmetatable/setreadonly. da hood detects these (even through newcclosure).
      - only ever: RBXScriptSignal connections, direct Remote:FireServer, property reads,
        Camera CFrame (client-owned), Drawing/ScreenGui rendering.
      - SILENT AIM is server-sided: it fires da hood's gun damage remote AT the locked
        target (no hook on your mouse). this needs your build's gun remote + arg layout,
        which is obfuscated -> paste it into the SILENT REMOTE CONFIG block below. the
        [dump remotes] button lists every ReplicatedStorage remote to the console.

    toggle menu : RightShift
    unload      : End
]]

if getgenv and getgenv().__bw_active then
    return getgenv().__bw_unload and getgenv().__bw_unload()
end

----------------------------------------------------------------------
-- services
----------------------------------------------------------------------
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService     = game:GetService("TweenService")
local GuiService       = game:GetService("GuiService")
local Workspace        = game:GetService("Workspace")
local ReplicatedStorage= game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local Camera      = Workspace.CurrentCamera

----------------------------------------------------------------------
-- executor compat
----------------------------------------------------------------------
local function getGuiParent()
    local ok, hui = pcall(function() return gethui() end)
    if ok and hui then return hui end
    return game:GetService("CoreGui")
end

local function protect(gui)
    pcall(function()
        if syn and syn.protect_gui then syn.protect_gui(gui) end
    end)
    pcall(function()
        if protectgui then protectgui(gui) end
    end)
end

local hasDrawing = (Drawing ~= nil)

----------------------------------------------------------------------
-- cleanup registry  (so End fully removes everything)
----------------------------------------------------------------------
local Bin = { conns = {}, draws = {}, insts = {}, fns = {} }

local function keepConn(c) Bin.conns[#Bin.conns + 1] = c; return c end
local function keepDraw(d) Bin.draws[#Bin.draws + 1] = d; return d end
local function keepInst(i) Bin.insts[#Bin.insts + 1] = i; return i end
local function onUnload(f) Bin.fns[#Bin.fns + 1] = f end

local unloaded = false
local function unload()
    if unloaded then return end
    unloaded = true
    for _, f in ipairs(Bin.fns) do pcall(f) end  -- restore game-state first (e.g. hitboxes)
    for _, c in ipairs(Bin.conns) do pcall(function() c:Disconnect() end) end
    for _, d in ipairs(Bin.draws) do pcall(function() d.Visible = false; d:Remove() end) end
    for _, i in ipairs(Bin.insts) do pcall(function() i:Destroy() end) end
    if getgenv then getgenv().__bw_active = nil; getgenv().__bw_unload = nil end
end

if getgenv then
    getgenv().__bw_active = true
    getgenv().__bw_unload = unload
end

----------------------------------------------------------------------
-- palette  (strictly grayscale)
----------------------------------------------------------------------
local C = {
    bg     = Color3.fromRGB(8, 8, 8),
    panel  = Color3.fromRGB(14, 14, 14),
    stroke = Color3.fromRGB(38, 38, 38),
    txt    = Color3.fromRGB(236, 236, 236),
    dim    = Color3.fromRGB(110, 110, 110),
    dimmer = Color3.fromRGB(64, 64, 64),
    white  = Color3.fromRGB(255, 255, 255),
    knobOff= Color3.fromRGB(90, 90, 90),
}

-- tween presets
local function tw(t, style, dir)
    return TweenInfo.new(t, style or Enum.EasingStyle.Quart, dir or Enum.EasingDirection.Out)
end
local T_FAST   = tw(0.14, Enum.EasingStyle.Sine)               -- color / hover, gentle
local T_MED    = tw(0.30, Enum.EasingStyle.Quint)              -- general motion, soft tail
local T_SLOW   = tw(0.52, Enum.EasingStyle.Quint)              -- big reveals
local T_SPRING = tw(0.46, Enum.EasingStyle.Back)              -- tactile overshoot (toggles, menu)
local T_SNAP   = tw(0.34, Enum.EasingStyle.Back)              -- quick overshoot (knob)

local function tween(obj, info, props)
    local t = TweenService:Create(obj, info, props)
    t:Play()
    return t
end

-- per-frame follow registry: each entry is a function(dt) that eases something
-- toward its live target. driven by the render loop -> frame-rate-independent,
-- liquid motion that responds instantly but visually catches up smoothly.
local frameFollows = {}
local function addFollow(fn) frameFollows[#frameFollows + 1] = fn end
-- exponential smoothing factor that's stable across framerates
local function smooth(cur, target, dt, speed)
    return cur + (target - cur) * (1 - math.exp(-(speed or 14) * dt))
end

----------------------------------------------------------------------
-- small instance helpers
----------------------------------------------------------------------
local function new(class, props, parent)
    local o = Instance.new(class)
    if props then
        for k, v in pairs(props) do o[k] = v end
    end
    if parent then o.Parent = parent end
    return o
end

local function corner(obj, r)
    new("UICorner", { CornerRadius = UDim.new(0, r or 6) }, obj)
end

local function stroke(obj, col, th, trans)
    return new("UIStroke", {
        Color = col or C.stroke,
        Thickness = th or 1,
        Transparency = trans or 0,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    }, obj)
end

----------------------------------------------------------------------
-- geometry helpers
----------------------------------------------------------------------
local function guiInset()
    local ok, top = pcall(function() return GuiService:GetGuiInset() end)
    if ok and top then return top end
    return Vector2.new(0, 36)
end

-- cached once per frame (avoids a pcall per projected point) and refreshed in the render loop
local screenInset = guiInset()

-- world -> full-screen space (matches Drawing + UIS:GetMouseLocation)
-- 3rd return is depth: > 0 means in front of the camera. Gate visuals on depth, NOT the
-- onscreen bool, so targets at the screen edge don't flicker and behind-camera points
-- (which extrapolate to wild coordinates) are rejected cleanly.
local function worldToScreen(pos)
    local v = Camera:WorldToViewportPoint(pos)
    return Vector2.new(v.X + screenInset.X, v.Y + screenInset.Y), (v.Z > 0), v.Z
end

local function mousePos()
    return UserInputService:GetMouseLocation()
end

local function getChar(plr)
    return plr and plr.Character
end
local function getHum(plr)
    local ch = getChar(plr)
    return ch and ch:FindFirstChildOfClass("Humanoid")
end
local function alive(plr)
    local h = getHum(plr)
    return h and h.Health > 0
end

local PART_MAP = { head = "Head", torso = "Torso", root = "HumanoidRootPart" }
local function getPart(plr, key)
    local ch = getChar(plr)
    if not ch then return nil end
    local want = PART_MAP[key] or "HumanoidRootPart"
    local p = ch:FindFirstChild(want)
    if p then return p end
    -- fallbacks across R6/R15
    return ch:FindFirstChild("HumanoidRootPart")
        or ch:FindFirstChild("UpperTorso")
        or ch:FindFirstChild("Head")
end

local function visibleTo(targetChar, fromPos, toPos)
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local ignore = { Camera }
    if getChar(LocalPlayer) then ignore[#ignore + 1] = getChar(LocalPlayer) end
    params.FilterDescendantsInstances = ignore
    local res = Workspace:Raycast(fromPos, (toPos - fromPos), params)
    if not res then return true end
    return res.Instance and res.Instance:IsDescendantOf(targetChar)
end

-- closest player to cursor within a screen-space fov radius
local function getClosest(fov, teamCheck, partKey, wallCheck, maxdist)
    local best, bestDist = nil, fov
    local m = mousePos()
    local origin = Camera.CFrame.Position
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and alive(plr) then
            if not (teamCheck and LocalPlayer.Team and plr.Team == LocalPlayer.Team) then
                local part = getPart(plr, partKey)
                if part and (not maxdist or (origin - part.Position).Magnitude <= maxdist) then
                    local sv, on = worldToScreen(part.Position)
                    if on then
                        local d = (sv - m).Magnitude
                        if d < bestDist then
                            local ok = true
                            if wallCheck then
                                ok = visibleTo(plr.Character, origin, part.Position)
                            end
                            if ok then best, bestDist = plr, d end
                        end
                    end
                end
            end
        end
    end
    return best
end

----------------------------------------------------------------------
-- state
----------------------------------------------------------------------
local S = {
    lock = {
        on = false, key = Enum.KeyCode.E, hold = true, toggleState = false,
        smooth = 0.55, part = "head", fov = 110, team = false, wall = false,
        showFov = true, maxdist = 1500, sticky = true, predict = 0.0,
        line = false, marker = false, target = nil,
    },
    silent = {
        on = false, fov = 90, part = "head", team = false, wall = false, showFov = true,
        hitchance = 100, predict = 0.0, autofire = false, autofireDelay = 0.10, maxdist = 2000,
        tracer = false, tracerFrom = 1, marker = true,
    },
    hitbox = {
        on = false, size = 8, part = "root", mode = 1,   -- mode: 1 all, 2 closest, 3 aimed
        fov = 140, cancollide = false, transparency = 0.7, team = false,
        maxdist = 2000, refresh = 0.10,
    },
    antilock  = { on = false, mode = 1, intensity = 3, rate = 0.05 }, -- mode: 1 offset, 2 jitter
    antiaim   = { on = false, mode = 1, rate = 0.10 },               -- mode: 1 random, 2 spin
    aimview   = { on = false, length = 12, thickness = 1, enemyOnly = true, transparency = 0.20 },
    esp       = { box = false, outline = true, filled = false, name = false, nameType = 1,
                  dist = false, health = false, tracer = false, tracerFrom = 1,
                  team = false, maxdist = 2000, textsize = 13 },
}

----------------------------------------------------------------------
-- remote discovery (best-effort, no hooks). populated on load.
----------------------------------------------------------------------
local Net = { combat = nil, camera = nil, remotes = {} }

local function discoverRemotes()
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if d:IsA("RemoteEvent") then
            Net.remotes[#Net.remotes + 1] = d
            local n = string.lower(d.Name)
            if not Net.combat and (n == "mainevent" or n:find("combat") or n:find("shoot") or n:find("hit")) then
                Net.combat = d
            end
            if not Net.camera and (n:find("camera") or n:find("aim") or n:find("look")) then
                Net.camera = d
            end
        end
    end
end

discoverRemotes()  -- run now so the camera listener (set up below) sees a populated Net

-- side-button bridge state (forward-declared; populated by pollMouseBridge in the render loop)
local mb4Down, mb5Down, mbBridgeLive = false, false, false
local mb4Pressed, mb5Pressed = false, false   -- rising edges, consumed each frame
local mbListenCapture = nil                    -- set by a keybind currently listening for a mouse button

-- ============================================================================
-- SILENT REMOTE CONFIG  — EDIT THIS to make silent aim land shots
--
-- Da Hood's gun damage is a RemoteEvent. There's no universal signature (it's
-- obfuscated + changes per update), so you paste your build's call here:
--   1. run the script, open the [silent aim] tab, click "dump remotes" (or read
--      the console) to see every remote name.
--   2. with your executor's remote spy, fire ONE real shot and copy the call.
--   3. fill GUN_FIRE below: fire the remote, substituting the locked target.
--      `part` is the target's body part (BasePart); `plr` is the target Player.
--
-- Leave it as-is and silent aim stays inert (it won't fake-work). No hooks here.
-- ============================================================================
local GUN_CONFIGURED = false   -- set true once you've filled GUN_FIRE
local function GUN_FIRE(plr, part)
    -- EXAMPLE (replace with your captured call), e.g.:
    --   local r = game:GetService("ReplicatedStorage"):FindFirstChild("MainEvent")
    --   r:FireServer("Shoot", part, part.Position, plr.Character)
    -- return after firing.
end

-- forward decl: defined in the silent-aim section, called by the silent tab button
local dumpRemotes

----------------------------------------------------------------------
-- UI library  (minimal, animated)
----------------------------------------------------------------------
local function randName(len)
    local s = ""
    for _ = 1, (len or 12) do s = s .. string.char(math.random(97, 122)) end
    return s
end

local ScreenGui = new("ScreenGui", {
    Name = randName(12), -- randomized; no visible title anywhere in the UI
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    IgnoreGuiInset = true,
})
protect(ScreenGui)
ScreenGui.Parent = getGuiParent()
keepInst(ScreenGui)

-- outer canvas group so the whole window fades as one
local WIN_W, WIN_H = 640, 484
local TOPBAR, SIDEW = 40, 168
local Root = new("CanvasGroup", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(WIN_W, WIN_H),
    BackgroundColor3 = C.bg,
    BackgroundTransparency = 0,
    GroupTransparency = 1,
    BorderSizePixel = 0,
}, ScreenGui)
corner(Root, 12)
stroke(Root, C.stroke, 1, 0)

-- thin top drag strip (no title text — nameless)
local DragBar = new("Frame", {
    Size = UDim2.new(1, 0, 0, TOPBAR),
    BackgroundTransparency = 1,
}, Root)
local grip = new("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.new(0.5, 0, 0.5, 0),
    Size = UDim2.fromOffset(40, 3),
    BackgroundColor3 = C.dimmer,
    BorderSizePixel = 0,
}, DragBar)
corner(grip, 2)

-- sidebar
local Side = new("Frame", {
    Position = UDim2.fromOffset(0, TOPBAR),
    Size = UDim2.new(0, SIDEW, 1, -TOPBAR),
    BackgroundTransparency = 1,
}, Root)
new("UIListLayout", {
    Padding = UDim.new(0, 3),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, Side)
new("UIPadding", {
    PaddingTop = UDim.new(0, 8),
    PaddingLeft = UDim.new(0, 12),
    PaddingRight = UDim.new(0, 8),
}, Side)

-- vertical divider
new("Frame", {
    Position = UDim2.fromOffset(SIDEW, TOPBAR + 6),
    Size = UDim2.new(0, 1, 1, -(TOPBAR + 18)),
    BackgroundColor3 = C.stroke,
    BorderSizePixel = 0,
}, Root)

-- sidebar active indicator (slides between tabs)
local Indicator = new("Frame", {
    Position = UDim2.fromOffset(0, TOPBAR + 6),
    Size = UDim2.fromOffset(2, 22),
    BackgroundColor3 = C.white,
    BorderSizePixel = 0,
}, Root)
corner(Indicator, 1)

-- content host
local Content = new("Frame", {
    Position = UDim2.fromOffset(SIDEW, TOPBAR),
    Size = UDim2.new(1, -SIDEW, 1, -TOPBAR),
    BackgroundTransparency = 1,
}, Root)

----------------------------------------------------------------------
-- drag (1:1, no tween for responsiveness)
----------------------------------------------------------------------
do
    local dragging, startPos, startMouse
    keepConn(DragBar.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            startPos = Root.Position
            startMouse = input.Position
        end
    end))
    keepConn(UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - startMouse
            Root.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + delta.X,
                startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end))
    keepConn(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))
end

----------------------------------------------------------------------
-- tab system
----------------------------------------------------------------------
local tabs = {}          -- name -> { btn, page }
local tabOrder = {}
local currentTab = nil

local function makePage()
    -- CanvasGroup wraps the scroll so the whole page fades as one unit
    local group = new("CanvasGroup", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        GroupTransparency = 0,
        BorderSizePixel = 0,
        Visible = false,
    }, Content)
    local scroll = new("ScrollingFrame", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 2,
        ScrollBarImageColor3 = C.dimmer,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
    }, group)
    new("UIListLayout", {
        Padding = UDim.new(0, 10),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }, scroll)
    new("UIPadding", {
        PaddingTop = UDim.new(0, 18),
        PaddingLeft = UDim.new(0, 20),
        PaddingRight = UDim.new(0, 20),
        PaddingBottom = UDim.new(0, 18),
    }, scroll)
    return group, scroll
end

local function selectTab(name)
    if currentTab == name then return end
    local prev = currentTab
    currentTab = name

    -- indicator slide + stretch pulse (grows tall then settles -> springy)
    local btn = tabs[name].btn
    local targetY = btn.AbsolutePosition.Y - Root.AbsolutePosition.Y + 5
    tween(Indicator, T_SPRING, { Position = UDim2.fromOffset(0, targetY) })
    local stretch = tween(Indicator, tw(0.16, Enum.EasingStyle.Sine), { Size = UDim2.fromOffset(2, 30) })
    stretch.Completed:Connect(function()
        tween(Indicator, T_MED, { Size = UDim2.fromOffset(2, 22) })
    end)

    -- button text color + active tab nudges in, others reset
    for n, t in pairs(tabs) do
        local active = (n == name)
        tween(t.btn, T_FAST, { TextColor3 = active and C.txt or C.dim })
        if t.pad then tween(t.pad, T_MED, { PaddingLeft = UDim.new(0, active and 15 or 10) }) end
    end

    -- page swap with fade + slide
    local function show(grp)
        grp.Visible = true
        grp.Position = UDim2.fromOffset(14, 0)
        grp.GroupTransparency = 1
        tween(grp, T_SLOW, { Position = UDim2.fromOffset(0, 0) })
        tween(grp, T_MED, { GroupTransparency = 0 })
    end
    if prev and tabs[prev] then
        local pg = tabs[prev].group
        local pname = prev
        local t = tween(pg, tw(0.16, Enum.EasingStyle.Sine), { GroupTransparency = 1, Position = UDim2.fromOffset(-10, 0) })
        t.Completed:Connect(function()
            if currentTab ~= pname then pg.Visible = false end
        end)
    end
    show(tabs[name].group)
end

local function addTab(name)
    local btn = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 32),
        BackgroundTransparency = 1,
        Text = name,
        TextColor3 = C.dim,
        TextSize = 16,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
        AutoButtonColor = false,
    }, Side)
    local pad = new("UIPadding", { PaddingLeft = UDim.new(0, 10) }, btn)

    local group, scroll = makePage()
    tabs[name] = { btn = btn, group = group, scroll = scroll, pad = pad }
    tabOrder[#tabOrder + 1] = name

    keepConn(btn.MouseEnter:Connect(function()
        if currentTab ~= name then
            tween(btn, T_FAST, { TextColor3 = C.txt })
            tween(pad, T_FAST, { PaddingLeft = UDim.new(0, 15) })   -- slide in on hover
        end
    end))
    keepConn(btn.MouseLeave:Connect(function()
        if currentTab ~= name then
            tween(btn, T_FAST, { TextColor3 = C.dim })
            tween(pad, T_FAST, { PaddingLeft = UDim.new(0, 10) })
        end
    end))
    keepConn(btn.MouseButton1Click:Connect(function() selectTab(name) end))

    return scroll
end

----------------------------------------------------------------------
-- components
----------------------------------------------------------------------
local function makeToggle(parent, text, default, cb)
    local row = new("Frame", {
        Size = UDim2.new(1, 0, 0, 28),
        BackgroundTransparency = 1,
    }, parent)
    local label = new("TextButton", {
        Size = UDim2.new(1, -52, 1, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = C.dim,
        TextSize = 15,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
        AutoButtonColor = false,
    }, row)

    local pill = new("Frame", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.fromOffset(42, 20),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
    }, row)
    corner(pill, 10)
    stroke(pill, C.stroke, 1, 0)
    local knob = new("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 3, 0.5, 0),
        Size = UDim2.fromOffset(14, 14),
        BackgroundColor3 = C.knobOff,
        BorderSizePixel = 0,
    }, pill)
    corner(knob, 7)

    local state = default and true or false
    local function render(animate)
        local pillInfo = animate and T_MED or tw(0)
        local knobInfo = animate and T_SNAP or tw(0)   -- knob overshoots a touch -> tactile
        if state then
            tween(pill, pillInfo, { BackgroundColor3 = C.white })
            tween(knob, knobInfo, { Position = UDim2.new(1, -17, 0.5, 0), BackgroundColor3 = C.bg })
            tween(label, T_FAST, { TextColor3 = C.txt })
        else
            tween(pill, pillInfo, { BackgroundColor3 = C.panel })
            tween(knob, knobInfo, { Position = UDim2.new(0, 3, 0.5, 0), BackgroundColor3 = C.knobOff })
            tween(label, T_FAST, { TextColor3 = C.dim })
        end
    end
    render(false)

    local function set(v, fire)
        state = v and true or false
        render(true)
        if fire ~= false and cb then cb(state) end
    end
    local function toggle() set(not state) end

    -- hover: label nudges right a hair + brightens
    keepConn(label.MouseEnter:Connect(function()
        if not state then tween(label, T_FAST, { TextColor3 = C.txt }) end
        tween(label, T_FAST, { Position = UDim2.fromOffset(3, 0) })
    end))
    keepConn(label.MouseLeave:Connect(function()
        if not state then tween(label, T_FAST, { TextColor3 = C.dim }) end
        tween(label, T_FAST, { Position = UDim2.fromOffset(0, 0) })
    end))
    keepConn(label.MouseButton1Click:Connect(toggle))
    keepConn(pill.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then toggle() end
    end))

    if default and cb then cb(true) end
    return set
end

local function makeSlider(parent, text, min, max, default, decimals, cb)
    local holder = new("Frame", {
        Size = UDim2.new(1, 0, 0, 44),
        BackgroundTransparency = 1,
    }, parent)
    local label = new("TextLabel", {
        Size = UDim2.new(1, -56, 0, 18),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = C.dim,
        TextSize = 15,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, holder)
    local valLbl = new("TextLabel", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 0),
        Size = UDim2.fromOffset(56, 18),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = C.txt,
        TextSize = 15,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Right,
    }, holder)

    local track = new("Frame", {
        Position = UDim2.new(0, 0, 0, 30),
        Size = UDim2.new(1, 0, 0, 5),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
    }, holder)
    corner(track, 3)
    stroke(track, C.stroke, 1, 0)
    local fill = new("Frame", {
        Size = UDim2.new(0, 0, 1, 0),
        BackgroundColor3 = C.white,
        BorderSizePixel = 0,
    }, track)
    corner(fill, 3)
    -- knob dot rides the fill end
    local knob = new("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.fromOffset(11, 11),
        BackgroundColor3 = C.white,
        BorderSizePixel = 0,
    }, track)
    corner(knob, 6)

    local value = default
    local function relOf(v) return (math.clamp(v, min, max) - min) / (max - min) end
    local curRel = relOf(default)     -- animated (what you see)
    local targetRel = curRel          -- live (what you set)
    fill.Size = UDim2.new(curRel, 0, 1, 0)
    knob.Position = UDim2.new(curRel, 0, 0.5, 0)

    local function fmt(v)
        if decimals and decimals > 0 then
            return string.format("%." .. decimals .. "f", v)
        end
        return tostring(math.floor(v + 0.5))
    end
    local function apply(v, animate, fire)
        value = math.clamp(v, min, max)
        targetRel = relOf(value)
        if not animate then
            -- still let the follow ease it; only the value/label are instant
        end
        valLbl.Text = fmt(value)
        if fire ~= false and cb then cb(value) end
    end
    apply(default, false, false)

    -- liquid follow: fill + knob ease toward targetRel every frame
    addFollow(function(dt)
        if math.abs(curRel - targetRel) > 0.0008 then
            curRel = smooth(curRel, targetRel, dt, 20)
            fill.Size = UDim2.new(curRel, 0, 1, 0)
            knob.Position = UDim2.new(curRel, 0, 0.5, 0)
        elseif curRel ~= targetRel then
            curRel = targetRel
            fill.Size = UDim2.new(curRel, 0, 1, 0)
            knob.Position = UDim2.new(curRel, 0, 0.5, 0)
        end
    end)

    local dragging = false
    local function fromInput(input)
        local rel = math.clamp((input.Position.X - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
        apply(min + (max - min) * rel, false)
    end
    keepConn(track.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1
            or i.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            fromInput(i)
        end
    end))
    keepConn(UserInputService.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement
            or i.UserInputType == Enum.UserInputType.Touch) then
            fromInput(i)
        end
    end))
    keepConn(UserInputService.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1
            or i.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end))

    return function(v) apply(v, true, true) end
end

-- animated dropdown card (same signature as the old selector)
local HEADER_H, OPT_H = 28, 26
local function makeSelector(parent, text, options, defaultIndex, cb)
    -- holder grows/shrinks; clips so options reveal smoothly
    local holder = new("Frame", {
        Size = UDim2.new(1, 0, 0, HEADER_H),
        BackgroundTransparency = 1,
        ClipsDescendants = true,
    }, parent)

    local header = new("TextButton", {
        Size = UDim2.new(1, 0, 0, HEADER_H),
        BackgroundColor3 = C.panel,
        Text = "",
        AutoButtonColor = false,
    }, holder)
    corner(header, 6)
    stroke(header, C.stroke, 1, 0)
    new("TextLabel", {
        Position = UDim2.fromOffset(10, 0),
        Size = UDim2.new(0.55, -10, 1, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = C.dim,
        TextSize = 15,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, header)
    local valLbl = new("TextLabel", {
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -10, 0, 0),
        Size = UDim2.new(0.45, 0, 1, 0),
        BackgroundTransparency = 1,
        Text = options[defaultIndex],
        TextColor3 = C.txt,
        TextSize = 15,
        Font = Enum.Font.GothamMedium,
        TextXAlignment = Enum.TextXAlignment.Right,
    }, header)

    local box = new("Frame", {
        Position = UDim2.fromOffset(0, HEADER_H + 4),
        Size = UDim2.new(1, 0, 0, 0),
        BackgroundColor3 = C.panel,
        BackgroundTransparency = 0,
        BorderSizePixel = 0,
    }, holder)
    corner(box, 6)
    stroke(box, C.stroke, 1, 0)
    new("UIListLayout", { Padding = UDim.new(0, 0), SortOrder = Enum.SortOrder.LayoutOrder }, box)
    new("UIPadding", { PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 3) }, box)

    local idx = defaultIndex
    local open = false
    local optBtns = {}

    local function highlight()
        for i, ob in ipairs(optBtns) do
            tween(ob, T_FAST, { TextColor3 = (i == idx) and C.txt or C.dim })
        end
    end

    local function setOpen(o)
        open = o
        local optsH = #options * OPT_H + 6
        if o then
            tween(holder, T_MED, { Size = UDim2.new(1, 0, 0, HEADER_H + 4 + optsH) })
            tween(box, T_MED, { Size = UDim2.new(1, 0, 0, optsH) })
        else
            tween(holder, T_MED, { Size = UDim2.new(1, 0, 0, HEADER_H) })
            tween(box, T_MED, { Size = UDim2.new(1, 0, 0, 0) })
        end
    end

    local function select(i)
        idx = i
        valLbl.Text = options[i]
        highlight()
        setOpen(false)
        if cb then cb(options[i], i) end
    end

    for i, opt in ipairs(options) do
        local ob = new("TextButton", {
            Size = UDim2.new(1, 0, 0, OPT_H),
            BackgroundTransparency = 1,
            Text = opt,
            TextColor3 = (i == idx) and C.txt or C.dim,
            TextSize = 14,
            Font = Enum.Font.Gotham,
            AutoButtonColor = false,
            LayoutOrder = i,
        }, box)
        optBtns[i] = ob
        keepConn(ob.MouseEnter:Connect(function()
            if i ~= idx then tween(ob, T_FAST, { TextColor3 = C.txt }) end
        end))
        keepConn(ob.MouseLeave:Connect(function()
            if i ~= idx then tween(ob, T_FAST, { TextColor3 = C.dim }) end
        end))
        keepConn(ob.MouseButton1Click:Connect(function() select(i) end))
    end

    keepConn(header.MouseButton1Click:Connect(function() setOpen(not open) end))

    return function(i) select(i) end
end

local function keyName(k)
    if k == "mb4" then return "MB4"
    elseif k == "mb5" then return "MB5"
    elseif typeof(k) == "EnumItem" then return k.Name
    else return tostring(k) end
end

-- allowMouse = true lets the bind capture MB4/MB5 via the side-button bridge
local function makeKeybind(parent, text, defaultKey, cb, allowMouse)
    local row = new("Frame", {
        Size = UDim2.new(1, 0, 0, 26),
        BackgroundTransparency = 1,
    }, parent)
    new("TextLabel", {
        Size = UDim2.new(0.55, 0, 1, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = C.dim,
        TextSize = 15,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, row)
    local btn = new("TextButton", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.fromOffset(84, 22),
        BackgroundColor3 = C.panel,
        Text = keyName(defaultKey),
        TextColor3 = C.txt,
        TextSize = 14,
        Font = Enum.Font.Gotham,
        AutoButtonColor = false,
    }, row)
    corner(btn, 5)
    stroke(btn, C.stroke, 1, 0)

    local key = defaultKey
    local listening = false
    local function stopListen()
        listening = false
        mbListenCapture = nil
        tween(btn, T_FAST, { BackgroundColor3 = C.panel })
    end
    local function setKey(k)
        key = k
        btn.Text = keyName(k)
        if cb then cb(k) end
    end
    keepConn(btn.MouseButton1Click:Connect(function()
        listening = true
        btn.Text = "..."
        tween(btn, T_FAST, { BackgroundColor3 = C.dimmer })
        if allowMouse then
            mbListenCapture = function(mbName)
                setKey(mbName)
                stopListen()
            end
        end
    end))
    keepConn(UserInputService.InputBegan:Connect(function(input, gpe)
        if listening and input.UserInputType == Enum.UserInputType.Keyboard then
            setKey(input.KeyCode)
            stopListen()
        end
    end))
    return function() return key end
end

local function makeLabel(parent, text, col)
    return new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = col or C.dimmer,
        TextSize = 13,
        Font = Enum.Font.Gotham,
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, parent)
end

local function makeHeader(parent, text)
    return new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 18),
        BackgroundTransparency = 1,
        Text = string.upper(text),
        TextColor3 = C.dimmer,
        TextSize = 12,
        Font = Enum.Font.GothamMedium,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, parent)
end

local function makeButton(parent, text, cb)
    local btn = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 30),
        BackgroundColor3 = C.panel,
        Text = text,
        TextColor3 = C.txt,
        TextSize = 14,
        Font = Enum.Font.Gotham,
        AutoButtonColor = false,
    }, parent)
    corner(btn, 6)
    stroke(btn, C.stroke, 1, 0)
    keepConn(btn.MouseEnter:Connect(function()
        tween(btn, T_FAST, { BackgroundColor3 = C.white, TextColor3 = C.bg })
    end))
    keepConn(btn.MouseLeave:Connect(function()
        tween(btn, T_FAST, { BackgroundColor3 = C.panel, TextColor3 = C.txt })
    end))
    keepConn(btn.MouseButton1Click:Connect(function() if cb then cb() end end))
    return btn
end

----------------------------------------------------------------------
-- build tabs
----------------------------------------------------------------------
local mbStatusLabel  -- forward decl: live-updated "bridge live/off" text in the lock tab

-- lock
do
    local p = addTab("lock")
    makeHeader(p, "general")
    makeToggle(p, "enabled", false, function(v) S.lock.on = v end)
    makeKeybind(p, "aim key", S.lock.key, function(k) S.lock.key = k end, true)
    mbStatusLabel = makeLabel(p, "press any key — or an mb4/mb5 side button — to bind. bridge: off")
    makeSelector(p, "activation", { "hold", "toggle" }, 1, function(_, i) S.lock.hold = (i == 1) end)
    makeSelector(p, "target part", { "head", "torso", "root" }, 1, function(v) S.lock.part = v end)
    makeHeader(p, "aim")
    makeSlider(p, "smoothness", 0, 0.95, S.lock.smooth, 2, function(v) S.lock.smooth = v end)
    makeSlider(p, "fov", 20, 500, S.lock.fov, 0, function(v) S.lock.fov = v end)
    makeSlider(p, "prediction", 0, 0.30, S.lock.predict, 3, function(v) S.lock.predict = v end)
    makeSlider(p, "max distance", 100, 5000, S.lock.maxdist, 0, function(v) S.lock.maxdist = v end)
    makeToggle(p, "sticky target", true, function(v) S.lock.sticky = v end)
    makeHeader(p, "visuals")
    makeToggle(p, "target line", false, function(v) S.lock.line = v end)
    makeToggle(p, "target marker", false, function(v) S.lock.marker = v end)
    makeHeader(p, "filters")
    makeToggle(p, "show fov", true, function(v) S.lock.showFov = v end)
    makeToggle(p, "team check", false, function(v) S.lock.team = v end)
    makeToggle(p, "visible only", false, function(v) S.lock.wall = v end)
    makeLabel(p, "camera is client-owned. da hood replicates look direction, so a lock is visible to anyone running aimview.")
end

-- anti lock
do
    local p = addTab("anti lock")
    makeToggle(p, "enabled", false, function(v) S.antilock.on = v end)
    makeSelector(p, "mode", { "offset", "jitter" }, 1, function(_, i) S.antilock.mode = i end)
    makeSlider(p, "intensity", 1, 12, S.antilock.intensity, 1, function(v) S.antilock.intensity = v end)
    makeSlider(p, "rate", 0.02, 0.5, S.antilock.rate, 2, function(v) S.antilock.rate = v end)
    makeLabel(p, "desyncs your replicated root so enemy locks snap off-body, then restores so you never drift. genuinely server-sided. keep intensity low — aggressive values can trip da hood's anti-cheat.", Color3.fromRGB(150,150,150))
end

-- anti aimview
do
    local p = addTab("anti aimview")
    makeToggle(p, "enabled", false, function(v) S.antiaim.on = v end)
    makeSelector(p, "mode", { "random", "spin" }, 1, function(_, i) S.antiaim.mode = i end)
    makeSlider(p, "rate", 0.03, 0.5, S.antiaim.rate, 2, function(v) S.antiaim.rate = v end)
    makeLabel(p, "spams a spoofed look-vector to the camera remote so others' aimview reads the wrong direction. needs the live camera remote resolved.")
end

-- silent aim
do
    local p = addTab("silent aim")
    makeHeader(p, "general")
    makeToggle(p, "enabled", false, function(v) S.silent.on = v end)
    makeSelector(p, "target part", { "head", "torso", "root" }, 1, function(v) S.silent.part = v end)
    makeHeader(p, "aim")
    makeSlider(p, "fov", 20, 500, S.silent.fov, 0, function(v) S.silent.fov = v end)
    makeSlider(p, "hit chance", 0, 100, S.silent.hitchance, 0, function(v) S.silent.hitchance = v end)
    makeSlider(p, "prediction", 0, 0.30, S.silent.predict, 3, function(v) S.silent.predict = v end)
    makeSlider(p, "max distance", 100, 5000, S.silent.maxdist, 0, function(v) S.silent.maxdist = v end)
    makeHeader(p, "auto fire")
    makeToggle(p, "auto fire", false, function(v) S.silent.autofire = v end)
    makeSlider(p, "fire delay", 0.02, 1, S.silent.autofireDelay, 2, function(v) S.silent.autofireDelay = v end)
    makeHeader(p, "visuals")
    makeToggle(p, "target marker", true, function(v) S.silent.marker = v end)
    makeToggle(p, "tracer", false, function(v) S.silent.tracer = v end)
    makeSelector(p, "tracer from", { "bottom", "top", "mouse" }, 1, function(_, i) S.silent.tracerFrom = i end)
    makeHeader(p, "filters")
    makeToggle(p, "show fov", true, function(v) S.silent.showFov = v end)
    makeToggle(p, "team check", false, function(v) S.silent.team = v end)
    makeToggle(p, "visible only", false, function(v) S.silent.wall = v end)
    makeHeader(p, "setup")
    makeButton(p, "dump remotes", function() dumpRemotes() end)
    makeLabel(p, "server-sided + zero hooks: fires da hood's gun remote at the locked enemy. da hood can't hook-scan it. needs your build's gun remote — click 'dump remotes', capture one real shot with your executor's remote spy, and paste the call into the SILENT REMOTE CONFIG at the top of the script. inert until configured (won't fake-work).")
end

-- hitbox expander
do
    local p = addTab("hitbox")
    makeHeader(p, "general")
    makeToggle(p, "enabled", false, function(v) S.hitbox.on = v end)
    makeSelector(p, "target part", { "root", "torso", "head" }, 1, function(v) S.hitbox.part = v end)
    makeSelector(p, "apply to", { "all", "closest", "aimed" }, 1, function(_, i) S.hitbox.mode = i end)
    makeHeader(p, "size")
    makeSlider(p, "size", 2, 30, S.hitbox.size, 1, function(v) S.hitbox.size = v end)
    makeSlider(p, "transparency", 0, 1, S.hitbox.transparency, 2, function(v) S.hitbox.transparency = v end)
    makeHeader(p, "behaviour")
    makeToggle(p, "collide (push)", false, function(v) S.hitbox.cancollide = v end)
    makeSlider(p, "fov (aimed mode)", 20, 500, S.hitbox.fov, 0, function(v) S.hitbox.fov = v end)
    makeSlider(p, "max distance", 100, 5000, S.hitbox.maxdist, 0, function(v) S.hitbox.maxdist = v end)
    makeSlider(p, "refresh", 0.03, 0.5, S.hitbox.refresh, 2, function(v) S.hitbox.refresh = v end)
    makeToggle(p, "team check", false, function(v) S.hitbox.team = v end)
    makeLabel(p, "expands the target's root so hits register easier. massless + collide off by default, so it never pushes you or affects movement. reverts cleanly on unload. client-side aid — the server still validates.")
end

-- aimview
do
    local p = addTab("aimview")
    makeToggle(p, "enabled", false, function(v) S.aimview.on = v end)
    makeSlider(p, "line length", 4, 60, S.aimview.length, 0, function(v) S.aimview.length = v end)
    makeSlider(p, "thickness", 1, 5, S.aimview.thickness, 0, function(v) S.aimview.thickness = v end)
    makeSlider(p, "transparency", 0, 1, S.aimview.transparency, 2, function(v) S.aimview.transparency = v end)
    makeToggle(p, "enemies only", true, function(v) S.aimview.enemyOnly = v end)
    makeLabel(p, "draws where others are aiming. reads the camera remote via OnClientEvent (a normal connection, not a hook).")
end

-- esp
do
    local p = addTab("esp")
    makeHeader(p, "elements")
    makeToggle(p, "box", false, function(v) S.esp.box = v end)
    makeToggle(p, "box outline", true, function(v) S.esp.outline = v end)
    makeToggle(p, "filled box", false, function(v) S.esp.filled = v end)
    makeToggle(p, "name", false, function(v) S.esp.name = v end)
    makeSelector(p, "name type", { "display", "username" }, 1, function(_, i) S.esp.nameType = i end)
    makeToggle(p, "distance", false, function(v) S.esp.dist = v end)
    makeToggle(p, "health", false, function(v) S.esp.health = v end)
    makeToggle(p, "tracer", false, function(v) S.esp.tracer = v end)
    makeSelector(p, "tracer from", { "bottom", "top", "mouse" }, 1, function(_, i) S.esp.tracerFrom = i end)
    makeHeader(p, "options")
    makeSlider(p, "text size", 9, 22, S.esp.textsize, 0, function(v) S.esp.textsize = v end)
    makeSlider(p, "max distance", 100, 5000, S.esp.maxdist, 0, function(v) S.esp.maxdist = v end)
    makeToggle(p, "team check", false, function(v) S.esp.team = v end)
    makeLabel(p, "read-only render. fully client-side — does not touch the server.")
end

----------------------------------------------------------------------
-- notifications (top-right, animated)
----------------------------------------------------------------------
local notifyHost = new("Frame", {
    AnchorPoint = Vector2.new(1, 0),
    Position = UDim2.new(1, -16, 0, 16),
    Size = UDim2.fromOffset(240, 200),
    BackgroundTransparency = 1,
}, ScreenGui)
new("UIListLayout", {
    Padding = UDim.new(0, 6),
    HorizontalAlignment = Enum.HorizontalAlignment.Right,
    SortOrder = Enum.SortOrder.LayoutOrder,
}, notifyHost)

local function notify(text, dur)
    dur = dur or 3
    local card = new("CanvasGroup", {
        Size = UDim2.fromOffset(0, 30),
        BackgroundColor3 = C.panel,
        GroupTransparency = 1,
        BorderSizePixel = 0,
    }, notifyHost)
    corner(card, 6)
    stroke(card, C.stroke, 1, 0)
    local lbl = new("TextLabel", {
        Size = UDim2.new(1, -20, 1, 0),
        Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = C.txt,
        TextSize = 13,
        Font = Enum.Font.Gotham,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
    }, card)
    tween(card, T_MED, { Size = UDim2.fromOffset(228, 30), GroupTransparency = 0 })
    task.delay(dur, function()
        if card and card.Parent then
            local t = tween(card, T_MED, { GroupTransparency = 1, Size = UDim2.fromOffset(228, 0) })
            t.Completed:Connect(function() pcall(function() card:Destroy() end) end)
        end
    end)
end

----------------------------------------------------------------------
-- in-UI unload button (pinned bottom-left of the sidebar)
----------------------------------------------------------------------
do
    local btn = new("TextButton", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 12, 1, -12),
        Size = UDim2.fromOffset(144, 28),
        BackgroundColor3 = C.panel,
        Text = "unload",
        TextColor3 = C.dim,
        TextSize = 13,
        Font = Enum.Font.Gotham,
        AutoButtonColor = false,
    }, Root)
    corner(btn, 6)
    stroke(btn, C.stroke, 1, 0)
    keepConn(btn.MouseEnter:Connect(function()
        tween(btn, T_FAST, { BackgroundColor3 = C.white, TextColor3 = C.bg })
    end))
    keepConn(btn.MouseLeave:Connect(function()
        tween(btn, T_FAST, { BackgroundColor3 = C.panel, TextColor3 = C.dim })
    end))
    keepConn(btn.MouseButton1Click:Connect(function()
        notify("unloaded", 1.2)
        task.delay(0.12, unload)
    end))
end

----------------------------------------------------------------------
-- drawings (fov circles + esp + aimview)
----------------------------------------------------------------------
local lockCircle, silentCircle
if hasDrawing then
    lockCircle = keepDraw(Drawing.new("Circle"))
    lockCircle.Thickness = 1
    lockCircle.NumSides = 64
    lockCircle.Color = C.white
    lockCircle.Transparency = 0.5
    lockCircle.Filled = false
    lockCircle.Visible = false

    silentCircle = keepDraw(Drawing.new("Circle"))
    silentCircle.Thickness = 1
    silentCircle.NumSides = 64
    silentCircle.Color = C.white
    silentCircle.Transparency = 0.35
    silentCircle.Filled = false
    silentCircle.Visible = false
end

-- shared target markers + lines (lock / silent)
local lockMarker, lockLine, silentMarker, silentTracer
if hasDrawing then
    lockMarker = keepDraw(Drawing.new("Circle"))
    lockMarker.Thickness = 1; lockMarker.NumSides = 32; lockMarker.Radius = 6
    lockMarker.Color = C.white; lockMarker.Transparency = 0.9; lockMarker.Filled = false; lockMarker.Visible = false

    lockLine = keepDraw(Drawing.new("Line"))
    lockLine.Thickness = 1; lockLine.Color = C.white; lockLine.Transparency = 0.5; lockLine.Visible = false

    silentMarker = keepDraw(Drawing.new("Circle"))
    silentMarker.Thickness = 1; silentMarker.NumSides = 32; silentMarker.Radius = 5
    silentMarker.Color = C.white; silentMarker.Transparency = 0.9; silentMarker.Filled = false; silentMarker.Visible = false

    silentTracer = keepDraw(Drawing.new("Line"))
    silentTracer.Thickness = 1; silentTracer.Color = C.white; silentTracer.Transparency = 0.5; silentTracer.Visible = false
end

-- esp pools per player
local esp = {}  -- plr -> {box, name, dist, health, tracer}
local function makeEspSet()
    if not hasDrawing then return nil end
    local set = {}
    set.box = keepDraw(Drawing.new("Square"));  set.box.Thickness = 1; set.box.Filled = false; set.box.Color = C.white; set.box.Transparency = 1; set.box.Visible = false
    set.boxOut = keepDraw(Drawing.new("Square")); set.boxOut.Thickness = 3; set.boxOut.Filled = false; set.boxOut.Color = Color3.fromRGB(0,0,0); set.boxOut.Transparency = 0.5; set.boxOut.Visible = false
    set.name = keepDraw(Drawing.new("Text"));  set.name.Size = 13; set.name.Center = true; set.name.Outline = true; set.name.Color = C.white; set.name.Visible = false
    set.dist = keepDraw(Drawing.new("Text"));  set.dist.Size = 12; set.dist.Center = true; set.dist.Outline = true; set.dist.Color = C.dim; set.dist.Visible = false
    set.hp   = keepDraw(Drawing.new("Text"));  set.hp.Size = 12; set.hp.Center = true; set.hp.Outline = true; set.hp.Color = C.white; set.hp.Visible = false
    set.tracer = keepDraw(Drawing.new("Line")); set.tracer.Thickness = 1; set.tracer.Color = C.white; set.tracer.Transparency = 0.6; set.tracer.Visible = false
    return set
end
local function getEsp(plr)
    if not esp[plr] then esp[plr] = makeEspSet() end
    return esp[plr]
end
local function hideEsp(set)
    if not set then return end
    set.box.Visible = false; set.boxOut.Visible = false
    set.name.Visible = false; set.dist.Visible = false
    set.hp.Visible = false; set.tracer.Visible = false
end

keepConn(Players.PlayerRemoving:Connect(function(plr)
    local set = esp[plr]
    if set then
        for _, d in pairs(set) do pcall(function() d.Visible = false; d:Remove() end) end
        esp[plr] = nil
    end
end))

-- aimview look-vector cache, filled from camera remote if available
local lookCache = {}  -- plr -> Vector3 (look direction)
local aimviewLines = {}
local function getAimLine(plr)
    if not hasDrawing then return nil end
    if not aimviewLines[plr] then
        local l = keepDraw(Drawing.new("Line"))
        l.Thickness = 1; l.Color = C.white; l.Transparency = 0.8; l.Visible = false
        aimviewLines[plr] = l
    end
    return aimviewLines[plr]
end

----------------------------------------------------------------------
-- silent aim  (server-sided — fires the gun remote AT the target, no hooks)
--
-- nothing here touches your mouse or metatables. on fire, we call GUN_FIRE
-- (your captured remote call, configured at the top) aimed at the locked
-- target, so the server registers the hit. da hood can't hook-scan this.
----------------------------------------------------------------------
local siTargetPlr  = nil   -- current locked player (resolved each frame)
local siTargetPart = nil   -- their targeted body part

local warnedNoCfg = false
local function fireSilentServer()
    if not (siTargetPlr and siTargetPart) then return end
    -- hit chance: skip this shot on a roll-fail
    if S.silent.hitchance < 100 and math.random(1, 100) > S.silent.hitchance then return end
    if not GUN_CONFIGURED then
        if not warnedNoCfg then
            warnedNoCfg = true
            notify("silent: gun remote not configured — click 'dump remotes'", 6)
        end
        return
    end
    pcall(function() GUN_FIRE(siTargetPlr, siTargetPart) end)
end

-- list every ReplicatedStorage remote to the console so the gun remote can be found
function dumpRemotes()
    local n = 0
    print("[bw] ---- ReplicatedStorage remotes ----")
    for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
        if d:IsA("RemoteEvent") or d:IsA("RemoteFunction") then
            n = n + 1
            print(string.format("[bw] #%d  %s  (%s)", n, d:GetFullName(), d.ClassName))
        end
    end
    print(string.format("[bw] ---- %d remotes ----", n))
    notify(string.format("dumped %d remotes to console", n), 4)
end

----------------------------------------------------------------------
-- anti aimview spoof (hookless: we fire spoofed look ourselves)
----------------------------------------------------------------------
local spinAcc = 0
local aaTimer = 0
local function antiAimviewStep(dt)
    if not S.antiaim.on or not Net.camera then return end
    aaTimer += dt
    if aaTimer < S.antiaim.rate then return end
    aaTimer = 0
    local hrp = getPart(LocalPlayer, "root")
    if not hrp then return end
    local dir
    if S.antiaim.mode == 2 then
        spinAcc += 0.6
        dir = Vector3.new(math.cos(spinAcc), 0, math.sin(spinAcc))
    else
        dir = Vector3.new((math.random() * 2 - 1), (math.random() * 2 - 1), (math.random() * 2 - 1))
    end
    local spoof = CFrame.lookAt(hrp.Position, hrp.Position + dir)
    pcall(function()
        Net.camera:FireServer(spoof, spoof.LookVector)
    end)
end

----------------------------------------------------------------------
-- anti lock desync (server-sided root offset)
----------------------------------------------------------------------
local appliedOffset = Vector3.zero
local targetOffset = Vector3.zero
local alTimer = 0
local function antiLockStep(dt)
    local hrp = getPart(LocalPlayer, "root")
    if not S.antilock.on then
        -- undo any standing offset so the player never drifts after disabling
        if appliedOffset ~= Vector3.zero and hrp then
            pcall(function() hrp.CFrame = hrp.CFrame - appliedOffset end)
        end
        appliedOffset = Vector3.zero
        targetOffset = Vector3.zero
        return
    end
    if not hrp then return end
    local n = S.antilock.intensity
    alTimer += dt
    if alTimer >= S.antilock.rate then
        alTimer = 0
        if S.antilock.mode == 2 then
            targetOffset = Vector3.new((math.random()*2-1)*n, 0, (math.random()*2-1)*n)
        else
            targetOffset = Vector3.new(0, 0, (targetOffset.Z >= 0) and -n or n)
        end
    end
    -- smoothly approach the target so the desync sways instead of teleport-stuttering
    local newOff = appliedOffset:Lerp(targetOffset, 0.35)
    pcall(function() hrp.CFrame = hrp.CFrame - appliedOffset + newOff end)
    appliedOffset = newOff
end

----------------------------------------------------------------------
-- hitbox expander (client-side, massless + non-colliding -> no push/movement effect)
----------------------------------------------------------------------
local hbOriginal = {}   -- part -> original {Size, CanCollide, Transparency, Massless}
local hbActive = {}     -- part -> true while currently expanded
local hbTimer = 0

local function restorePart(part)
    local o = hbOriginal[part]
    if o and part and part.Parent then
        pcall(function()
            part.Size = o.Size
            part.CanCollide = o.CanCollide
            part.Transparency = o.Transparency
            part.Massless = o.Massless
        end)
    end
end

local function restoreAllHitboxes()
    for part in pairs(hbActive) do restorePart(part) end
    table.clear(hbActive)
end
onUnload(restoreAllHitboxes)

local function expandPart(part)
    if not hbOriginal[part] then
        hbOriginal[part] = {
            Size = part.Size,
            CanCollide = part.CanCollide,
            Transparency = part.Transparency,
            Massless = part.Massless,
        }
    end
    local sz = S.hitbox.size
    pcall(function()
        part.Size = Vector3.new(sz, sz, sz)
        part.CanCollide = S.hitbox.cancollide  -- false by default -> never pushes you
        part.Massless = true                   -- no physics influence on you or them
        part.Transparency = S.hitbox.transparency
    end)
    hbActive[part] = true
end

local function collectHitboxTargets()
    local set = {}
    local origin = Camera.CFrame.Position
    if S.hitbox.mode == 3 then            -- aimed
        local t = getClosest(S.hitbox.fov, S.hitbox.team, S.hitbox.part, false, S.hitbox.maxdist)
        if t then set[t] = true end
    elseif S.hitbox.mode == 2 then        -- closest in world
        local best, bd = nil, math.huge
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and alive(plr) then
                if not (S.hitbox.team and LocalPlayer.Team and plr.Team == LocalPlayer.Team) then
                    local hrp = getPart(plr, "root")
                    if hrp then
                        local d = (origin - hrp.Position).Magnitude
                        if d <= S.hitbox.maxdist and d < bd then bd, best = d, plr end
                    end
                end
            end
        end
        if best then set[best] = true end
    else                                  -- all
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer and alive(plr) then
                if not (S.hitbox.team and LocalPlayer.Team and plr.Team == LocalPlayer.Team) then
                    local hrp = getPart(plr, "root")
                    if hrp and (origin - hrp.Position).Magnitude <= S.hitbox.maxdist then
                        set[plr] = true
                    end
                end
            end
        end
    end
    return set
end

local function hitboxStep(dt)
    if not S.hitbox.on then
        if next(hbActive) then restoreAllHitboxes() end
        return
    end
    hbTimer += dt
    if hbTimer < S.hitbox.refresh then return end
    hbTimer = 0
    -- reset everything, then expand only the current targets (handles target changes)
    restoreAllHitboxes()
    for plr in pairs(collectHitboxTargets()) do
        local part = getPart(plr, S.hitbox.part)
        if part then expandPart(part) end
    end
end

----------------------------------------------------------------------
-- side-button bridge (reads bw_mb.txt from bw_mb_helper.py; Luau can't read MB4/5)
----------------------------------------------------------------------
local mbLastSeq, mbStale, mbPollTimer = -1, 999, 0
local mbPrev4, mbPrev5 = false, false
local function pollMouseBridge(dt)
    mbPollTimer += dt
    if mbPollTimer < 0.03 then return end       -- ~33 Hz poll, plenty responsive
    mbPollTimer = 0
    local ok, data = pcall(function() return readfile("bw_mb.txt") end)
    if ok and type(data) == "string" and #data >= 2 then
        local seq = tonumber(string.sub(data, 3)) or -1
        if seq == mbLastSeq then
            mbStale += 1                          -- heartbeat frozen -> helper closed
        else
            mbStale = 0
            mbLastSeq = seq
            mb4Down = string.sub(data, 1, 1) == "1"
            mb5Down = string.sub(data, 2, 2) == "1"
        end
    else
        mbStale += 1
    end
    if mbStale > 8 then
        mb4Down, mb5Down, mbBridgeLive = false, false, false
    else
        mbBridgeLive = true
    end
    -- rising edges (consumed by keybind capture + toggle-mode activation)
    if mb4Down and not mbPrev4 then mb4Pressed = true end
    if mb5Down and not mbPrev5 then mb5Pressed = true end
    mbPrev4, mbPrev5 = mb4Down, mb5Down
end

----------------------------------------------------------------------
-- main render loop
----------------------------------------------------------------------
local lockKeyDown = false

keepConn(RunService.RenderStepped:Connect(function(dt)
    screenInset = guiInset()          -- refresh once per frame (keeps all projections aligned)
    for _, f in ipairs(frameFollows) do f(dt) end   -- liquid UI follows (sliders, etc.)
    pollMouseBridge(dt)
    if mbStatusLabel then
        mbStatusLabel.Text = mbBridgeLive and "bridge: LIVE — mb4/mb5 ready to bind"
            or "press any key — or an mb4/mb5 side button — to bind. bridge: off"
        mbStatusLabel.TextColor3 = mbBridgeLive and C.txt or C.dimmer
    end
    -- a keybind that's listening grabs the first side button pressed
    if mbListenCapture then
        if mb4Pressed then mbListenCapture("mb4"); mb4Pressed = false
        elseif mb5Pressed then mbListenCapture("mb5"); mb5Pressed = false end
    end
    local m = mousePos()
    local vp = Camera.ViewportSize

    -- lock fov circle
    if lockCircle then
        if S.lock.on and S.lock.showFov then
            lockCircle.Position = m
            lockCircle.Radius = S.lock.fov
            lockCircle.Visible = true
        else
            lockCircle.Visible = false
        end
    end
    if silentCircle then
        if S.silent.on and S.silent.showFov then
            silentCircle.Position = m
            silentCircle.Radius = S.silent.fov
            silentCircle.Visible = true
        else
            silentCircle.Visible = false
        end
    end

    -- lock
    local lockDrawn = false
    if S.lock.on then
        local k = S.lock.key
        local held
        if k == "mb4" then held = mb4Down
        elseif k == "mb5" then held = mb5Down
        else held = lockKeyDown end
        -- toggle for mouse binds (keyboard toggle is handled in InputBegan)
        if not S.lock.hold then
            if (k == "mb4" and mb4Pressed) or (k == "mb5" and mb5Pressed) then
                S.lock.toggleState = not S.lock.toggleState
            end
        end
        local active = (S.lock.hold and held) or (not S.lock.hold and S.lock.toggleState)
        if active then
            if S.lock.sticky then
                if not (S.lock.target and alive(S.lock.target)) then
                    S.lock.target = getClosest(S.lock.fov, S.lock.team, S.lock.part, S.lock.wall, S.lock.maxdist)
                end
            else
                S.lock.target = getClosest(S.lock.fov, S.lock.team, S.lock.part, S.lock.wall, S.lock.maxdist)
            end
            local part = S.lock.target and getPart(S.lock.target, S.lock.part)
            if part then
                local aimPos = part.Position
                if S.lock.predict > 0 then
                    aimPos = aimPos + part.AssemblyLinearVelocity * S.lock.predict
                end
                local goal = CFrame.new(Camera.CFrame.Position, aimPos)
                local alpha = 1 - math.clamp(S.lock.smooth, 0, 0.95)
                Camera.CFrame = Camera.CFrame:Lerp(goal, alpha)
                if hasDrawing then
                    local sv, onS = worldToScreen(part.Position)
                    if onS then
                        if S.lock.marker then lockMarker.Position = sv; lockMarker.Visible = true end
                        if S.lock.line then
                            lockLine.From = Vector2.new(vp.X / 2, vp.Y + screenInset.Y)
                            lockLine.To = sv; lockLine.Visible = true
                        end
                        lockDrawn = true
                    end
                end
            end
        else
            S.lock.target = nil
        end
    end
    if lockMarker and (not lockDrawn or not S.lock.marker) then lockMarker.Visible = false end
    if lockLine and (not lockDrawn or not S.lock.line) then lockLine.Visible = false end

    -- edges consumed for this frame
    mb4Pressed, mb5Pressed = false, false

    -- silent aim: resolve the locked target (for the server fire) + draw preview
    do
        local shown = false
        if S.silent.on then
            local st = getClosest(S.silent.fov, S.silent.team, S.silent.part, S.silent.wall, S.silent.maxdist)
            local part = st and getPart(st, S.silent.part)
            if part then
                siTargetPlr = st
                siTargetPart = part
                if hasDrawing then
                    local sv, onS = worldToScreen(part.Position)
                    if onS then
                        if S.silent.marker then silentMarker.Position = sv; silentMarker.Visible = true end
                        if S.silent.tracer then
                            local fromPt
                            if S.silent.tracerFrom == 2 then
                                fromPt = Vector2.new(vp.X / 2, 0)
                            elseif S.silent.tracerFrom == 3 then
                                fromPt = m
                            else
                                fromPt = Vector2.new(vp.X / 2, vp.Y + screenInset.Y)
                            end
                            silentTracer.From = fromPt; silentTracer.To = sv; silentTracer.Visible = true
                        end
                        shown = true
                    end
                end
            else
                siTargetPlr, siTargetPart = nil, nil
            end
        else
            siTargetPlr, siTargetPart = nil, nil
        end
        if hasDrawing then
            if not shown or not S.silent.marker then silentMarker.Visible = false end
            if not shown or not S.silent.tracer then silentTracer.Visible = false end
        end
    end

    -- esp + aimview per player
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer then
            local doEsp = (S.esp.box or S.esp.name or S.esp.dist or S.esp.health or S.esp.tracer)
            local teamSkip = S.esp.team and LocalPlayer.Team and plr.Team == LocalPlayer.Team
            -- only build a drawing set once esp is actually used; otherwise reuse existing to hide it
            local set = hasDrawing and ((doEsp and getEsp(plr)) or esp[plr]) or nil

            if doEsp and not teamSkip and alive(plr) and set then
                local hrp = getPart(plr, "root")
                local head = getChar(plr) and getChar(plr):FindFirstChild("Head")
                if hrp then
                    local dist = (Camera.CFrame.Position - hrp.Position).Magnitude
                    local topV, onT = worldToScreen((head and head.Position or hrp.Position) + Vector3.new(0, 0.6, 0))
                    local botV, onB = worldToScreen(hrp.Position - Vector3.new(0, 3, 0))
                    -- gate on depth (in front of camera) so edges don't flicker
                    if dist <= S.esp.maxdist and onT and onB then
                        local h = math.abs(topV.Y - botV.Y)
                        local w = h * 0.55
                        local x = topV.X - w / 2
                        local y = math.min(topV.Y, botV.Y)
                        -- box
                        set.box.Visible = S.esp.box
                        set.boxOut.Visible = S.esp.box and S.esp.outline
                        if S.esp.box then
                            set.box.Filled = S.esp.filled
                            set.box.Transparency = S.esp.filled and 0.30 or 1
                            set.box.Size = Vector2.new(w, h);    set.box.Position = Vector2.new(x, y)
                            set.boxOut.Size = Vector2.new(w, h);  set.boxOut.Position = Vector2.new(x, y)
                        end
                        -- name (display name or @username)
                        set.name.Visible = S.esp.name
                        if S.esp.name then
                            set.name.Size = S.esp.textsize
                            set.name.Text = (S.esp.nameType == 2) and ("@" .. plr.Name) or plr.DisplayName
                            set.name.Position = Vector2.new(topV.X, y - (S.esp.textsize + 3))
                        end
                        -- distance
                        set.dist.Visible = S.esp.dist
                        if S.esp.dist then
                            set.dist.Size = math.max(9, S.esp.textsize - 1)
                            set.dist.Text = string.format("%dm", math.floor(dist))
                            set.dist.Position = Vector2.new(topV.X, y + h + 2)
                        end
                        -- health
                        set.hp.Visible = S.esp.health
                        if S.esp.health then
                            set.hp.Size = math.max(9, S.esp.textsize - 1)
                            local hum = getHum(plr)
                            local hp = hum and math.floor(hum.Health) or 0
                            set.hp.Text = tostring(hp)
                            set.hp.Position = Vector2.new(x - 12, y)
                        end
                        -- tracer
                        set.tracer.Visible = S.esp.tracer
                        if S.esp.tracer then
                            local fromPt
                            if S.esp.tracerFrom == 2 then
                                fromPt = Vector2.new(vp.X / 2, 0)
                            elseif S.esp.tracerFrom == 3 then
                                fromPt = m
                            else
                                fromPt = Vector2.new(vp.X / 2, vp.Y + screenInset.Y)
                            end
                            set.tracer.From = fromPt
                            set.tracer.To = Vector2.new(topV.X, y + h)
                        end
                    else
                        hideEsp(set)
                    end
                else
                    hideEsp(set)
                end
            elseif set then
                hideEsp(set)
            end

            -- aimview
            local line = hasDrawing and ((S.aimview.on and getAimLine(plr)) or aimviewLines[plr]) or nil
            if line then
                local lookDir = lookCache[plr]
                local enemyOk = not (S.aimview.enemyOnly and LocalPlayer.Team and plr.Team == LocalPlayer.Team)
                local aimHead = getChar(plr) and getChar(plr):FindFirstChild("Head")
                if S.aimview.on and lookDir and enemyOk and aimHead and alive(plr) then
                    local fromV, onF = worldToScreen(aimHead.Position)
                    local toV, onT2 = worldToScreen(aimHead.Position + lookDir.Unit * S.aimview.length)
                    if onF and onT2 then
                        line.Thickness = S.aimview.thickness
                        line.Transparency = 1 - S.aimview.transparency
                        line.From = fromV
                        line.To = toV
                        line.Visible = true
                    else
                        line.Visible = false
                    end
                else
                    line.Visible = false
                end
            end
        end
    end
end))

-- heartbeat for server-sided + physics steps (lower rate than render)
local afTimer = 0
keepConn(RunService.Heartbeat:Connect(function(dt)
    antiAimviewStep(dt)
    antiLockStep(dt)
    hitboxStep(dt)
    -- silent auto fire: fire the gun remote at the locked target on an interval
    if S.silent.on and S.silent.autofire and siTargetPlr then
        afTimer += dt
        if afTimer >= S.silent.autofireDelay then
            afTimer = 0
            fireSilentServer()
        end
    end
end))

----------------------------------------------------------------------
-- camera remote listener (aimview source — normal connection, not a hook)
----------------------------------------------------------------------
if Net.camera then
    keepConn(Net.camera.OnClientEvent:Connect(function(...)
        local args = { ... }
        -- best-effort parse: find a Player and a CFrame/Vector3 in the payload
        local who, look
        for _, a in ipairs(args) do
            if typeof(a) == "Instance" and a:IsA("Player") then who = a
            elseif typeof(a) == "CFrame" then look = a.LookVector
            elseif typeof(a) == "Vector3" and not look then look = a end
        end
        if who and look then lookCache[who] = look end
    end))
end

----------------------------------------------------------------------
-- menu visibility + input
----------------------------------------------------------------------
local menuOpen = false
local function setMenu(open)
    menuOpen = open
    if open then
        Root.Visible = true
        Root.Size = UDim2.fromOffset(WIN_W - 26, WIN_H - 26)
        Root.GroupTransparency = 1
        tween(Root, tw(0.30, Enum.EasingStyle.Sine), { GroupTransparency = 0 })
        tween(Root, T_SPRING, { Size = UDim2.fromOffset(WIN_W, WIN_H) })  -- spring pop
    else
        local t = tween(Root, T_MED, { GroupTransparency = 1, Size = UDim2.fromOffset(WIN_W - 18, WIN_H - 18) })
        t.Completed:Connect(function()
            if not menuOpen then Root.Visible = false end
        end)
    end
end

keepConn(UserInputService.InputBegan:Connect(function(input, gpe)
    if gpe then return end
    if input.KeyCode == Enum.KeyCode.RightShift then
        setMenu(not menuOpen)
    elseif input.KeyCode == Enum.KeyCode.End then
        notify("unloaded", 1.5)
        task.wait(0.05)
        unload()
    elseif input.KeyCode == S.lock.key then
        lockKeyDown = true
        if not S.lock.hold then S.lock.toggleState = not S.lock.toggleState end
    elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
        -- manual fire: send the server shot at the locked target (auto fire handles itself)
        if S.silent.on and not S.silent.autofire then
            fireSilentServer()
        end
    end
end))
keepConn(UserInputService.InputEnded:Connect(function(input)
    if input.KeyCode == S.lock.key then lockKeyDown = false end
end))

----------------------------------------------------------------------
-- boot
----------------------------------------------------------------------
-- keep camera reference fresh across respawns
keepConn(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    if Workspace.CurrentCamera then Camera = Workspace.CurrentCamera end
end))

selectTab("lock")
-- start hidden, then animate in
Root.Visible = false
Root.GroupTransparency = 1
task.defer(function()
    -- align indicator to first tab after layout settles
    local b = tabs["lock"].btn
    Indicator.Position = UDim2.fromOffset(0, b.AbsolutePosition.Y - Root.AbsolutePosition.Y + 4)
    setMenu(true)
end)

notify("loaded  ·  rightshift menu  ·  end unload", 4)
if not hasDrawing then notify("no drawing api — esp/fov/aimview off", 5) end
if not GUN_CONFIGURED then notify("silent aim: configure gun remote (silent tab → dump remotes)", 6) end
print(string.format("[bw] loaded. drawing:%s  silent-configured:%s  camera-remote:%s",
    tostring(hasDrawing),
    tostring(GUN_CONFIGURED),
    Net.camera and Net.camera.Name or "none"))
