#define _GNU_SOURCE
#include "hb_uring.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/io_uring.h>
#include <linux/tcp.h>
#include <netinet/in.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* Linux 6.10-6.18 ABI constants absent from Ubuntu 24.04 linux-libc-dev 6.8 headers. */
#ifndef IORING_ENTER_NO_IOWAIT
#define IORING_ENTER_NO_IOWAIT  (1U << 7)
#endif
#ifndef IOU_PBUF_RING_INC
#define IOU_PBUF_RING_INC       (1U << 1)
#endif
#ifndef IORING_RECVSEND_BUNDLE
#define IORING_RECVSEND_BUNDLE  (1U << 4)
#endif
#ifndef IORING_SEND_VECTORIZED
#define IORING_SEND_VECTORIZED  (1U << 5)
#endif
#ifndef IORING_ACCEPT_DONTWAIT
#define IORING_ACCEPT_DONTWAIT  (1U << 1)
#endif
#ifndef IORING_REGISTER_NAPI
#define IORING_REGISTER_NAPI    27U
#endif
#ifndef IORING_UNREGISTER_NAPI
#define IORING_UNREGISTER_NAPI  28U
#endif

struct hb_io_uring_napi {
    uint32_t busy_poll_to;
    uint8_t  prefer_busy_poll;
    uint8_t  pad[3];
    uint64_t resv;
};

#define HB_PBUF_SLACK             64U

#if defined(__x86_64__) || defined(__i386__)
#define hb_cpu_relax() __asm__ volatile("pause" ::: "memory")
#elif defined(__aarch64__)
#define hb_cpu_relax() __asm__ volatile("yield" ::: "memory")
#else
#define hb_cpu_relax() ((void)0)
#endif

#define HB_DEFAULT_RING_ENTRIES   1024U
#define HB_DEFAULT_MAX_CONNS      4096U
#define HB_DEFAULT_PBUF_ENTRIES   2048U
#define HB_DEFAULT_PBUF_BUF_SIZE  4096U
#define HB_DEFAULT_SQ_IDLE_MS     2000U
#define HB_DEFAULT_BACKLOG        4096
#define HB_MAX_RING_ENTRIES       32768U
#define HB_MAX_PBUF_ENTRIES       32768U
#define HB_SQPOLL_SPIN_ITERS      1024U

struct hb_slot_iov {
    struct msghdr msg;
    struct iovec  iov[2];
};

struct hb_ring {
    /* Cache line 0: hot submission queue state */
    _Alignas(64) uint8_t *sq_ring_ptr;
    struct io_uring_sqe  *sqes;
    _Atomic uint32_t     *sq_head;
    _Atomic uint32_t     *sq_tail;
    _Atomic uint32_t     *sq_flags;
    _Atomic uint32_t     *sq_dropped;
    uint32_t             *sq_array;
    uint32_t              sq_mask;
    uint32_t              sq_entries;
    uint32_t              sq_head_cached;
    uint32_t              sq_tail_cached;
    uint32_t              enter_flags_base;
    int32_t               enter_fd;

    /* Cache line 1: hot completion queue state */
    _Alignas(64) uint8_t *cq_ring_ptr;
    struct io_uring_cqe  *cqes;
    _Atomic uint32_t     *cq_head;
    _Atomic uint32_t     *cq_tail;
    _Atomic uint32_t     *cq_overflow;
    uint32_t              cq_mask;
    uint32_t              cq_entries;
    uint32_t              cq_head_cached;
    uint32_t              cq_tail_cached;

    /* Cache line 2: hot provided buffer ring state */
    _Alignas(64) struct io_uring_buf_ring *pbuf_ring;
    uint8_t              *pbuf_data;
    size_t                pbuf_ring_bytes;
    size_t                pbuf_data_bytes;
    uint32_t              pbuf_entries;
    uint32_t              pbuf_mask;
    uint32_t              pbuf_buf_size;
    uint32_t              pbuf_stride;
    uint16_t              pbuf_tail_local;
    uint16_t              pbuf_pending;

    /* Cache line 3: config, flags & live connection tracking */
    _Alignas(64) uint32_t active_flags;
    uint32_t              max_conns;
    uint32_t              active_conns;
    int32_t               ring_fd;
    int32_t               registered_ring_idx;
    int32_t               listener_fd;
    int32_t               listener_slot; /* max_conns if fixed, else -1 */
    uint8_t               no_sqarray;
    uint8_t               single_mmap;
    uint8_t               fixed_files;
    uint8_t               pbuf_registered;
    size_t                sq_ring_sz;
    size_t                cq_ring_sz;
    size_t                sqes_sz;

    /* Cold/slow-path arrays (allocated once at ring_create) */
    int32_t              *slot_to_fd;
    uint8_t              *slot_live;
    uint32_t             *free_stack;
    uint32_t              free_top;

    /* ENOBUFS recv re-arm queue (O(1) bounded FIFO, deduped via bitmap) */
    uint32_t             *rearm_q;
    uint8_t              *rearm_queued;
    uint32_t              rearm_head;
    uint32_t              rearm_tail;
    uint32_t              rearm_count;

    /* Per-slot msghdr+iovec[2] and timespec storage so async ops never dangle */
    struct hb_slot_iov      *slot_iov;
    struct __kernel_timespec *slot_ts;

    /* Deferred SQE queue: guarantees zero drops even on extreme -EBUSY */
    struct io_uring_sqe  *deferred_sqes;
    uint32_t              deferred_head;
    uint32_t              deferred_count;
    uint32_t              deferred_cap;
};

static volatile sig_atomic_t g_hb_stop_flag = 0;

static void hb_handle_stop_sig(int sig) {
    (void)sig;
    g_hb_stop_flag = 1;
}

static inline int sys_io_uring_setup(unsigned entries, struct io_uring_params *p) {
    return (int)syscall(__NR_io_uring_setup, entries, p);
}

static inline int sys_io_uring_enter(int fd, unsigned to_submit, unsigned min_complete,
                                     unsigned flags, const void *arg, size_t argsz) {
    return (int)syscall(__NR_io_uring_enter, fd, to_submit, min_complete, flags, arg, argsz);
}

static inline int sys_io_uring_register(int fd, unsigned opcode, void *arg, unsigned nr_args) {
    return (int)syscall(__NR_io_uring_register, fd, opcode, arg, nr_args);
}

static uint32_t next_pow2_u32(uint32_t v, uint32_t min_v, uint32_t max_v) {
    if (v < min_v) {
        return min_v;
    }
    if (v > max_v) {
        return max_v;
    }
    v--;
    v |= v >> 1;
    v |= v >> 2;
    v |= v >> 4;
    v |= v >> 8;
    v |= v >> 16;
    v++;
    if (v == 0 || v > max_v) {
        return max_v;
    }
    return v;
}

static inline uint32_t hb_sq_unflushed(const hb_ring_t *r) {
    uint32_t ktail = atomic_load_explicit(r->sq_tail, memory_order_relaxed);
    return r->sq_tail_cached - ktail;
}

static inline void hb_sq_publish(hb_ring_t *r) {
    uint32_t ktail = atomic_load_explicit(r->sq_tail, memory_order_relaxed);
    if (r->sq_tail_cached != ktail) {
        atomic_store_explicit(r->sq_tail, r->sq_tail_cached, memory_order_release);
    }
}

static int32_t hb_deferred_push(hb_ring_t *r, const struct io_uring_sqe *sqe) {
    if (r->deferred_count == r->deferred_cap) {
        uint32_t new_cap = r->deferred_cap ? r->deferred_cap * 2U : 64U;
        if (new_cap < r->deferred_cap) {
            return -ENOMEM;
        }
        struct io_uring_sqe *nb = (struct io_uring_sqe *)malloc(
            (size_t)new_cap * sizeof(struct io_uring_sqe));
        if (!nb) {
            return -ENOMEM;
        }
        for (uint32_t i = 0; i < r->deferred_count; i++) {
            nb[i] = r->deferred_sqes[(r->deferred_head + i) % r->deferred_cap];
        }
        free(r->deferred_sqes);
        r->deferred_sqes = nb;
        r->deferred_head = 0;
        r->deferred_cap = new_cap;
    }
    uint32_t pos = (r->deferred_head + r->deferred_count) % r->deferred_cap;
    r->deferred_sqes[pos] = *sqe;
    r->deferred_count++;
    return 0;
}

