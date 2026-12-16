#!/usr/bin/env bash
set -uo pipefail

WS_PORT="${WS_PORT:-8765}"
CHECK_INTERVAL="${CHECK_INTERVAL:-15}"
MAX_FAILURES="${MAX_FAILURES:-3}"

cd /var/www/html/Game/server || exit 1

python3 main.py &
PY_PID=$!
trap 'kill -TERM "${PY_PID}" 2>/dev/null; exit 0' TERM INT

failures=0
while sleep "${CHECK_INTERVAL}"; do
    kill -0 "${PY_PID}" 2>/dev/null || exit 1

    curl -sS --max-time 5 -o /dev/null "http://127.0.0.1:${WS_PORT}/" 2>/dev/null
    rc=$?
    if [ "${rc}" -eq 28 ] || [ "${rc}" -eq 7 ]; then
        failures=$((failures + 1))
        echo "[watchdog] pas de reponse (${failures}/${MAX_FAILURES}, curl=${rc})"
        if [ "${failures}" -ge "${MAX_FAILURES}" ]; then
            kill -TERM "${PY_PID}" 2>/dev/null
            exit 1
        fi
    else
        failures=0
    fi
done
