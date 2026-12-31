using System.Text;
using System.Text.Json;

using genhttp.Infrastructure;

using GenHTTP.Modules.Webservices;

namespace genhttp.Tests;

public class AsyncDatabase
{

    // GET /async-db?min=&max=&limit= -> items with price in [min,max], fetched from Postgres via
    // ioxide.pg's per-reactor pool and returned as objects GenHTTP serializes ({ items, count }).
    [ResourceMethod]
    public async Task<ListWithCount<DatasetItem>> Compute(int min = 10, int max = 50, int limit = 50)
    {
        limit = Math.Clamp(limit, 1, 50);

        var items = new List<DatasetItem>(limit);

        // min/max/limit are int-typed (query-bound), so inline interpolation is injection-safe and
        // keeps a stable statement shape — matches the reference async-db endpoint.
        var sql = $"SELECT {Postgres.Columns} FROM items WHERE price BETWEEN {min} AND {max} LIMIT {limit}";

        await Postgres.Pool.QueryAsync(sql, default, row => items.Add(new DatasetItem
        {
            Id = Postgres.ParseInt(row.Field(0)),
            Name = Encoding.UTF8.GetString(row.Field(1)),
            Category = Encoding.UTF8.GetString(row.Field(2)),
            Price = Postgres.ParseInt(row.Field(3)),
            Quantity = Postgres.ParseInt(row.Field(4)),
            Active = row.Field(5).SequenceEqual("t"u8),
            Tags = JsonSerializer.Deserialize(row.Field(6), ModelContext.Default.ListString),
            Rating = new RatingInfo { Score = Postgres.ParseInt(row.Field(7)), Count = Postgres.ParseInt(row.Field(8)) },
        }));

        return new ListWithCount<DatasetItem>(items);
    }

}
