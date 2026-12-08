import { expect, mock, test } from 'claude-code/testing'

const WINDOWS = [
  { kind: 'five_hour', percentUsed: 60, resetsAt: '2099-01-01T00:00:00Z' },
  { kind: 'seven_day', percentUsed: 59, resetsAt: '2099-01-03T00:00:00Z' },
]
const PROPS = { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 4, bodyColumns: 100, scroll: { offset: 0, bodyRows: 4 }, view: {} } as const
const GRAY = '#a8a49a'

test('USAGE shows only 5H, with its reset in parentheses', async ($, on) => {
  mock.store(on)
  mock.clock(on, { now: Date.parse('2098-12-31T22:00:00Z') })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('session.usage', () => ({ value: { startedAt: 0, context: { window: 200000, tokens: 50000 }, rateLimits: WINDOWS } }))
  await $.session.start({ surface: 'desktop', isInteractive: true, cwd: '/work' })
  for (const surface of ['terminal', 'desktop'] as const) {
    const band = await $.ui.mount({ plugin: 'ribbon', surface, component: 'AbovePrompt', props: PROPS })
    expect((await band.find({ type: 'Text', text: 'Usage 60% ' }))?.props.color).toBe(GRAY)
    expect(await band.find({ type: 'Text', text: '5H' })).toBeDefined()
    expect(await band.find({ text: ' (Resets in 2:00)' })).toBeDefined()
    expect(await band.find({ type: 'Text', text: /7D/ })).toBeUndefined()
    if (surface === 'desktop') expect(await band.find({ type: 'Svg', alt: '60%' })).toBeDefined()
    else expect((await band.find({ type: 'Text', text: '━'.repeat(6) }))?.props.color).toBe(GRAY)
    await band.unmount()
  }
})
