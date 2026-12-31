// Apply the preference before the stylesheet paints, including on repeat visits.
(() => {
  const system = matchMedia('(prefers-color-scheme: dark)')
  const key = 'underduck-appearance'
  const themeColor = document.querySelector('meta[name="theme-color"]')
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)')
  let choice = 'system'
  let picker
  let transition
  const root = document.documentElement
  const stillKey = 'underduck-still'
  let pause
  function setStill(still) {
    root.toggleAttribute('data-still', still)
    if (pause) pause.textContent = still ? 'Resume scenery' : 'Pause scenery'
  }
  try { setStill(localStorage.getItem(stillKey) === 'true') } catch {}

  function apply(value) {
    choice = ['light', 'dark'].includes(value) ? value : 'system'
    const dark = choice === 'system' ? system.matches : choice === 'dark'
    const next = dark ? 'dark' : 'light'
    const paint = () => {
      root.dataset.theme = next
      themeColor.content = dark ? '#101c39' : '#9cc3ff'
    }
    transition?.skipTransition()
    // Keep the first paint instant. Only fade between different visible themes.
    if (picker && root.dataset.theme !== next && !reducedMotion.matches &&
        !root.hasAttribute('data-still') && document.startViewTransition) {
      const current = document.startViewTransition(() => {
        if (transition === current) paint()
      })
      // A second selection can interrupt the snapshot before the fade starts.
      current.ready.catch(error => {
        if (error.name !== 'AbortError') console.warn(error)
      })
      transition = current
      current.finished.finally(() => { if (transition === current) transition = null })
    } else {
      transition = null
      paint()
    }
    if (picker) picker.querySelector(`[value="${choice}"]`).checked = true
  }

  function readPreference() {
    try { apply(localStorage.getItem(key)) }
    catch { apply('system') }
  }
  readPreference()
  system.addEventListener('change', () => apply(choice))
  window.addEventListener('storage', event => {
    if (event.key === key || event.key === null) readPreference()
    if (event.key === stillKey || event.key === null) setStill(event.newValue === 'true')
  })
  window.addEventListener('pageshow', event => {
    if (event.persisted) readPreference()
  })
  document.addEventListener('DOMContentLoaded', () => {
    pause = document.querySelector('.motion-control')
    setStill(root.hasAttribute('data-still'))
    pause.hidden = false
    pause.addEventListener('click', () => {
      const still = !root.hasAttribute('data-still')
      setStill(still)
      try { localStorage.setItem(stillKey, String(still)) } catch {}
    })
    picker = document.querySelector('.appearance')
    apply(choice)
    picker.hidden = false
    picker.addEventListener('change', event => {
      apply(event.target.value)
      try { localStorage.setItem(key, choice) }
      catch { /* Private browsing may restrict storage. Keep this page usable. */ }
    })
  })
})()
