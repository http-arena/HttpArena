#include <executors/executor.h>

#ifdef __LINUX__
#include <unistd.h>
#else
#include <Windows.h>
#endif

typedef struct fortunes
{
	database_t database;
	table_t table;
	bool initialized;
} fortunes_t;

typedef struct row
{
	int64_t id;
	char* message;
} row_t;

typedef struct fortune_data
{
	size_t size;
	row_t* rows;
} fortune_data_t;

static void initBuffer(size_t size, void* buffer);

static void callback(const char** columnNames, const sql_value_t* columnValues, size_t size, size_t index, void* buffer);

static int compare(void const* left, void const* right);

static json_object_t create_arguments(fortune_data_t data);

void deleter(char* data);

char* insert_table_start(json_object_t arguments);

char* insert_table_header(json_object_t arguments);

char* fortunes_insert(json_object_t arguments);

char* insert_table_end(json_object_t arguments);

void escape_html(char** str);

DEFINE_EXECUTOR(fortunes_t, HEAVY_OPERATION_STATELESS_EXECUTOR)

DEFINE_EXECUTOR_INIT(fortunes_t)
{
	fortunes_t* self = (fortunes_t*)executor;

	self->initialized = false;

	wf_register_dynamic_function_executor_settings(settings, "insertTableStart", insert_table_start, NULL);
	wf_register_dynamic_function_executor_settings(settings, "insertTableHeader", insert_table_header, NULL);
	wf_register_dynamic_function_executor_settings(settings, "fortunesInsert", fortunes_insert, deleter);
	wf_register_dynamic_function_executor_settings(settings, "insertTableEnd", insert_table_end, NULL);
}

DEFINE_EXECUTOR_METHOD(fortunes_t, GET_METHOD, request, response)
{
	static const char sqlQuery[] = "SELECT id, message FROM fortune";

	fortunes_t* self = (fortunes_t*)executor;
	sql_result_t result;
	fortune_data_t data =
	{
		.rows = NULL,
		.size = 0
	};

	if (!self->initialized)
	{
		web_framework_exception_t exception = wf_construct_database_request(request, "benchmark", getenv("DATABASE_URL"), POSTGRES_DATABASE_IMPLEMENTATION_NAME, &self->database);

		if (exception)
		{
			wf_delete_web_framework_exception(exception);

#ifdef __LINUX__
			sleep(10);
#else
			Sleep(10000);
#endif

			wf_construct_database_request(request, "benchmark", getenv("DATABASE_URL"), POSTGRES_DATABASE_IMPLEMENTATION_NAME, &self->database);
		}

		wf_get_or_create_table(self->database, "fortune", NULL, &self->table);

		self->initialized = true;
	}

	wf_execute_query(self->table, sqlQuery, NULL, 0, &result);
	wf_iterate_sql_result(result, &initBuffer, &callback, &data);

	data.rows[data.size - 1].id = 0;
	data.rows[data.size - 1].message = "Additional fortune added at request time.";

	qsort(data.rows, data.size, sizeof(row_t), &compare);

	json_object_t arguments = create_arguments(data);

	wf_add_http_response_header(response, "Content-Type", "text/html; charset=utf-8");

	wf_send_dynamic_file(request, "fortunes.wfdp", response, &arguments, "");

	wf_delete_sql_result(self->table, result);
	wf_delete_json_object(&arguments);

	for (size_t i = 0; i < data.size; i++)
	{
		if (!strcmp(data.rows[i].message, "Additional fortune added at request time."))
		{
			continue;
		}

		free(data.rows[i].message);
	}

	free(data.rows);
}

void initBuffer(size_t size, void* buffer)
{
	fortune_data_t* data = (fortune_data_t*)buffer;

	data->size = size + 1;
	data->rows = malloc(sizeof(row_t) * data->size);
}

void callback(const char** columnNames, const sql_value_t* columnValues, size_t size, size_t index, void* buffer)
{
	fortune_data_t* data = (fortune_data_t*)buffer;

	for (size_t i = 0; i < size; i++)
	{
		sql_value_type_t type;

		wf_get_sql_value_type(columnValues[i], &type);

		if (type == INT_TYPE)
		{
			wf_get_sql_value_int(columnValues[i], &data->rows[index].id);
		}
		else if (type == STRING_TYPE)
		{
			char* temp = NULL;

			wf_get_sql_value_string(columnValues[i], &temp);

			size_t size = strlen(temp);

			data->rows[index].message = malloc(size + 1);
			data->rows[index].message[size] = '\0';

			memcpy(data->rows[index].message, temp, size);

			escape_html(&data->rows[index].message);
		}
	}
}

int compare(void const* left, void const* right)
{
	const row_t* left_row = (const row_t*)left;
	const row_t* right_row = (const row_t*)right;

	return strcmp(left_row->message, right_row->message);
}

json_object_t create_arguments(fortune_data_t data)
{
	json_object_t arguments;
	json_object_t for_arguments;
	json_object_t fortunes_arguments;

	wf_create_json_object(&arguments);
	wf_assign_or_get_json_object(&arguments, "@for", &for_arguments);
	wf_assign_or_get_json_object(&arguments, "@fortunesInsert", &fortunes_arguments);

	{
		json_object_t end;

		wf_assign_or_get_json_object(&for_arguments, "end", &end);

		wf_set_json_object_integer(&end, (int64_t)data.size);
	}

	{
		json_object_t rows;

		wf_assign_or_get_json_object(&fortunes_arguments, "rows", &rows);

		wf_set_json_object_integer(&rows, (int64_t)data.rows);
	}

	return arguments;
}

void deleter(char* data)
{
	free(data);
}

char* insert_table_start(json_object_t arguments)
{
	return "<table>";
}

char* insert_table_header(json_object_t arguments)
{
	return "<tr><th>id</th><th>message</th></tr>";
}

char* fortunes_insert(json_object_t arguments)
{
	json_object_t data;
	json_object_t index;
	json_object_t rows;
	int64_t current_index;
	int64_t temp;
	row_t* rows_pointer;
	size_t size = 256;
	char* result = calloc(size, sizeof(char));

	wf_assign_or_get_json_object(&arguments, "@fortunesInsert", &data);
	wf_assign_or_get_json_object(&data, "currentIndex", &index);
	wf_assign_or_get_json_object(&data, "rows", &rows);

	wf_get_json_object_integer(&index, &current_index);
	wf_get_json_object_integer(&rows, &temp);

	rows_pointer = (row_t*)temp;

	snprintf(result, size, "<tr><td>%d</td><td>%s</td></tr>", (int)rows_pointer[current_index].id, rows_pointer[current_index].message);

	return result;
}

char* insert_table_end(json_object_t arguments)
{
	return "</table>";
}

void escape_html(char** str)
{
	if (!str || !*str)
	{
		return;
	}

	size_t len = strlen(*str);
	size_t count = 0;

	for (size_t i = 0; i < len; ++i)
	{
		if ((*str)[i] == '<' || (*str)[i] == '>')
		{
			++count;
		}
	}

	if (count == 0)
	{
		return;
	}

	char* result = realloc(*str, len + count * 3 + 1);

	if (!result)
	{
		return;
	}

	*str = result;

	size_t src = len;
	size_t dst = len + count * 3;

	result[dst] = '\0';

	while (src > 0)
	{
		char c = result[--src];

		if (c == '<' || c == '>')
		{
			result[--dst] = ';';
			result[--dst] = c == '<' ? 't' : 't';
			result[--dst] = c == '<' ? 'l' : 'g';
			result[--dst] = '&';
		}
		else
		{
			result[--dst] = c;
		}
	}
}