/* Flush published SQEs via io_uring_enter (min_complete = 0). */
static int32_t hb_sq_flush_kernel(hb_ring_t *r) {
    hb_sq_publish(r);
    unsigned flags = r->enter_flags_base;
    int sqpoll = (r->active_flags & HB_FLAG_SQPOLL) != 0;

    if (sqpoll) {
        uint32_t sf = atomic_load_explicit(r->sq_flags, memory_order_acquire);
        if (sf & IORING_SQ_NEED_WAKEUP) {
            flags |= IORING_ENTER_SQ_WAKEUP;
        } else {
            return 0;
        }
    }

    uint32_t khead = atomic_load_explicit(r->sq_head, memory_order_acquire);
    uint32_t to_submit = r->sq_tail_cached - khead;
    if (to_submit == 0 && !(flags & IORING_ENTER_SQ_WAKEUP)) {
        return 0;
    }

    for (;;) {
        int ret = sys_io_uring_enter(r->enter_fd, to_submit, 0, flags, NULL, 0);
        if (ret >= 0) {
            return ret;
        }
        int err = errno;
        if (err == EINTR) {
            continue;
        }
        return -err;
    }
}

/* Attempt to reserve one SQE slot; flushes and retries when full. */
static struct io_uring_sqe *hb_get_sqe(hb_ring_t *r, int32_t *out_err) {
    if (r->sq_tail_cached - r->sq_head_cached >= r->sq_entries) {
        r->sq_head_cached = atomic_load_explicit(r->sq_head, memory_order_acquire);
    }

    if (r->sq_tail_cached - r->sq_head_cached >= r->sq_entries) {
        int32_t fret = hb_sq_flush_kernel(r);
        r->sq_head_cached = atomic_load_explicit(r->sq_head, memory_order_acquire);

        if (r->sq_tail_cached - r->sq_head_cached >= r->sq_entries) {
            if (r->active_flags & HB_FLAG_SQPOLL) {
                for (uint32_t i = 0; i < HB_SQPOLL_SPIN_ITERS; i++) {
                    hb_cpu_relax();
                    r->sq_head_cached = atomic_load_explicit(r->sq_head, memory_order_acquire);
                    if (r->sq_tail_cached - r->sq_head_cached < r->sq_entries) {
                        break;
                    }
                }
                if (r->sq_tail_cached - r->sq_head_cached >= r->sq_entries) {
                    uint32_t sf = atomic_load_explicit(r->sq_flags, memory_order_acquire);
                    unsigned flags = r->enter_flags_base | IORING_ENTER_SQ_WAIT;
                    if (sf & IORING_SQ_NEED_WAKEUP) {
                        flags |= IORING_ENTER_SQ_WAKEUP;
                    }
                    int ret;
                    do {
                        ret = sys_io_uring_enter(r->enter_fd, 0, 0, flags, NULL, 0);
                    } while (ret < 0 && errno == EINTR);
                    r->sq_head_cached = atomic_load_explicit(r->sq_head, memory_order_acquire);
                }
            } else if (fret == -EBUSY || fret == -EAGAIN) {
                if (out_err) {
                    *out_err = fret;
                }
                return NULL;
            }
        }

        if (r->sq_tail_cached - r->sq_head_cached >= r->sq_entries) {
            if (out_err) {
                *out_err = (fret < 0) ? fret : -EBUSY;
            }
            return NULL;
        }
    }

    uint32_t idx = r->sq_tail_cached & r->sq_mask;
    if (!r->no_sqarray) {
        r->sq_array[idx] = idx;
    }
    r->sq_tail_cached++;
    if (out_err) {
        *out_err = 0;
    }
    return &r->sqes[idx];
}

/* Flush any deferred SQEs once SQ space is available (called before submit_wait). */
static void hb_deferred_flush(hb_ring_t *r) {
    while (r->deferred_count > 0) {
        int32_t err = 0;
        struct io_uring_sqe *sqe = hb_get_sqe(r, &err);
        if (!sqe) {
            break;
        }
        *sqe = r->deferred_sqes[r->deferred_head];
        r->deferred_head = (r->deferred_head + 1U) % r->deferred_cap;
        r->deferred_count--;
    }
}

/* Commit one prepared SQE; if deferred queue is non-empty, preserve strict FIFO ordering. */
static inline int32_t hb_submit_sqe_val(hb_ring_t *r, const struct io_uring_sqe *src) {
    if (__builtin_expect(r->deferred_count > 0, 0)) {
        hb_deferred_flush(r);
        if (r->deferred_count > 0) {
            return hb_deferred_push(r, src);
        }
    }
    int32_t err = 0;
    struct io_uring_sqe *dst = hb_get_sqe(r, &err);
    if (__builtin_expect(!dst, 0)) {
        return hb_deferred_push(r, src);
    }
    *dst = *src;
    return 0;
}

