#include <httplib/server.hpp>
#include <httplib/util/sleep.hpp>
#include <httplib/util/string_util.hpp>

#include <boost/asio/co_spawn.hpp>
#include <boost/asio/io_context.hpp>
#include <boost/asio/thread_pool.hpp>
#include <boost/json.hpp>
#include <boost/system/error_code.hpp>

#include <algorithm>
#include <atomic>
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

    boost::json::object
    make_dataset_items(std::vector<dataset_item> const& dataset,
                       std::int64_t count,
                       std::int64_t multiplier)
    {
        boost::json::array items;
        items.reserve(static_cast<std::size_t>(count));
        for (std::int64_t i = 0; i < count; ++i)
        {
            auto const& item = dataset[static_cast<std::size_t>(i)];
            boost::json::object entry;
            entry["id"] = item.id;
            entry["name"] = item.name;
            entry["category"] = item.category;
            entry["price"] = item.price;
            entry["quantity"] = item.quantity;
            entry["active"] = item.active;

            boost::json::array tags;
            tags.reserve(item.tags.size());
            for (auto const& tag : item.tags)
            {
                tags.emplace_back(tag);
            }
            entry["tags"] = std::move(tags);

            boost::json::object rating;
            rating["score"] = item.rating_score;
            rating["count"] = item.rating_count;
            entry["rating"] = std::move(rating);
            entry["total"] = item.price * item.quantity * multiplier;

            items.push_back(std::move(entry));
        }

        boost::json::object result;
        result["items"] = std::move(items);
        result["count"] = count;
        return result;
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

    void
    setup_common_handlers(server::http_server& http, std::shared_ptr<std::vector<dataset_item>> const& dataset)
    {
        auto& router = http.router();

        router.set_http_handler<httplib::method::get>(
            "/baseline11",
            [](server::request& req, server::response& resp) {
                auto a = req.query_params().try_at<std::int64_t>("a");
                auto b = req.query_params().try_at<std::int64_t>("b");
                if (!a || !b)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    return;
                }
                resp.set_string_content(std::to_string(*a + *b), "text/plain");
            });

        router.set_lazy_http_handler<httplib::method::post>(
            "/baseline11",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                auto a = req.query_params().try_at<std::int64_t>("a");
                auto b = req.query_params().try_at<std::int64_t>("b");
                if (!a || !b)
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
                try
                {
                    body_value = httplib::util::from_chars_strict<std::int64_t>(body);
                }
                catch (std::exception const&)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                resp.set_string_content(std::to_string(*a + *b + body_value), "text/plain");
            });

        router.set_http_handler<httplib::method::get>(
            "/delay/:ms",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                std::int64_t milliseconds = 0;
                try
                {
                    milliseconds = req.path_param<std::int64_t>("ms");
                }
                catch (std::exception const&)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }
                if (milliseconds < 0)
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
                auto document = co_await req.read_json(body_ec);
                if (body_ec)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    co_return;
                }

                auto const k_value = req.query_params().try_at<std::int64_t>("k");
                auto const k_raw = k_value ? *k_value : 0;
                auto const k = k_raw < 0 ? static_cast<std::uint64_t>(-k_raw) : static_cast<std::uint64_t>(k_raw);
                transform_arrays(document, k);
                resp.set_json_content(std::move(document));
            });

        router.set_http_handler<httplib::method::get>(
            "/json/:count",
            [dataset](server::request& req, server::response& resp) {
                std::int64_t count = 0;
                try
                {
                    count = req.path_param<std::int64_t>("count");
                }
                catch (std::exception const&)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    return;
                }
                if (count < 1 || !dataset || static_cast<std::size_t>(count) > dataset->size())
                {
                    resp.set_error_content(httplib::status::bad_request);
                    return;
                }

                auto const m_value = req.query_params().try_at<std::int64_t>("m");
                auto const multiplier = m_value ? *m_value : 1;
                if (multiplier < 0)
                {
                    resp.set_error_content(httplib::status::bad_request);
                    return;
                }

                auto body = make_dataset_items(*dataset, count, multiplier);
                resp.set_json_content(boost::json::value(std::move(body)));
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
    tls.router().set_static_mount_point("/static", std::string(static_dir));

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
