// TypeScript. A picture named with `@` in a prompt (`@shot.png`) goes the way a plain path does.
//
// Claude Code puts an `@` file into the prompt itself, with no tool call, so the Read hook
// (cheapshot-read.sh) never runs for it and the picture went to the model as it is. This hook
// keeps the picture out and tells the model to open the file with Read. The Read hook then does
// the rest: the text, the redaction, every switch, and the refusal when cheapshot is missing.
//
// It needs Claude Code 2.1.290 (`prompt.mention`). An older one does not load this module and says
// so; the hooks in hooks.json still run there. That is why this is not in cheapshot-paste: an
// event name an older Claude Code does not know would stop that whole plugin from loading.

import type { Register } from 'claude-code'

/** Every name cheapshot-read.sh checks. scripts/check-plugin.sh fails when the two lists differ. */
const NAMES = `
  ipynb pdf
  png jpg jpeg jpe webp gif heic heif heics hif avif jxl jp2 j2k jpf jpx j2c
  heifs avci mpo tif tiff bmp ico icns psd tga exr pbm pgm ppm hdr sgi pict qtif
  dib dds ktx ktx2 astc atx pvr dcm dicom pfm pct pic
  dng cr2 cr3 crw nef nrw arw orf ori rw2 raf pef srw sr2 srf 3fr erf mrw dcr mos iiq rwl fff dxo nefx axr raw
`
const PICTURE = new RegExp(`\\.(${NAMES.trim().replace(/\s+/g, '|')})$`, 'i')
/** A name with no extension, a dotfile included: Claude Code looks at the bytes. */
const NO_EXTENSION = /(^|\/)\.?[^./]+$/
/** What file(1) prints for any other kind, or for a name with no file (`@someone`). */
const NOT_A_PICTURE = /^(?!image\/)[\w-]+\/\S+\s*$|\(No such file or directory\)\s*$/

/** What the model reads in place of the picture. */
export function note(path: string): string {
  return (
    `[cheapshot: this file was named with @ and is not attached. Open it with the Read tool: \`${path}\`. ` +
    'If a masked copy of it is named in this prompt, open that copy instead.]'
  )
}

export const register: Register = on => {
  on('prompt.mention', async ($, e, next) => {
    let picture = PICTURE.test(e.path)
    if (!picture && NO_EXTENSION.test(e.path)) {
      const type = await $.process.run(['/usr/bin/file', '-bL', '--mime-type', '--', e.path])
      picture = type.exitCode !== 0 || !NOT_A_PICTURE.test(type.stdout)
    }
    if (!picture || (await $.env.get('CHEAPSHOT_PASSTHROUGH')) === '1') return next(e)
    return { type: null, context: [note(e.path)] }
    // If the check fails, the file is not attached: Claude Code would otherwise go on and read it.
  }).catch(($, e, next) => (next.called ? next(e) : { type: null, context: [note(e.path)] }))
}
