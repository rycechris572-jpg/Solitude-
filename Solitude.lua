-- Solitude: auto block.

-- Check for table that is shared between executions.
if not shared then
	return warn("No shared, no script.")
end

-- Module table.
local Solitude = {}

-- A second execution replaces the first instead of running beside it.
if shared.Solitude then
	shared.Solitude.detach()
end

-- Constants.
local CONFIG_FOLDER = "solitude"
local CONFIG_FILE = CONFIG_FOLDER .. "/config.json"
local MENU_KEY = Enum.KeyCode.RightShift
local BLOCK_KEY = Enum.KeyCode.F

-- Only fighters in front of us are looked at: the dot of our head's look vector with the way to them.
local FACING_DOT = 0.6

-- How long block is held for each kind of move, in seconds.
local SWING_HOLD = 0.6
local SHORT_HOLD = 0.35
local LONG_HOLD = 1.1

-- The same enemy playing the same move is answered once per cooldown.
local SWING_COOLDOWN = 0.6
local LONG_COOLDOWN = 1.1

-- The M1 after a block is held this long, and then rests before the next one.
local FOLLOW_UP_HOLD = 0.3
local FOLLOW_UP_REST = 0.55

local DISTANCE_MIN = 5
local DISTANCE_MAX = 30

-- The two animations of a side dash. Only these start an M1: running, strafing and walking up never do.
local SIDE_IDS = {
	[10480793962] = true,
	[10480796021] = true,
}

-- A dash is answered while its animation is this young; one that began earlier was missed, not answered late.
local SIDE_START_WINDOW = 0.2

-- The same enemy is answered once per dash.
local SIDE_COOLDOWN = 0.3

-- A delayed answer that is not due within this long is dropped.
local SIDE_ANSWER_WINDOW = 0.6

-- The gap between two M1s, and how long a click is held.
local M1_GAP = 0.12
local M1_HOLD = 0.06

-- Services.
local playersService = game:GetService("Players")
local runService = game:GetService("RunService")
local userInputService = game:GetService("UserInputService")
local httpService = game:GetService("HttpService")

-- State.
local localPlayer = playersService.LocalPlayer
local connections = {}
local cooldowns = {}
local sideAt = setmetatable({}, { __mode = "k" })
local pending = {}
local M1 = { lastAt = 0 }

local Settings = {
	enabled = false,
	m1AfterBlock = false,
	blockDistance = 20,
	sideM1 = false,
	closeMode = true,
	closeRange = 15,
	closeDelay = 0,
	farMode = true,
	farRange = 40,
	farDelay = 0,
}

-- Animation ids of plain swings: held for a swing's worth of time.
local SWING_IDS = {
	[10469493270] = true,
	[10469630950] = true,
	[10469639222] = true,
	[10469643643] = true,
	[13532562418] = true,
	[13532600125] = true,
	[13532604085] = true,
	[13294471966] = true,
	[13491635433] = true,
	[13296577783] = true,
	[13295919399] = true,
	[13295936866] = true,
	[13370310513] = true,
	[13390230973] = true,
	[13378751717] = true,
	[13378708199] = true,
	[14004222985] = true,
	[13997092940] = true,
	[14001963401] = true,
	[14136436157] = true,
	[15259161390] = true,
	[15240216931] = true,
	[15240176873] = true,
	[15162694192] = true,
	[16515503507] = true,
	[16515520431] = true,
	[16515448089] = true,
	[16552234590] = true,
	[17889458563] = true,
	[17889461810] = true,
	[17889471098] = true,
	[17889290569] = true,
	[123005629431309] = true,
	[100059874351664] = true,
	[104895379416342] = true,
}

-- Animation ids that only need a short block.
local SHORT_IDS = {
	[10479335397] = true,
	[13380255751] = true,
	[134775406437626] = true,
}

-- Animation ids of the slower and heavier moves: held for longer.
local LONG_IDS = {
	[10468665991] = true,
	[10466974800] = true,
	[10471336737] = true,
	[12510170988] = true,
	[12272894215] = true,
	[12296882427] = true,
	[12307656616] = true,
	[101588604872680] = true,
	[105442749844047] = true,
	[109617620932970] = true,
	[131820095363270] = true,
	[135289891173395] = true,
	[125955606488863] = true,
	[12534735382] = true,
	[12502664044] = true,
	[12509505723] = true,
	[12618271998] = true,
	[12684390285] = true,
	[13376869471] = true,
	[13294790250] = true,
	[13376962659] = true,
	[13501296372] = true,
	[13556985475] = true,
	[145162735010] = true,
	[14046756619] = true,
	[14299135500] = true,
	[14351441234] = true,
	[15290930205] = true,
	[15145462680] = true,
	[15295895753] = true,
	[15295336270] = true,
	[16139108718] = true,
	[16515850153] = true,
	[16431491215] = true,
	[16597322398] = true,
	[16597912086] = true,
	[17799224866] = true,
	[17838006839] = true,
	[17857788598] = true,
	[18179181663] = true,
	[113166426814229] = true,
	[116753755471636] = true,
	[116153572280464] = true,
	[114095570398448] = true,
	[77509627104305] = true,
}

