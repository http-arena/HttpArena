>>SOURCE FORMAT FREE
*> HTTP/1.1 host for the Muro-emitted HTCPCP core.
*> Sockets, accept, Content-Length framing, keep-alive, and pipelining.
*> All RFC 2324 protocol decisions live in core/htcpcp.cob.
*> CALL "REPLY-AT" answers a request the host has already framed.
*> CALL "REPLY" answers everything else.
*>
*> On Linux each worker runs its own SO_REUSEPORT listener and epoll loop,
*> indexing connections directly by file descriptor with lazy hold buffers
*> and zero-copy request/response fast paths. On macOS the same framing
*> and connection table run over a compact active-fd poll loop.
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
78 EPOLL-CTL-MOD       VALUE 3.
78 EPOLLIN             VALUE 1.
78 EPOLLOUT            VALUE 4.
78 MAX-EVENTS          VALUE 512.
>>IF ARM64 DEFINED
78 SYS-EPOLL-PWAIT     VALUE 22.
78 SYS-SENDTO          VALUE 206.
78 SYS-RECVFROM        VALUE 207.
78 SYS-ACCEPT4         VALUE 242.
>>ELSE
78 SYS-SENDTO          VALUE 44.
78 SYS-RECVFROM        VALUE 45.
78 SYS-EPOLL-WAIT      VALUE 232.
78 SYS-ACCEPT4         VALUE 288.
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
01 C-FOUR              BINARY-LONG VALUE 4.
01 C-FIVE              BINARY-LONG VALUE 5.
01 C-EIGHT             BINARY-LONG VALUE 8.
01 C-THIRTEEN          BINARY-LONG VALUE 13.
01 C-SEVENTEEN         BINARY-LONG VALUE 17.
01 C-27                BINARY-LONG VALUE 27.
01 C-28                BINARY-LONG VALUE 28.
01 C-29                BINARY-LONG VALUE 29.
01 C-31                BINARY-LONG VALUE 31.
01 C-38                BINARY-LONG VALUE 38.
01 C-41                BINARY-LONG VALUE 41.
01 C-47                BINARY-LONG VALUE 47.
01 C-59                BINARY-LONG VALUE 59.
01 C-NINETEEN          BINARY-LONG VALUE 19.
01 C-THIRTYTWO         BINARY-LONG VALUE 32.
01 C-EIGHTY            BINARY-LONG VALUE 80.
01 C-TGT-CAP           BINARY-LONG VALUE 4096.
01 C-AA-CAP            BINARY-LONG VALUE 4096.
01 C-BDY-CAP           BINARY-LONG VALUE 4096.
01 C-NEG-ONE           BINARY-LONG VALUE -1.
01 C-RBUF-CAP          BINARY-LONG VALUE 16384.
01 C-BAD-LEN           BINARY-LONG VALUE 85.
01 HOLD-SIZE           BINARY-LONG VALUE 114688.
01 OPT-ONE             BINARY-LONG VALUE 1.
01 LF-CHAR             PIC X VALUE X"0A".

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

*> Event loop structures.
>>IF LINUX DEFINED
01 EP-FD               BINARY-LONG VALUE -1.
01 NEV                 BINARY-LONG.
01 EV-I                BINARY-LONG.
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

*> Per-connection metadata indexed by CX = SOCK + 1 (24 bytes aligned).
01 CONN-TABLE.
   05 CONN OCCURS 65536 TIMES.
      10 C-HOLD        USAGE POINTER.
      10 C-IN-LEN      BINARY-LONG.
      10 C-OUT-LEN     BINARY-LONG.
      10 C-OUT-OFF     BINARY-LONG.
>>IF LINUX DEFINED
      10 C-CLOSING     PIC X.
      10 FILLER        PIC X(3).
>>ELSE
      10 C-PNUM        BINARY-LONG.
      10 C-CLOSING     PIC X.
      10 FILLER        PIC X(3).
>>END-IF

01 SOCK                BINARY-LONG.
01 CX                  BINARY-LONG.

*> Shared hot request/response buffers (L1-resident).
*> REQ-WRAP overlays REQ so non-pipelined requests (RPOS = 1) pass directly
*> to CALL "REPLY" without copying request bytes. 16448 bytes gives 64 bytes
*> of slack past RBUF-CAP (16384) for sentinel LF, unrolled scans, and header checks.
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
*> Slice ABI for REPLY-AT: 4-byte length, then only the bytes the run reads.
*> Each group is 4100 bytes, the external Slice ABI (length plus 4096).
01 AT-METHOD.
   03 AT-METHOD-L      USAGE BINARY-LONG UNSIGNED.
   03 AT-METHOD-B      PIC X(4096).
01 AT-TGT.
   03 AT-TGT-L         USAGE BINARY-LONG UNSIGNED.
   03 AT-TGT-B         PIC X(4096).
01 AT-CT.
   03 AT-CT-L          USAGE BINARY-LONG UNSIGNED.
   03 AT-CT-B          PIC X(4096).
01 AT-AA.
   03 AT-AA-L          USAGE BINARY-LONG UNSIGNED.
   03 AT-AA-B          PIC X(4096).
01 AT-BODY.
   03 AT-BODY-L        USAGE BINARY-LONG UNSIGNED.
   03 AT-BODY-B        PIC X(4096).
*> In-place slice headers. The 4 bytes before a field become its length
*> for the call, then those bytes are put back. REPLY-AT reads the field
*> from RBUF, so the hot path does not copy it.
01 SAVE-T              PIC X(4).
01 SAVE-C              PIC X(4).
01 SAVE-A              PIC X(4).
01 SAVE-B              PIC X(4).
01 VIEW-TGT BASED.
   03 VIEW-TGT-L       USAGE BINARY-LONG UNSIGNED.
   03 VIEW-TGT-B       PIC X(4096).
01 VIEW-CT BASED.
   03 VIEW-CT-L        USAGE BINARY-LONG UNSIGNED.
   03 VIEW-CT-B        PIC X(4096).
