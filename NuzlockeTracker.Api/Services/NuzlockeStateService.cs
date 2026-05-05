using NuzlockeTracker.Api.Models;

namespace NuzlockeTracker.Api.Services;

public sealed class NuzlockeStateService : INuzlockeStateService
{
    private readonly object _lock = new();
    private List<PokemonSlotDto> _currentParty = [];
    private string _currentMapName = "Unknown";
    private int _totalCatches;

    public IReadOnlyList<PokemonSlotDto> CurrentParty
    {
        get { lock (_lock) { return _currentParty.AsReadOnly(); } }
    }

    public string CurrentMapName
    {
        get { lock (_lock) { return _currentMapName; } }
    }

    public int TotalCatches
    {
        get { lock (_lock) { return _totalCatches; } }
    }

    // Called during startup to seed the catch count from the database.
    public void SetInitialCatchCount(int count)
    {
        lock (_lock) { _totalCatches = count; }
    }

    public void UpdateParty(PartyUpdateDto update)
    {
        lock (_lock)
        {
            _currentParty   = update.Party;
            _currentMapName = update.MapName;
        }
    }

    public void IncrementCatches()
    {
        lock (_lock) { _totalCatches++; }
    }
}
