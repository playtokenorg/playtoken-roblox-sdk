local VERSION = "0.3.1"
local DEFAULT_API = "https://api.playtoken.io"
local MAX_BATCH = 50
local MAX_QUEUE = 500
local MAX_NAME_LENGTH = 100
local MAX_PROPERTIES_BYTES = 8192
local MAX_PROPERTY_DEPTH = 32
local REQUEST_TIMEOUT = 30
local MAX_RESPONSE_BYTES = 524288
local RETRY_CAP = 30
local MAX_ATTEMPTS = 8
local FLUSH_AT = 20
local FLUSH_INTERVAL = 10

local Capture = {}
Capture.__index = Capture

local function result(value)
	return { ok = true, value = value }
end

local function failure(code, status)
	return { ok = false, code = code, status = status or 0 }
end

local function retryable(status)
	return status == 0 or status == 408 or status == 429 or status >= 500
end

local function jsonValue(value, depth)
	if depth > MAX_PROPERTY_DEPTH then
		return false
	end
	local kind = type(value)
	if kind == "number" then
		return value == value and math.abs(value) < math.huge
	end
	if kind ~= "table" then
		return kind == "boolean" or kind == "string"
	end
	local length = #value
	local entries = 0
	for key, item in pairs(value) do
		if length > 0 then
			if type(key) ~= "number" or key < 1 or key > length or key % 1 ~= 0 then
				return false
			end
		elseif type(key) ~= "string" then
			return false
		end
		if not jsonValue(item, depth + 1) then
			return false
		end
		entries += 1
	end
	return length == 0 or entries == length
end

function Capture.new(options, runtime)
	if type(options) ~= "table" or type(options.publishableKey) ~= "string"
		or not options.publishableKey:match("^pt_pk_test_[%w_-]+$") then
		return nil, "invalid_key"
	end
	local baseURL = options.apiBaseUrl or DEFAULT_API
	if type(baseURL) ~= "string" or not (baseURL:match("^https://[^/?#@%s]+/?$")
		or baseURL:match("^http://localhost:%d+/?$") or baseURL:match("^http://127%.0%.0%.1:%d+/?$")) then
		return nil, "invalid_url"
	end
	return setmetatable({
		_runtime = runtime,
		_baseURL = baseURL:gsub("/$", ""),
		_key = options.publishableKey,
		_debug = options.debug == true,
		_queue = {},
		_generation = 0,
		_enabled = true,
	}, Capture)
end

function Capture:_uuid()
	local ms = self._runtime.timestamp()
	local timestamp = string.format("%012x", ms)
	local random = self._runtime.guid():lower():gsub("-", "")
	local variant = string.format("%x", 8 + tonumber(random:sub(17, 17), 16) % 4)
	return timestamp:sub(1, 8) .. "-" .. timestamp:sub(9, 12) .. "-7" .. random:sub(14, 16)
		.. "-" .. variant .. random:sub(18, 20) .. "-" .. random:sub(21)
end

function Capture:_active()
	return self._enabled and not self._closed and not self._stopped
end

function Capture:_request(path, body, auth, delivery, generation, attempts)
	local runtime = self._runtime
	local last
	for attempt = 1, attempts do
		if generation ~= self._generation then
			return failure("invalid_session_state")
		end
		if not self:_active() then
			return failure("disabled")
		end
		delivery.attempts += 1
		local _, sentAt = runtime.timestamp()
		local trace = runtime.guid():lower():gsub("-", "")
		local span = runtime.guid():lower():gsub("-", ""):sub(1, 16)
		local headers = table.clone(auth)
		headers["Content-Type"] = "application/json"
		headers["PlayToken-Client"] = "roblox/" .. VERSION .. "; platform=studio"
		headers["PlayToken-Request-Id"] = delivery.id
		headers["PlayToken-Attempt"] = tostring(delivery.attempts)
		headers["PlayToken-Sent-At"] = sentAt
		headers.traceparent = "00-" .. trace .. "-" .. span .. "-01"
		local encoded, payload = pcall(runtime.encode, body)
		if not encoded then
			return failure("invalid_request", 400)
		end
		local ok, response = pcall(runtime.request, {
			Url = self._baseURL .. path,
			Method = "POST",
			Headers = headers,
			Body = payload,
			Timeout = REQUEST_TIMEOUT,
		})
		if generation ~= self._generation then
			return failure("invalid_session_state")
		end
		local status = if ok then response.StatusCode else 0
		local decoded, value
		if ok and #response.Body <= MAX_RESPONSE_BYTES then
			decoded, value = pcall(runtime.decode, response.Body)
		end
		if status >= 200 and status < 300 then
			if not decoded or type(value) ~= "table" then
				return failure("invalid_response", status)
			end
			return result(value)
		end
		local code = if decoded and type(value) == "table" then value.code else nil
		last = failure(code or (if status == 0 then "network_error" else "http_error"), status)
		local retryAfter = 0
		if ok then
			for name, field in pairs(response.Headers or {}) do
				if name:lower() == "retry-after" then
					retryAfter = math.max(0, tonumber(field) or 0)
				end
				if name:lower() == "x-trace-id" then
					last.traceId = field
				end
			end
		end
		if status == 426 then
			self._stopped = true
		end
		if not retryable(status) then
			return last
		end
		local backoff = math.random() * math.min(RETRY_CAP, 0.5 * 2 ^ (attempt - 1))
		delivery.retryAt = os.clock() + math.max(retryAfter, backoff)
		if attempt < attempts and not self:_waitForDelivery(delivery, generation) then
			return failure("invalid_session_state")
		end
	end
	return last