hb_ring_t *hb_ring_create(const hb_ring_cfg_t *cfg, int32_t *out_err) {
    hb_ring_cfg_t c;
    if (cfg) {
        c = *cfg;
    } else {
        memset(&c, 0, sizeof(c));
    }

    uint32_t req_flags = c.flags;
    uint32_t sq_entries = next_pow2_u32(
        c.ring_entries ? c.ring_entries : HB_DEFAULT_RING_ENTRIES, 2U, HB_MAX_RING_ENTRIES);
    uint32_t want_cq = c.cq_entries ? c.cq_entries : (sq_entries * 4U);
    if (want_cq < sq_entries) {
        want_cq = sq_entries;
    }
    uint32_t cq_entries = next_pow2_u32(want_cq, sq_entries, HB_MAX_RING_ENTRIES * 2U);
    uint32_t max_conns = c.max_conns ? c.max_conns : HB_DEFAULT_MAX_CONNS;
    uint32_t pbuf_entries = next_pow2_u32(
        c.pbuf_entries ? c.pbuf_entries : HB_DEFAULT_PBUF_ENTRIES, 2U, HB_MAX_PBUF_ENTRIES);
    uint32_t pbuf_buf_size = c.pbuf_buf_size ? c.pbuf_buf_size : HB_DEFAULT_PBUF_BUF_SIZE;
    uint32_t sq_idle = c.sq_thread_idle ? c.sq_thread_idle : HB_DEFAULT_SQ_IDLE_MS;

    hb_ring_t *r = (hb_ring_t *)calloc(1, sizeof(hb_ring_t));
    if (!r) {
        if (out_err) {
            *out_err = -ENOMEM;
        }
        return NULL;
    }
    r->ring_fd = -1;
    r->registered_ring_idx = -1;
    r->listener_fd = -1;
    r->listener_slot = -1;
    r->max_conns = max_conns;
    r->pbuf_entries = pbuf_entries;
    r->pbuf_mask = pbuf_entries - 1U;
    r->pbuf_buf_size = pbuf_buf_size;
    r->pbuf_stride = (pbuf_buf_size + HB_PBUF_SLACK + 63U) & ~63U;

    uint32_t active = req_flags;
    struct io_uring_params params;
    int fd = -1;
    int saved_err = 0;

    for (int attempt = 0; attempt < 4; attempt++) {
        memset(&params, 0, sizeof(params));
        params.flags = IORING_SETUP_CQSIZE | IORING_SETUP_CLAMP;
        params.cq_entries = cq_entries;

        if (active & HB_FLAG_SUBMIT_ALL) {
            params.flags |= IORING_SETUP_SUBMIT_ALL;
        }
        if (active & HB_FLAG_NO_SQARRAY) {
            params.flags |= IORING_SETUP_NO_SQARRAY;
        }
        if (active & HB_FLAG_SQPOLL) {
            params.flags |= IORING_SETUP_SQPOLL;
            params.sq_thread_idle = sq_idle;
            if (c.sq_thread_cpu >= 0) {
                params.flags |= IORING_SETUP_SQ_AFF;
                params.sq_thread_cpu = (uint32_t)c.sq_thread_cpu;
            }
            /* DEFER_TASKRUN / COOP_TASKRUN are incompatible with SQPOLL. */
            active &= ~HB_FLAG_DEFER_TASKRUN;
        } else if (active & HB_FLAG_DEFER_TASKRUN) {
            params.flags |= IORING_SETUP_SINGLE_ISSUER |
                            IORING_SETUP_COOP_TASKRUN |
                            IORING_SETUP_DEFER_TASKRUN;
        }

        fd = sys_io_uring_setup(sq_entries, &params);
        if (fd >= 0) {
            break;
        }
        saved_err = errno;
        if (saved_err == EINVAL && (active & HB_FLAG_NO_SQARRAY)) {
            active &= ~HB_FLAG_NO_SQARRAY;
            continue;
        }
        if (saved_err == EINVAL && (active & HB_FLAG_SUBMIT_ALL)) {
            active &= ~HB_FLAG_SUBMIT_ALL;
            continue;
        }
        if ((saved_err == EINVAL || saved_err == EPERM) && (active & HB_FLAG_DEFER_TASKRUN)) {
            active &= ~HB_FLAG_DEFER_TASKRUN;
            continue;
        }
        break;
    }

    if (fd < 0) {
        if (out_err) {
            *out_err = -saved_err;
        }
        free(r);
        return NULL;
    }

    r->ring_fd = fd;
    r->enter_fd = fd;
    r->active_flags = active;
    r->no_sqarray = (params.flags & IORING_SETUP_NO_SQARRAY) ? 1U : 0U;
    r->single_mmap = (params.features & IORING_FEAT_SINGLE_MMAP) ? 1U : 0U;

    size_t sq_sz = (size_t)params.sq_off.array +
                   (r->no_sqarray ? 0U : (size_t)params.sq_entries * sizeof(uint32_t));
    size_t cq_sz = (size_t)params.cq_off.cqes +
                   (size_t)params.cq_entries * sizeof(struct io_uring_cqe);
    if (r->single_mmap) {
        if (cq_sz > sq_sz) {
            sq_sz = cq_sz;
        }
        cq_sz = sq_sz;
    }
    size_t sqes_sz = (size_t)params.sq_entries * sizeof(struct io_uring_sqe);

    r->sq_ring_sz = sq_sz;
    r->cq_ring_sz = cq_sz;
    r->sqes_sz = sqes_sz;

    void *sq_ptr = mmap(NULL, sq_sz, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE,
                        fd, IORING_OFF_SQ_RING);
    if (sq_ptr == MAP_FAILED) {
        saved_err = errno;
        goto fail;
    }
    r->sq_ring_ptr = (uint8_t *)sq_ptr;

    if (r->single_mmap) {
        r->cq_ring_ptr = r->sq_ring_ptr;
    } else {
        void *cq_ptr = mmap(NULL, cq_sz, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE,
                            fd, IORING_OFF_CQ_RING);
        if (cq_ptr == MAP_FAILED) {
            saved_err = errno;
            goto fail;
        }
        r->cq_ring_ptr = (uint8_t *)cq_ptr;
    }

    void *sqes_ptr = mmap(NULL, sqes_sz, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_POPULATE,
                          fd, IORING_OFF_SQES);
    if (sqes_ptr == MAP_FAILED) {
        saved_err = errno;
        goto fail;
    }
    r->sqes = (struct io_uring_sqe *)sqes_ptr;

    r->sq_head = (_Atomic uint32_t *)(r->sq_ring_ptr + params.sq_off.head);
    r->sq_tail = (_Atomic uint32_t *)(r->sq_ring_ptr + params.sq_off.tail);
    r->sq_flags = (_Atomic uint32_t *)(r->sq_ring_ptr + params.sq_off.flags);
    r->sq_dropped = (_Atomic uint32_t *)(r->sq_ring_ptr + params.sq_off.dropped);
    r->sq_array = r->no_sqarray ? NULL : (uint32_t *)(r->sq_ring_ptr + params.sq_off.array);
    r->sq_mask = *(uint32_t *)(r->sq_ring_ptr + params.sq_off.ring_mask);
    r->sq_entries = *(uint32_t *)(r->sq_ring_ptr + params.sq_off.ring_entries);
    r->sq_head_cached = atomic_load_explicit(r->sq_head, memory_order_relaxed);
    r->sq_tail_cached = atomic_load_explicit(r->sq_tail, memory_order_relaxed);

    r->cq_head = (_Atomic uint32_t *)(r->cq_ring_ptr + params.cq_off.head);
    r->cq_tail = (_Atomic uint32_t *)(r->cq_ring_ptr + params.cq_off.tail);
    r->cq_overflow = (_Atomic uint32_t *)(r->cq_ring_ptr + params.cq_off.overflow);
    r->cqes = (struct io_uring_cqe *)(r->cq_ring_ptr + params.cq_off.cqes);
    r->cq_mask = *(uint32_t *)(r->cq_ring_ptr + params.cq_off.ring_mask);
    r->cq_entries = *(uint32_t *)(r->cq_ring_ptr + params.cq_off.ring_entries);
    r->cq_head_cached = atomic_load_explicit(r->cq_head, memory_order_relaxed);
    r->cq_tail_cached = atomic_load_explicit(r->cq_tail, memory_order_relaxed);

    /* Allocate slow-path slot, re-arm, and per-slot iovec tables. */
    r->slot_to_fd = (int32_t *)malloc((size_t)max_conns * sizeof(int32_t));
    r->slot_live = (uint8_t *)calloc((size_t)max_conns, sizeof(uint8_t));
    r->free_stack = (uint32_t *)malloc((size_t)max_conns * sizeof(uint32_t));
    r->rearm_q = (uint32_t *)malloc((size_t)max_conns * sizeof(uint32_t));
    r->rearm_queued = (uint8_t *)calloc((size_t)max_conns, sizeof(uint8_t));
    r->slot_iov = (struct hb_slot_iov *)calloc((size_t)max_conns, sizeof(struct hb_slot_iov));
    r->slot_ts = (struct __kernel_timespec *)calloc((size_t)max_conns, sizeof(struct __kernel_timespec));
    if (!r->slot_to_fd || !r->slot_live || !r->free_stack ||
        !r->rearm_q || !r->rearm_queued || !r->slot_iov || !r->slot_ts) {
        saved_err = ENOMEM;
        goto fail;
    }
    for (uint32_t i = 0; i < max_conns; i++) {
        r->slot_to_fd[i] = -1;
        /* Push in reverse order so slot 0 pops first (cache-friendly low indices). */
        r->free_stack[i] = (max_conns - 1U) - i;
    }
    r->free_top = max_conns;

    /* Optional: register ring fd to avoid fget/fput on every io_uring_enter. */
    if (r->active_flags & HB_FLAG_REG_RING_FD) {
        struct io_uring_rsrc_update up;
        memset(&up, 0, sizeof(up));
        up.offset = UINT32_MAX;
        up.data = (uint64_t)(uintptr_t)r->ring_fd;
        if (sys_io_uring_register(r->ring_fd, IORING_REGISTER_RING_FDS, &up, 1) == 1) {
            r->registered_ring_idx = (int32_t)up.offset;
            r->enter_fd = r->registered_ring_idx;
            r->enter_flags_base = IORING_ENTER_REGISTERED_RING;
        } else {
            r->active_flags &= ~HB_FLAG_REG_RING_FD;
        }
    }

    /* Optional: register sparse fixed-file table [0..max_conns-1] + listener slot [max_conns]. */
    if (r->active_flags & HB_FLAG_FIXED_FILES) {
        uint32_t total_files = max_conns + 1U;
        unsigned reg_op = IORING_REGISTER_FILES2;
        int reg_fd = r->ring_fd;
        if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
            reg_op |= IORING_REGISTER_USE_REGISTERED_RING;
            reg_fd = r->registered_ring_idx;
        }
        struct io_uring_rsrc_register rr;
        memset(&rr, 0, sizeof(rr));
        rr.nr = total_files;
        rr.flags = IORING_RSRC_REGISTER_SPARSE;
        int ret = sys_io_uring_register(reg_fd, reg_op, &rr, sizeof(rr));
        if (ret < 0) {
            /* Fallback to IORING_REGISTER_FILES with array of -1s. */
            int32_t *init_fds = (int32_t *)malloc((size_t)total_files * sizeof(int32_t));
            if (!init_fds) {
                saved_err = ENOMEM;
                goto fail;
            }
            for (uint32_t i = 0; i < total_files; i++) {
                init_fds[i] = -1;
            }
            unsigned fb_op = IORING_REGISTER_FILES;
            if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
                fb_op |= IORING_REGISTER_USE_REGISTERED_RING;
            }
            ret = sys_io_uring_register(reg_fd, fb_op, init_fds, total_files);
            free(init_fds);
            if (ret < 0) {
                saved_err = errno;
                goto fail;
            }
        }

        /* Reserve [0, max_conns) for kernel auto-allocation on multishot direct accept. */
        struct io_uring_file_index_range range;
        memset(&range, 0, sizeof(range));
        range.off = 0;
        range.len = max_conns;
        unsigned rop = IORING_REGISTER_FILE_ALLOC_RANGE;
        if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
            rop |= IORING_REGISTER_USE_REGISTERED_RING;
        }
        if (sys_io_uring_register(reg_fd, rop, &range, 0) < 0) {
            saved_err = errno;
            goto fail;
        }
        r->fixed_files = 1U;
    }

    /* Allocate and register provided buffer ring (page-aligned mmap). */
    size_t ring_bytes = (size_t)pbuf_entries * sizeof(struct io_uring_buf);
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz == 0) {
        page_sz = 4096U;
    }
    ring_bytes = (ring_bytes + page_sz - 1U) & ~(page_sz - 1U);
    size_t data_bytes = (size_t)pbuf_entries * (size_t)r->pbuf_stride;
    data_bytes = (data_bytes + page_sz - 1U) & ~(page_sz - 1U);

    void *pr = mmap(NULL, ring_bytes, PROT_READ | PROT_WRITE,
                    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (pr == MAP_FAILED) {
        saved_err = errno;
        goto fail;
    }
    r->pbuf_ring = (struct io_uring_buf_ring *)pr;
    r->pbuf_ring_bytes = ring_bytes;

    void *pd = mmap(NULL, data_bytes, PROT_READ | PROT_WRITE,
                    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (pd == MAP_FAILED) {
        saved_err = errno;
        goto fail;
    }
    r->pbuf_data = (uint8_t *)pd;
    r->pbuf_data_bytes = data_bytes;

    struct io_uring_buf_reg reg;
    memset(&reg, 0, sizeof(reg));
    reg.ring_addr = (uint64_t)(uintptr_t)r->pbuf_ring;
    reg.ring_entries = pbuf_entries;
    reg.bgid = HB_BGID;
    reg.flags = (r->active_flags & HB_FLAG_PBUF_INC) ? IOU_PBUF_RING_INC : 0U;

    unsigned pop = IORING_REGISTER_PBUF_RING;
    int reg_fd = r->ring_fd;
    if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
        pop |= IORING_REGISTER_USE_REGISTERED_RING;
        reg_fd = r->registered_ring_idx;
    }
    if (sys_io_uring_register(reg_fd, pop, &reg, 1) < 0) {
        if (errno == EINVAL && (reg.flags & IOU_PBUF_RING_INC)) {
            reg.flags = 0U;
            r->active_flags &= ~HB_FLAG_PBUF_INC;
            if (sys_io_uring_register(reg_fd, pop, &reg, 1) < 0) {
                saved_err = errno;
                goto fail;
            }
        } else {
            saved_err = errno;
            goto fail;
        }
    }
    r->pbuf_registered = 1U;

    for (uint32_t i = 0; i < pbuf_entries; i++) {
        struct io_uring_buf *b = &r->pbuf_ring->bufs[i];
        b->addr = (uint64_t)(uintptr_t)(r->pbuf_data + (size_t)i * (size_t)r->pbuf_stride);
        b->len = pbuf_buf_size;
        b->bid = (uint16_t)i;
        b->resv = 0;
    }
    r->pbuf_tail_local = (uint16_t)pbuf_entries;
    r->pbuf_pending = 0;
    atomic_store_explicit((_Atomic uint16_t *)&r->pbuf_ring->tail, r->pbuf_tail_local,
                          memory_order_release);

    if (out_err) {
        *out_err = 0;
    }
    return r;

fail:
    hb_ring_destroy(r);
    if (out_err) {
        *out_err = -(saved_err ? saved_err : EINVAL);
    }
    return NULL;
}

