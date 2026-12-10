local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local SAVE_FILE = "fixed_angle_cam_" .. tostring(game.PlaceId) .. ".json"
local MEM_KEY = "__FixedAngleCamSave_" .. tostring(game.PlaceId)

local savedAngles = {} -- { { name = "Góc 1", cf = CFrame } }
local currentIndex = 0
local isLocked = false
local lockedCFrame = nil
local isMenuOff = false

local unitPresets = {}
local groupStepState = {} -- [unitName] = { nextIdx = 1 }
local isRecordingUnits = false
local isScriptFiring = false

local IGNORED_KEYWORDS = {
	"preview", "ghost", "hover", "look", "rotate", "tilt",
	"head", "neck", "sync", "mouse", "cursor", "aim", "move"
}

local function safeCClosure(fn)
	if type(newcclosure) == "function" then
		local ok, wrapped = pcall(newcclosure, fn)
		if ok and type(wrapped) == "function" then
			return wrapped
		end
	end
	return fn
end

local function isCallerFromScript()
	if type(checkcaller) == "function" then
		local ok, res = pcall(checkcaller)
		if ok then
			return res
		end
	end
	return false
end

local function containsAny(str, list)
	local low = string.lower(tostring(str or ""))
	for _, kw in ipairs(list) do
		if string.find(low, string.lower(kw), 1, true) then
			return true
		end
	end
	return false
end

local function getInstancePath(inst)
	local parts = {}
	local cur = inst
	while cur and cur ~= game do
		table.insert(parts, 1, cur.Name)
		cur = cur.Parent
	end
	return parts
end

local function resolveInstancePath(parts)
	if type(parts) ~= "table" or #parts == 0 then return nil end
	local cur = game
	for _, name in ipairs(parts) do
		cur = cur:FindFirstChild(name)
		if not cur then return nil end
	end
	return cur
end

local function serializeArgs(args)
	local out = {}
	local detectedName = "Unit"
	for i, v in ipairs(args) do
		local t = typeof(v)
		if t == "string" then
			out[i] = { type = "string", val = v }
			if #v > 2 and v ~= "Place" and v ~= "PlaceUnit" and v ~= "Spawn" and v ~= "Deploy" then
				detectedName = v
			end
		elseif t == "number" then
			out[i] = { type = "number", val = v }
		elseif t == "boolean" then
			out[i] = { type = "boolean", val = v }
		elseif t == "CFrame" then
			out[i] = { type = "CFrame", val = { v:GetComponents() } }
		elseif t == "Vector3" then
			out[i] = { type = "Vector3", val = { v.X, v.Y, v.Z } }
		else
			out[i] = { type = "nil", val = nil }
		end
	end
	return out, detectedName
end

local function deserializeArgs(serialized)
	local out = {}
	for i, item in ipairs(serialized or {}) do
		if item.type == "string" or item.type == "number" or item.type == "boolean" then
			out[i] = item.val
		elseif item.type == "CFrame" and type(item.val) == "table" and #item.val == 12 then
			out[i] = CFrame.new(unpack(item.val))
		elseif item.type == "Vector3" and type(item.val) == "table" and #item.val == 3 then
			out[i] = Vector3.new(item.val[1], item.val[2], item.val[3])
		else
			out[i] = nil
		end
	end
	return out
end

local function isDuplicateUnitPreset(unitName, x, z)
	for _, item in ipairs(unitPresets) do
		if item.unitName == unitName and item.x and item.z then
			if math.abs(item.x - x) < 3 and math.abs(item.z - z) < 3 then
				return true
			end
		end
	end
	return false
end

local function isSpotOccupied(x, z)
	if not (x and z) then return false end
	local targetVec = Vector2.new(x, z)
	local char = player.Character

	local searchRoots = {}
	for _, name in ipairs({ "Units", "Towers", "PlacedUnits", "Entities", "Troops" }) do
		local folder = Workspace:FindFirstChild(name)
		if folder then
			table.insert(searchRoots, folder)
		end
	end
	if #searchRoots == 0 then
		searchRoots = { Workspace }
	end

	for _, root in ipairs(searchRoots) do
		for _, obj in ipairs(root:GetChildren()) do
			if obj:IsA("Model") and obj ~= char and not Players:GetPlayerFromCharacter(obj) then
				local lowName = string.lower(obj.Name)
				if not string.find(lowName, "preview", 1, true) and not string.find(lowName, "ghost", 1, true) then
					local pivot = obj:GetPivot().Position
					local dist2D = (Vector2.new(pivot.X, pivot.Z) - targetVec).Magnitude
					if dist2D <= 2.8 then
						return true
					end
				end
			end
		end
	end

	return false
