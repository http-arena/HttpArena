/**
 * HttpArena entry for ninots (srdproject).
 *
 * Implements the HTTP/1.1 family of https://http-arena.com/docs/ with the
 * framework's own `createHttpState()`, `defineRoutes()`, `jsonResponse()` and
 * `serve()` over `Bun.serve`:
 *
 * - port 8080: HTTP/1.1 (plain) - baseline, limited-conn, uneven-con, async,
 *   latency-1m, latency-10k, connections-1m, json, json-comp;
 * - port 8081: HTTP/1.1 over TLS - json-tls, static-tls, 8gbit;
 * - `/spec` and `/spec/headers`: the compliance route for the h1 suite.
 *
 * Families with no server API in srdproject 0.2.1 (HTTP/2, HTTP/3, WebSocket,
 * gRPC, gateway, database) are not subscribed in meta.json.
 *
 * @packageDocumentation
 */
import cluster from "node:cluster";
import { readFileSync } from "node:fs";
import { availableParallelism } from "node:os";
import type { BunRequest } from "bun";
import {
  createHttpState,
  defineRoutes,
  jsonResponse,
  serve,
  type RouteHandler,
  type RouteValue,
} from "srdproject/http";
import { createLogger } from "srdproject/log";

interface DatasetItem {
  readonly id: number;
  readonly name: string;
  readonly category: string;
  readonly price: number;
  readonly quantity: number;
  readonly active: boolean;
  readonly tags: readonly string[];
  readonly rating: { readonly score: number; readonly count: number };
}

const DATASET_PATH = "/data/dataset.json";
const STATIC_ROOT = "/data/static";
const CERT_PATH = "/certs/server.crt";
const KEY_PATH = "/certs/server.key";

const TEXT_HEADERS = { "content-type": "text/plain" } as const;
const OCTET_HEADERS = { "content-type": "application/octet-stream" } as const;
const SPEC_BODY = "spec ok";

// A missing dataset is not fatal: /json answers with an empty list so the other
// profiles still run. Read once at startup as values, never kept as JSON text.
let dataset: DatasetItem[] = [];
try {
  dataset = (await Bun.file(DATASET_PATH).json()) as DatasetItem[];
} catch {
  dataset = [];
}

/** Standard URL query parsing of the request URL. @internal */
function queryOf(request: Request): URLSearchParams {
  return new URL(request.url).searchParams;
}

/** Route parameter filled by Bun.serve's native router through defineRoutes. @internal */
function pathParam(request: Request, name: string): string {
  const params = (request as BunRequest<string>).params as Readonly<Record<string, string>>;
  return params[name] ?? "";
}

/** Sums the integer values of every query parameter, as the baseline profile defines. @internal */
function sumQuery(query: URLSearchParams): number {
  let sum = 0;
  for (const value of query.values()) {
    const parsed = Number.parseInt(value, 10);
    if (!Number.isNaN(parsed)) sum += parsed;
  }
  return sum;
}

/** Reads the integer multiplier `m` from the query string; defaults to 1. @internal */
function multiplierOf(query: URLSearchParams): number {
  const parsed = Number.parseInt(query.get("m") ?? "", 10);
  return Number.isNaN(parsed) ? 1 : parsed;
}

/** Reverses `value[lo..hi]` in place. @internal */
function reverseRange(value: unknown[], lo: number, hi: number): void {
  while (lo < hi) {
    const swap = value[lo];
    value[lo] = value[hi];
    value[hi] = swap;
    lo += 1;
    hi -= 1;
  }
}

/**
 * Reorders every array of a parsed JSON document in place: reverse, then
 * rotate right by k. A rotation right by k of a reversed array is the two
 * segments `[0, k)` and `[k, n)` each reversed in place, so nothing is
 * copied and only objects/arrays are visited. Objects come from JSON.parse,
 * so `for...in` walks exactly their own enumerable keys without allocating a
 * key array.
 * @internal
 */
function reorderArrays(value: unknown, k: number): void {
  if (value === null || typeof value !== "object") return;
  if (Array.isArray(value)) {
    const length = value.length;
    for (let index = 0; index < length; index += 1) {
      const element = value[index];
      if (element !== null && typeof element === "object") reorderArrays(element, k);
    }
    if (length < 2) return;
    const shift = k % length;
    reverseRange(value, 0, shift - 1);
    reverseRange(value, shift, length - 1);
    return;
  }
  const record = value as Record<string, unknown>;
  for (const key in record) {
    const element = record[key];
    if (element !== null && typeof element === "object") reorderArrays(element, k);
  }
}

// ── baseline / /baseline11 ────────────────────────────────────────────────

