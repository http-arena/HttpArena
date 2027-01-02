#ifndef HB_URING_H
#define HB_URING_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Runtime feature flags bitmask (hb_ring_cfg_t.flags).
 * Query actually-enabled flags after creation via hb_ring_active_flags().
 */
#define HB_FLAG_DEFER_TASKRUN  (1U << 0) /* SINGLE_ISSUER | COOP_TASKRUN | DEFER_TASKRUN (ignored with SQPOLL) */
#define HB_FLAG_SQPOLL         (1U << 1) /* IORING_SETUP_SQPOLL with sq_thread_idle */
#define HB_FLAG_FIXED_FILES    (1U << 2) /* IORING_REGISTER_FILES + direct accept into fixed slots */
#define HB_FLAG_SEND_ZC        (1U << 3) /* IORING_OP_SEND_ZC (caller MUST wait for HB_CQE_F_NOTIF!) */
#define HB_FLAG_BATCH_PBUF     (1U << 4) /* Defer pbuf ring tail release-store until hb_pbuf_flush() */
#define HB_FLAG_SUBMIT_ALL     (1U << 5) /* IORING_SETUP_SUBMIT_ALL */
#define HB_FLAG_NO_SQARRAY     (1U << 6) /* IORING_SETUP_NO_SQARRAY (graceful fallback if unsupported) */
#define HB_FLAG_REG_RING_FD    (1U << 7) /* IORING_REGISTER_RING_FDS + IORING_ENTER_REGISTERED_RING */
#define HB_FLAG_SINGLE_ACCEPT  (1U << 8) /* Use single-shot accept instead of multishot accept */
#define HB_FLAG_NO_IOWAIT      (1U << 9) /* IORING_ENTER_NO_IOWAIT (Linux 6.15+, fallback if unsupported) */
#define HB_FLAG_PBUF_INC       (1U << 10) /* IOU_PBUF_RING_INC incremental pbuf consumption (Linux 6.12+) */

/*
 * user_data 64-bit encoding:
 *   bits [63:60] : op kind (HB_OP_*)
 *   bits [59:32] : aux / generation / send tag (28 bits)
 *   bits [31:0]  : slot index (0..max_conns-1) or HB_SLOT_LISTENER
 */
#define HB_OP_NOP       0U
#define HB_OP_ACCEPT    1U
#define HB_OP_RECV      2U
#define HB_OP_SEND      3U
#define HB_OP_CLOSE     4U
#define HB_OP_SHUTDOWN  5U
#define HB_OP_CANCEL    6U
#define HB_OP_SEND_ZC   7U
#define HB_OP_SEND_IOV  8U
#define HB_OP_TIMEOUT   9U

#define HB_SLOT_LISTENER  0xFFFFFFFFU
#define HB_BGID           1U

#define HB_UD_PACK(op, aux, slot) \
    ((((uint64_t)(op) & 0xFU) << 60) | (((uint64_t)(aux) & 0x0FFFFFFFULL) << 32) | ((uint64_t)(uint32_t)(slot)))
#define HB_UD_OP(ud)   ((uint32_t)((ud) >> 60))
#define HB_UD_AUX(ud)  ((uint32_t)(((ud) >> 32) & 0x0FFFFFFFULL))
#define HB_UD_SLOT(ud) ((uint32_t)((ud) & 0xFFFFFFFFU))

/* Mirror of IORING_CQE_F_* flags (stable Linux ABI). */
#define HB_CQE_F_BUFFER         (1U << 0) /* upper 16 bits hold pbuf bid */
#define HB_CQE_F_MORE           (1U << 1) /* multishot or SEND_ZC NOTIF still pending */
#define HB_CQE_F_SOCK_NONEMPTY  (1U << 2) /* more data waiting in socket recv queue */
#define HB_CQE_F_NOTIF          (1U << 3) /* SEND_ZC buffer-safe-to-reuse notification */
#define HB_CQE_BUFFER_SHIFT     16U