01 VIEW-AA BASED.
   03 VIEW-AA-L        USAGE BINARY-LONG UNSIGNED.
   03 VIEW-AA-B        PIC X(4096).
01 VIEW-BODY BASED.
   03 VIEW-BODY-L      USAGE BINARY-LONG UNSIGNED.
   03 VIEW-BODY-B      PIC X(4096).
01 WBUF                PIC X(98304).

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
01 BLOCKED             PIC X.
01 DEAD                PIC X.
01 CLOSE-AFTER         PIC X.

*> Framing scratch variables (all BINARY-LONG to stay in native C ops).
01 F-STATE             PIC X.
01 F-CLOSE             PIC X.
01 F-KEEP              PIC X.
01 F-HTTP10            PIC X.
01 F-BAD-CL            PIC X.
01 F-CANON             PIC X.
01 F-SAW-CT            PIC X.
01 F-SAW-AA            PIC X.
01 F-FAST              PIC X.
01 F-GOT               PIC X.
01 F-CLEN              BINARY-LONG.
01 F-NEED              BINARY-LONG.
01 F-NEED-U REDEFINES F-NEED BINARY-LONG UNSIGNED.
01 P                   BINARY-LONG.
01 Q                   BINARY-LONG.
01 S                   BINARY-LONG.
01 I                   BINARY-LONG.
01 LINE-LEN            BINARY-LONG.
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
01 M-POS               BINARY-LONG.
01 M-LEN               BINARY-LONG.
01 M-LEN-U REDEFINES M-LEN BINARY-LONG UNSIGNED.
01 T-POS               BINARY-LONG.
01 T-LEN               BINARY-LONG.
01 T-LEN-U REDEFINES T-LEN BINARY-LONG UNSIGNED.
01 C-POS               BINARY-LONG.
01 C-LEN               BINARY-LONG.
01 C-LEN-U REDEFINES C-LEN BINARY-LONG UNSIGNED.
01 A-POS               BINARY-LONG.
01 A-LEN               BINARY-LONG.
01 A-LEN-U REDEFINES A-LEN BINARY-LONG UNSIGNED.
01 B-POS               BINARY-LONG.
01 B-LEN               BINARY-LONG.
01 B-LEN-U REDEFINES B-LEN BINARY-LONG UNSIGNED.
01 BYTE-C              PIC X.
01 CH-X                PIC X.
01 CH-N REDEFINES CH-X BINARY-CHAR UNSIGNED.
01 NAME-BUF            PIC X(14).
01 CONN-BUF-V          PIC X(64).
01 CONN-VLEN           BINARY-LONG.
01 TALLY-N             BINARY-LONG.
01 UPPER-LETTERS       PIC X(26) VALUE "ABCDEFGHIJKLMNOPQRSTUVWXYZ".
01 LOWER-LETTERS       PIC X(26) VALUE "abcdefghijklmnopqrstuvwxyz".

01 BAD-RESP            PIC X(85) VALUE
    "HTTP/1.1 400 Bad Request" & X"0D0A" &
    "Content-Type: text/plain" & X"0D0A" &
    "Content-Length: 11" & X"0D0A" & X"0D0A" &
    "bad request".

LINKAGE SECTION.
01 SYS-ERRNO           BINARY-LONG BASED.
01 ENV-TEXT            PIC X(32) BASED.
01 HOLD-AREA.
   05 HOLD-IN          PIC X(16384).
   05 HOLD-OUT         PIC X(98304).

PROCEDURE DIVISION.
MAIN.
    CALL "signal" USING BY VALUE SIGPIPE BY VALUE SIG-IGN
        RETURNING CALL-RESULT
    PERFORM CHOOSE-WORKERS
    DISPLAY "muro-http-cobol listening on 0.0.0.0:8080 workers " WORKERS
    PERFORM SPAWN-WORKERS
    PERFORM OPEN-LISTENER
>>IF LINUX DEFINED
    PERFORM OPEN-EPOLL
    PERFORM EPOLL-LOOP
>>ELSE
    PERFORM INIT-POLL
    PERFORM POLL-LOOP
>>END-IF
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
    MOVE C-ONE TO FORK-I
    PERFORM UNTIL FORK-I >= WORKERS
        CALL "fork" RETURNING FORK-PID
        IF FORK-PID = 0
            EXIT PERFORM
        END-IF
        IF FORK-PID < 0
            DISPLAY "fork failed" UPON SYSERR
            STOP RUN RETURNING 1
        END-IF
        ADD 1 TO FORK-I
    END-PERFORM.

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

EPOLL-LOOP.
    PERFORM FOREVER
>>IF ARM64 DEFINED
        CALL "syscall" USING BY VALUE SYS-EPOLL-PWAIT BY VALUE EP-FD
            BY REFERENCE EV-LIST BY VALUE MAX-EVENTS BY VALUE -1
            BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
        CALL "syscall" USING BY VALUE SYS-EPOLL-WAIT BY VALUE EP-FD
            BY REFERENCE EV-LIST BY VALUE MAX-EVENTS BY VALUE -1
            RETURNING CALL-RESULT
>>END-IF
        MOVE CALL-INT TO NEV
        PERFORM VARYING EV-I FROM C-ONE BY 1 UNTIL EV-I > NEV
            MOVE EV-FD(EV-I) TO SOCK
            IF SOCK = LFD
                PERFORM ACCEPT-ONE
            ELSE
                MOVE SOCK TO CX
                ADD 1 TO CX
                IF C-OUT-LEN(CX) > 0
                    PERFORM SEND-HELD
                ELSE
                    PERFORM READ-REQUESTS
                END-IF
            END-IF
        END-PERFORM
    END-PERFORM.