end

local function sendPresetRemote(entry)
	local remote = resolveInstancePath(entry.remotePath)
	if not remote then
		for _, obj in ipairs(game:GetDescendants()) do
			if obj.Name == entry.remoteName and (obj:IsA("RemoteEvent") or obj:IsA("RemoteFunction")) then
				remote = obj
				break
			end
		end
	end
	if not remote then return false end

	local args = deserializeArgs(entry.argsData)
	isScriptFiring = true
	local ok = pcall(function()
		if remote:IsA("RemoteEvent") then
			remote:FireServer(unpack(args))
		elseif remote:IsA("RemoteFunction") then
			task.spawn(function()
				remote:InvokeServer(unpack(args))
			end)
		end
	end)
	task.defer(function() isScriptFiring = false end)
	return ok
end

local function getGroupStep(unitName, total)
	if total <= 0 then return 1 end
	if not groupStepState[unitName] then
		groupStepState[unitName] = { nextIdx = 1 }
	end
	if groupStepState[unitName].nextIdx < 1 or groupStepState[unitName].nextIdx > total then
		groupStepState[unitName].nextIdx = 1
	end
	return groupStepState[unitName].nextIdx
end

local function formatGroupCounterText(unitName, nextIdx, total)
	local remaining = total - (nextIdx - 1)
	if remaining <= 0 or remaining > total then
		remaining = total
	end
	return string.format(" %s (%d)", unitName, remaining)
end

local function placeOneStepInGroup(group, btnTextTarget)
	local total = #group.items
	if total <= 0 then return end

	local idx = getGroupStep(group.unitName, total)
	local entry = group.items[idx]

	if entry then
		if not isSpotOccupied(entry.x, entry.z) then
			sendPresetRemote(entry)
		end
	end

	local afterIdx = idx + 1
	if afterIdx > total then
		afterIdx = 1
	end
	groupStepState[group.unitName].nextIdx = afterIdx

	if btnTextTarget then
		btnTextTarget.Text = formatGroupCounterText(group.unitName, afterIdx, total)
	end
end

local function getCamera()
	if workspace.CurrentCamera then
		camera = workspace.CurrentCamera
	end
	return camera
end

local function formatCFrameCoords(cf)
	local pos = cf.Position
	local _, yaw, pitch = cf:ToEulerAnglesYXZ()
	local yawDeg = math.deg(yaw)
	local pitchDeg = math.deg(pitch)
	return string.format(
		"Cam: %.1f, %.1f, %.1f | Y %.1f°, P %.1f°",
		pos.X, pos.Y, pos.Z, yawDeg, pitchDeg
	)
end

local function serializeCFrame(cf)
	if not cf then return nil end
	return { cf:GetComponents() }
end

local function deserializeCFrame(comp)
	if type(comp) == "table" and #comp == 12 then
		return CFrame.new(unpack(comp))
	end
	return nil
end

local function parseNumbersFromInput(rawText)
	if type(rawText) ~= "string" then return {} end
	local nums = {}
	for numStr in string.gmatch(rawText, "[-+]?%d+%.?%d*") do
		local val = tonumber(numStr)
		if val then
			table.insert(nums, val)
		end
	end
	return nums
end

local function buildCFrameFromInput(rawText)
	local nums = parseNumbersFromInput(rawText)
	if #nums < 3 then
		return nil
	end

	local x, y, z = nums[1], nums[2], nums[3]
	local yawDeg = nums[4] or 0
	local pitchDeg = nums[5] or 0

	local basePos = CFrame.new(x, y, z)
	local rot = CFrame.fromEulerAnglesYXZ(math.rad(pitchDeg), math.rad(yawDeg), 0)
	return basePos * rot
end

local function applyCFrame(cf)
	local cam = getCamera()
	if not cam or not cf then return end
	cam.CameraType = Enum.CameraType.Scriptable
	cam.CFrame = cf
	lockedCFrame = cf
end

local function releaseLock()
	isLocked = false
	local cam = getCamera()
	if cam then
		cam.CameraType = Enum.CameraType.Custom
	end
end

