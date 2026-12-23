-- Kay was here Lol // Satella Hub + FishHelper (UI Fix)

pcall(function()
	game:GetService("StarterGui"):SetCore("SendNotification", {
		Title = "Satella Hub",
		Text = "FishHelper (Ginour / FishNamedKay) + Multi-Script Hub",
		Duration = 6,
	})
end)

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ENV = (getgenv and getgenv()) or _G

local lp = Players.LocalPlayer

------------------------------------------------------------
-- SATELLA HUB CORE (MULTI-SCRIPT MANAGER)
------------------------------------------------------------
ENV.SatellaHub = ENV.SatellaHub or {
	Scripts = {},
	Logs = {},
	Listeners = {},
}

local Hub = ENV.SatellaHub

function Hub.Log(msg)
	local line = os.date("%H:%M:%S") .. " " .. tostring(msg)
	table.insert(Hub.Logs, 1, line)
	if #Hub.Logs > 40 then table.remove(Hub.Logs) end
	for _, fn in ipairs(Hub.Listeners) do
		pcall(fn, line)
	end
end

function Hub.Register(name, opts)
	Hub.Scripts[name] = {
		name = name,
		desc = opts.desc or "Luau module",
		category = opts.category or "Utility",
		running = false,
		start = opts.start,
		stop = opts.stop,
	}
end

function Hub.Run(name)
	local item = Hub.Scripts[name]
	if not item or not item.start then return false end
	if item.running and item.stop then pcall(item.stop) end
	local ok, err = pcall(item.start)
	item.running = ok
	Hub.Log(ok and ("Started: " .. name) or ("Error (" .. name .. "): " .. tostring(err)))
	return ok
end

function Hub.Stop(name)
	local item = Hub.Scripts[name]
	if not item then return false end
	if item.stop then pcall(item.stop) end
	item.running = false
	Hub.Log("Stopped: " .. name)
	return true
end

------------------------------------------------------------
-- FISHHELPER ENGINE & CONFIG
------------------------------------------------------------
local PRESETS = {
	Fast = {
		QUICK = 0.10,
		ROUNDS = { { 64, 0.01 }, { 6, 0.07 }, { 2, 0.35 } },
		DEPTH = 8,
		MIN_NODES = 250,
	},
	Balanced = {
		QUICK = 0.18,
		ROUNDS = { { 99, 0.02 }, { 10, 0.16 }, { 4, 0.9 } },
		DEPTH = 12,
		MIN_NODES = 600,
	},
	Max = {
		QUICK = 0.25,
		ROUNDS = { { 128, 0.035 }, { 14, 0.3 }, { 5, 1.8 } },
		DEPTH = 18,
		MIN_NODES = 1200,
	},
}

local CFG = {
	ENABLED = true,
	SHOW_ARROWS = true,
	SHOW_BAD = true,
	PRESET = "Fast",
	QUICK = PRESETS.Fast.QUICK,
	ROUNDS = PRESETS.Fast.ROUNDS,
	DEPTH = PRESETS.Fast.DEPTH,
	MIN_NODES = PRESETS.Fast.MIN_NODES,
	NEAR = 60,
	GREAT_GAP = 150,
	BRILLIANT_GAP = 30,
	WINNING = 400,
	LOSING = -150,
	SAC = 2,
	PONDER = true,
	AUTO_PREMOVE = false, -- opt-in: only execute after a verified unique legal opponent reply
}

local VAL = { [0] = 0, 1, 3, 3, 5, 9, 0 }
local PROMO, NONE = { 5, 4, 3, 2 }, { false }
local PROMO_LETTER = { [5] = "Q", [4] = "R", [3] = "B", [2] = "N" }
local STALE = {}

local COLORS = {
	book      = { Color3.fromRGB(168, 130, 86),  "B"  },
	brilliant = { Color3.fromRGB(27, 172, 166),  "!!" },
	great     = { Color3.fromRGB(58, 128, 235),  "!"  },
	excellent = { Color3.fromRGB(145, 220, 110), "2"  },
	best      = { Color3.fromRGB(150, 188, 75),  "★"  },
	forced    = { Color3.fromRGB(255, 36, 0),     "!"  }, -- mandatory opponent move: scarlet red
	good      = { Color3.fromRGB(120, 175, 90),  "✓"  },
	inacc     = { Color3.fromRGB(240, 200, 60),  "?"  },
	mistake   = { Color3.fromRGB(235, 130, 40),  "??" },
	blunder   = { Color3.fromRGB(215, 55, 50),   "#"  },
}

if ENV.__FishHelperStop then pcall(ENV.__FishHelperStop) end

local alive, layer, folder, ui, spinConn, loopTask = true, nil, nil, nil, nil, nil
local bestMove, apiRef = nil, nil
local pendingPremove = nil
local evalCache = {}

local function clearVisuals()
	if layer then layer:ClearAllChildren() end
	if folder then folder:ClearAllChildren() end
end

local function applyPreset(name)
	local p = PRESETS[name]
	if not p then return end
	CFG.PRESET = name
	CFG.QUICK = p.QUICK
	CFG.ROUNDS = p.ROUNDS
	CFG.DEPTH = p.DEPTH
	CFG.MIN_NODES = p.MIN_NODES
end

local function make(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	o.Parent = parent
	return o
end

------------------------------------------------------------
-- EVAL BAR + ACCURACY + HUB UI
------------------------------------------------------------
local stats = { [1] = { sum = 0, n = 0 }, [-1] = { sum = 0, n = 0 } }
local pending, curId, myColor = nil, nil, nil

local function winPct(cp)
	cp = math.clamp(cp, -1000, 1000)
	return 50 + 50 * (2 / (1 + math.exp(-0.00368208 * cp)) - 1)
end

local function accOf(before, after)
	local d = math.max(0, winPct(before) - winPct(after))
	return math.clamp(103.1668 * math.exp(-0.04354 * d) - 3.1669, 0, 100), d
end

local function rate(d)
	if d < 2  then return "Best",       COLORS.best[1]      end
	if d < 5  then return "Excellent",  COLORS.excellent[1] end
	if d < 10 then return "Inaccuracy", COLORS.inacc[1]     end
	if d < 20 then return "Mistake",    COLORS.mistake[1]   end
	return "Blunder", COLORS.blunder[1]
end

local function fmtEval(w)
	if w > 29800 then return "M" .. math.ceil((30001 - w) / 2) end
	if w < -29800 then return "-M" .. math.ceil((30001 + w) / 2) end
	return string.format("%+.1f", w / 100)
end

local enterMoveBusy = false
local setStatus -- forward declaration used by the Enter handler

local function triggerBestMove()
    if enterMoveBusy or not alive or not bestMove or not apiRef then
        return false
    end

    local move = {
        f = bestMove.f,
        t = bestMove.t,
        p = bestMove.p,
    }

    enterMoveBusy = true

    local function fail(message)
        enterMoveBusy = false

        if setStatus then
            setStatus(message, Color3.fromRGB(235, 95, 105))
        end

        Hub.Log(message)
        return false
    end

    -- Lê o estado atual da partida.
    local ok, state = pcall(function()
        return apiRef:Invoke("state")
    end)

    if not ok or type(state) ~= "table" then
        return fail("Could not read current chess state.")
    end

    if state.status ~= "playing" or not state.board then
        return fail("No active chess game.")
    end

    -- Confirma que é a vez do jogador.
    local expectedTurn = state.color == "w" and 1 or -1

    if state.turn ~= expectedTurn then
        return fail("It is not your turn.")
    end

    if type(state.id) ~= "number" and type(state.id) ~= "string" then
        return fail("Invalid chess table ID.")
    end

    if type(move.f) ~= "number" or type(move.t) ~= "number"
        or move.f < 1 or move.f > 64 or move.t < 1 or move.t > 64 then
        return fail("Invalid move coordinates.")
    end

    local boardBefore = table.clone(state.board)
    local oldPly = tonumber(state.ply) or 0
    local gameId = state.id

    -- Localiza o RemoteEvent de movimento.
    local remotes = RS:FindFirstChild("ChessRemotes")
    local remote = remotes and remotes:FindFirstChild("Move")

    if not remote or not remote:IsA("RemoteEvent") then
        return fail("ChessRemotes.Move was not found.")
    end

    -- Envia somente a melhor jogada atual.
    local sent, sendError = pcall(function()
        remote:FireServer(gameId, move.f, move.t, move.p)
    end)

    if not sent then
        return fail("Move sending failed: " .. tostring(sendError))
    end

    -- Aguarda a confirmação de que o tabuleiro realmente mudou.
    local confirmed = false

    for attempt = 1, 20 do
        task.wait(0.1)

        local readOK, newState = pcall(function()
            return apiRef:Invoke("state")
        end)

        if readOK and type(newState) == "table" then
            if newState.id ~= gameId then
                return fail("Game changed before move confirmation.")
            end

            local newPly = tonumber(newState.ply) or 0

            if newPly > oldPly then
                for i = 1, 64 do
                    if (boardBefore[i] or 0) ~= (newState.board[i] or 0) then
                        confirmed = true
                        break
                    end
                end

                if confirmed then
                    break
                end
            end
        end
    end

    enterMoveBusy = false

    if not confirmed then
        setStatus(
            "Move not confirmed • check the board",
            Color3.fromRGB(235, 95, 105)
        )

        Hub.Log("Move was sent, but board change was not confirmed.")
        return false
    end

    if bestMove
        and bestMove.f == move.f
        and bestMove.t == move.t
        and bestMove.p == move.p then
        bestMove = nil
    end

    setStatus(
        "Move confirmed • " .. tostring(move.f) .. " → " .. tostring(move.t),
        Color3.fromRGB(145, 220, 110)
    )

    Hub.Log("ChessBlox move confirmed successfully.")

    return true
end

-- Enter executa somente uma jogada por pressionamento.
if ENV.__FishHelperEnterConnection then
    pcall(function()
        ENV.__FishHelperEnterConnection:Disconnect()
    end)
end

ENV.__FishHelperEnterConnection = UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if input.KeyCode ~= Enum.KeyCode.Return
        and input.KeyCode ~= Enum.KeyCode.KeypadEnter then
        return
    end

    if UserInputService:GetFocusedTextBox() then
        return
    end

    triggerBestMove()
end)

setStatus = function(text, col)
	if not ui or not ui.statusLbl or not ui.statusLbl.Parent then return end
	ui.statusLbl.Text = text
	ui.statusLbl.TextColor3 = col or Color3.fromRGB(248, 242, 242)
end