ACCEPT-ONE.
    *> Accept one waiting connection per level-triggered event.
    CALL "syscall" USING BY VALUE SYS-ACCEPT4 BY VALUE LFD
        BY VALUE 0 BY VALUE 0 BY VALUE SOCK-NONBLOCK RETURNING CALL-RESULT
    MOVE CALL-INT TO NFD
    IF NFD < 0
        EXIT PARAGRAPH
    END-IF
    IF NFD >= MAX-FDS
        CALL "close" USING BY VALUE NFD RETURNING CALL-RESULT
        EXIT PARAGRAPH
    END-IF
    MOVE NFD TO IN-EVENT-FD
    CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-ADD
        BY VALUE NFD BY REFERENCE IN-EVENT RETURNING CALL-RESULT
    IF CALL-INT < 0
        CALL "close" USING BY VALUE NFD RETURNING CALL-RESULT
    END-IF.

WATCH-IN.
    MOVE SOCK TO IN-EVENT-FD
    CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-MOD
        BY VALUE SOCK BY REFERENCE IN-EVENT RETURNING CALL-RESULT.

WATCH-OUT.
    MOVE SOCK TO OUT-EVENT-FD
    CALL "epoll_ctl" USING BY VALUE EP-FD BY VALUE EPOLL-CTL-MOD
        BY VALUE SOCK BY REFERENCE OUT-EVENT RETURNING CALL-RESULT.
>>ELSE
INIT-POLL.
    MOVE LFD TO SV-FD
    MOVE POLLIN TO SV-EV
    MOVE ZERO TO SV-RV
    MOVE SLOT-RAW TO POLL-ITEM(1)
    MOVE C-ONE TO ACT-COUNT.

POLL-LOOP.
    PERFORM FOREVER
        CALL "poll" USING BY REFERENCE POLL-AREA BY VALUE ACT-COUNT
            BY VALUE TOUT RETURNING CALL-RESULT
        IF CALL-INT > 0
            MOVE POLL-ITEM(1) TO SLOT-RAW
            IF SV-RV NOT = 0
                PERFORM ACCEPT-ALL-POLL
            END-IF
            *> Walk backwards so swap-with-last on close never skips an active entry.
            MOVE ACT-COUNT TO POLL-K
            PERFORM UNTIL POLL-K < 2
                MOVE POLL-ITEM(POLL-K) TO SLOT-RAW
                IF SV-RV NOT = 0
                    MOVE SV-FD TO SOCK
                    MOVE SOCK TO CX
                    ADD 1 TO CX
                    IF C-OUT-LEN(CX) > 0
                        PERFORM SEND-HELD
                    ELSE
                        PERFORM READ-REQUESTS
                    END-IF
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
                MOVE ZERO TO C-IN-LEN(CX) C-OUT-LEN(CX) C-OUT-OFF(CX)
                MOVE "N" TO C-CLOSING(CX)
            END-IF
        END-IF
    END-PERFORM.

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

READ-REQUESTS.
    MOVE C-IN-LEN(CX) TO RLEN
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
        SET ADDRESS OF HOLD-AREA TO C-HOLD(CX)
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
    MOVE LF-CHAR TO RBUF(RLEN-END:1)
    MOVE ZERO TO C-IN-LEN(CX)
    MOVE C-ONE TO RPOS
    PERFORM PROCESS-REQUESTS.

PROCESS-REQUESTS.
    MOVE ZERO TO WLEN
    MOVE "N" TO BLOCKED DEAD CLOSE-AFTER
    PERFORM UNTIL RPOS > RLEN
        IF WLEN > WBUF-ROOM
            PERFORM SEND-WBUF
            IF BLOCKED = "Y" OR DEAD = "Y"
                EXIT PERFORM
            END-IF
        END-IF
        PERFORM TRY-FAST-FRAME
        IF F-FAST NOT = "Y"
            PERFORM FRAME-REQUEST
        END-IF
        IF F-STATE = "I"
            EXIT PERFORM
        END-IF
        IF F-STATE = "B"
            MOVE BAD-RESP TO WBUF(WLEN + 1:85)
            ADD 85 TO WLEN
            MOVE "Y" TO CLOSE-AFTER
            EXIT PERFORM
        END-IF
        IF F-CANON = "Y"
            PERFORM CALL-REPLY-AT
        END-IF
        IF F-CANON NOT = "Y" OR RSP-L-S = 0
            PERFORM CALL-REPLY-FULL
        END-IF
        ADD F-NEED TO RPOS
        IF F-CLOSE = "Y"
            MOVE "Y" TO CLOSE-AFTER
        END-IF
        IF WLEN = 0 AND (RPOS > RLEN OR CLOSE-AFTER = "Y")
            *> Fast path: single response sent straight from RSP-B with zero copies.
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
            IF CLOSE-AFTER = "Y"
                EXIT PERFORM
            END-IF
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
        MOVE KEEP-LEN TO C-IN-LEN(CX)
    END-IF
    IF BLOCKED = "N" AND WLEN > 0
        PERFORM SEND-WBUF
    END-IF
    EVALUATE TRUE
        WHEN DEAD = "Y"
            PERFORM CLOSE-CONNECTION
        WHEN CLOSE-AFTER = "Y" AND BLOCKED = "Y"
            MOVE "Y" TO C-CLOSING(CX)
        WHEN CLOSE-AFTER = "Y"
            PERFORM CLOSE-CONNECTION
    END-EVALUATE.

REJECT-IMMEDIATE.
    MOVE BAD-RESP TO WBUF(1:85)
    MOVE C-BAD-LEN TO WLEN
    MOVE "N" TO BLOCKED DEAD
    PERFORM SEND-WBUF
    IF BLOCKED = "Y" AND DEAD = "N"
        MOVE "Y" TO C-CLOSING(CX)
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
    MOVE KEEP-LEN TO C-OUT-LEN(CX)
    MOVE ZERO TO C-OUT-OFF(CX)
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
    MOVE KEEP-LEN TO C-OUT-LEN(CX)
    MOVE ZERO TO C-OUT-OFF(CX)
    MOVE "Y" TO BLOCKED
    PERFORM WATCH-OUT.

