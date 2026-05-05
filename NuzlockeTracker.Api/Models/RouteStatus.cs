namespace NuzlockeTracker.Api.Models;

public class RouteStatus
{
    public int     MapId           { get; set; }   // PK
    public string  MapName         { get; set; } = "";
    public bool    IsUsed          { get; set; }
    public string? CaughtNickname  { get; set; }
}
