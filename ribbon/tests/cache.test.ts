import { expect, mock, test } from 'claude-code/testing'
const PROPS = { hasSurvey: false, isCollapsed: false, isWorking: false, maxRows: 4, bodyColumns: 100, scroll: { offset: 0, bodyRows: 4 }, view: {} } as const
test('warm: rounded WARM box, Context and time left in red', async ($, on) => {
  mock.store(on)
  mock.clock(on, { now: Date.parse('2098-12-31T22:00:00Z') })
  on('session.start', ($, e) => ({ cwd: e.cwd }))
  on('classic.SessionStart', () => ({}))
  on('session.usage', () => ({ value: { startedAt: 0, context: { window: 200000, tokens: 50000 }, rateLimits: [{ kind: 'five_hour', percentUsed: 40 }] } }))
  await $.session.start({ surface: 'desktop', isInteractive: true, cwd: '/work' })
  await $.classic.SessionStart({ source: 'resume', seconds_since_last_response: 420, context_tokens: 50000, model: 'claude-opus-5-5' } as never)
  const band = await $.ui.mount({ plugin: 'ribbon', surface: 'desktop', component: 'AbovePrompt', props: PROPS })
  expect(await band.find({ type: 'Svg', alt: 'WARM' })).toBeDefined()
  expect((await band.find({ type: 'Text', text: ' 53m left' }))?.props.color).toBe('#cc6363')
  expect((await band.find({ type: 'Text', text: /^Context / }))?.props.color).toBe('#cc6363')
})
