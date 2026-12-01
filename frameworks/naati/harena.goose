// HttpArena benchmark handler module for naati (compiled into naati via wire-module.pl).
// Answers /baseline11 (GET/POST), /baseline2 (GET), /json/{count}?m={multiplier} (GET),
// /echo (POST), and /pipeline (fallback); /static/* and /pipeline are served by naati's
// native static-file and return fast paths configured in naati.conf.
import std;
import core.sys;
import http.hsys;
import http.hreq;
import http.hstate;
import http.hout;
import http.hmods;
import http.hconn;
import upstream.uengine;
import conf.http_conf;

let ARENA_MAX_ITEMS = 64;
let ARENA_MAX_TAGS = 8;

struct ArenaStr { off: i64 = 0, len: i64 = 0 }

struct ArenaItem {
    id: i64 = 0,
    price: i64 = 0,
    quantity: i64 = 0,
    score: i64 = 0,
    rating_count: i64 = 0,
    active: bool = false,
    name: ArenaStr = ArenaStr {},
    category: ArenaStr = ArenaStr {},
    tag_off: i64[8] = [0; 8],
    tag_len: i64[8] = [0; 8],
    ntags: i64 = 0,
}

var arena_raw: u8[>..] = [];
var arena_items: ArenaItem[64] = [ArenaItem {}; 64];
var arena_item_count: i64 = 0;
var arena_loaded: bool = false;
var arena_json_buf: u8[>..<] = [];

// ---- minimal JSON scanner scoped to /data/dataset.json ----

fn arena_ws(b: const u8[:], p0: i64) -> i64 {
    var p = p0;
    while p < b.len && (b[p] == ' ' || b[p] == 9 || b[p] == 13 || b[p] == 10) { p++; }
    return p;
}

fn arena_json_str(b: const u8[:], p0: i64, out: ArenaStr&) -> i64 {
    if p0 >= b.len || b[p0] != '"' { return -1; }
    var p = p0 + 1;
    let start = p;
    while p < b.len && b[p] != '"' {
        if b[p] == '\\' && p + 1 < b.len { p++; }
        p++;
    }
    if p >= b.len { return -1; }
    out = ArenaStr { off: start, len: p - start };
    return p + 1;
}

fn arena_json_skip(b: const u8[:], p0: i64) -> i64 {
    var p = arena_ws(b, p0);
    if p >= b.len { return -1; }
    if b[p] == '"' {
        var tmp = ArenaStr {};
        return arena_json_str(b, p, tmp);
    }
    if b[p] == '{' || b[p] == '[' {
        var depth: i64 = 1;
        p++;
        while p < b.len && depth > 0 {
            let ch = b[p];
            if ch == '"' {
                var tmp = ArenaStr {};
                p = arena_json_str(b, p, tmp);
                if p < 0 { return -1; }
                continue;
            }
            if ch == '{' || ch == '[' { depth++; }
            else if ch == '}' || ch == ']' { depth--; }
            p++;
        }
        return if depth == 0 { p } else { -1 };
    }
    while p < b.len && b[p] != ',' && b[p] != '}' && b[p] != ']' && b[p] != ' ' && b[p] != 9 && b[p] != 13 && b[p] != 10 {
        p++;
    }
    return p;
}

fn arena_parse_int(s: const u8[:]) -> i64 {
    var p: i64 = 0;
    while p < s.len && (s[p] == ' ' || s[p] == 9 || s[p] == 13 || s[p] == 10) { p++; }
    var neg = false;
    if p < s.len && s[p] == '-' { neg = true; p++; }
    var n: i64 = 0;
    while p < s.len && s[p] >= '0' && s[p] <= '9' {
        n = n * 10 + (s[p] - '0') as i64;
        p++;
    }
    return if neg { -n } else { n };
}

fn arena_json_int(b: const u8[:], p0: i64) -> i64 {
    var p = p0;
    var neg = false;
    if p < b.len && b[p] == '-' { neg = true; p++; }
    var n: i64 = 0;
    while p < b.len && b[p] >= '0' && b[p] <= '9' {
        n = n * 10 + (b[p] - '0') as i64;
        p++;
    }
    return if neg { -n } else { n };
}

