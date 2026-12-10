# Soul Hunt (THE VILLAGE) — Game Backend & Core Systems

Server-authoritative backend architecture, cross-server matchmaking, session-locked data persistence, and in-game economy systems for *THE VILLAGE (Soul Hunt)*, a 15-player Solo / 5×3 Team Battle Royale game built in **Luau (Roblox Studio)**.

---

## Project Scope & Division of Work

This project was developed by a **2-person team** with clear module boundaries:

| Area | Owner | Scope |
| :--- | :--- | :--- |
| **Backend, Server Flow & Economy** | **Me** | Dual-mode server bootstrap, party & matchmaking, match loop state machine, DataStore persistence & session locking, shop & Robux transactions, quest progression, loot/chest/merchant/crafting systems, map switching, safe spawning, and lobby/shop/inventory UI wiring. |
| **Combat & Zone Mechanics** | **Teammate** | Combat engine (`combatsystem`), 7-class skills & VFX, weapon skins, and shrinking zone / Demon Realm visuals (`ZoneService`, `DemonRealmClient`). |

**Integration Points**: Both sides connect through explicit server/attribute boundaries — `KillTrackerService.TagHit` (combat damage → match kill/assist scoring), `SecondaryStatsService` (`Gear_*` multipliers), and loadout/match state attributes (`EquippedClass`, `PlayerInGameMode`, `MatchMode`, `TeamId`).

---

## System Architecture

A single codebase operates in **two runtime modes** selected by `FrameworkBootstrap` on startup (with `TestEnv` handling Studio Play and Cloud Team Test):
1. **Main Lobby Mode**: Runs party management, matchmaking queues, shop/Robux transactions, quests, and global map rotation sync.
2. **Reserved Match Server Mode**: Activated when players arrive via `TeleportService` with `TeleportData.SoulHuntMatch == true`. Loads the target map, spawns teams safely, runs the match state machine, manages chests/merchants/crafting, and pays out end-of-match rewards.

```mermaid
flowchart LR
    Client["Player Client"]

    subgraph Lobby["Main Lobby Server (FrameworkBootstrap)"]
        Party["PartyService (Max 3)"]
        MM["MatchmakingService (Solo / Team)"]
        Shop["ShopService & VipService"]
        QuestL["QuestService"]
        PDataL["PlayerData (Session Lock)"]
    end

    subgraph Cloud["Roblox Cloud APIs"]
        DS[("DataStoreService\nPlayerData_v1 & DailyMatchBonus_v1")]
        TP["TeleportService\nReserved Server + TeleportData"]
        MS["MarketplaceService\nGamePasses & ProcessReceipt"]
    end

    subgraph Match["Reserved Match Server (FrameworkBootstrap)"]
        Loop["MatchLoopService (FSM)"]
        Map["MapService & SpawnManager"]
        Loot["ChestService / MerchantService / CraftingServer"]
        Shard["SoulShardService"]
        Kill["KillTrackerService (Combat Bridge)"]
        Reward["RewardService"]
        PDataM["PlayerData (Session Lock)"]
    end

    Client <--> Lobby
    Lobby <--> MS
    PDataL <-->|"UpdateAsync (JobId Lock)"| DS
    MM -->|"Teams + Loadouts"| TP
    TP -->|"SoulHuntMatch = true"| Match
    Client <--> Match
    Kill --> Loop
    Loop --> Reward
    Reward --> PDataM
    PDataM <-->|"UpdateAsync (Wait / Takeover)"| DS
```

---

## Systems Implemented (What I Built)

### 1. Dual-Mode Server Bootstrap & Environment Detection
* **Files**: `ServerScriptService/GameFramework/FrameworkBootstrap`, `ServerScriptService/TestEnv`
* Separates persistent Lobby services from isolated Match Server instances using `TeleportData.SoulHuntMatch`.
* `TestEnv` detects Studio Play and Roblox Cloud Team Test (which shares reserved-server properties without match `TeleportData`) so local/cloud testing works without teleport failures.

### 2. DataStore Persistence & Session Locking
* **Files**: `ServerScriptService/PlayerData`, `ServerScriptService/PlayerMoneySystem`
* Persists player currency (`Souls`), owned items, receipt history, redeemed passes, and `SoulBoost` charges in `DataStoreService` (`PlayerData_v1`).
* **Cross-Server Session Lock**: Uses atomic `UpdateAsync` storing `Session = { Job, T }`. An incoming server refuses to overwrite an active lock and waits up to `LOCK_WAIT = 30s` for the previous server to finish saving.
* **Crash Recovery**: Takes over stale locks older than `LOCK_STALE = 300s`, runs periodic autosaves (`120s`), debounced post-purchase saves (`4s`), and flushes on leave/server shutdown.

