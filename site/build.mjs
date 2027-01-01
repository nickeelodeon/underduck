// Builds the website into site/dist from site/src and CHANGELOG.md. No dependencies: node site/build.mjs
import { readFileSync as read, writeFileSync as write, mkdirSync, rmSync, cpSync } from 'node:fs'
import { checkFeed, updateKey } from './appcast.mjs'
import { installArt } from './install-art.mjs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const here = dirname(fileURLToPath(import.meta.url)), src = join(here, 'src'), dist = join(here, 'dist')
// site.json: `download` is the public zip (null until released) and `source` the public repo.
const site = JSON.parse(read(process.env.SITE_JSON ?? join(here, 'site.json'), 'utf8'))
const esc = s => s.replace(/[&<>"']/g, c => ({ "'": '’', '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c])
const kinds = { Added: 'New', Changed: 'Changed', Fixed: 'Fixed' }

export function parse(text) {
  const out = []
  let entry, group
  text.split('\n').forEach((line, i) => {
    const bad = why => { throw new Error(`CHANGELOG.md line ${i + 1}: ${why}`) }
    if (line.startsWith('## ')) {
      const m = line.match(/^## (?:(Unreleased)|(\d+\.\d+\.\d+) - (\d{4}-\d\d-\d\d))$/) ?? bad('expected "## Unreleased" or "## 1.2.3 - 2026-01-31"')
      if (m[3] && Number.isNaN(Date.parse(m[3]))) bad('not a real date')
      if (m[2] && out.some(e => e.version === m[2])) bad(`version ${m[2]} appears twice`)
      out.push(entry = { version: m[2], date: m[3], intro: [], groups: [] }); group = null
    } else if (!entry || !line.trim()) return
    else if (line.startsWith('### ')) {
      const k = line.slice(4).trim()
      entry.groups.push(group = { name: kinds[k] ?? bad(`"${k}" should be Added, Changed or Fixed`), items: [] })
    } else if (line.startsWith('- ')) (group ?? bad('this point needs a heading such as "### Added"')).items.push(line.slice(2).trim())
    else if (/^\s+\S/.test(line) && group?.items.length) group.items[group.items.length - 1] += ' ' + line.trim()
    else if (!group) entry.intro.push(line.trim())
    else bad('expected a point starting with "- "')
  })
  const dates = out.filter(e => e.date).map(e => e.date)
  if (dates.some((d, i) => i && d > dates[i - 1])) throw new Error('CHANGELOG.md: versions should be newest first')
  if (!dates.length) throw new Error('CHANGELOG.md has no finished versions')
  return out
}

const day = d => new Date(d + 'T12:00:00Z').toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' })
const log = parse(read(join(here, '..', 'docs', 'CHANGELOG.md'), 'utf8'))
const done = log.filter(e => e.version), latest = done[0]

const groups = e => e.groups.filter(g => g.items.length)
  .map(g => `<h3 class="kind ${g.name.toLowerCase()}">${g.name}</h3><ul>${g.items.map(t => `<li>${esc(t)}</li>`).join('')}</ul>`).join('')
const visible = log.filter(e => e.version || e.groups.some(g => g.items.length))
const entries = visible.map(e => {
  const id = e.version ? 'v' + e.version : 'next'
  const date = e.date ? `<time datetime="${e.date}">${day(e.date)}</time>` : '<p>Not yet released</p>'
  const title = e.version ? 'v' + e.version : 'In progress'
  const badge = e === latest ? '<span class="release-badge">Latest</span>' : ''
  const notes = (e.intro.length ? `<p class="intro">${esc(e.intro.join(' '))}</p>` : '') + groups(e)
  const counts = e.groups.filter(g => g.items.length)
    .map(g => `<span class="kind ${g.name.toLowerCase()}">${g.items.length} ${g.name.toLowerCase()}</span>`).join('')
  return `<article id="${id}">
  <header><h2><a href="#${id}">${title}</a>${badge}</h2>${date}</header>
  <div class="notes">${e.version ? notes : `<details><summary><span>Upcoming changes</span>${counts}</summary>${notes}</details>`}</div>
</article>`
}).join('\n')

// The site can describe an unreleased app version, so only mention features from a finished version.
const released = text => done.some(e => e.groups.some(g => g.items.some(t => t.includes(text))))
const install = site.download ? read(join(src, 'install.html'), 'utf8').trim() : ''
const openSource = site.source ? read(join(src, 'open-source.html'), 'utf8').trim() : ''
const mixerControls = released('Pin an app to the top') || process.env.PREVIEW_MIXER === '1'
const precision = released('Click a percentage or Muted') || process.env.PREVIEW_041 === '1'
const vars = {
  precisionDemo: precision ? '<button type="button" id="showHidden" hidden>Show hidden apps</button>' : '',
  precisionPrivacy: precision ? ' Hidden apps and headphone protection choices are saved locally too.' : '',
  precisionHelp: precision ? `<details id="exact"><summary><span>How do I set an exact volume or reset every app?</span></summary>
  <p>Click a percentage or <b>Muted</b> to edit the saved volume, even during a call or Solo. Enter a whole number from 0 to 100. Return applies and unmutes. Escape cancels. Hold Shift before dragging to adjust in 1% steps.</p>
  <p>In Settings, choose <b>Reset All Volumes…</b> and check the output name. Confirming unmutes every app on that output and sets it to 100%, including closed and hidden apps. Other outputs and your Mac’s volume stay as they were.</p></details>
<details id="hidden"><summary><span>How do I hide an app or bring it back?</span></summary>
  <p>Right-click its row and choose <b>Hide App</b>. This keeps its level and pin across outputs. Active callers still appear. In <b>Settings → Hidden Apps</b>, click <b>Show</b> to bring an app back.</p></details>
<details id="headphones"><summary><span>What happens if my headphones disconnect?</span></summary>
  <p>In <b>Settings → Headphone Protection</b>, turn on the apps you want Underduck to mute when your Mac falls back to built-in speakers. This is off by default. The active caller is exempt. Click <b>Restore</b> in the mixer or switch back to headphones to hear the saved levels again.</p>
  <p>Detection depends on how macOS identifies each device. Some devices may not be recognized, and you may hear sound before muting takes effect.</p></details>` : '',
  controlPrivacy: mixerControls ? ' Pinned apps and the keyboard shortcut setting stay on this Mac. Solo is temporary.' : '',
  controlDemo: mixerControls ? '<div id="solo" class="oncall" hidden><span role="status"></span><button type="button">End Solo</button></div>' : '',
  controlHelp: mixerControls ? `<details id="controls"><summary><span>How do I pin, solo or reset an app?</span></summary>
  <p>Right-click an app and choose <b>Pin to Top</b> to keep it visible even after it quits. Choose <b>Unpin</b> to undo this. Double-click the slider to unmute and reset to 100% on this output.</p>
  <p>Choose <b>Solo</b> on a playing, audible app to silence other apps without changing their saved levels. Click <b>End Solo</b> to bring them back. Solo ends if the app stops playing, is muted or reaches zero, or a call is detected. Solo is unavailable during a call.</p>
  <p>In Settings, turn on <b>Toggle mixer with ⌥⌘U</b> to open or close Underduck from another app.</p>
</details>` : '',
  releases: site.source ? `<a href="${esc(site.source)}/releases">GitHub releases ↗</a>` : '',
  repository: site.source ? esc(site.source) : '',
  scenery: read(join(src, 'scenery.html'), 'utf8').trim(),
  waves: read(join(src, 'waves.html'), 'utf8').trim(),
  ...installArt,
  requires: esc(site.requires),
  getIt: site.download ? `<a href="${esc(site.download)}">Download Underduck</a>.` : 'Download Underduck once it’s available.',
  report: site.source ? ` If it was, <a href="${esc(site.source)}/issues">report it on GitHub</a> and say which app and headphones you were using.` : '',
  keyboard: released('Control the panel from the keyboard')
    ? 'Yes. With the panel open, press Tab to move between apps. The arrow keys change the level, Home and End jump to 0% and 100%, and Space or M mutes.'
    : 'Partly. With the panel open, press Tab to move between apps and use the left and right arrow keys to change the level.',
  scrolling: released('Scroll over an app')
    ? ' You can also scroll over an app to change its volume, or over the duck in the menu bar to change your Mac’s volume.' : '',
  callApps: released('Choose apps that stay at their normal volume')
    ? '<p>If just one app stays loud, open Settings and check <b>Apps that stay at normal volume</b>. Apps turned on there aren’t lowered.</p>' : '',
  callAppsSaved: released('Choose apps that stay at their normal volume') ? ', and which apps stay at their normal volume' : '',
  dot: released('Audio meters start hidden')
    ? '<details id="appearance"><summary><span>How do I see which apps are making sound?</span></summary>\n  <p>Apps that are playing are at the top, with a color. Quiet ones are below, in gray. For more detail, open <b>Settings → Appearance → Audio meters</b> and choose Activity dot, Colorful or Monochrome.</p>\n  <p>A filled dot means Underduck recently detected sound from that app. A hollow dot means it’s quiet. The dot in the mixer is separate from the macOS recording indicator.</p>'
    : '<details id="appearance"><summary><span>What’s the dot beside the volume percentage?</span></summary>\n  <p>A filled dot means Underduck recently detected sound from that app. A hollow dot means it’s quiet. The percentage shows the volume setting after any automatic lowering during a call.</p>\n  <p>Open <b>Settings → Appearance → Audio meters</b> to switch to Colorful or Monochrome meters, or choose Hidden to show just the percentage. The dot in the mixer is separate from the macOS recording indicator.</p>',
  quit: released('Quit is at the bottom of Settings') ? 'click <b>Quit Underduck</b> at the bottom of Settings' : 'click <b>Quit</b>',
  looks: released('Sliders take their color from')
    ? 'Sliders match each app’s icon, or you can pick a color in <b>Settings → Appearance</b>. You can also change the theme, contrast, slider style and size, or turn on live meters.'
    : 'Open <b>Settings → Appearance</b> to adjust contrast, colors, slider style and size, or replace the activity dot with a live meter.',
  lateNote: released('back in step with video in about a second')
    ? 'Underduck then catches up in about a second.' : 'Underduck then plays slightly fast until it catches up, which can take around 20 seconds.',
  duck: read(join(src, 'duck.svg'), 'utf8').trim(),
  talker: read(join(src, 'talker.svg'), 'utf8').trim(),
  download: site.download
    ? `<a class="button" href="${esc(site.download)}"><svg width="21" height="21" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="2.2"><path d="M12 3v12m-5-5 5 5 5-5M3 16v3q0 2 2 2h14q2 0 2-2v-3"/></svg>Download for Mac</a>`
    : `<span class="button waiting">Download coming soon</span>`,
  terms: site.download
    ? `Free beta, version ${latest.version}. Needs ${esc(site.requires)}. <a href="#open">macOS will block it the first time</a>.`
    : `Still being tested, so there’s no public download yet. It will need ${esc(site.requires)}.`,

  footer: `<footer>
  <div class="signature">
    <a class="brand" href="index.html"><img src="icon.svg" alt="" width="48" height="48">Underduck</a>
    <p>Per-app volume for Mac.</p>
  </div>
  <nav aria-label="Footer">
    <div><h2>Underduck</h2><a href="index.html#details">How it works</a><a href="updates.html">Updates</a><a href="privacy.html">Privacy</a>${site.source ? `<a href="${esc(site.source)}">GitHub ↗</a>` : ''}</div>
    <div><h2>Support</h2><a href="help.html#install">Installation</a><a href="help.html#problems">Troubleshooting</a><a href="help.html#questions">FAQs</a></div>
  </nav>
  <div class="fine-print"><p>Underduck isn’t affiliated with Apple. Mac and AirPods are trademarks of Apple Inc.</p><button class="motion-control" type="button" hidden>Pause scenery</button><a href="#top">Back to top ↑</a></div>
</footer>`,
  status: site.download ? '' : '<p>These are test versions. There’s no public download yet.</p>',
  latestVersion: latest.version, latestDate: day(latest.date), latestIntro: esc(latest.intro.join(' ')),
  upcoming: visible.some(e => !e.version) ? '<a href="#next">In progress</a>' : '',
  entries,
}
function header(page) {
  const link = (href, label, icon) => `<a href="${href}"${page === href ? ' aria-current="page"' : ''}>
    <svg aria-hidden="true" viewBox="0 0 24 24">${icon}</svg>${label}</a>`
  return `<header class="top">
  <a class="brand" href="index.html"><img src="icon.svg" alt="" width="52" height="52">Underduck</a>
  <nav aria-label="Main">
    ${link(page === 'index.html' ? '#details' : 'index.html#details', 'How it works',
      '<path d="M3 10v4m4.5-8v12M12 3v18m4.5-14v10M21 9v6"/>')}
    ${link('help.html', 'Help',
      '<circle cx="12" cy="12" r="9.5"/><path d="M9 9a3 3 0 1 1 4.5 2.6Q12 12.4 12 14m0 3h.01"/>')}
    ${link('updates.html', 'Updates',
      '<path d="M3 4v5h5M3.5 9a9 9 0 1 1 .3 7M12 7v5l3 2"/>')}
    ${link('privacy.html', 'Privacy',
      '<path d="M12 2 4 5v6c0 5 3 8 8 11 5-3 8-6 8-11V5Z"/><path d="m8.5 11.5 2.5 2.5 4.5-5"/>')}
    <div class="appearance" role="radiogroup" aria-label="Appearance" hidden>
      <label title="Light"><input type="radio" name="appearance" value="light" aria-label="Light">
        <svg aria-hidden="true" viewBox="0 0 24 24"><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5"/></svg>
      </label>
      <label title="Follow system"><input type="radio" name="appearance" value="system" aria-label="System">
        <svg aria-hidden="true" viewBox="0 0 24 24"><rect x="2" y="4" width="20" height="14" rx="3"/><path d="M12 18v3m-4 0h8"/></svg>
      </label>
      <label title="Dark"><input type="radio" name="appearance" value="dark" aria-label="Dark">
        <svg aria-hidden="true" viewBox="0 0 24 24"><path d="M20.5 14A9 9 0 0 1 10 3.5 9 9 0 1 0 20.5 14Z"/></svg>
      </label>
    </div>
  </nav>
</header>`
}

// Search and link previews. Titles and descriptions come from each page.
const address = f => site.url + (f === 'index.html' ? '/' : '/' + f.replace('.html', ''))
const share = (f, html) => {
  const title = html.match(/<title>(.*?)<\/title>/)[1], about = html.match(/name="description" content="(.*?)"/)[1]
  return `<script src="appearance.js"></script>
<link rel="canonical" href="${address(f)}">
<meta property="og:type" content="website"><meta property="og:site_name" content="Underduck"><meta property="og:url" content="${address(f)}">
<meta property="og:title" content="${title}"><meta property="og:description" content="${about}">
<meta property="og:image" content="${site.url}/share.png"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta property="og:image:alt" content="A duck floating on a pond, with the words: Turn down one app, not your whole Mac.">
<meta name="twitter:card" content="summary_large_image">`
}
rmSync(dist, { recursive: true, force: true }); mkdirSync(dist, { recursive: true })
const pages = ['index.html', 'help.html', 'updates.html', 'privacy.html']
for (const f of [...pages, '404.html']) {
  const template = read(join(src, f), 'utf8')
  let html = template.replace('{{install}}', install).replace('{{openSource}}', openSource)
    .replace('{{header}}', header(f))
    .replace('{{share}}', () => share(f, template))
    .replace(/\{\{(\w+)\}\}/g, (_, k) => vars[k] ?? (() => { throw new Error(`${f}: unknown {{${k}}}`) })())
  // The error page can be served at any depth. Keep fragment links local.
  if (f === '404.html') {
    html = html.replaceAll('src="icon.svg"', 'src="/icon.svg"')
      .replace(/href="(index|help|updates|privacy)\.html/g, (_, page) => 'href="/' + (page === 'index' ? '' : page))
  }
  write(join(dist, f), html)
}
write(join(dist, 'robots.txt'), `User-agent: *\nAllow: /\nSitemap: ${site.url}/sitemap.xml\n`)
write(join(dist, 'sitemap.xml'), `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${
  pages.map(f => `<url><loc>${address(f)}</loc></url>`).join('\n')}\n</urlset>\n`)
for (const f of ['style.css', 'demo.js', 'help.js', 'appearance.js', 'fonts', 'share.png']) cpSync(join(src, f), join(dist, f), { recursive: true })
const feed = read(join(here, 'appcast.xml'))
checkFeed(feed, updateKey, JSON.parse(read(join(here, 'site.json'), 'utf8')).download)
write(join(dist, 'appcast.xml'), feed)
cpSync(join(here, '..', 'assets', 'icon.svg'), join(dist, 'icon.svg'))
console.log(`Built site/dist: latest version ${latest.version}, ${log.length} changelog entries`)