end

function Capture:_waitForDelivery(delivery, generation)
	while delivery.retryAt and os.clock() < delivery.retryAt do
		if generation ~= self._generation then
			return false
		end
		self._runtime.wait(math.min(0.1, math.max(0, delivery.retryAt - os.clock())))
	end
	return generation == self._generation
end

function Capture:startTestCapture(code)
	if not self:_active() or self._pairing or self._token then
		return failure("invalid_session_state")
	end
	if type(code) ~= "string" or #code ~= 16 or not code:match("^%x+$") then
		return failure("invalid_code")
	end
	self._pairing = true
	local generation = self._generation
	local response = self:_request("/v1/sdk/capture/pair", { code = code },
		{ ["PlayToken-Key"] = self._key }, { id = self:_uuid(), attempts = 0 }, generation, 1)
	self._pairing = false
	if not response.ok then
		return response
	end
	local body = response.value
	if type(body.runId) ~= "string" or type(body.accessToken) ~= "string" or #body.accessToken == 0 then
		return failure("invalid_response")
	end
	self._token = body.accessToken
	self:_scheduleFlush()
	return result(body.runId)
end

function Capture:_scheduleFlush()
	if self._timer then
		return
	end
	self._timer = self._runtime.delay(FLUSH_INTERVAL, function()
		self._timer = nil
		if self:_active() and self._token then
			self:_scheduleFlush()
			if not self._flushing then
				self:flush()
			end
		end
	end)
end

function Capture:track(name, properties)
	if not self:_active() or not self._token then
		return nil
	end
	if type(name) ~= "string" or #name < 1 or #name > MAX_NAME_LENGTH or not utf8.len(name) then
		self:_log("dropped an event with an invalid name length")
		return nil
	end
	local event = { name = name, schemaVersion = 1 }
	if properties ~= nil then
		if type(properties) ~= "table" or #properties > 0 or not jsonValue(properties, 0) then
			self:_log("dropped unwritable event properties")
			return nil
		end
		if next(properties) ~= nil then
			local ok, encoded = pcall(self._runtime.encode, properties)
			if not ok or #encoded > MAX_PROPERTIES_BYTES then
				self:_log("dropped unwritable or oversized event properties")
				return nil
			end
			local decoded, copy = pcall(self._runtime.decode, encoded)
			if not decoded then
				self:_log("dropped unwritable event properties")
				return nil
			end
			event.properties = copy
		end
	end
	event.id = self:_uuid()
	local inBatch = if self._batch then #self._batch.events else 0
	if #self._queue + inBatch >= MAX_QUEUE then
		table.remove(self._queue, 1)
	end
	table.insert(self._queue, event)
	if #self._queue == FLUSH_AT and not self._flushing then
		self._runtime.defer(function()
			self:flush()
		end)
	end
	return event.id
end

function Capture:flush()
	if not self:_active() then
		return failure("disabled")
	end
	if self._flushing then
		return failure("busy")
	end
	if not self._token then
		return result({})
	end
	self._flushing = true
	local response = self:_drain(self._generation)
	self._flushing = false
	return response
end

function Capture:_drain(generation)
	local results = {}
	while self._batch or #self._queue > 0 do
		if not self._batch then
			local events = {}
			for _ = 1, math.min(FLUSH_AT, MAX_BATCH, #self._queue) do
				table.insert(events, table.remove(self._queue, 1))
			end
			self._batch = { events = events, delivery = { id = self:_uuid(), attempts = 0 } }
		end
		local batch = self._batch
		if not self:_waitForDelivery(batch.delivery, generation) then
			return failure("invalid_session_state")
		end
		local response = self:_request("/v1/sdk/capture/events", { events = batch.events },
			{ Authorization = "Bearer " .. self._token }, batch.delivery, generation, MAX_ATTEMPTS)
		if generation ~= self._generation then
			return failure("invalid_session_state")
		end
		if not response.ok then
			if response.status == 401 then
				self:stopTestCapture()
			elseif not retryable(response.status) and response.status ~= 426 and response.code ~= "invalid_response" then
				self._batch = nil
			end
			return response
		end
		local acknowledgements = response.value.results
		if type(acknowledgements) ~= "table" or #acknowledgements ~= #batch.events then
			return failure("invalid_response")
		end
		local retry = {}
		for index, event in ipairs(batch.events) do
			local ack = acknowledgements[index]
			if type(ack) ~= "table" or ack.id ~= event.id
				or not table.find({ "accepted", "duplicate", "rejected", "retry" }, ack.status) then
				return failure("invalid_response")
			end
			table.insert(results, ack)
			if ack.status == "retry" then
				table.insert(retry, event)
			end
		end
		self._batch = nil
		if #retry > 0 then
			batch.events = retry
			self._batch = batch
			return result(results)
		end
	end
	return result(results)
end

function Capture:_cancelTimer()
	if self._timer then
		self._runtime.cancel(self._timer)
		self._timer = nil
	end
end

function Capture:stopTestCapture()
	self:_cancelTimer()
	self._generation += 1
	self._token = nil
	self._batch = nil
	table.clear(self._queue)
end

function Capture:setEnabled(enabled)
	if enabled == self._enabled then
		return
	end
	self._enabled = enabled
	if not enabled then
		self:_cancelTimer()
		self._generation += 1
		self._batch = nil
		table.clear(self._queue)
	elseif self._token then
		self:_scheduleFlush()
	end
end

function Capture:shutdown()
	self._closed = true
	self:stopTestCapture()
end

function Capture:_log(message)
	if self._debug then
		print("PlayToken: " .. message)
	end
end

return Capture
