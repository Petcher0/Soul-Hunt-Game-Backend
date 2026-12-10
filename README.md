# Soul Hunt (THE VILLAGE) - Game Backend

Backend and server systems for *THE VILLAGE (Soul Hunt)*, a 15-player Solo / 5x3 Team Battle Royale game built in Luau on Roblox Studio.

## Team (5 People)

This was a 5-person cross-functional team project:

* **Backend & Core Systems Dev (Me)**: Server setup (Lobby vs Match Server), party and matchmaking, match timer/loop, DataStore saving and session locking, shop and Robux purchases, quests, chests, wandering merchant, crafting/inventory, map switching, safe spawning, and wiring shop/lobby/inventory UIs to the server.
* **Combat & Zone Dev (1)**: Combat engine (`combatsystem`), 7-class skills and VFX, weapon skins, and the shrinking zone / Demon Realm visuals (`ZoneService`, `DemonRealmClient`).
* **UX/UI Designer & Project Lead (1)**: UI art, screen layouts, visual direction, and overall project coordination.
* **3D Modelers & Animators (2)**: Character, weapon, item, and map 3D models along with animations.

The two engineering parts connect through a few shared touchpoints: `KillTrackerService.TagHit` (links combat hits to match scoring), `SecondaryStatsService` (applies gear multipliers), and player attributes (`EquippedClass`, `PlayerInGameMode`, `MatchMode`, `TeamId`).

---

## How the Server Works

Instead of maintaining two separate places, `FrameworkBootstrap` runs the same codebase in two different modes depending on how the server started:

1. **Main Lobby Mode**: Handles parties, matchmaking queues, shop purchases, quests, and map rotation sync.
2. **Match Server Mode**: Runs when players teleport into a reserved server with `TeleportData.SoulHuntMatch == true`. It loads the chosen map, places teams safely, runs the match loop, spawns chests and merchants, and gives rewards at the end.

```mermaid
flowchart LR
    Client["Player Client"]
    Lobby["Main Lobby Server\n(Party, Matchmaking, Shop, Quests)"]
    Match["Reserved Match Server\n(MatchLoop, Map, Loot, Rewards)"]
    DS[("DataStoreService\nPlayerData_v1")]
    MS["MarketplaceService\nGamePasses & Receipts"]

    Client <--> Lobby
    Lobby <--> MS
    Lobby <-->|"Session Lock (UpdateAsync)"| DS
    Lobby -->|"TeleportService (Teams + Loadouts)"| Match
    Client <--> Match
    Match <-->|"Session Lock (UpdateAsync)"| DS
```

---

## What I Built

### 1. Lobby vs Match Server Setup (`FrameworkBootstrap`, `TestEnv`)
* Separates lobby services from match-only services by checking `TeleportData.SoulHuntMatch`.
* Added `TestEnv` to detect Studio Play and Roblox Cloud Team Test properly (Team Test also looks like a reserved server, so checking `PrivateServerId` alone breaks local/cloud testing).

### 2. Save System with Session Locking (`PlayerData`, `PlayerMoneySystem`)
* Saves player currency (`Souls`), owned items, purchase receipts, redeemed Game Passes, and `SoulBoost` charges in DataStore (`PlayerData_v1`).
* **Preventing save overwrites**: Uses `UpdateAsync` to store the current server's `game.JobId` (`Session = { Job, T }`). When a player moves from the Lobby to a Match Server, the new server waits up to `30s` for the old server to release its lock instead of overwriting newer data.
* **Crash fallback**: If a server crashes without releasing the lock, locks older than `300s` can be taken over. Also runs autosaves every `120s`, delayed saves (`4s`) after purchases, and flushes on leave or shutdown.

### 3. Shop & Robux Purchases (`ShopService`, `VipService`, `RewardService`)
* **Server-side checks**: `ShopRemotes.BuyItem` puts a `0.4s` cooldown per player and checks item keys, rotating shop availability (`SkinRotation`), ownership, and currency on the server.
* **Preventing duplicate Robux rewards (`ProcessReceipt`)**: Keeps the last `100` `PurchaseId`s in `PlayerData` and calls `SaveNow()` before returning `PurchaseGranted`, so a player cannot get the same item twice if a receipt retries.
* **Game Pass sync & price check**: Checks unredeemed passes when a player joins (`checkPasses`), refunds `Souls` if they already bought that item with in-game currency, and checks catalog prices against `GetProductInfo()` on startup.
* **Match rewards (`RewardService`)**: Calculates `Souls` from Solo/Team placement, kill/assist bonuses (+12% each, up to 1.6x), VIP (`VipService`), `SoulBoost`, and a daily first-match bonus (`DailyMatchBonus_v1`).

### 4. Party & Matchmaking (`PartyService`, `MatchmakingService`)
* **Parties**: Supports up to 3 players with 30s invite expiry, ready checks, leader kick/mode switching (`Solo` / `Team`), and `MembershipChanged` events so matchmaking clears outdated queue entries.
* **Matchmaking**: Queues up to 15 players (5 teams of 3 in Team mode). Starts when full or after `30s` (`5s` in Studio) once minimum players are met, then teleports everyone to a reserved server with team and loadout data.

