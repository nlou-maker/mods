import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { CacheFacts, Window } from '../types'
import { HUE, INK, LINE, MUTED, TEXT, TTL_MIN, TTL_MS, WORD, chipShapes, familyOf, svgDoc, fmtIdle, kindOf } from './cache-art'
import type { CacheView } from './cache-art'

// A band above the prompt, split in two halves.
// Left: Usage, how much of the 5-hour window is used, as a gray rounded pill, with
// when it resets in parentheses under it. Right: Context, how much of this chat's
// memory is left, as a pill in the prompt cache's color, red while the cache is
// warm and blue once it is cold, with a rounded WARM or COLD box and the minutes
// left (or time idle) under it. Anything under 15% left turns red. The terminal
// gets the same facts as plain text. Zero token cost: it reads the engine's own
// figures and draws.

const CELLS = 10
const LOW_AT = 15
const TIGHT_CELLS = 6
/** How often the band redraws, so the countdown and the warm-to-cold flip stay current. */
const TICK_MS = 30_000

const windows = atom({ plugin: 'ribbon', key: 'windows' } as const, [] as Window[])
const cache = atom({ plugin: 'ribbon', key: 'cache' } as const, null as CacheFacts | null)

const NAMES: Record<string, string> = { five_hour: '5H', seven_day: '7D', context: 'CTX', spend_limit: 'SPEND' }
const TRACK = '#33312b' // the empty part of a bar
/** One soft gray for every word, number and bar fill on both sides; red still means under 15% left. */
const GRAY = '#a8a49a'
const LOW = HUE.warm
const BAR = '━'

const clean = (list: readonly Window[]): Window[] =>
  list.map(w => ({ kind: w.kind, percentUsed: w.percentUsed, resetsAt: w.resetsAt }))

/** Whole cells for a percent of a bar, clamped to the bar. */
const cellsOf = (pct: number, total: number) => Math.max(0, Math.min(total, Math.round((pct / 100) * total)))

const fmtReset = (iso: string | undefined, now: number): string => {
  if (!iso) return ''
  const ms = Date.parse(iso) - now
  if (Number.isNaN(ms)) return ''
  if (ms <= 0) return 'resetting'
  const mins = Math.round(ms / 60000)
  const hours = Math.floor(mins / 60)
  if (hours < 24) return `${hours}:${String(mins % 60).padStart(2, '0')}`
  return `${Math.floor(hours / 24)}d ${hours % 24}h`
}

/** What the cache drawings read, or null until a request and its context size are known. */
export const viewOf = (c: CacheFacts | null, now: number): CacheView | null => {
  if (!c || c.lastAt <= 0 || c.tokens <= 0) return null
  const idleMs = Math.max(0, now - c.lastAt)
  return {
    mode: idleMs >= TTL_MS ? 'cold' : 'warm',
    idle: fmtIdle(idleMs),
    idleMin: Math.floor(idleMs / 60000),
    tokens: c.tokens,
    window: c.window,
    mine: familyOf(c.model),
  }
}

const pull = async ($: EngineInterface): Promise<void> => {
  const u = await $.session.usage()
  await update($, windows, () => clean(u.rateLimits))
}

