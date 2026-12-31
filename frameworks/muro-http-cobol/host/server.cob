>>SOURCE FORMAT FREE
*> Pure COBOL HTTP/1.1 I/O and framing host for the Muro-emitted HTCPCP core.
*>
*> Responsibilities of host/server.cob are strictly limited to sockets, worker
*> setup, CPU pinning, the epoll/poll event loop, generic HTTP/1.1 framing
*> (request boundaries, Content-Length, keep-alive, pipelining, and locating
*> raw request slices), and sending the response bytes produced by the core.
*>
*> All RFC 2324 HTCPCP semantics (request-target and coffee-scheme validation,
*> pot number, method acceptance, Content-Type validation, Accept-Additions
*> parsing, menu validation, sorting, Safe, status selection, Content-Length
*> formatting, and response construction) run in COBOL emitted by Muro in
*> core/htcpcp.cob (PROGRAM-ID REPLY-AT and PROGRAM-ID REPLY).
IDENTIFICATION DIVISION.
PROGRAM-ID. server.

DATA DIVISION.
WORKING-STORAGE SECTION.

>>IF LINUX DEFINED
78 SOL-SOCKET          VALUE 1.
78 SO-REUSEADDR        VALUE 2.
78 SO-REUSEPORT        VALUE 15.
78 SOCK-NONBLOCK       VALUE 2048.
78 SOCK-STREAM-NB      VALUE 2049.
78 MSG-NOSIGNAL        VALUE 16384.
78 E-AGAIN             VALUE 11.
78 EPOLL-CTL-ADD       VALUE 1.
78 EPOLL-CTL-DEL       VALUE 2.
78 EPOLL-CTL-MOD       VALUE 3.
78 EPOLLIN             VALUE 1.
78 EPOLLOUT            VALUE 4.
78 TCP-DEFER-ACCEPT    VALUE 9.
78 MAX-EVENTS          VALUE 512.
>>IF ARM64 DEFINED
78 SYS-EPOLL-PWAIT     VALUE 22.
78 SYS-CLOSE           VALUE 57.
78 SYS-SENDTO          VALUE 206.
78 SYS-RECVFROM        VALUE 207.
78 SYS-ACCEPT4         VALUE 242.
>>ELSE
78 SYS-CLOSE           VALUE 3.
78 SYS-SENDTO          VALUE 44.
78 SYS-RECVFROM        VALUE 45.
78 SYS-EPOLL-WAIT      VALUE 232.
78 SYS-ACCEPT4         VALUE 288.
78 SYS-IO-URING-SETUP  VALUE 425.
78 SYS-IO-URING-ENTER  VALUE 426.
78 SYS-IO-URING-REG    VALUE 427.
78 PROT-RW             VALUE 3.
78 MAP-SHARED          VALUE 1.
78 MAP-PRIV-ANON       VALUE 34.
78 MAP-SH-POP          VALUE 32769.
78 UR-SQ-CAP           VALUE 1024.
78 UR-SQ-FLUSH-AT      VALUE 56.
78 UR-SQ-FLUSH-M1      VALUE 55.
78 UR-CQ-CAP           VALUE 4096.
78 UR-CQ-REQ           VALUE 512.
78 UR-MAX-FILES        VALUE 8192.
78 UR-PBUF-CNT         VALUE 128.
78 UR-PBUF-LEN         VALUE 4096.
78 UR-PBUF-STRIDE      VALUE 4160.
78 UR-SBUF-CNT         VALUE 1024.
78 UR-SBUF-LEN         VALUE 384.
78 UR-SBUF-BODY-CAP    VALUE 380.
78 UR-BSBUF-CNT        VALUE 128.
78 UR-BSBUF-LEN        VALUE 4096.
78 UR-OP-ACCEPT        VALUE 13.
78 UR-OP-CANCEL        VALUE 14.
78 UR-OP-CLOSE         VALUE 19.
78 UR-OP-SEND          VALUE 26.
78 UR-OP-RECV          VALUE 27.
78 UR-HDR-SEND         VALUE 282.
78 UR-HDR-RECV         VALUE 139547.
78 UR-HDR-ACCEPT       VALUE 65549.
78 UR-HDR-CANCEL       VALUE 18446.
78 UR-HDR-CLOSE        VALUE 16403.
78 UR-SQE-FIXED        VALUE 1.
78 UR-SQE-HARDLINK     VALUE 8.
78 UR-SQE-BUFSEL       VALUE 32.
78 UR-SQE-CQESKIP      VALUE 64.
78 UR-SQE-RECV-FL      VALUE 33.
78 UR-SQE-CANCEL-FL    VALUE 72.
78 UR-ACC-MSHOT        VALUE 1.
78 UR-RECV-MSHOT       VALUE 2.
78 UR-CANCEL-FLAGS     VALUE 11.
78 UR-REG-FILES2       VALUE 13.
78 UR-REG-RING-FDS     VALUE 20.
78 UR-REG-PBUF-RING    VALUE 22.
78 UR-FILE-ALLOC       VALUE 4294967295.
>>END-IF
>>ELSE
78 SOL-SOCKET          VALUE 65535.
78 SO-REUSEADDR        VALUE 4.
78 SO-REUSEPORT        VALUE 512.
78 E-AGAIN             VALUE 35.
78 SC-NPROC            VALUE 58.
78 POLLIN              VALUE 1.
78 POLLOUT             VALUE 4.
78 MAX-POLL            VALUE 8192.
>>END-IF

78 AF-INET             VALUE 2.
78 SOCK-STREAM         VALUE 1.
78 IPPROTO-TCP         VALUE 6.
78 TCP-NODELAY         VALUE 1.
78 E-INTR              VALUE 4.
78 SIGPIPE             VALUE 13.
78 SIGTERM             VALUE 15.
78 SIG-IGN             VALUE 1.
78 MAX-FDS             VALUE 65536.
78 BACKLOG             VALUE 65535.
78 RBUF-CAP            VALUE 16384.
78 WBUF-ROOM           VALUE 65536.
78 SLICE-CAP           VALUE 4096.

*> Calls returning into a POINTER avoid cob_set_int; low 32 bits hold int.
01 CALL-RESULT         USAGE POINTER.
01 CALL-PARTS REDEFINES CALL-RESULT.
   05 CALL-INT         BINARY-LONG.
   05 FILLER           BINARY-LONG.
01 ERRNO-PTR           USAGE POINTER.
01 ENV-PTR             USAGE POINTER.
01 ENV-NAME            PIC X(8) VALUE Z"WORKERS".

*> Pre-initialized binary constants so hot-path MOVEs avoid cob_move.
01 C-ONE               BINARY-LONG VALUE 1.
01 C-NEG-ONE           BINARY-LONG VALUE -1.
01 C-ZERO-U64          BINARY-DOUBLE UNSIGNED VALUE 0.
01 C-RBUF-CAP          BINARY-LONG VALUE 16384.
01 HOLD-SIZE           BINARY-LONG VALUE 114704.
01 OPT-ONE             BINARY-LONG VALUE 1.
01 ALL-LF-16           PIC X(16) VALUE ALL X"0A".
01 ALL-LF-32           PIC X(32) VALUE ALL X"0A".
01 HTTP11-TAIL         PIC X(10) VALUE X"20485454502F312E310D".
01 HTTP10-TAIL         PIC X(10) VALUE X"20485454502F312E300D".

*> Listener and workers.
>>IF LINUX DEFINED
01 LISTEN-ADDR.
   05 LA-FAMILY        BINARY-SHORT UNSIGNED VALUE 2.
   05 LA-PORT          PIC 9(4) COMP VALUE 8080.
   05 LA-ADDR          PIC X(4) VALUE LOW-VALUES.
   05 LA-ZERO          PIC X(8) VALUE LOW-VALUES.
>>ELSE
01 LISTEN-ADDR.
   05 LA-LEN           BINARY-CHAR UNSIGNED VALUE 16.
   05 LA-FAMILY        BINARY-CHAR UNSIGNED VALUE 2.
   05 LA-PORT          PIC 9(4) COMP VALUE 8080.
   05 LA-ADDR          PIC X(4) VALUE LOW-VALUES.
   05 LA-ZERO          PIC X(8) VALUE LOW-VALUES.
>>END-IF
01 LFD                 BINARY-LONG VALUE -1.
01 NFD                 BINARY-LONG.
01 WORKERS             BINARY-LONG VALUE 1.
01 FORK-I              BINARY-LONG.
01 FORK-PID            BINARY-LONG.
01 CPU-MASK            PIC X(128).
01 MASK-I              BINARY-LONG.
01 MASK-BYTE           BINARY-LONG.
01 MASK-BIT            BINARY-LONG.
>>IF LINUX DEFINED
01 WORKER-IDX          BINARY-LONG VALUE 0.
01 ALLOWED-CPUS        BINARY-LONG VALUE 0.
01 PIN-BIT-I           BINARY-LONG.
01 PIN-BIT-VAL         BINARY-LONG.
01 PIN-QUOT            BINARY-LONG.
01 PIN-SLOT            BINARY-LONG.
01 PIN-MASK            PIC X(128).
01 PIN-BYTE-BOX.
   05 PIN-BYTE-N       BINARY-CHAR UNSIGNED.
   05 PIN-BYTE-X REDEFINES PIN-BYTE-N PIC X.
01 ALLOWED-CPU-TBL.
   05 ALLOWED-ENTRY OCCURS 1024 TIMES.
      10 CPU-BYTE-IDX  BINARY-SHORT UNSIGNED.
      10 CPU-BIT-VAL   BINARY-CHAR UNSIGNED.
>>END-IF

*> Event loop structures.
>>IF LINUX DEFINED
01 EP-FD               BINARY-LONG VALUE -1.
01 NEV                 BINARY-LONG.
01 EV-I                BINARY-LONG.
01 SOCK-IN-EP          PIC X VALUE "Y".
01 STOP-FLAG           PIC X EXTERNAL VALUE "N".
01 TERM-HANDLER        USAGE PROGRAM-POINTER.
*> struct epoll_event: 12 bytes packed on x86-64, 16 bytes aligned on arm64.
01 IN-EVENT.
   05 FILLER           BINARY-LONG UNSIGNED VALUE 1.
>>IF ARM64 DEFINED
   05 FILLER           BINARY-LONG VALUE 0.
>>END-IF
   05 IN-EVENT-FD      BINARY-LONG.
   05 FILLER           BINARY-LONG VALUE 0.
01 OUT-EVENT.
   05 FILLER           BINARY-LONG UNSIGNED VALUE 4.
>>IF ARM64 DEFINED
   05 FILLER           BINARY-LONG VALUE 0.
>>END-IF
   05 OUT-EVENT-FD     BINARY-LONG.
   05 FILLER           BINARY-LONG VALUE 0.
01 EV-LIST.
   05 EV-ITEM OCCURS 512 TIMES.
      10 EV-MASK       BINARY-LONG UNSIGNED.
>>IF ARM64 DEFINED
      10 EV-ALIGN      BINARY-LONG.
>>END-IF
      10 EV-FD         BINARY-LONG.
      10 EV-PAD        BINARY-LONG.
>>IF ARM64 NOT DEFINED
*> Linux x86-64 io_uring state (pure COBOL via syscall/mmap; falls back to epoll).
01 UR-OK               PIC X VALUE "N".
01 UR-USING-PBUF       PIC X VALUE "N".
01 UR-FAST-DONE        PIC X VALUE "N".
01 UR-RING-FD          BINARY-LONG VALUE -1.
01 UR-ENTER-FD         BINARY-LONG VALUE -1.
01 UR-ENTER-WAIT-FL    BINARY-LONG UNSIGNED VALUE 1.
01 UR-ENTER-NOWAIT-FL  BINARY-LONG UNSIGNED VALUE 0.
01 UR-SQ-ENTRIES       BINARY-LONG UNSIGNED VALUE 0.
01 UR-CQ-ENTRIES       BINARY-LONG UNSIGNED VALUE 0.
01 UR-SQ-TAIL          BINARY-LONG UNSIGNED VALUE 0.
01 UR-SQ-SLOT          BINARY-LONG VALUE 1.
01 UR-SQ-PENDING       BINARY-LONG UNSIGNED VALUE 0.
01 UR-CQ-HEAD          BINARY-LONG UNSIGNED VALUE 0.
01 UR-CQ-TAIL-SNAP     BINARY-LONG UNSIGNED VALUE 0.
01 UR-CQ-SLOT          BINARY-LONG VALUE 1.
01 UR-PBUF-TAIL        BINARY-SHORT UNSIGNED VALUE 0.
01 UR-PBUF-SLOT        BINARY-LONG VALUE 1.
01 UR-SQ-RING-PTR      USAGE POINTER.
01 UR-CQ-RING-PTR      USAGE POINTER.
01 UR-SQES-PTR         USAGE POINTER.
01 UR-SQ-TAIL-PTR      USAGE POINTER.
01 UR-SQ-ARRAY-PTR     USAGE POINTER.
01 UR-CQ-HEAD-PTR      USAGE POINTER.
01 UR-CQ-TAIL-PTR      USAGE POINTER.
01 UR-CQES-PTR         USAGE POINTER.
01 UR-PBUF-RING-PTR    USAGE POINTER.
01 UR-PBUF-DATA-PTR    USAGE POINTER.
01 UR-SBUF-DATA-PTR    USAGE POINTER.
01 UR-BSBUF-DATA-PTR   USAGE POINTER.
01 UR-PTR-BOX.
   05 UR-PTR-VAL       USAGE POINTER.
01 UR-PTR-NUMS REDEFINES UR-PTR-BOX.
   05 UR-PTR-U64       BINARY-DOUBLE UNSIGNED.
01 UR-PTR-SGN REDEFINES UR-PTR-BOX.
   05 UR-PTR-S64       BINARY-DOUBLE.
01 UR-RBUF-M1-BOX.
   05 UR-RBUF-M1       BINARY-DOUBLE UNSIGNED.
01 UR-RBUF-M1-32 REDEFINES UR-RBUF-M1-BOX.
   05 UR-RBUF-M1-U32   BINARY-LONG UNSIGNED.
   05 UR-RBUF-M1-HI    BINARY-LONG UNSIGNED.
01 UR-RBUF-STATIC-M1   BINARY-DOUBLE UNSIGNED.
01 UR-SCAN-ADDR        BINARY-DOUBLE UNSIGNED.
01 UR-SCAN-PTR-BOX REDEFINES UR-SCAN-ADDR.
   05 UR-SCAN-PTR      USAGE POINTER.
01 UR-SCAN-LEN-BOX.
   05 UR-SCAN-LEN-LO   BINARY-LONG VALUE 0.
   05 UR-SCAN-LEN-HI   BINARY-LONG VALUE 0.
01 UR-SCAN-LEN-U REDEFINES UR-SCAN-LEN-BOX.
   05 UR-SCAN-LEN      BINARY-DOUBLE UNSIGNED.
01 UR-SCAN-LF          BINARY-LONG VALUE 10.
01 UR-SCAN-RES.
   05 UR-SCAN-RES-P    USAGE POINTER.
01 UR-SCAN-RES-32 REDEFINES UR-SCAN-RES.
   05 UR-SCAN-RES-U32  BINARY-LONG UNSIGNED.
   05 UR-SCAN-RES-HI   BINARY-LONG UNSIGNED.
01 UR-SCAN-RES-S32 REDEFINES UR-SCAN-RES.
   05 UR-SCAN-RES-LO   BINARY-LONG.
   05 UR-SCAN-RES-SHI  BINARY-LONG.
01 UR-MM-LEN           BINARY-DOUBLE UNSIGNED.
01 UR-MM-OFF           BINARY-DOUBLE UNSIGNED.
01 UR-SRING-SZ         BINARY-DOUBLE UNSIGNED.
01 UR-CRING-SZ         BINARY-DOUBLE UNSIGNED.
01 UR-OFF-TMP          BINARY-DOUBLE UNSIGNED.
01 UR-ADDR-CUR         BINARY-DOUBLE UNSIGNED.
01 UR-I                BINARY-LONG.
01 UR-IDX              BINARY-SHORT UNSIGNED.
01 UR-CX               BINARY-SHORT UNSIGNED.
01 UR-FD-TMP           BINARY-LONG.
01 UR-RES              BINARY-LONG.
01 UR-FL-LO            BINARY-SHORT UNSIGNED.
01 UR-BID              BINARY-SHORT UNSIGNED.
01 UR-S-IDX            BINARY-SHORT UNSIGNED.
01 UR-TRY-FLAGS        BINARY-LONG UNSIGNED.
01 UR-SETUP-REQ        BINARY-LONG UNSIGNED VALUE 64.
01 UR-SEND-ADDR        BINARY-DOUBLE UNSIGNED.
01 UR-SEND-LEN         BINARY-LONG.
01 UR-K-PBUF-LEN       BINARY-LONG UNSIGNED VALUE 4096.
01 UR-K-HDR-SEND       BINARY-LONG UNSIGNED VALUE 282.
01 UR-K-HDR-RECV       BINARY-LONG UNSIGNED VALUE 139547.
01 UR-K-HDR-ACCEPT     BINARY-LONG UNSIGNED VALUE 65549.
01 UR-K-HDR-CANCEL     BINARY-LONG UNSIGNED VALUE 18446.
01 UR-K-HDR-CLOSE      BINARY-LONG UNSIGNED VALUE 16403.
01 UR-K-NOSIG          BINARY-LONG UNSIGNED VALUE 16384.
01 UR-K-ACC-FL         BINARY-LONG UNSIGNED VALUE 2048.
01 UR-K-CAN-FL         BINARY-LONG UNSIGNED VALUE 11.
01 UR-K-FILE-ALLOC     BINARY-LONG UNSIGNED VALUE 4294967295.
01 UR-K-OP-1           BINARY-SHORT UNSIGNED VALUE 1.
01 UR-K-OP-2           BINARY-SHORT UNSIGNED VALUE 2.
01 UR-K-OP-3           BINARY-SHORT UNSIGNED VALUE 3.
01 UR-K-OP-4           BINARY-SHORT UNSIGNED VALUE 4.
01 UR-K-OP-5           BINARY-SHORT UNSIGNED VALUE 5.
01 UR-K-OP-6           BINARY-SHORT UNSIGNED VALUE 6.
01 UR-K-OP-7           BINARY-SHORT UNSIGNED VALUE 7.
01 UR-UD-BOX.
   05 UR-UD-U64        BINARY-DOUBLE UNSIGNED.
01 UR-UD-PARTS REDEFINES UR-UD-BOX.
   05 UR-UD-CX         BINARY-SHORT UNSIGNED.
   05 UR-UD-OP         BINARY-CHAR UNSIGNED.
   05 UR-UD-PAD        BINARY-CHAR UNSIGNED.
   05 UR-UD-AUX        BINARY-SHORT UNSIGNED.
   05 UR-UD-GEN        BINARY-SHORT UNSIGNED.
01 UR-PARAMS.
   05 UP-SQ-ENTRIES    BINARY-LONG UNSIGNED.
   05 UP-CQ-ENTRIES    BINARY-LONG UNSIGNED.
   05 UP-FLAGS         BINARY-LONG UNSIGNED.
   05 UP-SQ-CPU        BINARY-LONG UNSIGNED.
   05 UP-SQ-IDLE       BINARY-LONG UNSIGNED.
   05 UP-FEATURES      BINARY-LONG UNSIGNED.
   05 UP-WQ-FD         BINARY-LONG UNSIGNED.
   05 UP-RESV          PIC X(12).
   05 UP-SQ-HEAD       BINARY-LONG UNSIGNED.
   05 UP-SQ-TAIL       BINARY-LONG UNSIGNED.
   05 UP-SQ-MASK       BINARY-LONG UNSIGNED.
   05 UP-SQ-ENT        BINARY-LONG UNSIGNED.
   05 UP-SQ-FLAGS      BINARY-LONG UNSIGNED.
   05 UP-SQ-DROPPED    BINARY-LONG UNSIGNED.
   05 UP-SQ-ARRAY      BINARY-LONG UNSIGNED.
   05 UP-SQ-RESV       PIC X(12).
   05 UP-CQ-HEAD       BINARY-LONG UNSIGNED.
   05 UP-CQ-TAIL       BINARY-LONG UNSIGNED.
   05 UP-CQ-MASK       BINARY-LONG UNSIGNED.
   05 UP-CQ-ENT        BINARY-LONG UNSIGNED.
   05 UP-CQ-OVERFLOW   BINARY-LONG UNSIGNED.
   05 UP-CQ-CQES       BINARY-LONG UNSIGNED.
   05 UP-CQ-FLAGS      BINARY-LONG UNSIGNED.
   05 UP-CQ-RESV       PIC X(12).
01 UR-RSRC-REG.
   05 URR-NR           BINARY-LONG UNSIGNED.
   05 URR-FLAGS        BINARY-LONG UNSIGNED.
   05 URR-RESV2        BINARY-DOUBLE UNSIGNED.
   05 URR-DATA         BINARY-DOUBLE UNSIGNED.
   05 URR-TAGS         BINARY-DOUBLE UNSIGNED.
01 UR-BUF-REG.
   05 UBR-RING-ADDR    BINARY-DOUBLE UNSIGNED.
   05 UBR-ENTRIES      BINARY-LONG UNSIGNED.
   05 UBR-BGID         BINARY-SHORT UNSIGNED.
   05 UBR-FLAGS        BINARY-SHORT UNSIGNED.
   05 UBR-RESV         PIC X(24).
01 UR-RSRC-UPD.
   05 URU-OFFSET       BINARY-LONG UNSIGNED.
   05 URU-RESV         BINARY-LONG UNSIGNED.
   05 URU-DATA         BINARY-DOUBLE UNSIGNED.
01 UR-CONN-TBL.
   05 UR-CONN OCCURS 8192 TIMES.
      10 U-HOLD        USAGE POINTER.
      10 U-GEN         BINARY-SHORT UNSIGNED.
      10 U-FLAGS.
         15 U-STATE    PIC X.
         15 U-SEND-ACT PIC X.
         15 U-RECV-ARM PIC X.
         15 U-PEND-CLS PIC X.
      10 U-FILLER      PIC X(2).
01 UR-PBUF-TBL.
   05 UR-PBUF-ENT      OCCURS 128 TIMES.
      10 UR-PBUF-ADDR  BINARY-DOUBLE UNSIGNED.
      10 UR-PBUF-PTR   REDEFINES UR-PBUF-ADDR USAGE POINTER.
      10 UR-PBUF-M1    BINARY-DOUBLE UNSIGNED.
01 UR-HFREE-TBL.
   05 UR-HFREE         USAGE POINTER OCCURS 256 TIMES.
01 UR-HFREE-TOP        BINARY-LONG VALUE 0.
01 UR-SBUF-TBL.
   05 UR-SBUF-ENT      OCCURS 1024 TIMES.
      10 UR-SBUF-BASE  BINARY-DOUBLE UNSIGNED.
      10 UR-SBUF-PTR   REDEFINES UR-SBUF-BASE USAGE POINTER.
      10 UR-SLEN       BINARY-LONG.
      10 UR-SOFF       BINARY-LONG.
01 UR-SFREE-TBL.
   05 UR-SFREE         BINARY-SHORT UNSIGNED OCCURS 1024 TIMES.
