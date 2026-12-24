#!/usr/bin/env python3
"""Splice Muro-emitted REPLY-AT into the host as one program.

The core file stays the emitter output. This build step copies REPLY-AT's
working storage, based linkage, and procedure into the host and turns the
per-request CALL into a same-program PERFORM. Field pointers address the
request buffer, and the reply is sent from the bytes REPLY-AT already built.

A second output is the core with PROGRAM-ID. REPLY-AT removed, so the link
keeps REPLY and ANSWER-LINE and does not compile that program twice.
"""
import re
import sys
from pathlib import Path

if len(sys.argv) != 5:
    raise SystemExit("usage: splice.py HOST CORE SERVER_OUT CORE_OUT")

HOST = Path(sys.argv[1])
CORE = Path(sys.argv[2])
OUT = Path(sys.argv[3])
CORE_OUT = Path(sys.argv[4])

core = CORE.read_text().splitlines()
host = HOST.read_text().splitlines()


def find_line(lines, text, start=0):
    for i in range(start, len(lines)):
        if lines[i] == text:
            return i
    raise SystemExit(f"missing {text!r}")


# Menu names in REPLY-AT. Lengths match id-len (P-F7). A MOVE of a
# PIC X(n) into MK-ARENA(pos:n) is a constant-size copy, which gcc -O2
# inlines. The old pack used a runtime length and called memcpy per piece.
NAMES = (
    (1, "MK-L33", 5),
    (2, "MK-L34", 13),
    (3, "MK-L35", 10),
    (4, "MK-L36", 9),
    (5, "MK-L37", 4),
    (6, "MK-L38", 9),
    (7, "MK-L39", 7),
    (8, "MK-L40", 6),
    (9, "MK-L41", 9),
    (10, "MK-L42", 9),
    (11, "MK-L43", 6),
    (12, "MK-L44", 3),
    (13, "MK-L45", 6),
    (14, "MK-L46", 7),
)


def swap_pair(a, b):
    return [
        f"    IF PACK-Q{a} < PACK-Q{b}",
        f"    MOVE PACK-I{a} TO PACK-TI",
        f"    MOVE PACK-I{b} TO PACK-I{a}",
        f"    MOVE PACK-TI TO PACK-I{b}",
        f"    MOVE PACK-Q{a} TO PACK-TQ",
        f"    MOVE PACK-Q{b} TO PACK-Q{a}",
        f"    MOVE PACK-TQ TO PACK-Q{b}",
        "    END-IF",
    ]


def put_name(field):
    lines = [f"    EVALUATE {field}"]
    for ident, lit, n in NAMES:
        lines.append(f"    WHEN {ident}")
        lines.append(f"    MOVE {lit} TO MK-ARENA(MK-ARENA-POS:{n})")
        lines.append(f"    ADD {n} TO MK-ARENA-POS")
    lines.append("    END-EVALUATE")
    return lines


def put_tens(index):
    # Constant index into PACK-DIGS. A quoted digit MOVE is cob_move.
    return [
        f"    MOVE PACK-DIGS({index}:1) TO MK-ARENA(MK-ARENA-POS:1)",
        "    ADD 1 TO MK-ARENA-POS",
    ]


def put_ones(subtract):
    # 1-based index into PACK-DIGS ("0123456789") via in-place binary ops.
    # subtract == 0 covers a one-digit length: index = length + 1.
    # For 10..19 pass 9, for 20..29 pass 19, and so on.
    lines = ["    MOVE PACK-LEN TO PACK-IDX"]
    if subtract == 0:
        lines.append("    ADD 1 TO PACK-IDX")
    else:
        lines.append(f"    SUBTRACT {subtract} FROM PACK-IDX")
    lines += [
        "    MOVE PACK-DIGS(PACK-IDX:1) TO MK-ARENA(MK-ARENA-POS:1)",
        "    ADD 1 TO MK-ARENA-POS",
    ]
    return lines


def add_id_len(field):
    return [
        f"    MOVE {field} TO F7-A1",
        "    PERFORM P-F7",
        "    ADD F7-R TO PACK-LEN",
    ]


