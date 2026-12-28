# pot-cobolpp

An HTCPCP coffee pot ([RFC 2324](https://www.rfc-editor.org/rfc/rfc2324)) for the December
Hackathon, written in COBOL ([`pot.cbl`](pot.cbl)) and compiled with
[COBOL++ (cobolpp)](https://github.com/cobolverse/cobolpp).

- The `Dockerfile` clones COBOL++ (cobolpp) at a pinned commit, compiles `pot.cbl` and runs the
  one binary on port 8080. Nothing is hidden: the source is in this folder.
- One process per CPU in the affinity mask, each with its own `SO_REUSEPORT` listener and
  epoll loop; every system call is a static `CALL` into the C library. Every answer is
  computed for its request.
- The entry's own checks (the hackathon validator, plus 2,010 requests and 110 odd
  connections diffed byte for byte against GnuCOBOL 3.2) live in
  [cobolverse/http-arena-cobolpp](https://github.com/cobolverse/http-arena-cobolpp).
