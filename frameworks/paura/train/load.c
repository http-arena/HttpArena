// Closed or paced HTTP/1.1 load over many connections, with epoll. gcc -O2 -pthread load.c -lssl -lcrypto -o load
// load PORT PATH -t threads -c connections -d seconds -r requests per connection (0 for no end)
//      -i interval in ms: one request per connection every interval, spread evenly (0 for closed loop)
//      -a addresses from 127.0.0.1   -s 1 for TLS   -b bytes of a random body to POST, which must come back
// Prints: requests, connections, errors, mean us, p50 us, p99 us, seconds. Latency counts from when a request was due.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#include <openssl/ssl.h>
#include <openssl/rand.h>
static int port, nt = 4, nc = 64, per = 0, addrs = 1; static double secs = 2, every = 0; static char *req; static int reqn, body, tls, headn; static SSL_CTX *ctx;
static volatile int go, stop; static int up;
typedef struct { int fd, left, id, got; int64_t t; char wait; SSL *ssl; } C;
typedef struct { pthread_t th; int n, first; uint64_t reqs, conns, errs, sum; uint32_t *hist; } T;
enum { BINS = 200000, STEP = 5000 };  // 5 us each, up to 1 s
static void mark(void) { char *m = getenv("MARK"); if (m && system(m)) exit(4); }
static int64_t now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000ll + t.tv_nsec; }
static int open_conn(T *t, int ep, C *c) {
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(port)}; a.sin_addr.s_addr = htonl(0x7f000001 + c->id % addrs);
  int one = 1; c->fd = socket(AF_INET, SOCK_STREAM, 0); setsockopt(c->fd, IPPROTO_TCP, TCP_NODELAY, &one, 4);
  if (connect(c->fd, (void *)&a, sizeof a)) { t->errs++; close(c->fd); c->fd = -1; return 0; }
  if (tls) { c->ssl = SSL_new(ctx); SSL_set_fd(c->ssl, c->fd); if (SSL_connect(c->ssl) != 1) { t->errs++; exit(5); } fcntl(c->fd, F_SETFL, O_NONBLOCK); }
  struct epoll_event e = {.events = EPOLLIN, .data.ptr = c}; epoll_ctl(ep, EPOLL_CTL_ADD, c->fd, &e); c->left = per; c->wait = 0; t->conns++; return 1; }
static void fire(T *t, C *c) { c->wait = 1; c->got = 0; if (tls) { if (SSL_write(c->ssl, req, reqn) != reqn) t->errs++; } else if (send(c->fd, req, reqn, MSG_NOSIGNAL) != reqn) t->errs++; }
static void *work(void *p) {
  T *t = p; int ep = epoll_create1(0), at = 0, tries = 0; C *c = calloc(t->n, sizeof *c); static __thread char buf[65536]; struct epoll_event ev[256];
  for (int i = 0; i < t->n; i++) { c[i].id = t->first + i; while (!open_conn(t, ep, &c[i]) && tries++ < 1000) usleep(1000); if (c[i].fd < 0) exit(3); }
  __sync_fetch_and_add(&up, 1); while (!go) usleep(200);
  int64_t t0 = now(), iv = every * 1e6, gap = iv ? iv / t->n : 0, due = t0 + (int64_t)(gap * ((double)t->first / nc)); uint64_t k = 0; t->conns = per ? t->conns : 0;
  if (!iv) for (int i = 0; i < t->n; i++) { c[i].t = now(); fire(t, &c[i]); }
  while (!stop) {
    struct timespec w = {0, 50000000}; int64_t n0 = now();
    if (iv) { while (due <= n0) { C *x = &c[at]; if (x->fd >= 0) { if (x->wait) t->errs++; else { x->t = due; fire(t, x); } } at = (at + 1) % t->n; due = t0 + ++k * gap; } int64_t l = due - n0; if (l < w.tv_nsec) w.tv_nsec = l > 0 ? l : 0; }
    int n = epoll_pwait2(ep, ev, 256, &w, 0);
    for (int i = 0; i < n; i++) { C *x = ev[i].data.ptr; ssize_t r; again: r = tls ? SSL_read(x->ssl, buf, sizeof buf) : recv(x->fd, buf, sizeof buf, 0);
      if (tls && r <= 0 && SSL_get_error(x->ssl, r) == SSL_ERROR_WANT_READ) continue;  // a session ticket
      if (r <= 0) { t->errs++; close(x->fd); open_conn(t, ep, x); if (!iv && x->fd >= 0) { x->t = now(); fire(t, x); } continue; }
      if (body) {  // the head, then the bytes that were sent
        if (!x->got) { char *h = memmem(buf, r, "\r\n\r\n", 4); if (!h || memcmp(buf, "HTTP/1.1 200 OK", 15)) { t->errs++; continue; } int n = h + 4 - buf; if (memcmp(buf + n, req + headn, r - n)) t->errs++; x->got = r - n; }
        else { if (x->got + r > body || memcmp(buf, req + headn + x->got, r)) t->errs++; x->got += r; }
        if (x->got < body) { if (tls && SSL_pending(x->ssl)) goto again; continue; } }
      else if (r < 15 || memcmp(buf, "HTTP/1.1 200 OK", 15)) t->errs++;
      int64_t e = now(), d = e - x->t; t->sum += d; uint64_t b = d / STEP; t->hist[b < BINS ? b : BINS - 1]++; t->reqs++; x->wait = 0;
      if (per && --x->left == 0) { close(x->fd); if (!open_conn(t, ep, x)) continue; }
      if (!iv) { x->t = per && x->left == per ? e : now(); fire(t, x); } } }
  return 0; }
