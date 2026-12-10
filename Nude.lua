local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local SAVE_FILE = "unit_spot_only_" .. tostring(game.PlaceId) .. ".json"
local MEM_KEY = "__UnitSpotOnlySave_" .. tostring(game.PlaceId)

local savedSpots = {} -- { { name = "Chỗ 1", pos = Vector3 } }
local currentIdx = 0
local activeSpotPos = nil
local isSnappingUnit = false
local isMenuOff = false

local function getCharacterModel()
	return player.Character
end

-- Tìm model/part preview hoặc vùng đặt của tháp đang hiện trên sân
local function findUnitPreview()
	local char = getCharacterModel()
	local bestObj = nil
	local bestScore = 0

	for _, obj in ipairs(Workspace:GetDescendants()) do
		if obj ~= char and (obj:IsA("Model") or obj:IsA("BasePart")) then
			local low = string.lower(obj.Name)
			local score = 0

			if obj:GetAttribute("IsPreview") == true or obj:GetAttribute("Preview") == true then
				score += 10
			end
			if string.find(low, "preview", 1, true) or string.find(low, "ghost", 1, true) then
				score += 8
			end
			if string.find(low, "placement", 1, true) or string.find(low, "place", 1, true) then
				score += 6
			end
			if string.find(low, "range", 1, true) or string.find(low, "tower", 1, true) or string.find(low, "unit", 1, true) then
				score += 2
			end

			-- Bỏ qua chính nhân vật hoặc phụ kiện nhân vật
			if char and obj:IsDescendantOf(char) then
				score = 0
			end

			if score > bestScore then
				if obj:IsA("Model") then
					local piv = obj:GetPivot()
					if piv.Position.Magnitude > 0.01 then
						bestScore = score
						bestObj = obj
					end
				elseif obj:IsA("BasePart") then
					if obj.Position.Magnitude > 0.01 then
						bestScore = score
						bestObj = obj
					end
				end
			end
		end
	end

	return bestObj
end

local function getPreviewPos(obj)
	if not obj then return nil end
	if obj:IsA("Model") then
		return obj:GetPivot().Position
	elseif obj:IsA("BasePart") then
		return obj.Position
	end
	return nil
end

local function moveUnitPreviewToPos(targetPos)
	if not targetPos then return false, "Chưa có tọa độ" end
	local obj = findUnitPreview()
	if not obj then
		return false, "Chưa thấy preview tháp"
	end

	local ok = pcall(function()
		if obj:IsA("Model") then
			local rot = obj:GetPivot().Rotation
			obj:PivotTo(CFrame.new(targetPos) * rot)
		elseif obj:IsA("BasePart") then
			local rot = obj.CFrame.Rotation
			obj.CFrame = CFrame.new(targetPos) * rot
		end
	end)

	if ok then
		return true, "Đưa " .. obj.Name .. " tới chỗ"
	end
	return false, "Không di chuyển được preview"
end

local function serializeVec3(v)
	if not v then return nil end
	return { v.X, v.Y, v.Z }
end

local function deserializeVec3(t)
	if type(t) == "table" and #t == 3 then
		return Vector3.new(t[1], t[2], t[3])
	end
	return nil
end

local function parseVec3(raw)
	if type(raw) ~= "string" then return nil end
	local nums = {}
	for s in string.gmatch(raw, "[-+]?%d+%.?%d*") do
		local n = tonumber(s)
		if n then table.insert(nums, n) end
	end
	if #nums >= 3 then
		return Vector3.new(nums[1], nums[2], nums[3])
	end
	return nil
end

local function saveData()
	local arr = {}
	for i, item in ipairs(savedSpots) do
		if item and item.pos then
			table.insert(arr, {
				name = tostring(item.name or ("Chỗ " .. tostring(i))),
				pos = serializeVec3(item.pos)
			})
		end
	end

	local payload = {
		spots = arr,
		currentIdx = currentIdx,
		activeSpotPos = serializeVec3(activeSpotPos),
		isSnappingUnit = isSnappingUnit,
		isMenuOff = isMenuOff
	}

	if type(getgenv) == "function" then
		pcall(function() getgenv()[MEM_KEY] = payload end)
	end
	if type(writefile) == "function" then
		pcall(writefile, SAVE_FILE, HttpService:JSONEncode(payload))
	end
end

