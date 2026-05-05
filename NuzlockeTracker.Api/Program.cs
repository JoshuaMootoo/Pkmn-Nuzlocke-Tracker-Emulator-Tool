using Microsoft.EntityFrameworkCore;
using NuzlockeTracker.Api.Data;
using NuzlockeTracker.Api.Endpoints;
using NuzlockeTracker.Api.Services;

var builder = WebApplication.CreateBuilder(args);

// ── Services ─────────────────────────────────────────────────────────────────

builder.Services.AddDbContext<NuzlockeDbContext>(options =>
    options.UseSqlite(builder.Configuration.GetConnectionString("Default")
                      ?? "Data Source=nuzlocke.db"));

// NuzlockeStateService is a singleton holding the live in-memory run state.
builder.Services.AddSingleton<NuzlockeStateService>();
builder.Services.AddSingleton<INuzlockeStateService>(sp =>
    sp.GetRequiredService<NuzlockeStateService>());

builder.Services.AddSingleton<IGoogleSheetsService, GoogleSheetsService>();

// ── Build ─────────────────────────────────────────────────────────────────────

var app = builder.Build();

// ── Database migration and seed ───────────────────────────────────────────────

using (var scope = app.Services.CreateScope())
{
    var db = scope.ServiceProvider.GetRequiredService<NuzlockeDbContext>();
    db.Database.Migrate();

    // Seed the in-memory catch counter from the persisted database.
    var stateService = scope.ServiceProvider.GetRequiredService<NuzlockeStateService>();
    int existingCatches = db.CatchRecords.Count();
    stateService.SetInitialCatchCount(existingCatches);

    var logger = scope.ServiceProvider.GetRequiredService<ILogger<Program>>();
    logger.LogInformation("Database ready. {Count} existing catches loaded.", existingCatches);
}

// ── Endpoints ─────────────────────────────────────────────────────────────────

var api = app.MapGroup("/api/nuzlocke");
api.MapPartyEndpoints();
api.MapCatchEndpoints();

app.Run();
