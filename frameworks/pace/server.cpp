#include <pace/websocket/tunneled.hpp>
#include <pace/runtime/this_context.hpp>
#include "endpoints.hpp"

#include <array>
#include <chrono>
#include <cstdlib>
#include <iostream>
#include <limits>
#include <span>
#include <stdexcept>
#include <string>
#include <system_error>
#include <utility>

#include <mimalloc.h>
#include <sched.h>

namespace arena
{
namespace ws = pace::websocket;

struct summands
{
    std::optional<int> a;
    std::optional<int> b;
};

static summands read_summands(std::string_view target)
{
    summands values;
    // First occurrence wins, including a malformed value.
    auto pos = target.find('?');
    while (pos != target.npos)
    {
        target.remove_prefix(pos + 1);
        pos = target.find('&');
        auto pair = target.substr(0, pos);
        if (pair.size() < 2 || pair[1] != '=' || (pair[0] != 'a' && pair[0] != 'b'))
            continue;
        auto& value = pair[0] == 'a' ? values.a : values.b;
        if (value)
            continue;
        value = integer(pair.substr(2));
        if (!value || (values.a && values.b))
            break;
    }
    return values;
}

static http::response sum(const http::request& request)
{
    const auto [a, b] = read_summands(request.target);
    auto c = request.method == "POST" ? integer(request.body) : std::optional<int>(0);
    if (!a || !b || !c)
    {
        return http::text("Invalid summand", 400);
    }
    return {.body = std::to_string(std::int64_t(*a) + *b + *c), .content_type = "text/plain"};
}

static pace::task<http::response> delay(const http::request& request)
{
    auto ms = integer(request.path_param("ms"));
    if (!ms || *ms < 0 || *ms > 60000)
    {
        co_return http::text("Invalid delay", 400);
    }
    if (*ms != 0)
    {
        co_await pace::sleep_for(std::chrono::milliseconds(*ms));
    }
    co_return http::response{.body = std::to_string(*ms), .content_type = "text/plain"};
}

static pace::task<void> echo_ws(ws::tunneled_stream& stream)
{
    std::array<ws::message, 16> slots;
    for (;;)
    {
        auto received = co_await stream.receive_batch(pace::as_result, slots);
        if (!received)
        {
            // The parser has already attempted its protocol close. There is
            // no reply to enqueue when the peer drops the underlying socket.
            if (received.error() == std::errc::protocol_error || received.error() == std::errc::connection_reset)
                co_return;
            throw std::system_error(received.error());
        }
        if (!received.value())
            co_return;
        co_await stream.send_batch(std::span(slots).first(received.value()));
    }
}

static void make_routes(http::app& app)
{
    app.get("/baseline11", sum);
    app.post("/baseline11", sum);
    app.get("/baseline2", sum);
    app.get("/delay/:ms", delay);
    app.post(
        "/echo",
        [](http::request request)
        { return http::response{.body = std::move(request.body), .content_type = "application/octet-stream"}; }
    );
    app.get("/ws", ws::accept_handler(echo_ws));
    app.post("/benchmark.BenchmarkService/GetSum", get_sum);
    add_asset_routes(app);
    add_json_routes(app);
}

std::array<int, CPU_SETSIZE> allowed{};

void prepare_worker(std::size_t index)
{
    cpu_set_t mask;
    CPU_ZERO(&mask);
    CPU_SET(allowed.at(index), &mask);
    if (sched_setaffinity(0, sizeof(mask), &mask) != 0)
    {
        throw std::runtime_error("sched_setaffinity failed");
    }
    initialize_json();
    const char* setting = std::getenv("PACE_ARENA_RECLAIM");
    if (setting && std::string_view(setting) == "1")
    {
        pace::this_context().set_idle_reclaimer([]() noexcept { mi_collect(true); });
    }
}

void run()
{
    cpu_set_t cpus;
    if (sched_getaffinity(0, sizeof(cpus), &cpus) != 0)
    {
        throw std::runtime_error("sched_getaffinity failed");
    }
    std::size_t workers = 0;
    for (int cpu = 0; cpu < CPU_SETSIZE; ++cpu)
    {
        if (CPU_ISSET(cpu, &cpus))
        {
            allowed[workers++] = cpu;
        }
    }

    http::app app;
    make_routes(app);
    constexpr auto keep_alive = std::numeric_limits<std::size_t>::max();
    http::listen_options plain;
    plain.tcp.backlog = 8192;
    plain.family = http::listen_family::ipv4;
    plain.http1.bounds.max_requests_per_connection = keep_alive;
    plain.http2.bounds.max_requests_per_connection = keep_alive;
    plain.rebalance_http1 = true;
    app.listen({"0.0.0.0", 8080}, plain);
    app.listen({"0.0.0.0", 8082}, plain);

    app.certificate("/certs/server.crt", "/certs/server.key");
    http::tls_listen_options secure;
    secure.tcp = plain.tcp;
    secure.family = plain.family;
    secure.http1 = plain.http1;
    secure.http2 = plain.http2;
    app.listen_tls({"0.0.0.0", 8081}, secure);
    auto& h3 = secure.http3.emplace();
    h3.alt_svc_max_age.reset();
    h3.balance_initial = true;
    auto& limits = h3.server.bounds;
    limits.max_requests_per_connection = keep_alive;
    limits.max_concurrent_streams = limits.max_concurrent_handlers = h3.transport.initial_max_streams_bidi;
    app.listen_tls({"0.0.0.0", 8443}, secure);
    app.run({.workers = workers, .on_worker_start = prepare_worker});
}
} // namespace arena

int main()
{
    try
    {
        arena::run();
    }
    catch (const std::exception& e)
    {
        std::cerr << "PACE: " << e.what() << '\n';
        return 1;
    }
}
