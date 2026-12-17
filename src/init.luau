local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local Capture = require(script.Capture)

local PlayToken = {}

function PlayToken.new(options)
	if not RunService:IsServer() or not RunService:IsStudio() then
		return nil, "studio_only"
	end
	return Capture.new(options, {
		request = if type(options) == "table" and type(options.request) == "function"
			then options.request
			else function(request)
				return HttpService:RequestAsync(request)
			end,
		encode = function(value)
			return HttpService:JSONEncode(value)
		end,
		decode = function(value)
			return HttpService:JSONDecode(value)
		end,
		guid = function()
			return HttpService:GenerateGUID(false)
		end,
		timestamp = function()
			local now = DateTime.now()
			return now.UnixTimestampMillis, now:ToIsoDate()
		end,
		defer = task.defer,
		delay = task.delay,
		wait = task.wait,
		cancel = task.cancel,
	})
end

return table.freeze(PlayToken)