fn arena_parse_item(b: const u8[:], p0: i64, it: ArenaItem&) -> i64 {
    var p = p0 + 1;
    loop {
        p = arena_ws(b, p);
        if p >= b.len { return -1; }
        if b[p] == '}' { return p + 1; }
        if b[p] == ',' { p++; continue; }
        var key = ArenaStr {};
        p = arena_json_str(b, p, key);
        if p < 0 { return -1; }
        p = arena_ws(b, p);
        if p >= b.len || b[p] != ':' { return -1; }
        p = arena_ws(b, p + 1);
        if p >= b.len { return -1; }
        let ks = b[key.off..key.off + key.len];
        if ks == "id" {
            it.id = arena_json_int(b, p);
            p = arena_json_skip(b, p);
        } else if ks == "price" {
            it.price = arena_json_int(b, p);
            p = arena_json_skip(b, p);
        } else if ks == "quantity" {
            it.quantity = arena_json_int(b, p);
            p = arena_json_skip(b, p);
        } else if ks == "active" {
            it.active = b[p] == 't';
            p = arena_json_skip(b, p);
        } else if ks == "name" {
            p = arena_json_str(b, p, it.name);
        } else if ks == "category" {
            p = arena_json_str(b, p, it.category);
        } else if ks == "tags" {
            if b[p] != '[' { return -1; }
            p++;
            loop {
                p = arena_ws(b, p);
                if p >= b.len { return -1; }
                if b[p] == ']' { p++; break; }
                if b[p] == ',' { p++; continue; }
                var tg = ArenaStr {};
                p = arena_json_str(b, p, tg);
                if p < 0 { return -1; }
                if it.ntags < ARENA_MAX_TAGS {
                    it.tag_off[it.ntags] = tg.off;
                    it.tag_len[it.ntags] = tg.len;
                    it.ntags++;
                }
            }
        } else if ks == "rating" {
            if b[p] != '{' { return -1; }
            p++;
            loop {
                p = arena_ws(b, p);
                if p >= b.len { return -1; }
                if b[p] == '}' { p++; break; }
                if b[p] == ',' { p++; continue; }
                var rk = ArenaStr {};
                p = arena_json_str(b, p, rk);
                if p < 0 { return -1; }
                p = arena_ws(b, p);
                if p >= b.len || b[p] != ':' { return -1; }
                p = arena_ws(b, p + 1);
                if p >= b.len { return -1; }
                let rks = b[rk.off..rk.off + rk.len];
                if rks == "score" { it.score = arena_json_int(b, p); }
                else if rks == "count" { it.rating_count = arena_json_int(b, p); }
                p = arena_json_skip(b, p);
                if p < 0 { return -1; }
            }
        } else {
            p = arena_json_skip(b, p);
        }
        if p < 0 { return -1; }
    }
}

fn arena_ensure_dataset() {
    if arena_loaded { return; }
    arena_loaded = true;
    arena_item_count = 0;
    var stage: i32 = 0;
    let got = io_slurp("/data/dataset.json", arena_raw, stage);
    if got <= 0 || arena_raw.len == 0 { return; }
    let b = arena_raw[..];
    var p = arena_ws(b, 0);
    if p >= b.len || b[p] != '[' { return; }
    p++;
    while arena_item_count < ARENA_MAX_ITEMS {
        p = arena_ws(b, p);
        if p >= b.len || b[p] == ']' { break; }
        if b[p] == ',' { p++; continue; }
        if b[p] != '{' { break; }
        var it = ArenaItem {};
        p = arena_parse_item(b, p, it);
        if p < 0 { arena_item_count = 0; return; }
        arena_items[arena_item_count] = it;
        arena_item_count++;
    }
}

// ---- query string parsing ----

fn arena_sum_args(args: const u8[:]) -> i64 {
    if args.len == 0 { return 0; }
    var sum: i64 = 0;
    var p: i64 = 0;
    while p < args.len {
        var eq = p;
        while eq < args.len && args[eq] != '=' { eq++; }
        if eq >= args.len { break; }
        let v = eq + 1;
        var amp = v;
        while amp < args.len && args[amp] != '&' { amp++; }
        sum += arena_parse_int(args[v..amp]);
        p = if amp < args.len { amp + 1 } else { args.len };
    }
    return sum;
}

fn arena_arg_m(args: const u8[:]) -> i64 {
    if args.len == 0 { return 1; }
    var p: i64 = 0;
    while p < args.len {
        var eq = p;
        while eq < args.len && args[eq] != '=' { eq++; }
        if eq >= args.len { break; }
        let v = eq + 1;
        var amp = v;
        while amp < args.len && args[amp] != '&' { amp++; }
        if eq - p == 1 && args[p] == 'm' { return arena_parse_int(args[v..amp]); }
        p = if amp < args.len { amp + 1 } else { args.len };
    }
    return 1;
}

// ---- response helper ----

fn arena_send_resp(r: Req&, status: i64, ctype: const u8[:], body: const u8[:]) -> i64 {
    r.o_status = status;
    r.o_clen = body.len;
    r.o_ctype = rq_add(r, ctype);
    var done = false;
    let rc = hm_send_header(r, done);
    if done { return rc; }
    ho_buf.append(body);
    return RC_OK;
}

// ---- GET /json/{count}?m={multiplier} ----