/* Common negative errno constants exported for callers that match cqe.res. */
#define HB_ERR_AGAIN    (-11)  /* -EAGAIN */
#define HB_ERR_NOBUFS   (-105) /* -ENOBUFS */
#define HB_ERR_CONNRESET (-104) /* -ECONNRESET */
#define HB_ERR_PIPE     (-32)  /* -EPIPE */
#define HB_ERR_NFILE    (-23)  /* -ENFILE */
#define HB_ERR_TIME     (-62)  /* -ETIME (normal IORING_OP_TIMEOUT expiry) */
#define HB_ERR_CANCELED (-125) /* -ECANCELED */

typedef struct hb_ring hb_ring_t;

typedef struct hb_ring_cfg {
    uint32_t ring_entries;   /* power-of-2 SQ depth; 0 -> 1024 */
    uint32_t cq_entries;     /* 0 -> ring_entries * 4 */
    uint32_t max_conns;      /* connection slab & fixed-file capacity; 0 -> 4096 */
    uint32_t pbuf_entries;   /* power-of-2 provided buffer count (<=32768); 0 -> 2048 */
    uint32_t pbuf_buf_size;  /* bytes per provided buffer; 0 -> 4096 */
    uint32_t flags;          /* HB_FLAG_* bitmask */
    uint32_t sq_thread_idle; /* SQPOLL idle ms; 0 -> 2000 */
    int32_t  sq_thread_cpu;  /* >=0 pins SQPOLL thread via IORING_SETUP_SQ_AFF */
} hb_ring_cfg_t;

typedef struct hb_cqe {
    uint64_t user_data;
    int32_t  res;
    uint32_t flags;
} hb_cqe_t;

/* --- Ring lifecycle & introspection --- */
hb_ring_t *hb_ring_create(const hb_ring_cfg_t *cfg, int32_t *out_err);
void       hb_ring_destroy(hb_ring_t *r);

uint32_t hb_ring_active_flags(const hb_ring_t *r);
uint32_t hb_ring_sq_entries(const hb_ring_t *r);
uint32_t hb_ring_cq_entries(const hb_ring_t *r);
uint32_t hb_ring_max_conns(const hb_ring_t *r);
uint32_t hb_ring_active_conns(const hb_ring_t *r);
uint32_t hb_ring_cq_ready(const hb_ring_t *r);
uint32_t hb_ring_sq_pending(const hb_ring_t *r);
uint32_t hb_ring_cq_overflow(const hb_ring_t *r);
uint32_t hb_ring_sq_dropped(const hb_ring_t *r);
uint32_t hb_ring_deferred_sqes(const hb_ring_t *r);

/* --- Submission & completion (one io_uring_enter per round) --- */
int32_t  hb_ring_submit_wait(hb_ring_t *r, uint32_t min_complete);
int32_t  hb_ring_submit_wait_ns(hb_ring_t *r, uint32_t min_complete, int64_t timeout_ns);
uint32_t hb_ring_drain_cqes(hb_ring_t *r, hb_cqe_t *out, size_t max_count);
uint32_t hb_ring_spin_cq(hb_ring_t *r, uint32_t iters);
int32_t  hb_ring_set_napi(hb_ring_t *r, uint32_t busy_poll_to_us, uint8_t prefer_busy_poll);

/* --- Provided buffer ring (zero-copy recv, 64B slack after each usable buffer) --- */
const uint8_t *hb_pbuf_ptr(const hb_ring_t *r, uint16_t bid);
uint32_t       hb_pbuf_buf_size(const hb_ring_t *r);
uint32_t       hb_pbuf_stride(const hb_ring_t *r);
uint16_t       hb_pbuf_count(const hb_ring_t *r);
void           hb_pbuf_return(hb_ring_t *r, uint16_t bid);
uint32_t       hb_pbuf_flush(hb_ring_t *r);
uint32_t       hb_pbuf_pending(const hb_ring_t *r);
int32_t        hb_pbuf_available(hb_ring_t *r);
uint32_t       hb_pbuf_copy_out(const hb_ring_t *r, uint16_t bid, size_t src_off,
                                uint8_t *dst, size_t len);

/* --- ENOBUFS recv re-arm queue helper --- */
void     hb_rearm_push(hb_ring_t *r, uint32_t slot);
int32_t  hb_rearm_pop(hb_ring_t *r);
uint32_t hb_rearm_len(const hb_ring_t *r);
uint32_t hb_rearm_drain(hb_ring_t *r);