def pack_paragraph():
    # sort2 = swap0. sort3 = swap0 then swap1 then swap0.
    # sort4 = swap0, swap1, swap2, swap0, swap1, swap0.
    # Strict < keeps equal weights in request order.
    lines = [
        "P-F9.",
        "    SET ADDRESS OF F9-A3 TO F9-A3P",
        "    MOVE F9-A3-C0F3 TO PACK-I0",
        "    MOVE F9-A3-C0F4 TO PACK-Q0",
        "    MOVE F9-A3-C0F5 TO PACK-I1",
        "    MOVE F9-A3-C0F6 TO PACK-Q1",
        "    IF F9-A1 = 2",
    ]
    lines.extend(swap_pair(0, 1))
    lines += [
        "    ELSE",
        "    MOVE F9-A3-C0F7 TO PACK-I2",
        "    MOVE F9-A3-C0F8 TO PACK-Q2",
        "    IF F9-A1 = 3",
    ]
    lines.extend(swap_pair(0, 1))
    lines.extend(swap_pair(1, 2))
    lines.extend(swap_pair(0, 1))
    lines += [
        "    ELSE",
        "    MOVE F9-A3-C0F9 TO PACK-I3",
        "    MOVE F9-A3-C0F10 TO PACK-Q3",
    ]
    lines.extend(swap_pair(0, 1))
    lines.extend(swap_pair(1, 2))
    lines.extend(swap_pair(2, 3))
    lines.extend(swap_pair(0, 1))
    lines.extend(swap_pair(1, 2))
    lines.extend(swap_pair(0, 1))
    lines += [
        "    END-IF",
        "    END-IF",
        "    MOVE PACK-I0 TO F7-A1",
        "    PERFORM P-F7",
        "    MOVE F7-R TO PACK-LEN",
    ]
    lines.extend(add_id_len("PACK-I1"))
    lines.append("    ADD 2 TO PACK-LEN")
    lines += [
        "    IF F9-A1 > 2",
    ]
    lines.extend(add_id_len("PACK-I2"))
    lines.append("    ADD 2 TO PACK-LEN")
    lines += [
        "    IF F9-A1 > 3",
    ]
    lines.extend(add_id_len("PACK-I3"))
    lines.append("    ADD 2 TO PACK-LEN")
    lines += [
        "    END-IF",
        "    END-IF",
        "    IF MK-ARENA-POS > 65000",
        "    PERFORM MURO-TRAP",
        "    END-IF",
        "    MOVE MK-ARENA-POS TO MK-E",
        "    IF F9-A2 = 1",
        "    MOVE MK-L48 TO MK-ARENA(MK-ARENA-POS:69)",
        "    ADD 69 TO MK-ARENA-POS",
        "    ELSE",
        "    MOVE MK-L51 TO MK-ARENA(MK-ARENA-POS:80)",
        "    ADD 80 TO MK-ARENA-POS",
        "    END-IF",
        "    IF PACK-LEN < 10",
    ]
    lines.extend(put_ones(0))
    lines += [
        "    ELSE",
        "    IF PACK-LEN < 20",
    ]
    lines.extend(put_tens(2))
    lines.extend(put_ones(9))
    lines += [
        "    ELSE",
        "    IF PACK-LEN < 30",
    ]
    lines.extend(put_tens(3))
    lines.extend(put_ones(19))
    lines += [
        "    ELSE",
        "    IF PACK-LEN < 40",
    ]
    lines.extend(put_tens(4))
    lines.extend(put_ones(29))
    lines += [
        "    ELSE",
        "    IF PACK-LEN < 50",
    ]
    lines.extend(put_tens(5))
    lines.extend(put_ones(39))
    lines += [
        "    ELSE",
        "    PERFORM MURO-TRAP",
        "    END-IF",
        "    END-IF",
        "    END-IF",
        "    END-IF",
        "    END-IF",
        "    MOVE MK-L49 TO MK-ARENA(MK-ARENA-POS:4)",
        "    ADD 4 TO MK-ARENA-POS",
    ]
    lines.extend(put_name("PACK-I0"))
    lines += [
        "    MOVE MK-L50 TO MK-ARENA(MK-ARENA-POS:2)",
        "    ADD 2 TO MK-ARENA-POS",
    ]
    lines.extend(put_name("PACK-I1"))
    lines += [
        "    IF F9-A1 > 2",
        "    MOVE MK-L50 TO MK-ARENA(MK-ARENA-POS:2)",
        "    ADD 2 TO MK-ARENA-POS",
    ]
    lines.extend(put_name("PACK-I2"))
    lines += [
        "    IF F9-A1 > 3",
        "    MOVE MK-L50 TO MK-ARENA(MK-ARENA-POS:2)",
        "    ADD 2 TO MK-ARENA-POS",
    ]
    lines.extend(put_name("PACK-I3"))
    lines += [
        "    END-IF",
        "    END-IF",
        "    SET F9-R-P TO MK-ARENA-P",
        "    MOVE MK-E TO F9-R-O",
        "    MOVE MK-ARENA-POS TO F9-R-L",
        "    SUBTRACT MK-E FROM F9-R-L.",
    ]
    return lines


