// HttpArena benchmark handler module for naati (compiled into naati via wire-module.pl).
// Uses Goose's built-in stdlib `json` module (stdlib/json.goose) for both parsing
// /data/dataset.json at startup and serializing /json/{count}?m={multiplier} per request.
// Answers /baseline11 (GET/POST), /baseline2 (GET), /json/{count}?m={multiplier} (GET),
// /echo (POST), and /pipeline (fallback); /static/* and /pipeline are served by naati's
// native static-file and return fast paths configured in naati.conf.
import std;
import json;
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
var arena_str_pool: u8[>..] = [];
var arena_scratch: u8[>..] = [];
var arena_items: ArenaItem[64] = [ArenaItem {}; 64];
var arena_item_count: i64 = 0;
var arena_loaded: bool = false;
var arena_echo_buf: u8[>..<] = [];

fn arena_intern(s: const u8[:]) -> ArenaStr {
    let off = arena_str_pool.len;
    arena_str_pool.append(s);
    return ArenaStr { off: off, len: s.len };
}

fn arena_ensure_dataset() {
    if arena_loaded { return; }
    arena_loaded = true;
    arena_item_count = 0;
    var stage: i32 = 0;
    let got = io_slurp("/data/dataset.json", arena_raw, stage);
    if got <= 0 || arena_raw.len == 0 { return; }
    var jr = json::reader(arena_raw);
    json::each_element(jr) {
        if arena_item_count < ARENA_MAX_ITEMS {
            var it = ArenaItem {};
            json::each_member(jr) { key =>
                if key == "id" {
                    it.id = json::read_int(jr);
                } else if key == "price" {
                    it.price = json::read_int(jr);
                } else if key == "quantity" {
                    it.quantity = json::read_int(jr);
                } else if key == "active" {
                    it.active = json::read_bool(jr);
                } else if key == "name" {
                    it.name = arena_intern(json::read_string(jr, arena_scratch));
                } else if key == "category" {
                    it.category = arena_intern(json::read_string(jr, arena_scratch));
                } else if key == "tags" {
                    json::each_element(jr) {
                        let tg = arena_intern(json::read_string(jr, arena_scratch));
                        if it.ntags < ARENA_MAX_TAGS {
                            it.tag_off[it.ntags] = tg.off;
                            it.tag_len[it.ntags] = tg.len;
                            it.ntags++;
                        }
                    };
                } else if key == "rating" {
                    json::each_member(jr) { rk =>
                        if rk == "score" { it.score = json::read_int(jr); }
                        else if rk == "count" { it.rating_count = json::read_int(jr); }
                        else { json::skip(jr); }
                    };
                } else {
                    json::skip(jr);
                }
            };
            arena_items[arena_item_count] = it;
            arena_item_count++;
        } else {
            json::skip(jr);
        }
    };
    if !json::finish(jr) { arena_item_count = 0; }
}

// ---- query string & integer parsing ----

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

// ---- GET /json/{count}?m={multiplier} (serialized via stdlib/json.goose) ----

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
    var out: u8[>..] = [];
    out.push('{');
    json::format_key(out, "items");
    out.push('[');
    for i in count {
        let it .= arena_items[i];
        if i > 0 { out.push(','); }
        out.push('{');
        json::format_key(out, "id");
        json::format_int(out, it.id);
        out.push(',');
        json::format_key(out, "name");
        json::format_string(out, arena_str_pool[it.name.off..it.name.off + it.name.len]);
        out.push(',');
        json::format_key(out, "category");
        json::format_string(out, arena_str_pool[it.category.off..it.category.off + it.category.len]);
        out.push(',');
        json::format_key(out, "price");
        json::format_int(out, it.price);
        out.push(',');
        json::format_key(out, "quantity");
        json::format_int(out, it.quantity);
        out.push(',');
        json::format_key(out, "active");
        json::format_bool(out, it.active);
        out.push(',');
        json::format_key(out, "tags");
        out.push('[');
        for t in it.ntags {
            if t > 0 { out.push(','); }
            let to = it.tag_off[t];
            let tl = it.tag_len[t];
            json::format_string(out, arena_str_pool[to..to + tl]);
        }
        out.append("],");
        json::format_key(out, "rating");
        out.push('{');
        json::format_key(out, "score");
        json::format_int(out, it.score);
        out.push(',');
        json::format_key(out, "count");
        json::format_int(out, it.rating_count);
        out.append("},");
        json::format_key(out, "total");
        json::format_int(out, it.price * it.quantity * m);
        out.push('}');
    }
    out.append("],");
    json::format_key(out, "count");
    json::format_int(out, count);
    out.push('}');
    return arena_send_resp(r, 200, "application/json", out[..]);
}

// ---- async POST body completion callback (UM_ARENA) ----

fn arena_post_finish(idx: i64, ui: i64) {
    var c .= hn_conns.items[idx];
    var r .= cq(c);
    var u .= up_pool.items[ui];
    arena_echo_buf.clear();
    if u.cb_spill && u.cb_fd >= 0 && u.cb_flen > 0 {
        var pos: i64 = 0;
        var tmp: u8[8192] = [0; 8192];
        while pos < u.cb_flen {
            var want = u.cb_flen - pos;
            if want > 8192 { want = 8192; }
            let got = hio_pread(u.cb_fd, tmp[..want], pos);
            if got <= 0 { break; }
            arena_echo_buf.append(tmp[..got]);
            pos += got;
        }
    } else if u.cb_len > 0 {
        arena_echo_buf.append(hn_mem.items[u.cb_off..u.cb_off + u.cb_len]);
    }
    let uri = rq_s(r, r.uri);
    u.phase = UP_DONE;
    hn_untimer(c);
    ho_reset();
    if uri == "/echo" {
        let rc = arena_send_resp(r, 200, "application/octet-stream", arena_echo_buf[..]);
        up_client_run(idx, rc);
        return;
    }
    let sum = arena_sum_args(rq_s(r, r.args)) + arena_parse_int(arena_echo_buf[..]);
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
