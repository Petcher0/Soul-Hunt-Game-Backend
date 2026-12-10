--!strict
-- FrameworkBootstrap (Sanitized Architecture Sample)
-- Runs a single codebase in two modes: Main Lobby Coordinator or Reserved Match Server.

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Services = script.Parent.Services
local MatchmakingService = require(Services.MatchmakingService)
local MatchLoopService = require(Services.MatchLoopService)
local PartyService = require(Services.PartyService)
local SpawnManager = require(Services.SpawnManager)
local KillTrackerService = require(Services.KillTrackerService)
local MapService = require(Services.MapService)
local ChestService = require(Services.ChestService)
local MerchantService = require(Services.MerchantService)
local SoulShardService = require(Services.SoulShardService)

local isReservedMatchServer = false
local serverMatchMode = "Solo"
local serverMapId: string? = nil

-- Identify genuine match servers via TeleportData (avoiding false positives from Cloud Team Test)
if not RunService:IsStudio() and game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0 then
	local first = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
	local ok, joinData = pcall(function()
		return first:GetJoinData()
	end)
	local data = if ok and joinData then joinData.TeleportData else nil

	if typeof(data) == "table" and data.SoulHuntMatch == true then
		isReservedMatchServer = true
		if data.MatchMode == "Team" then
			serverMatchMode = "Team"
		end
		if type(data.MapId) == "string" then
			serverMapId = data.MapId
		end
		if type(data.PlayerCount) == "number" then
			ReplicatedStorage:SetAttribute("MatchExpectedPlayers", data.PlayerCount)
		end
	end
end

if isReservedMatchServer then
	-- Match Server Mode: apply map, assign team spawns, and start match services
	if serverMapId then
		MapService.ApplyMap(serverMapId)
	end

	local assignedSpawns: { any } = {}
	local playerCount = 0

	local function setupMatchPlayer(player: Player)
		playerCount += 1
		local teamId: any = player.UserId
		local memberIndex = 1

		local ok, joinData = pcall(function()
			return player:GetJoinData()
		end)
		local tpData = if ok and joinData then joinData.TeleportData else nil
		if typeof(tpData) == "table" and typeof(tpData.Teams) == "table" then
			for tIdx, members in pairs(tpData.Teams) do
				for mIdx, uid in ipairs(members) do
					if uid == player.UserId then
						teamId = tIdx
						memberIndex = mIdx
						break
					end
				end
			end
		end

		local safePos = SpawnManager.GetSafeArenaSpawn(playerCount, assignedSpawns, teamId, memberIndex)
		table.insert(assignedSpawns, { Position = safePos, TeamId = teamId, MemberIndex = memberIndex })
		player:SetAttribute("TeamId", teamId)
		player:SetAttribute("PlayerNumber", memberIndex)
		player:SetAttribute("PlayerInGameMode", true)
	end

	Players.PlayerAdded:Connect(setupMatchPlayer)
	for _, player in ipairs(Players:GetPlayers()) do
		setupMatchPlayer(player)
	end

	MatchLoopService.Init(serverMatchMode)
	SoulShardService.Init()
	MerchantService.Init()
	ChestService.Init()
	KillTrackerService.Init()
	MatchLoopService.StartMatch()
else
	-- Main Lobby Mode: party management, matchmaking queue, and global map rotation sync
	MapService.StartRotationSync()
	PartyService.Init()
	MatchmakingService.Init()
	ChestService.Init()
end
