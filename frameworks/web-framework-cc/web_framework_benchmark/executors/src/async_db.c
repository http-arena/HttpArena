#include <executors/executor.h>

#include <limits.h>

#include <web_framework_exception.h>

#ifdef __LINUX__
#include <unistd.h>
#else
#include <Windows.h>
#endif

typedef struct async_db
{
	database_t database;
	table_t table;
	sql_value_t* values;
	bool initialized;
} async_db_t;

static void initBuffer(size_t size, void* buffer);

static void callback(const char** columnNames, const sql_value_t* columnValues, size_t size, size_t index, void* buffer);

DEFINE_EXECUTOR(async_db_t, HEAVY_OPERATION_STATELESS_EXECUTOR)

DEFINE_EXECUTOR_INIT(async_db_t)
{
	async_db_t* self = (async_db_t*)executor;

	self->values = (sql_value_t*)malloc(3 * sizeof(sql_value_t));
	self->initialized = false;

	wf_create_sql_value(&(self->values[0]));
	wf_create_sql_value(&(self->values[1]));
	wf_create_sql_value(&(self->values[2]));
}

DEFINE_EXECUTOR_METHOD(async_db_t, GET_METHOD, request, response)
{
	static const char sqlQuery[] = "SELECT id, name, category, price, quantity, active, tags, rating_score, rating_count FROM items WHERE price BETWEEN $1 AND $2 LIMIT $3";

	async_db_t* self = (async_db_t*)executor;
	query_parameter_t* parameters;
	size_t size;
	sql_result_t result;
	json_object_t items;
	size_t items_size;
	json_builder_t builder;
	bool default_values[3];

	if (!self->initialized)
	{
		web_framework_exception_t exception = wf_construct_database_request(request, "benchmark", getenv("DATABASE_URL"), POSTGRES_DATABASE_IMPLEMENTATION_NAME, &self->database);

		if (exception)
		{
			printf("%s\n", wf_get_error_message(exception));

			wf_delete_web_framework_exception(exception);

#ifdef __LINUX__
			sleep(10);
#else
			Sleep(10000);
#endif

			wf_construct_database_request(request, "benchmark", getenv("DATABASE_URL"), POSTGRES_DATABASE_IMPLEMENTATION_NAME, &self->database);

			exception = NULL;
		}

		exception = wf_get_or_create_table(self->database, "items", "", &self->table);

		if (exception)
		{
			printf("%s\n", wf_get_error_message(exception));

			wf_delete_web_framework_exception(exception);
		}

		fflush(stdout);

		self->initialized = true;
	}

	wf_get_query_parameters(request, &parameters, &size);

	wf_create_json_builder(&builder);

	default_values[0] = true;
	default_values[1] = true;
	default_values[2] = true;

	for (size_t i = 0; i < size; i++)
	{
		int64_t value = atoi(parameters[i].value);

		if (!strcmp(parameters[i].key, "min"))
		{
			default_values[0] = false;

			wf_set_sql_value_int(self->values[0], value);
		}
		else if (!strcmp(parameters[i].key, "max"))
		{
			default_values[1] = false;

			wf_set_sql_value_int(self->values[1], value);
		}
		else if (!strcmp(parameters[i].key, "limit"))
		{
			default_values[2] = false;

			wf_set_sql_value_int(self->values[2], value);
		}
	}

	if (default_values[0])
	{
		wf_set_sql_value_int(self->values[0], 10);
	}

	if (default_values[1])
	{
		wf_set_sql_value_int(self->values[1], 50);
	}

	if (default_values[2])
	{
		wf_set_sql_value_int(self->values[2], 50);
	}

	wf_execute_query(self->table, sqlQuery, self->values, 3, &result);
	wf_iterate_sql_result(result, &initBuffer, &callback, &items);

	wf_size_json_object(&items, &items_size);

	wf_append_json_builder_object(builder, "items", &items);

	if (items_size == ULLONG_MAX)
	{
		wf_append_json_builder_integer(builder, "count", 0);
	}
	else
	{
		wf_append_json_builder_integer(builder, "count", items_size);
	}

	wf_set_json_body(response, builder);

	free(parameters);

	wf_delete_json_builder(builder);
	wf_delete_json_object(&items);
	wf_delete_sql_result(self->table, result);
}

void initBuffer(size_t size, void* buffer)
{
	json_object_t* data = (json_object_t*)buffer;

	wf_create_json_object(data);
}

void callback(const char** columnNames, const sql_value_t* columnValues, size_t size, size_t index, void* buffer)
{
	json_object_t* array = (json_object_t*)buffer;
	json_object_t object;

	wf_emplace_json_object(array, &object);

	for (size_t i = 0; i < size; i++)
	{
		sql_value_type_t type;
		json_object_t temp;

		wf_get_sql_value_type(columnValues[i], &type);

		if (type == INT_TYPE)
		{
			int64_t result;

			wf_get_sql_value_int(columnValues[i], &result);

			if (!strcmp(columnNames[i], "rating_score"))
			{
				json_object_t score;

				wf_assign_or_get_json_object(&object, "rating", &temp);
				wf_assign_or_get_json_object(&temp, "score", &score);

				wf_set_json_object_integer(&score, result);
			}
			else if (!strcmp(columnNames[i], "rating_count"))
			{
				json_object_t count;

				wf_assign_or_get_json_object(&object, "rating", &temp);
				wf_assign_or_get_json_object(&temp, "count", &count);

				wf_set_json_object_integer(&count, result);
			}
			else
			{
				wf_assign_or_get_json_object(&object, columnNames[i], &temp);

				wf_set_json_object_integer(&temp, result);
			}
		}
		else if (type == STRING_TYPE)
		{
			char* result;

			wf_get_sql_value_string(columnValues[i], &result);

			wf_assign_or_get_json_object(&object, columnNames[i], &temp);

			if (!strcmp(columnNames[i], "tags"))
			{
				json_parser_t parser;
				json_object_t parsedData;

				wf_create_json_parser_from_string(result, &parser);

				wf_get_json_parser_parsed_data(parser, &parsedData, true);

				wf_set_json_object_object(&temp, &parsedData);

				wf_delete_json_parser(parser);
			}
			else
			{
				wf_set_json_object_string(&temp, result);
			}
		}
		else if (type == BOOL_TYPE)
		{
			bool result;

			wf_assign_or_get_json_object(&object, columnNames[i], &temp);

			wf_get_sql_value_bool(columnValues[i], &result);

			if (!strcmp(columnNames[i], "active"))
			{
				wf_set_json_object_boolean(&temp, result);
			}
		}
	}
}
