# Setup Guide

This guide walks through every step needed to get the Nuzlocke Tracker running
from scratch.

---

## Prerequisites

| Tool               | Version    | Notes                                         |
|--------------------|-----------|-----------------------------------------------|
| .NET SDK           | 8.0+       | https://dotnet.microsoft.com/download         |
| BizHawk            | 2.9+       | https://tasvideos.org/BizHawk/ReleaseHistory  |
| DeSmuME NDS core   | bundled    | Included with BizHawk                         |
| Pokémon Black 2 ROM| US (IREO)  | NTR-IREO-USA; dump your own cartridge         |
| Google account     | any        | For Sheets integration                        |

---

## Part 1 — Google Cloud setup

### 1.1 Create a Google Cloud project

1. Go to [https://console.cloud.google.com](https://console.cloud.google.com).
2. Click **Select a project → New Project**.
3. Name it (e.g. `nuzlocke-tracker`) and click **Create**.

### 1.2 Enable the Google Sheets API

1. With your project selected, go to **APIs & Services → Library**.
2. Search for **Google Sheets API** and click **Enable**.

### 1.3 Create a service account

1. Go to **APIs & Services → Credentials → Create Credentials → Service Account**.
2. Fill in a name (e.g. `nuzlocke-sheets`) and click **Create and Continue**.
3. Skip the optional role and user access steps; click **Done**.
4. Click on the newly created service account.
5. Go to the **Keys** tab → **Add Key → Create new key → JSON**.
6. Download the JSON file. **Keep this file secret** — treat it like a password.

### 1.4 Create the target spreadsheet

1. Go to [https://sheets.google.com](https://sheets.google.com) and create a
   new blank spreadsheet.
2. Name it (e.g. `Nuzlocke Run Tracker`).
3. Copy the **spreadsheet ID** from the URL:
   ```
   https://docs.google.com/spreadsheets/d/SPREADSHEET_ID_IS_HERE/edit
   ```

### 1.5 Share the spreadsheet with the service account

1. In the spreadsheet, click **Share**.
2. Paste the service account's email address (found in the downloaded JSON as
   `"client_email"`, e.g. `nuzlocke-sheets@your-project.iam.gserviceaccount.com`).
3. Set the role to **Editor** and click **Send**.

---

## Part 2 — API configuration

### 2.1 Place the service account key

Copy the downloaded JSON key into:
```
NuzlockeTracker.Api/secrets/service-account.json
```

This path is listed in `.gitignore` — it will never be committed.

### 2.2 Set the spreadsheet ID

Open `NuzlockeTracker.Api/appsettings.json` and replace the placeholder:

```json
{
  "GoogleSheets": {
    "ServiceAccountKeyPath": "secrets/service-account.json",
    "SpreadsheetId": "PASTE_YOUR_SPREADSHEET_ID_HERE"
  }
}
```

### 2.3 Run the API

```bash
cd NuzlockeTracker.Api
dotnet run
```

On first launch:
- EF Core migrations run automatically, creating `nuzlocke.db`.
- The API starts listening on `http://localhost:5001`.
- You should see log output like:
  ```
  info: Program[0] Database ready. 0 existing catches loaded.
  info: Microsoft.Hosting.Lifetime[14] Now listening on: http://localhost:5001
  ```

If the Sheets credentials are missing or invalid the API will still start and
serve requests — Sheets pushes will silently fail and the catch endpoint will
return `207 Multi-Status` instead of `201 Created`.

---

## Part 3 — BizHawk Lua script

### 3.1 Locate the Lua folder

BizHawk stores user Lua scripts in `<BizHawk install folder>/Lua/`.

### 3.2 Copy the script

Copy `nuzlocke.lua` from this repository into the BizHawk `Lua/` folder.

### 3.3 Load the script

1. Open BizHawk and load your Pokémon Black 2 (US) ROM.
2. Go to **Tools → Lua Console**.
3. Click **Open Script** (folder icon).
4. Select `nuzlocke.lua`.
5. Click the **Play** button (green triangle) if the script is not already
   running.

You should see in the Lua Console output:
```
[NuzlockeTracker] Script loaded. Overlay active. API endpoint: http://localhost:5001
```

---

## Part 4 — Verification

### 4.1 Overlay visible

Start or load a Black 2 save. The overlay in the top-left corner should show
your party members with their nicknames, HP bars, levels, and type badges.

### 4.2 Map name updates

Walk between routes. The map name at the top of the overlay should update to
reflect the current area.

### 4.3 Catch detection

Encounter a wild Pokémon and catch it. Within a second you should see in the
Lua Console:
```
[NuzlockeTracker] Caught Flaaffy (180) on Route 6
```

The Google Sheets `Catches` tab will gain a new row, and `Routes` will show
that Route 6 is now `Used`.

### 4.4 Duplicate-route rejection

Attempt to catch a second Pokémon on the same route (via a test POST or a
second in-game catch on the same route). The API returns `409 Conflict` and
nothing is written to the database or Sheets.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
|---------|-------------|-----|
| Overlay shows no Pokémon | Wrong ROM region or Black 1 / White 2 ROM | Check ROM serial; use Black 2 US (IREO) |
| All species shown as `???` | Species ID reads 0 | Verify battle-struct base address; confirm DeSmuME core is active |
| HTTP calls failing silently | API not running | Run `dotnet run` in `NuzlockeTracker.Api/` |
| Catches not appearing in Sheets | Missing/invalid service account | Check `secrets/service-account.json` exists and is shared with the spreadsheet |
| `207 Multi-Status` on catch | Sheets unavailable | Check credentials; data is still saved to SQLite |
| `409 Conflict` on catch | Route already used this run | Expected Nuzlocke behaviour — one catch per route |

---

## Resetting a run

To start a fresh Nuzlocke run:

1. Stop the API.
2. Delete `NuzlockeTracker.Api/nuzlocke.db`.
3. Clear or archive the `Catches` and `Routes` sheets.
4. Restart the API — migrations re-create the empty database.
