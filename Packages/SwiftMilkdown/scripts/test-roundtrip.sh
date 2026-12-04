#!/bin/sh
# Round-trip чек-листов через Milkdown в Docker (jsdom ставится вне проекта — package.json
# автора не меняем, чтобы update-upstream.sh не конфликтовал).
set -eu
cd "$(dirname "$0")/.."
exec ./scripts/build-editor.sh sh -c '
  pnpm install --frozen-lockfile >/dev/null &&
  npm install --silent --no-audit --no-fund --prefix /tmp/jsdom jsdom@26 &&
  JSDOM_ENTRY=/tmp/jsdom/node_modules/jsdom/lib/api.js node scripts/test-roundtrip.mjs &&
  JSDOM_ENTRY=/tmp/jsdom/node_modules/jsdom/lib/api.js node scripts/test-wikilink-caret.mjs
'
