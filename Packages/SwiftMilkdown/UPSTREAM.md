# SwiftMilkdown — вендоренная копия с правками MiniNote

Оригинал: https://github.com/LabeeHive/SwiftMilkdown (MIT, см. `LICENSE`).
Базовая версия автора — в файле `.upstream-version`.

## Зачем копия

Оригинальный пакет даёт WYSIWYG-редактор Markdown, но без API для панели инструментов:
JS-команды форматирования недоступны снаружи, а текущее форматирование под курсором
в Swift не передаётся. MiniNote добавляет это сам.

## Что изменено относительно автора

Собственные файлы MiniNote (у автора их нет — при обновлении не конфликтуют):

| Файл | Назначение |
|---|---|
| `src/minote/formatting.ts` | Команды (`runCommand`) и плагин `formatState` → Swift |
| `src/minote/markdownOutput.ts` | Вывод Markdown: маркер `-` вместо `*` и плотные списки (обход бага Milkdown со `spread`-строкой) — чек-лист не меняет синтаксис при сохранении |
| `src/minote/overrides.css` | §6.3 ТЗ: прозрачный фон поля заметки и узкий горизонтальный отступ |
| `scripts/test-roundtrip.sh` | Round-trip `- [ ]`/`- [x]` через парсер и сериализатор Milkdown (Docker + jsdom), §10.1 ТЗ |
| `Sources/SwiftMilkdown/MilkdownCommander.swift` | Swift-API: `perform(_:)`, `@Published state` |
| `scripts/build-editor.sh` | Сборка JS в Docker (Node на машине не нужен) |
| `scripts/update-upstream.sh` | Обновление до новой версии автора |
| `UPSTREAM.md`, `.upstream-version` | Этот документ и базовая версия |

Точки подключения в файлах автора (помечены комментарием `MiniNote`):

- `src/main.ts` — импорты из `./minote/*`, `configureMarkdownOutput(ctx)` в `.config`,
  `.use(formatStatePlugin)`, `installFormattingBridge(editor, bridge)` — 6 строк, все с `// MiniNote`.
- `Sources/SwiftMilkdown/MilkdownEditor.swift` — параметр `commander:` в `init`,
  `commander?.webView = webView`, обработка сообщения `formatState` в `Coordinator`.
- `Package.swift` — без тестовой цели (тесты автора не вендорятся).

`Sources/SwiftMilkdown/Resources/Editor/` — артефакт сборки из `src/`, коммитится в репозиторий
(Xcode не умеет запускать Node при сборке приложения).

## Сборка JS после правок в `src/`

```sh
./scripts/build-editor.sh
```

Контейнер `node:22-bookworm-slim`, `pnpm install --frozen-lockfile`, `tsc --noEmit`, `vite build`.
`node_modules` — в Docker-томе `swiftmilkdown_node_modules`. Сборка исходников автора без
правок побайтно совпадает с бандлом из релиза 1.4.0 — то есть воспроизводима.

## Обновление до новой версии автора

```sh
./scripts/update-upstream.sh 1.5.0   # тег или коммит автора
```

Скрипт делает трёхстороннее слияние каждого файла (база `.upstream-version` → новая версия
автора → наш файл), переносит наши точки подключения, обновляет `.upstream-version` и
пересобирает редактор. При конфликте останавливается и перечисляет файлы с маркерами
`<<<<<<<`. После обновления — прогнать UI-тест
`testCategoryDetailDoesNotLeakAndFormattingToolbarWorksAgainstLiveBackend` (панель форматирования).

**Чек-листы (§6.15 ТЗ).** Milkdown разбирает task list нативно, поэтому обёртка ☐/☑ на границе
редактора, которую ТЗ называет запасным вариантом, не нужна. Нормализация `- []` → `- [ ]`
сделана на стороне Swift (`Checklist.normalizingBrokenMarkers`), отметка в просмотре — тоже
Swift (`Checklist.toggling`, строка берётся из `SourceRange` swift-markdown). После обновления
Milkdown запускать `./scripts/test-roundtrip.sh` — он ловит возврат `*`-маркера и «рыхлых» списков.

Что проверять при обновлении Milkdown: имена узлов/марок (`bullet_list`, `strong`,
`strike_through`, `list_item.attrs.checked`…) и экспорт команд из `@milkdown/kit` —
на них завязан `src/minote/formatting.ts`; `tsc` в `build-editor.sh` поймает переименования команд.

## Как избавиться от копии в будущем

Предложить автору PR с API панели (`runCommand` + `formatState` + `MilkdownCommander`).
Если его примут — вернуться на зависимость от оригинального пакета и удалить эту папку.

## Ссылки между заметками (§6.19)

- `src/minote/formatting.ts`: в `FormatState` добавлены `caretBefore`/`caretAfter` (текст блока
  вокруг курсора) и команда `wikiLink` (замена набранного «[[запрос» на «[[Название]]»).
  Правка файла только наша — файлы автора не затронуты.
- Milkdown сериализует «[[» как «\[\[». Это ожидаемо: приложение снимает экранирование перед
  сохранением (`NoteLinks.unescapeBrackets`). Если после обновления upstream поведение
  изменится, `scripts/test-roundtrip.sh` покажет расхождение на кейсах «See [[Note B]]».
