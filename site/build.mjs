// Builds the website into site/dist from site/src and docs/CHANGELOG.md. No dependencies: node site/build.mjs
import { readFileSync as read, writeFileSync as write, mkdirSync, rmSync, cpSync } from 'node:fs'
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
    const bad = why => { throw new Error(`docs/CHANGELOG.md line ${i + 1}: ${why}`) }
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
  if (dates.some((d, i) => i && d > dates[i - 1])) throw new Error('docs/CHANGELOG.md: versions should be newest first')
  if (!dates.length) throw new Error('docs/CHANGELOG.md has no finished versions')
  return out
}

const day = d => new Date(d + 'T12:00:00Z').toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' })
const log = parse(read(join(here, '..', 'docs', 'CHANGELOG.md'), 'utf8'))
const done = log.filter(e => e.version), latest = done[0]

const groups = e => e.groups.filter(g => g.items.length)
  .map(g => `<h3 class="kind ${g.name.toLowerCase()}">${g.name}</h3><ul>${g.items.map(t => `<li>${esc(t)}</li>`).join('')}</ul>`).join('')
const entries = log.filter(e => e.version || e.groups.some(g => g.items.length)).map(e => {
  const id = e.version ? 'v' + e.version : 'next'
  return `<article id="${id}"><header><h2><a href="#${id}">${e.version ?? 'In progress'}</a></h2>${e.date ? `<time datetime="${e.date}">${day(e.date)}</time>` : '<p>Not in a version yet</p>'}</header>
<div>${e.intro.length ? `<p class="intro">${esc(e.intro.join(' '))}</p>` : ''}${groups(e)}</div></article>`
}).join('\n')

const vars = {
  duck: read(join(src, 'duck.svg'), 'utf8').trim(),
  talker: read(join(src, 'talker.svg'), 'utf8').trim(),
  download: site.download
    ? `<a class="button" href="${esc(site.download)}">Download for Mac</a>`
    : `<span class="button waiting">Download coming soon</span>`,
  terms: site.download
    ? `Free beta, version ${latest.version}. Needs ${esc(site.requires)}. <a href="#open">macOS will block it the first time</a>.`
    : `Still being tested, so there’s no public download yet. It will need ${esc(site.requires)}.`,
  install: site.download ? read(join(src, 'install.html'), 'utf8').trim() : '',
  source: site.source ? `<a href="${esc(site.source)}">Source code</a>` : '',
  sourceFact: site.source ? `<div><dt>Is it really free?</dt><dd>Yes. Underduck is open source under the MIT license, so anyone can read the code, change it or build it themselves. <a href="${esc(site.source)}">See the code</a>.</dd></div>` : '',
  status: site.download ? '' : '<p>These are test versions. There’s no public download yet.</p>',
  latestVersion: latest.version, latestDate: day(latest.date), latestIntro: esc(latest.intro.join(' ')),
  entries,
}
rmSync(dist, { recursive: true, force: true }); mkdirSync(dist, { recursive: true })
for (const f of ['index.html', 'updates.html']) {
  write(join(dist, f), read(join(src, f), 'utf8').replace(/\{\{(\w+)\}\}/g, (_, k) => vars[k] ?? (() => { throw new Error(`${f}: unknown {{${k}}}`) })()))
}
for (const f of ['style.css', 'demo.js', 'fonts']) cpSync(join(src, f), join(dist, f), { recursive: true })
cpSync(join(here, '..', 'assets', 'icon.svg'), join(dist, 'icon.svg'))
console.log(`Built site/dist: latest version ${latest.version}, ${log.length} changelog entries`)