local function buildUI()
	if ui and ui.gui and ui.gui.Parent then return ui end
	local lateSource = [=[
--[[
	User Interface Library
	Made by Late
]]

--// Connections
local GetService = game.GetService
local Connect = game.Loaded.Connect
local Wait = game.Loaded.Wait
local Clone = game.Clone 
local Destroy = game.Destroy 

if (not game:IsLoaded()) then
	local Loaded = game.Loaded
	Loaded.Wait(Loaded);
end

--// Important 
local Setup = {
	Keybind = Enum.KeyCode.LeftControl,
	Transparency = 0.2,
	ThemeMode = "Light",
	Size = nil,
}

-- Fixed Light palette. The sidebar is styled separately in near-black;
-- the content pane remains bright and slightly translucent over the wallpaper.
local Theme = {
	Primary = Color3.fromRGB(18, 18, 22),
	Secondary = Color3.fromRGB(247, 248, 251),
	Component = Color3.fromRGB(239, 241, 246),
	Interactables = Color3.fromRGB(222, 225, 233),
	Tab = Color3.fromRGB(72, 74, 86),
	Title = Color3.fromRGB(25, 27, 34),
	Description = Color3.fromRGB(91, 95, 108),
	Shadow = Color3.fromRGB(0, 0, 0),
	Outline = Color3.fromRGB(205, 209, 219),
	Icon = Color3.fromRGB(65, 68, 80),
}

--// Services & Functions
local Type, Blur = nil
local LocalPlayer = GetService(game, "Players").LocalPlayer;
local Services = {
	Insert = GetService(game, "InsertService");
	Tween = GetService(game, "TweenService");
	Run = GetService(game, "RunService");
	Input = GetService(game, "UserInputService");
}

local Player = {
	Mouse = LocalPlayer:GetMouse();
	GUI = LocalPlayer.PlayerGui;
}

local Tween = function(Object : Instance, Speed : number, Properties : {},  Info : { EasingStyle: Enum?, EasingDirection: Enum? })
	local Style, Direction

	if Info then
		Style, Direction = Info["EasingStyle"], Info["EasingDirection"]
	else
		Style, Direction = Enum.EasingStyle.Sine, Enum.EasingDirection.Out
	end

	return Services.Tween:Create(Object, TweenInfo.new(Speed, Style, Direction), Properties):Play()
end

local SetProperty = function(Object: Instance, Properties: {})
	for Index, Property in next, Properties do
		Object[Index] = (Property);
	end

	return Object
end

local Multiply = function(Value, Amount)
	local New = {
		Value.X.Scale * Amount;
		Value.X.Offset * Amount;
		Value.Y.Scale * Amount;
		Value.Y.Offset * Amount;
	}

	return UDim2.new(unpack(New))
end

local Color = function(Color, Factor, Mode)
	Mode = Mode or Setup.ThemeMode

	if Mode == "Light" then
		return Color3.fromRGB((Color.R * 255) - Factor, (Color.G * 255) - Factor, (Color.B * 255) - Factor)
	else
		return Color3.fromRGB((Color.R * 255) + Factor, (Color.G * 255) + Factor, (Color.B * 255) + Factor)
	end
end

local Drag = function(Canvas)
	if Canvas then
		local Dragging;
		local DragInput;
		local Start;
		local StartPosition;

		local function Update(input)
			local delta = input.Position - Start
			Canvas.Position = UDim2.new(StartPosition.X.Scale, StartPosition.X.Offset + delta.X, StartPosition.Y.Scale, StartPosition.Y.Offset + delta.Y)
		end

		Connect(Canvas.InputBegan, function(Input)
			if Input.UserInputType == Enum.UserInputType.MouseButton1 or Input.UserInputType == Enum.UserInputType.Touch and not Type then
				Dragging = true
				Start = Input.Position
				StartPosition = Canvas.Position

				Connect(Input.Changed, function()
					if Input.UserInputState == Enum.UserInputState.End then
						Dragging = false
					end
				end)
			end
		end)

		Connect(Canvas.InputChanged, function(Input)
			if Input.UserInputType == Enum.UserInputType.MouseMovement or Input.UserInputType == Enum.UserInputType.Touch and not Type then
				DragInput = Input
			end
		end)

		Connect(Services.Input.InputChanged, function(Input)
			if Input == DragInput and Dragging and not Type then
				Update(Input)
			end
		end)
	end
end

Resizing = { 
	TopLeft = { X = Vector2.new(-1, 0),   Y = Vector2.new(0, -1)};
	TopRight = { X = Vector2.new(1, 0),    Y = Vector2.new(0, -1)};
	BottomLeft = { X = Vector2.new(-1, 0),   Y = Vector2.new(0, 1)};
	BottomRight = { X = Vector2.new(1, 0),    Y = Vector2.new(0, 1)};
}

Resizeable = function(Tab, Minimum, Maximum)
	task.spawn(function()
		local MousePos, Size, UIPos = nil, nil, nil

		if Tab and Tab:FindFirstChild("Resize") then
			local Positions = Tab:FindFirstChild("Resize")

			for Index, Types in next, Positions:GetChildren() do
				Connect(Types.InputBegan, function(Input)
					if Input.UserInputType == Enum.UserInputType.MouseButton1 then
						Type = Types
						MousePos = Vector2.new(Player.Mouse.X, Player.Mouse.Y)
						Size = Tab.AbsoluteSize
						UIPos = Tab.Position
					end
				end)

				Connect(Types.InputEnded, function(Input)
					if Input.UserInputType == Enum.UserInputType.MouseButton1 then
						Type = nil
					end
				end)
			end
		end

		local Resize = function(Delta)
			if Type and MousePos and Size and UIPos and Tab:FindFirstChild("Resize")[Type.Name] == Type then
				local Mode = Resizing[Type.Name]
				local NewSize = Vector2.new(Size.X + Delta.X * Mode.X.X, Size.Y + Delta.Y * Mode.Y.Y)
				NewSize = Vector2.new(math.clamp(NewSize.X, Minimum.X, Maximum.X), math.clamp(NewSize.Y, Minimum.Y, Maximum.Y))

				local AnchorOffset = Vector2.new(Tab.AnchorPoint.X * Size.X, Tab.AnchorPoint.Y * Size.Y)
				local NewAnchorOffset = Vector2.new(Tab.AnchorPoint.X * NewSize.X, Tab.AnchorPoint.Y * NewSize.Y)
				local DeltaAnchorOffset = NewAnchorOffset - AnchorOffset

				Tab.Size = UDim2.new(0, NewSize.X, 0, NewSize.Y)

				local NewPosition = UDim2.new(
					UIPos.X.Scale, 
					UIPos.X.Offset + DeltaAnchorOffset.X * Mode.X.X,
					UIPos.Y.Scale,
					UIPos.Y.Offset + DeltaAnchorOffset.Y * Mode.Y.Y
				)
				Tab.Position = NewPosition
			end
		end

		Connect(Player.Mouse.Move, function()
			if Type then
				Resize(Vector2.new(Player.Mouse.X, Player.Mouse.Y) - MousePos)
			end
		end)
	end)
end

--// Setup [UI]
if (identifyexecutor) then
	Screen = Services.Insert:LoadLocalAsset("rbxassetid://18490507748");
	Blur = { new = function() return { root = nil } end };
else
	Screen = (script.Parent);
	Blur = require(script.Blur)
end

Screen.Main.Visible = false
ENV = (getgenv and getgenv()) or _G
ENV.__LateScreen = Screen

xpcall(function()
	Screen.Parent = game.CoreGui
end, function() 
	Screen.Parent = Player.GUI
end)

--// Tables for Data
local Animations = {}
local Blurs = {}
local Components = (Screen:FindFirstChild("Components"));
local Library = {};
local StoredInfo = {
	["Sections"] = {};
	["Tabs"] = {}
};

--// Animations [Window]
function Animations:Open(Window: CanvasGroup, Transparency: number, UseCurrentSize: boolean)
	local Original = (UseCurrentSize and Window.Size) or Setup.Size
	local Multiplied = Multiply(Original, 1.1)
	local Shadow = Window:FindFirstChildOfClass("UIStroke")


	SetProperty(Shadow, { Transparency = 1 })
	SetProperty(Window, {
		Size = Multiplied,
		GroupTransparency = 1,
		Visible = true,
	})

	Tween(Shadow, .25, { Transparency = 0.5 })
	Tween(Window, .25, {
		Size = Original,
		GroupTransparency = Transparency or 0,
	})
end

function Animations:Close(Window: CanvasGroup)
	local Original = Window.Size
	local Multiplied = Multiply(Original, 1.1)
	local Shadow = Window:FindFirstChildOfClass("UIStroke")

	SetProperty(Window, {
		Size = Original,
	})

	Tween(Shadow, .25, { Transparency = 1 })
	Tween(Window, .25, {
		Size = Multiplied,
		GroupTransparency = 1,
	})

	task.wait(.25)
	Window.Size = Original
	Window.Visible = false
end


function Animations:Component(Component: any, Custom: boolean)	
	Connect(Component.InputBegan, function() 
		if Custom then
			Tween(Component, .25, { Transparency = .85 });
		else
			-- Keep hover states readable in both themes. Light uses a soft cool-gray tint;
			-- Dark uses a small lift. Avoid subtracting from arbitrary theme channels,
			-- which previously produced near-black controls in some Light variants.
			local hover
			if Setup.ThemeMode == "Light" then
				hover = Theme.Component:Lerp(Color3.fromRGB(235, 232, 232), 0.42)
			else
				hover = Theme.Component:Lerp(Color3.fromRGB(78, 30, 37), 0.18)
			end
			Tween(Component, .18, { BackgroundColor3 = hover });
		end
	end)

	Connect(Component.InputEnded, function() 
		if Custom then
			Tween(Component, .25, { Transparency = 1 });
		else
			Tween(Component, .25, { BackgroundColor3 = Theme.Component });
		end
	end)
end

--// Library [Window]

function Library:CreateWindow(Settings: { Title: string, Size: UDim2, Transparency: number, MinimizeKeybind: Enum.KeyCode?, Blurring: boolean, Theme: string })
	local Window = Clone(Screen:WaitForChild("Main"));
	ENV.__SatellaLateWindow = Window
	-- Custom anime wallpaper behind all Late UI controls.
	local wallpaper = Instance.new("ImageLabel")
	wallpaper.Name = "AnimeWallpaper"
	wallpaper.BackgroundTransparency = 1
	wallpaper.Size = UDim2.fromScale(1, 1)
	wallpaper.Position = UDim2.fromScale(0, 0)
	wallpaper.Image = "rbxassetid://6157895664"
	wallpaper.ImageTransparency = 0
	wallpaper.ScaleType = Enum.ScaleType.Crop
	wallpaper.ZIndex = 0
	wallpaper.Active = false
	wallpaper.Parent = Window
	local shade = Instance.new("Frame")
	shade.Name = "WallpaperShade"
	shade.Size = UDim2.fromScale(1, 1)
	shade.BackgroundColor3 = Color3.fromRGB(8, 8, 12)
	shade.BackgroundTransparency = 0.94
	shade.BorderSizePixel = 0
	shade.ZIndex = 0
	shade.Active = false
	shade.Parent = Window
	local Sidebar = Window:FindFirstChild("Sidebar");
	local Holder = Window:FindFirstChild("Main");
	local BG = Window:FindFirstChild("BackgroundShadow");
	-- Keep the wallpaper visible on both sides while preserving readable content.
	Window.BackgroundTransparency = 1
	local responsiveScale = Window:FindFirstChild("SatellaResponsiveScale")
	if not responsiveScale then
		responsiveScale = Instance.new("UIScale")
		responsiveScale.Name = "SatellaResponsiveScale"
		responsiveScale.Parent = Window
	end
	local function updateResponsiveScale()
		local camera = workspace.CurrentCamera
		if not camera then return end
		local viewport = camera.ViewportSize
		local fitX = (viewport.X - 28) / 700
		local fitY = (viewport.Y - 28) / 590
		responsiveScale.Scale = math.clamp(math.min(1, fitX, fitY), 0.72, 1)
	end
	updateResponsiveScale()
	if not Window:GetAttribute("SatellaScaleBound") then
		Window:SetAttribute("SatellaScaleBound", true)
		local camera = workspace.CurrentCamera
		if camera then camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateResponsiveScale) end
	end
	if Holder then
		Holder.BackgroundColor3 = Color3.fromRGB(247, 248, 251)
		Holder.BackgroundTransparency = 0.48
	end
	if Sidebar then
		Sidebar.BackgroundColor3 = Color3.fromRGB(10, 10, 14)
		Sidebar.BackgroundTransparency = 0.035
	end
	local Tab = Sidebar:FindFirstChild("Tab");

	local Options = {};
	local Examples = {};
	local Opened = true;
	local Maximized = false;
	local BlurEnabled = false

	for Index, Example in next, Window:GetDescendants() do
		if Example.Name:find("Example") and not Examples[Example.Name] then
			Examples[Example.Name] = Example
		end
	end

	--// UI Blur & More
	Drag(Window);
	Resizeable(Window, Vector2.new(411, 271), Vector2.new(9e9, 9e9));
	Setup.Transparency = Settings.Transparency or 0
	Setup.Size = Settings.Size
	Setup.ThemeMode = "Light"

	if Settings.Blurring then
		Blurs[Settings.Title] = Blur.new(Window, 5)
		BlurEnabled = true
	end

	if Settings.MinimizeKeybind then
		Setup.Keybind = Settings.MinimizeKeybind
	end

	--// Animate
	local Close = function()
		if Opened then
			if BlurEnabled and Blurs[Settings.Title] and Blurs[Settings.Title].root then
				Blurs[Settings.Title].root.Parent = nil
			end

			Opened = false
			Animations:Close(Window)
			Window.Visible = false
		else
			Animations:Open(Window, Setup.Transparency)
			Opened = true

			if BlurEnabled and Blurs[Settings.Title] and Blurs[Settings.Title].root then
				Blurs[Settings.Title].root.Parent = workspace.CurrentCamera
			end
		end
	end

	for Index, Button in next, Sidebar.Top.Buttons:GetChildren() do
		if Button:IsA("TextButton") then
			local Name = Button.Name
			Animations:Component(Button, true)

			Connect(Button.MouseButton1Click, function() 
				if Name == "Close" then
					Close()
				elseif Name == "Maximize" then
					if Maximized then
						Maximized = false
						Tween(Window, .15, { Size = Setup.Size });
					else
						Maximized = true
						Tween(Window, .15, { Size = UDim2.fromScale(1, 1), Position = UDim2.fromScale(0.5, 0.5 )});
					end
				elseif Name == "Minimize" then
					if Opened then
						Opened = false
						if BlurEnabled and Blurs[Settings.Title] and Blurs[Settings.Title].root then
							Blurs[Settings.Title].root.Parent = nil
						end
						Animations:Close(Window)
					end
				end
			end)
		end
	end

	Services.Input.InputBegan:Connect(function(Input, Focused) 
		if (Input == Setup.Keybind or Input.KeyCode == Setup.Keybind) and not Focused then
			Close()
		end
	end)

	--// Tab Functions

	function Options:SetTab(Name: string)
		for Index, Button in next, Tab:GetChildren() do
			if Button:IsA("TextButton") then
				local Opened, SameName = Button.Value, (Button.Name == Name);
				local Padding = Button:FindFirstChildOfClass("UIPadding");

				if SameName and not Opened.Value then
					Tween(Padding, .25, { PaddingLeft = UDim.new(0, 25) });
					Tween(Button, .25, { BackgroundColor3 = Color3.fromRGB(64, 29, 43), BackgroundTransparency = 0.20, Size = UDim2.new(1, -15, 0, 30) });
					SetProperty(Opened, { Value = true });
				elseif not SameName and Opened.Value then
					Tween(Padding, .25, { PaddingLeft = UDim.new(0, 20) });
					Tween(Button, .25, { BackgroundTransparency = 1, Size = UDim2.new(1, -44, 0, 30) });
					SetProperty(Opened, { Value = false });
				end
			end
		end

		for Index, Main in next, Holder:GetChildren() do
			if Main:IsA("CanvasGroup") then
				local Opened, SameName = Main.Value, (Main.Name == Name);
				local Scroll = Main:FindFirstChild("ScrollingFrame");

				if SameName and not Opened.Value then
					Opened.Value = true
					Main.Visible = true

					Tween(Main, .3, { GroupTransparency = 0 });
					Tween(Scroll["UIPadding"], .3, { PaddingTop = UDim.new(0, 5) });

				elseif not SameName and Opened.Value then
					Opened.Value = false

					Tween(Main, .15, { GroupTransparency = 1 });
					Tween(Scroll["UIPadding"], .15, { PaddingTop = UDim.new(0, 15) });	

					task.delay(.2, function()
						Main.Visible = false
					end)
				end
			end
		end
	end

	function Options:AddTabSection(Settings: { Name: string, Order: number })
		local Example = Examples["SectionExample"];
		local Section = Clone(Example);

		StoredInfo["Sections"][Settings.Name] = (Settings.Order);
		SetProperty(Section, { 
			Parent = Example.Parent,
			Text = Settings.Name,
			Name = Settings.Name,
			LayoutOrder = Settings.Order,
			Visible = true
		});
	end

	function Options:AddTab(Settings: { Title: string, Icon: string, Section: string? })
		if StoredInfo["Tabs"][Settings.Title] then 
			error("[UI LIB]: A tab with the same name has already been created") 
		end 

		local Example, MainExample = Examples["TabButtonExample"], Examples["MainExample"];
		local Section = StoredInfo["Sections"][Settings.Section];
		local Main = Clone(MainExample);
		local Tab = Clone(Example);

		if not Settings.Icon then
			Destroy(Tab["ICO"]);
		else
			SetProperty(Tab["ICO"], { Image = Settings.Icon });
		end

		StoredInfo["Tabs"][Settings.Title] = { Tab }
		SetProperty(Tab["TextLabel"], { Text = Settings.Title });

		SetProperty(Main, { 
			Parent = MainExample.Parent,
			Name = Settings.Title;
		});

		SetProperty(Tab, { 
			Parent = Example.Parent,
			LayoutOrder = Section or #StoredInfo["Sections"] + 1,
			Name = Settings.Title;
			Visible = true;
		});

		Tab.MouseButton1Click:Connect(function()
			Options:SetTab(Tab.Name);
		end)

		return Main.ScrollingFrame
	end
	
	--// Notifications
	
	function Options:Notify(Settings: { Title: string, Description: string, Duration: number }) 
		local Notification = Clone(Components["Notification"]);
		local Title, Description = Options:GetLabels(Notification);
		local Timer = Notification["Timer"];
		
		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Notification, {
			Parent = Screen["Frame"],
		})
		
		task.spawn(function() 
			local Duration = Settings.Duration or 2
			local Wait = task.wait;
			
			Animations:Open(Notification, Setup.Transparency, true); Tween(Timer, Duration, { Size = UDim2.new(0, 0, 0, 4) });
			Wait(Duration);
			Animations:Close(Notification);
			Wait(1);
			Notification:Destroy();
		end)
	end

	--// Component Functions

	function Options:GetLabels(Component)
		local Labels = Component:FindFirstChild("Labels")

		return Labels.Title, Labels.Description
	end

	function Options:AddSection(Settings: { Name: string, Tab: Instance }) 
		local Section = Clone(Components["Section"]);
		SetProperty(Section, {
			Text = Settings.Name,
			Parent = Settings.Tab,
			Visible = true,
		})
	end
	
	function Options:AddButton(Settings: { Title: string, Description: string, Tab: Instance, Callback: any }) 
		local Button = Clone(Components["Button"]);
		local Title, Description = Options:GetLabels(Button);

		Connect(Button.MouseButton1Click, Settings.Callback)
		Animations:Component(Button)
		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Button, {
			Name = Settings.Title,
			Parent = Settings.Tab,
			Visible = true,
		})
	end

	function Options:AddInput(Settings: { Title: string, Description: string, Tab: Instance, Callback: any }) 
		local Input = Clone(Components["Input"]);
		local Title, Description = Options:GetLabels(Input);
		local TextBox = Input["Main"]["Input"];

		Connect(Input.MouseButton1Click, function() 
			TextBox:CaptureFocus()
		end)

		Connect(TextBox.FocusLost, function() 
			Settings.Callback(TextBox.Text)
		end)

		Animations:Component(Input)
		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Input, {
			Name = Settings.Title,
			Parent = Settings.Tab,
			Visible = true,
		})
	end

	function Options:AddToggle(Settings: { Title: string, Description: string, Default: boolean, Tab: Instance, Callback: any }) 
		local Toggle = Clone(Components["Toggle"]);
		local Title, Description = Options:GetLabels(Toggle);

		local On = Toggle["Value"];
		local Main = Toggle["Main"];
		local Circle = Main["Circle"];
		
		local Set = function(Value)
			if Value then
				Tween(Main,   .2, { BackgroundColor3 = Color3.fromRGB(255, 36, 0) });
				Tween(Circle, .2, { BackgroundColor3 = Color3.fromRGB(255, 255, 255), Position = UDim2.new(1, -16, 0.5, 0) });
			else
				Tween(Main,   .2, { BackgroundColor3 = Theme.Interactables });
				Tween(Circle, .2, { BackgroundColor3 = Theme.Primary, Position = UDim2.new(0, 3, 0.5, 0) });
			end
			
			On.Value = Value
		end 

		Connect(Toggle.MouseButton1Click, function()
			local Value = not On.Value

			Set(Value)
			Settings.Callback(Value)
		end)

		Animations:Component(Toggle);
		Set(Settings.Default);
		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Toggle, {
			Name = Settings.Title,
			Parent = Settings.Tab,
			Visible = true,
		})
	end
	
	function Options:AddKeybind(Settings: { Title: string, Description: string, Tab: Instance, Callback: any }) 
		local Dropdown = Clone(Components["Keybind"]);
		local Title, Description = Options:GetLabels(Dropdown);
		local Bind = Dropdown["Main"].Options;
		
		local Mouse = { Enum.UserInputType.MouseButton1, Enum.UserInputType.MouseButton2, Enum.UserInputType.MouseButton3 }; 
		local Types = { 
			["Mouse"] = "Enum.UserInputType.MouseButton", 
			["Key"] = "Enum.KeyCode." 
		}
		
		Connect(Dropdown.MouseButton1Click, function()
			local Time = tick();
			local Detect, Finished
			
			SetProperty(Bind, { Text = "..." });
			Detect = Connect(game.UserInputService.InputBegan, function(Key, Focused) 
				local InputType = (Key.UserInputType);
				
				if not Finished and not Focused then
					Finished = (true)
					
					if table.find(Mouse, InputType) then
						Settings.Callback(Key);
						SetProperty(Bind, {
							Text = tostring(InputType):gsub(Types.Mouse, "MB")
						})
					elseif InputType == Enum.UserInputType.Keyboard then
						Settings.Callback(Key);
						SetProperty(Bind, {
							Text = tostring(Key.KeyCode):gsub(Types.Key, "")
						})
					end
				end 
			end)
		end)

		Animations:Component(Dropdown);
		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Dropdown, {
			Name = Settings.Title,
			Parent = Settings.Tab,
			Visible = true,
		})
	end

	function Options:AddDropdown(Settings: { Title: string, Description: string, Options: {}, Tab: Instance, Callback: any }) 
		local Dropdown = Clone(Components["Dropdown"]);
		local Title, Description = Options:GetLabels(Dropdown);
		local Text = Dropdown["Main"].Options;

		Connect(Dropdown.MouseButton1Click, function()
			local Example = Clone(Examples["DropdownExample"]);
			local Buttons = Example["Top"]["Buttons"];

			Tween(BG, .25, { BackgroundTransparency = 0.6 });
			SetProperty(Example, { Parent = Window });
			Animations:Open(Example, 0, true)

			for Index, Button in next, Buttons:GetChildren() do
				if Button:IsA("TextButton") then
					Animations:Component(Button, true)

					Connect(Button.MouseButton1Click, function()
						Tween(BG, .25, { BackgroundTransparency = 1 });
						Animations:Close(Example);
						task.wait(2)
						Destroy(Example);
					end)
				end
			end

			local selectedButton
			for Index, Option in next, Settings.Options do
				local Button = Clone(Examples["DropdownButtonExample"]);
				local Title, Description = Options:GetLabels(Button);
				local Selected = Button["Value"];

				Animations:Component(Button);
				SetProperty(Title, { Text = Index, TextColor3 = Theme.Title });
				SetProperty(Button, { Parent = Example.ScrollingFrame, Visible = true, BackgroundColor3 = Theme.Component, AutoButtonColor = false });
				local optionStroke = Button:FindFirstChildOfClass("UIStroke");
				if optionStroke then optionStroke.Color = Theme.Outline; optionStroke.Transparency = 0.55 end
				Connect(Button.MouseEnter, function()
					Tween(Button, .12, { BackgroundColor3 = Theme.Interactables });
					if Title then Title.TextColor3 = Theme.Title end
				end)
				Connect(Button.MouseLeave, function()
					if not Selected.Value then Tween(Button, .12, { BackgroundColor3 = Theme.Component }) end
					if Title then Title.TextColor3 = Theme.Title end
				end)
				Destroy(Description);

				Connect(Button.MouseButton1Click, function()
					if selectedButton and selectedButton.Parent then
						local oldValue = selectedButton:FindFirstChild("Value")
						if oldValue then oldValue.Value = false end
						selectedButton.BackgroundColor3 = Theme.Component
					end
					selectedButton = Button
					Selected.Value = true
					Tween(Button, .16, { BackgroundColor3 = Theme.Interactables })
					Text.Text = Index
					pcall(Settings.Callback, Option)
					Tween(BG, .2, { BackgroundTransparency = 1 })
					Animations:Close(Example)
					task.delay(.3, function()
						if Example and Example.Parent then Destroy(Example) end
					end)
				end)
			end
		end)

		Animations:Component(Dropdown);
		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Dropdown, {
			Name = Settings.Title,
			Parent = Settings.Tab,
			Visible = true,
		})
	end

	function Options:AddSlider(Settings: { Title: string, Description: string, MaxValue: number, AllowDecimals: boolean, DecimalAmount: number, Tab: Instance, Callback: any }) 
		local Slider = Clone(Components["Slider"]);
		local Title, Description = Options:GetLabels(Slider);

		local Main = Slider["Slider"];
		local Amount = Main["Main"].Input;
		local Slide = Main["Slide"];
		local Fire = Slide["Fire"];
		local Fill = Slide["Highlight"];
		local Circle = Fill["Circle"];
		-- Scarlet accent on the transparency slider: track stays neutral,
		-- while the filled portion, thumb and thumb outline use the same accent.
		local SliderScarlet = Color3.fromRGB(255, 36, 0)
		if Fill and Fill:IsA("GuiObject") then
			Fill.BackgroundColor3 = SliderScarlet
			for _, child in ipairs(Fill:GetChildren()) do
				if child:IsA("UIStroke") then child.Color = SliderScarlet end
			end
		end
		if Circle and Circle:IsA("GuiObject") then
			Circle.BackgroundColor3 = SliderScarlet
			for _, child in ipairs(Circle:GetChildren()) do
				if child:IsA("UIStroke") then child.Color = SliderScarlet end
			end
		end
		if Slide and Slide:IsA("GuiObject") then Slide.BackgroundColor3 = Color3.fromRGB(224, 224, 229) end

		local Active = false
		local Value = 0
		
		local SetNumber = function(Number)
			if Settings.AllowDecimals then
				local Power = 10 ^ (Settings.DecimalAmount or 2)
				Number = math.floor(Number * Power + 0.5) / Power
			else
				Number = math.round(Number)
			end
			
			return Number
		end

		local Update = function(Number)
			local Scale = (Player.Mouse.X - Slide.AbsolutePosition.X) / Slide.AbsoluteSize.X			
			Scale = (Scale > 1 and 1) or (Scale < 0 and 0) or Scale
			
			if Number then
				Number = (Number > Settings.MaxValue and Settings.MaxValue) or (Number < 0 and 0) or Number
			end
			
			Value = SetNumber(Number or (Scale * Settings.MaxValue))
			Amount.Text = Value
			Fill.Size = UDim2.fromScale((Number and Number / Settings.MaxValue) or Scale, 1)
			Settings.Callback(Value)
		end

		local Activate = function()
			Active = true

			repeat task.wait()
				Update()
			until not Active
		end
		
		Connect(Amount.FocusLost, function() 
			Update(tonumber(Amount.Text) or 0)
		end)

		Connect(Fire.MouseButton1Down, Activate)
		Connect(Services.Input.InputEnded, function(Input) 
			if Input.UserInputType == Enum.UserInputType.MouseButton1 or Input.UserInputType == Enum.UserInputType.Touch then
				Active = false
			end
		end)

		Fill.Size = UDim2.fromScale(Value, 1);
		Animations:Component(Slider);
		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Slider, {
			Name = Settings.Title,
			Parent = Settings.Tab,
			Visible = true,
		})
	end

	function Options:AddParagraph(Settings: { Title: string, Description: string, Tab: Instance }) 
		local Paragraph = Clone(Components["Paragraph"]);
		local Title, Description = Options:GetLabels(Paragraph);

		SetProperty(Title, { Text = Settings.Title });
		SetProperty(Description, { Text = Settings.Description });
		SetProperty(Paragraph, {
			Parent = Settings.Tab,
			Visible = true,
		})
	end

	local Themes = {
		Names = {	
			["Paragraph"] = function(Label)
				if Label:IsA("TextButton") then
					Label.BackgroundColor3 = Theme.Component;
				end
			end,
			
			["Title"] = function(Label)
				if Label:IsA("TextLabel") then
					Label.TextColor3 = Theme.Title
				end
			end,

			["Description"] = function(Label)
				if Label:IsA("TextLabel") then
					Label.TextColor3 = Theme.Description
				end
			end,
			
			["Section"] = function(Label)
				if Label:IsA("TextLabel") then
					Label.TextColor3 = Theme.Title
				end
			end,

			["Options"] = function(Label)
				if Label:IsA("TextLabel") and Label.Parent.Name == "Main" then
					Label.TextColor3 = Theme.Title
				end
			end,
			
			["Notification"] = function(Label)
				if Label:IsA("CanvasGroup") then
					Label.BackgroundColor3 = Theme.Primary
					Label.UIStroke.Color = Theme.Outline
				end
			end,

			["TextLabel"] = function(Label)
				if Label:IsA("TextLabel") and Label.Parent:FindFirstChild("List") then
					Label.TextColor3 = Theme.Tab
				end
			end,

			["Main"] = function(Label)
				if Label:IsA("Frame") then

					if Label.Parent == Window then
						Label.BackgroundColor3 = Theme.Secondary
					elseif Label.Parent:FindFirstChild("Value") then
						local Toggle = Label.Parent.Value 
						local Circle = Label:FindFirstChild("Circle")
						
						if not Toggle.Value then
							Label.BackgroundColor3 = Theme.Interactables
							Label.Circle.BackgroundColor3 = Theme.Primary
						end
					else
						Label.BackgroundColor3 = Theme.Interactables
					end
				elseif Label:FindFirstChild("Padding") then
					Label.TextColor3 = Theme.Title
				end
			end,

			["Amount"] = function(Label)
				if Label:IsA("Frame") then
					Label.BackgroundColor3 = Theme.Interactables
				end
			end,

			["Slide"] = function(Label)
				if Label:IsA("Frame") then
					Label.BackgroundColor3 = Theme.Interactables
				end
			end,

			["Input"] = function(Label)
				if Label:IsA("TextLabel") then
					Label.TextColor3 = Theme.Title
				elseif Label:FindFirstChild("Labels") then
					Label.BackgroundColor3 = Theme.Component
				elseif Label:IsA("TextBox") and Label.Parent.Name == "Main" then
					Label.TextColor3 = Theme.Title
				end
			end,

			["Outline"] = function(Stroke)
				if Stroke:IsA("UIStroke") then
					Stroke.Color = Theme.Outline
				end
			end,

			["DropdownExample"] = function(Label)
				Label.BackgroundColor3 = Theme.Secondary
			end,

			["Underline"] = function(Label)
				if Label:IsA("Frame") then
					Label.BackgroundColor3 = Theme.Outline
				end
			end,
		},

		Classes = {
			["ImageLabel"] = function(Label)
				if Label.Image ~= "rbxassetid://6644618143" then
					Label.ImageColor3 = Theme.Icon
				end
			end,

			["TextLabel"] = function(Label)
				if Label:FindFirstChild("Padding") then
					Label.TextColor3 = Theme.Title
				end
			end,

			["TextButton"] = function(Label)
				if Label:FindFirstChild("Labels") then
					Label.BackgroundColor3 = Theme.Component
				end
			end,

			["ScrollingFrame"] = function(Label)
				Label.ScrollBarImageColor3 = Theme.Component
			end,
		},
	}

	function Options:SetTheme(Info)
		Theme = Info or Theme
		Setup.ThemeMode = "Light"

		Window.BackgroundColor3 = Theme.Primary
		Window.BackgroundTransparency = 1
		Holder.BackgroundColor3 = Theme.Secondary
		Holder.BackgroundTransparency = 0.48
		if Sidebar then
			Sidebar.BackgroundColor3 = Color3.fromRGB(10, 10, 14)
			Sidebar.BackgroundTransparency = 0.035
		end
		local windowStroke = Window:FindFirstChildOfClass("UIStroke")
		if windowStroke then windowStroke.Color = Theme.Outline end

		for Index, Descendant in next, Window:GetDescendants() do
			local Name, Class =  Themes.Names[Descendant.Name],  Themes.Classes[Descendant.ClassName]

			if Name then
				Name(Descendant);
			elseif Class then
				Class(Descendant);
			end
		end
	end

	--// Changing Settings

	function Options:SetSetting(Setting, Value) --// Available settings - Size, Transparency, Blur, Theme
		if Setting == "Size" then
			
			Window.Size = Value
			Setup.Size = Value
			
		elseif Setting == "Transparency" then
			
			Window.GroupTransparency = Value
			Setup.Transparency = Value
			
			for Index, Notification in next, Screen:GetDescendants() do
				if Notification:IsA("CanvasGroup") and Notification.Name == "Notification" then
					Notification.GroupTransparency = Value
				end
			end
			
		elseif Setting == "Blur" then
			
			local AlreadyBlurred, Root = Blurs[Settings.Title], nil
			
			if AlreadyBlurred then
				Root = Blurs[Settings.Title]["root"]
			end
			
			if Value then
				BlurEnabled = true

				if not AlreadyBlurred or not Root then
					Blurs[Settings.Title] = Blur.new(Window, 5)
				elseif Root and not Root.Parent then
					Root.Parent = workspace.CurrentCamera
				end
			elseif not Value and (AlreadyBlurred and Root and Root.Parent) then
				Root.Parent = nil
				BlurEnabled = false
			end
			
		elseif Setting == "Theme" and typeof(Value) == "table" then
			
			Options:SetTheme(Value)
			
		elseif Setting == "Keybind" then
			
			Setup.Keybind = Value
			
		else
			warn("Tried to change a setting that doesn't exist or isn't available to change.")
		end
	end

	SetProperty(Window, { Size = Settings.Size, Visible = true, Parent = Screen });
	Animations:Open(Window, Settings.Transparency or 0)

	return Options
