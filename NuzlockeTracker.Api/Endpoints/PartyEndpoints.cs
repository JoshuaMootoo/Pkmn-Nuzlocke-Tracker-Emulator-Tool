using NuzlockeTracker.Api.Data;
using NuzlockeTracker.Api.Models;
using NuzlockeTracker.Api.Services;
using Microsoft.EntityFrameworkCore;

namespace NuzlockeTracker.Api.Endpoints;

public static class PartyEndpoints
{
    public static RouteGroupBuilder MapPartyEndpoints(this RouteGroupBuilder group)
    {
        group.MapPost("/party",  HandlePartyUpdate);
        group.MapGet("/state",   HandleGetState);
        group.MapGet("/catches", HandleGetCatches);
        return group;
    }

    private static IResult HandlePartyUpdate(
        PartyUpdateDto       dto,
        INuzlockeStateService state)
    {
        state.UpdateParty(dto);

        return Results.Ok(new
        {
            mapName      = state.CurrentMapName,
            totalCatches = state.TotalCatches,
            faintedCount = state.CurrentParty.Count(p => p.CurrentHp == 0),
            partySize    = state.CurrentParty.Count,
        });
    }

    private static async Task<IResult> HandleGetState(
        INuzlockeStateService stateService,
        NuzlockeDbContext      db,
        CancellationToken      ct)
    {
        var catches = await db.CatchRecords
            .OrderBy(c => c.Timestamp)
            .ToListAsync(ct);

        var routes = await db.RouteStatuses
            .OrderBy(r => r.MapName)
            .ToListAsync(ct);

        return Results.Ok(new
        {
            currentMapName = stateService.CurrentMapName,
            party          = stateService.CurrentParty,
            totalCatches   = stateService.TotalCatches,
            catches,
            routes,
        });
    }

    private static async Task<IResult> HandleGetCatches(
        NuzlockeDbContext db,
        CancellationToken ct)
    {
        var catches = await db.CatchRecords
            .OrderBy(c => c.Timestamp)
            .ToListAsync(ct);

        return Results.Ok(catches);
    }
}