SEND-HELD.
    SET ADDRESS OF HOLD-AREA TO C-HOLD(CX)
    MOVE C-OUT-LEN(CX) TO OUT-LEN
    MOVE C-OUT-OFF(CX) TO OUT-OFF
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
                MOVE OUT-OFF TO C-OUT-OFF(CX)
                EXIT PARAGRAPH
            WHEN OTHER
                PERFORM CLOSE-CONNECTION
                EXIT PARAGRAPH
        END-EVALUATE
    END-PERFORM
    MOVE ZERO TO C-OUT-LEN(CX) C-OUT-OFF(CX)
    IF C-CLOSING(CX) = "Y"
        PERFORM CLOSE-CONNECTION
        EXIT PARAGRAPH
    END-IF
    PERFORM WATCH-IN
    IF C-IN-LEN(CX) > 0
        MOVE C-IN-LEN(CX) TO RLEN
        MOVE HOLD-IN(1:RLEN) TO RBUF(1:RLEN)
        MOVE RLEN TO RLEN-END
        ADD 1 TO RLEN-END
        MOVE LF-CHAR TO RBUF(RLEN-END:1)
        MOVE ZERO TO C-IN-LEN(CX)
        MOVE C-ONE TO RPOS
        PERFORM PROCESS-REQUESTS
    END-IF.

ENSURE-HOLD.
    IF C-HOLD(CX) = NULL
        ALLOCATE HOLD-SIZE CHARACTERS RETURNING C-HOLD(CX)
    END-IF
    SET ADDRESS OF HOLD-AREA TO C-HOLD(CX).

CLOSE-CONNECTION.
    CALL "close" USING BY VALUE SOCK RETURNING CALL-RESULT
    IF C-HOLD(CX) NOT = NULL
        FREE C-HOLD(CX)
        SET C-HOLD(CX) TO NULL
    END-IF
    MOVE ZERO TO C-IN-LEN(CX) C-OUT-LEN(CX) C-OUT-OFF(CX)
    MOVE "N" TO C-CLOSING(CX)
>>IF LINUX NOT DEFINED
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

*> Benchmark shape only. Anything else leaves F-FAST as N and FRAME-REQUEST
*> runs. On a hit every field FRAME-REQUEST would set is filled in here:
*> method, target, the two coffee Content-Type values, optional
*> Accept-Additions, and Content-Length 4 or 5 with the body present.
TRY-FAST-FRAME.
    MOVE "N" TO F-FAST
    IF RPOS > RLEN
        EXIT PARAGRAPH
    END-IF
    MOVE RPOS TO P
    MOVE P TO S
    ADD C-FOUR TO S
    IF S > RLEN
        EXIT PARAGRAPH
    END-IF
    IF RBUF(P:5) NOT = "BREW " AND RBUF(P:5) NOT = "POST "
        EXIT PARAGRAPH
    END-IF
    MOVE P TO M-POS
    MOVE C-FOUR TO M-LEN
    ADD C-FIVE TO P
    MOVE P TO T-POS
    MOVE "N" TO F-GOT
    MOVE P TO S
    ADD 6 TO S
    IF S <= RLEN
        IF RBUF(P:5) = "/pot-"
           AND RBUF(P + 5:1) >= "0"
           AND RBUF(P + 5:1) <= "9"
           AND RBUF(P + 6:1) = " "
            MOVE S TO Q
            MOVE Q TO T-LEN
            SUBTRACT T-POS FROM T-LEN
            MOVE "Y" TO F-GOT
        END-IF
    END-IF
    IF F-GOT NOT = "Y"
        PERFORM FAST-FIND-TARGET
        IF F-GOT NOT = "Y"
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE Q TO S
    ADD 32 TO S
    IF S > RLEN
        EXIT PARAGRAPH
    END-IF
    IF RBUF(Q:33) NOT = " HTTP/1.1" & X"0D0A" & "Host: localhost:8080" & X"0D0A"
        EXIT PARAGRAPH
    END-IF
    ADD 33 TO Q
    MOVE Q TO S
    ADD 32 TO S
    IF S <= RLEN
       AND RBUF(Q:33) = "Content-Type: message/coffeepot" & X"0D0A"
        MOVE Q TO C-POS
        ADD C-THIRTEEN TO C-POS
        MOVE C-NINETEEN TO C-LEN
        ADD 33 TO Q
    ELSE
        MOVE Q TO S
        ADD 45 TO S
        IF S <= RLEN
           AND RBUF(Q:46) = "Content-Type: application/coffee-pot-command" & X"0D0A"
            MOVE Q TO C-POS
            ADD C-THIRTEEN TO C-POS
            MOVE C-THIRTYTWO TO C-LEN
            ADD 46 TO Q
        ELSE
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE "N" TO F-SAW-AA
    MOVE ZERO TO A-LEN
    MOVE Q TO S
    ADD 16 TO S
    IF S <= RLEN AND RBUF(Q:17) = "Accept-Additions:"
        PERFORM FAST-TAKE-AA
        IF F-GOT NOT = "Y"
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE Q TO S
    ADD 20 TO S
    IF S > RLEN
        EXIT PARAGRAPH
    END-IF
    IF RBUF(Q:21) = "Content-Length: 5" & X"0D0A0D0A"
        MOVE C-FIVE TO F-CLEN
        MOVE C-FIVE TO B-LEN
    ELSE
        IF RBUF(Q:21) = "Content-Length: 4" & X"0D0A0D0A"
            MOVE C-FOUR TO F-CLEN
            MOVE C-FOUR TO B-LEN
        ELSE
            EXIT PARAGRAPH
        END-IF
    END-IF
    ADD 21 TO Q
    MOVE Q TO B-POS
    MOVE B-POS TO S
    ADD B-LEN TO S
    SUBTRACT C-ONE FROM S
    IF S > RLEN
        EXIT PARAGRAPH
    END-IF
    MOVE B-POS TO F-NEED
    SUBTRACT RPOS FROM F-NEED
    ADD B-LEN TO F-NEED
    IF F-NEED > SLICE-CAP OR F-NEED < 1
        EXIT PARAGRAPH
    END-IF
    MOVE "N" TO F-CLOSE F-KEEP F-HTTP10 F-BAD-CL
    MOVE "Y" TO F-CANON F-SAW-CT
    MOVE "C" TO F-STATE
    MOVE "Y" TO F-FAST.

