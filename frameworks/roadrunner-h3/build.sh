#!/usr/bin/env bash
# The roadrunner entry's folder, its Dockerfile included, with this folder's
# src/roadrunner_httparena_app.erl in place of its own.
set -euo pipefail
cd "$(dirname "$0")"
tar -c --exclude=./src/roadrunner_httparena_app.erl -C ../roadrunner . -C ../roadrunner-h3 src \
    | docker build -t httparena-roadrunner-h3 -