-- What the menu shows: counts and the last few answers.
local Stats = { blocks = 0, sideM1 = 0, inRange = 0, lastAt = nil, log = {} }

-- Block state: one hold at a time, so a short answer never lets go of a longer one.
local Block = {
	holding = false,
	releaseAt = 0,
	followUpBusy = false,
}

-- Config.

---Write the settings to disk.
local function saveConfig()
	if not (writefile and makefolder and isfolder) then
		return
	end

	pcall(function()
		if not isfolder(CONFIG_FOLDER) then
			makefolder(CONFIG_FOLDER)
		end

		writefile(CONFIG_FILE, httpService:JSONEncode(Settings))
	end)
end

---Read the settings from disk, keeping only values of the right type.
local function loadConfig()
	if not (readfile and isfile and isfile(CONFIG_FILE)) then
		return
	end

	local ok, data = pcall(function()
		return httpService:JSONDecode(readfile(CONFIG_FILE))
	end)
	if not ok or type(data) ~= "table" then
		return
	end

	for key, default in pairs(Settings) do
		if type(data[key]) == type(default) then
			Settings[key] = data[key]
		end
	end

	Settings.blockDistance = math.clamp(Settings.blockDistance, DISTANCE_MIN, DISTANCE_MAX)
	Settings.closeRange = math.clamp(Settings.closeRange, 3, 30)
	Settings.farRange = math.clamp(Settings.farRange, 10, 80)
	Settings.closeDelay = math.clamp(Settings.closeDelay, 0, 300)
	Settings.farDelay = math.clamp(Settings.farDelay, 0, 300)
end

-- Input.

---The remote the game listens to, on our own character.
---@return RemoteEvent?
local function getCommunicate()
	local character = localPlayer.Character
	return character and character:FindFirstChild("Communicate")
end

---Let go of block, and follow it with an M1 when that is switched on.
local function release()
	Block.holding = false

	local communicate = getCommunicate()
	if communicate then
		communicate:FireServer({ Goal = "KeyRelease", Key = BLOCK_KEY })
	end

	if not Settings.m1AfterBlock or Block.followUpBusy or not communicate then
		return
	end

	Block.followUpBusy = true
	task.spawn(function()
		communicate:FireServer({ Goal = "LeftClick", Mobile = true })
		task.wait(FOLLOW_UP_HOLD)
		communicate:FireServer({ Goal = "LeftClickRelease", Mobile = true })
		task.wait(FOLLOW_UP_REST)
		Block.followUpBusy = false
	end)
end

---Hold block for at least this long from now.
---@param hold number
local function requestBlock(hold)
	local communicate = getCommunicate()
	if not communicate then
		return
	end

	local releaseAt = os.clock() + hold
	if Block.holding then
		Block.releaseAt = math.max(Block.releaseAt, releaseAt)
		return
	end

	Block.holding = true
	Block.releaseAt = releaseAt
	communicate:FireServer({ Goal = "KeyPress", Key = BLOCK_KEY })
end

-- Detection.

---The animation id of a track, as a number.
---@param track AnimationTrack
---@return number?
local function trackId(track)
	local animation = track.Animation
	local text = animation and animation.AnimationId
	return text and tonumber(string.match(text, "%d+"))
end

---Keep an answer in the activity list, newest first.
---@param item table
local function pushLog(item)
	table.insert(Stats.log, 1, item)
	if #Stats.log > 8 then
		table.remove(Stats.log)
	end
end

