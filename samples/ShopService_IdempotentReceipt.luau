--!strict
-- ShopService (excerpt): server purchase validation & ProcessReceipt deduplication.
-- Real product IDs and prices are omitted; MOCK_CATALOG stands in for ShopCatalog/ShopProducts.
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")

local PlayerData = require(script.Parent.PlayerData_SessionLock)

export type CatalogItem = {
	Key: string,
	Name: string,
	CurrencyPrice: number?,
	ProductId: number?,
}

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

local function handleBuyRequest(player: Player, itemKey: any, currency: any): (boolean, string)
	if type(itemKey) ~= "string" or #itemKey > 80 or (currency ~= "Currency" and currency ~= "Robux") then
		return false, "INVALID_REQUEST"
	end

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
		return true, "UNLOCKED " .. item.Name
	end

	if item.ProductId then
		MarketplaceService:PromptProductPurchase(player, item.ProductId)
		return true, ""
	end
	return false, "NOT_FOR_SALE"
end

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

	if PlayerData.HasReceipt(player, receipt.PurchaseId) then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	PlayerData.AddReceipt(player, receipt.PurchaseId)
	-- flush before granting so Roblox retries if the DataStore write fails
	if not PlayerData.SaveNow(player, false) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	return Enum.ProductPurchaseDecision.PurchaseGranted
end

return {
	HandleBuyRequest = handleBuyRequest,
}