01 UR-SFREE-TOP        BINARY-LONG VALUE 0.
01 UR-BSBUF-TBL.
   05 UR-BSBUF-ENT     OCCURS 128 TIMES.
      10 UR-BSBUF-ADDR BINARY-DOUBLE UNSIGNED.
      10 UR-BSBUF-PTR  REDEFINES UR-BSBUF-ADDR USAGE POINTER.
      10 UR-BSLEN      BINARY-LONG.
      10 UR-BSOFF      BINARY-LONG.
01 UR-BSFREE-TBL.
   05 UR-BSFREE        BINARY-SHORT UNSIGNED OCCURS 128 TIMES.
01 UR-BSFREE-TOP       BINARY-LONG VALUE 0.
>>END-IF
>>ELSE
*> Packed 8-byte struct pollfd array; slot 1 is listener, 2..ACT-COUNT active clients.
01 POLL-AREA.
   05 POLL-ITEM        PIC X(8) OCCURS 8193 TIMES.
01 SLOT-RAW            PIC X(8).
01 SLOT-VIEW REDEFINES SLOT-RAW.
   03 SV-FD            BINARY-LONG.
   03 SV-EV            BINARY-SHORT UNSIGNED.
   03 SV-RV            BINARY-SHORT UNSIGNED.
01 ACT-COUNT           BINARY-LONG VALUE 1.
01 POLL-K              BINARY-LONG.
01 SWAP-FD             BINARY-LONG.
01 SWAP-CX             BINARY-LONG.
01 PNUM                BINARY-LONG.
01 TOUT                BINARY-LONG VALUE -1.
>>END-IF

*> Per-connection metadata indexed by CX = SOCK + 1.
*> On Linux only the lazy HOLD-AREA pointer sits in CONN-TABLE (8 bytes/fd),
*> while buffered lengths and closing state live inside HOLD-AREA itself.
01 CONN-TABLE.
>>IF LINUX DEFINED
   05 C-HOLD           USAGE POINTER OCCURS 65536 TIMES.
>>ELSE
   05 CONN OCCURS 65536 TIMES.
      10 C-HOLD        USAGE POINTER.
      10 C-PNUM        BINARY-LONG.
      10 FILLER        PIC X(4).
>>END-IF

01 SOCK                BINARY-LONG.
01 CX                  BINARY-LONG.

*> Shared request/response buffers.
*> REQ-WRAP overlays REQ so non-pipelined fallback requests (RPOS = 1) pass
*> directly to CALL "REPLY" with zero byte copies.
*> 16448 bytes gives 64 bytes of slack past RBUF-CAP (16384) for sentinel LF,
*> unrolled line scans, and fixed-size short slice copies.
01 REQ-WRAP.
   03 REQ-L            USAGE BINARY-LONG UNSIGNED.
   03 RBUF             PIC X(16448).
01 REQ REDEFINES REQ-WRAP.
   03 FILLER           USAGE BINARY-LONG UNSIGNED.
   03 REQ-B            PIC X(4096).
01 REQ2.
   03 REQ2-L           USAGE BINARY-LONG UNSIGNED.
   03 REQ2-B           PIC X(4096).
01 RSP.
   03 RSP-L            USAGE BINARY-LONG UNSIGNED.
   03 RSP-L-S REDEFINES RSP-L BINARY-LONG.
   03 RSP-B            PIC X(4096).
01 WBUF                PIC X(98304).

*> Slice ABI buffers for CALL "REPLY-AT": 4-byte unsigned length + payload.
*> Staggered by 64 bytes to avoid 4 KiB L1D set aliasing across active slices.
01 AT-METHOD.
   03 AT-METHOD-L      USAGE BINARY-LONG UNSIGNED.
   03 AT-METHOD-B      PIC X(4096).
01 AT-PAD-1            PIC X(64).
01 AT-TGT.
   03 AT-TGT-L         USAGE BINARY-LONG UNSIGNED.
   03 AT-TGT-B         PIC X(4096).
01 AT-PAD-2            PIC X(64).
01 AT-CT.
   03 AT-CT-L          USAGE BINARY-LONG UNSIGNED.
   03 AT-CT-B          PIC X(4096).
01 AT-PAD-3            PIC X(64).
01 AT-AA.
   03 AT-AA-L          USAGE BINARY-LONG UNSIGNED.
   03 AT-AA-B          PIC X(4096).
01 AT-PAD-4            PIC X(64).
01 AT-BODY.
   03 AT-BODY-L        USAGE BINARY-LONG UNSIGNED.
   03 AT-BODY-B        PIC X(4096).

*> I/O and batching state.
01 RLEN                BINARY-LONG.
01 RLEN-END            BINARY-LONG.
01 RPOS                BINARY-LONG.
01 WLEN                BINARY-LONG.
01 SENT                BINARY-LONG.
01 IO-LEN              BINARY-LONG.
01 KEEP-LEN            BINARY-LONG.
01 OUT-LEN             BINARY-LONG.
01 OUT-OFF             BINARY-LONG.
01 CONN-FLAGS.
   05 BLOCKED          PIC X.
   05 DEAD             PIC X.
   05 CLOSE-AFTER      PIC X.
   05 CONN-PAD         PIC X.
01 F-HAS-DATA          PIC X.

*> Generic HTTP/1.1 framing state (grouped for single-store init).
01 F-FLAG-GRP.
   05 F-STATE          PIC X.
   05 F-CLOSE          PIC X.
   05 F-KEEP           PIC X.
   05 F-HTTP10         PIC X.
   05 F-BAD-CL         PIC X.
   05 F-RL-DONE        PIC X.
   05 F-USE-FRAMED     PIC X.
   05 F-HAS-CL         PIC X.
01 F-ZERO-GRP.
   05 F-CLEN           BINARY-LONG.
   05 F-CLEN-U REDEFINES F-CLEN BINARY-LONG UNSIGNED.
   05 F-AA-COUNT       BINARY-LONG.
   05 F-M-LEN          BINARY-LONG.
   05 F-M-LEN-U REDEFINES F-M-LEN BINARY-LONG UNSIGNED.
   05 F-T-LEN          BINARY-LONG.
   05 F-T-LEN-U REDEFINES F-T-LEN BINARY-LONG UNSIGNED.
   05 F-CT-LEN         BINARY-LONG.
   05 F-CT-LEN-U REDEFINES F-CT-LEN BINARY-LONG UNSIGNED.
   05 F-AA-POS         BINARY-LONG.
   05 F-AA-LEN         BINARY-LONG.
   05 F-AA-LEN-U REDEFINES F-AA-LEN BINARY-LONG UNSIGNED.
01 F-NEED              BINARY-LONG.
01 F-NEED-U REDEFINES F-NEED BINARY-LONG UNSIGNED.
01 F-T-POS             BINARY-LONG.
01 F-CT-POS            BINARY-LONG.
01 P                   BINARY-LONG.
01 P-U REDEFINES P     BINARY-LONG UNSIGNED.
01 Q                   BINARY-LONG.
01 S                   BINARY-LONG.
01 I                   BINARY-LONG.
01 NAME-START          BINARY-LONG.
01 NAME-END            BINARY-LONG.
01 NAME-LEN            BINARY-LONG.
01 VAL-AT              BINARY-LONG.
01 VAL-END             BINARY-LONG.
01 NUM-VAL             BINARY-LONG.
01 NUM-TMP             BINARY-LONG.
01 DIG                 BINARY-LONG.
01 SAW                 BINARY-LONG.
01 HEAD-LEN            BINARY-LONG.
01 BODY-END            BINARY-LONG.
01 REM-LEN             BINARY-LONG.
01 BYTE-C              PIC X.
01 CH-X                PIC X.
01 CH-N REDEFINES CH-X BINARY-CHAR UNSIGNED.
01 NAME-BUF            PIC X(16).
01 CONN-BUF-V          PIC X(64).
01 CONN-VLEN           BINARY-LONG.
01 TALLY-N             BINARY-LONG.
01 UPPER-LETTERS       PIC X(26) VALUE "ABCDEFGHIJKLMNOPQRSTUVWXYZ".
01 LOWER-LETTERS       PIC X(26) VALUE "abcdefghijklmnopqrstuvwxyz".

LINKAGE SECTION.
01 SYS-ERRNO           BINARY-LONG BASED.
01 ENV-TEXT            PIC X(32) BASED.
01 HOLD-AREA.
   05 HOLD-IN-LEN      BINARY-LONG.
   05 HOLD-OUT-LEN     BINARY-LONG.
   05 HOLD-OUT-OFF     BINARY-LONG.
   05 HOLD-CLOSING     PIC X.
   05 FILLER           PIC X(3).
   05 HOLD-IN          PIC X(16384).
   05 HOLD-OUT         PIC X(98304).
>>IF LINUX DEFINED
>>IF ARM64 NOT DEFINED
01 UR-KSQ-TAIL         BINARY-LONG UNSIGNED BASED.
01 UR-KCQ-HEAD         BINARY-LONG UNSIGNED BASED.
01 UR-KCQ-TAIL         BINARY-LONG UNSIGNED BASED.
01 UR-KSQ-ARRAY-BLK BASED.
   05 UR-KSQ-ARR-ENT   BINARY-LONG UNSIGNED OCCURS 1024 TIMES.
01 UR-SQES-BLK BASED.
   05 UR-SQE OCCURS 1024 TIMES.
      10 SQE-HDR       BINARY-LONG UNSIGNED.
      10 SQE-FD        BINARY-LONG.
      10 SQE-OFF       BINARY-DOUBLE UNSIGNED.
      10 SQE-ADDR      BINARY-DOUBLE UNSIGNED.
      10 SQE-LEN       BINARY-LONG.
      10 SQE-OP-FLAGS  BINARY-LONG UNSIGNED.
      10 SQE-UD-CX     BINARY-SHORT UNSIGNED.
      10 SQE-UD-OPPAD  BINARY-SHORT UNSIGNED.
      10 SQE-UD-AUX    BINARY-SHORT UNSIGNED.
      10 SQE-UD-GEN    BINARY-SHORT UNSIGNED.
      10 SQE-TAIL0     BINARY-DOUBLE UNSIGNED.
      10 SQE-TAIL0-P REDEFINES SQE-TAIL0.
         15 SQE-BGID     BINARY-SHORT UNSIGNED.
         15 SQE-PERS     BINARY-SHORT UNSIGNED.
         15 SQE-FILE-IDX BINARY-LONG UNSIGNED.
      10 SQE-TAIL1     BINARY-DOUBLE UNSIGNED.
      10 SQE-TAIL2     BINARY-DOUBLE UNSIGNED.
01 UR-CQES-BLK BASED.
   05 UR-CQE OCCURS 4096 TIMES.
      10 CQE-UD        BINARY-DOUBLE UNSIGNED.
      10 CQE-RES       BINARY-LONG.
      10 CQE-FL-LO     BINARY-SHORT UNSIGNED.
      10 CQE-BID       BINARY-SHORT UNSIGNED.
01 UR-PBUF-RING-BLK BASED.
   05 UR-PB-ENT OCCURS 256 TIMES.
      10 PB-ADDR       BINARY-DOUBLE UNSIGNED.
      10 PB-LEN        BINARY-LONG UNSIGNED.
      10 PB-BID        BINARY-SHORT UNSIGNED.
      10 PB-RESV       BINARY-SHORT UNSIGNED.
01 UR-PBUF-VIEW        PIC X(4160) BASED.
01 UR-SBUF-REC BASED.
   05 UR-SBUF-L        USAGE BINARY-LONG UNSIGNED.
   05 UR-SBUF-L-S REDEFINES UR-SBUF-L BINARY-LONG.
   05 UR-SBUF-B        PIC X(380).
01 UR-BSBUF-VIEW       PIC X(4096) BASED.
01 RBUF-VIEW           PIC X(16448) BASED.
>>END-IF
>>END-IF

PROCEDURE DIVISION.
MAIN.
    CALL "signal" USING BY VALUE SIGPIPE BY VALUE SIG-IGN
        RETURNING CALL-RESULT
>>IF LINUX DEFINED
    MOVE "N" TO STOP-FLAG
>>IF ARM64 NOT DEFINED
    SET ADDRESS OF RBUF-VIEW TO ADDRESS OF RBUF
>>END-IF
    SET TERM-HANDLER TO ENTRY "muro_on_term"
    CALL "signal" USING BY VALUE SIGTERM BY VALUE TERM-HANDLER
        RETURNING CALL-RESULT
>>END-IF
    PERFORM CHOOSE-WORKERS
    DISPLAY "muro-http-cobol listening on 0.0.0.0:8080 workers " WORKERS
    PERFORM SPAWN-WORKERS
    PERFORM OPEN-LISTENER
>>IF LINUX DEFINED
>>IF ARM64 NOT DEFINED
    PERFORM UR-INIT
    IF UR-OK = "Y"
        PERFORM UR-EVENT-LOOP
        STOP RUN
    END-IF
>>END-IF
    PERFORM OPEN-EPOLL
>>ELSE
    PERFORM INIT-POLL
>>END-IF
    PERFORM EVENT-LOOP
    STOP RUN.

CHOOSE-WORKERS.
    CALL "getenv" USING BY REFERENCE ENV-NAME RETURNING ENV-PTR
    IF ENV-PTR NOT = NULL
        SET ADDRESS OF ENV-TEXT TO ENV-PTR
        MOVE ZERO TO WORKERS SAW
        PERFORM VARYING I FROM 1 BY 1 UNTIL I > 8
            MOVE ENV-TEXT(I:1) TO BYTE-C
            IF BYTE-C = X"00" OR BYTE-C = " "
                EXIT PERFORM
            END-IF
            IF BYTE-C < "0" OR BYTE-C > "9"
                MOVE ZERO TO SAW
                EXIT PERFORM
            END-IF
            MOVE BYTE-C TO CH-X
            MOVE ZERO TO DIG
            ADD CH-N TO DIG
            SUBTRACT 48 FROM DIG
            MOVE C-ONE TO SAW
            MOVE WORKERS TO NUM-TMP
            ADD NUM-TMP TO NUM-TMP
            ADD NUM-TMP TO NUM-TMP
            ADD WORKERS TO NUM-TMP
            ADD NUM-TMP TO NUM-TMP
            MOVE NUM-TMP TO WORKERS
            ADD DIG TO WORKERS
        END-PERFORM
        IF SAW = 1 AND WORKERS > 0
            EXIT PARAGRAPH
        END-IF
    END-IF
>>IF LINUX DEFINED
    MOVE LOW-VALUES TO CPU-MASK
    CALL "sched_getaffinity" USING BY VALUE 0 BY VALUE 128 BY REFERENCE CPU-MASK
        RETURNING CALL-RESULT
    MOVE ZERO TO WORKERS
    PERFORM VARYING MASK-I FROM 1 BY 1 UNTIL MASK-I > 128
        MOVE CPU-MASK(MASK-I:1) TO CH-X
        MOVE ZERO TO MASK-BYTE
        ADD CH-N TO MASK-BYTE
        PERFORM UNTIL MASK-BYTE = 0
            DIVIDE MASK-BYTE BY 2 GIVING MASK-BYTE REMAINDER MASK-BIT
            ADD MASK-BIT TO WORKERS
        END-PERFORM
    END-PERFORM
    IF WORKERS < 1
        MOVE C-ONE TO WORKERS
    END-IF
>>ELSE
    CALL "sysconf" USING BY VALUE SC-NPROC RETURNING CALL-RESULT
    MOVE CALL-INT TO WORKERS
    IF WORKERS < 1
        MOVE C-ONE TO WORKERS
    END-IF
    IF WORKERS > 32
        MOVE 32 TO WORKERS
    END-IF
>>END-IF
    .

SPAWN-WORKERS.
>>IF LINUX DEFINED
    PERFORM LOAD-CPU-LIST
    MOVE ZERO TO WORKER-IDX
>>END-IF
    MOVE C-ONE TO FORK-I
    PERFORM UNTIL FORK-I >= WORKERS
        CALL "fork" RETURNING FORK-PID
        IF FORK-PID = 0
>>IF LINUX DEFINED
            MOVE FORK-I TO WORKER-IDX
>>END-IF
            EXIT PERFORM
        END-IF
        IF FORK-PID < 0
            DISPLAY "fork failed" UPON SYSERR
            STOP RUN RETURNING 1
        END-IF
        ADD 1 TO FORK-I
    END-PERFORM
>>IF LINUX DEFINED
    PERFORM PIN-WORKER
>>END-IF
    .

>>IF LINUX DEFINED
LOAD-CPU-LIST.
    MOVE ZERO TO ALLOWED-CPUS
    MOVE LOW-VALUES TO CPU-MASK
    CALL "sched_getaffinity" USING BY VALUE 0 BY VALUE 128 BY REFERENCE CPU-MASK
        RETURNING CALL-RESULT
    IF CALL-INT < 0
        EXIT PARAGRAPH
    END-IF
    PERFORM VARYING MASK-I FROM 1 BY 1 UNTIL MASK-I > 128
        MOVE CPU-MASK(MASK-I:1) TO CH-X
        MOVE ZERO TO MASK-BYTE
        ADD CH-N TO MASK-BYTE
        MOVE C-ONE TO PIN-BIT-VAL
        PERFORM VARYING PIN-BIT-I FROM 0 BY 1 UNTIL PIN-BIT-I >= 8 OR MASK-BYTE = 0
            DIVIDE MASK-BYTE BY 2 GIVING MASK-BYTE REMAINDER MASK-BIT
            IF MASK-BIT = 1 AND ALLOWED-CPUS < 1024
                ADD 1 TO ALLOWED-CPUS
                MOVE MASK-I TO CPU-BYTE-IDX(ALLOWED-CPUS)
                MOVE PIN-BIT-VAL TO CPU-BIT-VAL(ALLOWED-CPUS)
            END-IF
            ADD PIN-BIT-VAL TO PIN-BIT-VAL
        END-PERFORM
    END-PERFORM.

PIN-WORKER.
    IF ALLOWED-CPUS <= 0
        EXIT PARAGRAPH
    END-IF
    DIVIDE WORKER-IDX BY ALLOWED-CPUS GIVING PIN-QUOT REMAINDER PIN-SLOT
    ADD 1 TO PIN-SLOT
    MOVE LOW-VALUES TO PIN-MASK
    MOVE CPU-BYTE-IDX(PIN-SLOT) TO MASK-I
    MOVE CPU-BIT-VAL(PIN-SLOT) TO PIN-BYTE-N
    MOVE PIN-BYTE-X TO PIN-MASK(MASK-I:1)
    CALL "sched_setaffinity" USING BY VALUE 0 BY VALUE 128 BY REFERENCE PIN-MASK
        RETURNING CALL-RESULT.
>>END-IF

OPEN-LISTENER.
>>IF LINUX DEFINED
    CALL "__errno_location" RETURNING ERRNO-PTR
    SET ADDRESS OF SYS-ERRNO TO ERRNO-PTR
    CALL "socket" USING BY VALUE AF-INET BY VALUE SOCK-STREAM-NB BY VALUE 0
        RETURNING CALL-RESULT
>>ELSE
    CALL "__error" RETURNING ERRNO-PTR
    SET ADDRESS OF SYS-ERRNO TO ERRNO-PTR
    CALL "socket" USING BY VALUE AF-INET BY VALUE SOCK-STREAM BY VALUE 0
        RETURNING CALL-RESULT
>>END-IF
    IF CALL-INT < 0
        DISPLAY "socket failed " SYS-ERRNO UPON SYSERR
        STOP RUN RETURNING 1
    END-IF
    MOVE CALL-INT TO LFD
    CALL "setsockopt" USING BY VALUE LFD BY VALUE SOL-SOCKET
        BY VALUE SO-REUSEADDR BY REFERENCE OPT-ONE BY VALUE 4
        RETURNING CALL-RESULT
    CALL "setsockopt" USING BY VALUE LFD BY VALUE SOL-SOCKET
        BY VALUE SO-REUSEPORT BY REFERENCE OPT-ONE BY VALUE 4
        RETURNING CALL-RESULT
    CALL "setsockopt" USING BY VALUE LFD BY VALUE IPPROTO-TCP
        BY VALUE TCP-NODELAY BY REFERENCE OPT-ONE BY VALUE 4
        RETURNING CALL-RESULT
>>IF LINUX DEFINED
    CALL "setsockopt" USING BY VALUE LFD BY VALUE IPPROTO-TCP
        BY VALUE TCP-DEFER-ACCEPT BY REFERENCE OPT-ONE BY VALUE 4
        RETURNING CALL-RESULT
>>END-IF
    CALL "bind" USING BY VALUE LFD BY REFERENCE LISTEN-ADDR BY VALUE 16
        RETURNING CALL-RESULT
    IF CALL-INT < 0
        DISPLAY "bind failed " SYS-ERRNO UPON SYSERR
        STOP RUN RETURNING 1
    END-IF
    CALL "listen" USING BY VALUE LFD BY VALUE BACKLOG RETURNING CALL-RESULT
    IF CALL-INT < 0
        DISPLAY "listen failed " SYS-ERRNO UPON SYSERR
        STOP RUN RETURNING 1
    END-IF
>>IF LINUX NOT DEFINED
    CALL "muro_nonblock" USING BY VALUE LFD RETURNING CALL-RESULT
    IF CALL-INT < 0
        DISPLAY "nonblock failed" UPON SYSERR
        STOP RUN RETURNING 1
    END-IF
>>END-IF
    .

>>IF LINUX DEFINED
OPEN-EPOLL.
    CALL "epoll_create1" USING BY VALUE 0 RETURNING CALL-RESULT
    IF CALL-INT < 0
        DISPLAY "epoll_create1 failed" UPON SYSERR
        STOP RUN RETURNING 1
    END-IF
    MOVE CALL-INT TO EP-FD
    MOVE LFD TO IN-EVENT-FD
    CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-ADD
        BY VALUE LFD BY REFERENCE IN-EVENT RETURNING CALL-RESULT
    IF CALL-INT < 0
        DISPLAY "epoll_ctl failed" UPON SYSERR
        STOP RUN RETURNING 1
    END-IF.
>>ELSE
INIT-POLL.
    MOVE LFD TO SV-FD
    MOVE POLLIN TO SV-EV
    MOVE ZERO TO SV-RV
    MOVE SLOT-RAW TO POLL-ITEM(1)
    MOVE C-ONE TO ACT-COUNT.
>>END-IF

EVENT-LOOP.
>>IF LINUX DEFINED
    PERFORM UNTIL STOP-FLAG = "Y"
>>IF ARM64 DEFINED
        CALL "syscall" USING BY VALUE SYS-EPOLL-PWAIT BY VALUE EP-FD
            BY REFERENCE EV-LIST BY VALUE MAX-EVENTS BY VALUE C-NEG-ONE
            BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
        CALL "syscall" USING BY VALUE SYS-EPOLL-WAIT BY VALUE EP-FD
            BY REFERENCE EV-LIST BY VALUE MAX-EVENTS BY VALUE C-NEG-ONE
            RETURNING CALL-RESULT