---Answer one animation an enemy is playing, if it is a move we block.
---@param model Model
---@param id number
---@param distance number
---@param now number
local function answer(model, id, distance, now)
	if distance > Settings.blockDistance then
		return
	end

	local hold, cooldown, kind
	if SHORT_IDS[id] then
		hold, cooldown, kind = SHORT_HOLD, LONG_IDS[id] and LONG_COOLDOWN or SWING_COOLDOWN, "SHORT"
	elseif LONG_IDS[id] then
		hold, cooldown, kind = LONG_HOLD, LONG_COOLDOWN, "HEAVY"
	elseif SWING_IDS[id] then
		hold, cooldown, kind = SWING_HOLD, SWING_COOLDOWN, "SWING"
	else
		return
	end

	local key = model.Name .. "_" .. id
	if cooldowns[key] and now - cooldowns[key] < cooldown then
		return
	end

	cooldowns[key] = now
	requestBlock(hold)

	Stats.blocks = Stats.blocks + 1
	Stats.lastAt = now
	pushLog({ at = os.time(), name = model.Name, kind = kind, hold = hold })
end

---Look at every fighter in front of us and answer the moves they are playing.
---@param now number
local function scan(now)
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local head = character and character:FindFirstChild("Head")
	local live = workspace:FindFirstChild("Live")
	if not (root and head and live) then
		return
	end

	Stats.inRange = 0
	for _, model in ipairs(live:GetChildren()) do
		if model:IsA("Model") and model ~= character then
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			local enemyRoot = model:FindFirstChild("HumanoidRootPart")
			if humanoid and enemyRoot and humanoid.Health > 0 then
				local offset = enemyRoot.Position - head.Position
				if offset.Magnitude > 0 and head.CFrame.LookVector:Dot(offset.Unit) > FACING_DOT then
					local distance = (root.Position - enemyRoot.Position).Magnitude
					if distance <= Settings.blockDistance then
						Stats.inRange = Stats.inRange + 1
					end

					for _, track in ipairs(humanoid:GetPlayingAnimationTracks()) do
						local id = trackId(track)
						if id then
							answer(model, id, distance, now)
						end
					end
				end
			end
		end
	end
end

-- Side dash M1.

---Click. With block up it is let go of first, or it would eat the click, and put back afterwards if it is
---still wanted; with block down the click goes out in this very call.
---@return boolean
local function sendM1()
	local now = os.clock()
	local communicate = getCommunicate()
	if not communicate or now - M1.lastAt < M1_GAP then
		return false
	end

	M1.lastAt = now

	local function click()
		communicate:FireServer({ Goal = "LeftClick", Mobile = true })
		task.delay(M1_HOLD, function()
			local current = getCommunicate()
			if current then
				current:FireServer({ Goal = "LeftClickRelease", Mobile = true })
			end
		end)
	end

	if not Block.holding then
		click()
		return true
	end

	local resumeAt = Block.releaseAt
	Block.holding = false
	communicate:FireServer({ Goal = "KeyRelease", Key = BLOCK_KEY })
	task.delay(0.012, click)
	task.delay(0.26, function()
		local remaining = resumeAt - os.clock()
		if remaining > 0 and not Block.holding then
			requestBlock(remaining)
		end
	end)

	return true
end

---The zone a distance falls in: close mode wins where both reach.
---@param distance number
---@return number?, string?
local function pickZone(distance)
	if Settings.closeMode and distance <= Settings.closeRange then
		return Settings.closeDelay / 1000, "close"
	end

	if Settings.farMode and distance <= Settings.farRange then
		return Settings.farDelay / 1000, "far"
	end

	return nil, nil
end

---Send the M1 for a side dash and note it.
---@param model Model
---@param zone string
local function answerSide(model, zone)
	if not sendM1() then
		return
	end

	Stats.sideM1 = Stats.sideM1 + 1
	pushLog({ at = os.time(), name = model.Name, kind = "SIDE", zone = zone })
end

---A side dash has just begun: answer it on this frame, or when its delay is up.
---@param model Model
---@param distance number
---@param now number
local function startSide(model, distance, now)
	if sideAt[model] and now - sideAt[model] < SIDE_COOLDOWN then
		return
	end

	local delay, zone = pickZone(distance)
	if not zone then
		return
	end

	sideAt[model] = now
	if delay <= 0 then
		answerSide(model, zone)
		return
	end

	table.insert(pending, { model = model, zone = zone, dueAt = now + delay, expiresAt = now + SIDE_ANSWER_WINDOW })
end

---Send the answers whose delay is up, and drop the ones that took too long.
---@param now number
local function processPending(now)
	for index = #pending, 1, -1 do
		local item = pending[index]
		if now >= item.dueAt or now > item.expiresAt then
			table.remove(pending, index)
			if now <= item.expiresAt and item.model.Parent and Settings.sideM1 then
				answerSide(item.model, item.zone)
			end
		end
	end
