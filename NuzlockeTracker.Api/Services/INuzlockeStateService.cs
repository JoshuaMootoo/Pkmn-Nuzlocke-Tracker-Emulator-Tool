using NuzlockeTracker.Api.Models;

namespace NuzlockeTracker.Api.Services;

public interface INuzlockeStateService
{
    IReadOnlyList<PokemonSlotDto> CurrentParty  { get; }
    string                        CurrentMapName { get; }
    int                           TotalCatches   { get; }

    void UpdateParty(PartyUpdateDto update);
    void IncrementCatches();
}
