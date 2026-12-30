#include "AsyncDb.hpp"

#include <thread>
#include <chrono>

#include <Utility/WebFrameworkUtility.hpp>

namespace executors
{
	void AsyncDb::init(const framework::utility::ExecutorSettings& settings)
	{
		constructDatabase = false;
	}

	void AsyncDb::doGet(framework::HttpRequest& request, framework::HttpResponse& response)
	{
		constexpr std::string_view sqlQuery = "SELECT id, name, category, price, quantity, active, tags, rating_score, rating_count FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3";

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
				request.constructDatabase<framework::PostgresDatabase>("benchmark", databaseUrl).getOrCreateTable("items", "");
			}
			catch (const std::exception&)
			{
				using namespace std::chrono_literals;

				std::this_thread::sleep_for(10s);

				request.constructDatabase<framework::PostgresDatabase>("benchmark", databaseUrl).getOrCreateTable("items", "");
			}

			constructDatabase = true;
		}

		const std::unordered_map<std::string, std::string>& queryParameters = request.getQueryParameters();
		framework::Table table = request.getOrCreateTable<framework::PostgresDatabase>("benchmark", "items", "");
		int64_t min = 10;
		int64_t max = 50;
		int64_t limit = 50;

		if (auto it = queryParameters.find("min"); it != queryParameters.end())
		{
			min = std::stoll(it->second);
		}

		if (auto it = queryParameters.find("max"); it != queryParameters.end())
		{
			max = std::stoll(it->second);
		}

		if (auto it = queryParameters.find("limit"); it != queryParameters.end())
		{
			limit = std::stoll(it->second);
		}

		framework::SqlResult result = table.execute(sqlQuery, framework::utility::database::makeSqlValues(min, max, limit));
		framework::JsonBuilder builder;
		std::vector<framework::JsonObject> items;

		for (const framework::SqlResult::Row& row : result)
		{
			framework::JsonObject item;

			item["id"] = row.at("id").get<int64_t>();
			item["name"] = row.at("name").get<std::string>();
			item["category"] = row.at("category").get<std::string>();
			item["price"] = row.at("price").get<int64_t>();
			item["quantity"] = row.at("quantity").get<int64_t>();
			item["active"] = row.at("active").get<bool>();
			item["tags"] = framework::JsonParser(row.at("tags").get<std::string>()).getParsedData();

			{
				framework::JsonObject rating;

				rating["score"] = row.at("rating_score").get<int64_t>();
				rating["count"] = row.at("rating_count").get<int64_t>();

				item["rating"] = std::move(rating);
			}

			items.emplace_back(std::move(item));
		}

		builder["items"] = std::move(items);
		builder["count"] = result.size();

		response.setBody(builder);
	}

	DEFINE_EXECUTOR(AsyncDb);
}
