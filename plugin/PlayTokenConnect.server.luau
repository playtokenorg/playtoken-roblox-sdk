local ChangeHistoryService = game:GetService("ChangeHistoryService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Connect = require(script.Connect)
local install = require(script.Install)

local CAPTURE_SETTING = "PlayTokenTestCapture"
local LINK_SETTING = "PlayTokenLink"
local EVENT_SETTING = "PlayTokenFirstEvent"
local DEFAULT_API = "https://api.playtoken.io"

if RunService:IsRunning() and RunService:IsServer() then
	local code = plugin:GetSetting(CAPTURE_SETTING)
	local starter = ServerScriptService:FindFirstChild("PlayTokenAutoStart")
	if RunService:IsServer() and code and starter then
		plugin:SetSetting(CAPTURE_SETTING, false)
		local api = (ServerScriptService:GetAttribute("PlayTokenApiUrl") or DEFAULT_API):gsub("/$", "")
		local allowed = api .. "/v1/sdk/capture/"
		local relay = Instance.new("BindableFunction")
		relay.Name = "Request"
		relay.OnInvoke = function(request)
			assert(
				type(request) == "table" and type(request.Url) == "string" and request.Url:sub(1, #allowed) == allowed,
				"PlayToken relays only its own capture requests"
			)
			return HttpService:RequestAsync(request)
		end
		relay.Parent = starter
		starter:SetAttribute("TestCaptureCode", code)
	end
	return
end

local function request(url, token, body)
	local ok, response = pcall(HttpService.RequestAsync, HttpService, {
		Url = url,
		Method = "POST",
		Headers = {
			["Content-Type"] = if body then "application/json" else nil,
			Authorization = if token then "Bearer " .. token else nil,
		},
		Body = if body then HttpService:JSONEncode(body) else nil,
	})
	if not ok then
		return 0, {}
	end
	local decoded, value = pcall(HttpService.JSONDecode, HttpService, response.Body)
	return response.StatusCode, if decoded and type(value) == "table" then value else {}
end

local theme = settings().Studio.Theme
local function color(name)
	return theme:GetColor(Enum.StudioStyleGuideColor[name])
end

local widget = plugin:CreateDockWidgetPluginGui(
	"PlayToken",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Left, true, false, 320, 520, 260, 360)
)
widget.Title = "PlayToken"
local toolbar = plugin:CreateToolbar("PlayToken")
local toggle = toolbar:CreateButton("PlayTokenConnect", "Connect this game to PlayToken", "", "Connect PlayToken")
toggle.ClickableWhenViewportHidden = true
toggle.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)

local root = Instance.new("Frame")
root.Size = UDim2.fromScale(1, 1)
root.BackgroundColor3 = color("MainBackground")
root.BorderSizePixel = 0
root.Parent = widget
local padding = Instance.new("UIPadding")
padding.PaddingTop = UDim.new(0, 16)
padding.PaddingLeft = UDim.new(0, 16)
padding.PaddingRight = UDim.new(0, 16)
padding.Parent = root
local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 12)
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = root

local function text(class, order, size, font)
	local item = Instance.new(class)
	item.LayoutOrder = order
	item.Size = UDim2.new(1, 0, 0, 0)
	item.AutomaticSize = Enum.AutomaticSize.Y
	item.BackgroundTransparency = 1
	item.TextWrapped = true
	item.TextXAlignment = Enum.TextXAlignment.Left
	item.Font = font
	item.TextSize = size
	item.TextColor3 = color("MainText")
	item.Parent = root
	return item
end

local title = text("TextLabel", 1, 20, Enum.Font.GothamBold)
local codeLabel = text("TextLabel", 2, 34, Enum.Font.GothamBold)
codeLabel.AutomaticSize = Enum.AutomaticSize.None
codeLabel.Size = UDim2.new(1, 0, 0, 40)
codeLabel.TextScaled = true
local codeFit = Instance.new("UITextSizeConstraint")
codeFit.MaxTextSize = 34
codeFit.Parent = codeLabel
local body = text("TextLabel", 3, 15, Enum.Font.Gotham)
local link = text("TextBox", 4, 14, Enum.Font.Code)
link.ClearTextOnFocus = false
link.TextEditable = false
link.BackgroundTransparency = 0
link.BackgroundColor3 = color("InputFieldBackground")
local button = Instance.new("TextButton")
button.LayoutOrder = 5
button.Size = UDim2.new(1, 0, 0, 40)
button.BackgroundColor3 = color("DialogMainButton")
button.TextColor3 = color("DialogMainButtonText")
button.Font = Enum.Font.GothamBold
button.TextSize = 16
button.Parent = root
Instance.new("UICorner").Parent = button

