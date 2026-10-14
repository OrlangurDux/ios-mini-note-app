#!/bin/sh
# Обновление вендоренного SwiftMilkdown до новой версии автора (LabeeHive/SwiftMilkdown)
# с сохранением правок MiniNote. Трёхстороннее слияние по каждому файлу:
#   база   — файл автора в версии из .upstream-version (от неё сделаны наши правки)
#   их     — файл автора в новой версии
#   наш    — текущий файл в Packages/SwiftMilkdown
# Правки, не пересекающиеся с изменениями автора, переносятся автоматически; при пересечении
# в файле остаются маркеры <<<<<<< / >>>>>>> — их нужно разрешить руками (список в конце).
#
#   ./scripts/update-upstream.sh 1.5.0     — тег/коммит новой версии автора
#
# После успешного слияния сам пересобирает редактор (scripts/build-editor.sh, Docker).
set -eu

NEW_REF="${1:?Укажите тег или коммит новой версии, например: $0 1.5.0}"
REPO_URL="https://github.com/LabeeHive/SwiftMilkdown.git"

cd "$(dirname "$0")/.."
PKG="$PWD"
OLD_REF="$(cat .upstream-version)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git clone --quiet "$REPO_URL" "$WORK/repo"
git -C "$WORK/repo" rev-parse --verify --quiet "$OLD_REF^{commit}" >/dev/null || { echo "Нет базовой версии $OLD_REF в $REPO_URL" >&2; exit 1; }
git -C "$WORK/repo" rev-parse --verify --quiet "$NEW_REF^{commit}" >/dev/null || { echo "Нет версии $NEW_REF в $REPO_URL" >&2; exit 1; }

# Что из репозитория автора мы вендорим. Example/, Tests/, .github/ — не нужны приложению;
# Resources/Editor — артефакт сборки, пересобирается из src/.
is_vendored() {
  case "$1" in
    Example/*|Tests/*|.github/*|.gitignore|Sources/SwiftMilkdown/Resources/Editor/*) return 1 ;;
    *) return 0 ;;
  esac
}

CONFLICTS=""
ADDED=""
REMOVED=""

for file in $(git -C "$WORK/repo" ls-tree -r --name-only "$NEW_REF"); do
  is_vendored "$file" || continue
  mkdir -p "$(dirname "$PKG/$file")"
  git -C "$WORK/repo" show "$NEW_REF:$file" > "$WORK/theirs"
  if git -C "$WORK/repo" cat-file -e "$OLD_REF:$file" 2>/dev/null; then
    git -C "$WORK/repo" show "$OLD_REF:$file" > "$WORK/base"
  else
    : > "$WORK/base"
  fi
  if [ ! -e "$PKG/$file" ]; then
    cp "$WORK/theirs" "$PKG/$file"
    ADDED="$ADDED\n  $file"
    continue
  fi
  if ! git merge-file -L "MiniNote" -L "$OLD_REF" -L "$NEW_REF" "$PKG/$file" "$WORK/base" "$WORK/theirs"; then
    CONFLICTS="$CONFLICTS\n  $file"
  fi
done

# Файлы, которые автор удалил в новой версии (наши собственные файлы не трогаем).
for file in $(git -C "$WORK/repo" ls-tree -r --name-only "$OLD_REF"); do
  is_vendored "$file" || continue
  if ! git -C "$WORK/repo" cat-file -e "$NEW_REF:$file" 2>/dev/null && [ -e "$PKG/$file" ]; then
    REMOVED="$REMOVED\n  $file"
  fi
done

[ -n "$ADDED" ] && printf "Новые файлы автора:%b\n" "$ADDED"
[ -n "$REMOVED" ] && printf "Удалены у автора (проверьте и удалите вручную):%b\n" "$REMOVED"

if [ -n "$CONFLICTS" ]; then
  printf "\nКонфликты слияния — разрешите маркеры <<<<<<< в файлах:%b\n" "$CONFLICTS"
  printf "Затем: echo %s > .upstream-version && ./scripts/build-editor.sh\n" "$NEW_REF"
  exit 1
fi

echo "$NEW_REF" > .upstream-version
echo "Слияние $OLD_REF → $NEW_REF без конфликтов. Пересборка редактора…"
./scripts/build-editor.sh
