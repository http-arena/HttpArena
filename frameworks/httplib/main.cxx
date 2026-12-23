#include <httplib/server.hpp>
#include <httplib/util/sleep.hpp>

#include <boost/asio/co_spawn.hpp>
#include <boost/asio/io_context.hpp>
#include <boost/asio/thread_pool.hpp>
#include <boost/json.hpp>
#include <boost/json/monotonic_resource.hpp>
#include <boost/json/serializer.hpp>
#include <boost/system/error_code.hpp>

#include <algorithm>
#include <atomic>
#include <charconv>
#include <chrono>
#include <cstdint>
#include <exception>
#include <fstream>
#include <iostream>
#include <memory>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

namespace
{
    namespace server = httplib::server;
    namespace asio = boost::asio;

    constexpr std::string_view dataset_path = "/data/dataset.json";
    constexpr std::string_view static_dir = "/data/static";
    constexpr std::string_view cert_path = "/certs/server.crt";
    constexpr std::string_view key_path = "/certs/server.key";

    bool
    parse_int64(std::string_view text, std::int64_t& value)
    {
        if (text.empty())
        {
            return false;
        }

        auto const* begin = text.data();
        auto const* end = begin + text.size();
        auto result = std::from_chars(begin, end, value);
        return result.ec == std::errc{} && result.ptr == end;
    }

    bool
    parse_int64_trimmed(std::string_view text, std::int64_t& value)
    {
        auto is_space = [](char c) {
            return c == ' ' || c == '\t' || c == '\r' || c == '\n';
        };
        while (!text.empty() && is_space(text.front()))
        {
            text.remove_prefix(1);
        }
        while (!text.empty() && is_space(text.back()))
        {
            text.remove_suffix(1);
        }
        return parse_int64(text, value);
    }

    std::int64_t
    parse_query_int(server::request& req, std::string const& key, std::int64_t fallback)
    {
        auto value = req.query_params().try_at<std::int64_t>(key);
        return value ? *value : fallback;
    }

    bool
    parse_query_int_strict(server::request& req, std::string const& key, std::int64_t& out)
    {
        auto value = req.query_params().try_at<std::int64_t>(key);
        if (!value)
        {
            return false;
        }
        out = *value;
        return true;
    }

    void
    transform_arrays(boost::json::value& value, std::uint64_t k)
    {
        if (value.is_array())
        {
            auto& array = value.as_array();
            std::reverse(array.begin(), array.end());

            for (auto& element : array)
            {
                transform_arrays(element, k);
            }

            auto const n = array.size();
            if (n > 1)
            {
                auto const rotate_by = static_cast<std::size_t>(k % n);
                if (rotate_by != 0)
                {
                    std::rotate(array.begin(), array.end() - rotate_by, array.end());
                }
            }
        }
        else if (value.is_object())
        {
            for (auto& entry : value.as_object())
            {
                transform_arrays(entry.value(), k);
            }
        }
    }

    struct dataset_item
    {
        std::int64_t id = 0;
        std::string name;
        std::string category;
        std::int64_t price = 0;
        std::int64_t quantity = 0;
        bool active = false;
        std::vector<std::string> tags;
        std::int64_t rating_score = 0;
        std::int64_t rating_count = 0;
    };

    void
    append_json_escaped(std::string& out, std::string_view text)
    {
        static constexpr char hex[] = "0123456789abcdef";
        out.push_back('"');
        for (char const c : text)
        {
            auto const uc = static_cast<unsigned char>(c);
            switch (c)
            {
                case '"':
                    out.append("\\\"");
                    break;
                case '\\':
                    out.append("\\\\");
                    break;
                case '\b':
                    out.append("\\b");
                    break;
                case '\f':
                    out.append("\\f");
                    break;
                case '\n':
                    out.append("\\n");
                    break;
                case '\r':
                    out.append("\\r");
                    break;
                case '\t':
                    out.append("\\t");
                    break;
                default:
                    if (uc < 0x20)
                    {
                        out.append("\\u00");
                        out.push_back(hex[uc >> 4]);
                        out.push_back(hex[uc & 0x0f]);
                    }
                    else
                    {
                        out.push_back(c);
                    }
                    break;
            }
        }
        out.push_back('"');
    }