local state = "idle"
local session
local studioUrl = ""

local function show(next, detail)
	state = next
	codeLabel.Visible = next == "waiting"
	link.Visible = next == "waiting" or next == "connected"
	button.Visible = not RunService:IsRunning()
		and (next == "idle" or next == "waiting" or next == "ready" or next == "error")
	if next == "idle" then
		title.Text = "PlayToken"
		body.Text = "Connect this game to PlayToken. You approve it in your browser, no code or keys to copy."
		button.Text = "Connect PlayToken"
	elseif next == "waiting" then
		title.Text = "Approve in your browser"
		codeLabel.Text = session.code
		body.Text = "Open this page in your browser, sign in, check that it shows the same code, then click Approve."
		link.Text = session.url
		button.Text = "Cancel"
	elseif next == "linked" then
		title.Text = "✓ Linked to " .. detail
		body.Text = "Press Play to send a test event. Nothing PlayToken shows up in your game.\n\nWaiting for the first event…"
	elseif next == "connected" then
		title.Text = "✓ Connected"
		body.Text = "Your game sent its first test event: "
			.. detail
			.. ".\n\nSetup is done. Continue in Studio to add quests and rewards:"
		link.Text = studioUrl
	elseif next == "ready" then
		title.Text = "PlayToken: " .. detail
		body.Text = "This game is connected. Its test key is in ServerScriptService.PlayTokenConfig."
		button.Text = "Connect again"
	else
		title.Text = "PlayToken"
		body.Text = detail
		button.Text = "Try again"
	end
end

local function watch(name, interval, check)
	show("linked", name)
	while state == "linked" do
		task.wait(interval)
		local first, expired = check()
		if expired and state == "linked" then
			plugin:SetSetting(LINK_SETTING, false)
			show("error", "The test pass expired before your game sent an event. Click Try again.")
		elseif first and state == "linked" then
			show("connected", first)
			if not RunService:IsRunning() then
				plugin:SetSetting(EVENT_SETTING, first)
				plugin:SetSetting(LINK_SETTING, false)
			end
		end
	end
end

local function approved(grant)
	local recording = ChangeHistoryService:TryBeginRecording("Connect PlayToken")
	local installed, problem = pcall(install, game, script, grant, session.api)
	if recording then
		ChangeHistoryService:FinishRecording(
			recording,
			if installed then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel
		)
	end
	if not installed then
		show("error", "Could not add PlayToken to this place: " .. tostring(problem))
		return
	end
	plugin:SetSetting(CAPTURE_SETTING, grant.captureCode)
	studioUrl = (session.url:match("^(.-)/studio/") or session.url) .. "/studio/" .. grant.gameId .. "/overview"
	plugin:SetSetting(EVENT_SETTING, false)
	plugin:SetSetting(LINK_SETTING, { game = grant.game, interval = session.interval, studioUrl = studioUrl })
	watch(grant.game, session.interval, function()
		return session:firstEvent()
	end)
end

button.Activated:Connect(function()
	if state == "waiting" then
		show("idle")
		return
	end
	local api = ServerScriptService:GetAttribute("PlayTokenApiUrl") or DEFAULT_API
	local started, status = Connect.start(api, (game.Name:gsub("%.rbxlx?$", "")), request)
	if not started then
		show("error", "Could not reach PlayToken (" .. tostring(status) .. "). Check your internet connection and try again.")
		return
	end
	session = started
	show("waiting")
	while state == "waiting" and session == started do
		task.wait(session.interval)
		local result, grant = session:poll()
		if state ~= "waiting" or session ~= started then
			return
		elseif result == "approved" then
			approved(grant)
		elseif result == "failed" then
			show("error", "The request was declined or expired. Click Try again.")
		end
	end
end)

local config = ServerScriptService:FindFirstChild("PlayTokenConfig")
local ok, existing = pcall(function()
	return config and config.Source:match('game = "(.-)"')
end)
local link = plugin:GetSetting(LINK_SETTING)
if RunService:IsRunning() and type(link) == "table" then
	studioUrl = link.studioUrl
	watch(link.game, link.interval, function()
		local first = plugin:GetSetting(EVENT_SETTING)
		return if type(first) == "string" then first else nil
	end)
elseif ok and existing then
	show("ready", existing)
else
	show("idle")
end