end

return Library
]=]
	local ok, Library = pcall(function() return loadstring(lateSource)() end)
	if not ok or not Library then
		warn("Late UI failed to load: " .. tostring(Library))
		return nil
	end
	local Options = Library:CreateWindow({
		Title = "SATELLA CHESS",
		Size = UDim2.fromOffset(700, 590),
		Transparency = 0.06,
		MinimizeKeybind = Enum.KeyCode.RightControl,
		Blurring = false,
		Theme = "Light",
	})
	local LIGHT_THEME = {
		Primary = Color3.fromRGB(18, 18, 22),
		Secondary = Color3.fromRGB(247, 248, 251),
		Component = Color3.fromRGB(239, 241, 246),
		Interactables = Color3.fromRGB(222, 225, 233),
		Tab = Color3.fromRGB(72, 74, 86),
		Title = Color3.fromRGB(25, 27, 34),
		Description = Color3.fromRGB(91, 95, 108),
		Shadow = Color3.fromRGB(0, 0, 0),
		Outline = Color3.fromRGB(205, 209, 219),
		Icon = Color3.fromRGB(65, 68, 80),
	}
	Options:SetTheme(LIGHT_THEME)
	Options:AddTabSection({Name = "MAIN", Order = 1})
	Options:AddTabSection({Name = "TOOLS", Order = 2})

	local chess = Options:AddTab({Title = "Main", Section = "MAIN", Icon = "rbxassetid://6031094678"})
	local chatTab = Options:AddTab({Title = "Chat", Section = "MAIN", Icon = "rbxassetid://15597912295"})
	local settings = Options:AddTab({Title = "Settings", Section = "MAIN", Icon = "rbxassetid://6031280882"})
	local hubTab = Options:AddTab({Title = "Script Hub", Section = "TOOLS", Icon = "rbxassetid://6031260793"})
	local logsTab = Options:AddTab({Title = "Logs", Section = "TOOLS", Icon = "rbxassetid://6031071053"})

	-- Keep the navigation rail black with high-contrast labels and icons.
	local lateWindow = ENV.__SatellaLateWindow
	local sidebar = lateWindow and lateWindow:FindFirstChild("Sidebar")
	if sidebar then
		sidebar.BackgroundColor3 = Color3.fromRGB(10, 10, 14)
		sidebar.BackgroundTransparency = 0.035
		for _, item in ipairs(sidebar:GetDescendants()) do
			if item:IsA("TextLabel") or item:IsA("TextButton") then
				item.TextColor3 = Color3.fromRGB(240, 241, 246)
				if item.Text == "MAIN" or item.Text == "TOOLS" then
					item.TextColor3 = Color3.fromRGB(164, 166, 177)
				end
			elseif item:IsA("ImageLabel") or item:IsA("ImageButton") then
				item.ImageColor3 = Color3.fromRGB(232, 233, 240)
			end
		end
	end

	local CurrentUIFont = Enum.Font.Gotham
	local function applyUIFont(fontName)
		local fontMap = {
			Gotham = Enum.Font.Gotham,
			["Gotham Medium"] = Enum.Font.GothamMedium,
			["Gotham Bold"] = Enum.Font.GothamBold,
			SourceSans = Enum.Font.SourceSans,
			["SourceSans Semibold"] = Enum.Font.SourceSansSemibold,
			Roboto = Enum.Font.Roboto,
		}
		CurrentUIFont = fontMap[fontName] or Enum.Font.Gotham
		local screenRoot = ENV.__LateScreen
		if screenRoot then
			for _, object in ipairs(screenRoot:GetDescendants()) do
				if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
					object.Font = CurrentUIFont
				end
			end
		end
	end

	local function label(parent, name, text, y, color)
		local l = Instance.new("TextLabel")
		l.Name = name
		l.BackgroundTransparency = 1
		l.Size = UDim2.new(1, -12, 0, 24)
		l.Position = UDim2.fromOffset(6, y)
		l.Font = CurrentUIFont
		l.TextSize = 13
		local textLimit = Instance.new("UITextSizeConstraint")
		textLimit.MinTextSize = 11
		textLimit.MaxTextSize = 15
		textLimit.Parent = l
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextColor3 = color or Color3.fromRGB(245, 242, 242)
		l.Text = text
		l.Parent = parent
		return l
	end

	-- CHESS: live state and the actual controls wired to the engine.
	Options:AddSection({Name = "LIVE ANALYSIS", Tab = chess})
	-- A fully opaque card is deliberately placed behind the live labels.
	-- The previous build let the wallpaper show through transparent labels,
	-- which made the evaluation and status text unreadable on bright areas.
	local liveCard = Instance.new("Frame")
	liveCard.Name = "LiveAnalysisContrastCard"
	liveCard.Position = UDim2.fromOffset(2, 2)
	liveCard.Size = UDim2.new(1, -4, 0, 270)
	liveCard.BackgroundColor3 = Color3.fromRGB(24, 25, 34)
	liveCard.BackgroundTransparency = 0.12
	liveCard.BorderSizePixel = 0
	liveCard.ZIndex = 2
	liveCard.Parent = chess
	local liveCorner = Instance.new("UICorner")
	liveCorner.CornerRadius = UDim.new(0, 10)
	liveCorner.Parent = liveCard
	local liveGradient = Instance.new("UIGradient")
	liveGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(58, 12, 17)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(22, 12, 14)),
	})
	liveGradient.Rotation = 18
	liveGradient.Parent = liveCard
	local liveStroke = Instance.new("UIStroke")
	liveStroke.Color = Color3.fromRGB(151, 43, 62)
	liveStroke.Transparency = 0.34
	liveStroke.Thickness = 1
	liveStroke.Parent = liveCard
	local statusLbl = label(chess, "Status", "● Connecting to local Stockfish...", 6, Color3.fromRGB(255, 220, 220))
	statusLbl.ZIndex = 4
	statusLbl.Font = CurrentUIFont
	statusLbl.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	statusLbl.TextStrokeTransparency = 0.72
	local evalText = label(chess, "Evaluation", "Stockfish • Eval --", 34, Color3.fromRGB(248, 246, 246))
	evalText.ZIndex = 4
	evalText.Font = CurrentUIFont
	local evalTrack = Instance.new("Frame")
	evalTrack.Name = "EvaluationTrack"
	evalTrack.Position = UDim2.fromOffset(6, 64)
	evalTrack.Size = UDim2.new(1, -12, 0, 12)
	evalTrack.BackgroundColor3 = Color3.fromRGB(35, 35, 42)
	evalTrack.BorderSizePixel = 0
	evalTrack.ClipsDescendants = true
	evalTrack.ZIndex = 4
	evalTrack.Parent = chess
	local evalCorner = Instance.new("UICorner")
	evalCorner.CornerRadius = UDim.new(1, 0)
	evalCorner.Parent = evalTrack
	local evalStroke = Instance.new("UIStroke")
	evalStroke.Color = Color3.fromRGB(175, 45, 52)
	evalStroke.Transparency = 0.35
	evalStroke.Thickness = 1
	evalStroke.Parent = evalTrack
	local evalFill = Instance.new("Frame")
	evalFill.Name = "WhiteAdvantage"
	evalFill.Size = UDim2.fromScale(0.5, 1)
	evalFill.Position = UDim2.fromScale(0, 0)
	evalFill.BackgroundColor3 = Color3.fromRGB(255, 36, 0)
	evalFill.BorderSizePixel = 0
	evalFill.ZIndex = 5
	evalFill.Parent = evalTrack
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(1, 0)
	fillCorner.Parent = evalFill
	local wAcc = label(chess, "WhiteAccuracy", "White accuracy: --", 84, Color3.fromRGB(245, 245, 250))
	wAcc.ZIndex = 4
	local bAcc = label(chess, "BlackAccuracy", "Black accuracy: --", 110, Color3.fromRGB(245, 245, 250))
	bAcc.ZIndex = 4
	local lastLbl = label(chess, "LastMove", "Last move: --", 136, Color3.fromRGB(245, 245, 250))
	lastLbl.ZIndex = 4
	local premoveResultLbl = label(chess, "ForcedReplyResult", "FORCED REPLY / PREMOVE\nWaiting for the opponent's turn. The script checks every legal reply, not the engine's principal variation.", 166, Color3.fromRGB(255, 236, 236))
	premoveResultLbl.Size = UDim2.new(1, -18, 0, 96)
	premoveResultLbl.TextSize = 12
	premoveResultLbl.TextWrapped = true
	premoveResultLbl.TextYAlignment = Enum.TextYAlignment.Top
	premoveResultLbl.ZIndex = 4

	Options:AddSection({Name = "SATELLA OVERVIEW", Tab = chess})
	Options:AddParagraph({Title = "Local Stockfish", Description = "Connected through the local bridge at 127.0.0.1:8765. Live evaluation, best-move hints, and forced-only premove detection appear below.", Tab = chess})
	Options:AddParagraph({Title = "Quick controls", Description = "Use the controls below to pause analysis, clear board arrows, or reset the session statistics.", Tab = chess})

	Options:AddSection({Name = "CHAT / ACTIVITY", Tab = chatTab})
	local chatOutput = label(chatTab, "ChatOutput", "SATELLA SYSTEM\nReady. Local Stockfish messages and hub activity will appear here.", 8, Color3.fromRGB(235, 235, 242))
	chatOutput.Size = UDim2.new(1, -12, 0, 230)
	chatOutput.TextYAlignment = Enum.TextYAlignment.Top
	chatOutput.TextWrapped = true
	local function refreshChat()
		if chatOutput and chatOutput.Parent then
			local recent = {}
			for i = math.min(#Hub.Logs, 16), 1, -1 do recent[#recent + 1] = Hub.Logs[i] end
			chatOutput.Text = #recent > 0 and table.concat(recent, "\n") or "SATELLA SYSTEM\nNo activity yet."
		end
	end
	Options:AddInput({Title = "Send a local message", Description = "Adds a note to the local activity feed.", Tab = chatTab, Callback = function(message)
		message = tostring(message or "")
		if message:gsub("%s", "") ~= "" then Hub.Log("Chat: " .. message) refreshChat() end
	end})
	local chatListener = function() refreshChat() end
	table.insert(Hub.Listeners, chatListener)

	Options:AddButton({Title = "Pause / Resume analysis", Description = "Pause or resume live Stockfish analysis.", Tab = chess, Callback = function()
		CFG.ENABLED = not CFG.ENABLED
		if not CFG.ENABLED then
			clearVisuals()
			setStatus("Paused", Color3.fromRGB(235, 95, 105))
		else
			setStatus("Analysis active")
		end
		Hub.Log(CFG.ENABLED and "Analysis resumed." or "Analysis paused.")
	end})
	Options:AddButton({Title = "Clear board arrows", Description = "Remove all best-move annotations from the board.", Tab = chess, Callback = function()
		clearVisuals()
		Hub.Log("Board arrows cleared.")
	end})
	Options:AddButton({Title = "Reset statistics", Description = "Reset both players' accuracy and cached evaluations.", Tab = chess, Callback = function()
		resetStats()
		refreshAcc()
		Hub.Log("Statistics reset.")
	end})
	Options:AddParagraph({Title = "Move assistance", Description = "Suggested moves are visual. Press Enter or Numpad Enter to manually play the current best move. No move is played automatically.", Tab = chess})
	Options:AddSection({Name = "FORCED REPLY / PREMOVE", Tab = chess})
	Options:AddParagraph({Title = "Unique legal reply detection", Description = "When the opponent has exactly ONE legal move, a scarlet arrow marks that forced move and a green arrow immediately shows your best reply, before the opponent moves. Both are visual hints; you make every move yourself.", Tab = chess})

	-- SETTINGS: all existing CFG options are connected to their real variables.
	Options:AddSection({Name = "ENGINE PRESET", Tab = settings})
	Options:AddDropdown({Title = "Analysis preset", Description = "Choose one of the original Fast / Balanced / Max engine presets.", Options = {Fast = "Fast", Balanced = "Balanced", Max = "Max"}, Tab = settings, Callback = function(v)
		applyPreset(v)
		Hub.Log("Engine preset: " .. tostring(v))
	end})
	Options:AddToggle({Title = "Show best-move arrows", Description = "Draw the engine's recommended move on the board.", Default = CFG.SHOW_ARROWS, Tab = settings, Callback = function(v)
		CFG.SHOW_ARROWS = v
		if not v then clearVisuals() end
		Hub.Log("Best-move arrows: " .. tostring(v))
	end})
	Options:AddToggle({Title = "Show secondary / bad arrows", Description = "Allow additional move annotations when available.", Default = CFG.SHOW_BAD, Tab = settings, Callback = function(v)
		CFG.SHOW_BAD = v
		Hub.Log("Secondary arrows: " .. tostring(v))
	end})
	Options:AddToggle({Title = "Ponder", Description = "Keep the existing ponder setting enabled.", Default = CFG.PONDER, Tab = settings, Callback = function(v)
		CFG.PONDER = v
		Hub.Log("Ponder: " .. tostring(v))
	end})

	Options:AddSection({Name = "MOVE CLASSIFICATION", Tab = settings})
	Options:AddInput({Title = "Near-best threshold", Description = "Centipawn threshold used by move classification (current: " .. tostring(CFG.NEAR) .. ").", Tab = settings, Callback = function(v)
		local n = tonumber(v); if n and n >= 0 then CFG.NEAR = math.floor(n); Hub.Log("Near threshold: " .. CFG.NEAR) end
	end})
	Options:AddInput({Title = "Great-move gap", Description = "Centipawn gap for great-move classification (current: " .. tostring(CFG.GREAT_GAP) .. ").", Tab = settings, Callback = function(v)
		local n = tonumber(v); if n and n >= 0 then CFG.GREAT_GAP = math.floor(n); Hub.Log("Great gap: " .. CFG.GREAT_GAP) end
	end})
	Options:AddInput({Title = "Brilliant-move gap", Description = "Centipawn gap for brilliant-move classification (current: " .. tostring(CFG.BRILLIANT_GAP) .. ").", Tab = settings, Callback = function(v)
		local n = tonumber(v); if n and n >= 0 then CFG.BRILLIANT_GAP = math.floor(n); Hub.Log("Brilliant gap: " .. CFG.BRILLIANT_GAP) end
	end})
	Options:AddInput({Title = "Winning threshold", Description = "Winning-position threshold in centipawns (current: " .. tostring(CFG.WINNING) .. ").", Tab = settings, Callback = function(v)
		local n = tonumber(v); if n then CFG.WINNING = math.floor(n); Hub.Log("Winning threshold: " .. CFG.WINNING) end
	end})
	Options:AddInput({Title = "Losing threshold", Description = "Losing-position threshold in centipawns (current: " .. tostring(CFG.LOSING) .. ").", Tab = settings, Callback = function(v)
		local n = tonumber(v); if n then CFG.LOSING = math.floor(n); Hub.Log("Losing threshold: " .. CFG.LOSING) end
	end})
	Options:AddInput({Title = "Sacrifice threshold", Description = "Piece-value threshold used by sacrifice classification (current: " .. tostring(CFG.SAC) .. ").", Tab = settings, Callback = function(v)
		local n = tonumber(v); if n and n >= 0 then CFG.SAC = n; Hub.Log("Sacrifice threshold: " .. CFG.SAC) end
	end})
	Options:AddParagraph({Title = "Engine connection", Description = "Local Stockfish • up to 8 logical CPU threads • 1024 MB hash • MultiPV 1 • searches continue until the selected depth (maximum 18) is completed. No 500 ms search cap. A 180-second failsafe only protects against a hung engine.", Tab = settings})

	Options:AddSection({Name = "WINDOW SETTINGS", Tab = settings})
	Options:AddKeybind({Title = "Minimize keybind", Description = "Change the key used to hide or show the Late UI window.", Tab = settings, Callback = function(input)
		local key = input and input.KeyCode
		if key and key ~= Enum.KeyCode.Unknown then Options:SetSetting("Keybind", key); Hub.Log("Window keybind: " .. key.Name) end
	end})
	Options:AddToggle({Title = "UI blur", Description = "Enable or disable the background blur effect.", Default = false, Tab = settings, Callback = function(v)
		Options:SetSetting("Blur", v)
	end})
	Options:AddSlider({Title = "UI transparency", Description = "Adjust the window transparency.", MaxValue = 1, AllowDecimals = true, DecimalAmount = 2, Tab = settings, Callback = function(v)
		Options:SetSetting("Transparency", v)
	end})

	-- SCRIPT HUB: registered modules remain controllable from this UI.
	Options:AddSection({Name = "REGISTERED SCRIPTS", Tab = hubTab})
	local scriptCount = 0
	for name, item in pairs(Hub.Scripts) do
		scriptCount += 1
		Options:AddParagraph({Title = name, Description = item.desc .. " | Category: " .. item.category, Tab = hubTab})
		Options:AddButton({Title = "Run " .. name, Description = "Start or restart this registered module.", Tab = hubTab, Callback = function() Hub.Run(name) end})
		Options:AddButton({Title = "Stop " .. name, Description = "Stop this registered module.", Tab = hubTab, Callback = function() Hub.Stop(name) end})
	end
	if scriptCount == 0 then
		Options:AddParagraph({Title = "No registered scripts", Description = "Modules registered through ENV.SatellaHub.Register will appear here when this UI is created.", Tab = hubTab})
	end
	Options:AddParagraph({Title = "Register a module", Description = "Use ENV.SatellaHub.Register(name, {desc, category, start, stop}) to add a module to the hub.", Tab = hubTab})

	Options:AddSection({Name = "RECENT ACTIVITY", Tab = logsTab})
	local logsLbl = label(logsTab, "RecentLogs", table.concat(Hub.Logs, "\n"), 6)
	logsLbl.Size = UDim2.new(1, -12, 0, 250)
	logsLbl.TextYAlignment = Enum.TextYAlignment.Top
	logsLbl.TextWrapped = true
	local logListener = function()
		if logsLbl and logsLbl.Parent then logsLbl.Text = table.concat(Hub.Logs, "\n") end
	end
	table.insert(Hub.Listeners, logListener)

	local screen = ENV.__LateScreen
	ui = {gui = screen, statusLbl = statusLbl, statusDot = nil, evalText = evalText, chatOutput = chatOutput,
		evalFill = evalFill, wAcc = wAcc, bAcc = bAcc, lastLbl = lastLbl, logsLbl = logsLbl,
		premoveResultLbl = premoveResultLbl}
	return ui
end

local function setEval(score, turn, color)
	if not alive or not CFG.ENABLED then return end
	local u = buildUI()
	local w = score * turn
	local share = 1 / (1 + math.exp(-0.00368208 * math.clamp(w, -1500, 1500)))
	u.evalText.Text = "Stockfish • Eval " .. fmtEval(w)
	if u.evalFill and u.evalFill.Parent then
		u.evalFill.Size = UDim2.new(math.clamp(share, 0.02, 0.98), 0, 1, 0)
	end
end

local function refreshAcc()
	local u = buildUI()
	for color, lab in pairs({ [1] = u.wAcc, [-1] = u.bAcc }) do
		local st = stats[color]
		local name = color == 1 and "White" or "Black"
		if myColor == color then name = name .. " (you)" end
		lab.Text = name .. " accuracy: " .. (st.n > 0 and string.format("%.1f%%", st.sum / st.n) or "--")
	end
end

local function resetStats()
	stats[1].sum, stats[1].n, stats[-1].sum, stats[-1].n = 0, 0, 0, 0
	pending = nil
	table.clear(evalCache)
	if ui and ui.gui.Parent then
		ui.lastLbl.Text = "Last move: --"
		ui.lastLbl.TextColor3 = Color3.fromRGB(245, 235, 236)
	end
	refreshAcc()
end

local function record(turn, before, after)
	local acc, d = accOf(before, after)
	stats[turn].sum = stats[turn].sum + acc
	stats[turn].n = stats[turn].n + 1
	local u = buildUI()
	local text, col = rate(d)
	u.lastLbl.Text = "Last (" .. (turn == 1 and "W" or "B") .. "): " .. text
	u.lastLbl.TextColor3 = col
	refreshAcc()
end

local function track(s, ply, top)
	if not top then pending = nil; return end
	if pending and pending.id == s.id and pending.ply == ply - 1 then
		record(pending.turn, pending.score, -top)
	end
	pending = { id = s.id, ply = ply, turn = s.turn, score = top }
end

------------------------------------------------------------
-- BOARD ARROWS
------------------------------------------------------------
local function labelOf(a)
	if a.badge then return tostring(a.badge) end
	if a.mate then return "M" .. a.mate end
	local c = COLORS[a.kind] or COLORS.best
	return c[2] .. (PROMO_LETTER[a.p] and ("=" .. PROMO_LETTER[a.p]) or "")
end

local function getLayer()
	if layer and layer.Parent then return layer end
	local b = lp.PlayerGui:FindFirstChild("Board2D")
	local sq = b and b:FindFirstChild("Squares", true)
	if not sq then return end
	layer = make("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 9 }, sq)
	return layer
end

local function point(i, flip)
	local x, y = (i - 1) % 8, (i - 1) // 8
	if flip then x = 7 - x else y = 7 - y end
	return Vector2.new((x + 0.5) / 8, (y + 0.5) / 8)
end

local function draw2(list, flip)
	local l = getLayer()
	if not l then return end
	l:ClearAllChildren()
	for _, a in ipairs(list or {}) do
		local c = COLORS[a.kind] or COLORS.best
		local transp = (a.rank == 1) and 0.1 or (a.rank == 2 and 0.4 or 0.6)
		local z = (a.rank == 1) and 11 or 9
		local p0, p1 = point(a.f, flip), point(a.t, flip)
		local d = p1 - p0
		local body = math.max(0, d.Magnitude - 0.045)
		local mid = p0 + d.Unit * (body / 2)
		local tip = p0 + d.Unit * (d.Magnitude - 0.025)
		local rot = math.deg(math.atan2(d.Y, d.X))
		local shaft = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(mid.X, mid.Y),
			Size = UDim2.new(body, 0, 0.024, 0),
			Rotation = rot,
			BackgroundColor3 = c[1],
			BackgroundTransparency = transp,
			BorderSizePixel = 0,
			ZIndex = z,
		}, l)
		make("UICorner", { CornerRadius = UDim.new(1, 0) }, shaft)
		make("TextLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(tip.X, tip.Y),
			Size = UDim2.fromScale(0.075, 0.075),
			Rotation = rot + 90,
			BackgroundTransparency = 1,
			TextScaled = true,
			Text = utf8.char(9650),
			TextColor3 = c[1],
			TextTransparency = transp,
			ZIndex = z,
		}, l)
		local badge = make("TextLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(p1.X + 0.05, p1.Y - 0.05),
			Size = UDim2.fromScale(0.07, 0.07),
			BackgroundColor3 = c[1],
			BackgroundTransparency = (a.rank == 1) and 0 or 0.25,
			BorderSizePixel = 0,
			TextScaled = true,
			Font = Enum.Font.GothamBold,
			Text = labelOf(a),
			TextColor3 = Color3.new(1, 1, 1),
			ZIndex = z + 1,
		}, l)
		make("UICorner", { CornerRadius = UDim.new(1, 0) }, badge)
	end