local function saveCameraData()
	local serializedAngles = {}
	for i, item in ipairs(savedAngles) do
		if item and item.cf then
			table.insert(serializedAngles, {
				name = tostring(item.name or ("Góc " .. tostring(i))),
				cf = serializeCFrame(item.cf)
			})
		end
	end

	local payload = {
		angles = serializedAngles,
		currentIndex = currentIndex,
		isLocked = isLocked,
		lockedCFrame = lockedCFrame and serializeCFrame(lockedCFrame) or nil,
		isMenuOff = isMenuOff,
		unitPresets = unitPresets
	}

	if type(getgenv) == "function" then
		pcall(function()
			getgenv()[MEM_KEY] = payload
		end)
	end

	if type(writefile) == "function" then
		pcall(writefile, SAVE_FILE, HttpService:JSONEncode(payload))
	end
end

local function loadCameraData()
	local decoded = nil

	if type(isfile) == "function" and type(readfile) == "function" then
		local okExists, exists = pcall(isfile, SAVE_FILE)
		if okExists and exists then
			local okRead, raw = pcall(readfile, SAVE_FILE)
			if okRead and raw and raw ~= "" then
				local okJson, jsonData = pcall(HttpService.JSONDecode, HttpService, raw)
				if okJson and type(jsonData) == "table" then
					decoded = jsonData
				end
			end
		end
	end

	if not decoded and type(getgenv) == "function" then
		pcall(function()
			local memData = getgenv()[MEM_KEY]
			if type(memData) == "table" then
				decoded = memData
			end
		end)
	end

	if type(decoded) ~= "table" then return end

	if type(decoded.isMenuOff) == "boolean" then
		isMenuOff = decoded.isMenuOff
	end

	if type(decoded.unitPresets) == "table" then
		unitPresets = decoded.unitPresets
	end

	savedAngles = {}
	if type(decoded.angles) == "table" then
		for i, rawItem in ipairs(decoded.angles) do
			local cf = deserializeCFrame(rawItem.cf)
			if cf then
				table.insert(savedAngles, {
					name = tostring(rawItem.name or ("Góc " .. tostring(i))),
					cf = cf
				})
			end
		end
	end

	if #savedAngles > 0 then
		currentIndex = math.clamp(tonumber(decoded.currentIndex) or 1, 1, #savedAngles)
	else
		currentIndex = 0
	end

	local savedLockCF = deserializeCFrame(decoded.lockedCFrame)
	if decoded.isLocked == true then
		local targetCF = savedLockCF or (currentIndex > 0 and savedAngles[currentIndex] and savedAngles[currentIndex].cf)
		if targetCF then
			isLocked = true
			lockedCFrame = targetCF
		end
	end
end

loadCameraData()

-- Tạo giao diện
local pg = player:WaitForChild("PlayerGui")
if pg:FindFirstChild("FixedAngleCamGui") then
	pg.FixedAngleCamGui:Destroy()
end

local sg = Instance.new("ScreenGui")
sg.Name = "FixedAngleCamGui"
sg.ResetOnSpawn = false
sg.Parent = pg

local frame = Instance.new("Frame")
frame.Size = UDim2.new(0, 326, 0, 392)
frame.Position = UDim2.new(0, 15, 0.14, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 23, 30)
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
title.Text = "Camera + Ghi Đơn Vị Nhóm"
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

local coordLabel = Instance.new("TextLabel")
coordLabel.Size = UDim2.new(1, -16, 0, 24)
coordLabel.Position = UDim2.new(0, 8, 0, 30)
coordLabel.BackgroundColor3 = Color3.fromRGB(30, 34, 44)
coordLabel.TextColor3 = Color3.fromRGB(235, 245, 255)
coordLabel.Font = Enum.Font.Code
coordLabel.TextSize = 11
coordLabel.TextTruncate = Enum.TextTruncate.AtEnd
coordLabel.TextXAlignment = Enum.TextXAlignment.Left
coordLabel.Text = "Cam: 0.0, 0.0, 0.0 | Y 0.0°, P 0.0°"
coordLabel.Parent = frame

local inputBox = Instance.new("TextBox")
inputBox.Size = UDim2.new(1, -16, 0, 26)
inputBox.Position = UDim2.new(0, 8, 0, 58)
inputBox.BackgroundColor3 = Color3.fromRGB(34, 38, 50)
inputBox.TextColor3 = Color3.new(1, 1, 1)
inputBox.PlaceholderColor3 = Color3.fromRGB(145, 155, 175)
inputBox.Font = Enum.Font.Code
inputBox.TextSize = 11
inputBox.ClearTextOnFocus = false
inputBox.PlaceholderText = "Tọa độ X, Y, Z [, Yaw, Pitch]"
inputBox.Text = ""
inputBox.Parent = frame

local applyInputBtn = Instance.new("TextButton")
applyInputBtn.Size = UDim2.new(0.5, -10, 0, 26)
applyInputBtn.Position = UDim2.new(0, 8, 0, 88)
applyInputBtn.BackgroundColor3 = Color3.fromRGB(70, 115, 185)
applyInputBtn.TextColor3 = Color3.new(1, 1, 1)
applyInputBtn.Font = Enum.Font.GothamBold
applyInputBtn.TextSize = 11
applyInputBtn.Text = "Áp Dụng Góc"
applyInputBtn.Parent = frame

local saveInputBtn = Instance.new("TextButton")
saveInputBtn.Size = UDim2.new(0.5, -10, 0, 26)
saveInputBtn.Position = UDim2.new(0.5, 2, 0, 88)
saveInputBtn.BackgroundColor3 = Color3.fromRGB(52, 115, 135)
saveInputBtn.TextColor3 = Color3.new(1, 1, 1)
saveInputBtn.Font = Enum.Font.GothamBold
saveInputBtn.TextSize = 11
saveInputBtn.Text = "+ Lưu Góc Nhập"
saveInputBtn.Parent = frame

local lockBtn = Instance.new("TextButton")
lockBtn.Size = UDim2.new(0.5, -10, 0, 26)
lockBtn.Position = UDim2.new(0, 8, 0, 118)
lockBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
lockBtn.TextColor3 = Color3.new(1, 1, 1)
lockBtn.Font = Enum.Font.GothamBold
lockBtn.TextSize = 11
lockBtn.Text = "Cố Định: TẮT"
lockBtn.Parent = frame

local saveCurrentBtn = Instance.new("TextButton")
saveCurrentBtn.Size = UDim2.new(0.5, -10, 0, 26)
saveCurrentBtn.Position = UDim2.new(0.5, 2, 0, 118)
saveCurrentBtn.BackgroundColor3 = Color3.fromRGB(45, 110, 145)
saveCurrentBtn.TextColor3 = Color3.new(1, 1, 1)
saveCurrentBtn.Font = Enum.Font.GothamBold
saveCurrentBtn.TextSize = 11
saveCurrentBtn.Text = "+ Lưu Cam Này"
saveCurrentBtn.Parent = frame

local recUnitBtn = Instance.new("TextButton")
recUnitBtn.Size = UDim2.new(0.58, -10, 0, 26)
recUnitBtn.Position = UDim2.new(0, 8, 0, 148)
recUnitBtn.BackgroundColor3 = Color3.fromRGB(50, 55, 68)
recUnitBtn.TextColor3 = Color3.new(1, 1, 1)
recUnitBtn.Font = Enum.Font.GothamBold
recUnitBtn.TextSize = 11
recUnitBtn.Text = "Ghi Đơn Vị: TẮT"
recUnitBtn.Parent = frame

local clearUnitsBtn = Instance.new("TextButton")
clearUnitsBtn.Size = UDim2.new(0.42, -10, 0, 26)
clearUnitsBtn.Position = UDim2.new(0.58, 2, 0, 148)
clearUnitsBtn.BackgroundColor3 = Color3.fromRGB(155, 50, 50)
clearUnitsBtn.TextColor3 = Color3.new(1, 1, 1)
clearUnitsBtn.Font = Enum.Font.GothamBold
clearUnitsBtn.TextSize = 11
clearUnitsBtn.Text = "Xóa Đơn Vị"
clearUnitsBtn.Parent = frame

local prevBtn = Instance.new("TextButton")
prevBtn.Size = UDim2.new(0.33, -8, 0, 24)
prevBtn.Position = UDim2.new(0, 8, 0, 178)
prevBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
prevBtn.TextColor3 = Color3.new(1, 1, 1)
prevBtn.Font = Enum.Font.GothamBold
prevBtn.TextSize = 11
prevBtn.Text = "< Trước"
prevBtn.Parent = frame

local nextBtn = Instance.new("TextButton")
nextBtn.Size = UDim2.new(0.34, -6, 0, 24)
nextBtn.Position = UDim2.new(0.33, 2, 0, 178)
nextBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
nextBtn.TextColor3 = Color3.new(1, 1, 1)
nextBtn.Font = Enum.Font.GothamBold
nextBtn.TextSize = 11
nextBtn.Text = "Sau >"
nextBtn.Parent = frame

local clearAllBtn = Instance.new("TextButton")
clearAllBtn.Size = UDim2.new(0.33, -8, 0, 24)
clearAllBtn.Position = UDim2.new(0.67, 2, 0, 178)
clearAllBtn.BackgroundColor3 = Color3.fromRGB(165, 50, 55)
clearAllBtn.TextColor3 = Color3.new(1, 1, 1)
clearAllBtn.Font = Enum.Font.GothamBold
clearAllBtn.TextSize = 11
clearAllBtn.Text = "Xóa Hết"
clearAllBtn.Parent = frame

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -16, 1, -214)
scroll.Position = UDim2.new(0, 8, 0, 206)
scroll.BackgroundColor3 = Color3.fromRGB(26, 29, 38)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.Parent = scroll

