using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace NuzlockeTracker.Api.Migrations
{
    /// <inheritdoc />
    public partial class InitialCreate : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.CreateTable(
                name: "CatchRecords",
                columns: table => new
                {
                    Id        = table.Column<int>(type: "INTEGER", nullable: false)
                                     .Annotation("Sqlite:Autoincrement", true),
                    MapId     = table.Column<int>(type: "INTEGER", nullable: false),
                    MapName   = table.Column<string>(type: "TEXT", nullable: false),
                    SpeciesId = table.Column<int>(type: "INTEGER", nullable: false),
                    Nickname  = table.Column<string>(type: "TEXT", nullable: false),
                    Level     = table.Column<int>(type: "INTEGER", nullable: false),
                    Type1     = table.Column<string>(type: "TEXT", nullable: false),
                    Type2     = table.Column<string>(type: "TEXT", nullable: true),
                    Timestamp = table.Column<DateTime>(type: "TEXT", nullable: false),
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_CatchRecords", x => x.Id);
                });

            migrationBuilder.CreateTable(
                name: "RouteStatuses",
                columns: table => new
                {
                    MapId          = table.Column<int>(type: "INTEGER", nullable: false),
                    MapName        = table.Column<string>(type: "TEXT", nullable: false),
                    IsUsed         = table.Column<bool>(type: "INTEGER", nullable: false),
                    CaughtNickname = table.Column<string>(type: "TEXT", nullable: true),
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_RouteStatuses", x => x.MapId);
                });
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(name: "CatchRecords");
            migrationBuilder.DropTable(name: "RouteStatuses");
        }
    }
}
