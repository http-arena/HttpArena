module main

import db.pg
import json2
import os
import strconv
import strings
import vix
import vix.hub
import vix.internal.bytes as vbytes
import vix.internal.json as vjson
import vix.middleware.gzip
import vix.plugin.ws
import vix.viper

const content_type_json = 'application/json'
const default_addr = '0.0.0.0:8080'
const default_dataset = 'data/dataset.json'
// default_body_buffer_max is above the largest body the profiles return (the
// 24.5 KiB fortunes page) so the GC build reuses its buffer; smaller values drop
// and rebuild it on every request.
const default_body_buffer_max = 32768

// Rating and DatasetItem are the shape of `data/dataset.json`, the 50 items the
// `json-comp` profile asks for. The file is HttpArena's, so the answers can be
// compared with its own validator.
struct Rating {
	score i64
	count i64
}

struct DatasetItem {
	id       i64
	name     string
	category string
	price    i64
	quantity i64
	active   bool
	tags     []string
	rating   Rating
}

// State is the application state. `dataset` is written once before the server
// starts and read by every worker without a lock; `loop` is the hub loop, and
// `db` is a pool that is thread-safe by itself.
@[heap]
struct State {
mut:
	loop    &hub.Pool = unsafe { nil }
	shards  map[voidptr]&DelayShard
	db      &pg.DB = unsafe { nil }
	dataset []DatasetItem
}

fn env_int(name string, fallback int) int {
	raw := os.getenv_opt(name) or { return fallback }
	return int(strconv.parse_int(raw, 10, 32) or { fallback })
}

// baseline answers `a + b`, which is the whole of the profile's work. The
// answer is written into the response's reusable buffer and the content type
// is explicit so the serializer does not fall back to octet-stream for Bytes.
fn baseline(mut c vix.Ctx) ! {
	a := c.req.query_i64('a') or { 0 }
	b := c.req.query_i64('b') or { 0 }
	c.resp.body_buf.clear()
	vbytes.append_i64(mut c.resp.body_buf, a + b)
	c.resp.body = vix.Bytes{}
	c.resp.content_type = 'text/plain; charset=utf-8'
}

// spec_get answers the compliance probe's GET /spec and HEAD /spec.
fn spec_get(mut c vix.Ctx) ! {
	c.resp.text('spec ok')
}

// spec_options answers OPTIONS /spec with the allowed methods.
fn spec_options(mut c vix.Ctx) ! {
	_ := c.req.body_str()!
	c.resp.set_header(.allow, 'GET, HEAD, POST, OPTIONS')!
}

// spec_post echoes the request body byte for byte.
fn spec_post(mut c vix.Ctx) ! {
	body := c.req.body_str()!
	c.resp.set_header(.content_type, 'application/octet-stream')!
	c.resp.text(body)
}

// spec_headers echoes the request headers, one per line.
fn spec_headers(mut c vix.Ctx) ! {
	_ := c.req.body_str()!
	mut sb := strings.new_builder(128)
	for h in c.req.headers() {
		sb.write_string(h.key)
		sb.write_string(': ')
		sb.write_string(h.value)
		sb.write_string('\n')
	}
	c.resp.text(sb.str())
}

// pipeline is the route the manual's `-p 16` command drives. The current profile
// table of the arena no longer runs it, but it is the only profile that measures
// HTTP/1.1 pipelining, so the route stays and `run.sh` can drive it.
fn pipeline(mut c vix.Ctx) ! {
	c.resp.text('ok')
}

// baseline_post adds the body to the query sum. The body arrives decoded whether
// it was sent with `Content-Length` or chunked, so the two templates share this
// handler.
fn baseline_post(mut c vix.Ctx) ! {
	n := c.req.body_i64() or {
		c.resp.status(400)
		c.resp.text('the body is not an integer')
		return
	}
	a := c.req.query_i64('a') or { 0 }
	b := c.req.query_i64('b') or { 0 }
	c.resp.body_buf.clear()
	vbytes.append_i64(mut c.resp.body_buf, a + b + n)
	c.resp.body = vix.Bytes{}
	c.resp.content_type = 'text/plain; charset=utf-8'
}

