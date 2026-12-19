namespace Executors;

using Framework;
using Framework.Databases;
using Framework.Utility;
using System.Text.Json;

public class AsyncDb : HeavyOperationStatelessExecutor
{
	private Table? table;

	public override void Init(ExecutorSettings settings)
	{
		try
		{
			table = settings.ConstructDatabase<PostgresDatabase>("benchmark", Environment.GetEnvironmentVariable("DATABASE_URL")!).GetOrCreateTable("items", "");
		}
		catch (Exception)
		{
			Thread.Sleep(TimeSpan.FromSeconds(10));

			table = settings.ConstructDatabase<PostgresDatabase>("benchmark", Environment.GetEnvironmentVariable("DATABASE_URL")!).GetOrCreateTable("items", "");

			throw;
		}
	}

	public override void DoGet(HttpRequest request, HttpResponse response)
	{
		const string sqlQuery = "SELECT id, name, category, price, quantity, active, tags, rating_score, rating_count FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3";

		IDictionary<string, string> queryParameters = request.GetQueryParameters();
		int min = 10;
		int max = 50;
		int limit = 50;

		if (queryParameters.TryGetValue("min", out string? overrideMin))
		{
			min = int.Parse(overrideMin);
		}

		if (queryParameters.TryGetValue("max", out string? overrideMax))
		{
			max = int.Parse(overrideMax);
		}

		if (queryParameters.TryGetValue("limit", out string? overrideLimit))
		{
			limit = int.Parse(overrideLimit);
		}

		SqlResult result = table!.ExecuteQuery(sqlQuery, WebFrameworkUtility.MakeSqlValues(min, max, limit));
		List<object> items = [];

		foreach (var row in result)
		{
			using JsonDocument document = JsonDocument.Parse(row["tags"].GetValue<string>());

			items.Add
			(
				new
				{
					id = row["id"].GetValue<int>(),
					name = row["name"].GetValue<string>(),
					category = row["category"].GetValue<string>(),
					price = row["price"].GetValue<int>(),
					quantity = row["quantity"].GetValue<int>(),
					active = row["active"].GetValue<bool>(),
					tags = document.RootElement.Clone(),
					rating = new
					{
						score = row["rating_score"].GetValue<int>(),
						count = row["rating_count"].GetValue<int>()
					}
				}
			);
		}

		response.SetBody
		(
			new
			{
				items,
				count = items.Count,
			}
		);
	}
}
