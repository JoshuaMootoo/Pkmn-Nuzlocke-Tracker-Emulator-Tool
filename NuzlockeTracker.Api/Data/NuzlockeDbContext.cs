using Microsoft.EntityFrameworkCore;
using NuzlockeTracker.Api.Models;

namespace NuzlockeTracker.Api.Data;

public class NuzlockeDbContext(DbContextOptions<NuzlockeDbContext> options) : DbContext(options)
{
    public DbSet<CatchRecord>  CatchRecords  => Set<CatchRecord>();
    public DbSet<RouteStatus>  RouteStatuses => Set<RouteStatus>();

    protected override void OnModelCreating(ModelBuilder modelBuilder)
    {
        modelBuilder.Entity<RouteStatus>()
            .HasKey(r => r.MapId);

        modelBuilder.Entity<CatchRecord>()
            .Property(c => c.Id)
            .ValueGeneratedOnAdd();
    }
}