### 3. Server-Authoritative Shop & Robux Monetization
* **Files**: `ServerScriptService/ShopService`, `ShopCatalog`, `ShopProducts`, `ShopPasses`, `VipService`, `GameFramework/Services/RewardService`
* **Input & Rate Control**: `ShopRemotes.BuyItem` enforces a `0.4s` cooldown per player and validates item keys, rotating shop availability (`SkinRotation`), ownership, and currency balances strictly on the server.
* **Idempotent `ProcessReceipt`**: Deduplicates Developer Product purchases against the last `100` `PurchaseId`s stored in `PlayerData` and calls `SaveNow()` before returning `PurchaseGranted`.
* **Game Pass Sync & Audit**: Checks unredeemed passes on join (`checkPasses`), converts duplicate purchases (already unlocked via `Souls`) into `Souls` refunds, and verifies catalog prices against `MarketplaceService:GetProductInfo()` on startup.
* **Match Payouts (`RewardService`)**: Computes `Souls` rewards from Solo/Team rankings, kill/assist multipliers (`+12%` each, capped at `1.6x`), VIP (`VipService`), `SoulBoost`, and a UTC daily first-match bonus (`DailyMatchBonus_v1`).

### 4. Party & Cross-Server Matchmaking
* **Files**: `ServerScriptService/GameFramework/Services/PartyService`, `MatchmakingService`
* **Parties**: Supports up to `3` players with `30s` invite timeouts, ready checks, leader kick/mode switching (`Solo` / `Team`), and `MembershipChanged` hooks to clean up stale queue entries.
* **Matchmaking**: Queues up to `15` players (`5` teams of `3` in Team mode), launches when full or after `QUEUE_FILL_WAIT` (`30s` live / `5s` Studio) once `MIN_PLAYERS_TO_START` is met, and forwards `Teams` + player `Loadouts` via `TeleportService`.

### 5. Match Lifecycle, Map Switching & Safe Spawning
* **Files**: `MatchLoopService`, `MapService`, `SpawnManager`, `KillTrackerService`, `ReturnToMenuService`, `SpawnEffect`
* **Match State Machine**: Drives `Waiting` → `Warmup` (`10s`) → `InProgress` (`900s`) → Sudden Death (up to `180s`) → `Concluded`.
* **Load Sync Barrier**: Waits for clients to signal `MatchLoaded` with bounded timeouts (`45s` max, `15s` if present) so slow devices cannot stall a match.
* **Map & Spawns**: `MapService` swaps between *THE VILLAGE* (`Workspace`) and *THE FOREST* (`ServerStorage/THEFORESTMap`) and syncs 150-minute rotation attributes. `SpawnManager` uses raycasts and minimum-separation checks for safe lobby and arena spawns.
* **Combat Scoring Bridge**: `KillTrackerService.TagHit` attributes kills and assists within configured time windows and updates `MatchLoopService`.

### 6. Loot, Inventory, Crafting, Economy & Quests
* **Files**: `ChestService`, `DropRateManager`, `MerchantService`, `SoulShardService`, `CraftingServer`, `QuestService`
* **Chests (`ChestService` & `DropRateManager`)**: Spawns `Common`, `Rare`, and corner-placed `Legend` chests (`150`-stud minimum spacing), rolls weighted loot tables, and resets chests mid-match (`450s`).
* **Wandering Merchant (`MerchantService`)**: Samples `3000+` raycast candidates (`600`-stud spacing) to place 2 merchants under roofs/porches/trees/walls, relocates/restocks `3` times per match, and enforces shared global stock plus per-player purchase caps (`2` per item).
* **Grid Inventory & Crafting (`CraftingServer`)**: Enforces grid capacity (`InventoryGrid`), item type/potion caps, recipe crafting (`CraftingConfig`), world pickups/drops, and server-side item/scroll execution.
* **Progression (`SoulShardService` & `QuestService`)**: Tracks in-match `Shards` (`40%` siphon on kill + chest drops + skill upgrades) and cross-server DataStore quests (6-hour Shift, Daily, Weekly, and 3-step Starter unlock quests).

---

## Sanitized Code Samples (`samples/`)

To protect the live game's economy balance, Marketplace IDs, and anti-exploit checks, the full production Place is kept private. The `samples/` directory provides sanitized excerpts demonstrating the core backend patterns used in production:

| Sample File | Pattern Demonstrated |
| :--- | :--- |
| [`samples/TestEnv.luau`](samples/TestEnv.luau) | Studio / Cloud Team Test vs. Live Reserved Server detection |
| [`samples/FrameworkBootstrap_DualMode.luau`](samples/FrameworkBootstrap_DualMode.luau) | Dual-mode orchestrator (`Main Lobby` vs. `Reserved Match Server`) |
| [`samples/PlayerData_SessionLock.luau`](samples/PlayerData_SessionLock.luau) | Atomic `UpdateAsync` session locking, lock wait, and stale-lock recovery |
| [`samples/ShopService_IdempotentReceipt.luau`](samples/ShopService_IdempotentReceipt.luau) | Rate-limited purchase validation and idempotent `ProcessReceipt` handling |

---

## Full Architecture Map (Private Production Hierarchy)

> Reference map of the complete private Roblox Studio hierarchy (`ServerScriptService`, `ReplicatedStorage`, `StarterPlayer`, `StarterGui`). Publicly readable sanitized code lives in [`samples/`](samples/).

### Server (`ServerScriptService`)
| Path | Responsibility |
| :--- | :--- |
| `GameFramework/FrameworkBootstrap` | Dual-mode server entry point (Lobby vs Match Server) |
| `TestEnv` | Studio & Cloud Team Test environment detection |
| `PlayerData` | `DataStoreService` persistence, `UpdateAsync` session locking, autosave |
| `PlayerMoneySystem` | `leaderstats.Coins` (`Souls`) setup and `PlayerData` hook |
| `ShopService`, `ShopCatalog`, `ShopProducts`, `ShopPasses` | Server shop, rate limiter, `ProcessReceipt`, Game Pass validation |
| `VipService` | VIP Game Pass verification and `"VIP"` attribute replication |
| `ClassAppearance`, `SecondaryStatsService` | Loadout ownership validation (`PlayerData`) and `Gear_*` stat multipliers |
| `CraftingServer` | Grid inventory, crafting, world drops, and usable item logic |
| `ReturnToMenuService`, `SpawnEffect` | Lobby spawn handling, initial UI setup, and menu reset |
| `QuestBootstrap` | Initializes `QuestService` across lobby and match servers |

### Framework Services (`ServerScriptService/GameFramework/Services`)
| Service | Responsibility |
| :--- | :--- |
| `PartyService` | 3-player party state, invites, ready checks, leader actions |
| `MatchmakingService` | Solo/Team queuing and reserved-server teleportation |
| `MatchLoopService` | Match FSM, client load barrier, timers, survival tracking |
| `RewardService` | Rank payouts, kill/assist multipliers, VIP/Boost, daily bonus |
| `KillTrackerService` | Hit-tagging bridge (`TagHit`) for kill & assist credit |
| `MapService` | Map rotation sync and *Village* ↔ *Forest* switching |
| `SpawnManager` | Raycast-validated safe lobby & arena spawn placement |
| `ChestService` | Tiered chest spawning, weighted loot, mid-match reset |
| `MerchantService` | Raycast sheltered-spot discovery, relocations, shared stock |
| `SoulShardService` | In-match currency, elimination siphon, skill upgrades |
| `QuestService` | Cross-server DataStore quests (Starter, Shift, Daily, Weekly) |

### Shared Configs & Client Wiring (`ReplicatedStorage`, `StarterPlayer`, `StarterGui`)
| Path | Responsibility |
| :--- | :--- |
| `ReplicatedStorage/GameConfig`, `MapRotation` | Match rules, reward tables, merchant cadence, map bounds |
| `ReplicatedStorage/LootDropConfig`, `DropRateManager` | Weighted loot tables and RNG resolver |
| `ReplicatedStorage/CraftingConfig`, `InventoryGrid`, `ItemGripConfig`, `ItemDatabase` | Recipes, grid slots, item models, merchant pricing |
| `ReplicatedStorage/QuestConfig`, `StarterQuestConfig`, `SkinRotation`, `BoostConfig`, `VipConfig` | Quest definitions, 12h skin rotation, Boost & VIP settings |
| `ReplicatedStorage/SecondaryWeaponStats`, `GearStats` | Secondary weapon stat multipliers |
| `StarterPlayerScripts/FrameworkClient/ClientBootstrap` | Client controller init (`MatchmakingController`, `MerchantController`) |
| `StarterGui/ScreenShop/*`, `ScreenQuest/*`, `InventoryItemGui/*`, `MerchantGui/*`, `BoxGui/*`, `MatchmakingGui/*` | Client UI connected to server remotes |

---

## Tech Stack
* **Language**: Luau (`--!strict` type checking on core services)
* **Platform APIs**: `DataStoreService`, `TeleportService`, `MarketplaceService`, `Players`, `RunService`
* **Tools & Workflow**: Roblox Studio, MCP-assisted development

---

## Author
**Chatchawan**
* GitHub: [github.com/Petcher0](https://github.com/Petcher0)