*> Request-target lengths the benchmark sends, shortest first.
*> The space at one of these offsets ends the target. The HTTP/1.1
*> check after this paragraph rejects a space that is not that end.
*> Binary constants, not numeric literals: a literal MOVE into BINARY-LONG
*> is cob_move, and one of those costs more than the memchr this replaced.
FAST-FIND-TARGET.
    MOVE P TO S
    ADD C-27 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-27 TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-28 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-28 TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-29 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-29 TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-31 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-31 TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-THIRTYTWO TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-THIRTYTWO TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-38 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-38 TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-41 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-41 TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-47 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-47 TO T-LEN
            MOVE "Y" TO F-GOT
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE P TO S
    ADD C-59 TO S
    IF S <= RLEN
        IF RBUF(S:1) = " "
            MOVE S TO Q
            MOVE C-59 TO T-LEN
            MOVE "Y" TO F-GOT
        END-IF
    END-IF.

*> Accept-Additions value. Length includes the CR and excludes the LF,
*> then one leading space and one trailing CR are dropped, matching
*> FRAME-A-HEADER. The LF is found with the same 8-byte sentinel scan
*> as FRAME-REQUEST. A memchr of this short line cost a libc call on
*> every request that carries the header.
FAST-TAKE-AA.
    MOVE "N" TO F-GOT
    MOVE Q TO A-POS
    ADD C-SEVENTEEN TO A-POS
    MOVE Q TO P
    PERFORM UNTIL RBUF(P:1) = X"0A" OR RBUF(P + 1:1) = X"0A"
                  OR RBUF(P + 2:1) = X"0A" OR RBUF(P + 3:1) = X"0A"
                  OR RBUF(P + 4:1) = X"0A" OR RBUF(P + 5:1) = X"0A"
                  OR RBUF(P + 6:1) = X"0A" OR RBUF(P + 7:1) = X"0A"
        ADD 8 TO P
    END-PERFORM
    PERFORM UNTIL RBUF(P:1) = X"0A"
        ADD 1 TO P
    END-PERFORM
    IF P > RLEN
        EXIT PARAGRAPH
    END-IF
    MOVE P TO A-LEN
    SUBTRACT A-POS FROM A-LEN
    IF A-LEN > 0
        IF RBUF(A-POS:1) = " "
            ADD C-ONE TO A-POS
            SUBTRACT C-ONE FROM A-LEN
        END-IF
    END-IF
    IF A-LEN > 0
        MOVE A-POS TO S
        ADD A-LEN TO S
        SUBTRACT C-ONE FROM S
        IF RBUF(S:1) = X"0D"
            SUBTRACT C-ONE FROM A-LEN
        END-IF
    END-IF
    IF A-LEN < 0 OR A-LEN > C-AA-CAP
        EXIT PARAGRAPH
    END-IF
    MOVE P TO Q
    ADD C-ONE TO Q
    MOVE "Y" TO F-SAW-AA
    MOVE "Y" TO F-GOT.

