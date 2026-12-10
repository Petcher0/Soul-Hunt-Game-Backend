--!strict
-- PlayerData (Sanitized Sample): Session-locked DataStore persistence.
-- Prevents race conditions and data overwrites when players transition between Lobby and Match servers.

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")

local STORE_NAME = "PlayerData_Example" -- Sanitized placeholder name
local START_CURRENCY = 1000
local AUTOSAVE_INTERVAL = 120
local SAVE_DELAY = 4
local LOCK_STALE_SECONDS = 300 -- Take over locks left behind by crashed servers
local LOCK_WAIT_SECONDS = 30 -- Wait window for an active previous server to finish saving
local RECEIPTS_KEPT = 100

export type SaveData = {
	Currency: number,
	Owned: { [string]: boolean },
	Receipts: { string },
	Passes: { [string]: boolean },
	Session: { Job: string, T: number }?,
}

type SessionState = {
	data: SaveData,
	canSave: boolean,
	dirty: boolean,
	saving: boolean,
	soon: boolean,
}

local PlayerData = {}
local sessions: { [Player]: SessionState } = {}

local store: DataStore? = nil
pcall(function()
	store = DataStoreService:GetDataStore(STORE_NAME)
end)

local function newDefaultData(): SaveData
	return {
		Currency = START_CURRENCY,
		Owned = {},
		Receipts = {},
		Passes = {},
	}
end

local function writeData(player: Player, s: SessionState, releaseLock: boolean): boolean
	if not (store and s.canSave) then
		return true
	end

	local lockLost = false
	local ok, err = pcall(function()
		(store :: DataStore):UpdateAsync("u" .. player.UserId, function(old: any)
			-- Guard: never overwrite if another server legitimately took ownership of the session
			if type(old) == "table" and type(old.Session) == "table" and old.Session.Job ~= game.JobId then
				lockLost = true
				return nil
			end

			return {
				Currency = s.data.Currency,
				Owned = s.data.Owned,
				Receipts = s.data.Receipts,
				Passes = s.data.Passes,
				Session = if releaseLock then nil else { Job = game.JobId, T = os.time() },
			}
		end)
	end)

	if lockLost then
		s.canSave = false
		return false
	end
	if not ok then
		warn("[PlayerData] Write failed:", err)
		return false
	end

	s.dirty = false
	return true
end

function PlayerData.Load(player: Player): boolean
	if not store then
		sessions[player] = { data = newDefaultData(), canSave = false, dirty = false, saving = false, soon = false }
		return true
	end

	local loadedData: SaveData? = nil
	local deadline = os.clock() + LOCK_WAIT_SECONDS

	while os.clock() < deadline and player.Parent do
		local blockedByOtherServer = false

		local ok = pcall(function()
			(store :: DataStore):UpdateAsync("u" .. player.UserId, function(old: any)
				if type(old) == "table" and type(old.Session) == "table" then
					local otherJob = old.Session.Job
					local lockAge = os.time() - (tonumber(old.Session.T) or 0)
					if otherJob ~= game.JobId and lockAge < LOCK_STALE_SECONDS then
						blockedByOtherServer = true
						return nil -- Abort write and wait for previous server to release lock
					end
				end

				local base: SaveData = if type(old) == "table" then old else newDefaultData()
				base.Session = { Job = game.JobId, T = os.time() }
				loadedData = base
				return base
			end)
		end)

		if ok and loadedData then
			break
		elseif blockedByOtherServer then
			task.wait(2)
		else
			task.wait(1.5)
		end
	end

	if not loadedData then
		return false
	end

	sessions[player] = {
		data = loadedData :: SaveData,
		canSave = true,
		dirty = false,
		saving = false,
		soon = false,
	}
	return true
end

function PlayerData.SaveNow(player: Player, releaseLock: boolean?): boolean
	local s = sessions[player]
	if not s or s.saving then
		return false
	end
	s.saving = true
	local ok = writeData(player, s, releaseLock == true)
	s.saving = false
	return ok
end

function PlayerData.SaveSoon(player: Player)
	local s = sessions[player]
	if not s then
		return
	end
	s.dirty = true
	if s.soon then
		return
	end
	s.soon = true
	task.delay(SAVE_DELAY, function()
		s.soon = false
		if player.Parent and s.dirty then
			PlayerData.SaveNow(player, false)
		end
	end)
end

function PlayerData.HasReceipt(player: Player, receiptId: string): boolean
	local s = sessions[player]
	return s ~= nil and table.find(s.data.Receipts, receiptId) ~= nil
end

function PlayerData.AddReceipt(player: Player, receiptId: string)
	local s = sessions[player]
	if not s then
		return
	end
	table.insert(s.data.Receipts, receiptId)
	while #s.data.Receipts > RECEIPTS_KEPT do
		table.remove(s.data.Receipts, 1)
	end
	s.dirty = true
end

Players.PlayerRemoving:Connect(function(player)
	PlayerData.SaveNow(player, true)
	sessions[player] = nil
end)

game:BindToClose(function()
	for _, player in ipairs(Players:GetPlayers()) do
		PlayerData.SaveNow(player, true)
	end
end)

task.spawn(function()
	while true do
		task.wait(AUTOSAVE_INTERVAL)
		for player, s in pairs(sessions) do
			if player.Parent and s.dirty then
				PlayerData.SaveNow(player, false)
			end
		end
	end
end)

return PlayerData