local function getGroupedUnits()
	local groups = {}
	local indexByName = {}
	for _, entry in ipairs(unitPresets) do
		local name = tostring(entry.unitName or "Unit")
		local posIdx = indexByName[name]
		if not posIdx then
			table.insert(groups, { unitName = name, items = { entry } })
			indexByName[name] = #groups
			getGroupStep(name, 1)
		else
			table.insert(groups[posIdx].items, entry)
		end
	end
	for _, g in ipairs(groups) do
		getGroupStep(g.unitName, #g.items)
	end
	return groups
end

local function removeGroupByName(unitName)
	local kept = {}
	for _, entry in ipairs(unitPresets) do
		if tostring(entry.unitName or "Unit") ~= unitName then
			table.insert(kept, entry)
		end
	end
	unitPresets = kept
	groupStepState[unitName] = nil
	saveCameraData()
end

local function applyMenuBreakerState(off)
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
	saveCameraData()
end

offBtn.MouseButton1Click:Connect(function()
	applyMenuBreakerState(true)
end)

breakerSwitch.MouseButton1Click:Connect(function()
	applyMenuBreakerState(false)
end)

local function updateLockButtonUI()
	lockBtn.Text = isLocked and "Cố Định: BẬT" or "Cố Định: TẮT"
	lockBtn.BackgroundColor3 = isLocked and Color3.fromRGB(205, 115, 30) or Color3.fromRGB(55, 65, 85)
end

local function switchToAngle(idx)
	if #savedAngles == 0 then return end
	if idx < 1 then
		idx = #savedAngles
	elseif idx > #savedAngles then
		idx = 1
	end
	currentIndex = idx
	local item = savedAngles[currentIndex]
	if item and item.cf then
		isLocked = true
		applyCFrame(item.cf)
		updateLockButtonUI()
		saveCameraData()
	end
end

local rebuildAllList

local function buildSectionHeader(textStr, bgColor)
	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, -6, 0, 20)
	lbl.BackgroundColor3 = bgColor
	lbl.TextColor3 = Color3.new(1, 1, 1)
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 10
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Text = "  " .. textStr
	lbl.Parent = scroll
	return 25