*> -- Single-pass HTTP/1.1 framing ------------------------------------------
*> Finds the end of headers (CRLF CRLF or LF LF), Content-Length, HTTP/1.0,
*> and Connection: close/keep-alive in one left-to-right scan stopped by the
*> sentinel LF at RBUF(RLEN + 1:1).
FRAME-REQUEST.
    MOVE "I" TO F-STATE
    MOVE "N" TO F-CLOSE F-KEEP F-HTTP10 F-BAD-CL
    MOVE "Y" TO F-CANON
    MOVE "N" TO F-SAW-CT F-SAW-AA
    MOVE ZERO TO M-LEN T-LEN C-LEN A-LEN B-LEN
    MOVE C-NEG-ONE TO F-CLEN
    MOVE RPOS TO P
    *> Request line: scan 8 bytes at a time to LF.
    PERFORM UNTIL RBUF(P:1) = X"0A" OR RBUF(P + 1:1) = X"0A"
                  OR RBUF(P + 2:1) = X"0A" OR RBUF(P + 3:1) = X"0A"
                  OR RBUF(P + 4:1) = X"0A" OR RBUF(P + 5:1) = X"0A"
                  OR RBUF(P + 6:1) = X"0A" OR RBUF(P + 7:1) = X"0A"
        ADD 8 TO P
    END-PERFORM
    PERFORM UNTIL RBUF(P:1) = X"0A"
        ADD 1 TO P
    END-PERFORM
    IF P > RLEN
        PERFORM CHECK-HEAD-LIMIT
        EXIT PARAGRAPH
    END-IF
    *> Fast check: lines ending in "1\r\n" cannot be HTTP/1.0.
    MOVE P TO LINE-LEN
    SUBTRACT RPOS FROM LINE-LEN
    IF LINE-LEN >= 8
        IF RBUF(P - 2:2) NOT = "1" & X"0D"
            MOVE P TO Q
            IF RBUF(Q - 1:1) = X"0D"
                SUBTRACT 1 FROM Q
            END-IF
            MOVE Q TO S
            SUBTRACT RPOS FROM S
            IF S >= 8
                MOVE Q TO S
                SUBTRACT 8 FROM S
                IF RBUF(S:8) = "HTTP/1.0"
                    MOVE "Y" TO F-HTTP10
                END-IF
            END-IF
        END-IF
    END-IF
    PERFORM PARSE-CANON-REQ
    ADD 1 TO P
    *> Header lines until blank line.
    PERFORM FOREVER
        IF P > RLEN
            PERFORM CHECK-HEAD-LIMIT
            EXIT PARAGRAPH
        END-IF
        EVALUATE RBUF(P:1)
            WHEN X"0D"
                IF P = RLEN
                    PERFORM CHECK-HEAD-LIMIT
                    EXIT PARAGRAPH
                END-IF
                IF RBUF(P + 1:1) = X"0A"
                    ADD 2 TO P
                    EXIT PERFORM
                END-IF
                PERFORM UNTIL RBUF(P:1) = X"0A"
                    ADD 1 TO P
                END-PERFORM
                ADD 1 TO P
            WHEN X"0A"
                ADD 1 TO P
                EXIT PERFORM
            WHEN "C"
                EVALUATE RBUF(P + 8:1)
                    WHEN "L"
                        IF RBUF(P:16) = "Content-Length: "
                           AND RBUF(P + 16:1) >= "0"
                           AND RBUF(P + 16:1) <= "9"
                           AND RBUF(P + 17:2) = X"0D0A"
                            MOVE RBUF(P + 16:1) TO CH-X
                            MOVE ZERO TO NUM-VAL
                            ADD CH-N TO NUM-VAL
                            SUBTRACT 48 FROM NUM-VAL
                            ADD 19 TO P
                            IF P > RLEN-END
                                PERFORM CHECK-HEAD-LIMIT
                                EXIT PARAGRAPH
                            END-IF
                            IF F-CLEN >= 0 AND F-CLEN NOT = NUM-VAL
                                MOVE "B" TO F-STATE
                                EXIT PARAGRAPH
                            END-IF
                            MOVE NUM-VAL TO F-CLEN
                            *> Common case: blank CRLF line immediately follows Content-Length.
                            IF P < RLEN AND RBUF(P:2) = X"0D0A"
                                ADD 2 TO P
                                EXIT PERFORM
                            END-IF
                        ELSE
                            IF RBUF(P:15) = "Content-Length:"
                                ADD 15 TO P
                                PERFORM PARSE-CL-VAL
                            ELSE
                                PERFORM CHECK-C-HEADER-SLOW
                            END-IF
                        END-IF
                    WHEN "T"
                        IF RBUF(P:33) = "Content-Type: message/coffeepot" & X"0D0A"
                            PERFORM NOTE-COFFEEPOT
                            ADD 33 TO P
                        ELSE
                            IF RBUF(P:46) = "Content-Type: application/coffee-pot-command" & X"0D0A"
                                PERFORM NOTE-COMMAND
                                ADD 46 TO P
                            ELSE
                                IF RBUF(P:13) = "Content-Type:"
                                    MOVE "N" TO F-CANON
                                    ADD 13 TO P
                                    PERFORM UNTIL RBUF(P:1) = X"0A" OR RBUF(P + 1:1) = X"0A"
                                                  OR RBUF(P + 2:1) = X"0A" OR RBUF(P + 3:1) = X"0A"
                                                  OR RBUF(P + 4:1) = X"0A" OR RBUF(P + 5:1) = X"0A"
                                                  OR RBUF(P + 6:1) = X"0A" OR RBUF(P + 7:1) = X"0A"
                                        ADD 8 TO P
                                    END-PERFORM
                                    PERFORM UNTIL RBUF(P:1) = X"0A"
                                        ADD 1 TO P
                                    END-PERFORM
                                    ADD 1 TO P
                                ELSE
                                    PERFORM CHECK-C-HEADER-SLOW
                                END-IF
                            END-IF
                        END-IF
                    WHEN "o"
                        IF RBUF(P:11) = "Connection:"
                            ADD 11 TO P
                            PERFORM PARSE-CONN-VAL
                        ELSE
                            PERFORM CHECK-C-HEADER-SLOW
                        END-IF
                    WHEN OTHER
                        PERFORM CHECK-C-HEADER-SLOW
                END-EVALUATE
            WHEN "c"
                PERFORM CHECK-C-HEADER-SLOW
            WHEN "A"
                PERFORM FRAME-A-HEADER
            WHEN " "
                MOVE "N" TO F-CANON
                PERFORM SKIP-HEADER-LINE
            WHEN X"09"
                MOVE "N" TO F-CANON
                PERFORM SKIP-HEADER-LINE
            WHEN OTHER
                *> Inline 8-byte unrolled scan to LF for headers that do not affect the answer.
                PERFORM UNTIL RBUF(P:1) = X"0A" OR RBUF(P + 1:1) = X"0A"
                              OR RBUF(P + 2:1) = X"0A" OR RBUF(P + 3:1) = X"0A"
                              OR RBUF(P + 4:1) = X"0A" OR RBUF(P + 5:1) = X"0A"
                              OR RBUF(P + 6:1) = X"0A" OR RBUF(P + 7:1) = X"0A"
                    ADD 8 TO P
                END-PERFORM
                PERFORM UNTIL RBUF(P:1) = X"0A"
                    ADD 1 TO P
                END-PERFORM
                ADD 1 TO P
        END-EVALUATE
        IF F-BAD-CL = "Y"
            MOVE "B" TO F-STATE
            EXIT PARAGRAPH
        END-IF
        IF P > RLEN-END
            PERFORM CHECK-HEAD-LIMIT
            EXIT PARAGRAPH
        END-IF
    END-PERFORM
    IF F-CLEN < 0
        MOVE ZERO TO F-CLEN
    END-IF
    MOVE P TO HEAD-LEN
    SUBTRACT RPOS FROM HEAD-LEN
    MOVE HEAD-LEN TO F-NEED
    ADD F-CLEN TO F-NEED
    IF F-NEED > SLICE-CAP OR F-NEED < 1
        MOVE "B" TO F-STATE
        EXIT PARAGRAPH
    END-IF
    MOVE RPOS TO BODY-END
    ADD F-NEED TO BODY-END
    IF BODY-END > RLEN-END
        MOVE "I" TO F-STATE
        EXIT PARAGRAPH
    END-IF
    IF F-HTTP10 = "Y" AND F-KEEP = "N"
        MOVE "Y" TO F-CLOSE
    END-IF
    MOVE P TO B-POS
    MOVE F-CLEN TO B-LEN
    IF T-LEN > C-TGT-CAP OR A-LEN > C-AA-CAP OR B-LEN > C-BDY-CAP
        MOVE "N" TO F-CANON
    END-IF
    IF M-LEN NOT = C-FOUR
        MOVE "N" TO F-CANON
    END-IF
    MOVE "C" TO F-STATE.

