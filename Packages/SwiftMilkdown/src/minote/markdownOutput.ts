/**
 * MiniNote (§6.15 ТЗ): «открытие и сохранение заметки через редактор не меняет синтаксис
 * чек-листа» — `- [ ] a` должен остаться `- [ ] a`, а не стать `* [ ] a` с пустой строкой между
 * пунктами. Две причины, обе в сериализации Markdown у Milkdown:
 *
 *  1. remark-stringify по умолчанию пишет маркер `*` — ставим `-` (как в ТЗ и у Android-клиента).
 *  2. Схема bullet_list передаёт в mdast `spread` строкой ("false"), а не булевым — remark
 *     такое значение игнорирует и разделяет все пункты пустой строкой (нумерованные списки
 *     этим не страдают — у них сравнение `=== "true"` есть). Переопределяем toMarkdown.
 */
import type { Ctx } from '@milkdown/kit/ctx'
import { remarkStringifyOptionsCtx } from '@milkdown/kit/core'
import { bulletListSchema } from '@milkdown/kit/preset/commonmark'

export function configureMarkdownOutput(ctx: Ctx) {
  ctx.update(remarkStringifyOptionsCtx, (prev) => ({ ...prev, bullet: '-' as const }))

  ctx.update(bulletListSchema.key, (prev) => (c) => ({
    ...prev(c),
    toMarkdown: {
      match: (node) => node.type.name === 'bullet_list',
      runner: (state, node) => {
        state
          .openNode('list', undefined, {
            ordered: false,
            spread: node.attrs.spread === true || node.attrs.spread === 'true',
          })
          .next(node.content)
          .closeNode()
      },
    },
  }))
}
