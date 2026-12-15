#!/bin/sh
set -eu
workers=${THESIS_WORKERS:-$(nproc)}
case "$workers" in ''|*[!0-9]*|0) exit 2 ;; esac
exec php -d zend.enable_gc=1 cluster.php "$workers"
