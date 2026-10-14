#!/bin/sh
# Сборка JS-части редактора (src/ → Sources/SwiftMilkdown/Resources/Editor) в Docker —
# Node.js на машине не нужен. node_modules живут в именованном Docker-томе, а не в папке
# пакета: там Linux-бинарники (rolldown/esbuild), им не место рядом с macOS-исходниками.
#
#   ./scripts/build-editor.sh             — install по lockfile + typecheck + build
#   ./scripts/build-editor.sh pnpm <args> — произвольная команда pnpm в том же окружении
#                                           (например: pnpm update @milkdown/kit)
set -eu

cd "$(dirname "$0")/.."
NODE_IMAGE="node:22-bookworm-slim"
VOLUME="swiftmilkdown_node_modules"

if [ "$#" -eq 0 ]; then
  set -- sh -c "pnpm install --frozen-lockfile && pnpm typecheck && pnpm build"
fi

exec docker run --rm \
  -v "$PWD":/work \
  -v "$VOLUME":/work/node_modules \
  -w /work \
  -e COREPACK_ENABLE_DOWNLOAD_PROMPT=0 \
  -e CI=true \
  -e npm_config_store_dir=/work/node_modules/.pnpm-store \
  "$NODE_IMAGE" \
  sh -c 'corepack enable >/dev/null && exec "$@"' sh "$@"
