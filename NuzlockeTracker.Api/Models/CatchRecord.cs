namespace NuzlockeTracker.Api.Models;

public class CatchRecord
{
    public int      Id        { get; set; }
    public int      MapId     { get; set; }
    public string   MapName   { get; set; } = "";
    public int      SpeciesId { get; set; }
    public string   Nickname  { get; set; } = "";
    public int      Level     { get; set; }
    public string   Type1     { get; set; } = "";
    public string?  Type2     { get; set; }
    public DateTime Timestamp { get; set; }
}
