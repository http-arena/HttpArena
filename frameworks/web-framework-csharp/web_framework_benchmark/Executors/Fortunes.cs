namespace Executors;

using Framework;
using Framework.Databases;
using System.Text.Json.Nodes;

public class InsertTableStart : IDynamicFunction
{
	public string Invoke(in JsonObject arguments)
	{
		return "<table>";
	}
}

public class InsertTableHeader : IDynamicFunction
{
	public string Invoke(in JsonObject arguments)
	{
		return "<tr><th>id</th><th>message</th></tr>";
	}
}

public class FortunesInsert : IDynamicFunction
{
	public string Invoke(in JsonObject arguments)
	{
		JsonObject data = arguments["@fortunesInsert"]!.AsObject();
		int currentIndex = data["currentIndex"]!.AsValue().GetValue<int>();
		JsonArray rows = data["rows"]!.AsArray();
		JsonObject row = rows[currentIndex]!.AsObject();

		return $"<tr><td>{row["id"]!.AsValue().GetValue<int>()}</td><td>{row["message"]!.AsValue().GetValue<string>()}</td></tr>";
	}
}

public class InsertTableEnd : IDynamicFunction
{
	public string Invoke(in JsonObject arguments)
	{
		return "</table>";
	}
}

struct FortuneData(int id, string message)
{
	public int id = id;
	public string message = message;
}

public class Fortunes : HeavyOperationStatelessExecutor
{
	private Table? table;

	public override void Init(ExecutorSettings settings)
	{
		settings.RegisterDynamicFunction<InsertTableStart>("insertTableStart");
		settings.RegisterDynamicFunction<InsertTableHeader>("insertTableHeader");
		settings.RegisterDynamicFunction<FortunesInsert>("fortunesInsert");
		settings.RegisterDynamicFunction<InsertTableEnd>("insertTableEnd");
	}

	public override void DoGet(HttpRequest request, HttpResponse response)
	{
		static string EscapeHtml(string message)
		{
			return message.Replace("<", "&lt;").Replace(">", "&gt;");
		}

		const string sqlQuery = "SELECT id, message FROM fortune";

		if (table == null)
		{
			try
			{
				table = request.ConstructDatabase<PostgresDatabase>("benchmark", Environment.GetEnvironmentVariable("DATABASE_URL")!).GetOrCreateTable("fortune", "");
			}
			catch (Exception)
			{
				Thread.Sleep(TimeSpan.FromSeconds(10));

				table = request.ConstructDatabase<PostgresDatabase>("benchmark", Environment.GetEnvironmentVariable("DATABASE_URL")!).GetOrCreateTable("fortune", "");

				throw;
			}
		}

		SqlResult result = table!.ExecuteQuery(sqlQuery);
		List<FortuneData> data = [];

		foreach (var row in result)
		{
			data.Add(new(row["id"].GetValue<int>(), EscapeHtml(row["message"].GetValue<string>())));
		}

		data.Add(new(0, "Additional fortune added at request time."));

		data.Sort((left, right) => left.message.CompareTo(right.message));

		JsonArray rows = [];

		foreach (var row in data)
		{
			rows.Add
			(
				new JsonObject()
				{
					["id"] = row.id,
					["message"] = row.message
				}
			);
		}

		JsonObject arguments = new()
		{
			["@for"] = new JsonObject()
			{
				["end"] = data.Count
			}
		};

		arguments["@fortunesInsert"] = new JsonObject()
		{
			["rows"] = rows
		};

		response.AddHeader("Content-Type", "text/html; charset=utf-8");

		request.SendDynamicFile("fortunes.wfdp", response, arguments);
	}
}
