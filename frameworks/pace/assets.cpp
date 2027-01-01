#include "endpoints.hpp"

#include <pace/gateway/services.hpp>

#include <pace/runtime/ascii.hpp>

#include <algorithm>
#include <array>
#include <string>
#include <utility>

namespace arena {
namespace {
std::string_view trim(std::string_view text) {
    auto start = text.find_first_not_of(" \t");
    if (start == text.npos) return {};
    return text.substr(start, text.find_last_not_of(" \t") - start + 1);
}

std::string_view media_type(std::string_view path) {
    if (path.ends_with(".js")) return "text/javascript";
    if (path.ends_with(".css")) return "text/css";
    if (path.ends_with(".html")) return "text/html";
    if (path.ends_with(".svg")) return "image/svg+xml";
    if (path.ends_with(".json")) return "application/json";
    return {};
}

// Parse qvalues as thousandths. Undefined weights are distinct from q=0.
int weight(std::string_view parameter) {
    if (!parameter.starts_with("q=") && !parameter.starts_with("Q=")) return 0;
    parameter.remove_prefix(2);
    if (parameter.empty() || (parameter.front() != '0' && parameter.front() != '1')) return 0;
    int value = (parameter.front() - '0') * 1000;
    parameter.remove_prefix(1);
    if (parameter.empty()) return value;
    if (parameter.front() != '.' || parameter.size() > 4) return 0;
    int unit = 100;
    for (char digit : parameter.substr(1)) {
        if (digit < '0' || digit > '9') return 0;
        value += (digit - '0') * unit;
        unit /= 10;
    }
    return value <= 1000 ? value : 0;
}
} // namespace

encodings accepted_encodings(const http::request& request) {
    int br = -1, gz = -1, identity = -1, wildcard = -1;
    for (auto list : request.headers.get_all("accept-encoding")) {
        while (!list.empty()) {
            auto end = list.find(',');
            auto entry = list.substr(0, end);
            auto semi = entry.find(';');
            auto name = trim(entry.substr(0, semi));
            auto q = semi == entry.npos ? 1000 : weight(trim(entry.substr(semi + 1)));
            if (pace::ascii::iequals(name, "br")) br = q;
            else if (pace::ascii::iequals(name, "gzip") || pace::ascii::iequals(name, "x-gzip")) gz = q;
            else if (pace::ascii::iequals(name, "identity")) identity = q;
            else if (name == "*") wildcard = q;
            if (end == list.npos) break;
            list.remove_prefix(end + 1);
        }
    }
    // RFC 9110 section 12.5.3. Prefer an advertised coding when identity
    // has no explicit weight. Leave an unencoded fallback unless excluded.
    if (identity < 0) identity = wildcard == 0 ? 0 : 1;
    if (br < 0) br = std::max(0, wildcard);
    if (gz < 0) gz = std::max(0, wildcard);
    return {br, gz, identity};
}

http::response not_acceptable() {
    auto response = http::text({}, 406);
    response.headers.push_back({"vary", "Accept-Encoding"});
    return response;
}

namespace {
// The path can move when a suffix is inserted. Keep only its length and a
// media type from the static table, never a view into the request target.
struct representation {
    int weight;
    std::string_view suffix;
    const char* coding;
};

struct asset_plan {
    std::size_t end;
    std::string_view type;
    bool webp;
    int identity;
    std::array<representation, 2> variants;

    asset_plan(std::string_view path, encodings weights)
        : end(path.size()), type(media_type(path)), webp(path.ends_with(".webp")),
          identity(weights.identity), variants{{
              {weights.br, ".br", "br"},
              {weights.gzip, ".gz", "gzip"}
          }} {
        if (weights.gzip > weights.br) std::swap(variants[0], variants[1]);
    }

    bool allowed(const representation& choice) const {
        return !type.empty() && choice.weight && choice.weight >= identity;
    }

    void describe(http::response& result, const char* coding = nullptr) const {
        const auto status = result.status;
        if (coding) {
            if (status == 200 || status == 206 || status == 304) {
                result.content_type = type;
                result.headers.push_back({"content-encoding", coding});
            }
        } else if (!identity && (status == 200 || status == 206 || status == 304 || status == 416)) {
            result = not_acceptable();
            return;
        } else if (webp && (status == 200 || status == 206)) {
            result.content_type = "image/webp";
        }
        result.headers.push_back({"vary", "Accept-Encoding"});
    }
};

// Select the representation before PACE applies preconditions and ranges.
auto asset_handler() {
    static const pace::gateway::static_files files(
        "/static", "/data/static",
        {.cache = {.max_bytes = 32 * 1024 * 1024, .max_entries = 256}, .revalidate = true,
         .share_cached_body = true});
    return [](http::request&& request) {
        asset_plan plan(request.path(), accepted_encodings(request));
        for (const auto& choice : plan.variants) {
            if (!plan.allowed(choice)) break;
            request.target.insert(plan.end, choice.suffix);
            auto result = files.serve(request);
            request.target.erase(plan.end, choice.suffix.size());
            if (result.status == 404) continue;
            plan.describe(result, choice.coding);
            return result;
        }
        auto result = files.serve(request);
        plan.describe(result);
        return result;
    };
}
} // namespace

void add_asset_routes(http::app& app) {
    auto asset = asset_handler();
    app.get("/static/*", asset);
    app.head("/static/*", asset);
}
} // namespace arena
