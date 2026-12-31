// @ts-check
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import lucode from 'lucode-starlight';
// Languages: which are on, and their UI strings. See i18n.mjs for the rule.
import { starlightLocaleConfig, label, localized } from './i18n.mjs';

// GitHub Pages site on its own domain, set in the repository's Pages settings, so it is served from
// the root. Without that domain GitHub serves it under /<repo name>/ and every link breaks.
export default defineConfig({
  site: 'https://docs.cheapturn.app',
  base: '/',
  // The research pages are gone. Their old addresses open the home page.
  redirects: {
    '/research/video-frames': '/',
    '/research/structured-output': '/',
    '/research/pdf-pipeline': '/',
    '/research/no-llm': '/',
  },
  integrations: [
    starlight({
      // The title is the product name and the description is a plain string in
      // Starlight 0.42 (it cannot be localized), so both stay English here.
      title: 'cheapshot',
      description: 'On-device OCR for coding agents: the words on your screen, not the pixels, with secrets redacted before the text leaves your Mac.',
      social: [{ icon: 'github', label: 'GitHub', href: 'https://github.com/all-caps-dev/cheapshot' }],
      // Plausible analytics, self-hosted at stats.ilano.fyi. No cookies. The footer in
      // src/i18n/ui/en.json tells readers.
      head: [
        // The picture a shared link shows. It is the landing page's own file, so there is one to update.
        { tag: 'meta', attrs: { property: 'og:image', content: 'https://cheapturn.app/img/social.png' } },
        { tag: 'meta', attrs: { property: 'og:image:type', content: 'image/png' } },
        { tag: 'meta', attrs: { property: 'og:image:width', content: '1200' } },
        { tag: 'meta', attrs: { property: 'og:image:height', content: '630' } },
        { tag: 'meta', attrs: { property: 'og:image:alt', content: 'cheapturn. Screenshots in. Text out. 82% fewer image tokens on the images and PDFs it read. Beside the words, a stack of green and white perforated paper with 82% printed on the top sheet.' } },
        { tag: 'script', attrs: { defer: true, src: 'https://stats.ilano.fyi/js/pa-Q8k7ajw1geZTJC-_LaKW6.js' } },
        { tag: 'script', content: 'window.plausible=window.plausible||function(){(plausible.q=plausible.q||[]).push(arguments)},plausible.init=plausible.init||function(i){plausible.o=i||{}};plausible.init();' },
      ],
      // Long commands wrap. On a phone the end of the setup line was out of view.
      // After changing this, build once with `astro build --force`: the page cache keeps the old code.
      expressiveCode: { defaultProps: { wrap: true } },
      customCss: ['./src/styles/custom.css'],
      // Footer override: renders lucode's doc footer, then the site's footer
      // line, which the theme shows only on the home page.
      // PageTitle override: the theme's, with names on its previous and next arrows.
      components: { Footer: './src/components/Footer.astro', PageTitle: './src/components/PageTitle.astro' },
      // English stays at the root (/use/). A language only gets
      // a folder (/es/use/) once i18n.mjs finds it complete; with
      // none complete this adds nothing and the site is monolingual English.
      ...starlightLocaleConfig(),
      // Labels live in src/i18n/ui/en.json; label() adds the translations from
      // src/i18n/ui/<locale>.json for each language that is on.
      // Every page but Credits sits in a group: the theme's phone menu leaves out a link that is
      // in none. Credits is in navLinks below, which that menu does show.
      sidebar: [
        {
          ...label('sidebar.setup'),
          items: [
            { ...label('sidebar.intro'), slug: 'introduction' },
            { ...label('sidebar.install'), slug: 'install' },
            { ...label('sidebar.claude-code'), slug: 'claude-code' },
            { ...label('sidebar.t3-code'), slug: 't3-code' },
            { ...label('sidebar.mcp'), slug: 'mcp' },
            { ...label('sidebar.codex'), slug: 'codex' },
            { ...label('sidebar.codex-image-guard'), slug: 'codex-image-guard' },
          ],
        },
        {
          ...label('sidebar.features'),
          items: [
            { ...label('sidebar.use'), slug: 'use' },
            { ...label('sidebar.redaction'), slug: 'redaction' },
            { ...label('sidebar.ledger'), slug: 'ledger' },
            { ...label('sidebar.video'), slug: 'video' },
            { ...label('sidebar.pdf'), slug: 'pdf' },
            { ...label('sidebar.docling'), slug: 'docling' },
          ],
        },
        { ...label('sidebar.credits'), slug: 'credits' },
      ],
      plugins: [
        lucode({
          navLinks: [
            { ...label('nav.intro'), link: '/introduction/' },
            { ...label('nav.install'), link: '/install/' },
            { ...label('nav.use'), link: '/use/' },
            { ...label('nav.credits'), link: '/credits/' },
          ],
          footerText: localized('footer'),
          // src/components/Footer.astro renders lucode's Footer itself, so the
          // theme's notice about a user Footer override does not apply.
          warnOverrides: false,
        }),
      ],
    }),
  ],
});
