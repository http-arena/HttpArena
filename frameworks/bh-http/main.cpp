// HttpArena benchmark entry for bh-http.
//
// One bh_http::Server serves:
//   - plaintext HTTP/1.1 on :8080
//   - HTTP/1.1 over TLS on :8081 via Server::listen(), only when the harness
//     mounts /certs
//
// All inputs (dataset, certificates) come from the runner's mounts. Each
// response is computed for its own request; nothing is pre-serialized.

#include <bh_http/HttpStream.hpp>
#include <bh_http/HttpTypes.hpp>
#include <bh_http/Server.hpp>
#include <bh_net/Json.hpp>
#include <bh_web_ext/Compression.hpp>
#include <bh_web_ext/StaticFiles.hpp>

#include <yyjson.h>

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstring>
#include <charconv>
#include <chrono>
#include <climits>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <map>
#include <memory>
#include <memory_resource>
#include <string>
#include <span>
#include <string_view>
#include <system_error>
#include <vector>

namespace {

using bh_http::Request;
using bh_http::Response;
using bh_http::Status;

long long parseInt64(std::string_view text) noexcept {
    while (!text.empty() && (text.front() == ' ' || text.front() == '\t' ||
                             text.front() == '\r' || text.front() == '\n')) {
        text.remove_prefix(1);
    }
    while (!text.empty() && (text.back() == ' ' || text.back() == '\t' ||
                             text.back() == '\r' || text.back() == '\n')) {
        text.remove_suffix(1);
    }
    if (text.empty()) return 0;
    long long value = 0;
    const auto [ptr, ec] = std::from_chars(text.data(), text.data() + text.size(), value);
    if (ec == std::errc{} && ptr == text.data() + text.size()) return value;
    return 0;
}

// The dataset parsed once at startup. Only the parsed values are kept; every
// response is serialized from them per request.
struct Dataset {
    bh_net::json::Document doc;
    const yyjson_val* items = nullptr;

