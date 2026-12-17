if not game:GetService("RunService"):IsStudio() then
	return
end
local PlayToken = require(script.Parent:WaitForChild("PlayToken"))
local config = require(script.Parent:WaitForChild("PlayTokenConfig"))
local code
for _ = 1, 40 do
	code = script:GetAttribute("TestCaptureCode")
	if code then
		break
	end
	task.wait(0.25)
end
if not code then
	return
end
local relay = script:FindFirstChild("Request")
local capture, err = PlayToken.new({
	publishableKey = config.publishableKey,
	apiBaseUrl = config.apiBaseUrl,
	request = relay and function(request)
		return relay:Invoke(request)
	end,
})
if not capture then
	warn("[PlayToken] " .. tostring(err))
	return
end
local paired = capture:startTestCapture(code)
if not paired.ok then
	warn("[PlayToken] Test capture did not start: " .. tostring(paired.code))
	return
end
capture:track("session_start")
capture:flush()
shared.PlayToken = capture
print("[PlayToken] Test capture is on for this playtest. Its events show in Studio.")
