# PlayToken for Roblox Studio

This MIT-licensed Luau SDK supports PlayToken Test Capture during Roblox Studio playtests. Use the [latest GitHub release](https://github.com/playtokenorg/playtoken-roblox-sdk/releases/latest) to download the versioned `.rbxmx` model and checksum.

1. In Explorer, right-click **ServerScriptService**, choose **Insert from File**, and select the downloaded model.
2. Check that the `PlayToken` ModuleScript is under `ServerScriptService`. In **File > Experience Settings > Security**, enable **Allow HTTP Requests**.
3. To upgrade, replace the `PlayToken` ModuleScript and its children with the model from the new release. Keep the gameplay scripts that call it, then run a Studio playtest.

To install from source, create the `PlayToken` ModuleScript from `src/init.luau` and give it a child ModuleScript called `Capture` from `src/Capture.luau`.

To connect without copying keys, install the PlayToken Studio plugin and click **Connect PlayToken** in the **Plugins** tab. The panel shows a code and a page to open in your browser. Sign in, check the code, pick or create the game and click **Approve**. The plugin then adds the `PlayToken` module, a `PlayTokenConfig` module with the Test publishable key and a `PlayTokenAutoStart` script to `ServerScriptService`. During a playtest the plugin sends the test events for `PlayTokenAutoStart`, so **Allow HTTP Requests** can stay off: Studio does not let plugins change that setting, and the plugin forwards only requests to the PlayToken capture endpoints. The one-use capture code stays in the plugin's settings, never in the place. Press Play: `PlayTokenAutoStart` pairs, sends `session_start` and sets `shared.PlayToken` for your server scripts, and the panel shows **Connected** when the first event arrives.

Connect gives Roblox Studio only the Test key. PlayToken runs only in Studio, so a published place sends nothing to PlayToken. Roblox has no Live key or build warning.

To pair by hand instead, create a Test Capture in the PlayToken dashboard for the same channel as your Test publishable key. Pair from a server Script using the one-use code.

```luau
local ServerScriptService = game:GetService("ServerScriptService")
local PlayToken = require(ServerScriptService.PlayToken)

local capture, err = PlayToken.new({
	apiBaseUrl = "https://api.example.com",
	publishableKey = "pt_pk_test_REPLACE_ME",
})
if not capture then
	warn(err)
	return
end

local paired = capture:startTestCapture("REPLACE_WITH_PAIRING_CODE")
if not paired.ok then
	warn(paired.code)
	return
end

capture:track("target.hit", { zone = "bullseye" })
local sent = capture:flush()
if not sent.ok then
	warn(sent.code)
end
```

Open the paired run in the dashboard, inspect `target.hit` and preview quest matches. For actual playtesting, call `track` from your existing verified server gameplay code. Keep the module and capture credentials in server scripts.

Pair and flush yield on their calling thread. `track` returns an event ID or `nil` immediately. A name must be valid UTF-8 and 1 to 100 bytes. Properties must be a JSON object of at most 8,192 serialized bytes and 32 levels deep. Empty top-level properties are omitted. Do not pass player identifiers or personal information as event properties.

The queue holds 500 events, including the active batch. At capacity it drops the oldest waiting event. The protocol caps batches at 50. This SDK flushes in batches of 20, on reaching 20 events or after 10 seconds, with one events request in flight. Requests have a 30-second timeout. The SDK decodes responses up to 512 KiB. Retryable event failures get up to eight attempts per delivery window with full jitter capped at 30 seconds. The server's `Retry-After` takes precedence. A 426 stops all sends from this instance. The queue and capture token are memory-only and disappear when Studio stops the server.

`new` can return `nil` with `studio_only`, `invalid_key` or `invalid_url`. Pair and flush return a table with `ok` and either `value` or `code` and `status`. Local failures include `invalid_session_state`, `invalid_code`, `invalid_response`, `network_error`, `busy` and `disabled`. Optional `debug = true` logs dropped input without printing payloads or credentials. Optional `request` replaces the HTTP call with a function that takes and returns the same tables as `HttpService:RequestAsync`; the Studio plugin uses it to send test events while **Allow HTTP Requests** is off. Omit `apiBaseUrl` to use the `https://api.playtoken.io` placeholder. Supply your assigned HTTPS origin. Plain HTTP is limited to explicit localhost or 127.0.0.1 ports.

Call `stopTestCapture()` to clear the pairing and pending events. Stop the run in the dashboard to revoke its capture token. `setEnabled(false)` clears pending events and pauses sends. `shutdown()` ends the instance without waiting for a send.

The Studio integration is for developer verification. It provides no player account linking, Points or Coin payouts, or portal handoff.
