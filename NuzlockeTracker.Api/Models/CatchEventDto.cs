namespace NuzlockeTracker.Api.Models;

public record CatchEventDto(
    int      MapId,
    string   MapName,
    int      SpeciesId,
    string   Nickname,
    int      Level,
    string   Type1,
    string?  Type2,
    DateTime Timestamp
);