    void
    append_json_int(std::string& out, std::int64_t value)
    {
        char buffer[32];
        auto const result = std::to_chars(buffer, buffer + sizeof(buffer), value);
        out.append(buffer, result.ptr);
    }

    std::shared_ptr<std::vector<dataset_item>>
    load_dataset()
    {
        std::ifstream input(std::string(dataset_path), std::ios::binary);
        if (!input)
        {
            std::cerr << "failed to open dataset: " << dataset_path << '\n';
            return {};
        }

        std::string raw((std::istreambuf_iterator<char>(input)), std::istreambuf_iterator<char>());
        boost::system::error_code ec;
        boost::json::parse_options options;
        options.max_depth = 64;
        options.numbers = boost::json::number_precision::precise;
        auto document = boost::json::parse(raw, ec, boost::json::storage_ptr{}, options);
        if (ec)
        {
            std::cerr << "failed to parse dataset: " << ec.message() << '\n';
            return {};
        }
        if (!document.is_array())
        {
            std::cerr << "dataset root is not an array\n";
            return {};
        }

        auto items = std::make_shared<std::vector<dataset_item>>();
        auto const& array = document.as_array();
        items->reserve(array.size());
        for (auto const& element : array)
        {
            if (!element.is_object())
            {
                std::cerr << "dataset item is not an object\n";
                return {};
            }
            auto const& object = element.as_object();
            auto get_int = [&](std::string_view key, std::int64_t& value) {
                auto it = object.find(key);
                if (it == object.end() || !it->value().is_int64())
                {
                    return false;
                }
                value = it->value().as_int64();
                return true;
            };
            auto get_string = [&](std::string_view key, std::string& value) {
                auto it = object.find(key);
                if (it == object.end() || !it->value().is_string())
                {
                    return false;
                }
                value = std::string(it->value().as_string());
                return true;
            };

            dataset_item item;
            if (!get_int("id", item.id) || !get_string("name", item.name)
                || !get_string("category", item.category) || !get_int("price", item.price)
                || !get_int("quantity", item.quantity))
            {
                std::cerr << "dataset item missing required fields\n";
                return {};
            }
            auto const active_it = object.find("active");
            if (active_it == object.end() || !active_it->value().is_bool())
            {
                std::cerr << "dataset item missing active\n";
                return {};
            }
            item.active = active_it->value().as_bool();

            auto const tags_it = object.find("tags");
            if (tags_it == object.end() || !tags_it->value().is_array())
            {
                std::cerr << "dataset item missing tags\n";
                return {};
            }
            for (auto const& tag : tags_it->value().as_array())
            {
                if (!tag.is_string())
                {
                    std::cerr << "dataset tag is not a string\n";
                    return {};
                }
                item.tags.emplace_back(tag.as_string());
            }

            auto const rating_it = object.find("rating");
            if (rating_it == object.end() || !rating_it->value().is_object())
            {
                std::cerr << "dataset item missing rating\n";
                return {};
            }
            auto const& rating = rating_it->value().as_object();
            auto const score_it = rating.find("score");
            auto const count_it = rating.find("count");
            if (score_it == rating.end() || count_it == rating.end() || !score_it->value().is_int64()
                || !count_it->value().is_int64())
            {
                std::cerr << "dataset rating missing fields\n";
                return {};
            }
            item.rating_score = score_it->value().as_int64();
            item.rating_count = count_it->value().as_int64();
            items->push_back(std::move(item));
        }

        return items;
    }

