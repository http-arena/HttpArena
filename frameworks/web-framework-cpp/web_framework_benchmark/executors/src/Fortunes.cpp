#include "Fortunes.hpp"

#include <thread>
#include <chrono>

class InsertTableStart : public framework::DynamicFunction
{
public:
	std::string operator ()(const framework::JsonObject& arguments) override;
};

class InsertTableHeader : public framework::DynamicFunction
{
public:
	std::string operator ()(const framework::JsonObject& arguments) override;
};

class FortunesInsert : public framework::DynamicFunction
{
public:
	std::string operator ()(const framework::JsonObject& arguments) override;
};

class InsertTableEnd : public framework::DynamicFunction
{
public:
	std::string operator ()(const framework::JsonObject& arguments) override;
};

struct FortuneData
{
	int64_t id;
	std::string message;
};

namespace executors
{
	void Fortunes::init(const framework::utility::ExecutorSettings& settings)
	{
		constructDatabase = false;

		settings.registerDynamicFunctionClass<InsertTableStart>("insertTableStart");
		settings.registerDynamicFunctionClass<InsertTableHeader>("insertTableHeader");
		settings.registerDynamicFunctionClass<FortunesInsert>("fortunesInsert");
		settings.registerDynamicFunctionClass<InsertTableEnd>("insertTableEnd");
	}

	void Fortunes::doGet(framework::HttpRequest& request, framework::HttpResponse& response)
	{
		constexpr std::string_view sqlQuery = "SELECT id, message FROM fortune";
		auto escapeHtml = [](std::string& message)
			{
				if (!message.contains("<") && !message.contains(">"))
				{
					return;
				}

				for (std::size_t i = 0; i < message.size(); ++i)
				{
					if (message[i] == '<')
					{
						message.replace(i, 1, "&lt;");

						i += 3;
					}
					else if (message[i] == '>')
					{
						message.replace(i, 1, "&gt;");

						i += 3;
					}
				}
			};

		if (!constructDatabase)
		{
			std::string databaseUrl;

#ifdef DATABASE_URL
			databaseUrl = DATABASE_URL;
#else
			databaseUrl = std::getenv("DATABASE_URL");
#endif

			try
			{
				request.constructDatabase<framework::PostgresDatabase>("benchmark", databaseUrl).getOrCreateTable("fortune", "");
			}
			catch (const std::exception&)
			{
				using namespace std::chrono_literals;

				std::this_thread::sleep_for(10s);

				request.constructDatabase<framework::PostgresDatabase>("benchmark", databaseUrl).getOrCreateTable("fortune", "");
			}

			constructDatabase = true;
		}

		framework::Table table = request.getOrCreateTable<framework::PostgresDatabase>("benchmark", "fortune", "");
		framework::SqlResult result = table.execute(sqlQuery);
		std::vector<FortuneData> data;
		framework::JsonObject arguments;

		for (const framework::SqlResult::Row& row : result)
		{
			std::string message = row.at("message").get<std::string>();

			escapeHtml(message);

			data.emplace_back(row.at("id").get<int64_t>(), std::move(message));
		}

		data.emplace_back(0, "Additional fortune added at request time.");

		std::ranges::sort(data, std::less<std::string>(), &FortuneData::message);

		arguments["@for"]["end"] = data.size();
		arguments["@fortunesInsert"]["rows"] = reinterpret_cast<size_t>(&data);

		response.addHeader("Content-Type", "text/html; charset=utf-8");

		request.sendDynamicFile("fortunes.wfdp", response, arguments);
	}

	DEFINE_EXECUTOR(Fortunes);
}

std::string InsertTableStart::operator()(const framework::JsonObject& arguments)
{
	return "<table>";
}

std::string InsertTableHeader::operator()(const framework::JsonObject& arguments)
{
	return "<tr><th>id</th><th>message</th></tr>";
}

std::string FortunesInsert::operator()(const framework::JsonObject& arguments)
{
	const framework::JsonObject& data = arguments["@fortunesInsert"];
	int64_t currentIndex = data["currentIndex"].get<int64_t>();
	const std::vector<FortuneData>& rows = *reinterpret_cast<std::vector<FortuneData>*>(data["rows"].get<int64_t>());

	return std::format("<tr><td>{}</td><td>{}</td></tr>", rows[currentIndex].id, rows[currentIndex].message);
}

std::string InsertTableEnd::operator ()(const framework::JsonObject& arguments)
{
	return "</table>";
}
