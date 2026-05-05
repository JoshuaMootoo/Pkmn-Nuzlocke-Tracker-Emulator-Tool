# Pokémon Black 2 / White 2 Nuzlocke Tracker

A live Nuzlocke run tracker that combines a **BizHawk Lua overlay**, an
**ASP.NET Core 8 REST API**, and a **Google Sheets integration**.

```
┌─────────────────────┐    HTTP POST     ┌──────────────────────┐    Sheets API
│  BizHawk + DeSmuME  │ ──────────────▶  │  NuzlockeTracker.Api │ ─────────────▶ Google Sheets
│   nuzlocke.lua      │                  │  (localhost:5001)    │
│  (live overlay)     │                  │  SQLite database     │
└─────────────────────┘                  └──────────────────────┘
```

---

## Components

### `nuzlocke.lua` — BizHawk Lua Script

Reads from the **Gen 5 battle-struct** in RAM every frame (no encryption issues
— the game keeps a plaintext copy in the battle struct). Provides:

- **Live party overlay** in the top-left corner showing nickname, level, HP
  bar (green / yellow / red), type badges, and status condition.
- **Map name display** derived from the current map header ID.
- **Catch detection** via a dual-signal check: party size increase while
  the battle-type flag indicates a wild battle *and* the capture-result byte
  equals `0x07`.
- **HTTP updates** to the API: throttled party state every ~1 second, plus an
  immediate catch POST on every successful catch.

All HTTP calls are wrapped in `pcall` so a missing server never crashes BizHawk.

#### Memory address sources

All addresses are for **Pokémon Black 2 US** (NTR-IREO-USA) running under
BizHawk 2.9+ with the DeSmuME NDS core, `"Main RAM"` domain.

| Purpose                | Address      | Notes                                    |
|------------------------|-------------|------------------------------------------|
| Battle-struct base     | `0x02100F20` | White 2 US: `0x021011E0`                |
| Party size counter     | `0x02100F08` | White 2 US: `0x021011C8`                |
| Battle type flag       | `0x02100B40` | `0x01` = wild, `0x02` = trainer         |
| Battle result byte     | `0x021038A0` | `0x07` = capture succeeded              |
| Current map header ID  | `0x02115804` | u16 LE; White 2 US: `0x02115AC4`        |

These were sourced from community RAM-map documentation for Gen 5 games and
validated against the battle struct layout used by the Pokémon game engine.

#### Customising the overlay

Edit the `CONFIG` table near the top of `nuzlocke.lua`:

| Key            | Default | Description                              |
|----------------|---------|------------------------------------------|
| `OVERLAY_X`    | `2`     | Left edge of overlay (pixels)            |
| `OVERLAY_Y`    | `2`     | Top edge of overlay (pixels)             |
| `POST_THROTTLE`| `60`    | Frames between party-update POSTs        |
| `API_BASE`     | `http://localhost:5001` | Base URL of the .NET API  |

Type colours are defined in the `TYPE_COLORS` table. RGB values approximate the
official game type-badge palette.

---

### `NuzlockeTracker.Api` — ASP.NET Core 8 Web API

Minimal-API style, listening on `http://localhost:5001`.

#### Endpoints

| Method | Path                        | Description                                         |
|--------|-----------------------------|-----------------------------------------------------|
| POST   | `/api/nuzlocke/party`       | Update current party state (from Lua, ~1/s)         |
| POST   | `/api/nuzlocke/catch`       | Record a new catch; checks Nuzlocke duplicate rule  |
| GET    | `/api/nuzlocke/state`       | Full run state: party + all catches + route table   |
| GET    | `/api/nuzlocke/catches`     | All `CatchRecord` rows ordered by timestamp         |

#### Nuzlocke duplicate-route rule

`POST /catch` returns **409 Conflict** if `RouteStatus.IsUsed` is already `true`
for the submitted `mapId`. The catch is not written to the database or Sheets.

#### Graceful Sheets degradation

If Google Sheets is unreachable or unconfigured, `POST /catch` still saves to
SQLite and returns **207 Multi-Status** with a `warning` field explaining the
failure. The run data is never lost.

#### Data storage

A SQLite database (`nuzlocke.db`) is created automatically on first run via EF
Core migrations. It holds two tables:

- **`CatchRecords`** — one row per caught Pokémon.
- **`RouteStatuses`** — one row per route, tracking whether an encounter slot
  has been used.

---

### Google Sheets Integration

Two sheets are maintained in the target spreadsheet:

**`Catches`**

| Timestamp | Route | Species ID | Nickname | Level | Type 1 | Type 2 |
|-----------|-------|-----------|---------|-------|--------|--------|

**`Routes`**

| Route Name | Status | Pokémon Nickname |
|------------|--------|-----------------|

Both sheets are created automatically if they don't exist. The `Routes` sheet is
upserted (not appended) to keep each route's row current.

---

## Quick start

See [`SETUP.md`](SETUP.md) for the full step-by-step setup guide including
Google Cloud configuration.

```bash
# 1. Start the API
cd NuzlockeTracker.Api
dotnet run

# 2. Open BizHawk, load Pokémon Black 2 (US)
# 3. Tools → Lua Console → Open Script → nuzlocke.lua
# 4. The overlay appears immediately; catches are tracked automatically.
```

---

## Extending to other Gen 5 games

The Lua script and API are written with extensibility in mind:

- **White 2 US**: Change the five `CONFIG` addresses in `nuzlocke.lua` to the
  White 2 values noted in the comments. No other changes required.
- **Black / White 1**: The battle-struct layout is identical. Only the base
  addresses differ. Community RAM maps list the BW1 equivalents.
- **HeartGold / SoulSilver**: Different core (ARM9 NDS), different struct layout.
  The type lookup table and map name table would need replacement but the overlay
  rendering and HTTP logic are reusable.

---

## Repository structure

```
/
├── .gitignore
├── README.md
├── SETUP.md
├── nuzlocke.lua                         ← BizHawk Lua script
└── NuzlockeTracker.Api/
    ├── NuzlockeTracker.Api.csproj
    ├── Program.cs
    ├── appsettings.json
    ├── appsettings.Development.json
    ├── Models/
    │   ├── CatchEventDto.cs
    │   ├── CatchRecord.cs
    │   ├── PartyUpdateDto.cs
    │   ├── PokemonSlotDto.cs
    │   └── RouteStatus.cs
    ├── Data/
    │   └── NuzlockeDbContext.cs
    ├── Services/
    │   ├── IGoogleSheetsService.cs
    │   ├── GoogleSheetsService.cs
    │   ├── INuzlockeStateService.cs
    │   └── NuzlockeStateService.cs
    ├── Endpoints/
    │   ├── CatchEndpoints.cs
    │   └── PartyEndpoints.cs
    ├── Migrations/
    └── secrets/                         ← gitignored; place key here
        └── .gitkeep
```