const baselineGet: RouteHandler = (request: Request) =>
  new Response(String(sumQuery(queryOf(request))), { headers: TEXT_HEADERS });

const baselinePost: RouteHandler = async (request: Request) => {
  const sum = sumQuery(queryOf(request));
  const body = Number.parseInt((await request.text()).trim(), 10);
  return new Response(String(Number.isNaN(body) ? sum : sum + body), { headers: TEXT_HEADERS });
};

// ── async / /delay/{ms} ───────────────────────────────────────────────────

const delayGet: RouteHandler = async (request: Request) => {
  const ms = Number.parseInt(pathParam(request, "ms"), 10) || 0;
  if (ms > 0) await Bun.sleep(ms);
  return new Response(String(ms), { headers: TEXT_HEADERS });
};

// ── json / /json/{count}?m= ───────────────────────────────────────────────

const jsonCountGet: RouteHandler = (request: Request) => {
  let count = Number.parseInt(pathParam(request, "count"), 10);
  if (!(count > 0)) count = 0;
  if (count > dataset.length) count = dataset.length;
  const multiplier = multiplierOf(queryOf(request));
  const items = new Array<Record<string, unknown>>(count);
  for (let index = 0; index < count; index += 1) {
    const item = dataset[index]!;
    items[index] = {
      id: item.id,
      name: item.name,
      category: item.category,
      price: item.price,
      quantity: item.quantity,
      active: item.active,
      tags: item.tags,
      rating: item.rating,
      total: item.price * item.quantity * multiplier,
    };
  }
  // Compression is the framework's own: jsonResponse negotiates gzip.
  return jsonResponse(request, { items, count });
};

// ── json / POST /json?k= ─────────────────────────────────────────────────

const jsonPost: RouteHandler = async (request: Request) => {
  const k = Number.parseInt(queryOf(request).get("k") ?? "0", 10);
  if (!Number.isInteger(k) || k < 0) {
    return new Response("invalid k", { status: 400, headers: TEXT_HEADERS });
  }
  let document: unknown;
  try {
    document = await request.json();
  } catch {
    return new Response("invalid json", { status: 400, headers: TEXT_HEADERS });
  }
  if (document === null || typeof document !== "object") {
    return new Response("invalid json", { status: 400, headers: TEXT_HEADERS });
  }
  reorderArrays(document, k);
  return jsonResponse(request, document);
};

// ── 8gbit / /echo ─────────────────────────────────────────────────────────

const echoPost: RouteHandler = (request: Request) => {
  // The request body stream is the response body: Bun reads and writes it
  // in place instead of copying the payload into a buffer first, and chunked
  // and Content-Length requests both work because the stream is already
  // decoded by Bun. Streaming is the standard mode's own recommendation for
  // this profile.
  return new Response(request.body, { headers: OCTET_HEADERS });
};

// ── static-tls / /static/{name} ───────────────────────────────────────────

const MIME_TYPES: Readonly<Record<string, string>> = {
  css: "text/css",
  js: "text/javascript",
  html: "text/html",
  woff2: "font/woff2",
  svg: "image/svg+xml",
  webp: "image/webp",
  json: "application/json",
};

// Pre-compressed twins shipped beside the originals; the original's content
// type is sent with the encoded file. srdproject/http has no static file
// handler (fileSystemRoutes is page routing), so the file is read from the
// mounted directory on every request.
const PRECOMPRESSED: ReadonlyArray<readonly [string, string]> = [
  ["br", ".br"],
  ["gzip", ".gz"],
];

/** Whether `Accept-Encoding` accepts `token` with a quality above zero. @internal */
function acceptsEncoding(header: string, token: string): boolean {
  for (const part of header.split(",")) {
    const [rawName, ...parameters] = part.trim().toLowerCase().split(";");
    if (rawName?.trim() !== token) continue;
    let quality = 1;
    for (const parameter of parameters) {
      const trimmed = parameter.trim();
      if (trimmed.startsWith("q=")) {
        const parsed = Number(trimmed.slice(2));
        quality = Number.isFinite(parsed) ? parsed : 0;
      }
    }
    return quality > 0;
  }
  return false;
}

