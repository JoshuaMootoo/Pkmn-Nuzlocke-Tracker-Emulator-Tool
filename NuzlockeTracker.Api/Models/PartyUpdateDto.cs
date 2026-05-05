namespace NuzlockeTracker.Api.Models;

public record PartyUpdateDto(
    int                  MapId,
    string               MapName,
    List<PokemonSlotDto> Party
);