void hb_ring_destroy(hb_ring_t *r) {
    if (!r) {
        return;
    }
    if (r->ring_fd >= 0 && r->pbuf_registered) {
        struct io_uring_buf_reg reg;
        memset(&reg, 0, sizeof(reg));
        reg.bgid = HB_BGID;
        unsigned op = IORING_UNREGISTER_PBUF_RING;
        int reg_fd = r->ring_fd;
        if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
            op |= IORING_REGISTER_USE_REGISTERED_RING;
            reg_fd = r->registered_ring_idx;
        }
        (void)sys_io_uring_register(reg_fd, op, &reg, 1);
    }
    if (r->ring_fd >= 0 && r->registered_ring_idx >= 0) {
        struct io_uring_rsrc_update up;
        memset(&up, 0, sizeof(up));
        up.offset = (uint32_t)r->registered_ring_idx;
        (void)sys_io_uring_register(r->ring_fd, IORING_UNREGISTER_RING_FDS, &up, 1);
    }
    if (r->pbuf_data && r->pbuf_data != MAP_FAILED) {
        munmap(r->pbuf_data, r->pbuf_data_bytes);
    }
    if (r->pbuf_ring && r->pbuf_ring != MAP_FAILED) {
        munmap(r->pbuf_ring, r->pbuf_ring_bytes);
    }
    if (r->sqes && r->sqes != MAP_FAILED) {
        munmap(r->sqes, r->sqes_sz);
    }
    if (r->cq_ring_ptr && r->cq_ring_ptr != MAP_FAILED && !r->single_mmap) {
        munmap(r->cq_ring_ptr, r->cq_ring_sz);
    }
    if (r->sq_ring_ptr && r->sq_ring_ptr != MAP_FAILED) {
        munmap(r->sq_ring_ptr, r->sq_ring_sz);
    }
    if (r->slot_to_fd && !r->fixed_files) {
        for (uint32_t i = 0; i < r->max_conns; i++) {
            if (r->slot_to_fd[i] >= 0) {
                close(r->slot_to_fd[i]);
            }
        }
    }
    if (r->ring_fd >= 0) {
        close(r->ring_fd);
    }
    free(r->slot_to_fd);
    free(r->slot_live);
    free(r->free_stack);
    free(r->rearm_q);
    free(r->rearm_queued);
    free(r->slot_iov);
    free(r->deferred_sqes);
    free(r);
}

uint32_t hb_ring_active_flags(const hb_ring_t *r) { return r ? r->active_flags : 0U; }
uint32_t hb_ring_sq_entries(const hb_ring_t *r)   { return r ? r->sq_entries : 0U; }
uint32_t hb_ring_cq_entries(const hb_ring_t *r)   { return r ? r->cq_entries : 0U; }
uint32_t hb_ring_max_conns(const hb_ring_t *r)    { return r ? r->max_conns : 0U; }
uint32_t hb_ring_active_conns(const hb_ring_t *r) { return r ? r->active_conns : 0U; }

