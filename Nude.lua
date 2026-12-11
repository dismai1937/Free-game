local Players = game:GetService("Players")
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
local savedStandPos = nil -- Vector3 chỗ đứng nhân vật đã ghi

local function getCamera()
	if workspace.CurrentCamera then
		camera = workspace.CurrentCamera
	end
	return camera
end

local function getCharacterRoot()
	local char = player.Character
	if not char then return nil, nil end
	local hrp = char:FindFirstChild("HumanoidRootPart") or char:FindFirstChildWhichIsA("BasePart")
	return char, hrp
end

local function getCurrentStandPos()
	local _, hrp = getCharacterRoot()
	if hrp then
		return hrp.Position
	end
	return nil
end

local function teleportCharacterToPos(pos)
	if not pos then return false end
	local char, hrp = getCharacterRoot()
	if not char or not hrp then return false end

	local targetCFrame = CFrame.new(pos.X, pos.Y + 3, pos.Z)
	pcall(function()
		if char.PrimaryPart then
			char:PivotTo(targetCFrame)
		else
			hrp.CFrame = targetCFrame
		end
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero
	end)
	return true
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

local function formatStandLabel(pos)
	if not pos then
		return "Chỗ đứng: Chưa ghi"
	end
	return string.format("Chỗ đứng: %.1f, %.1f, %.1f", pos.X, pos.Y, pos.Z)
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

local function serializeVector3(vec)
	if not vec then return nil end
	return { vec.X, vec.Y, vec.Z }
end

local function deserializeVector3(arr)
	if type(arr) == "table" and #arr == 3 then
		return Vector3.new(arr[1], arr[2], arr[3])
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

local function buildPosFromInput(rawText)
	local nums = parseNumbersFromInput(rawText)
	if #nums < 3 then
		return nil
	end
	return Vector3.new(nums[1], nums[2], nums[3])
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
		savedStandPos = serializeVector3(savedStandPos)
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

	savedStandPos = deserializeVector3(decoded.savedStandPos)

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
frame.Size = UDim2.new(0, 316, 0, 378)
frame.Position = UDim2.new(0, 15, 0.16, 0)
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
title.Text = "Camera Cố Định + Tele"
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

local standLabel = Instance.new("TextLabel")
standLabel.Size = UDim2.new(1, -16, 0, 22)
standLabel.Position = UDim2.new(0, 8, 0, 58)
standLabel.BackgroundColor3 = Color3.fromRGB(28, 36, 46)
standLabel.TextColor3 = Color3.fromRGB(155, 225, 190)
standLabel.Font = Enum.Font.Code
standLabel.TextSize = 11
standLabel.TextTruncate = Enum.TextTruncate.AtEnd
standLabel.TextXAlignment = Enum.TextXAlignment.Left
standLabel.Text = formatStandLabel(savedStandPos)
standLabel.Parent = frame

local inputBox = Instance.new("TextBox")
inputBox.Size = UDim2.new(1, -16, 0, 26)
inputBox.Position = UDim2.new(0, 8, 0, 84)
inputBox.BackgroundColor3 = Color3.fromRGB(34, 38, 50)
inputBox.TextColor3 = Color3.new(1, 1, 1)
inputBox.PlaceholderColor3 = Color3.fromRGB(145, 155, 175)
inputBox.Font = Enum.Font.Code
inputBox.TextSize = 11
inputBox.ClearTextOnFocus = false
inputBox.PlaceholderText = "Tọa độ X, Y, Z [, Yaw, Pitch] hoặc chỗ đứng"
inputBox.Text = savedStandPos and string.format("%.1f, %.1f, %.1f", savedStandPos.X, savedStandPos.Y, savedStandPos.Z) or ""
inputBox.Parent = frame

local recordStandBtn = Instance.new("TextButton")
recordStandBtn.Size = UDim2.new(0.5, -10, 0, 26)
recordStandBtn.Position = UDim2.new(0, 8, 0, 114)
recordStandBtn.BackgroundColor3 = Color3.fromRGB(45, 135, 95)
recordStandBtn.TextColor3 = Color3.new(1, 1, 1)
recordStandBtn.Font = Enum.Font.GothamBold
recordStandBtn.TextSize = 11
recordStandBtn.Text = "Ghi Chỗ Đứng"
recordStandBtn.Parent = frame

local teleStandBtn = Instance.new("TextButton")
teleStandBtn.Size = UDim2.new(0.5, -10, 0, 26)
teleStandBtn.Position = UDim2.new(0.5, 2, 0, 114)
teleStandBtn.BackgroundColor3 = Color3.fromRGB(125, 70, 185)
teleStandBtn.TextColor3 = Color3.new(1, 1, 1)
teleStandBtn.Font = Enum.Font.GothamBold
teleStandBtn.TextSize = 11
teleStandBtn.Text = "Tele"
teleStandBtn.Parent = frame

local applyInputBtn = Instance.new("TextButton")
applyInputBtn.Size = UDim2.new(0.5, -10, 0, 26)
applyInputBtn.Position = UDim2.new(0, 8, 0, 144)
applyInputBtn.BackgroundColor3 = Color3.fromRGB(70, 115, 185)
applyInputBtn.TextColor3 = Color3.new(1, 1, 1)
applyInputBtn.Font = Enum.Font.GothamBold
applyInputBtn.TextSize = 11
applyInputBtn.Text = "Áp Dụng Góc"
applyInputBtn.Parent = frame

