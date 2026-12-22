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
		DEPTH = 16,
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
	good      = { Color3.fromRGB(120, 175, 90),  "✓"  },
	inacc     = { Color3.fromRGB(240, 200, 60),  "?"  },
	mistake   = { Color3.fromRGB(235, 130, 40),  "??" },
	blunder   = { Color3.fromRGB(215, 55, 50),   "#"  },
}

if ENV.__FishHelperStop then pcall(ENV.__FishHelperStop) end

local alive, layer, folder, ui, spinConn, loopTask = true, nil, nil, nil, nil, nil
local bestMove, apiRef = nil, nil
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

local function triggerBestMove()
	if not bestMove or not apiRef then return false end
	local ok = pcall(function() return apiRef:Invoke("play", bestMove.f, bestMove.t, bestMove.p) end)
	if ok then return true end
	return pcall(function() return apiRef:Invoke("move", bestMove.f, bestMove.t, bestMove.p) end)
end

local function setStatus(text, col)
	if not alive or not ui or not ui.gui.Parent then return end
	ui.statusLbl.Text = text
	ui.statusLbl.TextColor3 = col or Color3.fromRGB(210, 195, 255)
	ui.statusDot.BackgroundColor3 = col or Color3.fromRGB(145, 70, 255)
end

local function buildUI()
	if ui and ui.gui.Parent then return ui end
	local g = make("ScreenGui", { Name = "SatellaHubUI", ResetOnSpawn = false, DisplayOrder = 60 }, nil)
	local ok = pcall(function() g.Parent = (gethui and gethui()) or game:GetService("CoreGui") end)
	if not ok or not g.Parent then g.Parent = lp:WaitForChild("PlayerGui") end

	local W, H = 282, 412
	local panel = make("Frame", {
		Size = UDim2.fromOffset(W, H),
		Position = UDim2.new(0, 14, 0.2, 0),
		BackgroundColor3 = Color3.fromRGB(14, 11, 22),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, g)
	-- Anime background image supplied by the user; UI controls remain above it.
	local backgroundImage = make("ImageLabel", {
		Name = "AnimeBackground",
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromScale(0, 0),
		BackgroundTransparency = 1,
		Image = "rbxassetid://96209035113341",
		ImageColor3 = Color3.fromRGB(235, 220, 255),
		ImageTransparency = 0.12,
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = 1,
	}, panel)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, backgroundImage)
	local backgroundShade = make("Frame", {
		Name = "BackgroundShade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(9, 6, 17),
		BackgroundTransparency = 0.36,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, panel)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, backgroundShade)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, panel)
	local panelStroke = make("UIStroke", {
		Color = Color3.fromRGB(152, 78, 255),
		Transparency = 0.3,
		Thickness = 1.3,
	}, panel)

	local header = make("Frame", {
		Size = UDim2.new(1, 0, 0, 48),
		BackgroundColor3 = Color3.fromRGB(24, 16, 40),
		BorderSizePixel = 0,
	}, panel)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, header)
	make("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(58, 24, 104)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(18, 13, 28)),
		}),
	}, header)

	local logoRing = make("Frame", {
		Position = UDim2.fromOffset(10, 10),
		Size = UDim2.fromOffset(28, 28),
		BackgroundColor3 = Color3.fromRGB(16, 11, 26),
		BorderSizePixel = 0,
	}, header)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, logoRing)
	local ringStroke = make("UIStroke", { Color = Color3.fromRGB(195, 125, 255), Thickness = 2 }, logoRing)
	make("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(190, 105, 255)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(92, 38, 195)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(235, 175, 255)),
		}),
	}, ringStroke)
	make("TextLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(245, 232, 255),
		Text = "S",
	}, logoRing)

	if spinConn then spinConn:Disconnect() end
	spinConn = RunService.RenderStepped:Connect(function(dt)
		if not alive or not logoRing.Parent then return end
		logoRing.Rotation = (logoRing.Rotation + dt * 115) % 360
	end)

	make("TextLabel", {
		Position = UDim2.fromOffset(46, 6),
		Size = UDim2.fromOffset(190, 18),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(248, 244, 255),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "SATELLA HUB",
	}, header)

	local evalText = make("TextLabel", {
		Position = UDim2.fromOffset(46, 24),
		Size = UDim2.fromOffset(190, 16),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(196, 164, 255),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "Stockfish • Eval 0.0",
	}, header)

	local minBtn = make("TextButton", {
		Position = UDim2.fromOffset(W - 36, 12),
		Size = UDim2.fromOffset(26, 24),
		BackgroundColor3 = Color3.fromRGB(30, 20, 48),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(248, 245, 255),
		Text = "-",
	}, header)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, minBtn)
	make("UIStroke", { Color = Color3.fromRGB(165, 105, 255), Transparency = 0.55, Thickness = 1 }, minBtn)

	local dragging, dragStart, startPos = false, nil, nil
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = panel.Position
		end
	end)
	header.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			panel.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end)

	local bodyW = W - 20
	local bodyH = H - 64
	local body = make("Frame", {
		Position = UDim2.fromOffset(10, 56),
		Size = UDim2.fromOffset(bodyW, bodyH),
		BackgroundTransparency = 1,
	}, panel)

	local tabBar = make("Frame", {
		Size = UDim2.fromOffset(bodyW, 28),
		BackgroundTransparency = 1,
	}, body)

	local pages = {}
	local tabBtns = {}
	local tabNames = { "Chess", "Hub", "CFG", "Logs" }
	local tabW = math.floor((bodyW - 18) / #tabNames)

	local function showTab(name)
		for _, k in ipairs(tabNames) do
			if pages[k] then pages[k].Visible = (k == name) end
			if tabBtns[k] then
				tabBtns[k].BackgroundColor3 = (k == name) and Color3.fromRGB(115, 52, 212) or Color3.fromRGB(24, 18, 36)
			end
		end
	end

	for i, name in ipairs(tabNames) do
		local b = make("TextButton", {
			Position = UDim2.fromOffset((i - 1) * (tabW + 6), 0),
			Size = UDim2.fromOffset(tabW, 28),
			BackgroundColor3 = Color3.fromRGB(24, 18, 36),
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Color3.fromRGB(242, 236, 255),
			Text = name,
		}, tabBar)
		make("UICorner", { CornerRadius = UDim.new(0, 7) }, b)
		make("UIStroke", { Color = Color3.fromRGB(155, 95, 255), Transparency = 0.6, Thickness = 1 }, b)
		tabBtns[name] = b
		b.Activated:Connect(function() showTab(name) end)
	end

	local contentW = bodyW
	local contentH = bodyH - 36
	local content = make("Frame", {
		Position = UDim2.fromOffset(0, 36),
		Size = UDim2.fromOffset(contentW, contentH),
		BackgroundTransparency = 1,
	}, body)

	--------------------------------------------------------
	-- ABA 1: CHESS
	--------------------------------------------------------
	local chessPage = make("Frame", { Size = UDim2.fromOffset(contentW, contentH), BackgroundTransparency = 1 }, content)
	pages.Chess = chessPage

	local bar = make("Frame", {
		Size = UDim2.fromOffset(22, contentH),
		BackgroundColor3 = Color3.fromRGB(24, 19, 35),
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, chessPage)
	make("UICorner", { CornerRadius = UDim.new(0, 7) }, bar)
	make("UIStroke", { Color = Color3.fromRGB(140, 82, 230), Transparency = 0.55, Thickness = 1 }, bar)

	local fill = make("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0.5),
		BackgroundColor3 = Color3.fromRGB(240, 234, 255),
		BorderSizePixel = 0,
	}, bar)

	local rightW = contentW - 32
	local right = make("Frame", {
		Position = UDim2.fromOffset(32, 0),
		Size = UDim2.fromOffset(rightW, contentH),
		BackgroundTransparency = 1,
	}, chessPage)

	local statusCard = make("Frame", {
		Size = UDim2.fromOffset(rightW, 32),
		BackgroundColor3 = Color3.fromRGB(21, 16, 31),
		BorderSizePixel = 0,
	}, right)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, statusCard)
	make("UIStroke", { Color = Color3.fromRGB(145, 82, 240), Transparency = 0.68, Thickness = 1 }, statusCard)

	local statusDot = make("Frame", {
		Position = UDim2.fromOffset(10, 12),
		Size = UDim2.fromOffset(8, 8),
		BackgroundColor3 = Color3.fromRGB(145, 70, 255),
		BorderSizePixel = 0,
	}, statusCard)
	make("UICorner", { CornerRadius = UDim.new(1, 0) }, statusDot)

	local statusLbl = make("TextLabel", {
		Position = UDim2.fromOffset(25, 0),
		Size = UDim2.fromOffset(rightW - 32, 32),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(214, 198, 255),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "Idle",
	}, statusCard)

	local function card(y, h, text)
		local f = make("Frame", {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.fromOffset(rightW, h),
			BackgroundColor3 = Color3.fromRGB(20, 15, 29),
			BorderSizePixel = 0,
		}, right)
		make("UICorner", { CornerRadius = UDim.new(0, 8) }, f)
		make("UIStroke", { Color = Color3.fromRGB(120, 72, 200), Transparency = 0.78, Thickness = 1 }, f)
		local l = make("TextLabel", {
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.fromOffset(rightW - 20, h),
			BackgroundTransparency = 1,
			Font = Enum.Font.GothamMedium,
			TextSize = 12,
			TextColor3 = Color3.fromRGB(234, 229, 246),
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = true,
			Text = text,
		}, f)
		return l
	end

	local wAcc = card(40, 44, "White\n--")
	local bAcc = card(90, 44, "Black\n--")
	local lastLbl = card(140, 42, "Last: --")
	lastLbl.Font = Enum.Font.GothamBold

	local function actionBtn(parent, y, h, text, bg)
		local b = make("TextButton", {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.fromOffset(rightW, h),
			BackgroundColor3 = bg,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Color3.new(1, 1, 1),
			Text = text,
		}, parent)
		make("UICorner", { CornerRadius = UDim.new(0, 8) }, b)
		make("UIStroke", { Color = Color3.fromRGB(175, 115, 255), Transparency = 0.52, Thickness = 1 }, b)
		return b
	end

	local toggleBtn = actionBtn(right, 192, 32, "Active: ON", Color3.fromRGB(68, 36, 118))
	local playBtn = actionBtn(right, 230, 32, "Best Move: Hint Only", Color3.fromRGB(72, 54, 105))
	local resetBtn = actionBtn(right, 268, 28, "Reset Stats", Color3.fromRGB(28, 22, 40))

	--------------------------------------------------------
	-- ABA 2: HUB
	--------------------------------------------------------
	local hubPage = make("ScrollingFrame", {
		Size = UDim2.fromOffset(contentW, contentH),
		BackgroundTransparency = 1,
		ScrollBarThickness = 4,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.fromOffset(0, 0),
		Visible = false,
	}, content)
	make("UIListLayout", { Padding = UDim.new(0, 8) }, hubPage)

	local function rebuildHubList()
		for _, ch in ipairs(hubPage:GetChildren()) do
			if ch:IsA("Frame") then ch:Destroy() end
		end
		for name, item in pairs(Hub.Scripts) do
			local row = make("Frame", {
				Size = UDim2.fromOffset(contentW - 8, 64),
				BackgroundColor3 = Color3.fromRGB(22, 16, 34),
				BorderSizePixel = 0,
			}, hubPage)
			make("UICorner", { CornerRadius = UDim.new(0, 9) }, row)
			make("UIStroke", { Color = Color3.fromRGB(152, 85, 250), Transparency = 0.6, Thickness = 1 }, row)

			make("TextLabel", {
				Position = UDim2.fromOffset(10, 6),
				Size = UDim2.fromOffset(contentW - 144, 20),
				BackgroundTransparency = 1,
				Font = Enum.Font.GothamBold,
				TextSize = 12,
				TextColor3 = Color3.fromRGB(246, 242, 255),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = name,
			}, row)

			make("TextLabel", {
				Position = UDim2.fromOffset(10, 28),
				Size = UDim2.fromOffset(contentW - 144, 28),
				BackgroundTransparency = 1,
				Font = Enum.Font.Gotham,
				TextSize = 10,
				TextColor3 = Color3.fromRGB(182, 170, 212),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextWrapped = true,
				Text = item.desc,
			}, row)

			local runB = make("TextButton", {
				Position = UDim2.fromOffset(contentW - 128, 16),
				Size = UDim2.fromOffset(56, 32),
				BackgroundColor3 = item.running and Color3.fromRGB(64, 128, 92) or Color3.fromRGB(106, 48, 194),
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 10,
				TextColor3 = Color3.new(1, 1, 1),
				Text = item.running and "Running" or "Run",
			}, row)
			make("UICorner", { CornerRadius = UDim.new(0, 6) }, runB)

			local stopB = make("TextButton", {
				Position = UDim2.fromOffset(contentW - 66, 16),
				Size = UDim2.fromOffset(50, 32),
				BackgroundColor3 = Color3.fromRGB(118, 38, 56),
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 10,
				TextColor3 = Color3.new(1, 1, 1),
				Text = "Stop",
			}, row)
			make("UICorner", { CornerRadius = UDim.new(0, 6) }, stopB)

			runB.Activated:Connect(function()
				Hub.Run(name)
				rebuildHubList()
			end)
			stopB.Activated:Connect(function()
				Hub.Stop(name)
				rebuildHubList()
			end)
		end
	end

	--------------------------------------------------------
	-- ABA 3: CFG
	--------------------------------------------------------
	local cfgPage = make("Frame", { Size = UDim2.fromOffset(contentW, contentH), BackgroundTransparency = 1, Visible = false }, content)
	pages.CFG = cfgPage

	local order = { "Fast", "Balanced", "Max" }
	local presetBtns = {}
	local pW = math.floor((contentW - 16) / #order)
	local function refreshPresets()
		for _, k in ipairs(order) do
			presetBtns[k].BackgroundColor3 = (CFG.PRESET == k) and Color3.fromRGB(122, 56, 220) or Color3.fromRGB(24, 18, 36)
		end
		evalText.Text = "Stockfish • " .. CFG.PRESET .. " D" .. math.min(CFG.DEPTH, 18)
	end
	for i, k in ipairs(order) do
		local b = make("TextButton", {
			Position = UDim2.fromOffset((i - 1) * (pW + 8), 0),
			Size = UDim2.fromOffset(pW, 32),
			BackgroundColor3 = Color3.fromRGB(24, 18, 36),
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 11,
			TextColor3 = Color3.new(1, 1, 1),
			Text = k,
		}, cfgPage)
		make("UICorner", { CornerRadius = UDim.new(0, 7) }, b)
		make("UIStroke", { Color = Color3.fromRGB(165, 105, 255), Transparency = 0.55, Thickness = 1 }, b)
		presetBtns[k] = b
		b.Activated:Connect(function()
			applyPreset(k)
			refreshPresets()
			Hub.Log("Preset: " .. k)
		end)
	end
	refreshPresets()

	local function makeToggle(y, labelText, initial, onChange)
		local row = make("TextButton", {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.fromOffset(contentW, 36),
			BackgroundColor3 = initial and Color3.fromRGB(60, 34, 106) or Color3.fromRGB(22, 17, 32),
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			TextSize = 12,
			TextColor3 = Color3.fromRGB(245, 240, 255),
			Text = labelText .. ": " .. (initial and "ON" or "OFF"),
		}, cfgPage)
		make("UICorner", { CornerRadius = UDim.new(0, 8) }, row)
		make("UIStroke", { Color = Color3.fromRGB(160, 98, 255), Transparency = 0.58, Thickness = 1 }, row)
		local s = initial
		row.Activated:Connect(function()
			s = not s
			onChange(s)
			row.Text = labelText .. ": " .. (s and "ON" or "OFF")
			row.BackgroundColor3 = s and Color3.fromRGB(60, 34, 106) or Color3.fromRGB(22, 17, 32)
		end)
	end

	makeToggle(44, "Arrows", CFG.SHOW_ARROWS, function(v)
		CFG.SHOW_ARROWS = v
		if not v then clearVisuals() end
	end)
	makeToggle(88, "Bad Arrows", CFG.SHOW_BAD, function(v) CFG.SHOW_BAD = v end)
	makeToggle(132, "Ponder", CFG.PONDER, function(v) CFG.PONDER = v end)

	make("TextLabel", {
		Position = UDim2.fromOffset(4, 180),
		Size = UDim2.fromOffset(contentW - 8, 90),
		BackgroundTransparency = 1,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(182, 170, 212),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		Text = "Use ENV.SatellaHub.Register(name, {start, stop}) to add any Luau script to the Hub tab.",
	}, cfgPage)

	--------------------------------------------------------
	-- ABA 4: LOGS
	--------------------------------------------------------
	local logPage = make("ScrollingFrame", {
		Size = UDim2.fromOffset(contentW, contentH),
		BackgroundColor3 = Color3.fromRGB(18, 13, 27),
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.fromOffset(0, 0),
		Visible = false,
	}, content)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, logPage)
	local logLbl = make("TextLabel", {
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.fromOffset(contentW - 16, contentH - 16),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Font = Enum.Font.Code,
		TextSize = 10,
		TextColor3 = Color3.fromRGB(214, 198, 255),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		Text = table.concat(Hub.Logs, "\n"),
	}, logPage)

	table.insert(Hub.Listeners, function()
		if logLbl and logLbl.Parent then logLbl.Text = table.concat(Hub.Logs, "\n") end
	end)

	pages.Hub = hubPage
	pages.Logs = logPage

	local function syncActive()
		toggleBtn.Text = CFG.ENABLED and "Active: ON" or "Active: OFF"
		toggleBtn.BackgroundColor3 = CFG.ENABLED and Color3.fromRGB(68, 36, 118) or Color3.fromRGB(128, 36, 54)
	end

	toggleBtn.Activated:Connect(function()
		CFG.ENABLED = not CFG.ENABLED
		syncActive()
		if not CFG.ENABLED then
			setStatus("Paused", Color3.fromRGB(235, 95, 105))
			clearVisuals()
		else
			setStatus("Idle", Color3.fromRGB(214, 198, 255))
		end
	end)

	playBtn.Active = false
	playBtn.AutoButtonColor = false

	resetBtn.Activated:Connect(function()
		stats[1].sum, stats[1].n, stats[-1].sum, stats[-1].n = 0, 0, 0, 0
		pending = nil
		table.clear(evalCache)
		lastLbl.Text = "Last: --"
		lastLbl.TextColor3 = Color3.fromRGB(234, 229, 246)
		if ui then
			for color, lab in pairs({ [1] = ui.wAcc, [-1] = ui.bAcc }) do
				local name = color == 1 and "White" or "Black"
				if myColor == color then name = name .. " (you)" end
				lab.Text = name .. "\n--"
			end
		end
		Hub.Log("Stats & cache reset.")
	end)

	local minimized = false
	minBtn.Activated:Connect(function()
		minimized = not minimized
		body.Visible = not minimized
		panel.Size = minimized and UDim2.fromOffset(W, 48) or UDim2.fromOffset(W, H)
		panelStroke.Transparency = minimized and 0.2 or 0.3
		minBtn.Text = minimized and "+" or "-"
	end)

	showTab("Chess")
	rebuildHubList()

	ui = {
		gui = g,
		fill = fill,
		evalText = evalText,
		wAcc = wAcc,
		bAcc = bAcc,
		lastLbl = lastLbl,
		statusLbl = statusLbl,
		statusDot = statusDot,
		rebuildHubList = rebuildHubList,
	}
	return ui