end

---Look at every fighter in reach for a side dash animation that has just started. Nothing else counts:
---an enemy running, strafing or walking up never plays it.
---@param now number
local function scanSide(now)
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local live = workspace:FindFirstChild("Live")
	if not (root and live) then
		return
	end

	local reach = math.max(Settings.closeMode and Settings.closeRange or 0, Settings.farMode and Settings.farRange or 0)
	if reach <= 0 then
		return
	end

	for _, model in ipairs(live:GetChildren()) do
		if model:IsA("Model") and model ~= character then
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			local enemyRoot = model:FindFirstChild("HumanoidRootPart")
			if humanoid and enemyRoot and humanoid.Health > 0 then
				local distance = (root.Position - enemyRoot.Position).Magnitude
				if distance <= reach then
					for _, track in ipairs(humanoid:GetPlayingAnimationTracks()) do
						local id = trackId(track)
						if id and SIDE_IDS[id] and track.TimePosition <= SIDE_START_WINDOW then
							startSide(model, distance, now)
							break
						end
					end
				end
			end
		end
	end
end

---One frame: let go of block when its time is up, and look for moves while switched on.
local function onHeartbeat()
	local now = os.clock()
	if Block.holding and now >= Block.releaseAt then
		release()
	end

	if Settings.sideM1 then
		processPending(now)
		scanSide(now)
	elseif #pending > 0 then
		table.clear(pending)
	end

	if Settings.enabled then
		scan(now)
	end

	if Solitude.refresh and Solitude.window and Solitude.window.Visible and now - (Solitude.refreshedAt or 0) >= 0.25 then
		Solitude.refreshedAt = now
		Solitude.refresh()
	end
end

-- GUI.

local BACKGROUND = Color3.fromRGB(11, 11, 13)
local SIDEBAR = Color3.fromRGB(13, 13, 15)
local CARD = Color3.fromRGB(19, 19, 22)
local BORDER = Color3.fromRGB(36, 36, 41)
local TRACK = Color3.fromRGB(38, 38, 44)
local TEXT = Color3.fromRGB(232, 232, 236)
local DIM = Color3.fromRGB(112, 112, 122)
local GREEN = Color3.fromRGB(52, 211, 153)
local INDIGO = Color3.fromRGB(129, 140, 248)
local AMBER = Color3.fromRGB(245, 158, 11)

local KIND_COLORS = { SWING = GREEN, SHORT = AMBER, HEAVY = INDIGO, SIDE = TEXT }
local LOG_ROWS = 8

---Create an instance with properties, under a parent.
---@param class string
---@param properties table
---@param parent Instance?
---@return Instance
local function create(class, properties, parent)
	local instance = Instance.new(class)
	for key, value in pairs(properties) do
		instance[key] = value
	end

	instance.Parent = parent
	return instance
end

---Round the corners of a frame.
---@param instance GuiObject
---@param radius number
local function corner(instance, radius)
	create("UICorner", { CornerRadius = UDim.new(0, radius) }, instance)
end

---A thin outline.
---@param instance GuiObject
---@param color Color3
local function outline(instance, color)
	create("UIStroke", { Color = color, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, instance)
end

---Small text. Captions use the mono font in capitals; values use the plain one.
---@param parent Instance
---@param properties table
---@return TextLabel
local function label(parent, properties)
	local defaults = {
		BackgroundTransparency = 1,
		TextColor3 = TEXT,
		Font = Enum.Font.Code,
		TextSize = 10,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}

	for key, value in pairs(properties) do
		defaults[key] = value
	end

	return create("TextLabel", defaults, parent)
end

---A surface with a soft edge.
---@param parent Instance
---@param properties table
---@return Frame
local function card(parent, properties)
	local defaults = { BackgroundColor3 = CARD, BorderSizePixel = 0 }
	for key, value in pairs(properties) do
		defaults[key] = value
	end

	local frame = create("Frame", defaults, parent)
	corner(frame, 10)
	outline(frame, BORDER)
	return frame
end

---A small rounded tag with a letter-spaced word in it.
---@param parent Instance
---@param properties table
---@return Frame, TextLabel
local function pill(parent, properties)
	local frame = create("Frame", properties, parent)
	frame.BackgroundTransparency = 1
	corner(frame, 8)
	local stroke = create("UIStroke", { Color = DIM, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, frame)
	local text = label(frame, {
		Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextSize = 9,
		TextColor3 = DIM,
	})

	return frame, text, stroke
end

---A switch bound to a setting: light when on, dark when off.
---@param parent Instance
---@param y number
---@param text string
---@param key string
local function toggleRow(parent, y, text, key)
	local row = create("TextButton", {
		Position = UDim2.fromOffset(12, y),
		Size = UDim2.new(1, -24, 0, 26),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
	}, parent)
	label(row, { Size = UDim2.new(1, -44, 1, 0), Text = text, Font = Enum.Font.Gotham, TextSize = 12 })

	local track = create("Frame", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(30, 16),
		BorderSizePixel = 0,
	}, row)
	corner(track, 8)

	local knob = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Size = UDim2.fromOffset(10, 10),
		BorderSizePixel = 0,
	}, track)
	corner(knob, 5)

	local function refresh()
		local on = Settings[key]
		track.BackgroundColor3 = on and TEXT or TRACK
		knob.BackgroundColor3 = on and BACKGROUND or DIM
		knob.Position = on and UDim2.new(1, -13, 0.5, 0) or UDim2.new(0, 3, 0.5, 0)
	end

	table.insert(connections, row.Activated:Connect(function()
		Settings[key] = not Settings[key]
		refresh()
		saveConfig()
	end))

	refresh()
