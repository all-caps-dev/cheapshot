// TypeScript. Tests for hooks/mention.ts, run with: claude plugin test plugin
import { expect, mock, test } from 'claude-code/testing'
import type { On } from 'claude-code'

import { note } from '../hooks/mention'

/** Stands in for Claude Code: records which files it was asked to attach. */
function engine(on: On, env: Record<string, string> = {}, file: () => { value: any } = () => ({ value: { exitCode: 0, stdout: 'text/plain\n', stderr: '' } })) {
  const attached: string[] = []
  mock.env(on, env)
  on('process.run', file)
  on('prompt.mention', (_$, e) => {
    attached.push(e.path)
    return { type: 'file' }
  })
  return attached
}
const named = (path: string) => ({ mention: path, path })

test('a picture named with @ is not attached; the model is told to Read it', async ($, on) => {
  const attached = engine(on)
  for (const path of ['/p/my shot.png', '/p/SHOT.JPG', '/p/page.pdf', '/p/photo.dng', '/p/shot.jxl']) {
    expect(await $.prompt.mention(named(path))).toEqual({ type: null, context: [note(path)] })
  }
  expect(note('/p/my shot.png')).toContain('Read tool: `/p/my shot.png`')
  expect(attached).toEqual([])
})

test('other files are attached as before', async ($, on) => {
  const attached = engine(on)
  for (const path of ['/p/main.swift', '/p/Makefile']) await $.prompt.mention(named(path))
  expect(attached).toEqual(['/p/main.swift', '/p/Makefile'])
})

test('CHEAPSHOT_PASSTHROUGH=1 attaches the picture', async ($, on) => {
  const attached = engine(on, { CHEAPSHOT_PASSTHROUGH: '1' })
  await $.prompt.mention(named('/p/shot.png'))
  expect(attached).toEqual(['/p/shot.png'])
})

// No extension: the bytes decide. A picture, or an answer that is not a type, is not attached.
for (const [what, stdout] of [['a picture', 'image/png\n'], ['an unreadable file', "cannot open `/p/noext' (Permission denied)\n"]]) {
  test(`${what} with no extension is not attached`, async ($, on) => {
    const attached = engine(on, {}, () => ({ value: { exitCode: 0, stdout, stderr: '' } }))
    expect(await $.prompt.mention(named('/p/noext'))).toEqual({ type: null, context: [note('/p/noext')] })
    expect(attached).toEqual([])
  })
}

test('when the check itself fails, the file is not attached', async ($, on) => {
  const attached = engine(on, {}, () => { throw new Error('no file command') })
  expect(await $.prompt.mention(named('/p/noext'))).toEqual({ type: null, context: [note('/p/noext')] })
  expect(attached).toEqual([])
})