local function loadData()
	local decoded = nil
	if type(isfile) == "function" and type(readfile) == "function" then
		local okEx, ex = pcall(isfile, SAVE_FILE)
		if okEx and ex then
			local okR, raw = pcall(readfile, SAVE_FILE)
			if okR and raw and raw ~= "" then
				local okJ, j = pcall(HttpService.JSONDecode, HttpService, raw)
				if okJ and type(j) == "table" then decoded = j end
			end
		end
	end
	if not decoded and type(getgenv) == "function" then
		pcall(function()
			local m = getgenv()[MEM_KEY]
			if type(m) == "table" then decoded = m end
		end)
	end
	if type(decoded) ~= "table" then return end

	if type(decoded.isMenuOff) == "boolean" then isMenuOff = decoded.isMenuOff end
	if type(decoded.isSnappingUnit) == "boolean" then isSnappingUnit = decoded.isSnappingUnit end
	activeSpotPos = deserializeVec3(decoded.activeSpotPos)

	savedSpots = {}
	if type(decoded.spots) == "table" then
		for i, item in ipairs(decoded.spots) do
			local v = deserializeVec3(item.pos)
			if v then
				table.insert(savedSpots, {
					name = tostring(item.name or ("Chỗ " .. tostring(i))),
					pos = v
				})
			end
		end
	end

	if #savedSpots > 0 then
		currentIdx = math.clamp(tonumber(decoded.currentIdx) or 1, 1, #savedSpots)
	else
		currentIdx = 0
	end
end

loadData()

local pg = player:WaitForChild("PlayerGui")
if pg:FindFirstChild("UnitSpotOnlyGui") then
	pg.UnitSpotOnlyGui:Destroy()
end

local sg = Instance.new("ScreenGui")
sg.Name = "UnitSpotOnlyGui"
sg.ResetOnSpawn = false
sg.Parent = pg

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 304, 0, 326)
frame.Position = UDim2.new(0, 15, 0.22, 0)
frame.BackgroundColor3 = Color3.fromRGB(22, 25, 34)
frame.BorderSizePixel = 0
frame.Active = true
frame.Draggable = true
frame.Parent = sg

local breakerSwitch = Instance.new("TextButton")
breakerSwitch.Size = UDim2.new(0, 56, 0, 24)
breakerSwitch.Position = frame.Position
breakerSwitch.BackgroundColor3 = Color3.fromRGB(185, 52, 58)
breakerSwitch.TextColor3 = Color3.new(1, 1, 1)
breakerSwitch.Font = Enum.Font.GothamBold
breakerSwitch.TextSize = 10
breakerSwitch.Text = "⚡ OFF"
breakerSwitch.Visible = false
breakerSwitch.Active = true
breakerSwitch.Draggable = true
breakerSwitch.Parent = sg

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -66, 0, 22)
title.Position = UDim2.new(0, 8, 0, 6)
title.BackgroundTransparency = 1
title.TextColor3 = Color3.fromRGB(130, 215, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 12
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "Kéo Đơn Vị Tới Chỗ (Tự Bấm Đặt)"
title.Parent = frame

local offBtn = Instance.new("TextButton")
offBtn.Size = UDim2.new(0, 50, 0, 22)
offBtn.Position = UDim2.new(1, -58, 0, 6)
offBtn.BackgroundColor3 = Color3.fromRGB(185, 52, 58)
offBtn.TextColor3 = Color3.new(1, 1, 1)
offBtn.Font = Enum.Font.GothamBold
offBtn.TextSize = 10
offBtn.Text = "⚡ TẮT"
offBtn.Parent = frame

local statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -16, 0, 26)
statusLabel.Position = UDim2.new(0, 8, 0, 32)
statusLabel.BackgroundColor3 = Color3.fromRGB(32, 37, 49)
statusLabel.TextColor3 = Color3.fromRGB(235, 245, 255)
statusLabel.Font = Enum.Font.Code
statusLabel.TextSize = 11
statusLabel.TextTruncate = Enum.TextTruncate.AtEnd
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.Text = activeSpotPos
	and string.format(" Chỗ: %.1f, %.1f, %.1f", activeSpotPos.X, activeSpotPos.Y, activeSpotPos.Z)
	or " Chưa ghi chỗ đặt"
statusLabel.Parent = frame