end

---A thin bar that is set by pressing or dragging along it.
---@param parent Instance
---@param y number
---@param text string
---@param key string
---@param minimum number
---@param maximum number
---@param step number
---@param format function Turns the value into the text shown.
local function barRow(parent, y, text, key, minimum, maximum, step, format)
	local row = create("Frame", {
		Position = UDim2.fromOffset(12, y),
		Size = UDim2.new(1, -24, 0, 36),
		BackgroundTransparency = 1,
	}, parent)
	label(row, { Size = UDim2.new(0.5, 0, 0, 14), Text = text, TextColor3 = DIM })
	local value = label(row, {
		Size = UDim2.new(1, 0, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Right,
		Font = Enum.Font.Gotham,
		TextSize = 11,
	})

	local hit = create("TextButton", {
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.new(1, 0, 0, 16),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
	}, row)
	local bar = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.new(1, 0, 0, 3),
		BackgroundColor3 = TRACK,
		BorderSizePixel = 0,
	}, hit)
	corner(bar, 2)
	local fill = create("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = TEXT, BorderSizePixel = 0 }, bar)
	corner(fill, 2)

	local function refresh()
		fill.Size = UDim2.new((Settings[key] - minimum) / (maximum - minimum), 0, 1, 0)
		value.Text = format(Settings[key])
	end

	local dragging = false
	local function setFrom(x)
		local alpha = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
		Settings[key] = math.clamp(math.floor((minimum + (maximum - minimum) * alpha) / step + 0.5) * step, minimum, maximum)
		refresh()
	end

	table.insert(connections, hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			setFrom(input.Position.X)
		end
	end))
	table.insert(connections, userInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			setFrom(input.Position.X)
		end
	end))
	table.insert(connections, userInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			saveConfig()
		end
	end))

	refresh()
end