uint32_t hb_ring_cq_ready(const hb_ring_t *r) {
    if (!r) {
        return 0U;
    }
    uint32_t tail = atomic_load_explicit(r->cq_tail, memory_order_acquire);
    return tail - r->cq_head_cached;
}

uint32_t hb_ring_sq_pending(const hb_ring_t *r) {
    return r ? (hb_sq_unflushed(r) + r->deferred_count) : 0U;
}

uint32_t hb_ring_cq_overflow(const hb_ring_t *r) {
    return r ? atomic_load_explicit(r->cq_overflow, memory_order_acquire) : 0U;
}

uint32_t hb_ring_sq_dropped(const hb_ring_t *r) {
    return r ? atomic_load_explicit(r->sq_dropped, memory_order_acquire) : 0U;
}

uint32_t hb_ring_deferred_sqes(const hb_ring_t *r) {
    return r ? r->deferred_count : 0U;
}

/* --- Provided buffer ring --- */
const uint8_t *hb_pbuf_ptr(const hb_ring_t *r, uint16_t bid) {
    if (!r || bid >= r->pbuf_entries) {
        return NULL;
    }
    return r->pbuf_data + (size_t)bid * (size_t)r->pbuf_stride;
}

uint32_t hb_pbuf_buf_size(const hb_ring_t *r) { return r ? r->pbuf_buf_size : 0U; }
uint32_t hb_pbuf_stride(const hb_ring_t *r)   { return r ? r->pbuf_stride : 0U; }
uint16_t hb_pbuf_count(const hb_ring_t *r)    { return r ? (uint16_t)r->pbuf_entries : 0U; }
uint32_t hb_pbuf_pending(const hb_ring_t *r)  { return r ? (uint32_t)r->pbuf_pending : 0U; }

uint32_t hb_pbuf_flush(hb_ring_t *r) {
    if (!r || r->pbuf_pending == 0) {
        return 0U;
    }
    uint32_t n = (uint32_t)r->pbuf_pending;
    r->pbuf_tail_local = (uint16_t)(r->pbuf_tail_local + r->pbuf_pending);
    r->pbuf_pending = 0;
    atomic_store_explicit((_Atomic uint16_t *)&r->pbuf_ring->tail, r->pbuf_tail_local,
                          memory_order_release);
    return n;
}

void hb_pbuf_return(hb_ring_t *r, uint16_t bid) {
    if (!r || bid >= r->pbuf_entries) {
        return;
    }
    uint32_t idx = ((uint32_t)r->pbuf_tail_local + (uint32_t)r->pbuf_pending) & r->pbuf_mask;
    struct io_uring_buf *b = &r->pbuf_ring->bufs[idx];
    b->addr = (uint64_t)(uintptr_t)(r->pbuf_data + (size_t)bid * (size_t)r->pbuf_stride);
    b->len = r->pbuf_buf_size;
    b->bid = bid;
    b->resv = 0;
    r->pbuf_pending++;

    if (!(r->active_flags & HB_FLAG_BATCH_PBUF)) {
        (void)hb_pbuf_flush(r);
    }
}

int32_t hb_pbuf_available(hb_ring_t *r) {
    if (!r) {
        return -EINVAL;
    }
    struct io_uring_buf_status st;
    memset(&st, 0, sizeof(st));
    st.buf_group = HB_BGID;
    unsigned op = IORING_REGISTER_PBUF_STATUS;
    int reg_fd = r->ring_fd;
    if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
        op |= IORING_REGISTER_USE_REGISTERED_RING;
        reg_fd = r->registered_ring_idx;
    }
    if (sys_io_uring_register(reg_fd, op, &st, 1) < 0) {
        return -errno;
    }
    uint16_t tail = (uint16_t)(r->pbuf_tail_local + r->pbuf_pending);
    return (int32_t)(uint16_t)(tail - (uint16_t)st.head);
}

uint32_t hb_pbuf_copy_out(const hb_ring_t *r, uint16_t bid, size_t src_off,
                          uint8_t *dst, size_t len) {
    if (!r || !dst || bid >= r->pbuf_entries || src_off >= r->pbuf_buf_size) {
        return 0U;
    }
    size_t avail = (size_t)r->pbuf_buf_size - src_off;
    if (len > avail) {
        len = avail;
    }
    if (len == 0) {
        return 0U;
    }
    memcpy(dst, r->pbuf_data + (size_t)bid * (size_t)r->pbuf_stride + src_off, len);
    return (uint32_t)len;
}

/* --- ENOBUFS recv re-arm queue helper --- */
void hb_rearm_push(hb_ring_t *r, uint32_t slot) {
    if (!r || slot >= r->max_conns || r->rearm_queued[slot]) {
        return;
    }
    r->rearm_queued[slot] = 1U;
    r->rearm_q[r->rearm_tail] = slot;
    r->rearm_tail++;
    if (r->rearm_tail == r->max_conns) {
        r->rearm_tail = 0;
    }
    r->rearm_count++;
}

int32_t hb_rearm_pop(hb_ring_t *r) {
    if (!r || r->rearm_count == 0) {
        return -1;
    }
    uint32_t slot = r->rearm_q[r->rearm_head];
    r->rearm_head++;
    if (r->rearm_head == r->max_conns) {
        r->rearm_head = 0;
    }
    r->rearm_count--;
    r->rearm_queued[slot] = 0U;
    return (int32_t)slot;
}

uint32_t hb_rearm_len(const hb_ring_t *r) {
    return r ? r->rearm_count : 0U;
}

uint32_t hb_rearm_drain(hb_ring_t *r) {
    if (!r || r->rearm_count == 0) {
        return 0U;
    }
    /* Ensure all returned buffers are visible to the kernel before re-arming recv. */
    (void)hb_pbuf_flush(r);
    uint32_t armed = 0;
    while (r->rearm_count > 0) {
        int32_t slot = hb_rearm_pop(r);
        if (slot < 0) {
            break;
        }
        if (!r->slot_live[slot]) {
            continue;
        }
        if (hb_recv_arm(r, (uint32_t)slot, 0U) == 0) {
            armed++;
        } else {
            hb_rearm_push(r, (uint32_t)slot);
            break;
        }
    }
    return armed;
}

/* --- Submit & drain --- */
int32_t hb_ring_submit_wait(hb_ring_t *r, uint32_t min_complete) {
    return hb_ring_submit_wait_ns(r, min_complete, -1);
}

