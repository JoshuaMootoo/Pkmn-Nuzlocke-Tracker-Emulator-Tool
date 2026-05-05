using Microsoft.EntityFrameworkCore;
using NuzlockeTracker.Api.Data;
using NuzlockeTracker.Api.Models;
using NuzlockeTracker.Api.Services;

namespace NuzlockeTracker.Api.Endpoints;

public static class CatchEndpoints
{
    public static RouteGroupBuilder MapCatchEndpoints(this RouteGroupBuilder group)
    {
        group.MapPost("/catch", HandleCatch);
        return group;
    }

    private static async Task<IResult> HandleCatch(
        CatchEventDto         dto,
        NuzlockeDbContext      db,
        INuzlockeStateService  stateService,
        IGoogleSheetsService   sheets,
        ILogger<CatchEndpoints> logger,
        CancellationToken      ct)
    {
        // 1. Check whether this route already has a catch.
        var existing = await db.RouteStatuses
            .FirstOrDefaultAsync(r => r.MapId == dto.MapId, ct);

        if (existing is { IsUsed: true })
        {
            return Results.Conflict(new
            {
                message = $"Route '{dto.MapName}' (ID {dto.MapId}) already has a catch recorded " +
                          $"({existing.CaughtNickname}). Nuzlocke rule: one encounter per route.",
            });
        }

        // 2. Persist to SQLite.
        var record = new CatchRecord
        {
            MapId     = dto.MapId,
            MapName   = dto.MapName,
            SpeciesId = dto.SpeciesId,
            Nickname  = dto.Nickname,
            Level     = dto.Level,
            Type1     = dto.Type1,
            Type2     = dto.Type2,
            Timestamp = dto.Timestamp == default ? DateTime.UtcNow : dto.Timestamp,
        };

        db.CatchRecords.Add(record);

        var routeStatus = existing ?? new RouteStatus { MapId = dto.MapId, MapName = dto.MapName };
        routeStatus.IsUsed         = true;
        routeStatus.CaughtNickname = dto.Nickname;

        if (existing is null)
            db.RouteStatuses.Add(routeStatus);
        else
            db.RouteStatuses.Update(routeStatus);

        await db.SaveChangesAsync(ct);

        // 3. Update in-memory state.
        stateService.IncrementCatches();

        // 4. Push to Google Sheets; degrade gracefully if unavailable.
        string? sheetsWarning = null;
        try
        {
            await sheets.AppendCatchAsync(dto, ct);
            await sheets.UpsertRouteStatusAsync(routeStatus, ct);
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Google Sheets update failed for catch {Nickname}; SQLite record saved.", dto.Nickname);
            sheetsWarning = "Catch saved to database but Google Sheets update failed: " + ex.Message;
        }

        if (sheetsWarning is not null)
        {
            return Results.Json(
                new { record, warning = sheetsWarning },
                statusCode: StatusCodes.Status207MultiStatus);
        }

        return Results.Created($"/api/nuzlocke/catches/{record.Id}", record);
    }
}
