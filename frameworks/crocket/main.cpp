// crocket entry for HttpArena: routes are annotated functions discovered by
// reflection, query strings bind onto structs, Json<T> is the response.

#include <crocket/crocket.hpp>

#include <algorithm>
#include <chrono>
#include <charconv>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <string>
#include <string_view>
#include <vector>

using namespace crocket;

namespace arena {

struct Rating {
  std::int64_t score;
  std::int64_t count;
};

// One struct for the dataset row and the response item: `total` is absent in
// /data/dataset.json and filled in per request.
struct Item {
  std::int64_t id;
  std::string name;
  std::string category;
  std::int64_t price;
  std::int64_t quantity;
  bool active;
  std::vector<std::string> tags;
  Rating rating;
  std::int64_t total = 0;
};

struct Items {
  std::vector<Item> items;
  std::size_t count;
};

struct Dataset {
  std::vector<Item> items;
};

struct Operands {
  std::int64_t a = 0;
  std::int64_t b = 0;
};

struct Multiplier {
  std::int64_t m = 1;
};

auto body_value(std::string_view body) -> std::int64_t {
  std::int64_t n = 0;
  std::from_chars(body.data(), body.data() + body.size(), n);
  return n;
}

[[= http::get("/baseline11")]]
auto baseline_get(Query<Operands> q) -> std::string { return std::to_string(q->a + q->b); }

[[= http::post("/baseline11")]]
auto baseline_post(Query<Operands> q, const Request& req) -> std::string {
  return std::to_string(q->a + q->b + body_value(req.body));
}

[[= http::get("/pipeline")]]
auto pipeline() -> std::string { return "ok"; }

[[= http::get("/delay/{ms}")]]
auto delay(std::uint32_t ms) -> Task<std::string> {
  if (ms > 0) co_await sleep_for(std::chrono::milliseconds(ms));
  co_return std::to_string(ms);
}

[[= http::get("/json/{count}")]]
auto json_items(State<Dataset> data, std::size_t count, Query<Multiplier> q) -> Json<Items> {
  count = std::min(count, data->items.size());
  Items out{.items = {data->items.begin(), data->items.begin() + count}, .count = count};
  for (auto& item : out.items) item.total = item.price * item.quantity * q->m;
  return Json{std::move(out)};
}

auto load_dataset() -> Dataset {
  const char* path = std::getenv("DATASET_PATH");
  std::ifstream in(path ? path : "/data/dataset.json");
  std::string text{std::istreambuf_iterator<char>(in), {}};
  return {json::from_string<std::vector<Item>>(text).value_or(std::vector<Item>{})};
}

}  // namespace arena

auto main() -> int {
  return build(Config::from_env({.server = {.port = 8080}}))
      .manage(arena::load_dataset())
      .mount("/", reflect_routes<^^arena>())
      .launch();
}