    void
    append_dataset_items(std::string& out,
                         std::vector<dataset_item> const& dataset,
                         std::int64_t count,
                         std::int64_t multiplier)
    {
        out.append("{\"items\":[");
        for (std::int64_t i = 0; i < count; ++i)
        {
            if (i > 0)
            {
                out.push_back(',');
            }
            auto const& item = dataset[static_cast<std::size_t>(i)];
            out.append("{\"id\":");
            append_json_int(out, item.id);
            out.append(",\"name\":");
            append_json_escaped(out, item.name);
            out.append(",\"category\":");
            append_json_escaped(out, item.category);
            out.append(",\"price\":");
            append_json_int(out, item.price);
            out.append(",\"quantity\":");
            append_json_int(out, item.quantity);
            out.append(",\"active\":");
            out.append(item.active ? "true" : "false");
            out.append(",\"tags\":[");
            for (std::size_t t = 0; t < item.tags.size(); ++t)
            {
                if (t > 0)
                {
                    out.push_back(',');
                }
                append_json_escaped(out, item.tags[t]);
            }
            out.append("],\"rating\":{\"score\":");
            append_json_int(out, item.rating_score);
            out.append(",\"count\":");
            append_json_int(out, item.rating_count);
            out.append("},\"total\":");
            append_json_int(out, item.price * item.quantity * multiplier);
            out.push_back('}');
        }
        out.append("],\"count\":");
        append_json_int(out, count);
        out.push_back('}');
    }

    server::http_server::compress_predicate
    make_compress_predicate()
    {
        return [](std::string_view content_type) {
            return content_type.starts_with("text/") || content_type.starts_with("application/json")
                   || content_type.starts_with("application/javascript") || content_type.starts_with("application/xml")
                   || content_type.starts_with("application/xhtml+xml")
                   || content_type.starts_with("image/svg+xml")
                   || content_type.starts_with("application/ld+json");
        };
    }

    struct javascript_mime_aspect
    {
        bool
        after(server::request& req, server::response& resp)
        {
            auto path = req.path();
            if (path.size() >= 3 && path.substr(path.size() - 3) == ".js")
            {
                resp.set("Content-Type", "application/javascript");
            }
            return true;
        }
    };

    void
    setup_common_handlers(server::http_server& http, std::shared_ptr<std::vector<dataset_item>> const& dataset)
    {
        auto& router = http.router();

        router.set_http_handler<httplib::method::get>(
            "/baseline11",
            [](server::request& req, server::response& resp) {
                std::int64_t a = 0;
                std::int64_t b = 0;
                if (!parse_query_int_strict(req, "a", a) || !parse_query_int_strict(req, "b", b))
                {
                    resp.set_error_content(httplib::status::bad_request);
                    return;
                }
                resp.set_string_content(std::to_string(a + b), "text/plain");
            });

        router.set_lazy_http_handler<httplib::method::post>(
            "/baseline11",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                std::int64_t a = 0;
                std::int64_t b = 0;
                if (!parse_query_int_strict(req, "a", a) || !parse_query_int_strict(req, "b", b))
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                boost::system::error_code body_ec;
                auto body = co_await req.read_string(body_ec);
                if (body_ec)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                std::int64_t body_value = 0;
                if (!parse_int64_trimmed(body, body_value))
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                resp.set_string_content(std::to_string(a + b + body_value), "text/plain");
            });

