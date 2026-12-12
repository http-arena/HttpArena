---
title: Validation
seo_title: "Uneven Cost Benchmark: Validation Checks"
description: "The checks validate.sh runs for the uneven cost benchmark."
---

The profile sends the baseline GET to `/baseline11`, so `validate.sh` runs the [baseline checks](/docs/test-profiles/h1/baseline/validation/) for every framework subscribed to `uneven-cost`. These are its own, for `/spin`.

## Zero

Sends `GET /spin/0` and verifies the body is `0`.

## Content-Type header

Verifies the `Content-Type` response header of `GET /spin/1000` is `text/plain`.

## Randomized spin

Sends `GET /spin/{us}` with `{us}` drawn fresh between 20,000 and 60,000. Verifies:

- the response is `200`
- the body is the requested number
- the response did not arrive before `us` microseconds had passed

## The spin uses the CPU

Sends `GET /spin/40000` 25 times, one after another: a second of spinning. The server's CPU, read from its container's cgroup, has to grow by at least 800 ms over them.

A server that sleeps for the time asked, or answers from a cache, passes every check above and fails this one. Where the cgroup can't be read (cgroup v1, rootless Docker), `validate.sh` skips it and says so.
