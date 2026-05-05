using NuzlockeTracker.Api.Models;

namespace NuzlockeTracker.Api.Services;

public interface IGoogleSheetsService
{
    Task AppendCatchAsync(CatchEventDto catchEvent, CancellationToken ct = default);
    Task UpsertRouteStatusAsync(RouteStatus route, CancellationToken ct = default);
}
