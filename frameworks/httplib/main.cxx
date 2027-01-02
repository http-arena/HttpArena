#include <httplib/json.hpp>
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
#include <charconv>
#include <chrono>
#include <cstdint>
#include <exception>
#include <fstream>
#include <iostream>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#ifdef __linux__
#include <sched.h>
#endif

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

    struct dataset_rating
    {
        std::int64_t score = 0;
        std::int64_t count = 0;
    };
    HTTPLIB_DTO(dataset_rating, (), (score, count))

    struct dataset_item
    {
        std::int64_t id = 0;
        std::string name;
        std::string category;
        std::int64_t price = 0;
        std::int64_t quantity = 0;
        bool active = false;
        std::vector<std::string> tags;
        dataset_rating rating;
    };
    HTTPLIB_DTO(dataset_item, (), (id, name, category, price, quantity, active, tags, rating))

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
        auto items = httplib::json::try_value_to<std::vector<dataset_item>>(std::move(document));
        if (!items)
        {
            std::cerr << "failed to convert dataset: " << items.error().message() << '\n';
            return {};
        }

        return std::make_shared<std::vector<dataset_item>>(std::move(*items));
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
            rating["score"] = item.rating.score;
            rating["count"] = item.rating.count;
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

        auto query_int = [](server::request& req, std::string_view key) -> std::optional<std::int64_t> {
            auto const raw = req.query_param(key);
            if (!raw)
            {
                return std::nullopt;
            }
            std::int64_t value = 0;
            auto const [end, ec] = std::from_chars(raw->data(), raw->data() + raw->size(), value);
            if (ec != std::errc {} || end != raw->data() + raw->size())
            {
                return std::nullopt;
            }
            return value;
        };

        auto baseline_get = [query_int](server::request& req, server::response& resp) {
            auto const a = query_int(req, "a");
            auto const b = query_int(req, "b");
            if (!a || !b)
            {
                resp.set_error_content(httplib::http::status::bad_request);
                return;
            }
            char buf[32];
            auto const [end, ec] = std::to_chars(buf, buf + sizeof(buf), *a + *b);
            if (ec != std::errc {})
            {
                resp.set_error_content(httplib::http::status::bad_request);
                return;
            }
            resp.set_string_content(std::string_view(buf, static_cast<std::size_t>(end - buf)), "text/plain");
        };

        auto baseline_post = [query_int](server::request& req, server::response& resp) -> asio::awaitable<void> {
            auto a = query_int(req, "a");
            auto b = query_int(req, "b");
            if (!a || !b)
            {
                resp.set_error_content(httplib::http::status::bad_request);
                co_return;
            }

            boost::system::error_code body_ec;
            auto body = co_await req.read_string(body_ec);
            if (body_ec)
            {
                resp.set_error_content(httplib::http::status::bad_request);
                co_return;
            }

            std::int64_t body_value = 0;
            try
            {
                body_value = httplib::util::from_chars_strict<std::int64_t>(body);
            }
            catch (std::exception const&)
            {
                resp.set_error_content(httplib::http::status::bad_request);
                co_return;
            }

            resp.set_string_content(std::to_string(*a + *b + body_value), "text/plain");
        };

        router.set_http_handler<httplib::http::method::get>("/baseline11", baseline_get);
        router.set_http_handler<httplib::http::method::get>("/baseline2", baseline_get);
        router.set_lazy_http_handler<httplib::http::method::post>("/baseline11", baseline_post);
        router.set_lazy_http_handler<httplib::http::method::post>("/baseline2", baseline_post);

        router.set_http_handler<httplib::http::method::get>(
            "/delay/:ms",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                std::int64_t milliseconds = 0;
                try
                {
                    milliseconds = req.path_param<std::int64_t>("ms");
                }
                catch (std::exception const&)
                {
                    resp.set_error_content(httplib::http::status::bad_request);
                    co_return;
                }
                if (milliseconds < 0)
                {
                    resp.set_error_content(httplib::http::status::bad_request);
                    co_return;
                }

                if (milliseconds > 0)
                {
                    co_await httplib::util::sleep(std::chrono::milliseconds(milliseconds));
                }

                resp.set_string_content(std::to_string(milliseconds), "text/plain");
            });

        router.set_lazy_http_handler<httplib::http::method::post>(
            "/json",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                boost::system::error_code body_ec;
                auto document = co_await req.read_json(body_ec);
                if (body_ec)
                {
                    resp.set_error_content(httplib::http::status::bad_request);
                    co_return;
                }

                auto const k_value = req.query_params().try_at<std::int64_t>("k");
                auto const k_raw = k_value ? *k_value : 0;
                auto const k = k_raw < 0 ? static_cast<std::uint64_t>(-k_raw) : static_cast<std::uint64_t>(k_raw);
                transform_arrays(document, k);
                resp.set_json_content(std::move(document));
            });

        router.set_http_handler<httplib::http::method::get>(
            "/json/:count",
            [dataset](server::request& req, server::response& resp) {
                std::int64_t count = 0;
                try
                {
                    count = req.path_param<std::int64_t>("count");
                }
                catch (std::exception const&)
                {
                    resp.set_error_content(httplib::http::status::bad_request);
                    return;
                }
                if (count < 1 || !dataset || static_cast<std::size_t>(count) > dataset->size())
                {
                    resp.set_error_content(httplib::http::status::bad_request);
                    return;
                }

                auto const m_value = req.query_params().try_at<std::int64_t>("m");
                auto const multiplier = m_value ? *m_value : 1;
                if (multiplier < 0)
                {
                    resp.set_error_content(httplib::http::status::bad_request);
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
    setup_tls_handlers(server::http_server& http, std::shared_ptr<std::vector<dataset_item>> const& dataset)
    {
        setup_common_handlers(http, dataset);
        http.router().set_lazy_http_handler<httplib::http::method::post>(
            "/echo",
            [](server::request& req, server::response& resp) -> asio::awaitable<void> {
                boost::system::error_code body_ec;
                auto body = co_await req.read_string(body_ec);
                if (body_ec)
                {
                    resp.set_error_content(httplib::http::status::bad_request);
                    co_return;
                }
                resp.set_string_content(std::move(body), "application/octet-stream");
            });
        server::mount_point_entry static_entry("/static", std::string(static_dir));
        // 榜单 /data/static/ 预置了 .gz/.br 兄弟文件；不开启预压缩则每请求都走
        // canonical + open/fstat + file_io（8 线程回退池），静态 profile 阻塞且堆积内存。
        static_entry.set_precompressed(true);
        http.router().set_static_mount_point(std::move(static_entry));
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

    // std::thread::hardware_concurrency() reports the host's online CPUs, not
    // the container cpuset (e.g. 128 vs the 64 CPUs in 0-31,64-95), which
    // oversubscribes the event loop under saturation.
    unsigned
    available_cpu_count()
    {
#ifdef __linux__
        cpu_set_t set;
        CPU_ZERO(&set);
        if (sched_getaffinity(0, sizeof(set), &set) == 0)
        {
            auto const count = CPU_COUNT(&set);
            if (count > 0)
            {
                return static_cast<unsigned>(count);
            }
        }
#endif
        auto const count = std::thread::hardware_concurrency();
        return count == 0 ? 1 : count;
    }
} // namespace

int
main()
{
    auto dataset = load_dataset();
    if (!dataset)
    {
        return 1;
    }

    // 每个 http_server 只承载一个监听端点，因此 h2c(8082) 与 h2/h3(8443) 各用一个实例。
    server::http_server plain(0);
    server::http_server h2c(plain.executors().size());
    server::http_server tls(plain.executors().size());
    server::http_server tls_all(plain.executors().size());

    configure_io_timeouts(plain);
    configure_io_timeouts(h2c);
    configure_io_timeouts(tls);
    configure_io_timeouts(tls_all);

    setup_common_handlers(plain, dataset);
    setup_websocket(plain);
    setup_common_handlers(h2c, dataset);

    setup_tls_handlers(tls, dataset);
    setup_tls_handlers(tls_all, dataset);

    try
    {
        plain.listen("0.0.0.0", 8080, server::http_protocol::http1);
        h2c.listen("0.0.0.0", 8082, server::http_protocol::h2c);
        tls.set_ssl_file(std::string(cert_path), std::string(key_path));
        tls.listen_tls("0.0.0.0", 8081, server::http_protocol::http1);
        tls_all.set_ssl_file(std::string(cert_path), std::string(key_path));
        tls_all.listen_tls("0.0.0.0",
                           8443,
                           server::http_protocol::http1 | server::http_protocol::http2
                               | server::http_protocol::http3);
    }
    catch (std::exception const& e)
    {
        std::cerr << "failed to start listeners: " << e.what() << '\n';
        return 1;
    }

    auto plain_done = plain.run();
    auto h2c_done = h2c.run();
    auto tls_done = tls.run();
    auto tls_all_done = tls_all.run();

    plain_done.wait();
    h2c_done.wait();
    tls_done.wait();
    tls_all_done.wait();

    return 0;
}
