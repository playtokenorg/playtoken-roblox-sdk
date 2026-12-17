return function(game, kit, grant, api)
	local services = game:GetService("ServerScriptService")
	if not services:FindFirstChild("PlayToken") then
		kit.PlayToken:Clone().Parent = services
	end
	local config = services:FindFirstChild("PlayTokenConfig") or kit.PlayTokenConfig:Clone()
	config.Source = string.format(
		"return {\n\tpublishableKey = %q,\n\tapiBaseUrl = %q,\n\tgame = %q,\n}\n",
		grant.publishableKey,
		api,
		grant.game
	)
	config.Parent = services
	if not services:FindFirstChild("PlayTokenAutoStart") then
		local starter = kit.PlayTokenAutoStart:Clone()
		starter.Enabled = true
		starter.Parent = services
	end
end
