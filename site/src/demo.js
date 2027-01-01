// The working panel at the top of the home page. All sound is made in the browser, and only after a click.
(() => {
  const $ = id => document.getElementById(id), pond = $('pond'), DUCK = 0.3
  const art = {
    music: '<path d="M7 15V4l9-2v11"/><circle cx="5" cy="15" r="2.200" fill="currentColor"/><circle cx="14" cy="13" r="2.200" fill="currentColor"/>',
    game: '<rect x="1.500" y="5" width="15" height="9" rx="4.500"/><path d="M5.500 8v3M4 9.500h3M12.500 9.500h.010"/>',
    call: '<rect x="1.500" y="4.500" width="10" height="9" rx="2.500"/><path d="M11.500 8l5-2.500v7l-5-2.500"/>',
  }
  const apps = [
    { id: 'music', name: 'Music', vol: 0.8, color: '#d8435b' }, { id: 'game', name: 'Game', vol: 0.6, color: '#7a4fc4' },
    { id: 'call', name: 'Video call', vol: 1, color: '#1f7d41' },
  ]
  let calling = false, restored = false, sound = null
  const showHidden = $('showHidden')
  if (showHidden) showHidden.onclick = () => { for (const app of apps) app.hidden = false; draw() }

  let editor
  function editVolume(a) {
    editor?.close()
    const form = document.createElement('form')
    form.className = 'exact-volume'
    form.innerHTML = '<span></span><input inputmode="numeric" required pattern="[0-9]+" size="3"> % <button type="button">Cancel</button><button>Set</button>'
    const input = form.querySelector('input')
    form.querySelector('span').textContent = a.name
    input.value = Math.round(a.vol * 100)
    input.setAttribute('aria-label', a.name + ' saved volume in percent')
    const close = () => { editor = null; form.remove(); draw(); a.row.querySelector('b').focus() }
    editor = { app: a, close }
    form.querySelector('button').onclick = close
    form.onkeydown = e => { if (e.key === 'Escape') close() }
    input.oninput = () => input.setCustomValidity(Number(input.value) > 100 ? 'Enter 0 to 100' : '')
    form.onsubmit = e => { e.preventDefault(); a.vol = Number(input.value) / 100; a.muted = false; close() }
    a.row.after(form)
    a.row.hidden = true
    input.select()
    input.focus()
  }

  const banner = $('solo')
  let solo = null
  if (banner) banner.querySelector('button').onclick = () => { solo = null; draw() }
  const heard = a => a.muted || (solo && solo !== a) ? 0 : a.vol * (calling && !restored && a.id !== 'call' ? DUCK : 1)

  for (const a of apps) {
    const r = a.row = document.createElement('div')
    r.className = 'row'
    r.style.setProperty('--app', a.color)
    r.innerHTML = `<span class="track"><span class="set"></span><span class="now"></span><span class="knob"></span></span><input type="range" min="0" max="100" aria-label="${a.name} volume"><p>${a.name}<b></b></p>
      <button type="button" style="background:${a.color}"><svg width="20" height="20" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.700" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${art[a.id]}</svg></button>`
    const input = r.querySelector('input'), hold = on => { r.classList.toggle('held', on); if (a.id === 'music') $('duck').classList.toggle('held', on) }
    input.addEventListener('input', () => { a.vol = input.value / 100; a.muted = false; draw() })
    input.addEventListener('pointerdown', () => hold(true))
    for (const e of ['pointerup', 'pointercancel', 'blur']) input.addEventListener(e, () => hold(false))
    r.querySelector('button').addEventListener('click', () => { a.muted = !a.muted; draw() })
    if (showHidden) {
      const label = r.querySelector('b')
      label.className = 'editable-volume'
      label.tabIndex = 0
      label.setAttribute('role', 'button')
      label.onclick = () => editVolume(a)
      label.onkeydown = e => {
        if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); editVolume(a) }
      }
      let fine
      input.addEventListener('pointerdown', e => {
        if (!e.shiftKey || e.button !== 0) return
        e.preventDefault()
        fine = { x: e.clientX, volume: a.vol }
        input.setPointerCapture(e.pointerId)
      })
      input.addEventListener('pointermove', e => {
        if (!fine) return
        const steps = Math.round((e.clientX - fine.x) / 6)
        if (steps || a.vol !== fine.volume) {
          a.vol = Math.min(100, Math.max(0, Math.round(fine.volume * 100) + steps)) / 100
          a.muted = false
          draw()
        }
      })
      input.addEventListener('lostpointercapture', () => { fine = null })
    }
    if (banner) {
      const reset = () => { a.vol = 1; a.muted = false; draw() }
      input.addEventListener('dblclick', reset)
      r.title = 'Right-click to pin, solo or reset'
      r.addEventListener('contextmenu', event => {
        event.preventDefault()
        editor?.close()
        const menu = document.createElement('div')
        menu.popover = 'auto'
        menu.className = 'mix-menu'
        function option(label, act, disabled = false) {
          const button = document.createElement('button')
          button.textContent = label
          button.disabled = disabled
          button.onclick = () => { menu.hidePopover(); act(); draw() }
          menu.append(button)
        }
        option(a.pinned ? 'Unpin' : 'Pin to Top', () => {
          a.pinned = !a.pinned
          r.classList.toggle('pinned', a.pinned)
          const rank = app => app.id === 'call' ? 0 : app.pinned ? 1 : 2
          for (const app of [...apps].sort((x, y) => rank(x) - rank(y))) $('rows').append(app.row)
        })
        option(solo === a ? 'End Solo' : 'Solo', () => { solo = solo === a ? null : a }, calling || a.muted || !a.vol)
        if (showHidden && a.id !== 'call') option('Hide App', () => { a.hidden = true })
        option('Reset to 100%', reset)
        menu.ontoggle = () => { if (!menu.matches(':popover-open')) menu.remove() }
        document.body.append(menu)
        menu.showPopover()
        menu.style.left = Math.min(event.clientX, innerWidth - menu.offsetWidth - 8) + 'px'
        menu.style.top = Math.min(event.clientY, innerHeight - menu.offsetHeight - 8) + 'px'
      })
    }
    $('rows').append(r)
  }

  const duck = $('duck'), swimmer = duck.parentElement
  function splash(dive) {
    swimmer.classList.remove('diving', 'splashing')
    // Restart the single splash even when the user taps in quick succession.
    void swimmer.offsetWidth
    swimmer.classList.add(dive ? 'diving' : 'splashing')
  }
  duck.addEventListener('click', () => splash(true))

  function draw() {
    if (banner) {
      if (calling || solo?.muted || solo?.vol === 0) solo = null
      banner.hidden = !solo
      banner.querySelector('span').textContent = solo ? 'Solo: ' + solo.name : ''
    }
    for (const a of apps) {
      const now = heard(a), low = a.muted || now < a.vol - 0.001, q = s => a.row.querySelector(s)
      a.row.hidden = a.hidden || editor?.app === a || (a.id === 'call' && !calling)
      a.row.classList.toggle('muted', !!a.muted)
      // The knob stays inside the track, so the color has to stop at its middle.
      const end = v => v <= 0 ? '0' : v >= 1 ? '100%' : `calc(7px + (100% - 14px) * ${v})`
      q('.now').style.width = end(now)
      q('.set').style.width = low ? end(a.vol) : '0'
      q('.knob').style.left = `calc((100% - 14px) * ${a.vol})`
      q('b').textContent = a.muted ? 'Muted' : Math.round(now * 100) + '%'
      if (showHidden) q('b').setAttribute('aria-label', 'Edit ' + a.name + ' volume, ' + q('b').textContent)
      q('input').value = Math.round(a.vol * 100)
      q('input').setAttribute('aria-valuetext', a.muted ? 'Muted' : Math.round(a.vol * 100) + '%' + (solo && solo !== a ? ', silent during solo' : low ? `, lowered to ${Math.round(now * 100)}% by the call` : ''))
      q('button').setAttribute('aria-label', (a.muted ? 'Unmute ' : 'Mute ') + a.name)
      if (sound) sound.level(a.id, a.id === 'call' && !calling ? 0 : now * now)
    }
    if (showHidden) showHidden.hidden = !apps.some(a => a.hidden)
    const music = heard(apps[0])
    const submerged = music <= 0.25
    if (duck.disabled !== submerged) splash(false)
    duck.disabled = submerged
    duck.style.setProperty('--vol', music)
    $('oncall').hidden = !calling
    $('callnote').textContent = restored ? 'Other apps are back up' : 'Other apps are quieter'
    $('restore').textContent = restored ? 'Lower' : 'Restore'
    $('call').textContent = calling ? 'Hang up' : 'Start a call'
    $('call').classList.toggle('on', calling)
    $('sound').textContent = sound ? 'Stop sound' : 'Play sound'
    pond.classList.toggle('playing', !!sound)
  }
  $('call').addEventListener('click', () => { editor?.close(); calling = !calling; restored = false; draw() })
  $('restore').addEventListener('click', () => { restored = !restored; draw() })
  $('sound').addEventListener('click', () => { if (sound) { sound.stop(); sound = null } else sound = makeSound(); draw() })
  document.addEventListener('visibilitychange', () => { if (document.hidden && sound) { sound.stop(); sound = null; draw() } })

  // A small looping tune, a few game blips, and a wordless voice for the call.
  function makeSound() {
    const Ctx = window.AudioContext || window.webkitAudioContext
    if (!Ctx) return null
    const ctx = new Ctx(), out = ctx.createGain(), gains = {}
    out.gain.value = 1.1; out.connect(ctx.destination)
    for (const a of apps) { gains[a.id] = ctx.createGain(); gains[a.id].gain.value = 0; gains[a.id].connect(out) }
    const note = (to, type, midi, at, len, vol) => {
      const o = ctx.createOscillator(), g = ctx.createGain()
      o.type = type; o.frequency.value = 440 * 2 ** ((midi - 69) / 12)
      g.gain.setValueAtTime(0, at); g.gain.linearRampToValueAtTime(vol, at + 0.012); g.gain.exponentialRampToValueAtTime(0.0001, at + len)
      o.connect(g).connect(gains[to]); o.start(at); o.stop(at + len + 0.02)
    }
    const syllable = (at, pitch) => {
      const o = ctx.createOscillator(), f = ctx.createBiquadFilter(), g = ctx.createGain(), len = 0.13 + Math.random() * 0.12
      o.type = 'sawtooth'; o.frequency.setValueAtTime(pitch * (0.95 + Math.random() * 0.2), at); o.frequency.linearRampToValueAtTime(pitch * 0.92, at + len)
      f.type = 'bandpass'; f.Q.value = 3; f.frequency.value = 450 + Math.random() * 900
      g.gain.setValueAtTime(0, at); g.gain.linearRampToValueAtTime(0.8, at + 0.03); g.gain.linearRampToValueAtTime(0, at + len)
      o.connect(f).connect(g).connect(gains.call); o.start(at); o.stop(at + len + 0.02)
    }
    const chords = [[57, 60, 64, 67], [53, 57, 60, 64], [48, 55, 60, 64], [55, 59, 62, 67]], step = 0.27
    let n = 0, next = ctx.currentTime + 0.08
    const tick = () => {
      while (next < ctx.currentTime + 0.35) {
        const c = chords[Math.floor(n / 8) % 4], k = n % 8
        if (k === 0) note('music', 'triangle', c[0] - 12, next, 1.9, 0.5)
        note('music', 'triangle', c[[0, 2, 1, 3, 2, 1, 3, 2][k]] + 12, next, 0.7, 0.26)
        if ([1, 2, 6].includes(k) && n % 16 > 7) note('game', 'square', 76 + [0, 5, 12][n % 3], next, 0.14, 0.12)
        if (n % 14 < 9 && Math.random() < 0.85) syllable(next, Math.floor(n / 14) % 2 ? 125 : 205)
        n++; next += step
      }
    }
    tick()
    const timer = setInterval(tick, 100)
    return {
      level: (id, v) => gains[id].gain.setTargetAtTime(v, ctx.currentTime, 0.07),
      stop() { clearInterval(timer); out.gain.setTargetAtTime(0, ctx.currentTime, 0.03); setTimeout(() => ctx.close(), 200) },
    }
  }

  // The picture of music dipping during a call. The ducks sit on the 80% and 24% levels.
  let bars = ''
  for (let i = 0; i < 90; i++) {
    const x = i * 16, low = i >= 30 && i < 60, wobble = 0.8 + 0.2 * Math.abs(Math.sin(i * 1.7) * Math.cos(i * 0.61)), h = 250 * wobble * (low ? 0.24 : 0.8)
    bars += `<rect x="${x + 3}" y="${(300 - h).toFixed(1)}" width="10" height="${(h + 6).toFixed(1)}" rx="5"${low ? ' class="low"' : ''}/>`
  }
  $('bars').innerHTML = bars

  // Two talking ducks: once when they come into view, and again on request.
  const delay = $('delay'), talk = () => { delay.classList.remove('talking'); void delay.offsetWidth; delay.classList.add('talking') }
  $('talk').addEventListener('click', talk)
  if ('IntersectionObserver' in window) {
    const seen = new IntersectionObserver(e => { if (e[0].isIntersecting) { talk(); seen.disconnect() } }, { threshold: 0.5 })
    seen.observe(delay.querySelector('.talker'))
  }

  // Levels saved for each output.
  const saved = [['Music', '#d8435b', 'music', 40, 90], ['Browser', '#2450ad', 'web', 55, 100], ['Game', '#7a4fc4', 'game', 25, 60]]
  art.web = '<circle cx="9" cy="9" r="7"/><path d="M2 9h14M9 2c5 4 5 10 0 14M9 2c-5 4-5 10 0 14"/>'
  $('remembered').innerHTML = saved.map(([name, color, icon]) => `<div class="row" style="--app:${color}"><span class="track"><span class="now"></span><span class="knob"></span></span><i style="background:${color}"><svg width="20" height="20" viewBox="0 0 18 18" fill="none" stroke="currentColor" stroke-width="1.700" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${art[icon]}</svg></i><p>${name}<b></b></p></div>`).join('')
  const outputs = [...document.querySelectorAll('[data-out]')]
  const choose = n => {
    outputs.forEach((b, i) => b.setAttribute('aria-pressed', i === n))
    ;[...$('remembered').children].forEach((r, i) => { const v = saved[i][3 + n] / 100; r.querySelector('.now').style.width = v >= 1 ? '100%' : `calc(7px + (100% - 14px) * ${v})`; r.querySelector('.knob').style.left = `calc((100% - 14px) * ${v})`; r.querySelector('b').textContent = saved[i][3 + n] + '%' })
  }
  outputs.forEach((b, i) => b.addEventListener('click', () => choose(i)))
  choose(0)
  draw()
})()