def drop_span(lines, start_name, end_name):
    """Drop [start_name, end_name) paragraph headers. end_name is kept."""
    start = None
    for i, line in enumerate(lines):
        if line == start_name:
            start = i
            break
    if start is None:
        raise SystemExit(f"missing paragraph {start_name}")
    end = None
    for i in range(start + 1, len(lines)):
        if lines[i] == end_name:
            end = i
            break
    if end is None:
        raise SystemExit(f"missing paragraph {end_name} after {start_name}")
    return lines[:start] + lines[end:]


def drop_dead(lines):
    # These paragraphs are not performed or fallen into. P-F2, P-F4, and
    # P-F27 are entered only by PERFORM, and P-F12 / P-F19 follow EXIT.
    # menu-name, show-u8, and the cup swaps were only used by the old pack.
    spans = (
        ("P-F3.", "P-F4."),
        ("P-F5.", "P-F6."),
        ("P-F12.", "P-F13."),
        ("P-F19.", "P-F20."),
        ("P-F28.", "P-F30."),
    )
    for start, end in spans:
        lines = drop_span(lines, start, end)
    text = "\n".join(lines)
    for name in ("P-F3", "P-F5", "L-F5", "P-F12", "P-F19", "P-F28"):
        if re.search(r"(?<![\w-])" + name + r"(?![\w-])", text):
            raise SystemExit(f"{name} still referenced after drop")
    return lines


def rewrite_pack(lines):
    start = None
    for i, line in enumerate(lines):
        if "SET F9-T2-P TO ADDRESS OF MK-L48" in line:
            start = i
            break
    if start is None:
        raise SystemExit("pack paragraph marker missing")
    while start > 0 and not re.fullmatch(r"P-F\d+\.", lines[start]):
        start -= 1
    if not re.fullmatch(r"P-F\d+\.", lines[start]):
        raise SystemExit("pack paragraph header missing")
    end = None
    for i in range(start + 1, len(lines)):
        if re.fullmatch(r"P-F\d+\.", lines[i]):
            end = i
            break
    if end is None:
        raise SystemExit("pack paragraph end missing")
    blob = "\n".join(lines[start:end])
    if "MK-ARENA" not in blob or blob.count("PERFORM P-F3") < 4:
        raise SystemExit("refusing to replace a paragraph that is not pack-2/3/4")
    new = pack_paragraph()
    # The following paragraph name must stay put. P-F9's caller has no THRU.
    new[0] = lines[start]
    text = "\n".join(new)
    if text.count("IF ") != text.count("END-IF"):
        raise SystemExit(
            f"pack IF {text.count('IF ')} END-IF {text.count('END-IF')}"
        )
    if text.count("EVALUATE ") != text.count("END-EVALUATE"):
        raise SystemExit("pack EVALUATE imbalance")
    return lines[:start] + new + lines[end:]


