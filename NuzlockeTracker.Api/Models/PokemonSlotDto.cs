namespace NuzlockeTracker.Api.Models;

public record PokemonSlotDto(
    int     Slot,
    int     SpeciesId,
    string  Nickname,
    int     Level,
    int     CurrentHp,
    int     MaxHp,
    int     Status,
    string  Type1,
    string? Type2
);