end

local function tableInfo(id)
	local root = workspace:FindFirstChild("ChessTables")
	if not root then return end
	for _, m in ipairs(root:GetChildren()) do
		if m:GetAttribute("TableId") == id then
			local board = m:FindFirstChild("Board")
			if not board then return end
			local surface = board.Size.Y / 2 + 0.02
			local sqs = m:FindFirstChild("Squares")
			local p = sqs and sqs:FindFirstChildWhichIsA("BasePart")
			if p then surface = board.CFrame:PointToObjectSpace(p.Position + p.CFrame.UpVector * p.Size.Y / 2).Y + 0.002 end
			return board, m:GetAttribute("SquareSize") or 0.375, surface
		end
	end
end

local function draw3(list, s)
	if not (folder and folder.Parent) then
		if not list then return end
		folder = make("Folder", { Name = "FishHelper" }, workspace)
	end
	folder:ClearAllChildren()
	if not (list and s) then return end
	local board, sq, surface = tableInfo(s.id)
	if not board then return end
	local up = board.CFrame.UpVector
	local function at(i)
		return (board.CFrame * CFrame.new(((i - 1) % 8 + 1 - 4.5) * sq, surface, -((i - 1) // 8 + 1 - 4.5) * sq)).Position + up * 0.02
	end
	for _, a in ipairs(list) do
		local c = COLORS[a.kind] or COLORS.best
		local p0, p1 = at(a.f), at(a.t)
		local dir = (p1 - p0).Unit
		local side = dir:Cross(up).Unit
		local hl, hw = sq * 0.42, sq * 0.5
		local body = math.max(0.01, (p1 - p0).Magnitude - hl - sq * 0.12)
		local start = p0 + dir * (sq * 0.12)
		local model = make("Model", {}, folder)
		make("Highlight", {
			FillColor = c[1],
			FillTransparency = (a.rank == 1) and 0.1 or 0.35,
			OutlineTransparency = 1,
			DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
			Adornee = model,
		}, model)
		local function part(class, size, cf)
			return make(class, {
				Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
				Material = Enum.Material.SmoothPlastic, Color = c[1], Size = size, CFrame = cf,
			}, model)
		end
		local shaft = part("Part", Vector3.new(sq * 0.17, 0.008, body), CFrame.lookAt(start + dir * (body / 2), start + dir * body, up))
		local headC = start + dir * body + dir * (hl / 2)
		part("WedgePart", Vector3.new(0.008, hw / 2, hl), CFrame.fromMatrix(headC - side * (hw / 4), up, -side, -dir))
		part("WedgePart", Vector3.new(0.008, hw / 2, hl), CFrame.fromMatrix(headC + side * (hw / 4), -up, side, -dir))
		local tag = make("BillboardGui", {
			Size = UDim2.fromOffset(30, 26), AlwaysOnTop = true, Adornee = shaft, StudsOffsetWorldSpace = Vector3.new(0, 0.3, 0),
		}, shaft)
		local text = make("TextLabel", {
			Size = UDim2.fromScale(1, 1), BackgroundColor3 = c[1], TextColor3 = Color3.new(1, 1, 1),
			Font = Enum.Font.GothamBold, TextSize = 15, Text = labelOf(a),
		}, tag)
		make("UICorner", { CornerRadius = UDim.new(1, 0) }, text)
	end
end

local function draw(list, s)
	if not alive then return end
	if not CFG.ENABLED or not CFG.SHOW_ARROWS then
		draw2(nil, false)
		draw3(nil, nil)
		return
	end
	local b = lp.PlayerGui:FindFirstChild("Board2D")
	local two = b and b.Enabled
	draw2(two and list or nil, s and s.color == -1)
	draw3(not two and list or nil, s)
end

------------------------------------------------------------
-- ENGINE HELPERS
------------------------------------------------------------
local function findModule(name)
	for _, root in ipairs({ RS, game }) do
		for _, d in ipairs(root:GetDescendants()) do
			if d.Name == name and d:IsA("ModuleScript") then return d end
		end
	end
end

local function inferCastle(b)
	local c = 0
	if b[5] == 6 then
		if b[8] == 4 then c = c + 1 end
		if b[1] == 4 then c = c + 2 end
	end
	if b[61] == -6 then
		if b[64] == -4 then c = c + 4 end
		if b[57] == -4 then c = c + 8 end
	end
	return c
end

local function inferEP(s)
	local l = s.last
	if l and l.from and l.to and math.abs(l.to - l.from) == 16 and math.abs(s.board[l.to] or 0) == 1 then
		return (l.from + l.to) // 2
	end
end

local function boardKey(board, turn, castle, ep)
	local parts = table.create(67)
	for i = 1, 64 do parts[i] = tostring(board[i] or 0) end
	parts[65] = tostring(turn)
	parts[66] = tostring(castle)
	parts[67] = tostring(ep or 0)
	return table.concat(parts, ",")
end

local function after(b, f, t, promo)
	local n = table.clone(b)
	local p = n[f]
	local sign = p > 0 and 1 or -1
	local kind = math.abs(p)
	if kind == 6 and math.abs(t - f) == 2 then
		local rf, rt = t > f and f + 3 or f - 4, t > f and f + 1 or f - 1
		n[rt], n[rf] = n[rf], 0
	elseif kind == 1 and (t - f) % 8 ~= 0 and (n[t] or 0) == 0 then
		n[t - 8 * sign] = 0
	end
	n[t], n[f] = p, 0
	if kind == 1 and (t > 56 or t < 9) then n[t] = (promo or 5) * sign end
	return n
end

local function sameBoard(a, b)
	for i = 1, 64 do
		if (a[i] or 0) ~= (b[i] or 0) then return false end
	end
	return true
end

------------------------------------------------------------
-- FISHHELPER RUNNER
------------------------------------------------------------
local function startFishHelper()
	alive = true
	buildUI()
	refreshAcc()

	if loopTask then task.cancel(loopTask) loopTask = nil end
	loopTask = task.spawn(function()
		local api = lp:WaitForChild("PlayerGui"):WaitForChild("Board2DApi", 60)
		if not api then Hub.Log("Board2DApi not found"); return end
		apiRef = api

		local HttpService = game:GetService("HttpService")
		local httpRequest =
			ENV.request or ENV.http_request or
			(ENV.syn and ENV.syn.request) or
			(ENV.http and ENV.http.request)

		if type(httpRequest) ~= "function" then
			setStatus("Executor HTTP request unavailable", Color3.fromRGB(235, 95, 105))
			Hub.Log("Potassium request() support is required to reach 127.0.0.1:8765.")
			return
		end

		local pieceLetters = {
			[1] = "p", [2] = "n", [3] = "b",
			[4] = "r", [5] = "q", [6] = "k",
		}

		local function squareName(index)
			local file = (index - 1) % 8
			local rank = (index - 1) // 8 + 1
			return string.char(97 + file) .. tostring(rank)
		end

		local function squareIndex(square)
			if type(square) ~= "string" or #square < 2 then return nil end
			local file = string.byte(string.lower(square), 1) - 97
			local rank = tonumber(string.sub(square, 2, 2))
			if file < 0 or file > 7 or not rank or rank < 1 or rank > 8 then return nil end
			return (rank - 1) * 8 + file + 1
		end

		-- Position metadata is tracked from the initial board. If the script starts
		-- after the game has already begun, rights are conservatively disabled.
		local positionMeta = {
			board = nil, ply = nil, castle = "-", ep = "-", halfmove = 0,
		}
		-- Forced-only premoves require exact castling/en-passant history. If the
		-- helper starts mid-game or misses a ply, we disable auto execution rather
		-- than risk treating an incomplete FEN as a complete legal-move list.
		local positionMetaReliable = false

		local function isInitialPosition(board)
			local back = { 4, 2, 3, 5, 6, 3, 2, 4 }
			for i = 1, 8 do
				if board[i] ~= back[i] or board[i + 8] ~= 1 then return false end
				if board[57 + i - 1] ~= -back[i] or board[49 + i - 1] ~= -1 then return false end
			end
			for i = 17, 48 do if (board[i] or 0) ~= 0 then return false end end
			return true
		end

		local function boardCopy(board)
			local out = table.create(64)
			for i = 1, 64 do out[i] = board[i] or 0 end
			return out
		end

		local function detectDelta(oldBoard, newBoard)
			local removed, added = {}, {}
			for i = 1, 64 do
				local a, b = oldBoard[i] or 0, newBoard[i] or 0
				if a ~= b then
					if a ~= 0 then removed[#removed + 1] = { square = i, piece = a } end
					if b ~= 0 then added[#added + 1] = { square = i, piece = b } end
				end
			end
			-- A normal move has one removed and one added piece. Captures still
			-- have this shape because the captured piece is replaced on its square.
			-- En-passant has two removed and one added; castling has two of each.
			local from, to, movingPiece
			for _, r in ipairs(removed) do
				for _, a in ipairs(added) do
					if math.abs(r.piece) == math.abs(a.piece) or
						(math.abs(r.piece) == 1 and math.abs(a.piece) == 5) or
						(math.abs(r.piece) == 1 and math.abs(a.piece) == 4) or
						(math.abs(r.piece) == 1 and math.abs(a.piece) == 3) or
						(math.abs(r.piece) == 1 and math.abs(a.piece) == 2) then
						if not from or (math.abs(r.piece) == 6) then
							from, to, movingPiece = r.square, a.square, r.piece
						end
					end
				end
			end
			if from and to then return from, to, movingPiece end
			return nil
		end

		local function updatePositionMeta(s)
			local ply = tonumber(s.ply) or 0
			local board = boardCopy(s.board)
			if not positionMeta.board then
				positionMeta.board = board
				positionMeta.ply = ply
				if isInitialPosition(board) and ply == 0 then
					positionMeta.castle = "KQkq"
					positionMeta.ep = "-"
					positionMeta.halfmove = 0
					positionMetaReliable = true
				else
					positionMeta.castle = "-"
					positionMeta.ep = "-"
					positionMeta.halfmove = 0
					positionMetaReliable = false
				end
				return
			end
			if ply == positionMeta.ply then return end
			local delta = ply - (positionMeta.ply or ply)
			if delta ~= 1 then
				-- We missed one or more board states; never guess castling/en-passant.
				positionMetaReliable = false
				positionMeta.castle = "-"
				positionMeta.ep = "-"
				positionMeta.halfmove = 0
				positionMeta.board = board
				positionMeta.ply = ply
				return
			end

			local from, to, piece = detectDelta(positionMeta.board, board)
			if not from or not to or not piece then
				positionMetaReliable = false
			end
			local castle = positionMeta.castle
			local ep = "-"
			if from and to and piece then
				local kind = math.abs(piece)
				if kind == 6 then
					if piece > 0 then
						castle = string.gsub(castle, "[KQ]", "")
					else
						castle = string.gsub(castle, "[kq]", "")
					end
				elseif kind == 4 then
					if from == 1 then castle = string.gsub(castle, "Q", "")
					elseif from == 8 then castle = string.gsub(castle, "K", "")
					elseif from == 57 then castle = string.gsub(castle, "q", "")
					elseif from == 64 then castle = string.gsub(castle, "k", "") end
				end

				-- Capturing a rook on its original square also removes that right.
				local captured = positionMeta.board[to] or 0
				if captured == 4 and to == 1 then castle = string.gsub(castle, "Q", "") end
				if captured == 4 and to == 8 then castle = string.gsub(castle, "K", "") end
				if captured == -4 and to == 57 then castle = string.gsub(castle, "q", "") end
				if captured == -4 and to == 64 then castle = string.gsub(castle, "k", "") end

				if kind == 1 and math.abs(to - from) == 16 then
					ep = squareName((from + to) // 2)
				end
				if kind == 1 or captured ~= 0 or
					(kind == 1 and (to % 8) ~= (from % 8)) then
					positionMeta.halfmove = 0
				else
					positionMeta.halfmove += 1
				end
			else
				positionMeta.castle = "-"
				positionMeta.halfmove = 0
			end
			positionMeta.castle = castle ~= "" and castle or "-"
			positionMeta.ep = ep
			positionMeta.board = board
			positionMeta.ply = ply
		end

		local function makeFEN(s)
			updatePositionMeta(s)
			local ranks = {}
			for rank = 8, 1, -1 do
				local row, empty = {}, 0
				for file = 0, 7 do
					local index = (rank - 1) * 8 + file + 1
					local piece = s.board[index] or 0
					if piece == 0 then
						empty += 1
					else
						if empty > 0 then row[#row + 1] = tostring(empty); empty = 0 end
						local letter = pieceLetters[math.abs(piece)]
						if not letter then return nil end
						if piece > 0 then letter = string.upper(letter) end
						row[#row + 1] = letter
					end
				end
				if empty > 0 then row[#row + 1] = tostring(empty) end
				ranks[#ranks + 1] = table.concat(row)
			end
			local side = s.turn == 1 and "w" or "b"
			local fullmove = math.floor((tonumber(s.ply) or 0) / 2) + 1
			return table.concat(ranks, "/") .. " " .. side .. " " ..
				positionMeta.castle .. " " .. positionMeta.ep .. " " ..
				tostring(positionMeta.halfmove) .. " " .. tostring(fullmove)
		end

		local function parseUciMove(uci)
			if type(uci) ~= "string" or #uci < 4 then return nil end
			local from = squareIndex(string.sub(uci, 1, 2))
			local to = squareIndex(string.sub(uci, 3, 4))
			if not from or not to then return nil end
			local promotionChar = string.sub(uci, 5, 5):lower()
			local promotion = ({ q = 5, r = 4, b = 3, n = 2 })[promotionChar]
			return { f = from, t = to, p = promotion, uci = uci }
		end

		local function prettyUci(uci)
			local move = parseUciMove(uci)
			if not move then return tostring(uci or "?") end
			local text = squareName(move.f) .. "-" .. squareName(move.t)
			if move.p then text ..= "=" .. string.upper(string.sub(uci, 5, 5)) end
			return text
		end

		local function askForcedReply(fen)
			local response = httpRequest({
				Url = "http://127.0.0.1:8765/forced_reply",
				Method = "POST",
				Timeout = 220,
				Headers = { ["Content-Type"] = "application/json" },
				Body = HttpService:JSONEncode({
					fen = fen,
					depth = math.clamp(tonumber(CFG.DEPTH) or 12, 1, 18),
				}),
			})
			if not response then error("Forced-reply bridge did not respond") end
			local code = response.StatusCode or response.Status or 0
			local body = response.Body or response.body
			if code ~= 0 and (code < 200 or code >= 300) then
				error("Forced-reply HTTP " .. tostring(code) .. ": " .. tostring(body or ""))
			end
			if type(body) ~= "string" then error("Invalid forced-reply response") end
			return HttpService:JSONDecode(body)
		end

		local function invokeBoardMove(move)
			if not apiRef or not move then return false, "Board API or move unavailable" end
			local ok, result = pcall(function()
				return apiRef:Invoke("play", move.f, move.t, move.p)
			end)
			if ok and result ~= false then return true end
			local fallbackOk, fallbackResult = pcall(function()
				return apiRef:Invoke("move", move.f, move.t, move.p)
			end)
			if fallbackOk and fallbackResult ~= false then return true end
			return false, tostring(result or fallbackResult or "Board API rejected the move")
		end

		local function setPremoveText(text, color)
			if ui and ui.premoveResultLbl and ui.premoveResultLbl.Parent then
				ui.premoveResultLbl.Text = text
				ui.premoveResultLbl.TextColor3 = color or Color3.fromRGB(255, 236, 236)
			end
		end

		local lastPremoveNoticePly = nil
		local lastForcedConfirmedPly = nil
		local forcedReplyDisplay = nil
		local function handlePendingPremove(state)
			local plan = pendingPremove
			if not plan then return false end
			local currentPly = tonumber(state.ply) or 0
			if state.id ~= plan.gameId then
				pendingPremove = nil
				setPremoveText("PREMOVE CANCELLED\nThe game changed.")
				return false
			end
			if currentPly <= plan.sourcePly then return false end
			if currentPly ~= plan.expectedPly then
				pendingPremove = nil
				setPremoveText("PREMOVE CANCELLED\nThe position advanced before the expected forced reply.")
				return false
			end

			local expectedBoard = after(plan.sourceBoard, plan.forcedMove.f, plan.forcedMove.t, plan.forcedMove.p)
			local isOurTurn = state.turn == plan.playerColor
			if not isOurTurn or not sameBoard(expectedBoard, state.board) then
				pendingPremove = nil
				setPremoveText("PREMOVE CANCELLED\nThe opponent did not play the verified unique legal move.", Color3.fromRGB(255, 160, 160))
				return false
			end

			local forcedText = prettyUci(plan.forcedMove.uci)
			local replyMove = plan.replyMove
			lastForcedConfirmedPly = currentPly
			pendingPremove = nil
			if replyMove then
				-- Show exactly the move the player should click. Never invoke the board API:
				-- the user must make this move manually. Returning true prevents the normal
				-- Stockfish arrow from overwriting this response arrow in the same cycle.
				local choices = {{
					f = replyMove.f, t = replyMove.t, p = replyMove.p,
					kind = "best", rank = 1, badge = "YOUR MOVE",
				}}
				forcedReplyDisplay = { gameId = state.id, ply = currentPly, arrows = choices }
				draw(choices, state)
				setPremoveText("FORCED MOVE CONFIRMED\nOpponent: " .. forcedText .. "\nYOUR MOVE: " .. prettyUci(replyMove.uci) .. "\nClick the indicated move yourself. Nothing will be played automatically.", Color3.fromRGB(255, 190, 190))
				Hub.Log("Forced opponent move confirmed; displaying manual reply: " .. replyMove.uci)
			else
				forcedReplyDisplay = nil
				setPremoveText("FORCED MOVE CONFIRMED\nOpponent: " .. forcedText .. "\nNo legal reply was returned by Stockfish.", Color3.fromRGB(255, 190, 190))
			end
			lastPremoveNoticePly = currentPly
			return true
		end

		local function askStockfish(fen)
			local depth = math.clamp(tonumber(CFG.DEPTH) or 12, 1, 18)
			local body = HttpService:JSONEncode({
				fen = fen,
				depth = depth,
				multipv = 1,
			})
			local response = httpRequest({
				Url = "http://127.0.0.1:8765/analyze",
				Method = "POST",
				Timeout = 190,
				Headers = { ["Content-Type"] = "application/json" },
				Body = body,
			})
			if not response then error("Local Stockfish bridge did not respond") end
			local statusCode = response.StatusCode or response.Status or 0
			if statusCode ~= 0 and (statusCode < 200 or statusCode >= 300) then
				local bodyText = response.Body or response.body or ""
				error("Local bridge HTTP " .. tostring(statusCode) .. ": " .. tostring(bodyText))
			end
			local responseBody = response.Body or response.body
			if type(responseBody) ~= "string" then error("Invalid local bridge response") end
			return HttpService:JSONDecode(responseBody)
		end

		local lastKey = nil
		while alive do
			if not CFG.ENABLED then
				setStatus("Paused", Color3.fromRGB(235, 95, 105))
				draw(nil, nil)
				task.wait(0.2)
				continue
			end

			local ok, err = pcall(function()
				local plannedArrows = nil
				local s = api:Invoke("state")
				if not (s and s.board and s.status == "playing") then
					lastKey = nil
					bestMove = nil
					pendingPremove = nil
					setStatus("Waiting for a game", Color3.fromRGB(255, 218, 220))
					draw(nil, nil)
					return
				end

				myColor = s.color
				-- Update move-history metadata on every observed board, including the
				-- forced reply immediately before a premove is submitted.
				updatePositionMeta(s)
				-- A queued premove is never executed from a predicted PV. It is only
				-- sent after the live board exactly matches the uniquely forced reply.
				if handlePendingPremove(s) then return end
				if forcedReplyDisplay and forcedReplyDisplay.gameId == s.id and forcedReplyDisplay.ply == (tonumber(s.ply) or 0) then
					draw(forcedReplyDisplay.arrows, s)
					return
				elseif forcedReplyDisplay then
					forcedReplyDisplay = nil
				end
				local key = tostring(s.id) .. ":" .. tostring(s.ply or 0)
				if key == lastKey then return end
				lastKey = key
				bestMove = nil
				draw(nil, s)
				setStatus("Analyzing locally • completing depth " .. tostring(CFG.DEPTH) .. "...", COLORS.inacc[1])

				local fen = makeFEN(s)
				if not fen then error("Could not convert board to FEN") end

				local data = askStockfish(fen)
				local current = api:Invoke("state")
				if not (current and current.id == s.id and (current.ply or 0) == (s.ply or 0)) then
					return -- discard an answer for an old position
				end

				if s.turn ~= s.color then
					-- A forced mate is different from a forced single move: the opponent
					-- may have many legal moves, but Stockfish can still find mate against
					-- every defense. UCI mate scores are from White's perspective.
					local mateScore = tonumber(data.mate)
					local userWinsByMate = mateScore and ((s.color == "w" and mateScore > 0) or (s.color == "b" and mateScore < 0))
					local opponentWinsByMate = mateScore and ((s.color == "w" and mateScore < 0) or (s.color == "b" and mateScore > 0))
					if userWinsByMate or opponentWinsByMate then
						pendingPremove = nil
						local pv = {}
						for token in string.gmatch(tostring(data.pv or ""), "%S+") do
							if parseUciMove(token) then table.insert(pv, token) end
							if #pv >= 24 then break end
						end
						plannedArrows = {}
						if #pv >= 1 then
							local first = parseUciMove(pv[1])
							table.insert(plannedArrows, { f = first.f, t = first.t, p = first.p, kind = "forced", rank = 1, badge = "LINE" })
						end
						if #pv >= 2 then
							local second = parseUciMove(pv[2])
							table.insert(plannedArrows, { f = second.f, t = second.t, p = second.p, kind = "best", rank = 2, badge = "REPLY" })
						end
						local mateText = "M" .. tostring(math.abs(mateScore))
						local readablePv = {}
						for _, uci in ipairs(pv) do table.insert(readablePv, prettyUci(uci)) end
						local lineText = (#readablePv > 0) and table.concat(readablePv, "  →  ") or "PV unavailable"
						if userWinsByMate then
							setPremoveText("FORCED CHECKMATE FOUND • " .. mateText .. "\nStockfish sees no defense that avoids mate at this search depth.\nBest line (UCI): " .. lineText .. "\nRED: opponent's line • GREEN: your reply.\nThe arrows are suggestions; you still play manually.", Color3.fromRGB(150, 255, 170))
						else
							setPremoveText("WARNING • CHECKMATE AGAINST YOU • " .. mateText .. "\nStockfish sees a forced mate against your side at this search depth.\nBest line (UCI): " .. lineText, Color3.fromRGB(255, 130, 130))
						end
						Hub.Log("Mate score detected: " .. tostring(data.mate) .. "; PV=" .. lineText)
					elseif not positionMetaReliable then
						pendingPremove = nil
						setPremoveText("FORCED REPLY DETECTION PAUSED\nStart FishHelper from the initial position so castling and en-passant rights can be tracked safely.", Color3.fromRGB(255, 190, 190))
					else
						local forcedOk, forcedData = pcall(askForcedReply, fen)
						local stillCurrent = api:Invoke("state")
						if not (stillCurrent and stillCurrent.id == s.id and (stillCurrent.ply or 0) == (s.ply or 0)) then
							return -- do not arm a premove for a stale board position
						end
						if not forcedOk then
							pendingPremove = nil
							setPremoveText("FORCED REPLY CHECK FAILED\n" .. tostring(forcedData), Color3.fromRGB(255, 150, 150))
							Hub.Log("Forced reply check failed: " .. tostring(forcedData))
						elseif tonumber(forcedData.legal_move_count) == 1 and forcedData.forced == true then
							local forcedMove = parseUciMove(forcedData.opponent_move)
							local replyMove = parseUciMove(forcedData.premove)
							if forcedMove then
								pendingPremove = {
									gameId = s.id,
									playerColor = s.color,
									sourcePly = tonumber(s.ply) or 0,
									expectedPly = (tonumber(s.ply) or 0) + 1,
									sourceBoard = boardCopy(s.board),
									forcedMove = forcedMove,
									replyMove = replyMove,
									replyMoves = {},
								}
								local replySeen = {}
								for _, uci in ipairs(forcedData.reply_moves or {}) do
									local parsed = parseUciMove(uci)
									if parsed and not replySeen[parsed.uci] and #pendingPremove.replyMoves < 64 then
										replySeen[parsed.uci] = true
										table.insert(pendingPremove.replyMoves, parsed)
									end
								end
								-- Show the forced opponent move AND our best reply immediately.
								-- The reply arrow is intentionally predictive: it is the move to
								-- click/queue now, before the opponent plays the red-arrow move.
								plannedArrows = {
								{ f = forcedMove.f, t = forcedMove.t, p = forcedMove.p, kind = "forced", rank = 1, badge = "OPPONENT" },
							}
								if replyMove then
									table.insert(plannedArrows, { f = replyMove.f, t = replyMove.t, p = replyMove.p, kind = "best", rank = 2, badge = "YOUR MOVE" })
								end
								setPremoveText("FORCED SEQUENCE FOUND\nRED: opponent must play " .. prettyUci(forcedData.opponent_move) .. (replyMove and ("\nGREEN: your best reply is " .. prettyUci(replyMove.uci) .. "\nYou can select/queue your move now; it will NOT be played automatically.") or "\nNo best reply was returned.") .. "\nAuto Premove: OFF (manual only)", Color3.fromRGB(255, 170, 170))
								Hub.Log("Unique legal reply: " .. forcedData.opponent_move .. (replyMove and ("; next best reply " .. forcedData.premove) or ""))
							else
								pendingPremove = nil
								setPremoveText("Unique reply reported, but UCI move could not be decoded.", Color3.fromRGB(255, 150, 150))
							end
						else
							pendingPremove = nil
							local count = tonumber(forcedData.legal_move_count) or 0
							setPremoveText(count == 0 and "NO LEGAL REPLIES\nThe position is terminal." or ("NO PREMOVE\nOpponent has " .. tostring(count) .. " legal moves; a premove is not forced."), Color3.fromRGB(225, 210, 210))
						end
					end
				else
					pendingPremove = nil
					if lastPremoveNoticePly ~= (tonumber(s.ply) or 0) then
						setPremoveText("YOUR TURN\nWaiting for your move. The forced-reply scanner checks the opponent's complete legal move list after your move.")
					end
				end

				local move = data.move or data.bestmove
				if type(move) == "string" and string.find(move, " ") then
					move = string.match(move, "bestmove%s+(%S+)") or move
				end
				if type(move) ~= "string" or #move < 4 then
					error(data.text or "Stockfish did not return a legal move")
				end

				local from = squareIndex(string.sub(move, 1, 2))
				local to = squareIndex(string.sub(move, 3, 4))
				local promotionChar = string.sub(move, 5, 5):lower()
				local promotion = ({ q = 5, r = 4, b = 3, n = 2 })[promotionChar]
				if not from or not to then error("Invalid move returned: " .. move) end

				bestMove = { f = from, t = to, p = promotion }
				local arrow = {{
					f = from, t = to, p = promotion,
					kind = "best", rank = 1,
					badge = (lastForcedConfirmedPly == (tonumber(s.ply) or 0)) and "2" or nil,
					score = tonumber(data.centipawns) or ((tonumber(data.eval) or 0) * 100),
					mate = tonumber(data.mate),
				}}
				if plannedArrows then
					draw(plannedArrows, s)
					-- The position is still the opponent's turn; never expose their PV as our playable best move.
					bestMove = nil
				else
					draw(arrow, s)
				end
				if lastForcedConfirmedPly == (tonumber(s.ply) or 0) then
					lastForcedConfirmedPly = nil
				end

				local cp = tonumber(data.centipawns) or ((tonumber(data.eval) or 0) * 100)
				-- chess-api.com reports evaluation from White's point of view.
				setEval(cp * (s.turn or 1), s.turn or 1, s.color)
				local depthText = tostring(data.depth or data.completed_depth or math.clamp(CFG.DEPTH, 1, 18))
				local depthSuffix = (data.reached_requested_depth == false) and ("/" .. tostring(data.requested_depth or CFG.DEPTH) .. " partial") or " complete"
				setStatus("Stockfish • Depth " .. depthText .. depthSuffix .. " • " ..
					string.upper(string.sub(move, 1, 2)) .. " → " ..
					string.upper(string.sub(move, 3, 4)), COLORS.best[1])
				Hub.Log("Stockfish: " .. move .. " | " .. fmtEval(cp) ..
					" | depth " .. depthText .. "/" .. tostring(data.requested_depth or CFG.DEPTH) ..
					" | " .. tostring(data.nodes or 0) .. " nodes | " .. tostring(data.nps or 0) .. " nps")
			end)

			if not ok then
				setStatus("Stockfish error", Color3.fromRGB(235, 95, 105))
				Hub.Log("Stockfish error: " .. tostring(err))
				lastKey = nil -- allow retry on the next polling cycle
				task.wait(1.5)
			end
			task.wait(0.2)
		end
	end)
end

local function stopFishHelper()
	alive = false
	bestMove = nil
	pendingPremove = nil
	table.clear(evalCache)
	if loopTask then task.cancel(loopTask) loopTask = nil end
	clearVisuals()
	setStatus("Stopped", Color3.fromRGB(235, 95, 105))
end

ENV.__FishHelperStop = function()
	stopFishHelper()
	if spinConn then spinConn:Disconnect() spinConn = nil end
	if layer then layer:Destroy() end
	if folder then folder:Destroy() end
	if ui and ui.gui then ui.gui:Destroy() end
end

Hub.Register("FishHelper", {
	desc = "Chess eval bar, arrows & ponder",
	category = "Chess",
	start = startFishHelper,
	stop = stopFishHelper,
})

Hub.Run("FishHelper")