CHECK-HEAD-LIMIT.
    MOVE "I" TO F-STATE
    MOVE RLEN TO REM-LEN
    SUBTRACT RPOS FROM REM-LEN
    ADD 1 TO REM-LEN
    IF REM-LEN > SLICE-CAP
        MOVE "B" TO F-STATE
    END-IF.

SKIP-HEADER-LINE.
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

CHECK-C-HEADER-SLOW.
    MOVE P TO Q
    PERFORM UNTIL RBUF(Q:1) = ":" OR RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF Q > RLEN
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    IF RBUF(Q:1) = X"0A"
        MOVE "N" TO F-CANON
        MOVE Q TO P
        ADD 1 TO P
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO NAME-LEN
    SUBTRACT P FROM NAME-LEN
    IF NAME-LEN = 14
        MOVE RBUF(P:14) TO NAME-BUF
        PERFORM LOWER-NAME-14
        IF NAME-BUF = "content-length"
            MOVE Q TO P
            ADD 1 TO P
            PERFORM PARSE-CL-VAL
            EXIT PARAGRAPH
        END-IF
    END-IF
    IF NAME-LEN = 10
        MOVE SPACES TO NAME-BUF
        MOVE RBUF(P:10) TO NAME-BUF(1:10)
        PERFORM LOWER-NAME-14
        IF NAME-BUF(1:10) = "connection"
            MOVE Q TO P
            ADD 1 TO P
            PERFORM PARSE-CONN-VAL
            EXIT PARAGRAPH
        END-IF
    END-IF
    MOVE "N" TO F-CANON
    MOVE Q TO P
    ADD 1 TO P
    PERFORM SKIP-HEADER-LINE.

LOWER-NAME-14.
    PERFORM VARYING I FROM C-ONE BY 1 UNTIL I > 14
        MOVE NAME-BUF(I:1) TO CH-X
        IF CH-N >= 65 AND CH-N <= 90
            ADD 32 TO CH-N
            MOVE CH-X TO NAME-BUF(I:1)
        END-IF
    END-PERFORM.

PARSE-CL-VAL.
    PERFORM UNTIL RBUF(P:1) NOT = " " AND RBUF(P:1) NOT = X"09"
        ADD 1 TO P
    END-PERFORM
    IF RBUF(P:1) >= "0" AND RBUF(P:1) <= "9" AND RBUF(P + 1:2) = X"0D0A"
        MOVE RBUF(P:1) TO CH-X
        MOVE ZERO TO NUM-VAL
        ADD CH-N TO NUM-VAL
        SUBTRACT 48 FROM NUM-VAL
        ADD 3 TO P
        IF P > RLEN-END
            EXIT PARAGRAPH
        END-IF
        IF F-CLEN >= 0 AND F-CLEN NOT = NUM-VAL
            MOVE "Y" TO F-BAD-CL
            EXIT PARAGRAPH
        END-IF
        MOVE NUM-VAL TO F-CLEN
        EXIT PARAGRAPH
    END-IF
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
        IF RBUF(VAL-END - 1:1) NOT = " " AND RBUF(VAL-END - 1:1) NOT = X"09"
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
    IF F-CLEN >= 0 AND F-CLEN NOT = NUM-VAL
        MOVE "Y" TO F-BAD-CL
        EXIT PARAGRAPH
    END-IF
    MOVE NUM-VAL TO F-CLEN.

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
        IF RBUF(VAL-END - 1:1) NOT = " " AND RBUF(VAL-END - 1:1) NOT = X"09"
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

*> Request line is BREW/POST, one target token, HTTP/1.0 or HTTP/1.1.
*> Anything else leaves F-CANON as N and the caller uses REPLY.
PARSE-CANON-REQ.
    IF LINE-LEN < 5
        MOVE "N" TO F-CANON
        EXIT PARAGRAPH
    END-IF
    IF RBUF(RPOS:5) NOT = "BREW " AND RBUF(RPOS:5) NOT = "POST "
        MOVE "N" TO F-CANON
        EXIT PARAGRAPH
    END-IF
    MOVE RPOS TO M-POS
    MOVE C-FOUR TO M-LEN
    MOVE RPOS TO Q
    ADD C-FIVE TO Q
    MOVE Q TO T-POS
    PERFORM UNTIL RBUF(Q:1) = " " OR RBUF(Q:1) = X"0A"
        ADD 1 TO Q
    END-PERFORM
    IF RBUF(Q:1) NOT = " "
        MOVE "N" TO F-CANON
        EXIT PARAGRAPH
    END-IF
    MOVE Q TO T-LEN
    SUBTRACT T-POS FROM T-LEN
    IF T-LEN = 0 OR T-LEN > C-TGT-CAP
        MOVE "N" TO F-CANON
        EXIT PARAGRAPH
    END-IF
    ADD C-ONE TO Q
    MOVE Q TO S
    ADD C-EIGHT TO S
    IF S > P
        MOVE "N" TO F-CANON
        EXIT PARAGRAPH
    END-IF
    IF RBUF(Q:8) = "HTTP/1.1" OR RBUF(Q:8) = "HTTP/1.0"
        IF RBUF(S:1) NOT = X"0D" AND RBUF(S:1) NOT = X"0A"
            MOVE "N" TO F-CANON
        END-IF
    ELSE
        MOVE "N" TO F-CANON
    END-IF.