local coordBox = Instance.new("TextBox")
coordBox.Size = UDim2.new(1, -16, 0, 26)
coordBox.Position = UDim2.new(0, 8, 0, 64)
coordBox.BackgroundColor3 = Color3.fromRGB(36, 41, 55)
coordBox.TextColor3 = Color3.new(1, 1, 1)
coordBox.PlaceholderColor3 = Color3.fromRGB(145, 155, 175)
coordBox.Font = Enum.Font.Code
coordBox.TextSize = 11
coordBox.ClearTextOnFocus = false
coordBox.PlaceholderText = "X, Y, Z (hoặc bấm Ghi Chỗ Đặt)"
coordBox.Text = activeSpotPos and string.format("%.1f, %.1f, %.1f", activeSpotPos.X, activeSpotPos.Y, activeSpotPos.Z) or ""
coordBox.Parent = frame

local recordBtn = Instance.new("TextButton")
recordBtn.Size = UDim2.new(0.5, -10, 0, 28)
recordBtn.Position = UDim2.new(0, 8, 0, 96)
recordBtn.BackgroundColor3 = Color3.fromRGB(45, 135, 95)
recordBtn.TextColor3 = Color3.new(1, 1, 1)
recordBtn.Font = Enum.Font.GothamBold
recordBtn.TextSize = 11
recordBtn.Text = "Ghi Chỗ Đặt"
recordBtn.Parent = frame

local moveBtn = Instance.new("TextButton")
moveBtn.Size = UDim2.new(0.5, -10, 0, 28)
moveBtn.Position = UDim2.new(0.5, 2, 0, 96)
moveBtn.BackgroundColor3 = Color3.fromRGB(65, 120, 195)
moveBtn.TextColor3 = Color3.new(1, 1, 1)
moveBtn.Font = Enum.Font.GothamBold
moveBtn.TextSize = 11
moveBtn.Text = "Đưa Đơn Vị Tới"
moveBtn.Parent = frame

local snapBtn = Instance.new("TextButton")
snapBtn.Size = UDim2.new(0.5, -10, 0, 26)
snapBtn.Position = UDim2.new(0, 8, 0, 130)
snapBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
snapBtn.TextColor3 = Color3.new(1, 1, 1)
snapBtn.Font = Enum.Font.GothamBold
snapBtn.TextSize = 11
snapBtn.Text = "Giữ Chỗ Đặt: TẮT"
snapBtn.Parent = frame

local prevBtn = Instance.new("TextButton")
prevBtn.Size = UDim2.new(0.25, -6, 0, 26)
prevBtn.Position = UDim2.new(0.5, 2, 0, 130)
prevBtn.BackgroundColor3 = Color3.fromRGB(48, 88, 148)
prevBtn.TextColor3 = Color3.new(1, 1, 1)
prevBtn.Font = Enum.Font.GothamBold
prevBtn.TextSize = 11
prevBtn.Text = "<"
prevBtn.Parent = frame

local nextBtn = Instance.new("TextButton")
nextBtn.Size = UDim2.new(0.25, -6, 0, 26)
nextBtn.Position = UDim2.new(0.75, 0, 0, 130)
nextBtn.BackgroundColor3 = Color3.fromRGB(48, 88, 148)
nextBtn.TextColor3 = Color3.new(1, 1, 1)
nextBtn.Font = Enum.Font.GothamBold
nextBtn.TextSize = 11
nextBtn.Text = ">"
nextBtn.Parent = frame

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -16, 1, -166)
scroll.Position = UDim2.new(0, 8, 0, 162)
scroll.BackgroundColor3 = Color3.fromRGB(27, 31, 41)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.Parent = scroll

local function applyBreaker(off)
	isMenuOff = off
	if isMenuOff then
		breakerSwitch.Position = frame.Position
		frame.Visible = false
		breakerSwitch.Visible = true
	else
		frame.Position = breakerSwitch.Position
		breakerSwitch.Visible = false
		frame.Visible = true
	end
	saveData()
end

offBtn.MouseButton1Click:Connect(function() applyBreaker(true) end)
breakerSwitch.MouseButton1Click:Connect(function() applyBreaker(false) end)

local function updateSnapUI()
	snapBtn.Text = isSnappingUnit and "Giữ Chỗ Đặt: BẬT" or "Giữ Chỗ Đặt: TẮT"
	snapBtn.BackgroundColor3 = isSnappingUnit and Color3.fromRGB(205, 120, 30) or Color3.fromRGB(55, 65, 85)
end

local rebuildList

local function selectSpot(idx)
	if #savedSpots == 0 then return end
	if idx < 1 then idx = #savedSpots elseif idx > #savedSpots then idx = 1 end
	currentIdx = idx
	local item = savedSpots[currentIdx]
	if item and item.pos then
		activeSpotPos = item.pos
		coordBox.Text = string.format("%.1f, %.1f, %.1f", item.pos.X, item.pos.Y, item.pos.Z)
		local _, msg = moveUnitPreviewToPos(activeSpotPos)
		statusLabel.Text = string.format(" %s (%s)", msg, item.name)
		saveData()
		rebuildList()
	end