// append_json_items writes the `json-comp` answer: the first `count` items of
// the dataset with `total` computed from the request's multiplier. The body is
// serialized from the current items on every request, never cached.
fn append_json_items(mut out []u8, dataset []DatasetItem, count int, m i64) {
	vbytes.push_string(mut out, '{"items":[')
	for i in 0 .. count {
		if i > 0 {
			out << u8(`,`)
		}
		it := dataset[i]
		vbytes.push_string(mut out, '{"id":')
		vbytes.append_i64(mut out, it.id)
		vbytes.push_string(mut out, ',"name":')
		vjson.append_string(mut out, it.name)
		vbytes.push_string(mut out, ',"category":')
		vjson.append_string(mut out, it.category)
		vbytes.push_string(mut out, ',"price":')
		vbytes.append_i64(mut out, it.price)
		vbytes.push_string(mut out, ',"quantity":')
		vbytes.append_i64(mut out, it.quantity)
		vbytes.push_string(mut out, ',"active":')
		vbytes.push_string(mut out, if it.active { 'true' } else { 'false' })
		vbytes.push_string(mut out, ',"tags":[')
		for j, tag in it.tags {
			if j > 0 {
				out << u8(`,`)
			}
			vjson.append_string(mut out, tag)
		}
		vbytes.push_string(mut out, '],"rating":{"score":')
		vbytes.append_i64(mut out, it.rating.score)
		vbytes.push_string(mut out, ',"count":')
		vbytes.append_i64(mut out, it.rating.count)
		vbytes.push_string(mut out, '},"total":')
		vbytes.append_i64(mut out, it.price * it.quantity * m)
		out << u8(`}`)
	}
	vbytes.push_string(mut out, '],"count":')
	vbytes.append_i64(mut out, i64(count))
	out << u8(`}`)
}

// json_route answers the `json-comp` profile. The body is written directly into
// the response's reusable buffer on every request; the gzip middleware installed
// on the route compresses it when the client accepts gzip.
fn json_route(state &State) vix.Handler {
	return fn [state] (mut c vix.Ctx) ! {
		n := int(c.req.param_i32('count') or { 0 })
		mut m := c.req.query_i64('m') or { 0 }
		if m == 0 {
			m = 1
		}
		count := if n < 0 {
			0
		} else if n > state.dataset.len {
			state.dataset.len
		} else {
			n
		}
		c.resp.body_buf.clear()
		append_json_items(mut c.resp.body_buf, state.dataset, count, m)
		c.resp.body = vix.Bytes{}
		c.resp.content_type = 'application/json; charset=utf-8'
	}
}

// ws_route is the `echo-ws` family: every text frame goes back unchanged, which
// is what gcannon's `--ws` counts. The socket runs on the hub, not on a worker.
fn ws_route(state &State) vix.Handler {
	return ws.new(
		on_message: fn (mut w ws.Ws, msg ws.WsMessage) {
			if msg.text {
				w.write_text_bytes(msg.data) or {}
			} else {
				w.write_binary(msg.data) or {}
			}
		}
	)
}

fn load_dataset(path string) ![]DatasetItem {
	raw := os.read_file(path)!
	return json2.decode[[]DatasetItem](raw)!
}

fn build(workers int) !&vix.App {
	dataset_path := os.getenv_opt('DATASET') or { default_dataset }
	dataset := load_dataset(dataset_path) or {
		return error('http_arena: cannot read the dataset at ${dataset_path}: ${err}')
	}
	mut state := &State{
		dataset: dataset
	}
	mut app := vix.new(state)
	state.loop = app.hub(hub.HubOpts{
		workers:   workers
		user_data: voidptr(state)
	})!
	state.shards = map[voidptr]&DelayShard{}
	new_delay_shards(mut state)
	state.connect_db()
	doc_key := json_doc_key(mut app)
	app.routes(fn [state, doc_key] (mut r vix.Router) ! {
		r.get('/delay/{ms}', delay_route(state))!
		r.get('/baseline11', baseline)!
		r.post('/baseline11', baseline_post)!
		r.get('/spec', spec_get)!
		r.head('/spec', spec_get)!
		r.options('/spec', spec_options)!
		r.post('/spec', spec_post)!
		r.get('/spec/headers', spec_headers)!
		r.post('/spec/headers', spec_headers)!
		r.get('/pipeline', pipeline)!
		gz := gzip.new()
		r.group('/json', fn [state, gz] (mut g vix.Group) ! {
			g.use(gz)
			g.get('/{count}', json_route(state))!
		})!
		r.post('/json', json_route_post(doc_key))!
		r.get('/fortunes', fortunes_route(state))!
		r.get('/ws', ws_route(state))!
	})!
	return app
}

fn main() {
	workers := env_workers()
	mut app := build(workers) or {
		eprintln(err.msg())
		exit(1)
	}
	addr := os.getenv_opt('ADDR') or { default_addr }
	max_conns := env_int('MAX_CONNS', 0)
	read_buffer := env_int('READ_BUFFER', 0)
	body_buffer_max := env_int('BODY_BUFFER_MAX', default_body_buffer_max)
	app.configure(addr: addr, workers: workers, body_buffer_max: body_buffer_max)
	app.run(viper.new(max_conns: max_conns, read_buffer: read_buffer)) or {
		eprintln(err.msg())
		exit(1)
	}
}
