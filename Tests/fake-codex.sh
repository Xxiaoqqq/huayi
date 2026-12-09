#!/bin/bash
set -euo pipefail

if [[ -n ${OPENAI_API_KEY+x}${CODEX_API_KEY+x}${CODEX_ACCESS_TOKEN+x}${OPENAI_BASE_URL+x} ]]; then
    exit 3
fi

if [[ "$2" == login ]]; then
    printf '%s\n' 'Logged in using ChatGPT' >&2
    exit 0
fi

input=$(cat)
case "$input" in
    *sample-delayed*) exec /bin/sleep 5 ;;
    *sample-rate-limit*)
        printf '%s\n' '{"type":"turn.failed","error":{"code":"usage_limit_reached","message":"Request limited"}}'
        exit 1 ;;
    *sample-no-search*) ;;
    *sample-brief*) [[ "$*" == *'web_search="disabled"'* ]] || exit 4 ;;
    *) printf '%s\n' '{"type":"item.completed","item":{"type":"web_search","action":{"type":"search"}}}' ;;
esac
printf '%s\n' \
    '{"type":"item.completed","item":{"type":"agent_message","text":"{\"translation\":\"译文\",\"explanation\":\"释义\",\"sources\":[{\"title\":\"来源\",\"url\":\"http://example.org/unverified\"},{\"title\":\"依据\",\"url\":\"https://example.org/verified\"}]}"}}' \
    '{"type":"turn.completed"}'
