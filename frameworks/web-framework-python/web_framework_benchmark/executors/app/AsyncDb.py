import json
from time import sleep

from typing import Dict, List, Any

from web_framework_api import *


class AsyncDb(HeavyOperationStatelessExecutor):
    def __init__(self):
        super().__init__()

        self._table: Table

    def init(self, settings: ExecutorSettings) -> None:
        url = os.getenv("DATABASE_URL")

        if url is None:
            raise Exception("No DATABASE_URL")

        try:
            self._table = settings.construct_database("benchmark", url, PostgresDatabase).get_or_create_table("items",
                                                                                                              "")
        except:
            sleep(10)

            self._table = settings.construct_database("benchmark", url, PostgresDatabase).get_or_create_table("items",
                                                                                                              "")

    def do_get(self, request: HttpRequest, response: HttpResponse) -> None:
        sql_query = "SELECT id, name, category, price, quantity, active, tags, rating_score, rating_count FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3"

        query_parameters = request.get_query_parameters()
        min = 10
        max = 50
        limit = 50

        if "min" in query_parameters:
            min = int(query_parameters["min"])
        if "max" in query_parameters:
            max = int(query_parameters["max"])
        if "limit" in query_parameters:
            limit = int(query_parameters["limit"])

        result = self._table.execute(sql_query, make_sql_values(min, max, limit))
        items: List[Dict[str, Any]] = []

        for row in result:
            items.append({
                "id": row["id"].get_as_int(),
                "name": row["name"].get_as_string(),
                "category": row["category"].get_as_string(),
                "price": row["price"].get_as_int(),
                "quantity": row["quantity"].get_as_int(),
                "active": row["active"].get_as_bool(),
                "tags": json.loads(row["tags"].get_as_string()),
                "rating": {
                    "score": row["rating_score"].get_as_int(),
                    "count": row["rating_count"].get_as_int()
                }
            })

        response.set_body({
            "items": items,
            "count": len(items)
        })