const staticGet: RouteHandler = async (request: Request) => {
  const name = pathParam(request, "name");
  // Only regular single-segment file names inside /data/static.
  if (!/^[A-Za-z0-9._-]+$/.test(name) || name.includes("..")) {
    return new Response("Not Found", { status: 404, headers: TEXT_HEADERS });
  }
  const base = `${STATIC_ROOT}/${name}`;
  const file = Bun.file(base);
  if (!(await file.exists())) {
    return new Response("Not Found", { status: 404, headers: TEXT_HEADERS });
  }
  const dot = name.lastIndexOf(".");
  const contentType = (dot > 0 ? MIME_TYPES[name.slice(dot + 1)] : undefined) ?? "application/octet-stream";
  const acceptEncoding = request.headers.get("accept-encoding") ?? "";
  for (const [token, suffix] of PRECOMPRESSED) {
    if (!acceptsEncoding(acceptEncoding, token)) continue;
    const compressed = Bun.file(base + suffix);
    if (await compressed.exists()) {
      return new Response(compressed, {
        headers: { "content-type": contentType, "content-encoding": token },
      });
    }
  }
  return new Response(file, { headers: { "content-type": contentType } });
};

// ── compliance / /spec ────────────────────────────────────────────────────

const specGet: RouteHandler = () => new Response(SPEC_BODY, { headers: TEXT_HEADERS });

// Returning the GET body lets Bun send its length and drop the body for HEAD.
const specHead: RouteHandler = () => new Response(SPEC_BODY, { headers: TEXT_HEADERS });

const specOptions: RouteHandler = async (request: Request) => {
  await request.arrayBuffer();
  return new Response(null, { headers: { allow: "GET, HEAD, POST, OPTIONS" } });
};

const specPost: RouteHandler = async (request: Request) => {
  const body = await request.arrayBuffer();
  return new Response(body, { headers: OCTET_HEADERS });
};

/** Echoes every request header received as a `Name: Value` line. @internal */
function specHeadersResponse(request: Request): Response {
  let lines = "";
  request.headers.forEach((value, name) => {
    lines += `${name}: ${value}\n`;
  });
  return new Response(lines, { headers: TEXT_HEADERS });
}

const specHeadersGet: RouteHandler = (request: Request) => specHeadersResponse(request);

const specHeadersPost: RouteHandler = async (request: Request) => {
  await request.arrayBuffer();
  return specHeadersResponse(request);
};

/**
 * Route table for the HttpArena HTTP/1.1 family, shared by the plain and the
 * TLS listeners.
 *
 * @public
 */
export const routes: Readonly<Record<string, RouteValue>> = {
  "/baseline11": { GET: baselineGet, POST: baselinePost },
  "/delay/:ms": delayGet,
  "/json": { POST: jsonPost },
  "/json/:count": jsonCountGet,
  "/echo": { POST: echoPost },
  "/static/:name": staticGet,
  "/spec": { GET: specGet, HEAD: specHead, OPTIONS: specOptions, POST: specPost },
  "/spec/headers": { GET: specHeadersGet, POST: specHeadersPost },
};

// ── server ─────────────────────────────────────────────────────────────────

const SERVE_OPTIONS = {
  hostname: "0.0.0.0",
  reusePort: true,
  idleTimeout: 120,
};

/** CPUs the container may use: cpuset via availableParallelism(), quota via cgroup v2. @internal */
function cpuCount(): number {
  let cpus = Math.max(1, availableParallelism());
  try {
    const [quota, period] = readFileSync("/sys/fs/cgroup/cpu.max", "utf8").trim().split(/\s+/);
    if (quota !== undefined && quota !== "max" && period !== undefined) {
      const limit = Math.floor(Number(quota) / Number(period));
      if (Number.isFinite(limit) && limit >= 1 && limit < cpus) cpus = limit;
    }
  } catch {
    // cgroup v1 or no quota: availableParallelism() is the limit.
  }
  return cpus;
}

/** Starts the plain and (when certificates exist) TLS listeners in this worker. @internal */
async function startServers(): Promise<void> {
  const state = await createHttpState({
    logger: createLogger({ level: "error", sink: () => {} }),
  })
    .use(defineRoutes(routes))
    .freeze();

  serve(state, { ...SERVE_OPTIONS, port: 8080 });

  const certificate = Bun.file(CERT_PATH);
  const privateKey = Bun.file(KEY_PATH);
  if (await certificate.exists() && await privateKey.exists()) {
    try {
      serve(state, {
        ...SERVE_OPTIONS,
        port: 8081,
        tls: { cert: await certificate.text(), key: await privateKey.text() },
      });
    } catch (error) {
      console.error("TLS listener not started:", error);
    }
  }
}

if (cluster.isPrimary) {
  cluster.setupPrimary({ exec: import.meta.path });
  const workers = cpuCount();
  for (let index = 0; index < workers; index += 1) cluster.fork();
  cluster.on("exit", (_worker, code, signal) => {
    if (code !== 0 && signal === null) {
      console.error(`worker exited code=${code}`);
      process.exit(1);
    }
  });
} else {
  await startServers();
}