>>END-IF
        MOVE CALL-INT TO NEV
        IF NEV < 0
            EXIT PERFORM CYCLE
        END-IF
        PERFORM VARYING EV-I FROM C-ONE BY 1 UNTIL EV-I > NEV
            MOVE EV-FD(EV-I) TO SOCK
            MOVE "Y" TO SOCK-IN-EP
            IF SOCK = LFD
                *> Accept one waiting connection and read its first request
                *> immediately (TCP_DEFER_ACCEPT delivers data with accept)
                *> before adding to epoll.
                CALL "syscall" USING BY VALUE SYS-ACCEPT4 BY VALUE LFD
                    BY VALUE 0 BY VALUE 0 BY VALUE SOCK-NONBLOCK RETURNING CALL-RESULT
                MOVE CALL-INT TO NFD
                IF NFD < 0
                    EXIT PERFORM CYCLE
                END-IF
                IF NFD >= MAX-FDS
                    CALL "syscall" USING BY VALUE SYS-CLOSE BY VALUE NFD RETURNING CALL-RESULT
                    EXIT PERFORM CYCLE
                END-IF
                MOVE NFD TO SOCK
                MOVE "N" TO SOCK-IN-EP
            ELSE
                *> Close reset/errored sockets directly from epoll flags without
                *> spending a recvfrom syscall that would fail with ECONNRESET.
                IF EV-MASK(EV-I) >= 8
                    MOVE SOCK TO CX
                    ADD 1 TO CX
                    PERFORM CLOSE-CONNECTION
                    EXIT PERFORM CYCLE
                END-IF
            END-IF
            MOVE SOCK TO CX
            ADD 1 TO CX
            MOVE "Y" TO F-HAS-DATA
            IF C-HOLD(CX) = NULL
                CALL "syscall" USING BY VALUE SYS-RECVFROM BY VALUE SOCK
                    BY REFERENCE RBUF BY VALUE RBUF-CAP
                    BY VALUE 0 BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
                IF CALL-INT <= 0
                    IF CALL-INT < 0 AND (SYS-ERRNO = E-AGAIN OR SYS-ERRNO = E-INTR)
                        MOVE "N" TO F-HAS-DATA
                    ELSE
                        PERFORM CLOSE-CONNECTION
                        MOVE "N" TO F-HAS-DATA
                    END-IF
                ELSE
                    MOVE CALL-INT TO RLEN
                    MOVE RLEN TO RLEN-END
                    ADD 1 TO RLEN-END
                    MOVE ALL-LF-16 TO RBUF(RLEN-END:16)
                    MOVE C-ONE TO RPOS
                END-IF
            ELSE
                PERFORM HANDLE-HELD-CONN
            END-IF
>>ELSE
    PERFORM FOREVER
        CALL "poll" USING BY REFERENCE POLL-AREA BY VALUE ACT-COUNT
            BY VALUE TOUT RETURNING CALL-RESULT
        IF CALL-INT > 0
            MOVE POLL-ITEM(1) TO SLOT-RAW
            IF SV-RV NOT = 0
                PERFORM ACCEPT-ALL-POLL
            END-IF
            MOVE ACT-COUNT TO POLL-K
            PERFORM UNTIL POLL-K < 2
                MOVE POLL-ITEM(POLL-K) TO SLOT-RAW
                IF SV-RV NOT = 0
                    MOVE SV-FD TO SOCK
                    MOVE SOCK TO CX
                    ADD 1 TO CX
                    MOVE "Y" TO F-HAS-DATA
                    IF C-HOLD(CX) = NULL
                        CALL "recv" USING BY VALUE SOCK BY REFERENCE RBUF
                            BY VALUE RBUF-CAP BY VALUE 0 RETURNING CALL-RESULT
                        IF CALL-INT <= 0
                            IF CALL-INT < 0 AND (SYS-ERRNO = E-AGAIN OR SYS-ERRNO = E-INTR)
                                MOVE "N" TO F-HAS-DATA
                            ELSE
                                PERFORM CLOSE-CONNECTION
                                MOVE "N" TO F-HAS-DATA
                            END-IF
                        ELSE
                            MOVE CALL-INT TO RLEN
                            MOVE RLEN TO RLEN-END
                            ADD 1 TO RLEN-END
                            MOVE ALL-LF-16 TO RBUF(RLEN-END:16)
                            MOVE C-ONE TO RPOS
                        END-IF
                    ELSE
                        PERFORM HANDLE-HELD-CONN
                    END-IF
>>END-IF
            IF F-HAS-DATA = "Y"
                *> Generic HTTP/1.1 framing loop; every request is answered by
                *> Muro-emitted COBOL in core/htcpcp.cob.
                MOVE ZERO TO WLEN
                MOVE "NNNN" TO CONN-FLAGS
                PERFORM UNTIL RPOS > RLEN
                    IF WLEN > WBUF-ROOM
                        PERFORM SEND-WBUF
                        IF BLOCKED = "Y" OR DEAD = "Y"
                            EXIT PERFORM
                        END-IF
                    END-IF
                    MOVE "INNNNNYN" TO F-FLAG-GRP
                    MOVE LOW-VALUES TO F-ZERO-GRP
                    MOVE RPOS TO F-CT-POS F-AA-POS
                    MOVE RPOS TO P
                    *> 1. Generic HTTP/1.1 request line: METHOD SP TARGET SP VERSION CRLF.
                    PERFORM FOREVER
                        IF RBUF(P:1) <= " "
                            EXIT PERFORM
                        END-IF
                        IF RBUF(P + 1:1) <= " "
                            ADD 1 TO P
                            EXIT PERFORM
                        END-IF
                        IF RBUF(P + 2:1) <= " "
                            ADD 2 TO P
                            EXIT PERFORM
                        END-IF
                        IF RBUF(P + 3:1) <= " "
                            ADD 3 TO P
                            EXIT PERFORM
                        END-IF
                        IF RBUF(P + 4:1) <= " "
                            ADD 4 TO P
                            EXIT PERFORM
                        END-IF
                        IF RBUF(P + 5:1) <= " "
                            ADD 5 TO P
                            EXIT PERFORM
                        END-IF
                        IF RBUF(P + 6:1) <= " "
                            ADD 6 TO P
                            EXIT PERFORM
                        END-IF
                        IF RBUF(P + 7:1) <= " "
                            ADD 7 TO P
                            EXIT PERFORM
                        END-IF
                        ADD 8 TO P
                    END-PERFORM
                    IF P > RLEN
                        PERFORM CHECK-HEAD-LIMIT
                        MOVE "Y" TO F-RL-DONE
                    ELSE
                        IF RBUF(P:1) NOT = " "
                            MOVE "N" TO F-USE-FRAMED
                            IF RBUF(P:1) NOT = X"0A"
                                PERFORM UNTIL RBUF(P:1) = X"0A"
                                    ADD 1 TO P
                                END-PERFORM
                            END-IF
                            IF P > RLEN
                                PERFORM CHECK-HEAD-LIMIT
                            ELSE
                                ADD 1 TO P
                                MOVE "R" TO F-STATE
                            END-IF
                            MOVE "Y" TO F-RL-DONE
                        ELSE
                            MOVE P TO F-M-LEN
                            SUBTRACT RPOS FROM F-M-LEN
                            ADD 1 TO P
                        END-IF
                    END-IF
                    IF F-RL-DONE = "N"
                        MOVE P TO F-T-POS
                        PERFORM FOREVER
                            IF RBUF(P:1) <= " "
                                EXIT PERFORM
                            END-IF
                            IF RBUF(P + 1:1) <= " "
                                ADD 1 TO P
                                EXIT PERFORM
                            END-IF
                            IF RBUF(P + 2:1) <= " "
                                ADD 2 TO P
                                EXIT PERFORM
                            END-IF
                            IF RBUF(P + 3:1) <= " "
                                ADD 3 TO P
                                EXIT PERFORM
                            END-IF
                            IF RBUF(P + 4:1) <= " "
                                ADD 4 TO P
                                EXIT PERFORM
                            END-IF
                            IF RBUF(P + 5:1) <= " "
                                ADD 5 TO P
                                EXIT PERFORM
                            END-IF
                            IF RBUF(P + 6:1) <= " "
                                ADD 6 TO P
                                EXIT PERFORM
                            END-IF
                            IF RBUF(P + 7:1) <= " "
                                ADD 7 TO P
                                EXIT PERFORM
                            END-IF
                            ADD 8 TO P
                        END-PERFORM
                        IF RBUF(P:1) NOT = " " AND RBUF(P:1) NOT = X"0A"
                            PERFORM UNTIL RBUF(P:1) = " " OR RBUF(P:1) = X"0A"
                                ADD 1 TO P
                            END-PERFORM
                        END-IF
                        IF P > RLEN
                            PERFORM CHECK-HEAD-LIMIT
                        ELSE
                            MOVE P TO F-T-LEN
                            SUBTRACT F-T-POS FROM F-T-LEN
                            IF RBUF(P:1) = X"0A"
                                MOVE "N" TO F-USE-FRAMED
                                ADD 1 TO P
                                MOVE "R" TO F-STATE
                            ELSE
                                ADD 1 TO P
                                IF RBUF(P:8) = "HTTP/1.1" AND RBUF(P + 8:2) = X"0D0A"
                                    ADD 10 TO P
                                    IF P > RLEN-END
                                        PERFORM CHECK-HEAD-LIMIT
                                    ELSE
                                        MOVE "R" TO F-STATE
                                    END-IF
                                ELSE
                                    IF RBUF(P:8) = "HTTP/1.0" AND RBUF(P + 8:2) = X"0D0A"
                                        MOVE "Y" TO F-HTTP10
                                        ADD 10 TO P
                                        IF P > RLEN-END
                                            PERFORM CHECK-HEAD-LIMIT
                                        ELSE
                                            MOVE "R" TO F-STATE
                                        END-IF
                                    ELSE
                                        PERFORM UNTIL RBUF(P:1) = X"0A"
                                            ADD 1 TO P
                                        END-PERFORM
                                        IF P > RLEN
                                            PERFORM CHECK-HEAD-LIMIT
                                        ELSE
                                            MOVE P TO Q
                                            IF Q > RPOS AND RBUF(Q - 1:1) = X"0D"
                                                SUBTRACT 1 FROM Q
                                            END-IF
                                            MOVE Q TO S
                                            SUBTRACT RPOS FROM S
                                            IF S >= 8
                                                SUBTRACT 8 FROM Q
                                                IF RBUF(Q:8) = "HTTP/1.0"
                                                    MOVE "Y" TO F-HTTP10
                                                END-IF
                                            END-IF
                                            ADD 1 TO P
                                            IF P > RLEN-END
                                                PERFORM CHECK-HEAD-LIMIT
                                            ELSE
                                                MOVE "R" TO F-STATE
                                            END-IF
                                        END-IF
                                    END-IF
                                END-IF
                            END-IF
                        END-IF
                    END-IF
                    *> 2. Generic HTTP/1.1 header scan until blank line (CRLF or LF).
                    *> Sentinel ALL-LF-16 at RBUF(RLEN-END:16) bounds every scan so
                    *> end-of-buffer is caught once inside WHEN X"0A" without a
                    *> per-header P > RLEN check.
                    IF F-STATE = "R"
                        PERFORM FOREVER
                            EVALUATE RBUF(P:1)
                                WHEN X"0D"
                                    IF P >= RLEN
                                        PERFORM CHECK-HEAD-LIMIT
                                        EXIT PERFORM
                                    END-IF
                                    IF RBUF(P + 1:1) = X"0A"
                                        ADD 2 TO P
                                        MOVE "H" TO F-STATE
                                        EXIT PERFORM
                                    END-IF
                                    ADD 1 TO P
                                    PERFORM UNTIL RBUF(P:1) = X"0A"
                                        ADD 1 TO P
                                    END-PERFORM
                                    ADD 1 TO P
                                WHEN X"0A"
                                    IF P > RLEN
                                        PERFORM CHECK-HEAD-LIMIT
                                        EXIT PERFORM
                                    END-IF
                                    ADD 1 TO P
                                    MOVE "H" TO F-STATE
                                    EXIT PERFORM
                                WHEN "C"
                                    IF RBUF(P:8) = "Content-"
                                        IF RBUF(P + 5:8) = "nt-Type:"
                                            ADD 13 TO P
                                            IF RBUF(P:1) = " "
                                                ADD 1 TO P
                                            END-IF
                                            MOVE P TO F-CT-POS
                                            PERFORM FOREVER
                                                IF RBUF(P:1) = X"0A"
                                                    EXIT PERFORM
                                                END-IF
                                                IF RBUF(P + 1:1) = X"0A"
                                                    ADD 1 TO P
                                                    EXIT PERFORM
                                                END-IF
                                                IF RBUF(P + 2:1) = X"0A"
                                                    ADD 2 TO P
                                                    EXIT PERFORM
                                                END-IF
                                                IF RBUF(P + 3:1) = X"0A"
                                                    ADD 3 TO P
                                                    EXIT PERFORM
                                                END-IF
                                                IF RBUF(P + 4:1) = X"0A"
                                                    ADD 4 TO P
                                                    EXIT PERFORM
                                                END-IF
                                                IF RBUF(P + 5:1) = X"0A"
                                                    ADD 5 TO P
                                                    EXIT PERFORM
                                                END-IF
                                                IF RBUF(P + 6:1) = X"0A"
                                                    ADD 6 TO P
                                                    EXIT PERFORM
                                                END-IF
                                                IF RBUF(P + 7:1) = X"0A"
                                                    ADD 7 TO P
                                                    EXIT PERFORM
                                                END-IF
                                                ADD 8 TO P
                                            END-PERFORM
                                            MOVE P TO F-CT-LEN
                                            IF P > F-CT-POS AND RBUF(P - 1:1) = X"0D"
                                                SUBTRACT 1 FROM F-CT-LEN
                                            END-IF
                                            SUBTRACT F-CT-POS FROM F-CT-LEN
                                            ADD 1 TO P
                                        ELSE
                                            IF RBUF(P + 7:8) = "-Length:"
                                                ADD 15 TO P
                                                IF RBUF(P:1) = " "
                                                    ADD 1 TO P
                                                END-IF
                                                IF RBUF(P:1) >= "0" AND RBUF(P:1) <= "9"
                                                   AND RBUF(P + 1:2) = X"0D0A"
                                                    MOVE RBUF(P:1) TO CH-X
                                                    MOVE ZERO TO NUM-VAL
                                                    ADD CH-N TO NUM-VAL
                                                    SUBTRACT 48 FROM NUM-VAL
                                                    ADD 3 TO P
                                                    IF P <= RLEN-END
                                                        IF F-HAS-CL = "Y" AND F-CLEN NOT = NUM-VAL
                                                            MOVE "B" TO F-STATE
                                                            EXIT PERFORM
                                                        ELSE
                                                            MOVE NUM-VAL TO F-CLEN
                                                            MOVE "Y" TO F-HAS-CL
                                                        END-IF
                                                    END-IF
                                                ELSE
                                                    PERFORM PARSE-CL-VAL-SLOW
                                                    IF F-BAD-CL = "Y"
                                                        MOVE "B" TO F-STATE
                                                        EXIT PERFORM
                                                    END-IF
                                                END-IF
                                            ELSE
                                                PERFORM PARSE-HEADER-CI
                                                IF F-BAD-CL = "Y"
                                                    MOVE "B" TO F-STATE
                                                    EXIT PERFORM
                                                END-IF
                                            END-IF
                                        END-IF
                                    ELSE
                                        IF RBUF(P:8) = "Connecti"
                                           AND RBUF(P + 3:8) = "nection:"
                                            ADD 11 TO P
                                            PERFORM PARSE-CONN-VAL
                                        ELSE
                                            PERFORM PARSE-HEADER-CI
                                            IF F-BAD-CL = "Y"
                                                MOVE "B" TO F-STATE
                                                EXIT PERFORM
                                            END-IF
                                        END-IF
                                    END-IF
                                WHEN "A"
                                    IF RBUF(P:8) = "Accept-A"
                                       AND RBUF(P + 8:8) = "dditions"
                                       AND RBUF(P + 16:1) = ":"
                                        ADD 17 TO P
                                        IF RBUF(P:1) = " "
                                            ADD 1 TO P
                                        END-IF
                                        ADD 1 TO F-AA-COUNT
                                        MOVE P TO F-AA-POS
                                        PERFORM FOREVER
                                            IF RBUF(P:1) = X"0A"
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF(P + 1:1) = X"0A"
                                                ADD 1 TO P
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF(P + 2:1) = X"0A"
                                                ADD 2 TO P
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF(P + 3:1) = X"0A"
                                                ADD 3 TO P
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF(P + 4:1) = X"0A"
                                                ADD 4 TO P
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF(P + 5:1) = X"0A"
                                                ADD 5 TO P
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF(P + 6:1) = X"0A"
                                                ADD 6 TO P
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF(P + 7:1) = X"0A"
                                                ADD 7 TO P
                                                EXIT PERFORM
                                            END-IF
                                            ADD 8 TO P
                                        END-PERFORM
                                        MOVE P TO F-AA-LEN
                                        IF P > F-AA-POS AND RBUF(P - 1:1) = X"0D"
                                            SUBTRACT 1 FROM F-AA-LEN
                                        END-IF
                                        SUBTRACT F-AA-POS FROM F-AA-LEN
                                        ADD 1 TO P
                                    ELSE
                                        PERFORM PARSE-HEADER-CI
                                        IF F-BAD-CL = "Y"
                                            MOVE "B" TO F-STATE
                                            EXIT PERFORM
                                        END-IF
                                    END-IF
                                WHEN "c"
                                    PERFORM PARSE-HEADER-CI
                                    IF F-BAD-CL = "Y"
                                        MOVE "B" TO F-STATE
                                        EXIT PERFORM
                                    END-IF
                                WHEN "a"
                                    PERFORM PARSE-HEADER-CI
                                    IF F-BAD-CL = "Y"
                                        MOVE "B" TO F-STATE
                                        EXIT PERFORM
                                    END-IF
                                WHEN " "
                                    PERFORM PARSE-HEADER-CI
                                    IF F-BAD-CL = "Y"
                                        MOVE "B" TO F-STATE
                                        EXIT PERFORM
                                    END-IF
                                WHEN X"09"
                                    PERFORM PARSE-HEADER-CI
                                    IF F-BAD-CL = "Y"
                                        MOVE "B" TO F-STATE
                                        EXIT PERFORM
                                    END-IF
                                WHEN OTHER
                                    *> Skip any other header (Host, User-Agent, X-*, etc.) uniformly.
                                    ADD 1 TO P
                                    PERFORM FOREVER
                                        IF RBUF(P:1) = X"0A"
                                            EXIT PERFORM
                                        END-IF
                                        IF RBUF(P + 1:1) = X"0A"
                                            ADD 1 TO P
                                            EXIT PERFORM
                                        END-IF
                                        IF RBUF(P + 2:1) = X"0A"
                                            ADD 2 TO P
                                            EXIT PERFORM
                                        END-IF
                                        IF RBUF(P + 3:1) = X"0A"
                                            ADD 3 TO P
                                            EXIT PERFORM
                                        END-IF
                                        IF RBUF(P + 4:1) = X"0A"
                                            ADD 4 TO P
                                            EXIT PERFORM
                                        END-IF
                                        IF RBUF(P + 5:1) = X"0A"
                                            ADD 5 TO P
                                            EXIT PERFORM
                                        END-IF
                                        IF RBUF(P + 6:1) = X"0A"
                                            ADD 6 TO P
                                            EXIT PERFORM
                                        END-IF
                                        IF RBUF(P + 7:1) = X"0A"
                                            ADD 7 TO P
                                            EXIT PERFORM
                                        END-IF
                                        ADD 8 TO P
                                    END-PERFORM
                                    ADD 1 TO P
                            END-EVALUATE
                        END-PERFORM
                    END-IF
                    IF F-STATE NOT = "H"
                        IF F-STATE = "B"
                            PERFORM CALL-BAD-FRAME-WBUF
                            MOVE "Y" TO CLOSE-AFTER
                        END-IF
                        EXIT PERFORM
                    END-IF
                    MOVE P TO F-NEED
                    SUBTRACT RPOS FROM F-NEED
                    ADD F-CLEN TO F-NEED
                    IF F-NEED > SLICE-CAP OR F-NEED < 1
                        PERFORM CALL-BAD-FRAME-WBUF
                        MOVE "Y" TO CLOSE-AFTER
                        EXIT PERFORM
                    END-IF
                    MOVE P TO BODY-END
                    ADD F-CLEN TO BODY-END
                    IF BODY-END > RLEN-END
                        EXIT PERFORM
                    END-IF
                    IF F-HTTP10 = "Y" AND F-KEEP = "N"
                        MOVE "Y" TO F-CLOSE
                    END-IF
                    *> 3. Dispatch every framed request to Muro-emitted COBOL.
                    *> Short slices use fixed-width block copies (exact length in AT-*-L);
                    *> RBUF has 64 bytes of trailing slack past RBUF-CAP.
                    IF F-USE-FRAMED = "Y" AND F-AA-COUNT <= 1
                        MOVE F-M-LEN-U TO AT-METHOD-L
                        IF F-M-LEN <= 8
                            MOVE RBUF(RPOS:8) TO AT-METHOD-B(1:8)
                        ELSE
                            MOVE RBUF(RPOS:F-M-LEN) TO AT-METHOD-B(1:F-M-LEN)
                        END-IF
                        MOVE F-T-LEN-U TO AT-TGT-L
                        IF F-T-LEN <= 64
                            MOVE RBUF(F-T-POS:64) TO AT-TGT-B(1:64)
                        ELSE
                            MOVE RBUF(F-T-POS:F-T-LEN) TO AT-TGT-B(1:F-T-LEN)
                        END-IF
                        MOVE F-CT-LEN-U TO AT-CT-L
                        IF F-CT-LEN <= 32
                            MOVE RBUF(F-CT-POS:32) TO AT-CT-B(1:32)
                        ELSE
                            MOVE RBUF(F-CT-POS:F-CT-LEN) TO AT-CT-B(1:F-CT-LEN)
                        END-IF
                        MOVE F-AA-LEN-U TO AT-AA-L
                        IF F-AA-LEN <= 64
                            MOVE RBUF(F-AA-POS:64) TO AT-AA-B(1:64)
                        ELSE
                            MOVE RBUF(F-AA-POS:F-AA-LEN) TO AT-AA-B(1:F-AA-LEN)
                        END-IF
                        MOVE F-CLEN-U TO AT-BODY-L
                        IF F-CLEN <= 8
                            MOVE RBUF(P:8) TO AT-BODY-B(1:8)
                        ELSE
                            MOVE RBUF(P:F-CLEN) TO AT-BODY-B(1:F-CLEN)
                        END-IF
                        CALL "REPLY-AT" USING BY REFERENCE
                            AT-METHOD AT-TGT AT-CT AT-AA AT-BODY RSP
                    ELSE
                        PERFORM CALL-REPLY-FULL
                    END-IF
                    ADD F-NEED TO RPOS
                    IF F-CLOSE = "Y"
                        MOVE "Y" TO CLOSE-AFTER
                    END-IF
                    *> 4. Send single responses straight from RSP-B; batch pipelined responses in WBUF.
                    IF WLEN = 0 AND (RPOS > RLEN OR CLOSE-AFTER = "Y")
                        IF RSP-L-S > 0
>>IF LINUX DEFINED
                            CALL "syscall" USING BY VALUE SYS-SENDTO BY VALUE SOCK
                                BY REFERENCE RSP-B BY VALUE RSP-L-S BY VALUE MSG-NOSIGNAL
                                BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
                            CALL "send" USING BY VALUE SOCK BY REFERENCE RSP-B
                                BY VALUE RSP-L-S BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
                            IF CALL-INT NOT = RSP-L-S
                                PERFORM FINISH-SEND-RSP
                            END-IF
                        END-IF
                        EXIT PERFORM
                    ELSE
                        IF RSP-L-S > 0
                            MOVE RSP-B(1:RSP-L-S) TO WBUF(WLEN + 1:RSP-L-S)
                            ADD RSP-L-S TO WLEN
                        END-IF
                        IF CLOSE-AFTER = "Y"
                            EXIT PERFORM
                        END-IF
                    END-IF
                END-PERFORM
                IF CONN-FLAGS NOT = "NNNN" OR RPOS <= RLEN OR WLEN > 0
                    PERFORM FINISH-CONN-SLOW
                END-IF
            END-IF
