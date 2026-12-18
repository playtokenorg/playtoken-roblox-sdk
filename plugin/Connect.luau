local Connect = {}
Connect.__index = Connect

function Connect.start(api, project, request)
	local status, body = request(api .. "/v1/editor/connect", nil, { editor = "roblox", project = project })
	if status ~= 201 then
		return nil, status
	end
	return setmetatable({
		api = api,
		request = request,
		token = body.pollToken,
		code = body.code,
		url = body.verificationUrl,
		interval = body.intervalSeconds or 2,
	}, Connect)
end

function Connect:poll()
	local status, body = self.request(self.api .. "/v1/editor/connect/poll", self.token)
	if status == 200 then
		return "approved", body
	elseif status == 401 or status == 403 then
		return "failed", status
	end
	return "waiting"
end

function Connect:firstEvent()
	local status, body = self.request(self.api .. "/v1/editor/connect/status", self.token)
	if status == 200 and body.connected then
		return body.events[1]
	end
	return nil, status == 401
end

return Connect
