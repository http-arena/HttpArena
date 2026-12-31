#!/usr/bin/env bash
# Inside the container: one review of what is mounted at /review, as one JSON event per line on stdout, the
# answer last. progress.py reads them.
set -euo pipefail

# WebFetch has a small model read the pages, and Hetzner's API knows no Claude names
export ANTHROPIC_DEFAULT_HAIKU_MODEL="${REVIEW_MODEL:?}"

# --restricted: no settings files, so no hooks, and the file tools stay within the two directories.
# A CLAUDE.md the pull request brings along is no instruction either (CLAUDE_CODE_DISABLE_CLAUDE_MDS
# in the Dockerfile). --bare would cover both, but it takes an API key only, not the bearer
# token Hetzner's API wants.
# dontAsk: whatever is not allowed below is refused.
# No WebSearch: it runs on Anthropic's servers, and Hetzner's API has no such tools.
session=$(cat /proc/sys/kernel/random/uuid)
agent=(claude --restricted --strict-mcp-config
  --model "${REVIEW_MODEL:?}" --effort "${REVIEW_EFFORT:?}"
  --system-prompt-file /opt/review/system-prompt.md
  --permission-mode dontAsk
  --output-format stream-json --verbose
  --json-schema "$(cat /opt/review/schema.json)")

ended=0
timeout --signal=INT --kill-after=20s "${REVIEW_READING:-35m}" \
  "${agent[@]}" --session-id "$session" \
  --mcp-config /opt/review/mcp.json \
  --add-dir /work \
  --tools "Read,Grep,Glob,Bash,WebFetch" \
  --allowedTools "Read,Grep,Glob,Bash,WebFetch,mcp__http-arena" \
  -p "Review pull request #${PR_NUMBER:?}." </dev/null || ended=$?

# 124: the time is up, 137: and it did not stop by itself. Some pull requests have the model read on for
# ever, so it goes on in the same session with nothing left to do but answer.
if [ "$ended" = 124 ] || [ "$ended" = 137 ]; then
  echo "The time for reading is up. The agent writes the review from what it has."
  exec "${agent[@]}" --resume "$session" --tools "" \
    -p "The time for reading is up, and your tools are gone. Write the review now, from what you have seen. A check you did not settle is open, with \"not reached in time\" as its evidence. Report a violation only if you have seen all it needs." </dev/null
fi
exit "$ended"