reply_at = find_line(core, "PROGRAM-ID. REPLY-AT.")
ws = find_line(core, "WORKING-STORAGE SECTION.", reply_at)
linkage = find_line(core, "LINKAGE SECTION.", reply_at)
proc = find_line(core, "PROCEDURE DIVISION USING BY REFERENCE S1 S2 S3 S4 S5 S6.", reply_at)
end = find_line(core, "END PROGRAM REPLY-AT.", reply_at)
s1 = find_line(core, "01 S1 PIC X(4100).", linkage)
entry = find_line(core, "MURO-ENTRY.", proc)

p_first = None
for i in range(entry + 1, end):
    if re.fullmatch(r"P-F\d+\.", core[i]):
        p_first = i
        break
if p_first is None:
    raise SystemExit("no P-F paragraph after MURO-ENTRY")

entry_text = "\n".join(core[entry:p_first])
performs = re.findall(r"PERFORM (P-F\d+(?: THRU \S+)?)", entry_text)
if len(performs) != 1:
    raise SystemExit(f"entry PERFORM count {len(performs)}: {performs}")
perform = performs[0]
idx_m = re.search(r"P-F(\d+)", perform)
field_m = re.search(r"\bF(\d+)-A1-P\b", entry_text)
ret_m = re.search(r"\bF(\d+)-R-L\b", entry_text)
if not idx_m or not field_m or not ret_m:
    raise SystemExit("entry field prefix not found")
if idx_m.group(1) != field_m.group(1) or idx_m.group(1) != ret_m.group(1):
    raise SystemExit(
        f"prefix mismatch perform {idx_m.group(1)} field {field_m.group(1)} ret {ret_m.group(1)}"
    )
n = idx_m.group(1)

ws_body = core[ws + 1 : linkage]
based = core[linkage + 1 : s1]
proc_body = drop_dead(rewrite_pack(core[p_first:end]))

host_linkage = find_line(host, "LINKAGE SECTION.")
host_proc = find_line(host, "PROCEDURE DIVISION.")
host_end = find_line(host, "END PROGRAM server.")


# length fields are M-LEN-U / T-LEN-U / C-LEN-U / A-LEN-U / B-LEN-U.
# The position names are M-POS, T-POS, C-POS, A-POS, B-POS.
slots = []
for i, (length_field, pos) in enumerate(
    (
        ("M-LEN-U", "M-POS"),
        ("T-LEN-U", "T-POS"),
        ("C-LEN-U", "C-POS"),
        ("A-LEN-U", "A-POS"),
        ("B-LEN-U", "B-POS"),
    ),
    1,
):
    bare = length_field[:-2]
    slots.append(
        "\n".join(
            [
                f"    MOVE MK-K2 TO F{n}-A{i}-O",
                f"    MOVE {length_field} TO F{n}-A{i}-L",
                f"    IF {bare} > 0",
                f"    SET ADDRESS OF METH-BYTE TO ADDRESS OF RBUF({pos}:1)",
                f"    SET F{n}-A{i}-P TO ADDRESS OF METH-BYTE",
                "    END-IF",
            ]
        )
    )

entry_para = "\n".join(
    [
        "REPLY-AT-RUN.",
        "    SET MK-ARENA-P TO ADDRESS OF MK-ARENA",
        "    MOVE MK-K2 TO MK-ARENA-POS",
        *slots,
        f"    PERFORM {perform}",
        f"    MOVE F{n}-R-L TO RSP-L",
        f"    IF F{n}-R-L > 0",
        f"    SET ADDRESS OF MK-VA TO F{n}-R-P",
        f"    SET SEND-PTR TO ADDRESS OF MK-VA(F{n}-R-O:1)",
        "    END-IF",
        "    EXIT PARAGRAPH.",
    ]
).splitlines()

text = "\n".join(host) + "\n"
start = text.find("CALL-REPLY-AT.\n")
full = text.find("\nCALL-REPLY-FULL.\n")
if start < 0 or full < 0 or full < start:
    raise SystemExit("host call paragraph not found")
# PLANT-REPLY-FIELDS and UNPLANT-REPLY-FIELDS sit between the call and
# CALL-REPLY-FULL. Nothing performs them once the call is a PERFORM.
text = text[:start] + "CALL-REPLY-AT.\n    PERFORM REPLY-AT-RUN.\n" + text[full + 1 :]

