using Google.Apis.Auth.OAuth2;
using Google.Apis.Services;
using Google.Apis.Sheets.v4;
using Google.Apis.Sheets.v4.Data;
using NuzlockeTracker.Api.Models;

namespace NuzlockeTracker.Api.Services;

public sealed class GoogleSheetsService : IGoogleSheetsService
{
    private const string CatchesSheetName = "Catches";
    private const string RoutesSheetName  = "Routes";

    private static readonly string[] CatchesHeader =
        ["Timestamp", "Route", "Species ID", "Nickname", "Level", "Type 1", "Type 2"];

    private static readonly string[] RoutesHeader =
        ["Route Name", "Status", "Pokémon Nickname"];

    private readonly ILogger<GoogleSheetsService> _logger;
    private readonly string _spreadsheetId;
    private readonly SheetsService? _sheets;

    public GoogleSheetsService(IConfiguration config, ILogger<GoogleSheetsService> logger)
    {
        _logger        = logger;
        _spreadsheetId = config["GoogleSheets:SpreadsheetId"] ?? "";

        var keyPath = config["GoogleSheets:ServiceAccountKeyPath"];
        if (string.IsNullOrWhiteSpace(keyPath) || !File.Exists(keyPath))
        {
            _logger.LogWarning(
                "Google Sheets service account key not found at '{Path}'. Sheets integration disabled.",
                keyPath);
            return;
        }

        try
        {
            using var stream = File.OpenRead(keyPath);
            var credential  = GoogleCredential
                .FromStream(stream)
                .CreateScoped(SheetsService.Scope.Spreadsheets);

            _sheets = new SheetsService(new BaseClientService.Initializer
            {
                HttpClientInitializer = credential,
                ApplicationName       = "NuzlockeTracker",
            });
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Failed to initialise Google Sheets client.");
        }
    }

    public async Task AppendCatchAsync(CatchEventDto catchEvent, CancellationToken ct = default)
    {
        if (_sheets is null) return;

        await EnsureSheetExistsAsync(CatchesSheetName, CatchesHeader, ct);

        var row = new List<object>
        {
            catchEvent.Timestamp.ToString("o"),
            catchEvent.MapName,
            catchEvent.SpeciesId,
            catchEvent.Nickname,
            catchEvent.Level,
            catchEvent.Type1,
            catchEvent.Type2 ?? "",
        };

        var body = new ValueRange { Values = [row] };
        var req  = _sheets.Spreadsheets.Values.Append(body, _spreadsheetId, $"{CatchesSheetName}!A:G");
        req.ValueInputOption = SpreadsheetsResource.ValuesResource.AppendRequest.ValueInputOptionEnum.RAW;

        try
        {
            await req.ExecuteAsync(ct);
            _logger.LogInformation("Appended catch row for {Nickname} to Sheets.", catchEvent.Nickname);
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Failed to append catch row to Google Sheets.");
            throw;
        }
    }

    public async Task UpsertRouteStatusAsync(RouteStatus route, CancellationToken ct = default)
    {
        if (_sheets is null) return;

        await EnsureSheetExistsAsync(RoutesSheetName, RoutesHeader, ct);

        // Find existing row for this route, if any.
        int? existingRowIndex = await FindRouteRowAsync(route.MapName, ct);

        var rowValues = new List<object>
        {
            route.MapName,
            route.IsUsed ? "Used" : "Available",
            route.CaughtNickname ?? "",
        };

        if (existingRowIndex.HasValue)
        {
            // Update in-place.
            var range = $"{RoutesSheetName}!A{existingRowIndex.Value}:C{existingRowIndex.Value}";
            var body  = new ValueRange { Values = [rowValues] };
            var req   = _sheets.Spreadsheets.Values.Update(body, _spreadsheetId, range);
            req.ValueInputOption = SpreadsheetsResource.ValuesResource.UpdateRequest.ValueInputOptionEnum.RAW;
            try { await req.ExecuteAsync(ct); }
            catch (Exception ex) { _logger.LogError(ex, "Failed to update Routes row in Sheets."); throw; }
        }
        else
        {
            // Append new row.
            var body = new ValueRange { Values = [rowValues] };
            var req  = _sheets.Spreadsheets.Values.Append(body, _spreadsheetId, $"{RoutesSheetName}!A:C");
            req.ValueInputOption = SpreadsheetsResource.ValuesResource.AppendRequest.ValueInputOptionEnum.RAW;
            try { await req.ExecuteAsync(ct); }
            catch (Exception ex) { _logger.LogError(ex, "Failed to append Routes row in Sheets."); throw; }
        }
    }

    // ── Private helpers ──────────────────────────────────────────────────────

    private async Task EnsureSheetExistsAsync(string sheetName, string[] header, CancellationToken ct)
    {
        try
        {
            var spreadsheet = await _sheets!.Spreadsheets.Get(_spreadsheetId).ExecuteAsync(ct);
            var exists      = spreadsheet.Sheets.Any(s => s.Properties.Title == sheetName);

            if (!exists)
            {
                // Add the sheet.
                var addRequest = new BatchUpdateSpreadsheetRequest
                {
                    Requests =
                    [
                        new Request
                        {
                            AddSheet = new AddSheetRequest
                            {
                                Properties = new SheetProperties { Title = sheetName }
                            }
                        }
                    ]
                };
                await _sheets.Spreadsheets.BatchUpdate(addRequest, _spreadsheetId).ExecuteAsync(ct);

                // Write header row.
                var headerRange = new ValueRange { Values = [header.Cast<object>().ToList()] };
                var headerReq   = _sheets.Spreadsheets.Values.Update(headerRange, _spreadsheetId, $"{sheetName}!A1");
                headerReq.ValueInputOption = SpreadsheetsResource.ValuesResource.UpdateRequest.ValueInputOptionEnum.RAW;
                await headerReq.ExecuteAsync(ct);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Failed to ensure sheet '{Sheet}' exists.", sheetName);
            throw;
        }
    }

    private async Task<int?> FindRouteRowAsync(string mapName, CancellationToken ct)
    {
        try
        {
            var req    = _sheets!.Spreadsheets.Values.Get(_spreadsheetId, $"{RoutesSheetName}!A:A");
            var result = await req.ExecuteAsync(ct);
            if (result.Values is null) return null;

            for (int i = 0; i < result.Values.Count; i++)
            {
                var row = result.Values[i];
                if (row.Count > 0 && row[0]?.ToString() == mapName)
                    return i + 1; // Sheets rows are 1-indexed
            }
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "Could not read Routes sheet to find existing row.");
        }
        return null;
    }
}