    std::size_t size() const noexcept { return items ? yyjson_arr_size(items) : 0; }
};

std::shared_ptr<Dataset> loadDataset() {
    auto dataset = std::make_shared<Dataset>();

    std::string path = "/data/dataset.json";
    if (const char* env = std::getenv("DATASET_PATH"); env != nullptr && *env != '\0') {
        path = env;
    }

    std::ifstream in(path, std::ios::binary);
    if (!in) {
        std::fprintf(stderr, "[bh-http-entry] cannot open dataset %s\n", path.c_str());
        return dataset;
    }
    std::string bytes((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());

    dataset->doc = bh_net::json::parse(bytes);
    if (!dataset->doc) {
        std::fprintf(stderr, "[bh-http-entry] dataset %s is not valid JSON\n", path.c_str());
        return dataset;
    }
    const yyjson_val* root = yyjson_doc_get_root(dataset->doc.get());
    if (root != nullptr && yyjson_is_arr(root)) {
        dataset->items = root;
    } else {
        std::fprintf(stderr, "[bh-http-entry] dataset %s is not a JSON array\n", path.c_str());
    }
    return dataset;
}

Response jsonInternalError() {
    return Response::text(Status::InternalServerError, "JSON encoding failed", "text/plain");
}

// GET /json/{count}?m=N
// First `count` items of the dataset, unchanged, each with total = price * quantity * m.
Response datasetJson(const Dataset& dataset, long long count, long long multiplier) {
    if (count < 0) count = 0;
    if (static_cast<std::size_t>(count) > dataset.size()) {
        count = static_cast<long long>(dataset.size());
    }

    // A private, parsed value tree per event loop. Only this synchronous
    // handler uses it. Encoded owns the independently serialized bytes.
    struct Row {
        yyjson_mut_val* item;
        yyjson_mut_val* total;
        long long price;
        long long quantity;
    };
    struct Scratch {
        const Dataset* source = nullptr;
        bh_net::json::MutableDocument doc;
        std::vector<Row> rows;
        yyjson_mut_val* items = nullptr;
        yyjson_mut_val* count = nullptr;
        std::size_t activeCount = 0;
    };
    // The entry loads a single immutable dataset for the lifetime of the server.
    static thread_local Scratch local;
    if (local.source != &dataset) {
        Scratch next;
        next.doc = bh_net::json::makeMutable();
        auto* doc = next.doc.get();
        if (!doc) return jsonInternalError();
        auto* root = yyjson_mut_obj(doc);
        next.items = yyjson_mut_arr(doc);
        next.count = yyjson_mut_sint(doc, 0);
        if (!root || !next.items || !next.count ||
            !yyjson_mut_obj_add_val(doc, root, "items", next.items) ||
            !yyjson_mut_obj_add_val(doc, root, "count", next.count)) return jsonInternalError();
        yyjson_mut_doc_set_root(doc, root);
        next.rows.reserve(dataset.size());
        size_t pos, n;
        yyjson_val* src;
        yyjson_arr_foreach(dataset.items, pos, n, src) {
            auto* item = yyjson_val_mut_copy(doc, src);
            auto* total = yyjson_mut_sint(doc, 0);
            if (!item || !total || !yyjson_mut_obj_add_val(doc, item, "total", total))
                return jsonInternalError();
            next.rows.push_back({item, total, yyjson_get_sint(yyjson_obj_get(src, "price")),
                                 yyjson_get_sint(yyjson_obj_get(src, "quantity"))});
        }
        next.source = &dataset;
        local = std::move(next);
    }
    // Recompute every total per request, but retain the existing prefix links.
    // Validate totals before changing the array topology (overflow may reject a request).
    const auto requestedCount = static_cast<std::size_t>(count);
    for (std::size_t i = 0; i < requestedCount; ++i) {
        auto& row = local.rows[i];
        long long total;
        if (__builtin_mul_overflow(row.price, row.quantity, &total) ||
            __builtin_mul_overflow(total, multiplier, &total))
            return Response::text(Status::BadRequest, "Total overflow", "text/plain");
        yyjson_mut_set_sint(row.total, total);
    }
    if (requestedCount < local.activeCount) {
        // Remove the suffix in one operation; the remaining prefix is already linked.
        if (!yyjson_mut_arr_remove_range(local.items, requestedCount,
                                         local.activeCount - requestedCount))
            return jsonInternalError();
        local.activeCount = requestedCount;
    } else {
        while (local.activeCount < requestedCount) {
            if (!yyjson_mut_arr_append(local.items, local.rows[local.activeCount].item))
                return jsonInternalError();
            ++local.activeCount;
        }
    }
    yyjson_mut_set_sint(local.count, count);
    bh_net::json::Encoded encoded(local.doc.get(), YYJSON_WRITE_NOFLAG, BlockMemPool::global(), bh_net::json::Encoded::Layout::Http);
    if (!encoded) return jsonInternalError();
    Response res(Status::Ok);
    res.setContentType("application/json");
    res.setJsonBody(std::move(encoded));  // 0.1.30: move the pooled JSON body, no copy
    return res;
}

// POST uses one request-scoped monotonic arena for yyjson's input and output
// trees and temporary pointer indices. Small requests reuse a thread-local
// backing block; larger requests spill into upstream blocks released on return.
// yyjson realloc preserves its old bytes; individual free calls are no-ops.
class JsonRequestArena {
public:
    JsonRequestArena()
        : resource_(backing_.data(), backing_.size()) {}

    yyjson_alc allocator() noexcept {
        return yyjson_alc{allocate, reallocate, deallocate, &resource_};
    }
    std::pmr::memory_resource* resource() noexcept { return &resource_; }

private:
    static void* allocate(void* ctx, std::size_t size) noexcept {
        if (size == 0) return nullptr;
        try {
            return static_cast<std::pmr::memory_resource*>(ctx)->allocate(
                size, alignof(std::max_align_t));
        } catch (...) {
            return nullptr;
        }
    }
    static void* reallocate(void* ctx, void* ptr, std::size_t oldSize,
                            std::size_t size) noexcept {
        if (size == 0) return nullptr;
        if (ptr && size <= oldSize) return ptr;
        auto* next = allocate(ctx, size);
        if (next && ptr && oldSize) std::memcpy(next, ptr, oldSize);
        return next;
    }
    static void deallocate(void*, void*) noexcept {}

    // No suspension/reentrant handler call while a POST handler uses this slab.
    // The arena itself is request-local and never owns the serialized response.
    alignas(std::max_align_t) static inline thread_local
        std::array<std::byte, 64 * 1024> backing_;
    std::pmr::monotonic_buffer_resource resource_;
};

// Clone the immutable source in final order, so the mutable tree is built only
// once and never needs to be traversed again just to reverse/rotate its arrays.
// The pointer vector is shared by recursive calls; each array owns a suffix.
yyjson_mut_val* cloneTransformed(yyjson_mut_doc* doc, yyjson_val* value,
                                 std::size_t k,
                                 std::pmr::vector<yyjson_val*>& elements) {
    if (!value) return nullptr;
    if (yyjson_is_arr(value)) {
        auto* array = yyjson_mut_arr(doc);
        if (!array) return nullptr;
        const auto n = yyjson_arr_size(value);
        if (!n) return array;
        if (n == 1) {
            auto* child = cloneTransformed(doc, yyjson_arr_get_first(value), k, elements);
            return child && yyjson_mut_arr_append(array, child) ? array : nullptr;
        }
        const auto base = elements.size();
        size_t index, length;
        yyjson_val* child;
        yyjson_arr_foreach(value, index, length, child) {
            elements.push_back(child);
        }
        const auto r = k % n;
        auto appendAt = [&](std::size_t i) {
            // Recursive calls may reallocate the index vector: retain no references
            // or iterators into it across recursion.
            auto* result = cloneTransformed(doc, elements[base + i], k, elements);
            return result && yyjson_mut_arr_append(array, result);
        };
        for (auto i = r; i > 0; --i) {
            if (!appendAt(i - 1)) return nullptr;
        }
        for (auto i = n; i > r; --i) {
            if (!appendAt(i - 1)) return nullptr;
        }
        elements.resize(base);
        return array;
    }
    if (yyjson_is_obj(value)) {
        auto* object = yyjson_mut_obj(doc);
        if (!object) return nullptr;
        size_t index, length;
        yyjson_val *key, *child;
        yyjson_obj_foreach(value, index, length, key, child) {
            auto* copiedKey = yyjson_val_mut_copy(doc, key);
            auto* copiedValue = cloneTransformed(doc, child, k, elements);
            if (!copiedKey || !copiedValue ||
                !yyjson_mut_obj_add(object, copiedKey, copiedValue)) return nullptr;
        }
        return object;
    }
    return yyjson_val_mut_copy(doc, value);
}

// POST /json?k=N
Response jsonRoundTrip(const Request& req) {
    const auto input = req.body();
    if (input.empty()) return Response::text(Status::BadRequest, "Invalid JSON", "text/plain");
    // Keep the arena alive until both documents and the scratch vector are destroyed.
    JsonRequestArena arena;
    auto alc = arena.allocator();
    bh_net::json::Document parsed(yyjson_read_opts(
        const_cast<char*>(input.data()), input.size(), YYJSON_READ_NOFLAG, &alc, nullptr));
    if (!parsed) {
        return Response::text(Status::BadRequest, "Invalid JSON", "text/plain");
    }

    bh_net::json::MutableDocument mut(yyjson_mut_doc_new(&alc));
    if (!mut) return jsonInternalError();
    long long k = parseInt64(req.queryParam("k"));
    if (k < 0) k = 0;
    std::pmr::vector<yyjson_val*> elements(arena.resource());
    auto* root = cloneTransformed(mut.get(), yyjson_doc_get_root(parsed.get()),
                                  static_cast<std::size_t>(k), elements);
    if (!root) return jsonInternalError();
    yyjson_mut_doc_set_root(mut.get(), root);

    // Encoded uses independent framework-owned output storage with HTTP headroom.
    bh_net::json::Encoded encoded(mut.get(), YYJSON_WRITE_NOFLAG, BlockMemPool::global(), bh_net::json::Encoded::Layout::Http);
    if (!encoded) return jsonInternalError();
    Response res(Status::Ok);
    res.setContentType("application/json");
    res.setJsonBody(std::move(encoded));
    return res;
}

Response plainNumberResponse(long long value) {
    char buffer[32];
    const auto formatted = std::to_chars(buffer, buffer + sizeof(buffer), value);
    if (formatted.ec != std::errc{}) {
        return Response::text(Status::InternalServerError, "format error", "text/plain");
    }
    return Response::text(Status::Ok,
                          std::string_view(buffer, static_cast<std::size_t>(formatted.ptr - buffer)),
                          "text/plain");
}

bh_net::Task delayResponse(long long ms, bh_http::HttpStreamPtr stream) {
    if (ms > 0) co_await bh_http::sleepFor(std::chrono::milliseconds(ms));
    if (!stream->cancelled()) stream->sendResponse(plainNumberResponse(ms));
}

void registerRoutes(bh_http::Server& server, const std::shared_ptr<Dataset>& dataset) {
    bh_http::WebSocketHandlers ws;
    ws.onMessage = [](const bh_net::ChannelPtr& channel, std::string_view data, bool binary) {
        channel->send(data, binary);
    };
    server.ws("/ws", std::move(ws), bh_http::Dispatch::Inline);

    // gzip for json-comp, through bh-http-web-ext's middleware.
    bh_web_ext::CompressionConfig compression;
    compression.level = 5;  // ISA-L level 1, selected for bandwidth-adjusted throughput.
    auto jsonRoutes = server.group("/json", {bh_web_ext::makeCompressionMiddleware(compression)});

    auto sum = [](const Request& req) {
        // Accumulate in a wider type so even cancelling terms are safe.
        __int128 value = parseInt64(req.queryParam("a"));
        value += parseInt64(req.queryParam("b"));
        if (req.method() == bh_http::Method::Post) value += parseInt64(req.body());
        if (value < LLONG_MIN || value > LLONG_MAX)
            return Response::text(Status::BadRequest, "Sum overflow", "text/plain");
        return plainNumberResponse(static_cast<long long>(value));
    };
    server.get("/baseline11", sum, bh_http::Dispatch::Inline);
    server.post("/baseline11", sum, bh_http::Dispatch::Inline);

    server.post("/echo", [](const Request& req) {
        Response res(Status::Ok);
        res.setContentType("application/octet-stream");
        res.setOwnedBody(req.shareBody());
        return res;
    }, bh_http::Dispatch::Inline);

    jsonRoutes.get("/:count", [dataset](const Request& req) {
        const long long count = parseInt64(req.params().get("count"));
        const long long multiplier = parseInt64(req.queryParam("m", "1"));
        return datasetJson(*dataset, count, multiplier);
    }, bh_http::Dispatch::Inline);
    jsonRoutes.post("", [](const Request& req) { return jsonRoundTrip(req); }, bh_http::Dispatch::Inline);

    // The bench holds 32,000 connections on /delay/{ms}. The async handler
    // runs on its I/O loop (Dispatch::Inline, new in 0.1.27) and suspends
    // with the per-I/O-loop coroutine timer, so no worker thread is occupied.
    server.getAsync("/delay/:ms", [](Request req, bh_http::HttpStreamPtr stream) -> bh_net::Task {
        const auto ms = std::max(0LL, parseInt64(req.params().get("ms")));
        return delayResponse(ms, std::move(stream));
    }, bh_http::Dispatch::Inline);

    // Static files from the mounted directory, through bh-http-web-ext's handler.
    if (std::filesystem::is_directory("/data/static")) {
        bh_web_ext::StaticFilesConfig staticConfig;
        staticConfig.rootDir = "/data/static";
        staticConfig.urlPrefix = "/static";
        server.get("/static/*", bh_web_ext::makeStaticFilesHandler(staticConfig));
    }
}


// ── CPU pinning plan ────────────────────────────────────────────────────────
//
// The benchmark host CPU is a Threadripper PRO 3995WX: 16 CCXs (16 MB L3
// each, 4 physical cores / 8 threads per CCX, 64 physical cores / 128 threads
// in the machine, sibling of CPU N is N+64). HttpArena's standard profile
// cpuset for the server is (0-31,64-95): 8 CCXs = 32 physical cores / 64
// logical threads; the other 32 physical cores (CCX 8-15) run the load
// generator. Everything below adapts to whatever cpuset the container gets.
//
// The framework default plan puts most cores in the worker pool, so
// Dispatch::Inline handlers can only use the few I/O cores while the rest sit
// idle. Every H1 route here is registered with Dispatch::Inline (the async
// /delay too, on its I/O loop), so this plan gives every logical CPU one HTTP
// I/O thread: one on each physical core's primary logical CPU and one on its
// SMT sibling. Inline routes can then use every physical core and its SMT
// sibling.
//   - Worker threads (one per physical core, on the SMT siblings) stay for
//     the per-CCX pool and BlockingIo validation and are parked for these
//     routes.
//   - BlockingIo gets one helper per CCX, sharing the physical core of that
//     CCX first Worker (the framework validates this pairing).
//   - A handoff from an I/O thread to the pool, if used, stays inside the same
//     CCX (ClusterStrict locality).
// Everything is derived from the CPUs the container is allowed at startup.

struct CpuPinPlan {
    std::vector<int> io;        // every logical CPU: primary and SMT sibling per core
    std::vector<int> worker;    // SMT sibling of each physical core (one per core)
    std::vector<int> blocking;  // one CPU per CCX, on a Worker physical core
};

CpuPinPlan buildCpuPinPlan() {
    struct Core {
        unsigned cluster = 0;
        int primary = -1;
        int sibling = -1;
    };
    std::map<std::pair<unsigned, unsigned>, Core> cores;  // (clusterId, physicalCoreId)
    for (const auto& cpu : bh_net::availableCpus()) {
        auto& core = cores[{cpu.clusterId, cpu.physicalCoreId}];
        core.cluster = cpu.clusterId;
        if (cpu.type == bh_http::CPUCoreType::HyperThread) {
            if (core.sibling < 0 || static_cast<int>(cpu.index) < core.sibling) {
                core.sibling = static_cast<int>(cpu.index);
            }
        } else if (core.primary < 0 || static_cast<int>(cpu.index) < core.primary) {
            core.primary = static_cast<int>(cpu.index);
        }
    }

    std::vector<Core> ordered;
    ordered.reserve(cores.size());
    for (const auto& entry : cores) ordered.push_back(entry.second);
    std::sort(ordered.begin(), ordered.end(), [](const Core& a, const Core& b) {
        const int ac = a.primary >= 0 ? a.primary : a.sibling;
        const int bc = b.primary >= 0 ? b.primary : b.sibling;
        return a.cluster != b.cluster ? a.cluster < b.cluster : ac < bc;
    });

    CpuPinPlan plan;
    plan.io.reserve(ordered.size() * 2);
    plan.worker.reserve(ordered.size());
    unsigned lastCluster = 0;
    bool first = true;
    for (const Core& core : ordered) {
        const int primary = core.primary >= 0 ? core.primary : core.sibling;
        if (primary < 0) continue;
        const int sibling = core.sibling >= 0 ? core.sibling : primary;
        plan.io.push_back(primary);
        if (sibling != primary) plan.io.push_back(sibling);
        plan.worker.push_back(sibling);
        if (first || core.cluster != lastCluster) {
            plan.blocking.push_back(sibling);
            lastCluster = core.cluster;
            first = false;
        }
    }
    return plan;
}

}  // namespace

int main() {
    const auto dataset = loadDataset();

    const CpuPinPlan pin = buildCpuPinPlan();

    bh_http::ServerConfig config;
    config.host = "0.0.0.0";
    config.port = 8080;
    // Deployment sizing for the entry: bound initial connection memory and
    // provide worker coroutine capacity for concurrent requests.
    config.initialReadBufferBytes = 512;
    config.coroutinesPerWorker = 2048;
    config.tlsBackend = bh_net::TlsBackend::OpenSSL;

    // Select the transport at process startup, never per request.
    const char* backendEnv = std::getenv("BH_HTTP_IO_BACKEND");
    const std::string_view backend = backendEnv ? backendEnv : "epoll";
    if (backend == "epoll") {
        config.ioBackend = bh_http::IoBackend::Epoll;
    } else if (backend == "io_uring") {
        config.ioBackend = bh_http::IoBackend::IoUring;
    } else {
        std::fprintf(stderr, "[bh-http-entry] invalid BH_HTTP_IO_BACKEND\n");
        return EXIT_FAILURE;
    }

    if (!pin.io.empty()) {
        config.ioThreads = static_cast<unsigned>(pin.io.size());
        config.workers = static_cast<unsigned>(pin.worker.size());
        config.blockingIoThreads = static_cast<unsigned>(pin.blocking.size());
        config.threadAffinitySelector = [pin](const bh_http::ThreadAffinityInfo& thread,
                                              std::span<const bh_http::CPUCoreInfo>) -> int {
            using bh_http::ThreadRole;
            switch (thread.role) {
                case ThreadRole::HttpIo:
                case ThreadRole::TcpIo:
                case ThreadRole::UdpIo:
                    return pin.io[thread.roleIndex % pin.io.size()];
                case ThreadRole::MainAccept:
                    return pin.io[0];
                case ThreadRole::Worker:
                case ThreadRole::HttpWorker:
                case ThreadRole::WebSocketWorker:
                case ThreadRole::TcpWorker:
                case ThreadRole::UdpWorker:
                    return pin.worker[thread.roleIndex % pin.worker.size()];
                case ThreadRole::BlockingIo:
                    return pin.blocking[thread.roleIndex % pin.blocking.size()];
            }
            return pin.io[0];
        };
    }

    bh_http::Server server(config);
    registerRoutes(server, dataset);
    server.start();

#if defined(__linux__)
    // Each plaintext I/O loop opens one ring when io_uring initialization
    // succeeds. Reject a missing/partial ring setup instead of scoring fallback.
    // This is startup-only; TLS deliberately follows the framework's epoll path.
    unsigned rings = 0;
    for (const auto& fd : std::filesystem::directory_iterator("/proc/self/fd")) {
        std::error_code ec;
        const auto link = std::filesystem::read_symlink(fd.path(), ec);
        if (!ec && link == "anon_inode:[io_uring]") ++rings;
    }
    const unsigned expectedRings = backend == "io_uring" ? config.ioThreads : 0u;
    std::fprintf(stderr, "[bh-http-entry] backend=%s io_threads=%u rings=%u expected=%u\n",
                 backendEnv ? backendEnv : "epoll", config.ioThreads, rings, expectedRings);
    if (rings != expectedRings || (backend == "io_uring" && !rings)) {
        std::fprintf(stderr, "[bh-http-entry] backend initialization mismatch\n");
        return EXIT_FAILURE;
    }
#endif

    // The TLS profiles (json-tls, 8gbit) run on :8081 with the certificate
    // pair the harness mounts at /certs. bh-http 0.1.25 adds it as an extra
    // listener on the same Server, sharing the runtime's thread pools.
    if (std::filesystem::exists("/certs/server.crt") &&
        std::filesystem::exists("/certs/server.key")) {
        bh_http::HttpListenerConfig tlsListener;
        tlsListener.host = "0.0.0.0";
        tlsListener.port = 8081;
        tlsListener.tlsCertPath = "/certs/server.crt";
        tlsListener.tlsKeyPath = "/certs/server.key";
        server.listen(tlsListener);
    }

    return server.run();
}