replacements = [
    (
        """            IF RSP-L-S > 0
>>IF LINUX DEFINED
                CALL "syscall" USING BY VALUE SYS-SENDTO BY VALUE SOCK
                    BY REFERENCE RSP-B BY VALUE RSP-L-S BY VALUE MSG-NOSIGNAL
                    BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
                CALL "send" USING BY VALUE SOCK BY REFERENCE RSP-B
                    BY VALUE RSP-L-S BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
""",
        """            IF RSP-L-S > 0
                SET ADDRESS OF SEND-BUF TO SEND-PTR
>>IF LINUX DEFINED
                CALL "syscall" USING BY VALUE SYS-SENDTO BY VALUE SOCK
                    BY REFERENCE SEND-BUF BY VALUE RSP-L-S BY VALUE MSG-NOSIGNAL
                    BY VALUE 0 BY VALUE 0 RETURNING CALL-RESULT
>>ELSE
                CALL "send" USING BY VALUE SOCK BY REFERENCE SEND-BUF
                    BY VALUE RSP-L-S BY VALUE 0 RETURNING CALL-RESULT
>>END-IF
""",
    ),
    (
        "                MOVE RSP-B(1:RSP-L-S) TO WBUF(WLEN + 1:RSP-L-S)\n",
        "                SET ADDRESS OF SEND-BUF TO SEND-PTR\n"
        "                MOVE SEND-BUF(1:RSP-L-S) TO WBUF(WLEN + 1:RSP-L-S)\n",
    ),
    (
        "FINISH-SEND-RSP.\n    MOVE ZERO TO SENT\n",
        "FINISH-SEND-RSP.\n    SET ADDRESS OF SEND-BUF TO SEND-PTR\n    MOVE ZERO TO SENT\n",
    ),
    ("BY REFERENCE RSP-B(SENT + 1:)", "BY REFERENCE SEND-BUF(SENT + 1:)", 2),
    (
        "MOVE RSP-B(SENT + 1:KEEP-LEN) TO HOLD-OUT(1:KEEP-LEN)",
        "MOVE SEND-BUF(SENT + 1:KEEP-LEN) TO HOLD-OUT(1:KEEP-LEN)",
    ),
    (
        """        CALL "REPLY" USING BY REFERENCE REQ RSP
    ELSE
""",
        """        CALL "REPLY" USING BY REFERENCE REQ RSP
        SET SEND-PTR TO ADDRESS OF RSP-B
    ELSE
""",
    ),
    (
        """        CALL "REPLY" USING BY REFERENCE REQ2 RSP
    END-IF.
""",
        """        CALL "REPLY" USING BY REFERENCE REQ2 RSP
        SET SEND-PTR TO ADDRESS OF RSP-B
    END-IF.
""",
    ),
]
for item in replacements:
    old, new, *rest = item
    want = rest[0] if rest else 1
    count = text.count(old)
    if count != want:
        raise SystemExit(f"replacement count {count} want {want} for {old[:60]!r}")
    text = text.replace(old, new)

host = text.splitlines()
host_linkage = find_line(host, "LINKAGE SECTION.")
host_proc = find_line(host, "PROCEDURE DIVISION.")
host_end = find_line(host, "END PROGRAM server.")

