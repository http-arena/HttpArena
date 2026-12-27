from time import sleep
from typing import Any, Dict, List

from web_framework_api import *


class InsertTableStart(DynamicFunction):
    def __call__(self, arguments: dict) -> str:
        return "<table>"


class InsertTableHeader(DynamicFunction):
    def __call__(self, arguments: dict) -> str:
        return "<tr><th>id</th><th>message</th></tr>"


class FortunesInsert(DynamicFunction):
    def __call__(self, arguments: dict) -> str:
        data: Dict[str, Any] = arguments["@fortunesInsert"]
        current_index = int(data["currentIndex"])
        rows: List[Dict[str, Any]] = data["rows"]

        return f"<tr><td>{rows[current_index]["id"]}</td><td>{rows[current_index]["message"]}</td></tr>"


class InsertTableEnd(DynamicFunction):
    def __call__(self, arguments: dict) -> str:
        return "</table>"


class Fortunes(HeavyOperationStatelessExecutor):
    def __init__(self):
        super().__init__()

        self._table: Table
        self._initialized = False

    def init(self, settings: ExecutorSettings) -> None:
        settings.register_dynamic_function("insertTableStart", InsertTableStart)
        settings.register_dynamic_function("insertTableHeader", InsertTableHeader)
        settings.register_dynamic_function("fortunesInsert", FortunesInsert)
        settings.register_dynamic_function("insertTableEnd", InsertTableEnd)

    def do_get(self, request: HttpRequest, response: HttpResponse) -> None:
        def escape_html(text: str) -> str:
            return text.replace("<", "&lt;").replace(">", "&gt;")

        if not self._initialized:
            url = os.getenv("DATABASE_URL")

            if url is None:
                raise Exception("No DATABASE_URL")

            try:
                self._table = request.construct_database("benchmark", url, PostgresDatabase).get_or_create_table(
                    "fortune",
                    "")
            except:
                sleep(10)

                self._table = request.construct_database("benchmark", url, PostgresDatabase).get_or_create_table(
                    "fortune",
                    "")

            self._initialized = True

        sql_query = "SELECT id, message FROM fortune"

        result = self._table.execute(sql_query)
        data: List[Dict[str, Any]] = []

        for row in result:
            data.append({
                "id": row["id"].get_as_int(),
                "message": escape_html(row["message"].get_as_string())
            })

        data.append({
            "id": 0,
            "message": "Additional fortune added at request time."
        })

        data.sort(key=lambda fortune: fortune["message"])

        arguments = {
            "@for": {
                "end": len(data)
            },
            "@fortunesInsert": {
                "rows": data
            }
        }

        response.add_header("Content-Type", "text/html; charset=utf-8")

        request.send_dynamic_file("fortunes.wfdp", response, arguments)