>>IF LINUX DEFINED
            IF SOCK-IN-EP = "N"
                MOVE SOCK TO IN-EVENT-FD
                CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-ADD
                    BY VALUE SOCK BY REFERENCE IN-EVENT RETURNING CALL-RESULT
                IF CALL-INT < 0
                    PERFORM CLOSE-CONNECTION
                END-IF
            END-IF
        END-PERFORM
    END-PERFORM.
>>ELSE
                END-IF
                SUBTRACT 1 FROM POLL-K
            END-PERFORM
        END-IF
    END-PERFORM.

ACCEPT-ALL-POLL.
    PERFORM FOREVER
        CALL "accept" USING BY VALUE LFD BY VALUE 0 BY VALUE 0
            RETURNING CALL-RESULT
        MOVE CALL-INT TO NFD
        IF NFD < 0
            EXIT PERFORM
        END-IF
        IF NFD >= MAX-FDS OR ACT-COUNT >= MAX-POLL
            CALL "close" USING BY VALUE NFD RETURNING CALL-RESULT
        ELSE
            CALL "muro_nonblock" USING BY VALUE NFD RETURNING CALL-RESULT
            IF CALL-INT < 0
                CALL "close" USING BY VALUE NFD RETURNING CALL-RESULT
            ELSE
                CALL "setsockopt" USING BY VALUE NFD BY VALUE IPPROTO-TCP
                    BY VALUE TCP-NODELAY BY REFERENCE OPT-ONE BY VALUE 4
                    RETURNING CALL-RESULT
                ADD 1 TO ACT-COUNT
                MOVE NFD TO SV-FD
                MOVE POLLIN TO SV-EV
                MOVE ZERO TO SV-RV
                MOVE SLOT-RAW TO POLL-ITEM(ACT-COUNT)
                MOVE NFD TO CX
                ADD 1 TO CX
                MOVE ACT-COUNT TO C-PNUM(CX)
            END-IF
        END-IF
    END-PERFORM.
>>END-IF

*> -- Cold I/O and connection lifecycle helpers ----------------------------
>>IF LINUX DEFINED
WATCH-IN.
    MOVE SOCK TO IN-EVENT-FD
    CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-MOD
        BY VALUE SOCK BY REFERENCE IN-EVENT RETURNING CALL-RESULT.

WATCH-OUT.
    MOVE SOCK TO OUT-EVENT-FD
    IF SOCK-IN-EP = "N"
        CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-ADD
            BY VALUE SOCK BY REFERENCE OUT-EVENT RETURNING CALL-RESULT
        MOVE "Y" TO SOCK-IN-EP
        IF CALL-INT < 0
            MOVE "Y" TO DEAD
        END-IF
    ELSE
        CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-MOD
            BY VALUE SOCK BY REFERENCE OUT-EVENT RETURNING CALL-RESULT
    END-IF.
>>ELSE
WATCH-IN.
    MOVE C-PNUM(CX) TO PNUM
    IF PNUM > 1
        MOVE SOCK TO SV-FD
        MOVE POLLIN TO SV-EV
        MOVE ZERO TO SV-RV
        MOVE SLOT-RAW TO POLL-ITEM(PNUM)
    END-IF.

WATCH-OUT.
    MOVE C-PNUM(CX) TO PNUM
    IF PNUM > 1
        MOVE SOCK TO SV-FD
        MOVE POLLOUT TO SV-EV
        MOVE ZERO TO SV-RV
        MOVE SLOT-RAW TO POLL-ITEM(PNUM)
    END-IF.
>>END-IF

HANDLE-HELD-CONN.
    MOVE "N" TO F-HAS-DATA
    SET ADDRESS OF HOLD-AREA TO C-HOLD(CX)
    IF HOLD-OUT-LEN > 0
        MOVE HOLD-OUT-LEN TO OUT-LEN
        MOVE HOLD-OUT-OFF TO OUT-OFF
        PERFORM UNTIL OUT-OFF >= OUT-LEN
            MOVE OUT-LEN TO IO-LEN
            SUBTRACT OUT-OFF FROM IO-LEN
>>IF LINUX DEFINED
            CALL "syscall" USING BY VALUE SYS-SENDTO BY VALUE SOCK
                BY REFERENCE HOLD-OUT(OUT-OFF + 1:) BY VALUE IO-LEN
                BY VALUE MSG-NOSIGNAL BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
            CALL "send" USING BY VALUE SOCK BY REFERENCE HOLD-OUT(OUT-OFF + 1:)
                BY VALUE IO-LEN BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
            EVALUATE TRUE
                WHEN CALL-INT > 0
                    ADD CALL-INT TO OUT-OFF
                WHEN CALL-INT < 0 AND SYS-ERRNO = E-INTR
                    CONTINUE
                WHEN CALL-INT = 0 OR (CALL-INT < 0 AND SYS-ERRNO = E-AGAIN)
                    MOVE OUT-OFF TO HOLD-OUT-OFF
                    EXIT PARAGRAPH
                WHEN OTHER
                    PERFORM CLOSE-CONNECTION
                    EXIT PARAGRAPH
            END-EVALUATE
        END-PERFORM
        MOVE ZERO TO HOLD-OUT-LEN HOLD-OUT-OFF
        IF HOLD-CLOSING = "Y"
            PERFORM CLOSE-CONNECTION
            EXIT PARAGRAPH
        END-IF
        PERFORM WATCH-IN
        IF HOLD-IN-LEN > 0
            MOVE HOLD-IN-LEN TO RLEN
            MOVE HOLD-IN(1:RLEN) TO RBUF(1:RLEN)
            MOVE RLEN TO RLEN-END
            ADD 1 TO RLEN-END
            MOVE ALL-LF-16 TO RBUF(RLEN-END:16)
            MOVE ZERO TO HOLD-IN-LEN
            MOVE C-ONE TO RPOS
            MOVE "Y" TO F-HAS-DATA
        END-IF
        EXIT PARAGRAPH
    END-IF
    MOVE HOLD-IN-LEN TO RLEN
    IF RLEN = 0
>>IF LINUX DEFINED
        CALL "syscall" USING BY VALUE SYS-RECVFROM BY VALUE SOCK
            BY REFERENCE RBUF BY VALUE RBUF-CAP
            BY VALUE 0 BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
        CALL "recv" USING BY VALUE SOCK BY REFERENCE RBUF
            BY VALUE RBUF-CAP BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
    ELSE
        MOVE HOLD-IN(1:RLEN) TO RBUF(1:RLEN)
        MOVE C-RBUF-CAP TO IO-LEN
        SUBTRACT RLEN FROM IO-LEN
        IF IO-LEN <= 0
            PERFORM REJECT-IMMEDIATE
            EXIT PARAGRAPH
        END-IF
>>IF LINUX DEFINED
        CALL "syscall" USING BY VALUE SYS-RECVFROM BY VALUE SOCK
            BY REFERENCE RBUF(RLEN + 1:) BY VALUE IO-LEN
            BY VALUE 0 BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
        CALL "recv" USING BY VALUE SOCK BY REFERENCE RBUF(RLEN + 1:)
            BY VALUE IO-LEN BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
    END-IF
    IF CALL-INT <= 0
        IF CALL-INT < 0 AND (SYS-ERRNO = E-AGAIN OR SYS-ERRNO = E-INTR)
            EXIT PARAGRAPH
        END-IF
        PERFORM CLOSE-CONNECTION
        EXIT PARAGRAPH
    END-IF
    ADD CALL-INT TO RLEN
    MOVE RLEN TO RLEN-END
    ADD 1 TO RLEN-END
    MOVE ALL-LF-16 TO RBUF(RLEN-END:16)
    IF HOLD-IN-LEN NOT = 0
        MOVE ZERO TO HOLD-IN-LEN
    END-IF
    MOVE C-ONE TO RPOS
    MOVE "Y" TO F-HAS-DATA.

FINISH-CONN-SLOW.
    IF DEAD = "Y"
        PERFORM CLOSE-CONNECTION
        EXIT PARAGRAPH
    END-IF
    IF CLOSE-AFTER = "N" AND RPOS <= RLEN
        MOVE RLEN TO KEEP-LEN
        SUBTRACT RPOS FROM KEEP-LEN
        ADD 1 TO KEEP-LEN
        PERFORM ENSURE-HOLD
        MOVE RBUF(RPOS:KEEP-LEN) TO HOLD-IN(1:KEEP-LEN)
        MOVE KEEP-LEN TO HOLD-IN-LEN
    END-IF
    IF BLOCKED = "N" AND WLEN > 0
        PERFORM SEND-WBUF
    END-IF
    EVALUATE TRUE
        WHEN DEAD = "Y"
            PERFORM CLOSE-CONNECTION
        WHEN CLOSE-AFTER = "Y" AND BLOCKED = "Y"
            SET ADDRESS OF HOLD-AREA TO C-HOLD(CX)
            MOVE "Y" TO HOLD-CLOSING
        WHEN CLOSE-AFTER = "Y"
            PERFORM CLOSE-CONNECTION
    END-EVALUATE.

REJECT-IMMEDIATE.
    MOVE ZERO TO WLEN
    PERFORM CALL-BAD-FRAME-WBUF
    MOVE "N" TO BLOCKED DEAD
    PERFORM SEND-WBUF
    IF BLOCKED = "Y" AND DEAD = "N"
        SET ADDRESS OF HOLD-AREA TO C-HOLD(CX)
        MOVE "Y" TO HOLD-CLOSING
    ELSE
        PERFORM CLOSE-CONNECTION
    END-IF.

FINISH-SEND-RSP.
    MOVE ZERO TO SENT
    IF CALL-INT > 0
        MOVE CALL-INT TO SENT
    ELSE
        IF CALL-INT < 0 AND SYS-ERRNO = E-INTR
            CONTINUE
        ELSE
            IF CALL-INT = 0 OR (CALL-INT < 0 AND SYS-ERRNO = E-AGAIN)
                PERFORM HOLD-RSP
                EXIT PARAGRAPH
            ELSE
                MOVE "Y" TO DEAD
                EXIT PARAGRAPH
            END-IF
        END-IF
    END-IF
    PERFORM UNTIL SENT >= RSP-L-S
        MOVE RSP-L-S TO IO-LEN
        SUBTRACT SENT FROM IO-LEN
>>IF LINUX DEFINED
        CALL "syscall" USING BY VALUE SYS-SENDTO BY VALUE SOCK
            BY REFERENCE RSP-B(SENT + 1:) BY VALUE IO-LEN
            BY VALUE MSG-NOSIGNAL BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
        CALL "send" USING BY VALUE SOCK BY REFERENCE RSP-B(SENT + 1:)
            BY VALUE IO-LEN BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
        EVALUATE TRUE
            WHEN CALL-INT > 0
                ADD CALL-INT TO SENT
            WHEN CALL-INT < 0 AND SYS-ERRNO = E-INTR
                CONTINUE
            WHEN CALL-INT = 0 OR (CALL-INT < 0 AND SYS-ERRNO = E-AGAIN)
                PERFORM HOLD-RSP
                EXIT PERFORM
            WHEN OTHER
                MOVE "Y" TO DEAD
                EXIT PERFORM
        END-EVALUATE
    END-PERFORM.

HOLD-RSP.
    MOVE RSP-L-S TO KEEP-LEN
    SUBTRACT SENT FROM KEEP-LEN
    PERFORM ENSURE-HOLD
    MOVE RSP-B(SENT + 1:KEEP-LEN) TO HOLD-OUT(1:KEEP-LEN)
    MOVE KEEP-LEN TO HOLD-OUT-LEN
    MOVE ZERO TO HOLD-OUT-OFF
    MOVE "Y" TO BLOCKED
    PERFORM WATCH-OUT.

SEND-WBUF.
    MOVE ZERO TO SENT
    PERFORM UNTIL SENT >= WLEN
        MOVE WLEN TO IO-LEN
        SUBTRACT SENT FROM IO-LEN
>>IF LINUX DEFINED
        CALL "syscall" USING BY VALUE SYS-SENDTO BY VALUE SOCK
            BY REFERENCE WBUF(SENT + 1:) BY VALUE IO-LEN
            BY VALUE MSG-NOSIGNAL BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
        CALL "send" USING BY VALUE SOCK BY REFERENCE WBUF(SENT + 1:)
            BY VALUE IO-LEN BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
        EVALUATE TRUE
            WHEN CALL-INT > 0
                ADD CALL-INT TO SENT
            WHEN CALL-INT < 0 AND SYS-ERRNO = E-INTR
                CONTINUE
            WHEN CALL-INT = 0 OR (CALL-INT < 0 AND SYS-ERRNO = E-AGAIN)
                PERFORM HOLD-WBUF
                EXIT PERFORM
            WHEN OTHER
                MOVE "Y" TO DEAD
                EXIT PERFORM
        END-EVALUATE
    END-PERFORM
    MOVE ZERO TO WLEN.

HOLD-WBUF.
    MOVE WLEN TO KEEP-LEN
    SUBTRACT SENT FROM KEEP-LEN
    PERFORM ENSURE-HOLD
    MOVE WBUF(SENT + 1:KEEP-LEN) TO HOLD-OUT(1:KEEP-LEN)
    MOVE KEEP-LEN TO HOLD-OUT-LEN
    MOVE ZERO TO HOLD-OUT-OFF
    MOVE "Y" TO BLOCKED
    PERFORM WATCH-OUT.

ENSURE-HOLD.
    IF C-HOLD(CX) = NULL
        ALLOCATE HOLD-SIZE CHARACTERS RETURNING C-HOLD(CX)
        SET ADDRESS OF HOLD-AREA TO C-HOLD(CX)
        MOVE ZERO TO HOLD-IN-LEN HOLD-OUT-LEN HOLD-OUT-OFF
        MOVE "N" TO HOLD-CLOSING
    ELSE
        SET ADDRESS OF HOLD-AREA TO C-HOLD(CX)
    END-IF.

CLOSE-CONNECTION.
>>IF LINUX DEFINED
    CALL "syscall" USING BY VALUE SYS-CLOSE BY VALUE SOCK RETURNING CALL-RESULT
>>ELSE
    CALL "close" USING BY VALUE SOCK RETURNING CALL-RESULT
>>END-IF
    IF C-HOLD(CX) NOT = NULL
        FREE C-HOLD(CX)
        SET C-HOLD(CX) TO NULL
    END-IF
>>IF LINUX DEFINED
    MOVE "Y" TO SOCK-IN-EP
>>ELSE
    MOVE C-PNUM(CX) TO PNUM
    IF PNUM > 1 AND PNUM <= ACT-COUNT
        IF PNUM < ACT-COUNT
            MOVE POLL-ITEM(ACT-COUNT) TO SLOT-RAW
            MOVE SLOT-RAW TO POLL-ITEM(PNUM)
            MOVE SV-FD TO SWAP-FD
            MOVE SWAP-FD TO SWAP-CX
            ADD 1 TO SWAP-CX
            MOVE PNUM TO C-PNUM(SWAP-CX)
        END-IF
        SUBTRACT 1 FROM ACT-COUNT
    END-IF
    MOVE ZERO TO C-PNUM(CX)
>>END-IF
    .

*> -- Cold generic HTTP/1.1 framing and Muro core dispatch helpers ---------
CHECK-HEAD-LIMIT.
    MOVE "I" TO F-STATE
    MOVE RLEN TO REM-LEN
    SUBTRACT RPOS FROM REM-LEN
    ADD 1 TO REM-LEN
    IF REM-LEN > SLICE-CAP
        MOVE "B" TO F-STATE
    END-IF.

SKIP-HEADER-LINE-COLD.
>>IF LINUX DEFINED
>>IF ARM64 NOT DEFINED
    PERFORM UNTIL RBUF-VIEW(P:1) = X"0A" OR RBUF-VIEW(P + 1:1) = X"0A"
                  OR RBUF-VIEW(P + 2:1) = X"0A" OR RBUF-VIEW(P + 3:1) = X"0A"
                  OR RBUF-VIEW(P + 4:1) = X"0A" OR RBUF-VIEW(P + 5:1) = X"0A"
                  OR RBUF-VIEW(P + 6:1) = X"0A" OR RBUF-VIEW(P + 7:1) = X"0A"
        ADD 8 TO P
    END-PERFORM
    PERFORM UNTIL RBUF-VIEW(P:1) = X"0A"
        ADD 1 TO P
    END-PERFORM
    ADD 1 TO P.