end

rebuildAllList = function()
	for _, child in ipairs(scroll:GetChildren()) do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end

	local totalHeight = 0
	local groups = getGroupedUnits()

	if #groups > 0 then
		totalHeight += buildSectionHeader(string.format("NHÓM ĐƠN VỊ (%d nhóm | %d ô)", #groups, #unitPresets), Color3.fromRGB(48, 66, 92))
		for _, group in ipairs(groups) do
			local gName = group.unitName
			local count = #group.items
			local curNextIdx = getGroupStep(gName, count)

			local row = Instance.new("Frame")
			row.Size = UDim2.new(1, -6, 0, 32)
			row.BackgroundColor3 = Color3.fromRGB(40, 44, 56)
			row.BorderSizePixel = 0
			row.Parent = scroll

			local placeBtn = Instance.new("TextButton")
			placeBtn.Size = UDim2.new(0.84, -2, 1, 0)
			placeBtn.Position = UDim2.new(0, 0, 0, 0)
			placeBtn.BackgroundColor3 = Color3.fromRGB(46, 130, 95)
			placeBtn.TextColor3 = Color3.new(1, 1, 1)
			placeBtn.Font = Enum.Font.GothamBold
			placeBtn.TextSize = 11
			placeBtn.TextTruncate = Enum.TextTruncate.AtEnd
			placeBtn.Text = formatGroupCounterText(gName, curNextIdx, count)
			placeBtn.Parent = row

			local delBtn = Instance.new("TextButton")
			delBtn.Size = UDim2.new(0.16, -2, 1, 0)
			delBtn.Position = UDim2.new(0.84, 2, 0, 0)
			delBtn.BackgroundColor3 = Color3.fromRGB(160, 58, 58)
			delBtn.TextColor3 = Color3.new(1, 1, 1)
			delBtn.Font = Enum.Font.GothamBold
			delBtn.TextSize = 11
			delBtn.Text = "X"
			delBtn.Parent = row

			placeBtn.MouseButton1Click:Connect(function()
				task.spawn(function()
					placeOneStepInGroup(group, placeBtn)
				end)
			end)

			delBtn.MouseButton1Click:Connect(function()
				groupStepState[gName] = nil
				removeGroupByName(gName)
				rebuildAllList()
			end)

			totalHeight += 37
		end
	end

	if #savedAngles > 0 then
		totalHeight += buildSectionHeader(string.format("GÓC CAMERA (%d góc)", #savedAngles), Color3.fromRGB(45, 58, 78))
		for i, item in ipairs(savedAngles) do
			local row = Instance.new("Frame")
			row.Size = UDim2.new(1, -6, 0, 32)
			row.BackgroundColor3 = (i == currentIndex) and Color3.fromRGB(45, 62, 88) or Color3.fromRGB(38, 42, 54)
			row.BorderSizePixel = 0
			row.Parent = scroll

			local selectBtn = Instance.new("TextButton")
			selectBtn.Size = UDim2.new(0.78, -2, 1, 0)
			selectBtn.Position = UDim2.new(0, 0, 0, 0)
			selectBtn.BackgroundTransparency = 1
			selectBtn.TextColor3 = Color3.new(1, 1, 1)
			selectBtn.Font = Enum.Font.GothamBold
			selectBtn.TextSize = 11
			selectBtn.TextXAlignment = Enum.TextXAlignment.Left
			selectBtn.TextTruncate = Enum.TextTruncate.AtEnd
			local p = item.cf.Position
			selectBtn.Text = string.format(" %s (%.0f, %.0f, %.0f)", item.name, p.X, p.Y, p.Z)
			selectBtn.Parent = row

			local delBtn = Instance.new("TextButton")
			delBtn.Size = UDim2.new(0.22, -2, 1, 0)
			delBtn.Position = UDim2.new(0.78, 2, 0, 0)
			delBtn.BackgroundColor3 = Color3.fromRGB(165, 52, 58)
			delBtn.TextColor3 = Color3.new(1, 1, 1)
			delBtn.Font = Enum.Font.GothamBold
			delBtn.TextSize = 11
			delBtn.Text = "Xóa"
			delBtn.Parent = row

			selectBtn.MouseButton1Click:Connect(function()
				switchToAngle(i)
				rebuildAllList()
			end)

			delBtn.MouseButton1Click:Connect(function()
				table.remove(savedAngles, i)
				if #savedAngles == 0 then
					currentIndex = 0
					releaseLock()
					updateLockButtonUI()
				else
					if currentIndex > #savedAngles then
						currentIndex = #savedAngles
					elseif currentIndex == i then
						currentIndex = math.clamp(i, 1, #savedAngles)
						if isLocked then
							applyCFrame(savedAngles[currentIndex].cf)
						end
					end
				end
				saveCameraData()
				rebuildAllList()
			end)

			totalHeight += 37
		end
	end

	scroll.CanvasSize = UDim2.new(0, 0, 0, totalHeight)
	title.Text = string.format("Cam (%d) | Nhóm (%d)", #savedAngles, #groups)
end

recUnitBtn.MouseButton1Click:Connect(function()
	isRecordingUnits = not isRecordingUnits
	recUnitBtn.Text = isRecordingUnits and "Ghi Đơn Vị: BẬT" or "Ghi Đơn Vị: TẮT"
	recUnitBtn.BackgroundColor3 = isRecordingUnits and Color3.fromRGB(205, 120, 30) or Color3.fromRGB(50, 55, 68)
end)

clearUnitsBtn.MouseButton1Click:Connect(function()
	unitPresets = {}
	groupStepState = {}
	saveCameraData()
	rebuildAllList()
end)

applyInputBtn.MouseButton1Click:Connect(function()
	local cf = buildCFrameFromInput(inputBox.Text)
	if cf then
		isLocked = true
		applyCFrame(cf)
		updateLockButtonUI()
		saveCameraData()
	else
		coordLabel.Text = "Nhập tối thiểu 3 số: X, Y, Z [, Yaw, Pitch]"
	end
end)

saveInputBtn.MouseButton1Click:Connect(function()
	local cf = buildCFrameFromInput(inputBox.Text)
	if cf then
		table.insert(savedAngles, {
			name = "Góc " .. tostring(#savedAngles + 1),
			cf = cf
		})
		currentIndex = #savedAngles
		isLocked = true
		applyCFrame(cf)
		updateLockButtonUI()
		saveCameraData()
		rebuildAllList()
	else
		coordLabel.Text = "Nhập tối thiểu 3 số: X, Y, Z [, Yaw, Pitch]"
	end
end)

lockBtn.MouseButton1Click:Connect(function()
	local cam = getCamera()
	if not cam then return end
	if not isLocked then
		isLocked = true
		lockedCFrame = cam.CFrame
		cam.CameraType = Enum.CameraType.Scriptable
	else
		releaseLock()
	end
	updateLockButtonUI()
	saveCameraData()
end)

saveCurrentBtn.MouseButton1Click:Connect(function()
	local cam = getCamera()
	if not cam then return end
	local cfToSave = (isLocked and lockedCFrame) or cam.CFrame
	table.insert(savedAngles, {
		name = "Góc " .. tostring(#savedAngles + 1),
		cf = cfToSave
	})
	currentIndex = #savedAngles
	saveCameraData()
	rebuildAllList()
end)

prevBtn.MouseButton1Click:Connect(function()
	switchToAngle(currentIndex - 1)
	rebuildAllList()
end)

nextBtn.MouseButton1Click:Connect(function()
	switchToAngle(currentIndex + 1)
	rebuildAllList()
end)

clearAllBtn.MouseButton1Click:Connect(function()
	savedAngles = {}
	currentIndex = 0
	releaseLock()
	updateLockButtonUI()
	saveCameraData()
	rebuildAllList()
end)

if type(hookmetamethod) == "function" and type(getnamecallmethod) == "function" then
	pcall(function()
		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", safeCClosure(function(self, ...)
			local method = getnamecallmethod()
			local args = { ... }

			if isRecordingUnits and not isScriptFiring and not isCallerFromScript() and (method == "FireServer" or method == "InvokeServer") then
				if not containsAny(self.Name, IGNORED_KEYWORDS) then
					local posX, posZ = nil, nil
					for _, v in ipairs(args) do
						if typeof(v) == "CFrame" then
							posX, posZ = math.floor(v.X), math.floor(v.Z)
							break
						elseif typeof(v) == "Vector3" then
							posX, posZ = math.floor(v.X), math.floor(v.Z)
							break
						end
					end

					if posX and posZ then
						local serialized, unitName = serializeArgs(args)
						if not isDuplicateUnitPreset(unitName, posX, posZ) then
							table.insert(unitPresets, {
								unitName = unitName,
								remoteName = self.Name,
								remotePath = getInstancePath(self),
								x = posX,
								z = posZ,
								posLabel = string.format("%d, %d", posX, posZ),
								argsData = serialized
							})
							saveCameraData()
							task.defer(rebuildAllList)
						end
					end
				end
			end

			return oldNamecall(self, ...)
		end))
	end)
end

if isLocked and lockedCFrame then
	task.defer(function()
		applyCFrame(lockedCFrame)
	end)
end

RunService.RenderStepped:Connect(function()
	local cam = getCamera()
	if not cam then return end
	if isLocked and lockedCFrame then
		if cam.CameraType ~= Enum.CameraType.Scriptable then
			cam.CameraType = Enum.CameraType.Scriptable
		end
		cam.CFrame = lockedCFrame
	end
	coordLabel.Text = formatCFrameCoords(cam.CFrame)
end)

updateLockButtonUI()
rebuildAllList()
applyMenuBreakerState(isMenuOff)