/** Fresh context figures from the engine onto the cache facts, when it has them. */
const measure = async ($: EngineInterface, lastAt: number | null, model: string | null): Promise<void> => {
  const u = await $.session.usage()
  const m = model ?? (await $.session.model())
  await update($, cache, c => ({
    lastAt: lastAt ?? c?.lastAt ?? 0,
    tokens: u.context.tokens && u.context.tokens > 0 ? u.context.tokens : (c?.tokens ?? 0),
    window: u.context.window || c?.window || 0,
    model: m || c?.model || null,
  }))
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await pull($)
    $.clock.every(TICK_MS, () => $.ui.invalidate('ui.render'))
    return next(e)
  })

  on('session.measure', async ($, e, next) => {
    if (e.changed.includes('rateLimits')) {
      await update($, windows, () => clean(e.rateLimits))
    }
    if (e.changed.includes('context') && e.context.tokens && e.context.tokens > 0) {
      const tokens = e.context.tokens
      await update($, cache, c => (c ? { ...c, tokens, window: e.context.window || c.window } : c))
    }
    return next(e)
  })

  // A resumed or forked session knows how long it was away and how big it is.
  on('classic.SessionStart', async ($, e, next) => {
    const r = await next(e)
    if (e.source === 'clear' || e.source === 'compact') {
      await update($, cache, () => null)
    } else if ((e.source === 'resume' || e.source === 'fork') && typeof e.seconds_since_last_response === 'number') {
      const now = await $.clock.now()
      const lastAt = now - e.seconds_since_last_response * 1000
      const window = (await $.session.usage()).context.window
      const model = typeof e.model === 'string' ? e.model : await $.session.model()
      const tokens = typeof e.context_tokens === 'number' ? e.context_tokens : 0
      await update($, cache, () => ({ lastAt, tokens, window, model }))
    }
    return r
  }).catch(($, e, next) => next(e)) // a band that fails to seed never holds up the session

  // Each main-thread request reads or writes the cache, so its start resets the hour.
  on('turn.step', async function* ($, e, next) {
    if (!e.agentId) {
      const now = await $.clock.now()
      await update($, cache, c => ({ lastAt: now, tokens: c?.tokens ?? 0, window: c?.window ?? 0, model: c?.model ?? null }))
    }
    yield* next(e)
  })

  on('turn.complete', async ($, e, next) => {
    const r = await next(e)
    if (e.agentId) return r
    const now = await $.clock.now()
    const c = await read($, cache)
    // turn.step stamps the exact request time; when no step of this turn did, the turn's end is the floor.
    const lastAt = !c || now - c.lastAt > e.durationMs ? now : c.lastAt
    await measure($, lastAt, e.usage?.model ?? null)
    return r
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    if (e.props.hasSurvey) return next(e)

    const ui = $.ui.resolve(e)
    const { Box, Text } = ui
    // Svg draws on desktop, mobile and VS Code; the terminal gets the text form.
    // Ask the surface, not the table: the terminal's table still lists Svg.
    const Svg = e.surface !== 'terminal' && 'Svg' in ui ? ui.Svg : null
    const now = await $.clock.now()
    // The context window as one more meter: how much of this chat's memory is left. No reset time.
    const ctx = await $.session.usage().then(u => u.context).catch(() => null)
    const ctxPct = ctx && ctx.window > 0 && ctx.tokens ? (ctx.percent ?? (100 * ctx.tokens) / ctx.window) : null
    const list = [
      ...(await read($, windows)),
      ...(ctxPct === null ? [] : [{ kind: 'context', percentUsed: Math.round(ctxPct) } as Window]),
    ]
    const view = viewOf(await read($, cache), now)

    if (list.length === 0 && !view) {
      return (
        <Box paddingX={1}>
          <Text color={MUTED}>waiting for the first reply</Text>
        </Box>
      )
    }

    const columns = e.props.bodyColumns ?? e.viewport?.columns ?? 100
    const kind = kindOf(columns)
    const cells = kind === 'tight' ? TIGHT_CELLS : CELLS

    const leftOf = (w: Window | undefined) => (w ? Math.max(0, Math.round((100 - w.percentUsed) * 10) / 10) : null)
    const tint = (left: number | null, base: string) => (left !== null && left < LOW_AT ? LOW : base)
    const byKind = (k: string) => list.find(w => w.kind === k)
    const week = byKind('seven_day')
    const hours = byKind('five_hour')
    const wk = leftOf(week)
    const hr = leftOf(hours)
    const ctxLeft = leftOf(byKind('context'))
    const others = list.filter(w => !['seven_day', 'five_hour', 'context'].includes(w.kind))

    // Only the 5-hour window is shown; the week falls in only when there is no 5-hour figure.
    const shown = hours ?? week
    const shownLeft = leftOf(shown)
    // Usage shows what is used, so the pill grows as you work; red still means under 15% left.
    const usedOf = (left: number) => Math.round((100 - left) * 10) / 10
    const usedPct = shownLeft === null ? null : usedOf(shownLeft)
    const shownColor = tint(shownLeft, GRAY)
    const ctxColor = tint(ctxLeft, view ? HUE[view.mode] : GRAY)

    // A rounded pill: a drawing where the surface has Svg, a line of bar cells in the terminal.
    const PILL_H = 9
    // Drawn a little wider than its half should need, then held to the space left: it fills the half
    // and never runs past it. The ends stay round because the stretch is small.
    const PILL_W = Math.max(80, Math.round((columns / 2 - 16) * 9))
    const pill = (key: string, pct: number, color: string) => {
      if (Svg) {
        const r = PILL_H / 2
        const fill = Math.round((Math.max(0, Math.min(100, pct)) / 100) * PILL_W)
        const source =
          `<svg xmlns="http://www.w3.org/2000/svg" width="${PILL_W}" height="${PILL_H}" viewBox="0 0 ${PILL_W} ${PILL_H}" preserveAspectRatio="none">` +
          `<rect width="${PILL_W}" height="${PILL_H}" rx="${r}" fill="${TRACK}"/>` +
          (fill > 0 ? `<rect width="${Math.max(fill, PILL_H)}" height="${PILL_H}" rx="${r}" fill="${color}"/>` : '') +
          '</svg>'
        return (
          <Box key={key} flexGrow={1} flexShrink={1}>
            <Svg source={source} alt={`${Math.round(pct)}%`} height={PILL_H} />
          </Box>
        )
      }
      const n = cellsOf(pct, cells)
      return (
        <Box key={key} flexDirection="row" flexShrink={0}>
          <Text color={color}>{BAR.repeat(n)}</Text>
          <Text color={TRACK}>{BAR.repeat(cells - n)}</Text>
        </Box>
      )
    }

    // The window's name and, for 5H only, when it resets.
    const stat = (name: string, left: number | null, w: Window | undefined) => {
      if (left === null || !w) return null
      const reset = w.kind === 'five_hour' ? fmtReset(w.resetsAt, now) : ''
      return (
        <Box key={name} flexDirection="row" flexShrink={0} marginRight={2}>
          <Text color={tint(left, GRAY)} bold>{name}</Text>
          {reset ? <Text color={GRAY}>{reset === 'resetting' ? ' (Resetting)' : ` (Resets in ${reset})`}</Text> : null}
        </Box>
      )
    }

    const usageCol = (
      <Box key="usage" flexDirection="column" flexShrink={0} marginRight={3} {...(kind === 'wide' ? { width: '50%', flexShrink: 1 } : {})}>
        {usedPct === null ? (
          <Box flexDirection="row">
            <Text color={GRAY} bold>Usage </Text>
            <Text color={MUTED}>waiting for the first reply</Text>
          </Box>
        ) : (
          <Box flexDirection="row" alignItems="center" paddingRight={2}>
            <Box flexShrink={0}><Text color={shownColor} bold>{`Usage ${usedPct}% `}</Text></Box>
            {pill('usage-pill', usedPct, shownColor)}
          </Box>
        )}
        <Box flexDirection="row">
          {hours ? stat('5H', hr, hours) : stat('7D', wk, week)}
          {others.map(w => stat(NAMES[w.kind] ?? w.kind.toUpperCase(), leftOf(w), w))}
        </Box>
      </Box>
    )

    // Context takes the cache's color: red while warm, blue once cold.
    const ctxRow =
      ctxLeft === null ? null : (
        <Box key="ctx" flexDirection="row" alignItems="center" paddingRight={2}>
          <Box flexShrink={0}><Text color={ctxColor} bold>{`Context ${ctxLeft}% `}</Text></Box>
          {pill('ctx-pill', ctxLeft, ctxColor)}
        </Box>
      )

    let cacheRow = null
    if (view) {
      const mode = view.mode
      const hue = HUE[mode]
      // Rounded WARM/COLD box: a plain drawing (no embedded font) on desktop, a filled Box in the terminal.
      const pic = Svg ? chipShapes(0, 0, WORD[mode], hue, 13, 1) : null
      const chip = pic && Svg ? (
        <Svg key="chip" source={svgDoc(pic.w, pic.h, pic.svg, false)} alt={WORD[mode]} width={pic.w} height={pic.h} />
      ) : (
        <Box key="chip" backgroundColor={hue} paddingX={1} flexShrink={0}>
          <Text color={INK} bold>{WORD[mode]}</Text>
        </Box>
      )
      const note = mode === 'cold' ? ` ${view.idle} idle` : ` ${Math.max(0, TTL_MIN - view.idleMin)}m left`
      cacheRow = (
        <Box key="cache" flexDirection="row" alignItems="center">
          {chip}
          <Text color={hue} bold>{note}</Text>
        </Box>
      )
    }

    // Wide: usage on the left, cache and CTX on the right. Narrower: the right side drops below.
    const wide = kind === 'wide'
    return (
      <Box flexDirection={wide ? 'row' : 'column'} paddingX={1}>
        {usageCol}
        {wide ? (
          // One thin divider mark, centred between the two rows.
          <Box key="divider" flexShrink={0} marginRight={2} alignSelf="center">
            <Text color={LINE}>│</Text>
          </Box>
        ) : null}
        {/* CONTEXT on top, WARM under it, with room before the band's right edge. */}
        <Box key="right" flexDirection="column" flexShrink={0} paddingRight={3} {...(wide ? { width: '50%', flexShrink: 1 } : {})}>
          {ctxRow}
          {cacheRow}
        </Box>
      </Box>
    )
  })
}