        router.set_http_handler<httplib::method::get>(
            "/delay/:ms",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                auto raw = req.path_param("ms");
                std::int64_t milliseconds = 0;
                if (!parse_int64(raw, milliseconds) || milliseconds < 0)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                if (milliseconds > 0)
                {
                    co_await httplib::util::sleep(std::chrono::milliseconds(milliseconds));
                }

                resp.set_string_content(std::to_string(milliseconds), "text/plain");
            });

        router.set_lazy_http_handler<httplib::method::post>(
            "/json",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                boost::system::error_code body_ec;
                auto body = co_await req.read_string(body_ec);
                if (body_ec)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                boost::json::monotonic_resource resource(body.size() * 4 + 1024);
                boost::system::error_code json_ec;
                boost::json::parse_options options;
                options.max_depth = 64;
                options.numbers = boost::json::number_precision::precise;
                auto document = boost::json::parse(body, json_ec, boost::json::storage_ptr(&resource), options);
                if (json_ec)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                auto const k_raw = parse_query_int(req, "k", 0);
                auto const k = k_raw < 0 ? static_cast<std::uint64_t>(-k_raw) : static_cast<std::uint64_t>(k_raw);
                transform_arrays(document, k);

                std::string serialized;
                serialized.reserve(body.size() + 64);
                boost::json::serializer serializer;
                serializer.reset(&document);
                char buffer[8192];
                while (!serializer.done())
                {
                    auto const chunk = serializer.read(buffer, sizeof(buffer));
                    if (!chunk.empty())
                    {
                        serialized.append(chunk.data(), chunk.size());
                    }
                }
                resp.set_string_content(std::move(serialized), "application/json; charset=utf-8");
                resp.set(httplib::field::cache_control, "no-store");
            });

        router.set_http_handler<httplib::method::get>(
            "/json/:count",
            [dataset](server::request& req, server::response& resp) {
                auto raw_count = req.path_param("count");
                std::int64_t count = 0;
                if (!parse_int64(raw_count, count) || count < 1
                    || !dataset || static_cast<std::size_t>(count) > dataset->size())
                {
                    resp.set_error_content(httplib::status::bad_request);
                    return;
                }

                auto const multiplier = parse_query_int(req, "m", 1);
                if (multiplier < 0)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    return;
                }

                std::string body;
                body.reserve(static_cast<std::size_t>(count) * 200 + 64);
                append_dataset_items(body, *dataset, count, multiplier);
                resp.set_string_content(std::move(body), "application/json; charset=utf-8");
                resp.set(httplib::field::cache_control, "no-store");
            });
    }

    void
    setup_websocket(server::http_server& http)
    {
        http.router().set_ws_handler(
            "/ws",
            [](server::websocket_conn::weak_ptr) -> asio::awaitable<void> { co_return; },
            [](server::websocket_conn::weak_ptr handle,
               httplib::websocket_message message) -> asio::awaitable<void> {
                auto connection = handle.lock();
                if (!connection)
                {
                    co_return;
                }
                auto const binary = message.is_binary();
                boost::system::error_code ec;
                co_await connection->async_send(
                    httplib::websocket_message(std::move(message).data(), binary), ec);
            },
            [](server::websocket_conn::weak_ptr,
               boost::system::error_code) -> asio::awaitable<void> { co_return; });
    }

    void
    configure_io_timeouts(server::http_server& http)
    {
        http.set_read_timeout(std::chrono::seconds(60));
        http.set_write_timeout(std::chrono::seconds(60));
        http.set_websocket_idle_timeout(std::chrono::seconds(60));
        http.set_body_limit(8ULL * 1024 * 1024);
        http.set_header_limit(64 * 1024);
        http.set_compress_content_types(make_compress_predicate());
    }
} // namespace

int
main()
{
    auto target_cpus = std::thread::hardware_concurrency();
    if (target_cpus == 0)
    {
        target_cpus = 1;
    }

    auto dataset = load_dataset();
    if (!dataset)
    {
        return 1;
    }

    asio::io_context ioc;

    server::http_server plain(ioc);
    server::http_server tls(ioc);

    configure_io_timeouts(plain);
    configure_io_timeouts(tls);

    setup_common_handlers(plain, dataset);
    setup_websocket(plain);

    setup_common_handlers(tls, dataset);
    tls.router().set_lazy_http_handler<httplib::method::post>(
        "/echo",
        [](server::request& req, server::response& resp) -> asio::awaitable<void> {
            boost::system::error_code body_ec;
            auto body = co_await req.read_string(body_ec);
            if (body_ec)
            {
                resp.set_error_content(httplib::status::bad_request);
                co_return;
            }
            resp.set_string_content(std::move(body), "application/octet-stream");
        });
    tls.router().set_static_mount_point("/static", std::string(static_dir), javascript_mime_aspect{});

    try
    {
        plain.listen("0.0.0.0", 8080);
        tls.set_ssl_file(std::string(cert_path), std::string(key_path));
        tls.listen("0.0.0.0", 8081);
    }
    catch (std::exception const& e)
    {
        std::cerr << "failed to start listeners: " << e.what() << '\n';
        return 1;
    }

    auto plain_done = plain.run();
    auto tls_done = tls.run();

    std::vector<std::thread> workers;
    workers.reserve(target_cpus);
    for (unsigned i = 0; i < target_cpus; ++i)
    {
        workers.emplace_back([&ioc] { ioc.run(); });
    }

    plain_done.wait();
    tls_done.wait();
    ioc.stop();

    for (auto& worker : workers)
    {
        if (worker.joinable())
        {
            worker.join();
        }
    }

    return 0;
}