end

local function setEval(score, turn, color)
	if not alive or not CFG.ENABLED then return end
	local u = buildUI()
	local w = score * turn
	local share = 1 / (1 + math.exp(-0.00368208 * math.clamp(w, -1500, 1500)))
	local flip = color == -1
	u.fill.AnchorPoint = flip and Vector2.new(0, 0) or Vector2.new(0, 1)
	u.fill.Position = flip and UDim2.fromScale(0, 0) or UDim2.fromScale(0, 1)
	TweenService:Create(u.fill, TweenInfo.new(0.25), { Size = UDim2.fromScale(1, share) }):Play()
	u.evalText.Text = "FishHelper • Eval " .. fmtEval(w)
end

local function refreshAcc()
	local u = buildUI()
	for color, lab in pairs({ [1] = u.wAcc, [-1] = u.bAcc }) do
		local st = stats[color]
		local name = color == 1 and "White" or "Black"
		if myColor == color then name = name .. " (you)" end
		lab.Text = name .. "\n" .. (st.n > 0 and string.format("%.1f%%", st.sum / st.n) or "--")
	end
end

local function resetStats()
	stats[1].sum, stats[1].n, stats[-1].sum, stats[-1].n = 0, 0, 0, 0
	pending = nil
	table.clear(evalCache)
	if ui and ui.gui.Parent then
		ui.lastLbl.Text = "Last: --"
		ui.lastLbl.TextColor3 = Color3.fromRGB(234, 229, 246)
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
				else
					positionMeta.castle = "-"
					positionMeta.ep = "-"
					positionMeta.halfmove = 0
				end
				return
			end
			if ply == positionMeta.ply then return end
			local delta = ply - (positionMeta.ply or ply)
			if delta ~= 1 then
				-- We missed one or more board states; never guess castling/en-passant.
				positionMeta.castle = "-"
				positionMeta.ep = "-"
				positionMeta.halfmove = 0
				positionMeta.board = board
				positionMeta.ply = ply
				return
			end

			local from, to, piece = detectDelta(positionMeta.board, board)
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

		local function askStockfish(fen)
			local depth = math.clamp(tonumber(CFG.DEPTH) or 12, 1, 18)
			local body = HttpService:JSONEncode({ fen = fen, depth = depth, multipv = 1 })
			local response = httpRequest({
				Url = "http://127.0.0.1:8765/analyze",
				Method = "POST",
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
				local s = api:Invoke("state")
				if not (s and s.board and s.status == "playing") then
					lastKey = nil
					bestMove = nil
					setStatus("Waiting for a game", Color3.fromRGB(214, 198, 255))
					draw(nil, nil)
					return
				end

				myColor = s.color
				local key = tostring(s.id) .. ":" .. tostring(s.ply or 0)
				if key == lastKey then return end
				lastKey = key
				bestMove = nil
				draw(nil, s)
				setStatus("Analyzing locally...", COLORS.inacc[1])

				local fen = makeFEN(s)
				if not fen then error("Could not convert board to FEN") end

				local data = askStockfish(fen)
				local current = api:Invoke("state")
				if not (current and current.id == s.id and (current.ply or 0) == (s.ply or 0)) then
					return -- discard an answer for an old position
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
					score = tonumber(data.centipawns) or ((tonumber(data.eval) or 0) * 100),
					mate = tonumber(data.mate),
				}}
				draw(arrow, s)

				local cp = tonumber(data.centipawns) or ((tonumber(data.eval) or 0) * 100)
				-- chess-api.com reports evaluation from White's point of view.
				setEval(cp * (s.turn or 1), s.turn or 1, s.color)
				local depthText = tostring(data.depth or math.clamp(CFG.DEPTH, 1, 18))
				setStatus("Stockfish • Depth " .. depthText .. " • " ..
					string.upper(string.sub(move, 1, 2)) .. " → " ..
					string.upper(string.sub(move, 3, 4)), COLORS.best[1])
				Hub.Log("Stockfish: " .. move .. " | " .. fmtEval(cp))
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