send_items = [
    "*> Reply bytes stay where REPLY-AT built them.",
    "01 SEND-PTR            USAGE POINTER.",
    "01 SEND-BUF            PIC X(4096) BASED.",
    "01 METH-BYTE           PIC X BASED.",
    "*> In-place pack of two, three, and four addition names.",
    "01 PACK-I0             USAGE BINARY-CHAR UNSIGNED.",
    "01 PACK-I1             USAGE BINARY-CHAR UNSIGNED.",
    "01 PACK-I2             USAGE BINARY-CHAR UNSIGNED.",
    "01 PACK-I3             USAGE BINARY-CHAR UNSIGNED.",
    "01 PACK-Q0             USAGE BINARY-LONG UNSIGNED.",
    "01 PACK-Q1             USAGE BINARY-LONG UNSIGNED.",
    "01 PACK-Q2             USAGE BINARY-LONG UNSIGNED.",
    "01 PACK-Q3             USAGE BINARY-LONG UNSIGNED.",
    "01 PACK-TI             USAGE BINARY-CHAR UNSIGNED.",
    "01 PACK-TQ             USAGE BINARY-LONG UNSIGNED.",
    "01 PACK-LEN            USAGE BINARY-CHAR UNSIGNED.",
    "01 PACK-IDX            USAGE BINARY-CHAR UNSIGNED.",
    '01 PACK-DIGS           PIC X(10) VALUE "0123456789".',
]
out = []
out.extend(host[:host_linkage])
out.extend(ws_body)
out.extend(send_items)
out.extend(host[host_linkage:host_proc])
out.extend(based)
out.extend(host[host_proc:host_end])
out.extend(entry_para)
out.extend(proc_body)
out.append(host[host_end])
out.append("")

names = {}
dups = []
for i, line in enumerate(out, 1):
    s = line.strip()
    if s.startswith("01 ") and not s.startswith("01 FILLER"):
        name = s.split()[1].rstrip(".")
        if name in names:
            dups.append((name, names[name], i))
        else:
            names[name] = i

paras = {}
for i, line in enumerate(out, 1):
    if line[:1].isspace() or not line.endswith("."):
        continue
    s = line.strip()
    if (
        " " not in s
        and s[:-1].replace("-", "A").isalnum()
        and not s.startswith("01")
        and not s.startswith("END")
        and s[0].isalpha()
        and len(s) < 40
    ):
        name = s[:-1]
        if name in ("DIVISION",):
            continue
        if name in paras:
            dups.append(("para " + name, paras[name], i))
        else:
            paras[name] = i

allow = {"para LISTEN-ADDR", "para WATCH-IN", "para WATCH-OUT"}
bad = [d for d in dups if d[0] not in allow and ("para " + d[0]) not in allow]
if bad:
    print("DUPS", bad[:20])
    raise SystemExit(f"{len(bad)} unexpected duplicate names")

joined = "\n".join(out)
live = "\n".join(line for line in out if not line.lstrip().startswith("*>"))
if 'CALL "REPLY-AT"' in live:
    raise SystemExit("CALL REPLY-AT remains")
if "PROGRAM-ID. REPLY-AT" in joined:
    raise SystemExit("nested program id remains")
if joined.count("LINKAGE SECTION.") != 1 or joined.count("PROCEDURE DIVISION.") != 1:
    raise SystemExit("section count")
if "PLANT-REPLY-FIELDS." in joined or "UNPLANT-REPLY-FIELDS." in joined:
    raise SystemExit("plant paragraphs remain")

OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_text(joined + "\n")

# Core fed to cobc: drop the spliced program. The committed core is untouched.
core_text = CORE.read_text()
prog = "PROGRAM-ID. REPLY-AT."
end_mark = "END PROGRAM REPLY-AT."
a = core_text.find(prog)
b = core_text.find(end_mark)
if a < 0 or b < a:
    raise SystemExit("could not strip REPLY-AT")
header = "IDENTIFICATION DIVISION.\n"
pre = core_text.rfind(header, 0, a)
if pre >= 0 and core_text[pre + len(header) : a].strip() == "":
    a = pre
b = b + len(end_mark)
if b < len(core_text) and core_text[b] == "\n":
    b += 1
stripped = core_text[:a] + core_text[b:]
if "PROGRAM-ID. REPLY-AT." in stripped:
    raise SystemExit("REPLY-AT still in stripped core")
if "PROGRAM-ID. REPLY." not in stripped or "PROGRAM-ID. ANSWER-LINE." not in stripped:
    raise SystemExit("stripped core lost REPLY or ANSWER-LINE")
CORE_OUT.parent.mkdir(parents=True, exist_ok=True)
CORE_OUT.write_text(stripped)
print(
    f"wrote {OUT} lines {len(out)} prefix F{n} perform {perform} "
    f"ws {len(ws_body)} based {len(based)} proc {len(proc_body)}"
)
print(f"wrote {CORE_OUT} without REPLY-AT")
