--!strict
-- TestEnv: Detects whether the current server is a test environment (Studio Play or Cloud Team Test).
-- Note: Roblox Cloud Team Test mimics a reserved server (PrivateServerId ~= "", PrivateServerOwnerId == 0)
-- with IsStudio() == false, so we verify match identity using TeleportData rather than PrivateServerId alone.

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

local TestEnv = {}
local cached: boolean? = nil

local function isMatchTeleport(player: Player): boolean
	local ok, joinData = pcall(function()
		return player:GetJoinData()
	end)
	local data = if ok and joinData then joinData.TeleportData else nil
	return typeof(data) == "table" and data.SoulHuntMatch == true
end

function TestEnv.IsTest(): boolean
	if cached ~= nil then
		return cached
	end

	local result: boolean
	if RunService:IsStudio() then
		result = true
	elseif game.PrivateServerId == "" or game.PrivateServerOwnerId ~= 0 then
		result = false
	else
		local first = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
		result = not isMatchTeleport(first)
	end

	cached = result
	return result
end

function TestEnv.IsTeamTest(): boolean
	return TestEnv.IsTest() and not RunService:IsStudio()
end

return TestEnv
