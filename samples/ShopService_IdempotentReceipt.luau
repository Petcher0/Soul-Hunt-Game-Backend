--!strict
-- ShopService (Sanitized Sample): Server-authoritative purchases & idempotent receipt handling.
-- Proprietary catalog entries, real Marketplace IDs, and internal pricing have been replaced with mocks.

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")

local PlayerData = require(script.Parent.PlayerData_SessionLock)

export type CatalogItem = {
	Key: string,
	Name: string,
	CurrencyPrice: number?,
	ProductId: number?,
}

-- Placeholder catalog (replaces live ShopCatalog / ShopProducts modules)
local MOCK_CATALOG: { [string]: CatalogItem } = {
	["Class:Example"] = { Key = "Class:Example", Name = "Example Class", CurrencyPrice = 500, ProductId = nil },
	["Bundle:Example"] = { Key = "Bundle:Example", Name = "Example Bundle", CurrencyPrice = nil, ProductId = 123456789 },
}

local keyByProduct: { [number]: string } = {}
for key, item in pairs(MOCK_CATALOG) do
	if item.ProductId then
		keyByProduct[item.ProductId] = key
	end
end

local REQUEST_COOLDOWN = 0.4
local lastRequestAt: { [Player]: number } = {}

Players.PlayerRemoving:Connect(function(player)
	lastRequestAt[player] = nil
end)

-- Example server-authoritative purchase handler (wired to a RemoteFunction in production)
local function handleBuyRequest(player: Player, itemKey: any, currency: any): (boolean, string)
	if type(itemKey) ~= "string" or #itemKey > 80 or (currency ~= "Currency" and currency ~= "Robux") then
		return false, "INVALID_REQUEST"
	end

	-- Per-player rate limit
	local now = os.clock()
	if now - (lastRequestAt[player] or 0) < REQUEST_COOLDOWN then
		return false, "TOO_FAST"
	end
	lastRequestAt[player] = now

	local item = MOCK_CATALOG[itemKey]
	if not item then
		return false, "UNKNOWN_ITEM"
	end

	if currency == "Currency" then
		local price = item.CurrencyPrice
		if not price then
			return false, "NOT_SOLD_FOR_CURRENCY"
		end
		-- In production: check save loaded, check not already owned, deduct server-side currency, grant & SaveSoon()
		return true, "UNLOCKED " .. item.Name
	end

	if item.ProductId then
		MarketplaceService:PromptProductPurchase(player, item.ProductId)
		return true, ""
	end
	return false, "NOT_FOR_SALE"
end

-- Idempotent Developer Product handler
MarketplaceService.ProcessReceipt = function(receipt)
	local key = keyByProduct[receipt.ProductId]
	local item = if key then MOCK_CATALOG[key] else nil
	if not item then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if not player then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	-- Deduplicate: if this PurchaseId was already recorded, do not grant again
	if PlayerData.HasReceipt(player, receipt.PurchaseId) then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	-- Grant item (or refund in-game currency if already owned via another path)
	-- PlayerData.Grant(player, item.Key)

	-- Persist receipt ID and flush immediately before confirming transaction
	PlayerData.AddReceipt(player, receipt.PurchaseId)
	if not PlayerData.SaveNow(player, false) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	return Enum.ProductPurchaseDecision.PurchaseGranted
end

return {
	HandleBuyRequest = handleBuyRequest,
}