int32_t hb_ring_submit_wait_ns(hb_ring_t *r, uint32_t min_complete, int64_t timeout_ns) {
    if (!r) {
        return -EINVAL;
    }
    /* Always publish batched pbuf returns before entering kernel! */
    (void)hb_pbuf_flush(r);
    /* Retry any deferred SQEs accumulated under extreme SQ/CQ backpressure. */
    if (__builtin_expect(r->deferred_count > 0, 0)) {
        hb_deferred_flush(r);
    }
    hb_sq_publish(r);

    uint32_t khead = atomic_load_explicit(r->sq_head, memory_order_acquire);
    uint32_t to_submit = r->sq_tail_cached - khead;
    uint32_t sq_flags = atomic_load_explicit(r->sq_flags, memory_order_acquire);

    unsigned flags = r->enter_flags_base;
    int sqpoll = (r->active_flags & HB_FLAG_SQPOLL) != 0;
    if (sqpoll) {
        to_submit = 0;
        if (sq_flags & IORING_SQ_NEED_WAKEUP) {
            flags |= IORING_ENTER_SQ_WAKEUP;
        }
    }

    if (r->active_flags & HB_FLAG_NO_IOWAIT) {
        flags |= IORING_ENTER_NO_IOWAIT;
    }

    int need_getevents = (min_complete > 0) ||
                         (sq_flags & IORING_SQ_CQ_OVERFLOW) != 0 ||
                         ((r->active_flags & HB_FLAG_DEFER_TASKRUN) &&
                          (sq_flags & IORING_SQ_TASKRUN) != 0) ||
                         (timeout_ns >= 0);

    /* Skip syscall if nothing to submit/wake/flush and CQ already meets min_complete. */
    if (to_submit == 0 &&
        !(flags & IORING_ENTER_SQ_WAKEUP) &&
        !(sq_flags & IORING_SQ_CQ_OVERFLOW) &&
        !((r->active_flags & HB_FLAG_DEFER_TASKRUN) && (sq_flags & IORING_SQ_TASKRUN))) {
        uint32_t ready = hb_ring_cq_ready(r);
        if (min_complete == 0 && timeout_ns < 0) {
            return (int32_t)ready;
        }
        if (min_complete > 0 && ready >= min_complete) {
            return (int32_t)ready;
        }
    }

    if (need_getevents) {
        flags |= IORING_ENTER_GETEVENTS;
    }

    /* Skip syscall completely if nothing to submit, nothing to wake, and no wait needed. */
    if (to_submit == 0 && !(flags & (IORING_ENTER_SQ_WAKEUP | IORING_ENTER_GETEVENTS))) {
        return (int32_t)hb_ring_cq_ready(r);
    }

    struct io_uring_getevents_arg ext_arg;
    struct __kernel_timespec ts;
    const void *arg_ptr = NULL;
    size_t arg_sz = 0;
    if (timeout_ns >= 0 && (flags & IORING_ENTER_GETEVENTS)) {
        ts.tv_sec = timeout_ns / 1000000000LL;
        ts.tv_nsec = timeout_ns % 1000000000LL;
        memset(&ext_arg, 0, sizeof(ext_arg));
        ext_arg.ts = (uint64_t)(uintptr_t)&ts;
        flags |= IORING_ENTER_EXT_ARG;
        arg_ptr = &ext_arg;
        arg_sz = sizeof(ext_arg);
    }

    for (;;) {
        int ret = sys_io_uring_enter(r->enter_fd, to_submit, min_complete, flags, arg_ptr, arg_sz);
        if (ret >= 0) {
            break;
        }
        int err = errno;
        if (err == EINTR) {
            /* Return cleanly if stop signal arrived so workers shut down promptly. */
            if (g_hb_stop_flag) {
                return (int32_t)hb_ring_cq_ready(r);
            }
            continue;
        }
        if (err == ETIME) {
            break;
        }
        if (err == EINVAL && (flags & IORING_ENTER_NO_IOWAIT)) {
            flags &= ~IORING_ENTER_NO_IOWAIT;
            r->active_flags &= ~HB_FLAG_NO_IOWAIT;
            continue;
        }
        if (err == EBUSY || err == EAGAIN) {
            /* CQ backlog needs draining by caller; return ready count instead of failing. */
            uint32_t ready = hb_ring_cq_ready(r);
            if (ready > 0) {
                return (int32_t)ready;
            }
            return -err;
        }
        return -err;
    }

    r->sq_head_cached = atomic_load_explicit(r->sq_head, memory_order_acquire);
    return (int32_t)hb_ring_cq_ready(r);
}

uint32_t hb_ring_drain_cqes(hb_ring_t *r, hb_cqe_t *out, size_t max_count) {
    if (!r || !out || max_count == 0) {
        return 0U;
    }
    uint32_t head = r->cq_head_cached;
    uint32_t tail = atomic_load_explicit(r->cq_tail, memory_order_acquire);
    uint32_t avail = tail - head;
    if (avail == 0) {
        return 0U;
    }
    if ((size_t)avail > max_count) {
        avail = (uint32_t)max_count;
    }
    uint32_t mask = r->cq_mask;
    for (uint32_t i = 0; i < avail; i++) {
        struct io_uring_cqe *c = &r->cqes[(head + i) & mask];
        out[i].user_data = c->user_data;
        out[i].res = c->res;
        out[i].flags = c->flags;
    }
    head += avail;
    r->cq_head_cached = head;
    r->cq_tail_cached = tail;
    atomic_store_explicit(r->cq_head, head, memory_order_release);
    return avail;
}

uint32_t hb_ring_spin_cq(hb_ring_t *r, uint32_t iters) {
    if (!r) {
        return 0U;
    }
    for (uint32_t i = 0; i < iters; i++) {
        uint32_t tail = atomic_load_explicit(r->cq_tail, memory_order_acquire);
        uint32_t avail = tail - r->cq_head_cached;
        if (avail > 0) {
            return avail;
        }
        hb_cpu_relax();
    }
    return 0U;
}

int32_t hb_ring_set_napi(hb_ring_t *r, uint32_t busy_poll_to_us, uint8_t prefer_busy_poll) {
    if (!r) {
        return -EINVAL;
    }
    struct hb_io_uring_napi napi;
    memset(&napi, 0, sizeof(napi));
    napi.busy_poll_to = busy_poll_to_us;
    napi.prefer_busy_poll = prefer_busy_poll ? 1U : 0U;
    unsigned op = IORING_REGISTER_NAPI;
    int reg_fd = r->ring_fd;
    if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
        op |= IORING_REGISTER_USE_REGISTERED_RING;
        reg_fd = r->registered_ring_idx;
    }
    return (sys_io_uring_register(reg_fd, op, &napi, 1) < 0) ? -errno : 0;
}

/* --- Connection slot lifecycle --- */
int32_t hb_slot_alloc(hb_ring_t *r) {
    if (!r || r->free_top == 0) {
        return -ENFILE;
    }
    r->free_top--;
    return (int32_t)r->free_stack[r->free_top];
}

void hb_slot_free(hb_ring_t *r, uint32_t slot) {
    if (!r || slot >= r->max_conns || r->free_top >= r->max_conns) {
        return;
    }
    r->free_stack[r->free_top] = slot;
    r->free_top++;
}

int32_t hb_accept_finish(hb_ring_t *r, int32_t cqe_res) {
    if (!r || cqe_res < 0) {
        return cqe_res;
    }
    if (r->fixed_files) {
        uint32_t slot = (uint32_t)cqe_res;
        if (slot >= r->max_conns) {
            return -ENFILE;
        }
        if (!r->slot_live[slot]) {
            r->slot_live[slot] = 1U;
            r->active_conns++;
        }
        return (int32_t)slot;
    }
    /* Non-fixed mode: map raw fd -> O(1) slot index for uniform slab indexing. */
    int32_t raw_fd = cqe_res;
    int32_t slot = hb_slot_alloc(r);
    if (slot < 0) {
        close(raw_fd);
        return -ENFILE;
    }
    r->slot_to_fd[slot] = raw_fd;
    r->slot_live[slot] = 1U;
    r->active_conns++;
    return slot;
}

void hb_close_finish(hb_ring_t *r, uint32_t slot) {
    if (!r || slot >= r->max_conns) {
        return;
    }
    if (r->slot_live[slot]) {
        r->slot_live[slot] = 0U;
        if (r->active_conns > 0) {
            r->active_conns--;
        }
    }
    if (!r->fixed_files && r->slot_to_fd[slot] >= 0) {
        r->slot_to_fd[slot] = -1;
        hb_slot_free(r, slot);
    }
}

int32_t hb_slot_to_fd(const hb_ring_t *r, uint32_t slot) {
    if (!r || slot >= r->max_conns) {
        return -1;
    }
    return r->fixed_files ? (int32_t)slot : r->slot_to_fd[slot];
}

/* --- SQE submission helpers --- */
int32_t hb_register_listener(hb_ring_t *r, int32_t listener_fd) {
    if (!r || listener_fd < 0) {
        return -EINVAL;
    }
    r->listener_fd = listener_fd;
    if (!r->fixed_files) {
        r->listener_slot = -1;
        return 0;
    }
    uint32_t slot = r->max_conns;
    int32_t fds[1] = { listener_fd };
    struct io_uring_rsrc_update up;
    memset(&up, 0, sizeof(up));
    up.offset = slot;
    up.data = (uint64_t)(uintptr_t)fds;
    unsigned op = IORING_REGISTER_FILES_UPDATE;
    int reg_fd = r->ring_fd;
    if (r->enter_flags_base & IORING_ENTER_REGISTERED_RING) {
        op |= IORING_REGISTER_USE_REGISTERED_RING;
        reg_fd = r->registered_ring_idx;
    }
    int ret = sys_io_uring_register(reg_fd, op, &up, 1);
    if (ret < 0) {
        return -errno;
    }
    r->listener_slot = (int32_t)slot;
    return 0;
}