PARSE-HEADER-CI.
    MOVE P TO Q
    PERFORM UNTIL RBUF-VIEW(Q:1) NOT = " " AND RBUF-VIEW(Q:1) NOT = X"09"
        ADD 1 TO Q
    END-PERFORM
    MOVE Q TO NAME-START
    PERFORM UNTIL RBUF-VIEW(Q:1) = ":" OR RBUF-VIEW(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN OR RBUF-VIEW(Q:1) = X"0A"
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO NAME-END
    PERFORM UNTIL NAME-END <= NAME-START
        IF RBUF-VIEW(NAME-END - 1:1) NOT = " " AND RBUF-VIEW(NAME-END - 1:1) NOT = X"09"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM NAME-END
    END-PERFORM
    MOVE NAME-END TO NAME-LEN
    SUBTRACT NAME-START FROM NAME-LEN
    MOVE Q TO P
    ADD 1 TO P
    IF NAME-LEN = 12 OR NAME-LEN = 14 OR NAME-LEN = 16 OR NAME-LEN = 10
        MOVE RBUF-VIEW(NAME-START:NAME-LEN) TO NAME-BUF(1:NAME-LEN)
        PERFORM VARYING I FROM C-ONE BY 1 UNTIL I > NAME-LEN
            MOVE NAME-BUF(I:1) TO CH-X
            IF CH-N >= 65 AND CH-N <= 90
                ADD 32 TO CH-N
                MOVE CH-X TO NAME-BUF(I:1)
            END-IF
        END-PERFORM
        EVALUATE NAME-LEN
            WHEN 12
                IF NAME-BUF(1:12) = "content-type"
                    IF RBUF-VIEW(P:1) = " "
                        ADD 1 TO P
                    END-IF
                    MOVE P TO F-CT-POS
                    PERFORM SKIP-HEADER-LINE-COLD
                    MOVE P TO F-CT-LEN
                    SUBTRACT 1 FROM F-CT-LEN
                    IF F-CT-LEN > F-CT-POS AND RBUF-VIEW(F-CT-LEN - 1:1) = X"0D"
                        SUBTRACT 1 FROM F-CT-LEN
                    END-IF
                    SUBTRACT F-CT-POS FROM F-CT-LEN
                    EXIT PARAGRAPH
                END-IF
            WHEN 14
                IF NAME-BUF(1:14) = "content-length"
                    PERFORM PARSE-CL-VAL-SLOW
                    EXIT PARAGRAPH
                END-IF
            WHEN 16
                IF NAME-BUF(1:16) = "accept-additions"
                    IF RBUF-VIEW(P:1) = " "
                        ADD 1 TO P
                    END-IF
                    ADD 1 TO F-AA-COUNT
                    MOVE P TO F-AA-POS
                    PERFORM SKIP-HEADER-LINE-COLD
                    MOVE P TO F-AA-LEN
                    SUBTRACT 1 FROM F-AA-LEN
                    IF F-AA-LEN > F-AA-POS AND RBUF-VIEW(F-AA-LEN - 1:1) = X"0D"
                        SUBTRACT 1 FROM F-AA-LEN
                    END-IF
                    SUBTRACT F-AA-POS FROM F-AA-LEN
                    EXIT PARAGRAPH
                END-IF
            WHEN 10
                IF NAME-BUF(1:10) = "connection"
                    PERFORM PARSE-CONN-VAL
                    EXIT PARAGRAPH
                END-IF
        END-EVALUATE
    END-IF
    PERFORM SKIP-HEADER-LINE-COLD.

PARSE-CL-VAL-SLOW.
    PERFORM UNTIL RBUF-VIEW(P:1) NOT = " " AND RBUF-VIEW(P:1) NOT = X"09"
        ADD 1 TO P
    END-PERFORM
    MOVE P TO VAL-AT
    MOVE P TO Q
    PERFORM UNTIL RBUF-VIEW(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO VAL-END
    MOVE Q TO P
    ADD 1 TO P
    PERFORM UNTIL VAL-END <= VAL-AT
        IF RBUF-VIEW(VAL-END - 1:1) NOT = " "
           AND RBUF-VIEW(VAL-END - 1:1) NOT = X"09"
           AND RBUF-VIEW(VAL-END - 1:1) NOT = X"0D"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM VAL-END
    END-PERFORM
    IF VAL-END <= VAL-AT
        MOVE "Y" TO F-BAD-CL
        EXIT PARAGRAPH
    END-IF
    MOVE ZERO TO NUM-VAL
    PERFORM VARYING I FROM VAL-AT BY 1 UNTIL I >= VAL-END
        MOVE RBUF-VIEW(I:1) TO CH-X
        IF CH-X < "0" OR CH-X > "9"
            MOVE "Y" TO F-BAD-CL
            EXIT PARAGRAPH
        END-IF
        MOVE ZERO TO DIG
        ADD CH-N TO DIG
        SUBTRACT 48 FROM DIG
        MOVE NUM-VAL TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        ADD NUM-VAL TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        MOVE NUM-TMP TO NUM-VAL
        ADD DIG TO NUM-VAL
        IF NUM-VAL > SLICE-CAP
            MOVE "Y" TO F-BAD-CL
            EXIT PARAGRAPH
        END-IF
    END-PERFORM
    IF F-HAS-CL = "Y" AND F-CLEN NOT = NUM-VAL
        MOVE "Y" TO F-BAD-CL
        EXIT PARAGRAPH
    END-IF
    MOVE NUM-VAL TO F-CLEN
    MOVE "Y" TO F-HAS-CL.

PARSE-CONN-VAL.
    PERFORM UNTIL RBUF-VIEW(P:1) NOT = " " AND RBUF-VIEW(P:1) NOT = X"09"
        ADD 1 TO P
    END-PERFORM
    MOVE P TO VAL-AT
    MOVE P TO Q
    PERFORM UNTIL RBUF-VIEW(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO VAL-END
    MOVE Q TO P
    ADD 1 TO P
    PERFORM UNTIL VAL-END <= VAL-AT
        IF RBUF-VIEW(VAL-END - 1:1) NOT = " "
           AND RBUF-VIEW(VAL-END - 1:1) NOT = X"09"
           AND RBUF-VIEW(VAL-END - 1:1) NOT = X"0D"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM VAL-END
    END-PERFORM
    MOVE VAL-END TO CONN-VLEN
    SUBTRACT VAL-AT FROM CONN-VLEN
    IF CONN-VLEN <= 0
        EXIT PARAGRAPH
    END-IF
    IF CONN-VLEN > 64
        MOVE 64 TO CONN-VLEN
    END-IF
    MOVE SPACES TO CONN-BUF-V
    MOVE RBUF-VIEW(VAL-AT:CONN-VLEN) TO CONN-BUF-V(1:CONN-VLEN)
    INSPECT CONN-BUF-V CONVERTING UPPER-LETTERS TO LOWER-LETTERS
    MOVE ZERO TO TALLY-N
    INSPECT CONN-BUF-V TALLYING TALLY-N FOR ALL "close"
    IF TALLY-N > 0
        MOVE "Y" TO F-CLOSE
    END-IF
    MOVE ZERO TO TALLY-N
    INSPECT CONN-BUF-V TALLYING TALLY-N FOR ALL "keep-alive"
    IF TALLY-N > 0
        MOVE "Y" TO F-KEEP
    END-IF.

CALL-REPLY-FULL.
    IF RPOS = 1 AND UR-USING-PBUF = "N"
        MOVE F-NEED-U TO REQ-L
        CALL "REPLY" USING BY REFERENCE REQ RSP
    ELSE
        MOVE F-NEED-U TO REQ2-L
        MOVE RBUF-VIEW(RPOS:F-NEED) TO REQ2-B(1:F-NEED)
        CALL "REPLY" USING BY REFERENCE REQ2 RSP
    END-IF.
>>ELSE
    PERFORM UNTIL RBUF(P:1) = X"0A" OR RBUF(P + 1:1) = X"0A"
                  OR RBUF(P + 2:1) = X"0A" OR RBUF(P + 3:1) = X"0A"
                  OR RBUF(P + 4:1) = X"0A" OR RBUF(P + 5:1) = X"0A"
                  OR RBUF(P + 6:1) = X"0A" OR RBUF(P + 7:1) = X"0A"
        ADD 8 TO P
    END-PERFORM
    PERFORM UNTIL RBUF(P:1) = X"0A"
        ADD 1 TO P
    END-PERFORM
    ADD 1 TO P.

PARSE-HEADER-CI.
    MOVE P TO Q
    PERFORM UNTIL RBUF(Q:1) NOT = " " AND RBUF(Q:1) NOT = X"09"
        ADD 1 TO Q
    END-PERFORM
    MOVE Q TO NAME-START
    PERFORM UNTIL RBUF(Q:1) = ":" OR RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN OR RBUF(Q:1) = X"0A"
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO NAME-END
    PERFORM UNTIL NAME-END <= NAME-START
        IF RBUF(NAME-END - 1:1) NOT = " " AND RBUF(NAME-END - 1:1) NOT = X"09"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM NAME-END
    END-PERFORM
    MOVE NAME-END TO NAME-LEN
    SUBTRACT NAME-START FROM NAME-LEN
    MOVE Q TO P
    ADD 1 TO P
    IF NAME-LEN = 12 OR NAME-LEN = 14 OR NAME-LEN = 16 OR NAME-LEN = 10
        MOVE RBUF(NAME-START:NAME-LEN) TO NAME-BUF(1:NAME-LEN)
        PERFORM VARYING I FROM C-ONE BY 1 UNTIL I > NAME-LEN
            MOVE NAME-BUF(I:1) TO CH-X
            IF CH-N >= 65 AND CH-N <= 90
                ADD 32 TO CH-N
                MOVE CH-X TO NAME-BUF(I:1)
            END-IF
        END-PERFORM
        EVALUATE NAME-LEN
            WHEN 12
                IF NAME-BUF(1:12) = "content-type"
                    IF RBUF(P:1) = " "
                        ADD 1 TO P
                    END-IF
                    MOVE P TO F-CT-POS
                    PERFORM SKIP-HEADER-LINE-COLD
                    MOVE P TO F-CT-LEN
                    SUBTRACT 1 FROM F-CT-LEN
                    IF F-CT-LEN > F-CT-POS AND RBUF(F-CT-LEN - 1:1) = X"0D"
                        SUBTRACT 1 FROM F-CT-LEN
                    END-IF
                    SUBTRACT F-CT-POS FROM F-CT-LEN
                    EXIT PARAGRAPH
                END-IF
            WHEN 14
                IF NAME-BUF(1:14) = "content-length"
                    PERFORM PARSE-CL-VAL-SLOW
                    EXIT PARAGRAPH
                END-IF
            WHEN 16
                IF NAME-BUF(1:16) = "accept-additions"
                    IF RBUF(P:1) = " "
                        ADD 1 TO P
                    END-IF
                    ADD 1 TO F-AA-COUNT
                    MOVE P TO F-AA-POS
                    PERFORM SKIP-HEADER-LINE-COLD
                    MOVE P TO F-AA-LEN
                    SUBTRACT 1 FROM F-AA-LEN
                    IF F-AA-LEN > F-AA-POS AND RBUF(F-AA-LEN - 1:1) = X"0D"
                        SUBTRACT 1 FROM F-AA-LEN
                    END-IF
                    SUBTRACT F-AA-POS FROM F-AA-LEN
                    EXIT PARAGRAPH
                END-IF
            WHEN 10
                IF NAME-BUF(1:10) = "connection"
                    PERFORM PARSE-CONN-VAL
                    EXIT PARAGRAPH
                END-IF
        END-EVALUATE
    END-IF
    PERFORM SKIP-HEADER-LINE-COLD.

PARSE-CL-VAL-SLOW.
    PERFORM UNTIL RBUF(P:1) NOT = " " AND RBUF(P:1) NOT = X"09"
        ADD 1 TO P
    END-PERFORM
    MOVE P TO VAL-AT
    MOVE P TO Q
    PERFORM UNTIL RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO VAL-END
    MOVE Q TO P
    ADD 1 TO P
    PERFORM UNTIL VAL-END <= VAL-AT
        IF RBUF(VAL-END - 1:1) NOT = " "
           AND RBUF(VAL-END - 1:1) NOT = X"09"
           AND RBUF(VAL-END - 1:1) NOT = X"0D"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM VAL-END
    END-PERFORM
    IF VAL-END <= VAL-AT
        MOVE "Y" TO F-BAD-CL
        EXIT PARAGRAPH
    END-IF
    MOVE ZERO TO NUM-VAL
    PERFORM VARYING I FROM VAL-AT BY 1 UNTIL I >= VAL-END
        MOVE RBUF(I:1) TO CH-X
        IF CH-X < "0" OR CH-X > "9"
            MOVE "Y" TO F-BAD-CL
            EXIT PARAGRAPH
        END-IF
        MOVE ZERO TO DIG
        ADD CH-N TO DIG
        SUBTRACT 48 FROM DIG
        MOVE NUM-VAL TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        ADD NUM-VAL TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        MOVE NUM-TMP TO NUM-VAL
        ADD DIG TO NUM-VAL
        IF NUM-VAL > SLICE-CAP
            MOVE "Y" TO F-BAD-CL
            EXIT PARAGRAPH
        END-IF
    END-PERFORM
    IF F-HAS-CL = "Y" AND F-CLEN NOT = NUM-VAL
        MOVE "Y" TO F-BAD-CL
        EXIT PARAGRAPH
    END-IF
    MOVE NUM-VAL TO F-CLEN
    MOVE "Y" TO F-HAS-CL.

PARSE-CONN-VAL.
    PERFORM UNTIL RBUF(P:1) NOT = " " AND RBUF(P:1) NOT = X"09"
        ADD 1 TO P
    END-PERFORM
    MOVE P TO VAL-AT
    MOVE P TO Q
    PERFORM UNTIL RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO VAL-END
    MOVE Q TO P
    ADD 1 TO P
    PERFORM UNTIL VAL-END <= VAL-AT
        IF RBUF(VAL-END - 1:1) NOT = " "
           AND RBUF(VAL-END - 1:1) NOT = X"09"
           AND RBUF(VAL-END - 1:1) NOT = X"0D"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM VAL-END
    END-PERFORM
    MOVE VAL-END TO CONN-VLEN
    SUBTRACT VAL-AT FROM CONN-VLEN
    IF CONN-VLEN <= 0
        EXIT PARAGRAPH
    END-IF
    IF CONN-VLEN > 64
        MOVE 64 TO CONN-VLEN
    END-IF
    MOVE SPACES TO CONN-BUF-V
    MOVE RBUF(VAL-AT:CONN-VLEN) TO CONN-BUF-V(1:CONN-VLEN)
    INSPECT CONN-BUF-V CONVERTING UPPER-LETTERS TO LOWER-LETTERS
    MOVE ZERO TO TALLY-N
    INSPECT CONN-BUF-V TALLYING TALLY-N FOR ALL "close"
    IF TALLY-N > 0
        MOVE "Y" TO F-CLOSE
    END-IF
    MOVE ZERO TO TALLY-N
    INSPECT CONN-BUF-V TALLYING TALLY-N FOR ALL "keep-alive"
    IF TALLY-N > 0
        MOVE "Y" TO F-KEEP
    END-IF.

CALL-REPLY-FULL.
    IF RPOS = 1
        MOVE F-NEED-U TO REQ-L
        CALL "REPLY" USING BY REFERENCE REQ RSP
    ELSE
        MOVE F-NEED-U TO REQ2-L
        MOVE RBUF(RPOS:F-NEED) TO REQ2-B(1:F-NEED)
        CALL "REPLY" USING BY REFERENCE REQ2 RSP
    END-IF.
>>END-IF
>>ELSE
    PERFORM UNTIL RBUF(P:1) = X"0A" OR RBUF(P + 1:1) = X"0A"
                  OR RBUF(P + 2:1) = X"0A" OR RBUF(P + 3:1) = X"0A"
                  OR RBUF(P + 4:1) = X"0A" OR RBUF(P + 5:1) = X"0A"
                  OR RBUF(P + 6:1) = X"0A" OR RBUF(P + 7:1) = X"0A"
        ADD 8 TO P
    END-PERFORM
    PERFORM UNTIL RBUF(P:1) = X"0A"
        ADD 1 TO P
    END-PERFORM
    ADD 1 TO P.

PARSE-HEADER-CI.
    MOVE P TO Q
    PERFORM UNTIL RBUF(Q:1) NOT = " " AND RBUF(Q:1) NOT = X"09"
        ADD 1 TO Q
    END-PERFORM
    MOVE Q TO NAME-START
    PERFORM UNTIL RBUF(Q:1) = ":" OR RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN OR RBUF(Q:1) = X"0A"
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO NAME-END
    PERFORM UNTIL NAME-END <= NAME-START
        IF RBUF(NAME-END - 1:1) NOT = " " AND RBUF(NAME-END - 1:1) NOT = X"09"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM NAME-END
    END-PERFORM
    MOVE NAME-END TO NAME-LEN
    SUBTRACT NAME-START FROM NAME-LEN
    MOVE Q TO P
    ADD 1 TO P
    IF NAME-LEN = 12 OR NAME-LEN = 14 OR NAME-LEN = 16 OR NAME-LEN = 10
        MOVE RBUF(NAME-START:NAME-LEN) TO NAME-BUF(1:NAME-LEN)
        PERFORM VARYING I FROM C-ONE BY 1 UNTIL I > NAME-LEN
            MOVE NAME-BUF(I:1) TO CH-X
            IF CH-N >= 65 AND CH-N <= 90
                ADD 32 TO CH-N
                MOVE CH-X TO NAME-BUF(I:1)
            END-IF
        END-PERFORM
        EVALUATE NAME-LEN
            WHEN 12
                IF NAME-BUF(1:12) = "content-type"
                    IF RBUF(P:1) = " "
                        ADD 1 TO P
                    END-IF
                    MOVE P TO F-CT-POS
                    PERFORM SKIP-HEADER-LINE-COLD
                    MOVE P TO F-CT-LEN
                    SUBTRACT 1 FROM F-CT-LEN
                    IF F-CT-LEN > F-CT-POS AND RBUF(F-CT-LEN - 1:1) = X"0D"
                        SUBTRACT 1 FROM F-CT-LEN
                    END-IF
                    SUBTRACT F-CT-POS FROM F-CT-LEN
                    EXIT PARAGRAPH
                END-IF
            WHEN 14
                IF NAME-BUF(1:14) = "content-length"
                    PERFORM PARSE-CL-VAL-SLOW
                    EXIT PARAGRAPH
                END-IF
            WHEN 16
                IF NAME-BUF(1:16) = "accept-additions"
                    IF RBUF(P:1) = " "
                        ADD 1 TO P
                    END-IF
                    ADD 1 TO F-AA-COUNT
                    MOVE P TO F-AA-POS
                    PERFORM SKIP-HEADER-LINE-COLD
                    MOVE P TO F-AA-LEN
                    SUBTRACT 1 FROM F-AA-LEN
                    IF F-AA-LEN > F-AA-POS AND RBUF(F-AA-LEN - 1:1) = X"0D"
                        SUBTRACT 1 FROM F-AA-LEN
                    END-IF
                    SUBTRACT F-AA-POS FROM F-AA-LEN
                    EXIT PARAGRAPH
                END-IF
            WHEN 10
                IF NAME-BUF(1:10) = "connection"
                    PERFORM PARSE-CONN-VAL
                    EXIT PARAGRAPH
                END-IF
        END-EVALUATE
    END-IF
    PERFORM SKIP-HEADER-LINE-COLD.

PARSE-CL-VAL-SLOW.
    PERFORM UNTIL RBUF(P:1) NOT = " " AND RBUF(P:1) NOT = X"09"
        ADD 1 TO P
    END-PERFORM
    MOVE P TO VAL-AT
    MOVE P TO Q
    PERFORM UNTIL RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO VAL-END
    MOVE Q TO P
    ADD 1 TO P
    PERFORM UNTIL VAL-END <= VAL-AT
        IF RBUF(VAL-END - 1:1) NOT = " "
           AND RBUF(VAL-END - 1:1) NOT = X"09"
           AND RBUF(VAL-END - 1:1) NOT = X"0D"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM VAL-END
    END-PERFORM
    IF VAL-END <= VAL-AT
        MOVE "Y" TO F-BAD-CL
        EXIT PARAGRAPH
    END-IF
    MOVE ZERO TO NUM-VAL
    PERFORM VARYING I FROM VAL-AT BY 1 UNTIL I >= VAL-END
        MOVE RBUF(I:1) TO CH-X
        IF CH-X < "0" OR CH-X > "9"
            MOVE "Y" TO F-BAD-CL
            EXIT PARAGRAPH
        END-IF
        MOVE ZERO TO DIG
        ADD CH-N TO DIG
        SUBTRACT 48 FROM DIG
        MOVE NUM-VAL TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        ADD NUM-VAL TO NUM-TMP
        ADD NUM-TMP TO NUM-TMP
        MOVE NUM-TMP TO NUM-VAL
        ADD DIG TO NUM-VAL
        IF NUM-VAL > SLICE-CAP
            MOVE "Y" TO F-BAD-CL
            EXIT PARAGRAPH
        END-IF
    END-PERFORM
    IF F-HAS-CL = "Y" AND F-CLEN NOT = NUM-VAL
        MOVE "Y" TO F-BAD-CL
        EXIT PARAGRAPH
    END-IF
    MOVE NUM-VAL TO F-CLEN
    MOVE "Y" TO F-HAS-CL.

PARSE-CONN-VAL.
    PERFORM UNTIL RBUF(P:1) NOT = " " AND RBUF(P:1) NOT = X"09"
        ADD 1 TO P
    END-PERFORM
    MOVE P TO VAL-AT
    MOVE P TO Q
    PERFORM UNTIL RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO VAL-END
    MOVE Q TO P
    ADD 1 TO P
    PERFORM UNTIL VAL-END <= VAL-AT
        IF RBUF(VAL-END - 1:1) NOT = " "
           AND RBUF(VAL-END - 1:1) NOT = X"09"
           AND RBUF(VAL-END - 1:1) NOT = X"0D"
            EXIT PERFORM
        END-IF
        SUBTRACT 1 FROM VAL-END
    END-PERFORM
    MOVE VAL-END TO CONN-VLEN
    SUBTRACT VAL-AT FROM CONN-VLEN
    IF CONN-VLEN <= 0
        EXIT PARAGRAPH
    END-IF
    IF CONN-VLEN > 64
        MOVE 64 TO CONN-VLEN
    END-IF
    MOVE SPACES TO CONN-BUF-V
    MOVE RBUF(VAL-AT:CONN-VLEN) TO CONN-BUF-V(1:CONN-VLEN)
    INSPECT CONN-BUF-V CONVERTING UPPER-LETTERS TO LOWER-LETTERS
    MOVE ZERO TO TALLY-N
    INSPECT CONN-BUF-V TALLYING TALLY-N FOR ALL "close"
    IF TALLY-N > 0
        MOVE "Y" TO F-CLOSE
    END-IF
    MOVE ZERO TO TALLY-N
    INSPECT CONN-BUF-V TALLYING TALLY-N FOR ALL "keep-alive"
    IF TALLY-N > 0
        MOVE "Y" TO F-KEEP
    END-IF.

CALL-REPLY-FULL.
    IF RPOS = 1
        MOVE F-NEED-U TO REQ-L
        CALL "REPLY" USING BY REFERENCE REQ RSP
    ELSE
        MOVE F-NEED-U TO REQ2-L
        MOVE RBUF(RPOS:F-NEED) TO REQ2-B(1:F-NEED)
        CALL "REPLY" USING BY REFERENCE REQ2 RSP
    END-IF.
>>END-IF

CALL-BAD-FRAME-WBUF.
    MOVE ZERO TO REQ2-L
    CALL "REPLY" USING BY REFERENCE REQ2 RSP
    IF RSP-L-S > 0
        MOVE RSP-B(1:RSP-L-S) TO WBUF(WLEN + 1:RSP-L-S)
        ADD RSP-L-S TO WLEN
    END-IF.

>>IF LINUX DEFINED
>>IF ARM64 NOT DEFINED
*> -- Linux x86-64 io_uring event loop (pure COBOL via syscall/mmap) -------
UR-INIT.
    MOVE "N" TO UR-OK
    MOVE C-NEG-ONE TO UR-RING-FD
    *> Probe NO_SQARRAY|SINGLE_ISSUER|DEFER_TASKRUN|SUBMIT_ALL|CQSIZE, then fall back cleanly.
    MOVE 77960 TO UR-TRY-FLAGS
    PERFORM UR-TRY-SETUP
    IF UR-RING-FD < 0
        MOVE 77832 TO UR-TRY-FLAGS
        PERFORM UR-TRY-SETUP
    END-IF
    IF UR-RING-FD < 0
        MOVE 12296 TO UR-TRY-FLAGS
        PERFORM UR-TRY-SETUP
    END-IF
    IF UR-RING-FD < 0
        MOVE 264 TO UR-TRY-FLAGS
        PERFORM UR-TRY-SETUP
    END-IF
    IF UR-RING-FD < 0
        MOVE 8 TO UR-TRY-FLAGS
        PERFORM UR-TRY-SETUP
    END-IF
    IF UR-RING-FD < 0
        EXIT PARAGRAPH
    END-IF
    MOVE UP-SQ-ENTRIES TO UR-SQ-ENTRIES
    MOVE UP-CQ-ENTRIES TO UR-CQ-ENTRIES
    IF UR-SQ-ENTRIES < 64 OR UR-SQ-ENTRIES > UR-SQ-CAP
       OR UR-CQ-ENTRIES < 64 OR UR-CQ-ENTRIES > UR-CQ-CAP
        PERFORM UR-INIT-FAIL
        EXIT PARAGRAPH
    END-IF
    *> Compute SQ/CQ ring mmap sizes (SINGLE_MMAP maps both in one region).
    IF UP-SQ-ARRAY > 0
        MOVE UP-SQ-ENTRIES TO UR-SRING-SZ
        ADD UR-SRING-SZ TO UR-SRING-SZ
        ADD UR-SRING-SZ TO UR-SRING-SZ
        ADD UP-SQ-ARRAY TO UR-SRING-SZ
    ELSE
        MOVE 64 TO UR-SRING-SZ
    END-IF
    MOVE UP-CQ-ENTRIES TO UR-CRING-SZ
    ADD UR-CRING-SZ TO UR-CRING-SZ
    ADD UR-CRING-SZ TO UR-CRING-SZ
    ADD UR-CRING-SZ TO UR-CRING-SZ
    ADD UR-CRING-SZ TO UR-CRING-SZ
    ADD UP-CQ-CQES TO UR-CRING-SZ
    DIVIDE UP-FEATURES BY 2 GIVING MASK-BYTE REMAINDER MASK-BIT
    IF MASK-BIT = 1
        IF UR-CRING-SZ > UR-SRING-SZ
            MOVE UR-CRING-SZ TO UR-SRING-SZ
        END-IF
    END-IF
    MOVE UR-SRING-SZ TO UR-MM-LEN
    MOVE C-ZERO-U64 TO UR-MM-OFF
    CALL "mmap" USING BY VALUE C-ZERO-U64 BY VALUE UR-MM-LEN
        BY VALUE PROT-RW BY VALUE MAP-SH-POP BY VALUE UR-RING-FD
        BY VALUE UR-MM-OFF RETURNING UR-PTR-VAL
    IF UR-PTR-S64 = -1
        PERFORM UR-INIT-FAIL
        EXIT PARAGRAPH
    END-IF
    SET UR-SQ-RING-PTR TO UR-PTR-VAL
    IF MASK-BIT = 1
        SET UR-CQ-RING-PTR TO UR-SQ-RING-PTR
    ELSE
        MOVE UR-CRING-SZ TO UR-MM-LEN
        MOVE 134217728 TO UR-MM-OFF
        CALL "mmap" USING BY VALUE C-ZERO-U64 BY VALUE UR-MM-LEN
            BY VALUE PROT-RW BY VALUE MAP-SH-POP BY VALUE UR-RING-FD
            BY VALUE UR-MM-OFF RETURNING UR-PTR-VAL
        IF UR-PTR-S64 = -1
            PERFORM UR-INIT-FAIL
            EXIT PARAGRAPH
        END-IF
        SET UR-CQ-RING-PTR TO UR-PTR-VAL
    END-IF
    *> Map SQEs array (UR-SQ-ENTRIES * 64 bytes at IORING_OFF_SQES = 0x10000000).
    MOVE UR-SQ-ENTRIES TO UR-MM-LEN
    ADD UR-MM-LEN TO UR-MM-LEN
    ADD UR-MM-LEN TO UR-MM-LEN
    ADD UR-MM-LEN TO UR-MM-LEN
    ADD UR-MM-LEN TO UR-MM-LEN
    ADD UR-MM-LEN TO UR-MM-LEN
    ADD UR-MM-LEN TO UR-MM-LEN
    MOVE 268435456 TO UR-MM-OFF
    CALL "mmap" USING BY VALUE C-ZERO-U64 BY VALUE UR-MM-LEN
        BY VALUE PROT-RW BY VALUE MAP-SH-POP BY VALUE UR-RING-FD
        BY VALUE UR-MM-OFF RETURNING UR-PTR-VAL
    IF UR-PTR-S64 = -1
        PERFORM UR-INIT-FAIL
        EXIT PARAGRAPH
    END-IF
    SET UR-SQES-PTR TO UR-PTR-VAL
    SET ADDRESS OF UR-SQES-BLK TO UR-SQES-PTR
    *> Bind BASED ring pointers via exact offsets returned by io_uring_setup.
    SET UR-SQ-TAIL-PTR TO UR-SQ-RING-PTR
    SET UR-SQ-TAIL-PTR UP BY UP-SQ-TAIL
    SET ADDRESS OF UR-KSQ-TAIL TO UR-SQ-TAIL-PTR
    SET UR-SQ-ARRAY-PTR TO UR-SQ-RING-PTR
    SET UR-SQ-ARRAY-PTR UP BY UP-SQ-ARRAY
    SET ADDRESS OF UR-KSQ-ARRAY-BLK TO UR-SQ-ARRAY-PTR
    SET UR-CQ-HEAD-PTR TO UR-CQ-RING-PTR
    SET UR-CQ-HEAD-PTR UP BY UP-CQ-HEAD
    SET ADDRESS OF UR-KCQ-HEAD TO UR-CQ-HEAD-PTR
    SET UR-CQ-TAIL-PTR TO UR-CQ-RING-PTR
    SET UR-CQ-TAIL-PTR UP BY UP-CQ-TAIL
    SET ADDRESS OF UR-KCQ-TAIL TO UR-CQ-TAIL-PTR
    SET UR-CQES-PTR TO UR-CQ-RING-PTR
    SET UR-CQES-PTR UP BY UP-CQ-CQES
    SET ADDRESS OF UR-CQES-BLK TO UR-CQES-PTR
    *> Identity-map sq_array (when present) and zero SQEs once.
    IF UP-SQ-ARRAY > 0
        PERFORM VARYING UR-I FROM 1 BY 1 UNTIL UR-I > UR-SQ-ENTRIES
            MOVE UR-I TO UR-IDX
            SUBTRACT 1 FROM UR-IDX
            MOVE UR-IDX TO UR-KSQ-ARR-ENT(UR-I)
            MOVE LOW-VALUES TO UR-SQE(UR-I)
        END-PERFORM
    ELSE
        PERFORM VARYING UR-I FROM 1 BY 1 UNTIL UR-I > UR-SQ-ENTRIES
            MOVE LOW-VALUES TO UR-SQE(UR-I)
        END-PERFORM
    END-IF
    *> Register sparse fixed file table (8192 direct descriptors).
    MOVE LOW-VALUES TO UR-RSRC-REG
    MOVE UR-MAX-FILES TO URR-NR
    MOVE 1 TO URR-FLAGS
    CALL "syscall" USING BY VALUE SYS-IO-URING-REG BY VALUE UR-RING-FD
        BY VALUE UR-REG-FILES2 BY REFERENCE UR-RSRC-REG BY VALUE 32
        RETURNING CALL-RESULT
    IF CALL-INT < 0
        PERFORM UR-INIT-FAIL
        EXIT PARAGRAPH
    END-IF
    *> Allocate one 2 MiB anonymous slab (MADV_HUGEPAGE hint for 1 L1 dTLB entry)
    *> packing recv pbufs (256 * 4160 B), p=1 send slab (1024 * 384 B),
    *> pipelined send slab (128 * 4096 B), and the 4 KiB pbuf ring header.
    MOVE 2097152 TO UR-MM-LEN
    MOVE C-ZERO-U64 TO UR-MM-OFF
    CALL "mmap" USING BY VALUE C-ZERO-U64 BY VALUE UR-MM-LEN
        BY VALUE PROT-RW BY VALUE MAP-PRIV-ANON BY VALUE C-NEG-ONE
        BY VALUE UR-MM-OFF RETURNING UR-PTR-VAL
    IF UR-PTR-S64 = -1
        PERFORM UR-INIT-FAIL
        EXIT PARAGRAPH
    END-IF
    SET UR-PBUF-DATA-PTR TO UR-PTR-VAL
    CALL "madvise" USING BY VALUE UR-PBUF-DATA-PTR BY VALUE UR-MM-LEN
        BY VALUE 14 RETURNING CALL-RESULT
    SET UR-SBUF-DATA-PTR TO UR-PBUF-DATA-PTR
    SET UR-SBUF-DATA-PTR UP BY 532480
    SET UR-BSBUF-DATA-PTR TO UR-PBUF-DATA-PTR
    SET UR-BSBUF-DATA-PTR UP BY 925696
    SET UR-PBUF-RING-PTR TO UR-PBUF-DATA-PTR
    SET UR-PBUF-RING-PTR UP BY 1449984
    SET ADDRESS OF UR-PBUF-RING-BLK TO UR-PBUF-RING-PTR
    *> Register provided buffer ring (bgid=0, 256 entries).
    MOVE LOW-VALUES TO UR-BUF-REG
    SET UR-PTR-VAL TO UR-PBUF-RING-PTR
    MOVE UR-PTR-U64 TO UBR-RING-ADDR
    MOVE UR-PBUF-CNT TO UBR-ENTRIES
    MOVE ZERO TO UBR-BGID UBR-FLAGS
    CALL "syscall" USING BY VALUE SYS-IO-URING-REG BY VALUE UR-RING-FD
        BY VALUE UR-REG-PBUF-RING BY REFERENCE UR-BUF-REG BY VALUE 1
        RETURNING CALL-RESULT
    IF CALL-INT < 0
        PERFORM UR-INIT-FAIL
        EXIT PARAGRAPH
    END-IF
    *> Populate pbuf address/pointer lookup table and initial ring entries.
    SET UR-PTR-VAL TO UR-PBUF-DATA-PTR
    MOVE UR-PTR-U64 TO UR-ADDR-CUR
    PERFORM VARYING UR-I FROM 1 BY 1 UNTIL UR-I > UR-PBUF-CNT
        MOVE UR-ADDR-CUR TO UR-PBUF-ADDR(UR-I)
        MOVE UR-ADDR-CUR TO UR-OFF-TMP
        SUBTRACT 1 FROM UR-OFF-TMP
        MOVE UR-OFF-TMP TO UR-PBUF-M1(UR-I)
        MOVE UR-ADDR-CUR TO PB-ADDR(UR-I)
        MOVE UR-PBUF-LEN TO PB-LEN(UR-I)
        MOVE UR-I TO UR-IDX
        SUBTRACT 1 FROM UR-IDX
        MOVE UR-IDX TO PB-BID(UR-I)
        ADD UR-PBUF-STRIDE TO UR-ADDR-CUR
    END-PERFORM
    MOVE UR-PBUF-CNT TO UR-PBUF-TAIL
    MOVE UR-PBUF-TAIL TO PB-RESV(1)
    MOVE C-ONE TO UR-PBUF-SLOT
    *> Populate zero-copy send slab (1024 * 384 B; non-pow2 stride).
    SET UR-PTR-VAL TO UR-SBUF-DATA-PTR
    MOVE UR-PTR-U64 TO UR-ADDR-CUR
    PERFORM VARYING UR-I FROM 1 BY 1 UNTIL UR-I > UR-SBUF-CNT
        MOVE UR-ADDR-CUR TO UR-SBUF-BASE(UR-I)
        MOVE ZERO TO UR-SLEN(UR-I) UR-SOFF(UR-I)
        MOVE UR-I TO UR-SFREE(UR-I)
        ADD UR-SBUF-LEN TO UR-ADDR-CUR
    END-PERFORM
    MOVE UR-SBUF-CNT TO UR-SFREE-TOP
    *> Populate pipelined send slab (128 * 4096 B).
    SET UR-PTR-VAL TO UR-BSBUF-DATA-PTR
    MOVE UR-PTR-U64 TO UR-ADDR-CUR
    PERFORM VARYING UR-I FROM 1 BY 1 UNTIL UR-I > UR-BSBUF-CNT
        MOVE UR-ADDR-CUR TO UR-BSBUF-ADDR(UR-I)
        MOVE ZERO TO UR-BSLEN(UR-I) UR-BSOFF(UR-I)
        MOVE UR-I TO UR-BSFREE(UR-I)
        ADD UR-BSBUF-LEN TO UR-ADDR-CUR
    END-PERFORM
    MOVE UR-BSBUF-CNT TO UR-BSFREE-TOP
    *> Register ring fd to avoid fdget/fdput on io_uring_enter (optional).
    MOVE UR-RING-FD TO UR-ENTER-FD
    MOVE 1 TO UR-ENTER-WAIT-FL
    MOVE 0 TO UR-ENTER-NOWAIT-FL
    MOVE LOW-VALUES TO UR-RSRC-UPD
    MOVE UR-FILE-ALLOC TO URU-OFFSET
    MOVE UR-RING-FD TO URU-DATA
    CALL "syscall" USING BY VALUE SYS-IO-URING-REG BY VALUE UR-RING-FD
        BY VALUE UR-REG-RING-FDS BY REFERENCE UR-RSRC-UPD BY VALUE 1
        RETURNING CALL-RESULT
    IF CALL-INT = 1
        MOVE URU-OFFSET TO UR-ENTER-FD
        MOVE 17 TO UR-ENTER-WAIT-FL
        MOVE 16 TO UR-ENTER-NOWAIT-FL
    END-IF
    *> Probe IORING_ENTER_NO_IOWAIT (128) to skip nr_iowait runqueue accounting on wait.
    MOVE UR-ENTER-NOWAIT-FL TO UR-TRY-FLAGS
    ADD 128 TO UR-TRY-FLAGS
    CALL "syscall" USING BY VALUE SYS-IO-URING-ENTER
        BY VALUE UR-ENTER-FD BY VALUE 0 BY VALUE 0
        BY VALUE UR-TRY-FLAGS BY VALUE C-ZERO-U64 BY VALUE C-ZERO-U64
        RETURNING CALL-RESULT
    IF CALL-INT = 0
        ADD 128 TO UR-ENTER-WAIT-FL
    END-IF
    *> Initialize per-slot connection metadata.
    PERFORM VARYING UR-I FROM 1 BY 1 UNTIL UR-I > UR-MAX-FILES
        SET U-HOLD(UR-I) TO NULL
        MOVE ZERO TO U-GEN(UR-I)
        MOVE "F" TO U-STATE(UR-I)
        MOVE "N" TO U-SEND-ACT(UR-I) U-RECV-ARM(UR-I) U-PEND-CLS(UR-I)
    END-PERFORM
    MOVE ZERO TO UR-SQ-TAIL UR-SQ-PENDING UR-CQ-HEAD
    MOVE C-ONE TO UR-SQ-SLOT UR-CQ-SLOT
    SET UR-PTR-VAL TO ADDRESS OF RBUF
    MOVE UR-PTR-U64 TO UR-RBUF-STATIC-M1
    SUBTRACT 1 FROM UR-RBUF-STATIC-M1
    PERFORM UR-QUEUE-ACCEPT
    MOVE "Y" TO UR-OK.

UR-TRY-SETUP.
    MOVE LOW-VALUES TO UR-PARAMS
    MOVE UR-CQ-REQ TO UP-CQ-ENTRIES
    MOVE UR-TRY-FLAGS TO UP-FLAGS
    CALL "syscall" USING BY VALUE SYS-IO-URING-SETUP BY VALUE UR-SETUP-REQ
        BY REFERENCE UR-PARAMS RETURNING CALL-RESULT
    MOVE CALL-INT TO UR-RING-FD.

UR-INIT-FAIL.
    IF UR-RING-FD >= 0
        CALL "syscall" USING BY VALUE SYS-CLOSE BY VALUE UR-RING-FD
            RETURNING CALL-RESULT
        MOVE C-NEG-ONE TO UR-RING-FD
    END-IF
    MOVE "N" TO UR-OK.

UR-FLUSH-SQ.
    IF UR-SQ-PENDING = 0
        EXIT PARAGRAPH
    END-IF
    MOVE UR-PBUF-TAIL TO PB-RESV(1)
    MOVE UR-SQ-TAIL TO UR-KSQ-TAIL
    MOVE UR-CQ-HEAD TO UR-KCQ-HEAD
    CALL "syscall" USING BY VALUE SYS-IO-URING-ENTER
        BY VALUE UR-ENTER-FD BY VALUE UR-SQ-PENDING BY VALUE 0
        BY VALUE UR-ENTER-NOWAIT-FL BY VALUE C-ZERO-U64 BY VALUE C-ZERO-U64
        RETURNING CALL-RESULT
    IF CALL-INT > 0 AND CALL-INT < UR-SQ-PENDING
        SUBTRACT CALL-INT FROM UR-SQ-PENDING
    ELSE
        MOVE ZERO TO UR-SQ-PENDING
    END-IF.

UR-QUEUE-ACCEPT.
    IF UR-SQ-PENDING >= UR-SQ-FLUSH-AT
        PERFORM UR-FLUSH-SQ
    END-IF
    MOVE UR-K-HDR-ACCEPT TO SQE-HDR(UR-SQ-SLOT)
    MOVE LFD TO SQE-FD(UR-SQ-SLOT)
    MOVE ZERO TO SQE-ADDR(UR-SQ-SLOT) SQE-LEN(UR-SQ-SLOT)
    MOVE UR-K-ACC-FL TO SQE-OP-FLAGS(UR-SQ-SLOT)
    MOVE ZERO TO SQE-UD-CX(UR-SQ-SLOT) SQE-UD-AUX(UR-SQ-SLOT) SQE-UD-GEN(UR-SQ-SLOT)
    MOVE UR-K-OP-1 TO SQE-UD-OPPAD(UR-SQ-SLOT)
    MOVE UR-K-FILE-ALLOC TO SQE-FILE-IDX(UR-SQ-SLOT)
    ADD 1 TO UR-SQ-TAIL
    ADD 1 TO UR-SQ-PENDING
    ADD 1 TO UR-SQ-SLOT
    IF UR-SQ-SLOT > UR-SQ-ENTRIES
        MOVE C-ONE TO UR-SQ-SLOT
    END-IF.

UR-QUEUE-RECV.
    IF UR-SQ-PENDING >= UR-SQ-FLUSH-AT
        PERFORM UR-FLUSH-SQ
    END-IF
    MOVE ZERO TO UR-FD-TMP
    ADD UR-CX TO UR-FD-TMP
    SUBTRACT 1 FROM UR-FD-TMP
    MOVE UR-K-HDR-RECV TO SQE-HDR(UR-SQ-SLOT)
    MOVE UR-FD-TMP TO SQE-FD(UR-SQ-SLOT)
    MOVE ZERO TO SQE-ADDR(UR-SQ-SLOT) SQE-LEN(UR-SQ-SLOT)
        SQE-OP-FLAGS(UR-SQ-SLOT) SQE-UD-AUX(UR-SQ-SLOT)
        SQE-TAIL0(UR-SQ-SLOT)
    MOVE UR-CX TO SQE-UD-CX(UR-SQ-SLOT)
    MOVE UR-K-OP-2 TO SQE-UD-OPPAD(UR-SQ-SLOT)
    MOVE U-GEN(UR-CX) TO SQE-UD-GEN(UR-SQ-SLOT)
    ADD 1 TO UR-SQ-TAIL
    ADD 1 TO UR-SQ-PENDING
    ADD 1 TO UR-SQ-SLOT
    IF UR-SQ-SLOT > UR-SQ-ENTRIES
        MOVE C-ONE TO UR-SQ-SLOT
    END-IF
    MOVE "Y" TO U-RECV-ARM(UR-CX).

UR-QUEUE-SEND-SLAB.
    IF UR-SQ-PENDING >= UR-SQ-FLUSH-AT
        PERFORM UR-FLUSH-SQ
    END-IF
    MOVE ZERO TO UR-FD-TMP
    ADD UR-CX TO UR-FD-TMP
    SUBTRACT 1 FROM UR-FD-TMP
    MOVE UR-K-HDR-SEND TO SQE-HDR(UR-SQ-SLOT)
    MOVE UR-FD-TMP TO SQE-FD(UR-SQ-SLOT)
    MOVE ZERO TO SQE-TAIL0(UR-SQ-SLOT)
    MOVE UR-SEND-ADDR TO SQE-ADDR(UR-SQ-SLOT)
    MOVE UR-SEND-LEN TO SQE-LEN(UR-SQ-SLOT)
    MOVE UR-K-NOSIG TO SQE-OP-FLAGS(UR-SQ-SLOT)
    MOVE UR-CX TO SQE-UD-CX(UR-SQ-SLOT)
    MOVE UR-K-OP-3 TO SQE-UD-OPPAD(UR-SQ-SLOT)
    MOVE UR-S-IDX TO SQE-UD-AUX(UR-SQ-SLOT)
    MOVE U-GEN(UR-CX) TO SQE-UD-GEN(UR-SQ-SLOT)
    ADD 1 TO UR-SQ-TAIL
    ADD 1 TO UR-SQ-PENDING
    ADD 1 TO UR-SQ-SLOT
    IF UR-SQ-SLOT > UR-SQ-ENTRIES
        MOVE C-ONE TO UR-SQ-SLOT
    END-IF
    MOVE "Y" TO U-SEND-ACT(UR-CX).

UR-QUEUE-SEND-BSLAB.
    IF UR-SQ-PENDING >= UR-SQ-FLUSH-AT
        PERFORM UR-FLUSH-SQ
    END-IF
    MOVE ZERO TO UR-FD-TMP
    ADD UR-CX TO UR-FD-TMP
    SUBTRACT 1 FROM UR-FD-TMP
    MOVE UR-K-HDR-SEND TO SQE-HDR(UR-SQ-SLOT)
    MOVE UR-FD-TMP TO SQE-FD(UR-SQ-SLOT)
    MOVE ZERO TO SQE-TAIL0(UR-SQ-SLOT)
    MOVE UR-SEND-ADDR TO SQE-ADDR(UR-SQ-SLOT)
    MOVE UR-SEND-LEN TO SQE-LEN(UR-SQ-SLOT)
    MOVE UR-K-NOSIG TO SQE-OP-FLAGS(UR-SQ-SLOT)
    MOVE UR-CX TO SQE-UD-CX(UR-SQ-SLOT)
    MOVE UR-K-OP-7 TO SQE-UD-OPPAD(UR-SQ-SLOT)
    MOVE UR-S-IDX TO SQE-UD-AUX(UR-SQ-SLOT)
    MOVE U-GEN(UR-CX) TO SQE-UD-GEN(UR-SQ-SLOT)
    ADD 1 TO UR-SQ-TAIL
    ADD 1 TO UR-SQ-PENDING
    ADD 1 TO UR-SQ-SLOT
    IF UR-SQ-SLOT > UR-SQ-ENTRIES
        MOVE C-ONE TO UR-SQ-SLOT
    END-IF
    MOVE "Y" TO U-SEND-ACT(UR-CX).

UR-QUEUE-SEND-HOLD.
    IF UR-SQ-PENDING >= UR-SQ-FLUSH-AT
        PERFORM UR-FLUSH-SQ
    END-IF
    SET ADDRESS OF HOLD-AREA TO U-HOLD(UR-CX)
    SET UR-PTR-VAL TO ADDRESS OF HOLD-OUT
    MOVE UR-PTR-U64 TO UR-SEND-ADDR
    ADD HOLD-OUT-OFF TO UR-SEND-ADDR
    MOVE HOLD-OUT-LEN TO UR-SEND-LEN
    SUBTRACT HOLD-OUT-OFF FROM UR-SEND-LEN
    MOVE ZERO TO UR-FD-TMP
    ADD UR-CX TO UR-FD-TMP
    SUBTRACT 1 FROM UR-FD-TMP
    MOVE UR-K-HDR-SEND TO SQE-HDR(UR-SQ-SLOT)
    MOVE UR-FD-TMP TO SQE-FD(UR-SQ-SLOT)
    MOVE ZERO TO SQE-UD-AUX(UR-SQ-SLOT) SQE-TAIL0(UR-SQ-SLOT)
    MOVE UR-SEND-ADDR TO SQE-ADDR(UR-SQ-SLOT)
    MOVE UR-SEND-LEN TO SQE-LEN(UR-SQ-SLOT)
    MOVE UR-K-NOSIG TO SQE-OP-FLAGS(UR-SQ-SLOT)
    MOVE UR-CX TO SQE-UD-CX(UR-SQ-SLOT)
    MOVE UR-K-OP-4 TO SQE-UD-OPPAD(UR-SQ-SLOT)
    MOVE U-GEN(UR-CX) TO SQE-UD-GEN(UR-SQ-SLOT)
    ADD 1 TO UR-SQ-TAIL
    ADD 1 TO UR-SQ-PENDING
    ADD 1 TO UR-SQ-SLOT
    IF UR-SQ-SLOT > UR-SQ-ENTRIES
        MOVE C-ONE TO UR-SQ-SLOT
    END-IF
    MOVE "Y" TO U-SEND-ACT(UR-CX).

UR-RECYCLE-PBUF.
    MOVE UR-BID TO UR-IDX
    ADD 1 TO UR-IDX
    MOVE UR-PBUF-ADDR(UR-IDX) TO PB-ADDR(UR-PBUF-SLOT)
    MOVE UR-K-PBUF-LEN TO PB-LEN(UR-PBUF-SLOT)
    MOVE UR-BID TO PB-BID(UR-PBUF-SLOT)
    ADD 1 TO UR-PBUF-TAIL
    ADD 1 TO UR-PBUF-SLOT
    IF UR-PBUF-SLOT > UR-PBUF-CNT
        MOVE C-ONE TO UR-PBUF-SLOT
    END-IF.

UR-ENSURE-HOLD.
    IF U-HOLD(UR-CX) = NULL
        IF UR-HFREE-TOP > 0
            SET U-HOLD(UR-CX) TO UR-HFREE(UR-HFREE-TOP)
            SUBTRACT 1 FROM UR-HFREE-TOP
        ELSE
            ALLOCATE HOLD-SIZE CHARACTERS RETURNING U-HOLD(UR-CX)
        END-IF
        SET ADDRESS OF HOLD-AREA TO U-HOLD(UR-CX)
        MOVE ZERO TO HOLD-IN-LEN HOLD-OUT-LEN HOLD-OUT-OFF
        MOVE "N" TO HOLD-CLOSING
    ELSE
        SET ADDRESS OF HOLD-AREA TO U-HOLD(UR-CX)
    END-IF.

UR-ENQUEUE-WBUF.
    IF WLEN <= 0
        EXIT PARAGRAPH
    END-IF
    IF U-SEND-ACT(UR-CX) = "N" AND WLEN <= UR-SBUF-BODY-CAP AND UR-SFREE-TOP > 0
        MOVE UR-SFREE(UR-SFREE-TOP) TO UR-S-IDX
        SUBTRACT 1 FROM UR-SFREE-TOP
        SET ADDRESS OF UR-SBUF-REC TO UR-SBUF-PTR(UR-S-IDX)
        MOVE WBUF(1:WLEN) TO UR-SBUF-B(1:WLEN)
        MOVE WLEN TO UR-SLEN(UR-S-IDX)
        MOVE UR-SBUF-BASE(UR-S-IDX) TO UR-SEND-ADDR
        ADD 4 TO UR-SEND-ADDR
        MOVE WLEN TO UR-SEND-LEN
        PERFORM UR-QUEUE-SEND-SLAB
        MOVE ZERO TO WLEN
        EXIT PARAGRAPH
    END-IF
    IF U-SEND-ACT(UR-CX) = "N" AND WLEN <= UR-BSBUF-LEN AND UR-BSFREE-TOP > 0
        MOVE UR-BSFREE(UR-BSFREE-TOP) TO UR-S-IDX
        SUBTRACT 1 FROM UR-BSFREE-TOP
        SET ADDRESS OF UR-BSBUF-VIEW TO UR-BSBUF-PTR(UR-S-IDX)
        MOVE WBUF(1:WLEN) TO UR-BSBUF-VIEW(1:WLEN)
        MOVE WLEN TO UR-BSLEN(UR-S-IDX)
        MOVE UR-BSBUF-ADDR(UR-S-IDX) TO UR-SEND-ADDR
        MOVE WLEN TO UR-SEND-LEN
        PERFORM UR-QUEUE-SEND-BSLAB
        MOVE ZERO TO WLEN
        EXIT PARAGRAPH
    END-IF
    PERFORM UR-ENSURE-HOLD
    IF U-SEND-ACT(UR-CX) = "N" AND HOLD-OUT-OFF = HOLD-OUT-LEN
        MOVE ZERO TO HOLD-OUT-LEN HOLD-OUT-OFF
    END-IF
    MOVE HOLD-OUT-LEN TO IO-LEN
    ADD WLEN TO IO-LEN
    IF IO-LEN > 98304
        MOVE "Y" TO DEAD
        MOVE ZERO TO WLEN
        EXIT PARAGRAPH
    END-IF
    MOVE WBUF(1:WLEN) TO HOLD-OUT(HOLD-OUT-LEN + 1:WLEN)
    ADD WLEN TO HOLD-OUT-LEN
    MOVE ZERO TO WLEN
    IF U-SEND-ACT(UR-CX) = "N"
        PERFORM UR-QUEUE-SEND-HOLD
    END-IF.

UR-CLOSE-CONN.
    IF U-STATE(UR-CX) NOT = "A"
        EXIT PARAGRAPH
    END-IF
    MOVE "F" TO U-STATE(UR-CX)
    MOVE "N" TO U-SEND-ACT(UR-CX) U-PEND-CLS(UR-CX)
    ADD 1 TO U-GEN(UR-CX)
    IF U-HOLD(UR-CX) NOT = NULL
        IF UR-HFREE-TOP < 256
            ADD 1 TO UR-HFREE-TOP
            SET UR-HFREE(UR-HFREE-TOP) TO U-HOLD(UR-CX)
        ELSE
            FREE U-HOLD(UR-CX)
        END-IF
        SET U-HOLD(UR-CX) TO NULL
    END-IF
    IF UR-SQ-PENDING >= UR-SQ-FLUSH-M1
        PERFORM UR-FLUSH-SQ
    END-IF
    IF U-RECV-ARM(UR-CX) = "Y"
        MOVE "N" TO U-RECV-ARM(UR-CX)
        MOVE ZERO TO UR-FD-TMP
        ADD UR-CX TO UR-FD-TMP
        SUBTRACT 1 FROM UR-FD-TMP
        MOVE UR-K-HDR-CANCEL TO SQE-HDR(UR-SQ-SLOT)
        MOVE UR-FD-TMP TO SQE-FD(UR-SQ-SLOT)
        MOVE ZERO TO SQE-ADDR(UR-SQ-SLOT) SQE-LEN(UR-SQ-SLOT)
            SQE-UD-AUX(UR-SQ-SLOT) SQE-UD-GEN(UR-SQ-SLOT)
            SQE-TAIL0(UR-SQ-SLOT)
        MOVE UR-K-CAN-FL TO SQE-OP-FLAGS(UR-SQ-SLOT)
        MOVE UR-CX TO SQE-UD-CX(UR-SQ-SLOT)
        MOVE UR-K-OP-6 TO SQE-UD-OPPAD(UR-SQ-SLOT)
        ADD 1 TO UR-SQ-TAIL
        ADD 1 TO UR-SQ-PENDING
        ADD 1 TO UR-SQ-SLOT
        IF UR-SQ-SLOT > UR-SQ-ENTRIES
            MOVE C-ONE TO UR-SQ-SLOT
        END-IF
    END-IF
    MOVE UR-K-HDR-CLOSE TO SQE-HDR(UR-SQ-SLOT)
    MOVE ZERO TO SQE-FD(UR-SQ-SLOT) SQE-ADDR(UR-SQ-SLOT)
        SQE-LEN(UR-SQ-SLOT) SQE-OP-FLAGS(UR-SQ-SLOT)
        SQE-UD-AUX(UR-SQ-SLOT) SQE-UD-GEN(UR-SQ-SLOT)
    MOVE UR-CX TO SQE-UD-CX(UR-SQ-SLOT)
    MOVE UR-K-OP-5 TO SQE-UD-OPPAD(UR-SQ-SLOT)
    MOVE ZERO TO SQE-FILE-IDX(UR-SQ-SLOT)
    ADD UR-CX TO SQE-FILE-IDX(UR-SQ-SLOT)
    ADD 1 TO UR-SQ-TAIL
    ADD 1 TO UR-SQ-PENDING
    ADD 1 TO UR-SQ-SLOT
    IF UR-SQ-SLOT > UR-SQ-ENTRIES
        MOVE C-ONE TO UR-SQ-SLOT
    END-IF.

UR-EVENT-LOOP.
    PERFORM UNTIL STOP-FLAG = "Y"
        MOVE UR-PBUF-TAIL TO PB-RESV(1)
        MOVE UR-SQ-TAIL TO UR-KSQ-TAIL
        MOVE UR-CQ-HEAD TO UR-KCQ-HEAD
        CALL "syscall" USING BY VALUE SYS-IO-URING-ENTER
            BY VALUE UR-ENTER-FD BY VALUE UR-SQ-PENDING BY VALUE C-ONE
            BY VALUE UR-ENTER-WAIT-FL BY VALUE C-ZERO-U64 BY VALUE C-ZERO-U64
            RETURNING CALL-RESULT
        IF CALL-INT > 0 AND CALL-INT < UR-SQ-PENDING
            SUBTRACT CALL-INT FROM UR-SQ-PENDING
        ELSE
            IF CALL-INT >= 0
                MOVE ZERO TO UR-SQ-PENDING
            END-IF
        END-IF
        IF CALL-INT < 0
            IF SYS-ERRNO = E-INTR OR SYS-ERRNO = E-AGAIN
                EXIT PERFORM CYCLE
            END-IF
            EXIT PERFORM
        END-IF
        MOVE UR-KCQ-TAIL TO UR-CQ-TAIL-SNAP
        PERFORM UNTIL UR-CQ-HEAD = UR-CQ-TAIL-SNAP
            MOVE CQE-UD(UR-CQ-SLOT) TO UR-UD-U64
            MOVE CQE-RES(UR-CQ-SLOT) TO UR-RES
            MOVE CQE-FL-LO(UR-CQ-SLOT) TO UR-FL-LO
            MOVE CQE-BID(UR-CQ-SLOT) TO UR-BID
            ADD 1 TO UR-CQ-HEAD
            ADD 1 TO UR-CQ-SLOT
            IF UR-CQ-SLOT > UR-CQ-ENTRIES
                MOVE C-ONE TO UR-CQ-SLOT
            END-IF
            EVALUATE UR-UD-OP
                WHEN 2
                    PERFORM 1 TIMES
                        MOVE UR-UD-CX TO UR-CX
                        IF UR-UD-GEN = U-GEN(UR-CX) AND U-FLAGS(UR-CX) = "ANYN"
                           AND U-HOLD(UR-CX) = NULL
                           AND (UR-FL-LO = 3 OR UR-FL-LO = 7) AND UR-RES > 0
                            MOVE UR-BID TO UR-IDX
                            ADD 1 TO UR-IDX
                            MOVE UR-RES TO RLEN
                            SET ADDRESS OF RBUF-VIEW TO UR-PBUF-PTR(UR-IDX)
                            MOVE UR-PBUF-M1(UR-IDX) TO UR-RBUF-M1
                            MOVE "Y" TO UR-USING-PBUF
                        ELSE
                            PERFORM UR-PREP-RECV-COLD
                            IF F-HAS-DATA = "N"
                                EXIT PERFORM
                            END-IF
                        END-IF
                        MOVE RLEN TO RLEN-END
                        ADD 1 TO RLEN-END
                        MOVE ALL-LF-16 TO RBUF-VIEW(RLEN-END:16)
                        MOVE C-ONE TO RPOS
                        MOVE ZERO TO WLEN
                        MOVE "NNNN" TO CONN-FLAGS
                        MOVE "N" TO UR-FAST-DONE
                        *> Generic HTTP/1.1 framing loop; every request is answered by
                        *> Muro-emitted COBOL in core/htcpcp.cob.
                        PERFORM UNTIL RPOS > RLEN
                            IF WLEN > WBUF-ROOM
                                PERFORM UR-ENQUEUE-WBUF
                                IF DEAD = "Y"
                                    EXIT PERFORM
                                END-IF
                            END-IF
                            MOVE "INNNNNYN" TO F-FLAG-GRP
                            MOVE LOW-VALUES TO F-ZERO-GRP
                            MOVE RPOS TO F-CT-POS F-AA-POS
                            MOVE RPOS TO P
                            PERFORM FOREVER
                                IF RBUF-VIEW(P:1) <= " "
                                    EXIT PERFORM
                                END-IF
                                IF RBUF-VIEW(P + 1:1) <= " "
                                    ADD 1 TO P
                                    EXIT PERFORM
                                END-IF
                                IF RBUF-VIEW(P + 2:1) <= " "
                                    ADD 2 TO P
                                    EXIT PERFORM
                                END-IF
                                IF RBUF-VIEW(P + 3:1) <= " "
                                    ADD 3 TO P
                                    EXIT PERFORM
                                END-IF
                                IF RBUF-VIEW(P + 4:1) <= " "
                                    ADD 4 TO P
                                    EXIT PERFORM
                                END-IF
                                IF RBUF-VIEW(P + 5:1) <= " "
                                    ADD 5 TO P
                                    EXIT PERFORM
                                END-IF
                                IF RBUF-VIEW(P + 6:1) <= " "
                                    ADD 6 TO P
                                    EXIT PERFORM
                                END-IF
                                IF RBUF-VIEW(P + 7:1) <= " "
                                    ADD 7 TO P
                                    EXIT PERFORM
                                END-IF
                                ADD 8 TO P
                            END-PERFORM
                            IF P > RLEN
                                PERFORM CHECK-HEAD-LIMIT
                                MOVE "Y" TO F-RL-DONE
                            ELSE
                                IF RBUF-VIEW(P:1) NOT = " "
                                    MOVE "N" TO F-USE-FRAMED
                                    IF RBUF-VIEW(P:1) NOT = X"0A"
                                        PERFORM UNTIL RBUF-VIEW(P:1) = X"0A"
                                            ADD 1 TO P
                                        END-PERFORM
                                    END-IF
                                    IF P > RLEN
                                        PERFORM CHECK-HEAD-LIMIT
                                    ELSE
                                        ADD 1 TO P
                                        MOVE "R" TO F-STATE
                                    END-IF
                                    MOVE "Y" TO F-RL-DONE
                                ELSE
                                    MOVE P TO F-M-LEN
                                    SUBTRACT RPOS FROM F-M-LEN
                                    ADD 1 TO P
                                END-IF
                            END-IF
                            IF F-RL-DONE = "N"
                                MOVE P TO F-T-POS
                                MOVE UR-RBUF-M1 TO UR-SCAN-ADDR
                                ADD P-U TO UR-SCAN-ADDR
                                MOVE RLEN-END TO UR-SCAN-LEN-LO
                                SUBTRACT P FROM UR-SCAN-LEN-LO
                                ADD 1 TO UR-SCAN-LEN-LO
                                CALL "memchr" USING BY VALUE UR-SCAN-PTR
                                    BY VALUE UR-SCAN-LF BY VALUE UR-SCAN-LEN
                                    RETURNING UR-SCAN-RES-P
                                SUBTRACT UR-RBUF-M1-U32 FROM UR-SCAN-RES-U32
                                MOVE UR-SCAN-RES-LO TO Q
                                IF Q > RLEN
                                    PERFORM CHECK-HEAD-LIMIT
                                ELSE
                                    MOVE Q TO F-T-LEN
                                    SUBTRACT F-T-POS FROM F-T-LEN
                                    IF F-T-LEN >= 10 AND RBUF-VIEW(Q - 10:10) = HTTP11-TAIL
                                        SUBTRACT 10 FROM F-T-LEN
                                        MOVE Q TO P
                                        ADD 1 TO P
                                        MOVE "R" TO F-STATE
                                    ELSE
                                        IF F-T-LEN >= 10 AND RBUF-VIEW(Q - 10:10) = HTTP10-TAIL
                                            MOVE "Y" TO F-HTTP10
                                            SUBTRACT 10 FROM F-T-LEN
                                            MOVE Q TO P
                                            ADD 1 TO P
                                            MOVE "R" TO F-STATE
                                        ELSE
                                            MOVE "N" TO F-USE-FRAMED
                                            MOVE Q TO P
                                            IF Q > RPOS AND RBUF-VIEW(Q - 1:1) = X"0D"
                                                SUBTRACT 1 FROM Q
                                            END-IF
                                            MOVE Q TO S
                                            SUBTRACT RPOS FROM S
                                            IF S >= 8
                                                SUBTRACT 8 FROM Q
                                                IF RBUF-VIEW(Q:8) = "HTTP/1.0"
                                                    MOVE "Y" TO F-HTTP10
                                                END-IF
                                            END-IF
                                            ADD 1 TO P
                                            MOVE "R" TO F-STATE
                                        END-IF
                                    END-IF
                                END-IF
                            END-IF
                            IF F-STATE = "R"
                                PERFORM FOREVER
                                    EVALUATE RBUF-VIEW(P:1)
                                        WHEN X"0D"
                                            IF P >= RLEN
                                                PERFORM CHECK-HEAD-LIMIT
                                                EXIT PERFORM
                                            END-IF
                                            IF RBUF-VIEW(P + 1:1) = X"0A"
                                                ADD 2 TO P
                                                MOVE "H" TO F-STATE
                                                EXIT PERFORM
                                            END-IF
                                            ADD 1 TO P
                                            PERFORM UNTIL RBUF-VIEW(P:1) = X"0A"
                                                ADD 1 TO P
                                            END-PERFORM
                                            ADD 1 TO P
                                        WHEN X"0A"
                                            IF P > RLEN
                                                PERFORM CHECK-HEAD-LIMIT
                                                EXIT PERFORM
                                            END-IF
                                            ADD 1 TO P
                                            MOVE "H" TO F-STATE
                                            EXIT PERFORM
                                        WHEN "C"
                                            IF RBUF-VIEW(P:8) = "Content-"
                                                IF RBUF-VIEW(P + 5:8) = "nt-Type:"
                                                    ADD 13 TO P
                                                    IF RBUF-VIEW(P:1) = " "
                                                        ADD 1 TO P
                                                    END-IF
                                                    MOVE P TO F-CT-POS
                                                    MOVE UR-RBUF-M1 TO UR-SCAN-ADDR
                                                    ADD P-U TO UR-SCAN-ADDR
                                                    MOVE RLEN-END TO UR-SCAN-LEN-LO
                                                    SUBTRACT P FROM UR-SCAN-LEN-LO
                                                    ADD 1 TO UR-SCAN-LEN-LO
                                                    CALL "memchr" USING BY VALUE UR-SCAN-PTR
                                                        BY VALUE UR-SCAN-LF BY VALUE UR-SCAN-LEN
                                                        RETURNING UR-SCAN-RES-P
                                                    SUBTRACT UR-RBUF-M1-U32 FROM UR-SCAN-RES-U32
                                                    MOVE UR-SCAN-RES-LO TO P
                                                    MOVE P TO F-CT-LEN
                                                    IF P > F-CT-POS AND RBUF-VIEW(P - 1:1) = X"0D"
                                                        SUBTRACT 1 FROM F-CT-LEN
                                                    END-IF
                                                    SUBTRACT F-CT-POS FROM F-CT-LEN
                                                    ADD 1 TO P
                                                ELSE
                                                    IF RBUF-VIEW(P + 7:8) = "-Length:"
                                                        ADD 15 TO P
                                                        IF RBUF-VIEW(P:1) = " "
                                                            ADD 1 TO P
                                                        END-IF
                                                        IF RBUF-VIEW(P:1) >= "0" AND RBUF-VIEW(P:1) <= "9"
                                                           AND RBUF-VIEW(P + 1:2) = X"0D0A"
                                                            MOVE RBUF-VIEW(P:1) TO CH-X
                                                            MOVE ZERO TO NUM-VAL
                                                            ADD CH-N TO NUM-VAL
                                                            SUBTRACT 48 FROM NUM-VAL
                                                            ADD 3 TO P
                                                            IF P <= RLEN-END
                                                                IF F-HAS-CL = "Y" AND F-CLEN NOT = NUM-VAL
                                                                    MOVE "B" TO F-STATE
                                                                    EXIT PERFORM
                                                                ELSE
                                                                    MOVE NUM-VAL TO F-CLEN
                                                                    MOVE "Y" TO F-HAS-CL
                                                                END-IF
                                                            END-IF
                                                        ELSE
                                                            PERFORM PARSE-CL-VAL-SLOW
                                                            IF F-BAD-CL = "Y"
                                                                MOVE "B" TO F-STATE
                                                                EXIT PERFORM
                                                            END-IF
                                                        END-IF
                                                    ELSE
                                                        PERFORM PARSE-HEADER-CI
                                                        IF F-BAD-CL = "Y"
                                                            MOVE "B" TO F-STATE
                                                            EXIT PERFORM
                                                        END-IF
                                                    END-IF
                                                END-IF
                                            ELSE
                                                IF RBUF-VIEW(P:8) = "Connecti"
                                                   AND RBUF-VIEW(P + 3:8) = "nection:"
                                                    ADD 11 TO P
                                                    PERFORM PARSE-CONN-VAL
                                                ELSE
                                                    PERFORM PARSE-HEADER-CI
                                                    IF F-BAD-CL = "Y"
                                                        MOVE "B" TO F-STATE
                                                        EXIT PERFORM
                                                    END-IF
                                                END-IF
                                            END-IF
                                        WHEN "A"
                                            IF RBUF-VIEW(P:8) = "Accept-A"
                                               AND RBUF-VIEW(P + 8:8) = "dditions"
                                               AND RBUF-VIEW(P + 16:1) = ":"
                                                ADD 17 TO P
                                                IF RBUF-VIEW(P:1) = " "
                                                    ADD 1 TO P
                                                END-IF
                                                ADD 1 TO F-AA-COUNT
                                                MOVE P TO F-AA-POS
                                                MOVE UR-RBUF-M1 TO UR-SCAN-ADDR
                                                ADD P-U TO UR-SCAN-ADDR
                                                MOVE RLEN-END TO UR-SCAN-LEN-LO
                                                SUBTRACT P FROM UR-SCAN-LEN-LO
                                                ADD 1 TO UR-SCAN-LEN-LO
                                                CALL "memchr" USING BY VALUE UR-SCAN-PTR
                                                    BY VALUE UR-SCAN-LF BY VALUE UR-SCAN-LEN
                                                    RETURNING UR-SCAN-RES-P
                                                SUBTRACT UR-RBUF-M1-U32 FROM UR-SCAN-RES-U32
                                                MOVE UR-SCAN-RES-LO TO P
                                                MOVE P TO F-AA-LEN
                                                IF P > F-AA-POS AND RBUF-VIEW(P - 1:1) = X"0D"
                                                    SUBTRACT 1 FROM F-AA-LEN
                                                END-IF
                                                SUBTRACT F-AA-POS FROM F-AA-LEN
                                                ADD 1 TO P
                                            ELSE
                                                PERFORM PARSE-HEADER-CI
                                                IF F-BAD-CL = "Y"
                                                    MOVE "B" TO F-STATE
                                                    EXIT PERFORM
                                                END-IF
                                            END-IF
                                        WHEN "c"
                                            PERFORM PARSE-HEADER-CI
                                            IF F-BAD-CL = "Y"
                                                MOVE "B" TO F-STATE
                                                EXIT PERFORM
                                            END-IF
                                        WHEN "a"
                                            PERFORM PARSE-HEADER-CI
                                            IF F-BAD-CL = "Y"
                                                MOVE "B" TO F-STATE
                                                EXIT PERFORM
                                            END-IF
                                        WHEN " "
                                            PERFORM PARSE-HEADER-CI
                                            IF F-BAD-CL = "Y"
                                                MOVE "B" TO F-STATE
                                                EXIT PERFORM
                                            END-IF
                                        WHEN X"09"
                                            PERFORM PARSE-HEADER-CI
                                            IF F-BAD-CL = "Y"
                                                MOVE "B" TO F-STATE
                                                EXIT PERFORM
                                            END-IF
                                        WHEN OTHER
                                            ADD 1 TO P
                                            MOVE UR-RBUF-M1 TO UR-SCAN-ADDR
                                            ADD P-U TO UR-SCAN-ADDR
                                            MOVE RLEN-END TO UR-SCAN-LEN-LO
                                            SUBTRACT P FROM UR-SCAN-LEN-LO
                                            ADD 1 TO UR-SCAN-LEN-LO
                                            CALL "memchr" USING BY VALUE UR-SCAN-PTR
                                                BY VALUE UR-SCAN-LF BY VALUE UR-SCAN-LEN
                                                RETURNING UR-SCAN-RES-P
                                            SUBTRACT UR-RBUF-M1-U32 FROM UR-SCAN-RES-U32
                                            MOVE UR-SCAN-RES-LO TO P
                                            ADD 1 TO P
                                    END-EVALUATE
                                END-PERFORM
                            END-IF
                            IF F-STATE NOT = "H"
                                IF F-STATE = "B"
                                    PERFORM CALL-BAD-FRAME-WBUF
                                    MOVE "Y" TO CLOSE-AFTER
                                END-IF
                                EXIT PERFORM
                            END-IF
                            MOVE P TO F-NEED
                            SUBTRACT RPOS FROM F-NEED
                            ADD F-CLEN TO F-NEED
                            IF F-NEED > SLICE-CAP OR F-NEED < 1
                                PERFORM CALL-BAD-FRAME-WBUF
                                MOVE "Y" TO CLOSE-AFTER
                                EXIT PERFORM
                            END-IF
                            MOVE P TO BODY-END
                            ADD F-CLEN TO BODY-END
                            IF BODY-END > RLEN-END
                                EXIT PERFORM
                            END-IF
                            IF F-HTTP10 = "Y" AND F-KEEP = "N"
                                MOVE "Y" TO F-CLOSE
                            END-IF
                            IF F-USE-FRAMED = "Y" AND F-AA-COUNT <= 1
                                MOVE F-M-LEN-U TO AT-METHOD-L
                                IF F-M-LEN <= 8
                                    MOVE RBUF-VIEW(RPOS:8) TO AT-METHOD-B(1:8)
                                ELSE
                                    MOVE RBUF-VIEW(RPOS:F-M-LEN) TO AT-METHOD-B(1:F-M-LEN)
                                END-IF
                                MOVE F-T-LEN-U TO AT-TGT-L
                                IF F-T-LEN <= 64
                                    MOVE RBUF-VIEW(F-T-POS:16) TO AT-TGT-B(1:16)
                                    MOVE RBUF-VIEW(F-T-POS + 16:16) TO AT-TGT-B(17:16)
                                    MOVE RBUF-VIEW(F-T-POS + 32:16) TO AT-TGT-B(33:16)
                                    MOVE RBUF-VIEW(F-T-POS + 48:16) TO AT-TGT-B(49:16)
                                ELSE
                                    MOVE RBUF-VIEW(F-T-POS:F-T-LEN) TO AT-TGT-B(1:F-T-LEN)
                                END-IF
                                MOVE F-CT-LEN-U TO AT-CT-L
                                IF F-CT-LEN <= 32
                                    MOVE RBUF-VIEW(F-CT-POS:16) TO AT-CT-B(1:16)
                                    MOVE RBUF-VIEW(F-CT-POS + 16:16) TO AT-CT-B(17:16)
                                ELSE
                                    MOVE RBUF-VIEW(F-CT-POS:F-CT-LEN) TO AT-CT-B(1:F-CT-LEN)
                                END-IF
                                MOVE F-AA-LEN-U TO AT-AA-L
                                IF F-AA-LEN <= 64
                                    MOVE RBUF-VIEW(F-AA-POS:16) TO AT-AA-B(1:16)
                                    MOVE RBUF-VIEW(F-AA-POS + 16:16) TO AT-AA-B(17:16)
                                    MOVE RBUF-VIEW(F-AA-POS + 32:16) TO AT-AA-B(33:16)
                                    MOVE RBUF-VIEW(F-AA-POS + 48:16) TO AT-AA-B(49:16)
                                ELSE
                                    MOVE RBUF-VIEW(F-AA-POS:F-AA-LEN) TO AT-AA-B(1:F-AA-LEN)
                                END-IF
                                MOVE F-CLEN-U TO AT-BODY-L
                                IF F-CLEN <= 8
                                    MOVE RBUF-VIEW(P:8) TO AT-BODY-B(1:8)
                                ELSE
                                    MOVE RBUF-VIEW(P:F-CLEN) TO AT-BODY-B(1:F-CLEN)
                                END-IF
                                IF WLEN = 0 AND (BODY-END > RLEN OR F-CLOSE = "Y")
                                   AND U-SEND-ACT(UR-CX) = "N" AND UR-SFREE-TOP > 0
                                    MOVE UR-SFREE(UR-SFREE-TOP) TO UR-S-IDX
                                    SUBTRACT 1 FROM UR-SFREE-TOP
                                    SET ADDRESS OF UR-SBUF-REC TO UR-SBUF-PTR(UR-S-IDX)
                                    CALL "REPLY-AT" USING BY REFERENCE
                                        AT-METHOD AT-TGT AT-CT AT-AA AT-BODY UR-SBUF-REC
                                    ADD F-NEED TO RPOS
                                    IF F-CLOSE = "Y"
                                        MOVE "Y" TO CLOSE-AFTER
                                    END-IF
                                    IF UR-SBUF-L-S > 0
                                        MOVE UR-SBUF-L-S TO UR-SLEN(UR-S-IDX)
                                        IF UR-SQ-PENDING >= UR-SQ-FLUSH-AT
                                            PERFORM UR-FLUSH-SQ
                                        END-IF
                                        MOVE ZERO TO UR-FD-TMP
                                        ADD UR-CX TO UR-FD-TMP
                                        SUBTRACT 1 FROM UR-FD-TMP
                                        MOVE UR-K-HDR-SEND TO SQE-HDR(UR-SQ-SLOT)
                                        MOVE UR-FD-TMP TO SQE-FD(UR-SQ-SLOT)
                                        MOVE ZERO TO SQE-TAIL0(UR-SQ-SLOT)
                                        MOVE UR-SBUF-BASE(UR-S-IDX) TO UR-SEND-ADDR
                                        ADD 4 TO UR-SEND-ADDR
                                        MOVE UR-SEND-ADDR TO SQE-ADDR(UR-SQ-SLOT)
                                        MOVE UR-SBUF-L-S TO SQE-LEN(UR-SQ-SLOT)
                                        MOVE UR-K-NOSIG TO SQE-OP-FLAGS(UR-SQ-SLOT)
                                        MOVE UR-CX TO SQE-UD-CX(UR-SQ-SLOT)
                                        MOVE UR-K-OP-3 TO SQE-UD-OPPAD(UR-SQ-SLOT)
                                        MOVE UR-S-IDX TO SQE-UD-AUX(UR-SQ-SLOT)
                                        MOVE U-GEN(UR-CX) TO SQE-UD-GEN(UR-SQ-SLOT)
                                        ADD 1 TO UR-SQ-TAIL
                                        ADD 1 TO UR-SQ-PENDING
                                        ADD 1 TO UR-SQ-SLOT
                                        IF UR-SQ-SLOT > UR-SQ-ENTRIES
                                            MOVE C-ONE TO UR-SQ-SLOT
                                        END-IF
                                        MOVE "Y" TO U-SEND-ACT(UR-CX)
                                        IF F-CLOSE = "N" AND UR-USING-PBUF = "Y"
                                            MOVE UR-PBUF-ADDR(UR-IDX) TO PB-ADDR(UR-PBUF-SLOT)
                                            MOVE UR-K-PBUF-LEN TO PB-LEN(UR-PBUF-SLOT)
                                            MOVE UR-BID TO PB-BID(UR-PBUF-SLOT)
                                            ADD 1 TO UR-PBUF-TAIL
                                            ADD 1 TO UR-PBUF-SLOT
                                            IF UR-PBUF-SLOT > UR-PBUF-CNT
                                                MOVE C-ONE TO UR-PBUF-SLOT
                                            END-IF
                                            IF U-RECV-ARM(UR-CX) = "N"
                                                PERFORM UR-QUEUE-RECV
                                            END-IF
                                            MOVE "Y" TO UR-FAST-DONE
                                        END-IF
                                    ELSE
                                        ADD 1 TO UR-SFREE-TOP
                                        MOVE UR-S-IDX TO UR-SFREE(UR-SFREE-TOP)
                                    END-IF
                                    EXIT PERFORM
                                END-IF
                                CALL "REPLY-AT" USING BY REFERENCE
                                    AT-METHOD AT-TGT AT-CT AT-AA AT-BODY RSP
                            ELSE
                                PERFORM CALL-REPLY-FULL
                            END-IF
                            ADD F-NEED TO RPOS
                            IF F-CLOSE = "Y"
                                MOVE "Y" TO CLOSE-AFTER
                            END-IF
                            IF RSP-L-S > 0
                                MOVE RSP-B(1:RSP-L-S) TO WBUF(WLEN + 1:RSP-L-S)
                                ADD RSP-L-S TO WLEN
                            END-IF
                            IF CLOSE-AFTER = "Y"
                                EXIT PERFORM
                            END-IF
                        END-PERFORM
                        IF UR-FAST-DONE = "Y"
                            EXIT PERFORM
                        END-IF
                        IF DEAD = "Y"
                            IF UR-USING-PBUF = "Y"
                                PERFORM UR-RECYCLE-PBUF
                            END-IF
                            PERFORM UR-CLOSE-CONN
                            EXIT PERFORM
                        END-IF
                        IF CLOSE-AFTER = "N" AND RPOS <= RLEN
                            MOVE RLEN TO KEEP-LEN
                            SUBTRACT RPOS FROM KEEP-LEN
                            ADD 1 TO KEEP-LEN
                            PERFORM UR-ENSURE-HOLD
                            MOVE RBUF-VIEW(RPOS:KEEP-LEN) TO HOLD-IN(1:KEEP-LEN)
                            MOVE KEEP-LEN TO HOLD-IN-LEN
                        END-IF
                        IF UR-USING-PBUF = "Y"
                            MOVE UR-PBUF-ADDR(UR-IDX) TO PB-ADDR(UR-PBUF-SLOT)
                            MOVE UR-K-PBUF-LEN TO PB-LEN(UR-PBUF-SLOT)
                            MOVE UR-BID TO PB-BID(UR-PBUF-SLOT)
                            ADD 1 TO UR-PBUF-TAIL
                            ADD 1 TO UR-PBUF-SLOT
                            IF UR-PBUF-SLOT > UR-PBUF-CNT
                                MOVE C-ONE TO UR-PBUF-SLOT
                            END-IF
                        END-IF
                        IF WLEN > 0
                            PERFORM UR-ENQUEUE-WBUF
                            IF DEAD = "Y"
                                PERFORM UR-CLOSE-CONN
                                EXIT PERFORM
                            END-IF
                        END-IF
                        IF CLOSE-AFTER = "Y"
                            IF U-SEND-ACT(UR-CX) = "N"
                                PERFORM UR-CLOSE-CONN
                            ELSE
                                MOVE "Y" TO U-PEND-CLS(UR-CX)
                            END-IF
                            EXIT PERFORM
                        END-IF
                        IF U-STATE(UR-CX) = "A" AND U-PEND-CLS(UR-CX) = "N" AND U-RECV-ARM(UR-CX) = "N"
                            PERFORM UR-QUEUE-RECV
                        END-IF
                    END-PERFORM
                WHEN 3
                    MOVE UR-UD-CX TO UR-CX
                    MOVE UR-UD-AUX TO UR-S-IDX
                    IF UR-UD-GEN = U-GEN(UR-CX) AND U-FLAGS(UR-CX) = "AYYN"
                       AND UR-RES >= UR-SLEN(UR-S-IDX) AND UR-RES > 0
                       AND U-HOLD(UR-CX) = NULL
                        ADD 1 TO UR-SFREE-TOP
                        MOVE UR-S-IDX TO UR-SFREE(UR-SFREE-TOP)
                        MOVE "N" TO U-SEND-ACT(UR-CX)
                    ELSE
                        PERFORM UR-ON-SEND-SLAB
                    END-IF
                WHEN 1
                    PERFORM UR-ON-ACCEPT
                WHEN 7
                    MOVE UR-UD-CX TO UR-CX
                    MOVE UR-UD-AUX TO UR-S-IDX
                    IF UR-UD-GEN = U-GEN(UR-CX) AND U-FLAGS(UR-CX) = "AYYN"
                       AND UR-RES >= UR-BSLEN(UR-S-IDX) AND UR-RES > 0
                       AND U-HOLD(UR-CX) = NULL
                        ADD 1 TO UR-BSFREE-TOP
                        MOVE UR-S-IDX TO UR-BSFREE(UR-BSFREE-TOP)
                        MOVE "N" TO U-SEND-ACT(UR-CX)
                    ELSE
                        PERFORM UR-ON-SEND-BSLAB
                    END-IF
                WHEN 4
                    PERFORM UR-ON-SEND-HOLD
                WHEN OTHER
                    CONTINUE
            END-EVALUATE
        END-PERFORM
    END-PERFORM.

UR-PREP-RECV-COLD.
    MOVE "N" TO F-HAS-DATA
    IF UR-UD-GEN NOT = U-GEN(UR-CX) OR U-STATE(UR-CX) NOT = "A"
        IF UR-FL-LO = 1 OR UR-FL-LO = 3 OR UR-FL-LO = 5 OR UR-FL-LO = 7
            PERFORM UR-RECYCLE-PBUF
        END-IF
        EXIT PARAGRAPH
    END-IF
    IF UR-FL-LO < 2 OR UR-FL-LO = 4 OR UR-FL-LO = 5
        MOVE "N" TO U-RECV-ARM(UR-CX)
    END-IF
    IF UR-RES <= 0
        IF UR-FL-LO = 1 OR UR-FL-LO = 3 OR UR-FL-LO = 5 OR UR-FL-LO = 7
            PERFORM UR-RECYCLE-PBUF
        END-IF
        IF UR-RES = -105 OR UR-RES = -11 OR UR-RES = -4
            IF U-PEND-CLS(UR-CX) = "N" AND U-RECV-ARM(UR-CX) = "N"
                PERFORM UR-QUEUE-RECV
            END-IF
            EXIT PARAGRAPH
        END-IF
        IF U-SEND-ACT(UR-CX) = "N"
            PERFORM UR-CLOSE-CONN
        ELSE
            MOVE "Y" TO U-PEND-CLS(UR-CX)
        END-IF
        EXIT PARAGRAPH
    END-IF
    IF U-PEND-CLS(UR-CX) = "Y"
        IF UR-FL-LO = 1 OR UR-FL-LO = 3 OR UR-FL-LO = 5 OR UR-FL-LO = 7
            PERFORM UR-RECYCLE-PBUF
        END-IF
        EXIT PARAGRAPH
    END-IF
    MOVE UR-BID TO UR-IDX
    ADD 1 TO UR-IDX
    IF U-HOLD(UR-CX) = NULL
        MOVE UR-RES TO RLEN
        SET ADDRESS OF RBUF-VIEW TO UR-PBUF-PTR(UR-IDX)
        MOVE UR-PBUF-M1(UR-IDX) TO UR-RBUF-M1
        MOVE "Y" TO UR-USING-PBUF
        MOVE "Y" TO F-HAS-DATA
        EXIT PARAGRAPH
    END-IF
    SET ADDRESS OF HOLD-AREA TO U-HOLD(UR-CX)
    MOVE HOLD-IN-LEN TO RLEN
    IF RLEN = 0
        IF HOLD-OUT-LEN = HOLD-OUT-OFF
            IF UR-HFREE-TOP < 256
                ADD 1 TO UR-HFREE-TOP
                SET UR-HFREE(UR-HFREE-TOP) TO U-HOLD(UR-CX)
            ELSE
                FREE U-HOLD(UR-CX)
            END-IF
            SET U-HOLD(UR-CX) TO NULL
        END-IF
        MOVE UR-RES TO RLEN
        SET ADDRESS OF RBUF-VIEW TO UR-PBUF-PTR(UR-IDX)
        MOVE UR-PBUF-M1(UR-IDX) TO UR-RBUF-M1
        MOVE "Y" TO UR-USING-PBUF
        MOVE "Y" TO F-HAS-DATA
        EXIT PARAGRAPH
    END-IF
    SET ADDRESS OF UR-PBUF-VIEW TO UR-PBUF-PTR(UR-IDX)
    MOVE RLEN TO IO-LEN
    ADD UR-RES TO IO-LEN
    IF IO-LEN > RBUF-CAP
        PERFORM UR-RECYCLE-PBUF
        MOVE ZERO TO WLEN
        MOVE "NNNN" TO CONN-FLAGS
        PERFORM CALL-BAD-FRAME-WBUF
        PERFORM UR-ENQUEUE-WBUF
        IF DEAD = "Y" OR U-SEND-ACT(UR-CX) = "N"
            PERFORM UR-CLOSE-CONN
        ELSE
            MOVE "Y" TO U-PEND-CLS(UR-CX)
        END-IF
        EXIT PARAGRAPH
    END-IF
    MOVE HOLD-IN(1:RLEN) TO RBUF(1:RLEN)
    MOVE UR-PBUF-VIEW(1:UR-RES) TO RBUF(RLEN + 1:UR-RES)
    MOVE IO-LEN TO RLEN
    MOVE ZERO TO HOLD-IN-LEN
    IF HOLD-OUT-LEN = HOLD-OUT-OFF
        IF UR-HFREE-TOP < 256
            ADD 1 TO UR-HFREE-TOP
            SET UR-HFREE(UR-HFREE-TOP) TO U-HOLD(UR-CX)
        ELSE
            FREE U-HOLD(UR-CX)
        END-IF
        SET U-HOLD(UR-CX) TO NULL
    END-IF
    PERFORM UR-RECYCLE-PBUF
    SET ADDRESS OF RBUF-VIEW TO ADDRESS OF RBUF
    MOVE UR-RBUF-STATIC-M1 TO UR-RBUF-M1
    MOVE "N" TO UR-USING-PBUF
    MOVE "Y" TO F-HAS-DATA.

UR-ON-ACCEPT.
    IF UR-RES >= 0 AND UR-RES < UR-MAX-FILES
        MOVE ZERO TO UR-CX
        ADD UR-RES TO UR-CX
        ADD 1 TO UR-CX
        ADD 1 TO U-GEN(UR-CX)
        IF U-HOLD(UR-CX) NOT = NULL
            IF UR-HFREE-TOP < 256
                ADD 1 TO UR-HFREE-TOP
                SET UR-HFREE(UR-HFREE-TOP) TO U-HOLD(UR-CX)
            ELSE
                FREE U-HOLD(UR-CX)
            END-IF
            SET U-HOLD(UR-CX) TO NULL
        END-IF
        MOVE "A" TO U-STATE(UR-CX)
        MOVE "N" TO U-SEND-ACT(UR-CX) U-RECV-ARM(UR-CX) U-PEND-CLS(UR-CX)
        PERFORM UR-QUEUE-RECV
    END-IF
    IF UR-FL-LO < 2 OR UR-FL-LO = 4 OR UR-FL-LO = 5
        PERFORM UR-QUEUE-ACCEPT
    END-IF.

UR-ON-SEND-SLAB.
    MOVE UR-UD-CX TO UR-CX
    MOVE UR-UD-AUX TO UR-S-IDX
    IF UR-UD-GEN NOT = U-GEN(UR-CX) OR U-STATE(UR-CX) NOT = "A"
        MOVE ZERO TO UR-SOFF(UR-S-IDX)
        ADD 1 TO UR-SFREE-TOP
        MOVE UR-S-IDX TO UR-SFREE(UR-SFREE-TOP)
        EXIT PARAGRAPH
    END-IF
    IF UR-RES > 0
        IF UR-RES >= UR-SLEN(UR-S-IDX)
            MOVE ZERO TO UR-SOFF(UR-S-IDX)
            ADD 1 TO UR-SFREE-TOP
            MOVE UR-S-IDX TO UR-SFREE(UR-SFREE-TOP)
            MOVE "N" TO U-SEND-ACT(UR-CX)
            IF U-HOLD(UR-CX) NOT = NULL
                SET ADDRESS OF HOLD-AREA TO U-HOLD(UR-CX)
                IF HOLD-OUT-LEN > HOLD-OUT-OFF
                    PERFORM UR-QUEUE-SEND-HOLD
                    EXIT PARAGRAPH
                END-IF
            END-IF
            IF U-PEND-CLS(UR-CX) = "Y"
                PERFORM UR-CLOSE-CONN
            END-IF
        ELSE
            ADD UR-RES TO UR-SOFF(UR-S-IDX)
            SUBTRACT UR-RES FROM UR-SLEN(UR-S-IDX)
            MOVE UR-SBUF-BASE(UR-S-IDX) TO UR-SEND-ADDR
            ADD 4 TO UR-SEND-ADDR
            ADD UR-SOFF(UR-S-IDX) TO UR-SEND-ADDR
            MOVE UR-SLEN(UR-S-IDX) TO UR-SEND-LEN
            PERFORM UR-QUEUE-SEND-SLAB
        END-IF
    ELSE
        IF UR-RES = -11 OR UR-RES = -4
            MOVE UR-SBUF-BASE(UR-S-IDX) TO UR-SEND-ADDR
            ADD 4 TO UR-SEND-ADDR
            ADD UR-SOFF(UR-S-IDX) TO UR-SEND-ADDR
            MOVE UR-SLEN(UR-S-IDX) TO UR-SEND-LEN
            PERFORM UR-QUEUE-SEND-SLAB
        ELSE
            MOVE ZERO TO UR-SOFF(UR-S-IDX)
            ADD 1 TO UR-SFREE-TOP
            MOVE UR-S-IDX TO UR-SFREE(UR-SFREE-TOP)
            MOVE "N" TO U-SEND-ACT(UR-CX)
            PERFORM UR-CLOSE-CONN
        END-IF
    END-IF.

UR-ON-SEND-BSLAB.
    MOVE UR-UD-CX TO UR-CX
    MOVE UR-UD-AUX TO UR-S-IDX
    IF UR-UD-GEN NOT = U-GEN(UR-CX) OR U-STATE(UR-CX) NOT = "A"
        MOVE ZERO TO UR-BSOFF(UR-S-IDX)
        ADD 1 TO UR-BSFREE-TOP
        MOVE UR-S-IDX TO UR-BSFREE(UR-BSFREE-TOP)
        EXIT PARAGRAPH
    END-IF
    IF UR-RES > 0
        IF UR-RES >= UR-BSLEN(UR-S-IDX)
            MOVE ZERO TO UR-BSOFF(UR-S-IDX)
            ADD 1 TO UR-BSFREE-TOP
            MOVE UR-S-IDX TO UR-BSFREE(UR-BSFREE-TOP)
            MOVE "N" TO U-SEND-ACT(UR-CX)
            IF U-HOLD(UR-CX) NOT = NULL
                SET ADDRESS OF HOLD-AREA TO U-HOLD(UR-CX)
                IF HOLD-OUT-LEN > HOLD-OUT-OFF
                    PERFORM UR-QUEUE-SEND-HOLD
                    EXIT PARAGRAPH
                END-IF
            END-IF
            IF U-PEND-CLS(UR-CX) = "Y"
                PERFORM UR-CLOSE-CONN
            END-IF
        ELSE
            ADD UR-RES TO UR-BSOFF(UR-S-IDX)
            SUBTRACT UR-RES FROM UR-BSLEN(UR-S-IDX)
            MOVE UR-BSBUF-ADDR(UR-S-IDX) TO UR-SEND-ADDR
            ADD UR-BSOFF(UR-S-IDX) TO UR-SEND-ADDR
            MOVE UR-BSLEN(UR-S-IDX) TO UR-SEND-LEN
            PERFORM UR-QUEUE-SEND-BSLAB
        END-IF
    ELSE
        IF UR-RES = -11 OR UR-RES = -4
            MOVE UR-BSBUF-ADDR(UR-S-IDX) TO UR-SEND-ADDR
            ADD UR-BSOFF(UR-S-IDX) TO UR-SEND-ADDR
            MOVE UR-BSLEN(UR-S-IDX) TO UR-SEND-LEN
            PERFORM UR-QUEUE-SEND-BSLAB
        ELSE
            MOVE ZERO TO UR-BSOFF(UR-S-IDX)
            ADD 1 TO UR-BSFREE-TOP
            MOVE UR-S-IDX TO UR-BSFREE(UR-BSFREE-TOP)
            MOVE "N" TO U-SEND-ACT(UR-CX)
            PERFORM UR-CLOSE-CONN
        END-IF
    END-IF.

UR-ON-SEND-HOLD.
    MOVE UR-UD-CX TO UR-CX
    IF UR-UD-GEN NOT = U-GEN(UR-CX) OR U-STATE(UR-CX) NOT = "A"
       OR U-HOLD(UR-CX) = NULL
        EXIT PARAGRAPH
    END-IF
    SET ADDRESS OF HOLD-AREA TO U-HOLD(UR-CX)
    IF UR-RES > 0
        ADD UR-RES TO HOLD-OUT-OFF
        IF HOLD-OUT-OFF < HOLD-OUT-LEN
            PERFORM UR-QUEUE-SEND-HOLD
        ELSE
            MOVE ZERO TO HOLD-OUT-LEN HOLD-OUT-OFF
            MOVE "N" TO U-SEND-ACT(UR-CX)
            IF U-PEND-CLS(UR-CX) = "Y"
                PERFORM UR-CLOSE-CONN
            ELSE
                IF HOLD-IN-LEN = 0
                    IF UR-HFREE-TOP < 256
                        ADD 1 TO UR-HFREE-TOP
                        SET UR-HFREE(UR-HFREE-TOP) TO U-HOLD(UR-CX)
                    ELSE
                        FREE U-HOLD(UR-CX)
                    END-IF
                    SET U-HOLD(UR-CX) TO NULL
                END-IF
            END-IF
        END-IF
    ELSE
        IF UR-RES = -11 OR UR-RES = -4
            PERFORM UR-QUEUE-SEND-HOLD
        ELSE
            MOVE "N" TO U-SEND-ACT(UR-CX)
            PERFORM UR-CLOSE-CONN
        END-IF
    END-IF.

>>END-IF
>>END-IF

END PROGRAM server.

>>IF LINUX DEFINED
IDENTIFICATION DIVISION.
PROGRAM-ID. muro_on_term.
DATA DIVISION.
WORKING-STORAGE SECTION.
01 STOP-FLAG           PIC X EXTERNAL.
PROCEDURE DIVISION.
    MOVE "Y" TO STOP-FLAG
    GOBACK.
END PROGRAM muro_on_term.
>>END-IF
