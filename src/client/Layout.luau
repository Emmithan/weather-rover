local Players = game:GetService("Players")

local Layout = {}

local DESIGN = Vector2.new(1280, 720) -- the screen size the panels were laid out for
local MIN_SCALE = 0.5 -- phones
local MAX_SCALE = 1.6 -- big monitors
local WATCH_EVERY = 0.25 -- how often the screen size is checked

local roots = {}
local scale = 1
local watching = false
local stacks = {}

local function viewport(): Vector2
	local camera = workspace.CurrentCamera
	if camera and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
		return camera.ViewportSize
	end
	return DESIGN
end

local function compute(): number
	local size = viewport()
	return math.clamp(math.min(size.X / DESIGN.X, size.Y / DESIGN.Y), MIN_SCALE, MAX_SCALE)
end

local function apply()
	scale = compute()
	for index = #roots, 1, -1 do
		local entry = roots[index]
		if entry.frame:IsDescendantOf(game) then
			entry.ui.Scale = scale
			entry.frame.Size = UDim2.fromScale(1 / scale, 1 / scale)
		else
			table.remove(roots, index)
		end
	end
end

-- Re-scales everything when the window changes size
local function watch()
	if watching then
		return
	end
	watching = true

	local last = viewport()
	task.spawn(function()
		while true do
			task.wait(WATCH_EVERY)
			local now = viewport()
			if now ~= last then
				last = now
				apply()
			end
		end
	end)
end

-- How much the interface is scaled right now
function Layout.scale(): number
	return scale
end

-- Gives a ScreenGui a scaled root frame, and returns it. Put everything in that frame instead of the ScreenGui.
-- (A UIScale directly on a ScreenGui would push everything off-center, so the frame is made 1/scale as big as the
-- screen and then scaled back up, which makes it fill the screen exactly.)
function Layout.root(gui: ScreenGui, displayOrder: number?): Frame
	watch()
	scale = compute()
	if displayOrder then
		gui.DisplayOrder = displayOrder
	end

	local frame = Instance.new("Frame")
	frame.Name = "Root"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1 / scale, 1 / scale)

	local ui = Instance.new("UIScale")
	ui.Scale = scale
	ui.Parent = frame

	frame.Parent = gui
	table.insert(roots, { frame = frame, ui = ui })
	return frame
end

-- A screen layer holding one self-arranging column
local function build(name: string, displayOrder: number, frameProps, listProps): Frame
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local root = Layout.root(gui, displayOrder)

	local frame = Instance.new("Frame")
	frame.Name = "Stack"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.AutomaticSize = Enum.AutomaticSize.Y
	for key, value in frameProps do
		frame[key] = value
	end
	frame.Parent = root

	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	for key, value in listProps do
		list[key] = value
	end
	list.Parent = frame
	return frame
end

-- Top center, just under the compass: the warning banner, the alert notices and the pop-up messages
function Layout.top(): Frame
	if not stacks.top then
		stacks.top = build("Layout_Top", 5, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 84),
			Size = UDim2.fromOffset(540, 0),
		}, {
			Padding = UDim.new(0, 6),
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
		})
	end
	return stacks.top
end

-- Down the left side: the hull, balloon, survey and tornado panels, and the Upgrades and Journal buttons
function Layout.side(): Frame
	if not stacks.side then
		stacks.side = build("Layout_Side", 3, {
			Position = UDim2.fromOffset(16, 12),
			Size = UDim2.fromOffset(300, 0),
		}, {
			Padding = UDim.new(0, 8),
			HorizontalAlignment = Enum.HorizontalAlignment.Left,
		})
	end
	return stacks.side
end

-- The middle of the screen, above everything else: result cards. Several at once line up instead of overlapping.
function Layout.modal(): Frame
	if not stacks.modal then
		stacks.modal = build("Layout_Modal", 30, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0.5, 60), -- a little low, so the banner and pop-ups above stay readable
			Size = UDim2.fromOffset(640, 0),
		}, {
			Padding = UDim.new(0, 10),
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
		})
	end
	return stacks.modal
end

-- Moves something into a stack. where is "top", "side" or "modal", and order sets where it goes in the list
-- (lowest first). Text pop-ups are wrapped to the stack's width, and take up no room while they're faded out.
function Layout.dock(element: GuiObject, order: number, where: string)
	local stack = if where == "side" then Layout.side() elseif where == "modal" then Layout.modal() else Layout.top()

	element.AnchorPoint = Vector2.zero
	element.Position = UDim2.new()
	element.LayoutOrder = order

	if element:IsA("TextLabel") then
		element.Size = UDim2.new(1, 0, 0, 0)
		element.AutomaticSize = Enum.AutomaticSize.Y
		element.TextWrapped = true
		element.TextXAlignment = Enum.TextXAlignment.Center

		local function sync()
			element.Visible = element.TextTransparency < 0.98
		end
		element:GetPropertyChangedSignal("TextTransparency"):Connect(sync)
		sync()
	end

	element.Parent = stack
end

return Layout