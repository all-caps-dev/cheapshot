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
  integrations: [
    starlight({
      // The title is the product name and the description is a plain string in
      // Starlight 0.42 (it cannot be localized), so both stay English here.
      title: 'cheapshot',
      description: 'On-device OCR for coding agents: the words on your screen, not the pixels, with secrets redacted before anything leaves your Mac.',
      social: [{ icon: 'github', label: 'GitHub', href: 'https://github.com/all-caps-dev/cheapshot' }],
      // Plausible analytics, self-hosted at stats.ilano.fyi. No cookies.
      head: [
        { tag: 'script', attrs: { defer: true, src: 'https://stats.ilano.fyi/js/pa-Q8k7ajw1geZTJC-_LaKW6.js' } },
        { tag: 'script', content: 'window.plausible=window.plausible||function(){(plausible.q=plausible.q||[]).push(arguments)},plausible.init=plausible.init||function(i){plausible.o=i||{}};plausible.init();' },
      ],
      customCss: ['./src/styles/custom.css'],
      // Footer override: renders lucode's doc footer, then the site's footer
      // line, which the theme shows only on the home page.
      components: { Footer: './src/components/Footer.astro' },
      // English stays at the root (/use/). A language only gets
      // a folder (/es/use/) once i18n.mjs finds it complete; with
      // none complete this adds nothing and the site is monolingual English.
      ...starlightLocaleConfig(),
      // Labels live in src/i18n/ui/en.json; label() adds the translations from
      // src/i18n/ui/<locale>.json for each language that is on.
      sidebar: [
        { ...label('sidebar.intro'), slug: 'introduction' },
        { ...label('sidebar.install'), slug: 'install' },
        { ...label('sidebar.claude-code'), slug: 'claude-code' },
        { ...label('sidebar.t3-code'), slug: 't3-code' },
        { ...label('sidebar.mcp'), slug: 'mcp' },
        { ...label('sidebar.codex'), slug: 'codex' },
        { ...label('sidebar.codex-image-guard'), slug: 'codex-image-guard' },
        { ...label('sidebar.use'), slug: 'use' },
        { ...label('sidebar.redaction'), slug: 'redaction' },
        { ...label('sidebar.ledger'), slug: 'ledger' },
        { ...label('sidebar.video'), slug: 'video' },
        { ...label('sidebar.pdf'), slug: 'pdf' },
        { ...label('sidebar.docling'), slug: 'docling' },
        {
          ...label('sidebar.research'),
          items: [
            { ...label('sidebar.research.video-frames'), slug: 'research/video-frames' },
            { ...label('sidebar.research.structured-output'), slug: 'research/structured-output' },
            { ...label('sidebar.research.pdf-pipeline'), slug: 'research/pdf-pipeline' },
            { ...label('sidebar.research.no-llm'), slug: 'research/no-llm' },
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
