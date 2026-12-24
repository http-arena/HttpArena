# vix on HttpArena

vix entry for HttpArena: HTTP/1.1 and WebSocket served by `vix.viper`, built in
`tuned` mode.

## Notes

- The Dockerfile pins V 0.5.3 at commit `9118ffb` (`v version`) and vix at commit
  `95b756a`.
- `json-comp` writes the dataset answer directly into the reusable response buffer and
  uses the built-in `vix.middleware.gzip`; `json` uses `vix.jsondoc`, the framework's
  standard dynamic JSON document module.
- `fortunes` renders the page directly into the reusable response buffer and escapes
  each message with `vix.html_escape`.
- `async` answers `GET /delay/{ms}` by detaching the connection to its hub loop and
  arming a timer, so waiting requests hold no worker thread.
- The image sets `READ_BUFFER=512` and `MAX_CONNS=1100000` so the `connections-1m`
  ramp can reach a million idle connections within the memory cap.
- The image is built with `-prod`.
- `BODY_BUFFER_MAX` caps the reusable response body buffer and defaults to 32768 bytes.
- The app reads `ADDR`, `DATASET`, `MAX_CONNS`, `WORKERS`, `READ_BUFFER`,
  `BODY_BUFFER_MAX`, `DATABASE_URL` and `DATABASE_MAX_CONN` from the environment.
