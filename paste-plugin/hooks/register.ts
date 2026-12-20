// TypeScript. cheapshot-paste: pasted images reach the model as cheapshot's
// on-device OCR text instead of pixels. The logic is in ./core; this file
// wires the engine's `$` into it.

import type { Register } from 'claude-code'

import { attachmentShapedCount, createHandler, hasNoBox, heldBack, heldWords, isPersonOrigin, notSentNotice, visiblePaste, warmIfStale } from './core'

export const register: Register = on => {
  // UserMessage rewrites only the displayed row. Keep the model's text and
  // the original drop decision independent of the surface drawing it.
  // The terminal's ctrl+o view (isExpanded) shows the full text, so the person
  // can still read what the model got. Other surfaces have no ctrl+o and may
  // report every row expanded, so they keep the compact row.
  on('ui.render', { component: 'UserMessage' }, (_$, e, next) => {
    const { origin, text, isExpanded } = e.props
    if (origin.kind !== 'plugin' || origin.name !== 'cheapshot-paste') return next(e)
    if (isExpanded && e.surface === 'terminal') return next(e)
    const visible = visiblePaste(text)
    return visible === text ? next(e) : next({ ...e, props: { ...e.props, text: visible } })
  })

  // Warm macOS Vision at session start so the first paste does not hit the
  // ~13 s cold start. Started and not awaited: session start never waits on
  // it, and warmUp never rejects, so it cannot fail the session.
  on('session.start', ($, e, next) => {
    // Through warmIfStale so the first prompt does not start a second run.
    warmIfStale({
      run: (argv, init) => $.process.run(argv, init),
      getHome: () => $.env.get('HOME'),
    }, false)
    return next(e)
  })

  // A fresh handler per hook call: `$` belongs to the call that received it,
  // and `$.prompt.media` only answers while that submission is in flight.
  on('prompt.submit', ($, e, next) => {
    // Keep Vision warm while the session is active: at most one blank-image
    // run every 90 s (WARM_EVERY_MS), started and not awaited, on prompts without images.
    warmIfStale(
      { run: (argv, init) => $.process.run(argv, init), getHome: () => $.env.get('HOME') },
      (e.attachments ?? []).some(a => a.type === 'image'),
    )
    return createHandler({
      readMedia: args => $.prompt.media(args),
      run: (argv, init) => $.process.run(argv, init),
      // validate needs a literal name on $.env.get
      getHome: () => $.env.get('HOME'),
      // short|full|off for the success line; unset reads ~/.config/cheapshot/notice.
      noticeEnv: () => $.env.get('CHEAPSHOT_NOTICE'),
      // Keys the once-per-session first-paste note.
      sessionId: () => $.session.id(),
      toast: text => $.ui.toast(text),
      // Terminal: a line under the prompt while cheapshot reads. T3 Code
      // (an SDK host) attaches no surface and draws none of it (README).
      status: text => $.ui.status(text),
      // The engine refuses $.prompt.submit made inside a prompt.submit hook
      // ("it would wait on the turn this hook is holding"), so the resubmit
      // runs from a timer, after this hook has returned its drop.
      submit: args =>
        new Promise((resolve, reject) => {
          $.clock.after(0, () => {
            $.prompt.submit(args).then(resolve, reject)
          })
        }),
      // The prompt box goes only to a module that calls $.prompt.read: read
      // it, then put the text after whatever the person has typed since.
      fill: async text => {
        const box = await $.prompt.read()
        return $.prompt.fill({ text: box.text === '' ? text : `\n\n${text}`, mode: 'append' })
      },
    })(e, next)
  },
    // If the hook threw or ran out of budget before deciding, a prompt with
    // images is held back, never sent as pixels; any other prompt goes on.
    // next(e) replays the earlier answer if the hook had already called it.
  ).catch(($, e, next) => {
    const images = (e.attachments ?? []).filter(a => a.type === 'image')
    // Any attachment or line shaped like a T3 attachment line (parsed or not: a split or
    // unparseable one counts too) is held back: level 04 withholds documents, audio and
    // path-only files, so a crash must not send them.
    // T3 lists each pasted image twice (attachment and path line): count the larger, as core does.
    const media = Math.max((e.attachments ?? []).length, attachmentShapedCount(e.text))
    if (next.called || media === 0) return next(e)
    // Nothing below may throw: this is the last word on the prompt, and it must hold it back.
    try { $.ui.status(undefined) } catch { /* no status surface */ }
    const why = 'the cheapshot-paste hook failed'
    // No box to restore the prompt into (T3, an SDK host): resubmit the typed
    // words only (heldWords: no attachment line, no path, no captured-window data)
    // with a visible not-sent line, from a timer as in the handler.
    // Not for a slash command or hidden prompt: its text is not a prompt to resend.
    if (hasNoBox(e) && e.command === undefined && e.isMeta !== true) {
      try {
        const text = [heldWords(e.text), notSentNotice(Math.max(images.length, media), why)].filter(t => t !== '').join('\n\n')
        $.clock.after(0, () => {
          // asUser only for the person's own prompt; a peer's or a notice's stays theirs.
          void $.prompt.submit({ text, ...(isPersonOrigin(e) ? { asUser: true as const } : {}) }).catch(() => undefined)
        })
      } catch { /* the drop below still holds the prompt back */ }
    }
    return { drop: heldBack(why) }
  })
}