NOTE-COFFEEPOT.
    IF F-SAW-CT = "Y"
        MOVE "N" TO F-CANON
    ELSE
        MOVE "Y" TO F-SAW-CT
        MOVE P TO C-POS
        ADD C-THIRTEEN TO C-POS
        MOVE C-NINETEEN TO C-LEN
    END-IF.

NOTE-COMMAND.
    IF F-SAW-CT = "Y"
        MOVE "N" TO F-CANON
    ELSE
        MOVE "Y" TO F-SAW-CT
        MOVE P TO C-POS
        ADD C-THIRTEEN TO C-POS
        MOVE C-THIRTYTWO TO C-LEN
    END-IF.

*> Accept-Additions field. One leading space and the trailing CR are
*> dropped here; the core still trims any other OWS. A second A header
*> is not the fast shape.
FRAME-A-HEADER.
    IF RBUF(P:17) = "Accept-Additions:" AND F-SAW-AA = "N"
        MOVE "Y" TO F-SAW-AA
        MOVE P TO A-POS
        ADD C-SEVENTEEN TO A-POS
        PERFORM SKIP-HEADER-LINE
        MOVE P TO A-LEN
        SUBTRACT C-ONE FROM A-LEN
        SUBTRACT A-POS FROM A-LEN
        IF A-LEN > 0
            IF RBUF(A-POS:1) = " "
                ADD C-ONE TO A-POS
                SUBTRACT C-ONE FROM A-LEN
            END-IF
        END-IF
        IF A-LEN > 0
            MOVE A-POS TO Q
            ADD A-LEN TO Q
            SUBTRACT C-ONE FROM Q
            IF RBUF(Q:1) = X"0D"
                SUBTRACT C-ONE FROM A-LEN
            END-IF
        END-IF
        IF A-LEN < 0 OR A-LEN > C-AA-CAP
            MOVE "N" TO F-CANON
            MOVE ZERO TO A-LEN
        END-IF
    ELSE
        MOVE "N" TO F-CANON
        PERFORM SKIP-HEADER-LINE
    END-IF.

CALL-REPLY-AT.
    MOVE M-LEN-U TO AT-METHOD-L
    MOVE RBUF(M-POS:M-LEN) TO AT-METHOD-B(1:M-LEN)
    IF T-POS > C-FOUR AND C-POS > C-FOUR AND B-POS > C-FOUR
        AND (A-LEN = 0 OR A-POS > C-FOUR)
        PERFORM PLANT-REPLY-FIELDS
        IF A-LEN > 0
            CALL "REPLY-AT" USING BY REFERENCE
                AT-METHOD VIEW-TGT VIEW-CT VIEW-AA VIEW-BODY RSP
        ELSE
            MOVE ZERO TO AT-AA-L
            CALL "REPLY-AT" USING BY REFERENCE
                AT-METHOD VIEW-TGT VIEW-CT AT-AA VIEW-BODY RSP
        END-IF
        PERFORM UNPLANT-REPLY-FIELDS
    ELSE
        MOVE T-LEN-U TO AT-TGT-L
        IF T-LEN > 0
            MOVE RBUF(T-POS:T-LEN) TO AT-TGT-B(1:T-LEN)
        END-IF
        MOVE C-LEN-U TO AT-CT-L
        IF C-LEN > 0
            MOVE RBUF(C-POS:C-LEN) TO AT-CT-B(1:C-LEN)
        END-IF
        MOVE A-LEN-U TO AT-AA-L
        IF A-LEN > 0
            MOVE RBUF(A-POS:A-LEN) TO AT-AA-B(1:A-LEN)
        END-IF
        MOVE B-LEN-U TO AT-BODY-L
        IF B-LEN > 0
            MOVE RBUF(B-POS:B-LEN) TO AT-BODY-B(1:B-LEN)
        END-IF
        CALL "REPLY-AT" USING BY REFERENCE AT-METHOD AT-TGT AT-CT AT-AA AT-BODY RSP
    END-IF.

PLANT-REPLY-FIELDS.
    MOVE T-POS TO S
    SUBTRACT C-FOUR FROM S
    MOVE RBUF(S:4) TO SAVE-T
    SET ADDRESS OF VIEW-TGT TO ADDRESS OF RBUF(S:1)
    MOVE T-LEN-U TO VIEW-TGT-L
    MOVE C-POS TO S
    SUBTRACT C-FOUR FROM S
    MOVE RBUF(S:4) TO SAVE-C
    SET ADDRESS OF VIEW-CT TO ADDRESS OF RBUF(S:1)
    MOVE C-LEN-U TO VIEW-CT-L
    MOVE B-POS TO S
    SUBTRACT C-FOUR FROM S
    MOVE RBUF(S:4) TO SAVE-B
    SET ADDRESS OF VIEW-BODY TO ADDRESS OF RBUF(S:1)
    MOVE B-LEN-U TO VIEW-BODY-L
    IF A-LEN > 0
        MOVE A-POS TO S
        SUBTRACT C-FOUR FROM S
        MOVE RBUF(S:4) TO SAVE-A
        SET ADDRESS OF VIEW-AA TO ADDRESS OF RBUF(S:1)
        MOVE A-LEN-U TO VIEW-AA-L
    END-IF.

UNPLANT-REPLY-FIELDS.
    MOVE T-POS TO S
    SUBTRACT C-FOUR FROM S
    MOVE SAVE-T TO RBUF(S:4)
    MOVE C-POS TO S
    SUBTRACT C-FOUR FROM S
    MOVE SAVE-C TO RBUF(S:4)
    MOVE B-POS TO S
    SUBTRACT C-FOUR FROM S
    MOVE SAVE-B TO RBUF(S:4)
    IF A-LEN > 0
        MOVE A-POS TO S
        SUBTRACT C-FOUR FROM S
        MOVE SAVE-A TO RBUF(S:4)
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

END PROGRAM server.