int32_t hb_accept_arm(hb_ring_t *r, int32_t listener_fd, uint32_t aux) {
    if (!r) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_ACCEPT;

    if (r->fixed_files && r->listener_slot >= 0) {
        sqe.flags = IOSQE_FIXED_FILE;
        sqe.fd = r->listener_slot;
    } else {
        sqe.fd = (listener_fd >= 0) ? listener_fd : r->listener_fd;
    }
    if (sqe.fd < 0) {
        return -EBADF;
    }

    sqe.addr = 0;
    sqe.addr2 = 0;
    /* Direct (fixed-file) descriptors live outside the process fd table, so Linux rejects SOCK_CLOEXEC with -EINVAL. */
    sqe.accept_flags = r->fixed_files ? SOCK_NONBLOCK : (SOCK_NONBLOCK | SOCK_CLOEXEC);
    if (!(r->active_flags & HB_FLAG_SINGLE_ACCEPT)) {
        sqe.ioprio = IORING_ACCEPT_MULTISHOT;
    }
    if (r->fixed_files) {
        sqe.file_index = IORING_FILE_INDEX_ALLOC;
    }
    sqe.user_data = HB_UD_PACK(HB_OP_ACCEPT, aux, HB_SLOT_LISTENER);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_recv_arm(hb_ring_t *r, uint32_t slot, uint32_t aux) {
    if (!r || slot >= r->max_conns) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_RECV;
    if (r->fixed_files) {
        sqe.flags = IOSQE_FIXED_FILE | IOSQE_BUFFER_SELECT;
        sqe.fd = (int32_t)slot;
    } else {
        int32_t raw_fd = r->slot_to_fd[slot];
        if (raw_fd < 0) {
            return -EBADF;
        }
        sqe.flags = IOSQE_BUFFER_SELECT;
        sqe.fd = raw_fd;
    }
    sqe.ioprio = IORING_RECV_MULTISHOT;
    sqe.buf_group = HB_BGID;
    sqe.addr = 0;
    sqe.len = 0;
    sqe.msg_flags = 0;
    sqe.user_data = HB_UD_PACK(HB_OP_RECV, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_recv_arm_oneshot(hb_ring_t *r, uint32_t slot, uint8_t *dst, size_t len, uint32_t aux) {
    if (!r || slot >= r->max_conns || (!dst && len > 0)) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_RECV;
    if (r->fixed_files) {
        sqe.flags = IOSQE_FIXED_FILE;
        sqe.fd = (int32_t)slot;
    } else {
        int32_t raw_fd = r->slot_to_fd[slot];
        if (raw_fd < 0) {
            return -EBADF;
        }
        sqe.fd = raw_fd;
    }
    sqe.addr = (uint64_t)(uintptr_t)dst;
    sqe.len = (uint32_t)len;
    sqe.user_data = HB_UD_PACK(HB_OP_RECV, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_send_force(hb_ring_t *r, uint32_t slot, const uint8_t *ptr, size_t len,
                      uint32_t aux, uint32_t msg_flags, int32_t use_zc) {
    if (!r || slot >= r->max_conns || (!ptr && len > 0)) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = use_zc ? IORING_OP_SEND_ZC : IORING_OP_SEND;
    if (r->fixed_files) {
        sqe.flags = IOSQE_FIXED_FILE;
        sqe.fd = (int32_t)slot;
    } else {
        int32_t raw_fd = r->slot_to_fd[slot];
        if (raw_fd < 0) {
            return -EBADF;
        }
        sqe.fd = raw_fd;
    }
    sqe.addr = (uint64_t)(uintptr_t)ptr;
    sqe.len = (uint32_t)len;
    sqe.msg_flags = msg_flags | MSG_NOSIGNAL;
    sqe.user_data = HB_UD_PACK(use_zc ? HB_OP_SEND_ZC : HB_OP_SEND, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_send_ptr(hb_ring_t *r, uint32_t slot, const uint8_t *ptr, size_t len,
                    uint32_t aux, uint32_t msg_flags) {
    if (!r) {
        return -EINVAL;
    }
    int32_t use_zc = (r->active_flags & HB_FLAG_SEND_ZC) ? 1 : 0;
    return hb_send_force(r, slot, ptr, len, aux, msg_flags, use_zc);
}

int32_t hb_send_buf(hb_ring_t *r, uint32_t slot, const uint8_t *buf, size_t len,
                    uint32_t aux, uint32_t msg_flags) {
    return hb_send_ptr(r, slot, buf, len, aux, msg_flags);
}

int32_t hb_send_static(hb_ring_t *r, uint32_t slot, const uint8_t *ptr, size_t len,
                       uint32_t aux) {
    return hb_send_ptr(r, slot, ptr, len, aux, 0U);
}

int32_t hb_send_iov2(hb_ring_t *r, uint32_t slot,
                     const uint8_t *ptr1, size_t len1,
                     const uint8_t *ptr2, size_t len2,
                     uint32_t aux, uint32_t msg_flags) {
    if (!r || slot >= r->max_conns) {
        return -EINVAL;
    }
    struct hb_slot_iov *si = &r->slot_iov[slot];
    size_t iov_cnt = 0;
    if (ptr1 && len1 > 0) {
        si->iov[iov_cnt].iov_base = (void *)(uintptr_t)ptr1;
        si->iov[iov_cnt].iov_len = len1;
        iov_cnt++;
    }
    if (ptr2 && len2 > 0) {
        si->iov[iov_cnt].iov_base = (void *)(uintptr_t)ptr2;
        si->iov[iov_cnt].iov_len = len2;
        iov_cnt++;
    }
    if (iov_cnt == 0) {
        return 0;
    }
    memset(&si->msg, 0, sizeof(si->msg));
    si->msg.msg_iov = si->iov;
    si->msg.msg_iovlen = iov_cnt;

    int use_zc = (r->active_flags & HB_FLAG_SEND_ZC) ? 1 : 0;
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = use_zc ? IORING_OP_SENDMSG_ZC : IORING_OP_SENDMSG;
    if (r->fixed_files) {
        sqe.flags = IOSQE_FIXED_FILE;
        sqe.fd = (int32_t)slot;
    } else {
        int32_t raw_fd = r->slot_to_fd[slot];
        if (raw_fd < 0) {
            return -EBADF;
        }
        sqe.fd = raw_fd;
    }
    sqe.addr = (uint64_t)(uintptr_t)&si->msg;
    sqe.len = 1U;
    sqe.msg_flags = msg_flags | MSG_NOSIGNAL;
    sqe.user_data = HB_UD_PACK(use_zc ? HB_OP_SEND_ZC : HB_OP_SEND_IOV, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_shutdown_slot(hb_ring_t *r, uint32_t slot, int32_t how, uint32_t aux) {
    if (!r || slot >= r->max_conns) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_SHUTDOWN;
    if (r->fixed_files) {
        sqe.flags = IOSQE_FIXED_FILE;
        sqe.fd = (int32_t)slot;
    } else {
        int32_t raw_fd = r->slot_to_fd[slot];
        if (raw_fd < 0) {
            return -EBADF;
        }
        sqe.fd = raw_fd;
    }
    sqe.len = (uint32_t)how;
    sqe.user_data = HB_UD_PACK(HB_OP_SHUTDOWN, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_close_slot(hb_ring_t *r, uint32_t slot, uint32_t aux) {
    if (!r || slot >= r->max_conns) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_CLOSE;
    if (r->fixed_files) {
        /* Direct descriptor close: fd must be 0, file_index is 1-based, NO IOSQE_FIXED_FILE. */
        sqe.fd = 0;
        sqe.file_index = slot + 1U;
    } else {
        int32_t raw_fd = r->slot_to_fd[slot];
        if (raw_fd < 0) {
            return -EBADF;
        }
        sqe.fd = raw_fd;
    }
    sqe.user_data = HB_UD_PACK(HB_OP_CLOSE, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_cancel_slot(hb_ring_t *r, uint32_t slot, uint32_t aux) {
    if (!r || slot >= r->max_conns) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_ASYNC_CANCEL;
    if (r->fixed_files) {
        sqe.fd = (int32_t)slot;
        sqe.cancel_flags = IORING_ASYNC_CANCEL_FD |
                           IORING_ASYNC_CANCEL_FD_FIXED |
                           IORING_ASYNC_CANCEL_ALL;
    } else {
        int32_t raw_fd = r->slot_to_fd[slot];
        if (raw_fd < 0) {
            return -EBADF;
        }
        sqe.fd = raw_fd;
        sqe.cancel_flags = IORING_ASYNC_CANCEL_FD | IORING_ASYNC_CANCEL_ALL;
    }
    sqe.user_data = HB_UD_PACK(HB_OP_CANCEL, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_timeout_arm(hb_ring_t *r, uint32_t slot, int64_t delay_ns, uint32_t aux) {
    if (!r || slot >= r->max_conns) {
        return -EINVAL;
    }
    if (delay_ns < 0) {
        delay_ns = 0;
    }
    struct __kernel_timespec *ts = &r->slot_ts[slot];
    ts->tv_sec = delay_ns / 1000000000LL;
    ts->tv_nsec = delay_ns % 1000000000LL;

    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_TIMEOUT;
    sqe.addr = (uint64_t)(uintptr_t)ts;
    sqe.len = 1U;
    sqe.off = 0U;
    sqe.timeout_flags = 0U;
    sqe.user_data = HB_UD_PACK(HB_OP_TIMEOUT, aux, slot);
    return hb_submit_sqe_val(r, &sqe);
}

int32_t hb_prep_nop(hb_ring_t *r, uint32_t aux) {
    if (!r) {
        return -EINVAL;
    }
    struct io_uring_sqe sqe;
    memset(&sqe, 0, sizeof(sqe));
    sqe.opcode = IORING_OP_NOP;
    sqe.user_data = HB_UD_PACK(HB_OP_NOP, aux, 0U);
    return hb_submit_sqe_val(r, &sqe);
}

/* --- user_data helpers --- */
uint64_t hb_ud_pack(uint32_t op, uint32_t aux, uint32_t slot) {
    return HB_UD_PACK(op, aux, slot);
}
uint32_t hb_ud_op(uint64_t ud)   { return HB_UD_OP(ud); }
uint32_t hb_ud_aux(uint64_t ud)  { return HB_UD_AUX(ud); }
uint32_t hb_ud_slot(uint64_t ud) { return HB_UD_SLOT(ud); }

/* --- Socket / process / affinity / clock primitives --- */
int32_t hb_listen_tcp(uint16_t port, int32_t backlog, int32_t busy_poll_us,
                      int32_t cpu_hint, int32_t fastopen_qlen) {
    int fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (fd < 0) {
        return -errno;
    }
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    if (setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, sizeof(one)) < 0) {
        int err = errno;
        close(fd);
        return -err;
    }
    (void)setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));

    if (cpu_hint >= 0) {
        int cpu = cpu_hint;
        (void)setsockopt(fd, SOL_SOCKET, SO_INCOMING_CPU, &cpu, sizeof(cpu));
    }
    if (busy_poll_us > 0) {
        int bp = busy_poll_us;
        (void)setsockopt(fd, SOL_SOCKET, SO_BUSY_POLL, &bp, sizeof(bp));
    }
    if (fastopen_qlen > 0) {
        int qlen = fastopen_qlen;
        (void)setsockopt(fd, IPPROTO_TCP, TCP_FASTOPEN, &qlen, sizeof(qlen));
    }

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons(port);

    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        int err = errno;
        close(fd);
        return -err;
    }
    if (listen(fd, (backlog > 0) ? backlog : HB_DEFAULT_BACKLOG) < 0) {
        int err = errno;
        close(fd);
        return -err;
    }
    return fd;
}

int32_t hb_close_fd(int32_t fd) {
    if (fd < 0) {
        return 0;
    }
    return (close(fd) == 0) ? 0 : -errno;
}

int32_t hb_pin_cpu(int32_t cpu) {
    if (cpu < 0) {
        return -EINVAL;
    }
    cpu_set_t set;
    CPU_ZERO(&set);
    CPU_SET((size_t)cpu, &set);
    return (sched_setaffinity(0, sizeof(set), &set) == 0) ? 0 : -errno;
}

int32_t hb_nproc(void) {
    cpu_set_t set;
    CPU_ZERO(&set);
    if (sched_getaffinity(0, sizeof(set), &set) == 0) {
        int32_t c = CPU_COUNT(&set);
        if (c > 0) {
            return c;
        }
    }
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    return (n > 0) ? (int32_t)n : 1;
}

int32_t hb_cpu_at(int32_t idx) {
    if (idx < 0) {
        return 0;
    }
    cpu_set_t set;
    CPU_ZERO(&set);
    if (sched_getaffinity(0, sizeof(set), &set) == 0) {
        int32_t count = CPU_COUNT(&set);
        if (count > 0) {
            int32_t target = idx % count;
            int32_t seen = 0;
            for (int32_t cpu = 0; cpu < CPU_SETSIZE; cpu++) {
                if (CPU_ISSET((size_t)cpu, &set)) {
                    if (seen == target) {
                        return cpu;
                    }
                    seen++;
                }
            }
        }
    }
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    return (n > 0) ? (idx % (int32_t)n) : 0;
}

int32_t hb_fork(void) {
    pid_t p = fork();
    if (p < 0) {
        return -errno;
    }
    return (int32_t)p;
}

int32_t hb_waitpid(int32_t pid, int32_t *out_status, int32_t options) {
    int st = 0;
    pid_t r;
    do {
        r = waitpid((pid_t)pid, &st, options);
    } while (r < 0 && errno == EINTR && !g_hb_stop_flag);
    if (out_status) {
        *out_status = st;
    }
    return (r < 0) ? -errno : (int32_t)r;
}

int32_t hb_kill_pid(int32_t pid, int32_t sig) {
    return (kill((pid_t)pid, sig) == 0) ? 0 : -errno;
}

void hb_exit_now(int32_t code) {
    _exit(code);
}

int64_t hb_clock_realtime_sec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME_COARSE, &ts);
    return (int64_t)ts.tv_sec;
}

int64_t hb_clock_mono_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC_COARSE, &ts);
    return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

int64_t hb_clock_mono_fine_ns(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000000000LL + (int64_t)ts.tv_nsec;
}

void hb_ignore_sigpipe(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = SIG_IGN;
    sigemptyset(&sa.sa_mask);
    sigaction(SIGPIPE, &sa, NULL);
}

int32_t hb_raise_nofile(uint32_t want) {
    struct rlimit rl;
    if (getrlimit(RLIMIT_NOFILE, &rl) < 0) {
        return -errno;
    }
    rlim_t target = (rlim_t)want;
    if (rl.rlim_max != RLIM_INFINITY && target > rl.rlim_max) {
        target = rl.rlim_max;
    }
    if (rl.rlim_cur < target) {
        rl.rlim_cur = target;
        if (setrlimit(RLIMIT_NOFILE, &rl) < 0) {
            return -errno;
        }
    }
    return (int32_t)(rl.rlim_cur > (rlim_t)INT32_MAX ? (rlim_t)INT32_MAX : rl.rlim_cur);
}

void hb_install_stop_handler(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = hb_handle_stop_sig;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0; /* Do NOT set SA_RESTART so io_uring_enter wakes on SIGINT/SIGTERM. */
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);
}

int32_t hb_should_stop(void) {
    return (int32_t)g_hb_stop_flag;
}
