#include <boost/asio.hpp>
#include <boost/beast.hpp>
#include <boost/beast/core.hpp>
#include <boost/beast/http.hpp>

#include <charconv>
#include <chrono>
#include <cstdint>
#include <iostream>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#ifdef __linux__
#include <sched.h>
#endif

namespace net = boost::asio;
namespace beast = boost::beast;
namespace http = beast::http;
using tcp = net::ip::tcp;

namespace
{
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

    std::int64_t
    parse_query(std::string_view target, std::string_view key)
    {
        auto pos = target.find('?');
        if (pos == std::string_view::npos)
        {
            return 0;
        }
        auto q = target.substr(pos + 1);
        while (!q.empty())
        {
            auto amp = q.find('&');
            auto part = q.substr(0, amp);
            if (part.size() > key.size() + 1 && part.substr(0, key.size()) == key
                && part[key.size()] == '=')
            {
                std::int64_t v = 0;
                auto s = part.substr(key.size() + 1);
                std::from_chars(s.data(), s.data() + s.size(), v);
                return v;
            }
            if (amp == std::string_view::npos)
            {
                break;
            }
            q = q.substr(amp + 1);
        }
        return 0;
    }

    net::awaitable<void>
    session(tcp::socket sock)
    {
        beast::tcp_stream stream(std::move(sock));
        stream.expires_after(std::chrono::seconds(60));
        beast::flat_buffer buf;
        http::request<http::string_body> req;
        boost::system::error_code ec;

        for (;;)
        {
            req.clear();
            co_await http::async_read(stream, buf, req, net::redirect_error(net::use_awaitable, ec));
            if (ec)
            {
                co_return;
            }

            auto a = parse_query(req.target(), "a");
            auto b = parse_query(req.target(), "b");
            std::int64_t body_value = 0;
            std::from_chars(req.body().data(), req.body().data() + req.body().size(), body_value);

            http::response<http::string_body> res { http::status::ok, req.version() };
            res.set(http::field::content_type, "text/plain");
            res.body() = std::to_string(a + b + body_value);
            res.prepare_payload();
            res.keep_alive(req.keep_alive());

            stream.expires_after(std::chrono::seconds(60));
            co_await http::async_write(stream, res, net::redirect_error(net::use_awaitable, ec));
            if (ec || !req.keep_alive())
            {
                co_return;
            }
        }
    }

    net::awaitable<void>
    accept_loop(tcp::acceptor& acceptor)
    {
        boost::system::error_code ec;
        for (;;)
        {
            auto ex = net::make_strand(co_await net::this_coro::executor);
            tcp::socket sock(ex);
            co_await acceptor.async_accept(sock, net::redirect_error(net::use_awaitable, ec));
            if (ec)
            {
                co_return;
            }
            net::co_spawn(ex, session(std::move(sock)), net::detached);
        }
    }
} // namespace

int
main()
{
    auto const target_cpus = available_cpu_count();
    net::io_context ioc;
    tcp::acceptor acceptor(ioc);
    acceptor.open(tcp::v4());
    acceptor.set_option(net::socket_base::reuse_address(true));
    acceptor.bind({ tcp::v4(), 8080 });
    acceptor.listen(net::socket_base::max_listen_connections);

    net::co_spawn(ioc, accept_loop(acceptor), net::detached);

    std::vector<std::thread> workers;
    workers.reserve(target_cpus);
    for (unsigned i = 0; i < target_cpus; ++i)
    {
        workers.emplace_back([&ioc] { ioc.run(); });
    }
    for (auto& w : workers)
    {
        if (w.joinable())
        {
            w.join();
        }
    }
    return 0;
}