end

rebuildList = function()
	for _, c in ipairs(scroll:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end

	for i, item in ipairs(savedSpots) do
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, -6, 0, 30)
		row.BackgroundColor3 = (i == currentIdx) and Color3.fromRGB(46, 65, 92) or Color3.fromRGB(39, 44, 58)
		row.BorderSizePixel = 0
		row.Parent = scroll

		local goBtn = Instance.new("TextButton")
		goBtn.Size = UDim2.new(0.78, -2, 1, 0)
		goBtn.Position = UDim2.new(0, 0, 0, 0)
		goBtn.BackgroundTransparency = 1
		goBtn.TextColor3 = Color3.new(1, 1, 1)
		goBtn.Font = Enum.Font.GothamBold
		goBtn.TextSize = 11
		goBtn.TextXAlignment = Enum.TextXAlignment.Left
		goBtn.TextTruncate = Enum.TextTruncate.AtEnd
		goBtn.Text = string.format(" %s (%.0f, %.0f, %.0f)", item.name, item.pos.X, item.pos.Y, item.pos.Z)
		goBtn.Parent = row

		local delBtn = Instance.new("TextButton")
		delBtn.Size = UDim2.new(0.22, -2, 1, 0)
		delBtn.Position = UDim2.new(0.78, 2, 0, 0)
		delBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 58)
		delBtn.TextColor3 = Color3.new(1, 1, 1)
		delBtn.Font = Enum.Font.GothamBold
		delBtn.TextSize = 11
		delBtn.Text = "Xóa"
		delBtn.Parent = row

		goBtn.MouseButton1Click:Connect(function()
			selectSpot(i)
		end)

		delBtn.MouseButton1Click:Connect(function()
			table.remove(savedSpots, i)
			if #savedSpots == 0 then
				currentIdx = 0
				isSnappingUnit = false
				updateSnapUI()
			elseif currentIdx > #savedSpots then
				currentIdx = #savedSpots
			end
			saveData()
			rebuildList()
		end)
	end

	scroll.CanvasSize = UDim2.new(0, 0, 0, #savedSpots * 35)
end

recordBtn.MouseButton1Click:Connect(function()
	local previewObj = findUnitPreview()
	local pos = getPreviewPos(previewObj)
	if pos then
		activeSpotPos = pos
		table.insert(savedSpots, {
			name = "Chỗ " .. tostring(#savedSpots + 1),
			pos = pos
		})
		currentIdx = #savedSpots
		coordBox.Text = string.format("%.1f, %.1f, %.1f", pos.X, pos.Y, pos.Z)
		statusLabel.Text = string.format(" Lưu (%s): %.1f, %.1f, %.1f", previewObj.Name, pos.X, pos.Y, pos.Z)
		saveData()
		rebuildList()
	else
		statusLabel.Text = " Hãy mở preview tháp rồi bấm Ghi Chỗ Đặt"
	end
end)

moveBtn.MouseButton1Click:Connect(function()
	local target = parseVec3(coordBox.Text) or activeSpotPos
	if target then
		activeSpotPos = target
		local _, msg = moveUnitPreviewToPos(target)
		statusLabel.Text = string.format(" %s: %.1f, %.1f, %.1f", msg, target.X, target.Y, target.Z)
		saveData()
	else
		statusLabel.Text = " Ghi chỗ đặt hoặc nhập X, Y, Z trước"
	end
end)

snapBtn.MouseButton1Click:Connect(function()
	local target = parseVec3(coordBox.Text) or activeSpotPos
	if not isSnappingUnit then
		if target then
			activeSpotPos = target
			isSnappingUnit = true
			moveUnitPreviewToPos(target)
		else
			statusLabel.Text = " Chưa có tọa độ để Giữ Chỗ Đặt"
			return
		end
	else
		isSnappingUnit = false
	end
	updateSnapUI()
	saveData()
end)

prevBtn.MouseButton1Click:Connect(function() selectSpot(currentIdx - 1) end)
nextBtn.MouseButton1Click:Connect(function() selectSpot(currentIdx + 1) end)

RunService.RenderStepped:Connect(function()
	if isSnappingUnit and activeSpotPos then
		moveUnitPreviewToPos(activeSpotPos)
	end
end)

updateSnapUI()
rebuildList()
applyBreaker(isMenuOff)