---Build the menu.
---@return ScreenGui
local function buildMenu()
	local screen = create("ScreenGui", {
		Name = "Solitude",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	}, localPlayer:WaitForChild("PlayerGui"))

	local window = create("Frame", {
		Position = UDim2.fromOffset(40, 90),
		Size = UDim2.fromOffset(580, 350),
		BackgroundColor3 = BACKGROUND,
		BorderSizePixel = 0,
	}, screen)
	corner(window, 14)
	outline(window, BORDER)

	-- Sidebar.
	local sidebar = create("Frame", {
		Size = UDim2.new(0, 156, 1, 0),
		BackgroundColor3 = SIDEBAR,
		BorderSizePixel = 0,
	}, window)
	corner(sidebar, 14)
	create("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.new(0, 14, 1, 0),
		BackgroundColor3 = SIDEBAR,
		BorderSizePixel = 0,
	}, sidebar)
	create("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.new(0, 1, 1, 0),
		BackgroundColor3 = BORDER,
		BorderSizePixel = 0,
	}, sidebar)

	local mark = create("Frame", {
		Position = UDim2.fromOffset(16, 16),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = TEXT,
		BorderSizePixel = 0,
	}, sidebar)
	corner(mark, 6)
	local markInner = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(10, 10),
		BackgroundColor3 = BACKGROUND,
		BorderSizePixel = 0,
	}, mark)
	corner(markInner, 3)
	label(sidebar, {
		Position = UDim2.fromOffset(46, 16),
		Size = UDim2.new(1, -52, 0, 22),
		Text = "SOLITUDE",
		TextSize = 11,
		Font = Enum.Font.GothamBold,
	})

	-- Pages.
	local pages = create("Frame", {
		Position = UDim2.fromOffset(170, 54),
		Size = UDim2.new(1, -184, 1, -68),
		BackgroundTransparency = 1,
	}, window)

	local crumb = label(window, {
		Position = UDim2.fromOffset(172, 14),
		Size = UDim2.new(1, -260, 0, 22),
		TextColor3 = DIM,
	})
	local statusPill, statusText, statusStroke = pill(window, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 15),
		Size = UDim2.fromOffset(62, 20),
	})

	local navButtons = {}
	local pageFrames = {}
	local function showPage(name)
		for key, frame in pairs(pageFrames) do
			frame.Visible = key == name
			local nav = navButtons[key]
			nav.button.BackgroundTransparency = key == name and 0 or 1
			nav.label.TextColor3 = key == name and TEXT or DIM
			nav.stroke.Transparency = key == name and 0 or 1
		end

		crumb.Text = "SOLITUDE  /  " .. name
	end

	local function navButton(order, name)
		local button = create("TextButton", {
			Position = UDim2.fromOffset(12, 58 + (order - 1) * 32),
			Size = UDim2.new(1, -24, 0, 26),
			BackgroundColor3 = Color3.fromRGB(26, 26, 30),
			BorderSizePixel = 0,
			Text = "",
			AutoButtonColor = false,
		}, sidebar)
		corner(button, 7)
		navButtons[name] = {
			button = button,
			stroke = create("UIStroke", { Color = Color3.fromRGB(46, 46, 52), Thickness = 1 }, button),
			label = label(button, {
				Position = UDim2.fromOffset(12, 0),
				Size = UDim2.new(1, -16, 1, 0),
				Text = name,
			}),
		}

		table.insert(connections, button.Activated:Connect(function()
			showPage(name)
		end))
	end

	navButton(1, "AUTO BLOCK")
	navButton(2, "SIDE DASH")
	navButton(3, "ACTIVITY")

	label(sidebar, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -80),
		Size = UDim2.new(1, -32, 0, 14),
		Text = "RIGHT SHIFT  HIDES",
		TextSize = 9,
		TextColor3 = DIM,
	})

	local footer = card(sidebar, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 12, 1, -12),
		Size = UDim2.new(1, -24, 0, 54),
		BackgroundColor3 = Color3.fromRGB(12, 26, 21),
	})
	footer.UIStroke.Color = Color3.fromRGB(24, 66, 50)
	local footerState = label(footer, {
		Position = UDim2.fromOffset(12, 10),
		Size = UDim2.new(1, -24, 0, 14),
		TextColor3 = GREEN,
		TextSize = 9,
	})
	local footerCount = label(footer, {
		Position = UDim2.fromOffset(12, 28),
		Size = UDim2.new(1, -24, 0, 14),
		TextColor3 = DIM,
		TextSize = 9,
	})

	-- Auto block page.
	local main = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, pages)
	pageFrames["AUTO BLOCK"] = main

	local statValues = {}
	for index, name in ipairs({ "IN RANGE", "BLOCKS", "SIDE M1", "LAST BLOCK" }) do
		local stat = card(main, {
			Position = UDim2.new((index - 1) / 4, (index - 1) * 2, 0, 0),
			Size = UDim2.new(1 / 4, -6, 0, 54),
		})
		label(stat, { Position = UDim2.fromOffset(12, 9), Size = UDim2.new(1, -24, 0, 12), Text = name, TextColor3 = DIM, TextSize = 9 })
		statValues[name] = label(stat, {
			Position = UDim2.fromOffset(12, 24),
			Size = UDim2.new(1, -24, 0, 20),
			Font = Enum.Font.GothamBold,
			TextSize = 14,
		})
	end

	local controls = card(main, { Position = UDim2.fromOffset(0, 64), Size = UDim2.new(0.6, -4, 1, -64) })
	label(controls, { Position = UDim2.fromOffset(12, 12), Size = UDim2.new(1, -24, 0, 12), Text = "AUTO BLOCK", TextColor3 = DIM, TextSize = 9 })
	toggleRow(controls, 34, "Block incoming moves", "enabled")
	toggleRow(controls, 64, "M1 after block", "m1AfterBlock")
	barRow(controls, 100, "DISTANCE", "blockDistance", DISTANCE_MIN, DISTANCE_MAX, 1, function(value)
		return value .. " studs"
	end)

	local holds = card(main, { Position = UDim2.new(0.6, 4, 0, 64), Size = UDim2.new(0.4, -4, 1, -64) })
	label(holds, { Position = UDim2.fromOffset(12, 12), Size = UDim2.new(1, -24, 0, 12), Text = "HOLD TIMES", TextColor3 = DIM, TextSize = 9 })
	for index, entry in ipairs({
		{ "SWING", SWING_HOLD, TEXT },
		{ "SHORT", SHORT_HOLD, GREEN },
		{ "HEAVY", LONG_HOLD, INDIGO },
	}) do
		local y = 34 + (index - 1) * 40
		label(holds, { Position = UDim2.fromOffset(12, y), Size = UDim2.new(0.5, 0, 0, 14), Text = entry[1], TextSize = 9 })
		label(holds, {
			Position = UDim2.fromOffset(12, y),
			Size = UDim2.new(1, -24, 0, 14),
			Text = string.format("%.2fs", entry[2]),
			TextXAlignment = Enum.TextXAlignment.Right,
			Font = Enum.Font.Gotham,
			TextSize = 11,
		})

		local bar = create("Frame", {
			Position = UDim2.fromOffset(12, y + 20),
			Size = UDim2.new(1, -24, 0, 3),
			BackgroundColor3 = TRACK,
			BorderSizePixel = 0,
		}, holds)
		corner(bar, 2)
		local fill = create("Frame", {
			Size = UDim2.new(entry[2] / LONG_HOLD, 0, 1, 0),
			BackgroundColor3 = entry[3],
			BorderSizePixel = 0,
		}, bar)
		corner(fill, 2)
	end

	-- Side dash page.
	local sidePage = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false }, pages)
	pageFrames["SIDE DASH"] = sidePage

	local sideCard = card(sidePage, { Size = UDim2.new(1, 0, 0, 74) })
	label(sideCard, { Position = UDim2.fromOffset(12, 12), Size = UDim2.new(1, -24, 0, 12), Text = "SIDE DASH M1", TextColor3 = DIM, TextSize = 9 })
	toggleRow(sideCard, 36, "M1 the moment a side dash starts", "sideM1")

	local function studs(value)
		return value .. " studs"
	end

	local function milliseconds(value)
		return value == 0 and "Instant" or value .. " ms"
	end

	---One zone: a switch, how far it reaches and how long it waits.
	local function zoneCard(position, title, note, modeKey, rangeKey, delayKey, rangeMin, rangeMax)
		local zone = card(sidePage, { Position = position, Size = UDim2.new(0.5, -4, 1, -82) })
		label(zone, { Position = UDim2.fromOffset(12, 12), Size = UDim2.new(1, -24, 0, 12), Text = title, TextColor3 = DIM, TextSize = 9 })
		toggleRow(zone, 34, "Enabled", modeKey)
		barRow(zone, 68, "RANGE", rangeKey, rangeMin, rangeMax, 1, studs)
		barRow(zone, 112, "DELAY", delayKey, 0, 300, 5, milliseconds)
		label(zone, { Position = UDim2.fromOffset(12, 160), Size = UDim2.new(1, -24, 0, 14), Text = note, TextColor3 = DIM, TextSize = 9 })
	end

	zoneCard(UDim2.fromOffset(0, 82), "CLOSE MODE", "DASHES RIGHT NEXT TO YOU", "closeMode", "closeRange", "closeDelay", 3, 30)
	zoneCard(UDim2.new(0.5, 4, 0, 82), "FAR MODE", "DASHES COMING FROM RANGE", "farMode", "farRange", "farDelay", 10, 80)

	-- Activity page.
	local activity = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false }, pages)
	pageFrames["ACTIVITY"] = activity
	local log = card(activity, { Size = UDim2.fromScale(1, 1) })
	local columns = { { "TIME", 14 }, { "ENEMY", 90 }, { "MOVE", 230 }, { "DETAIL", 306 } }
	for _, column in ipairs(columns) do
		label(log, { Position = UDim2.fromOffset(column[2], 12), Size = UDim2.fromOffset(90, 12), Text = column[1], TextColor3 = DIM, TextSize = 9 })
	end

	create("Frame", {
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = BORDER,
		BorderSizePixel = 0,
	}, log)

	local logRows = {}
	for index = 1, LOG_ROWS do
		local y = 40 + (index - 1) * 29
		local row = { y = y }
		row.time = label(log, { Position = UDim2.fromOffset(14, y), Size = UDim2.fromOffset(70, 20), TextColor3 = DIM })
		row.name = label(log, { Position = UDim2.fromOffset(90, y), Size = UDim2.fromOffset(130, 20), Font = Enum.Font.Gotham, TextSize = 11 })
		row.pill, row.kind, row.stroke = pill(log, { Position = UDim2.fromOffset(230, y + 1), Size = UDim2.fromOffset(52, 18) })
		row.held = label(log, { Position = UDim2.fromOffset(306, y), Size = UDim2.fromOffset(60, 20), TextColor3 = DIM })
		logRows[index] = row
	end

	local empty = label(log, {
		Position = UDim2.fromOffset(0, 120),
		Size = UDim2.new(1, 0, 0, 16),
		Text = "NO BLOCKS YET",
		TextColor3 = DIM,
		TextXAlignment = Enum.TextXAlignment.Center,
	})

	---Bring every number and tag up to date. Called a few times a second, and only while the menu is open.
	function Solitude.refresh()
		local armed = Settings.enabled or Settings.sideM1
		statusText.Text = armed and "ACTIVE" or "IDLE"
		statusText.TextColor3 = armed and GREEN or DIM
		statusStroke.Color = armed and GREEN or DIM
		footerState.Text = armed and "●  ARMED" or "○  STANDBY"
		footerState.TextColor3 = armed and GREEN or DIM
		footerCount.Text = Stats.blocks .. " BLOCKS THIS SESSION"

		statValues["IN RANGE"].Text = armed and tostring(Stats.inRange) or "-"
		statValues["BLOCKS"].Text = tostring(Stats.blocks)
		statValues["SIDE M1"].Text = tostring(Stats.sideM1)
		local since = Stats.lastAt and os.clock() - Stats.lastAt
		statValues["LAST BLOCK"].Text = since and (since < 100 and string.format("%.1fs", since) or "99s+") or "-"

		empty.Visible = #Stats.log == 0
		for index, row in ipairs(logRows) do
			local item = Stats.log[index]
			row.time.Visible, row.name.Visible, row.pill.Visible, row.held.Visible = item ~= nil, item ~= nil, item ~= nil, item ~= nil
			if item then
				row.time.Text = os.date("%H:%M:%S", item.at)
				row.name.Text = item.name
				row.kind.Text = item.kind
				row.kind.TextColor3 = KIND_COLORS[item.kind]
				row.stroke.Color = KIND_COLORS[item.kind]
				row.held.Text = item.hold and string.format("%.2fs", item.hold) or string.upper(item.zone or "")
			end
		end
	end

	showPage("AUTO BLOCK")
	Solitude.refresh()

	-- The top strip drags the window.
	local handle = create("TextButton", {
		Position = UDim2.fromOffset(156, 0),
		Size = UDim2.new(1, -230, 0, 46),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
	}, window)
	local dragStart, startPosition = nil, nil
	table.insert(connections, handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragStart, startPosition = input.Position, window.Position
		end
	end))
	table.insert(connections, userInputService.InputChanged:Connect(function(input)
		if dragStart and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			window.Position = UDim2.fromOffset(startPosition.X.Offset + delta.X, startPosition.Y.Offset + delta.Y)
		end
	end))
	table.insert(connections, userInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragStart = nil
		end
	end))

	table.insert(connections, userInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == MENU_KEY then
			window.Visible = not window.Visible
			Solitude.window = window
		end
	end))

	Solitude.window = window
	return screen
end

-- Lifecycle.

---Stop everything, let go of block and remove the menu.
function Solitude.detach()
	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end

	table.clear(connections)
	if Block.holding then
		Block.holding = false
		local communicate = getCommunicate()
		if communicate then
			communicate:FireServer({ Goal = "KeyRelease", Key = BLOCK_KEY })
		end
	end

	if Solitude.screen then
		Solitude.screen:Destroy()
		Solitude.screen = nil
	end

	table.clear(cooldowns)
	table.clear(pending)
	table.clear(sideAt)
	saveConfig()
	shared.Solitude = nil
end

---Start the script.
local function initialize()
	loadConfig()
	Solitude.screen = buildMenu()
	table.insert(connections, runService.Heartbeat:Connect(onHeartbeat))
end

---@param err string
local function onInitializeError(err)
	warn("Failed to initialize.")
	warn(err)
	warn(debug.traceback())
	Solitude.detach()
end

shared.Solitude = Solitude
xpcall(initialize, onInitializeError)