### 5. Match Loop, Map Switching & Spawning (`MatchLoopService`, `MapService`, `SpawnManager`, `KillTrackerService`)
* **Match states**: Runs `Waiting` -> `Warmup` (10s) -> `InProgress` (900s) -> Sudden Death (up to 180s) -> `Concluded`.
* **Load waiting with timeouts**: Waits for clients to fire `MatchLoaded` before starting, capped at `45s` max (`15s` once present players load) so one slow connection cannot freeze the lobby.
* **Maps & spawns**: `MapService` swaps between *THE VILLAGE* and *THE FOREST* (`ServerStorage/THEFORESTMap`) and syncs 150-minute rotation attributes. `SpawnManager` uses raycasts and spacing checks to spawn players safely in the lobby and arena.
* **Kill tracking**: `KillTrackerService.TagHit` links combat hits to kills and assists within a time window and updates match stats.

### 6. Chests, Wandering Merchant, Crafting & Quests
* **Chests (`ChestService`, `DropRateManager`)**: Spawns `Common`, `Rare`, and corner-placed `Legend` chests (at least 150 studs apart), rolls weighted loot tables, and resets chests at 450s.
* **Merchant (`MerchantService`)**: Samples 3000+ raycast points (600 studs apart) to place 2 merchants under roofs, porches, trees, or walls. Relocates and restocks 3 times per match with shared global stock and a per-player buy limit (2 per item).
* **Inventory & Crafting (`CraftingServer`)**: Handles grid capacity (`InventoryGrid`), item/potion limits, crafting recipes (`CraftingConfig`), world drops/pickups, and usable items.
* **Soul Shards & Quests (`SoulShardService`, `QuestService`)**: Tracks in-match shards (40% taken on kill + chest drops + skill upgrades) and saves 6-hour Shift, Daily, Weekly, and 3-step Starter quests in DataStore across servers.

---

## Code Samples (`samples/`)

To keep the live game's economy numbers, Marketplace IDs, map coordinates, and full anti-exploit checks private, the full Place is not uploaded here. The `samples/` folder contains cleaned-up versions of the core backend patterns:

| File | What it shows |
| :--- | :--- |
| [`samples/TestEnv.luau`](samples/TestEnv.luau) | Detecting Studio / Team Test vs a live reserved match server |
| [`samples/FrameworkBootstrap_DualMode.luau`](samples/FrameworkBootstrap_DualMode.luau) | Splitting one place into Lobby mode and Match Server mode |
| [`samples/PlayerData_SessionLock.luau`](samples/PlayerData_SessionLock.luau) | DataStore `UpdateAsync` session locking, lock waiting, and stale lock recovery |
| [`samples/ShopService_IdempotentReceipt.luau`](samples/ShopService_IdempotentReceipt.luau) | Server buy cooldown, validation, and duplicate receipt prevention |

---

## Project File Reference (Private Studio Place)

* **Server Entry & Data (`ServerScriptService`)**: `GameFramework/FrameworkBootstrap`, `TestEnv`, `PlayerData`, `PlayerMoneySystem`, `ShopService`, `ShopCatalog`, `ShopProducts`, `ShopPasses`, `VipService`, `ClassAppearance`, `SecondaryStatsService`, `CraftingServer`, `ReturnToMenuService`, `SpawnEffect`, `QuestBootstrap`
* **Server Services (`ServerScriptService/GameFramework/Services`)**: `PartyService`, `MatchmakingService`, `MatchLoopService`, `RewardService`, `KillTrackerService`, `MapService`, `SpawnManager`, `ChestService`, `MerchantService`, `SoulShardService`, `QuestService`
* **Shared Configs (`ReplicatedStorage`)**: `GameConfig`, `MapRotation`, `LootDropConfig`, `DropRateManager`, `CraftingConfig`, `InventoryGrid`, `ItemGripConfig`, `ItemDatabase`, `QuestConfig`, `StarterQuestConfig`, `SkinRotation`, `BoostConfig`, `VipConfig`, `SecondaryWeaponStats`, `GearStats`
* **Client Wiring (`StarterPlayer`, `StarterGui`)**: `FrameworkClient/ClientBootstrap`, `MatchLoadingScreen`, `MatchStatsHud`, `MatchNoticeClient`, `StaminaSystem`, `HealthSystem`, `ScreenShop/*`, `ScreenQuest/*`, `InventoryItemGui/*`, `MerchantGui/*`, `BoxGui/*`, `MatchmakingGui/*`

---

## Built With
* **Language**: Luau (`--!strict` on core server scripts)
* **Roblox APIs**: `DataStoreService`, `TeleportService`, `MarketplaceService`, `Players`, `RunService`
* **Tools**: Roblox Studio, GitHub

---

## Author
**Chatchawan**  
GitHub: [github.com/Petcher0](https://github.com/Petcher0)