local saveInputBtn = Instance.new("TextButton")
saveInputBtn.Size = UDim2.new(0.5, -10, 0, 26)
saveInputBtn.Position = UDim2.new(0.5, 2, 0, 144)
saveInputBtn.BackgroundColor3 = Color3.fromRGB(52, 115, 135)
saveInputBtn.TextColor3 = Color3.new(1, 1, 1)
saveInputBtn.Font = Enum.Font.GothamBold
saveInputBtn.TextSize = 11
saveInputBtn.Text = "+ Lưu Góc Nhập"
saveInputBtn.Parent = frame

local lockBtn = Instance.new("TextButton")
lockBtn.Size = UDim2.new(0.5, -10, 0, 26)
lockBtn.Position = UDim2.new(0, 8, 0, 174)
lockBtn.BackgroundColor3 = Color3.fromRGB(55, 65, 85)
lockBtn.TextColor3 = Color3.new(1, 1, 1)
lockBtn.Font = Enum.Font.GothamBold
lockBtn.TextSize = 11
lockBtn.Text = "Cố Định: TẮT"
lockBtn.Parent = frame

local saveCurrentBtn = Instance.new("TextButton")
saveCurrentBtn.Size = UDim2.new(0.5, -10, 0, 26)
saveCurrentBtn.Position = UDim2.new(0.5, 2, 0, 174)
saveCurrentBtn.BackgroundColor3 = Color3.fromRGB(45, 110, 145)
saveCurrentBtn.TextColor3 = Color3.new(1, 1, 1)
saveCurrentBtn.Font = Enum.Font.GothamBold
saveCurrentBtn.TextSize = 11
saveCurrentBtn.Text = "+ Lưu Cam Này"
saveCurrentBtn.Parent = frame

local prevBtn = Instance.new("TextButton")
prevBtn.Size = UDim2.new(0.33, -8, 0, 24)
prevBtn.Position = UDim2.new(0, 8, 0, 204)
prevBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
prevBtn.TextColor3 = Color3.new(1, 1, 1)
prevBtn.Font = Enum.Font.GothamBold
prevBtn.TextSize = 11
prevBtn.Text = "< Trước"
prevBtn.Parent = frame

local nextBtn = Instance.new("TextButton")
nextBtn.Size = UDim2.new(0.34, -6, 0, 24)
nextBtn.Position = UDim2.new(0.33, 2, 0, 204)
nextBtn.BackgroundColor3 = Color3.fromRGB(45, 85, 145)
nextBtn.TextColor3 = Color3.new(1, 1, 1)
nextBtn.Font = Enum.Font.GothamBold
nextBtn.TextSize = 11
nextBtn.Text = "Sau >"
nextBtn.Parent = frame

local clearAllBtn = Instance.new("TextButton")
clearAllBtn.Size = UDim2.new(0.33, -8, 0, 24)
clearAllBtn.Position = UDim2.new(0.67, 2, 0, 204)
clearAllBtn.BackgroundColor3 = Color3.fromRGB(165, 50, 55)
clearAllBtn.TextColor3 = Color3.new(1, 1, 1)
clearAllBtn.Font = Enum.Font.GothamBold
clearAllBtn.TextSize = 11
clearAllBtn.Text = "Xóa Hết"
clearAllBtn.Parent = frame

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -16, 1, -240)
scroll.Position = UDim2.new(0, 8, 0, 232)
scroll.BackgroundColor3 = Color3.fromRGB(26, 29, 38)
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.Parent = frame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 5)
layout.Parent = scroll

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

local function rebuildAngleList()
	for _, child in ipairs(scroll:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end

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
			rebuildAngleList()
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
			rebuildAngleList()
		end)
	end

	scroll.CanvasSize = UDim2.new(0, 0, 0, #savedAngles * 37)
	title.Text = string.format("Camera Cố Định (%d góc)", #savedAngles)
end

recordStandBtn.MouseButton1Click:Connect(function()
	local pos = getCurrentStandPos()
	if pos then
		savedStandPos = pos
		standLabel.Text = formatStandLabel(pos)
		inputBox.Text = string.format("%.1f, %.1f, %.1f", pos.X, pos.Y, pos.Z)
		saveCameraData()
	else
		standLabel.Text = "Chỗ đứng: Không tìm thấy nhân vật"
	end
end)

teleStandBtn.MouseButton1Click:Connect(function()
	local targetPos = buildPosFromInput(inputBox.Text) or savedStandPos
	if targetPos then
		savedStandPos = targetPos
		standLabel.Text = formatStandLabel(targetPos)
		teleportCharacterToPos(targetPos)
		saveCameraData()
	else
		standLabel.Text = "Chỗ đứng: Hãy ghi chỗ đứng hoặc nhập X, Y, Z"
	end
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
		rebuildAngleList()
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
	rebuildAngleList()
end)

prevBtn.MouseButton1Click:Connect(function()
	switchToAngle(currentIndex - 1)
	rebuildAngleList()
end)

nextBtn.MouseButton1Click:Connect(function()
	switchToAngle(currentIndex + 1)
	rebuildAngleList()
end)

clearAllBtn.MouseButton1Click:Connect(function()
	savedAngles = {}
	currentIndex = 0
	releaseLock()
	updateLockButtonUI()
	saveCameraData()
	rebuildAngleList()
end)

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
rebuildAngleList()
applyMenuBreakerState(isMenuOff)