fn arena_json_handler(r: Req&, uri: const u8[:]) -> i64 {
    let drc = hn_discard_body(r);
    if drc != 0 { return drc; }
    arena_ensure_dataset();
    if arena_item_count == 0 {
        return arena_send_resp(r, 500, "text/plain", "dataset unavailable");
    }
    if uri.len <= 6 {
        return arena_send_resp(r, 400, "text/plain", "Bad Request");
    }
    var count: i64 = 0;
    for i in 6..uri.len {
        let ch = uri[i];
        if ch < '0' || ch > '9' { count = -1; break; }
        count = count * 10 + (ch - '0') as i64;
        if count > ARENA_MAX_ITEMS { break; }
    }
    if count < 1 || count > arena_item_count {
        return arena_send_resp(r, 400, "text/plain", "Bad Request");
    }
    let m = arena_arg_m(rq_s(r, r.args));
    let raw = arena_raw[..];
    arena_json_buf.clear();
    arena_json_buf.append("{\"items\":[");
    for i in count {
        let it .= arena_items[i];
        if i > 0 { arena_json_buf.push(','); }
        format(arena_json_buf, "{\"id\":", it.id, ",\"name\":\"", raw[it.name.off..it.name.off + it.name.len],
               "\",\"category\":\"", raw[it.category.off..it.category.off + it.category.len],
               "\",\"price\":", it.price, ",\"quantity\":", it.quantity,
               ",\"active\":", if it.active { "true" } else { "false" }, ",\"tags\":[");
        for t in it.ntags {
            if t > 0 { arena_json_buf.push(','); }
            arena_json_buf.push('"');
            let to = it.tag_off[t];
            let tl = it.tag_len[t];
            arena_json_buf.append(raw[to..to + tl]);
            arena_json_buf.push('"');
        }
        format(arena_json_buf, "],\"rating\":{\"score\":", it.score, ",\"count\":", it.rating_count,
               "},\"total\":", it.price * it.quantity * m, "}");
    }
    format(arena_json_buf, "],\"count\":", count, "}");
    return arena_send_resp(r, 200, "application/json", arena_json_buf[..]);
}

// ---- async POST body completion callback (UM_ARENA) ----

fn arena_post_finish(idx: i64, ui: i64) {
    var c .= hn_conns.items[idx];
    var r .= cq(c);
    var u .= up_pool.items[ui];
    arena_json_buf.clear();
    if u.cb_len > 0 { arena_json_buf.append(hn_mem.items[u.cb_off..u.cb_off + u.cb_len]); }
    let uri = rq_s(r, r.uri);
    u.phase = UP_DONE;
    hn_untimer(c);
    ho_reset();
    if uri == "/echo" {
        let rc = arena_send_resp(r, 200, "application/octet-stream", arena_json_buf[..]);
        up_client_run(idx, rc);
        return;
    }
    let sum = arena_sum_args(rq_s(r, r.args)) + arena_parse_int(arena_json_buf[..]);
    var out: u8[>..<] = [];
    format(out, sum);
    let rc = arena_send_resp(r, 200, "text/plain", out[..]);
    up_client_run(idx, rc);
}

// ---- main location handler ----

fn arena_handler(r: Req&) -> i64 {
    if (r.method & (M_GET | M_POST | M_HEAD)) == 0 {
        let drc = hn_discard_body(r);
        if drc != 0 { return drc; }
        return arena_send_resp(r, 405, "text/plain", "Method Not Allowed");
    }
    let uri = rq_s(r, r.uri);
    if uri == "/pipeline" {
        let drc = hn_discard_body(r);
        if drc != 0 { return drc; }
        return arena_send_resp(r, 200, "text/plain", "ok");
    }
    if uri.len > 6 && uri[..6] == "/json/" {
        return arena_json_handler(r, uri);
    }
    if uri == "/baseline2" {
        let drc = hn_discard_body(r);
        if drc != 0 { return drc; }
        var out: u8[>..<] = [];
        format(out, arena_sum_args(rq_s(r, r.args)));
        return arena_send_resp(r, 200, "text/plain", out[..]);
    }
    if uri == "/baseline11" {
        if r.method == M_POST {
            let ui = up_get(r.conn);
            var u .= up_pool.items[ui];
            u.loc = r.loc;
            u.phase = UP_IDLE;
            u.module = UM_ARENA;
            return RC_UPSTREAM;
        }
        let drc = hn_discard_body(r);
        if drc != 0 { return drc; }
        var out: u8[>..<] = [];
        format(out, arena_sum_args(rq_s(r, r.args)));
        return arena_send_resp(r, 200, "text/plain", out[..]);
    }
    if uri == "/echo" && r.method == M_POST {
        let ui = up_get(r.conn);
        var u .= up_pool.items[ui];
        u.loc = r.loc;
        u.phase = UP_IDLE;
        u.module = UM_ARENA;
        return RC_UPSTREAM;
    }
    let drc = hn_discard_body(r);
    if drc != 0 { return drc; }
    return arena_send_resp(r, 404, "text/plain", "Not Found");
}