/* --- Connection slot lifecycle (O(1) stack when !FIXED_FILES; live tracking always) --- */
int32_t hb_accept_finish(hb_ring_t *r, int32_t cqe_res);
void    hb_close_finish(hb_ring_t *r, uint32_t slot);
int32_t hb_slot_alloc(hb_ring_t *r);
void    hb_slot_free(hb_ring_t *r, uint32_t slot);
int32_t hb_slot_to_fd(const hb_ring_t *r, uint32_t slot);

/* --- SQE submission helpers (flush-and-retry; never silently drop) --- */
int32_t hb_register_listener(hb_ring_t *r, int32_t listener_fd);
int32_t hb_accept_arm(hb_ring_t *r, int32_t listener_fd, uint32_t aux);
int32_t hb_recv_arm(hb_ring_t *r, uint32_t slot, uint32_t aux);
int32_t hb_recv_arm_oneshot(hb_ring_t *r, uint32_t slot, uint8_t *dst, size_t len, uint32_t aux);
int32_t hb_send_buf(hb_ring_t *r, uint32_t slot, const uint8_t *buf, size_t len,
                    uint32_t aux, uint32_t msg_flags);
int32_t hb_send_ptr(hb_ring_t *r, uint32_t slot, const uint8_t *ptr, size_t len,
                    uint32_t aux, uint32_t msg_flags);
int32_t hb_send_static(hb_ring_t *r, uint32_t slot, const uint8_t *ptr, size_t len,
                       uint32_t aux);
int32_t hb_send_force(hb_ring_t *r, uint32_t slot, const uint8_t *ptr, size_t len,
                      uint32_t aux, uint32_t msg_flags, int32_t use_zc);
int32_t hb_send_direct_try(hb_ring_t *r, uint32_t slot, const uint8_t *ptr, size_t len);
int32_t hb_send_vec2(hb_ring_t *r, uint32_t slot,
                     const uint8_t *ptr1, size_t len1,
                     const uint8_t *ptr2, size_t len2,
                     uint32_t aux, uint32_t msg_flags);
int32_t hb_send_iov2(hb_ring_t *r, uint32_t slot,
                     const uint8_t *ptr1, size_t len1,
                     const uint8_t *ptr2, size_t len2,
                     uint32_t aux, uint32_t msg_flags);
int32_t hb_shutdown_slot(hb_ring_t *r, uint32_t slot, int32_t how, uint32_t aux);
int32_t hb_close_slot(hb_ring_t *r, uint32_t slot, uint32_t aux);
int32_t hb_cancel_slot(hb_ring_t *r, uint32_t slot, uint32_t aux);
int32_t hb_timeout_arm(hb_ring_t *r, uint32_t slot, int64_t delay_ns, uint32_t aux);
int32_t hb_prep_nop(hb_ring_t *r, uint32_t aux);

/* --- user_data helpers --- */
uint64_t hb_ud_pack(uint32_t op, uint32_t aux, uint32_t slot);
uint32_t hb_ud_op(uint64_t ud);
uint32_t hb_ud_aux(uint64_t ud);
uint32_t hb_ud_slot(uint64_t ud);

/* --- Raw socket / process / affinity / fast clock primitives --- */
int32_t hb_listen_tcp(uint16_t port, int32_t backlog, int32_t busy_poll_us,
                      int32_t cpu_hint, int32_t fastopen_qlen);
int32_t hb_close_fd(int32_t fd);
int32_t hb_pin_cpu(int32_t cpu);
int32_t hb_nproc(void);
int32_t hb_cpu_at(int32_t idx);
int32_t hb_fork(void);
int32_t hb_waitpid(int32_t pid, int32_t *out_status, int32_t options);
int32_t hb_kill_pid(int32_t pid, int32_t sig);
void    hb_exit_now(int32_t code);
int64_t hb_clock_realtime_sec(void);
int64_t hb_clock_mono_ns(void);
int64_t hb_clock_mono_fine_ns(void);
void    hb_ignore_sigpipe(void);
int32_t hb_raise_nofile(uint32_t want);
void    hb_install_stop_handler(void);
int32_t hb_should_stop(void);
void    hb_set_pdeathsig_kill(void);
void    hb_set_timerslack_1ns(void);

#ifdef __cplusplus
}
#endif

#endif /* HB_URING_H */
