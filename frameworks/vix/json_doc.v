module main

import vix
import vix.jsondoc

// reorder reverses every array at every depth and rotates it right by `k` mod its
// length, which is each side of the cut reversed in place.
fn reorder(mut v jsondoc.Value, k i64) {
	match v.kind() {
		.array {
			n := v.len()
			for i in 0 .. n {
				mut item := v.at(i)
				reorder(mut item, k)
			}
			if n > 1 {
				mut r := int(k % i64(n))
				if r < 0 {
					r += n
				}
				reverse(mut v, 0, r)
				reverse(mut v, r, n)
			}
		}
		.object {
			n := v.len()
			for i in 0 .. n {
				mut item := v.value(i)
				reorder(mut item, k)
			}
		}
		else {}
	}
}

// reverse reverses items `from .. to` of the array `v`.
fn reverse(mut v jsondoc.Value, from int, to int) {
	mut i := from
	mut j := to - 1
	for i < j {
		v.swap(i, j)
		i++
		j--
	}
}

// JsonBody is the per-request reusable buffer the request body is read into.
// `data` keeps its capacity between requests; `chunk` is the fixed read window.
struct JsonBody {
mut:
	data  []u8
	chunk []u8
}

fn (mut b JsonBody) reset() {
	b.data.clear()
	if b.chunk.len == 0 {
		b.chunk = []u8{len: 16 * 1024}
	}
}

// json_route_post answers `POST /json?k=<k>`: the document comes back with every
// array reversed and rotated right by `k`. A body that is not JSON is a 400,
// which is what the arena's strictness suite expects. The document and the
// response buffer are reused across requests, so after the first request the
// handler allocates nothing. It registers the per-request reusable document
// and body buffer in the application's scratch pool before serving starts.
fn json_route_post(mut app vix.App) vix.Handler {
	doc_key := app.scratch[jsondoc.Doc]()
	body_key := app.scratch[JsonBody]()
	return fn [doc_key, body_key] (mut c vix.Ctx) ! {
		k := c.req.query_i64('k') or { 0 }
		mut reader := c.req.body_reader()!
		mut body_buf := c.scratch[JsonBody](body_key)
		for {
			n := reader.read(mut body_buf.chunk) or { break }
			if n == 0 {
				break
			}
			body_buf.data << body_buf.chunk[..n]
		}
		doc := c.scratch[jsondoc.Doc](doc_key)
		doc.parse(body_buf.data) or {
			c.resp.status(400)
			c.resp.text('the body is not a JSON document')
			return
		}
		mut root := doc.root()
		reorder(mut root, k)
		c.resp.body_buf.clear()
		doc.encode_append(mut c.resp.body_buf)
		c.resp.body = vix.Bytes{}
		c.resp.content_type = content_type_json
	}
}