int main(int n, char **v) {
  for (int i = 3; i + 1 < n; i += 2) { double x = atof(v[i + 1]); switch (v[i][1]) { case 't': nt = x; break; case 'c': nc = x; break; case 'd': secs = x; break; case 'r': per = x; break; case 'i': every = x; break; case 'a': addrs = x; break; case 's': tls = x; break; case 'b': body = x; } }
  port = atoi(v[1]); req = malloc(body + 1024);
  if (body) { reqn = headn = sprintf(req, "POST %s HTTP/1.1\r\nHost: localhost:8080\r\nContent-Type: application/octet-stream\r\nContent-Length: %d\r\n\r\n", v[2], body); RAND_bytes((void *)(req + headn), body); reqn += body; }
  else reqn = sprintf(req, "GET %s HTTP/1.1\r\nHost: localhost:8080\r\n\r\n", v[2]);
  if (tls) { ctx = SSL_CTX_new(TLS_client_method()); SSL_CTX_set_mode(ctx, SSL_MODE_AUTO_RETRY); }
  T *t = calloc(nt, sizeof *t); int f = 0;
  for (int i = 0; i < nt; i++) { t[i].n = nc / nt + (i < nc % nt); t[i].first = f; f += t[i].n; t[i].hist = calloc(BINS, 4); pthread_create(&t[i].th, 0, work, &t[i]); }
  while (up < nt) usleep(1000);
  usleep(every ? 300000 : 0); mark(); int64_t a = now(); go = 1; usleep(secs * 1e6); mark(); double s = (now() - a) / 1e9; stop = 1;
  uint64_t r = 0, co = 0, e = 0, su = 0, seen = 0, p50 = 0, p99 = 0; for (int i = 0; i < nt; i++) { pthread_join(t[i].th, 0); r += t[i].reqs; co += t[i].conns; e += t[i].errs; su += t[i].sum; }
  for (int b = 0; b < BINS; b++) { for (int i = 0; i < nt; i++) seen += t[i].hist[b]; if (!p50 && seen * 2 >= r) p50 = b + 1; if (!p99 && seen * 100 >= r * 99) { p99 = b + 1; break; } }
  printf("%lu %lu %lu %.1f %lu %lu %.3f\n", r, co, e, r ? su / 1e3 / r : 0, p50 * STEP / 1000, p99 * STEP / 1000, s); }
