const search = document.querySelector('search')
const input = search.querySelector('input')
const clearButton = search.querySelector('button')
const shortcut = search.querySelector('kbd')
const statusLine = document.querySelector('.results-bar [role="status"]')
const showAll = document.querySelector('.results-bar button')
const guides = document.querySelectorAll('.guides section')
const answers = [...document.querySelectorAll('.guides details')]
const steps = document.querySelector('.steps')
const stepList = [...steps.querySelectorAll('li')]
stepList.forEach((step, i) => {
  step.dataset.step = i + 1
  step.tabIndex = -1
})
const aliases = {
  uninstall: 'delete remove', 'missing-app': 'missing app list', calls: 'ducking calls',
  'audio-access': 'permissions microphone', echo: 'echo double audio',
  privacy: 'privacy data', delay: 'latency lag', keyboard: 'shortcuts',
  'saved-levels': 'volume output devices', boost: 'equalizer',
}
const normalize = text => text.toLowerCase().replaceAll('’', "'")
let previouslyOpen

// Keep the original text and links intact when a query changes.
function highlight(item, words) {
  const walker = document.createTreeWalker(item, NodeFilter.SHOW_TEXT)
  const nodes = []
  while (walker.nextNode()) {
    if (!walker.currentNode.parentElement.closest('.install-art, button')) nodes.push(walker.currentNode)
  }
  for (const node of nodes) {
    const text = normalize(node.data)
    const parts = []
    let start = 0
    for (let i = 0; i < text.length; i++) {
      const word = words.find(w => text.startsWith(w, i))
      if (!word) continue
      const mark = document.createElement('mark')
      mark.textContent = node.data.slice(i, i + word.length)
      parts.push(node.data.slice(start, i), mark)
      start = i + word.length
      i = start - 1
    }
    if (parts.length) node.replaceWith(...parts, node.data.slice(start))
  }
}

function filterHelp() {
  const words = normalize(input.value).match(/\S+/g) || []
  words.sort((a, b) => b.length - a.length)
  const searching = words.length > 0
  clearButton.hidden = !input.value
  shortcut.hidden = !!input.value
  showAll.hidden = !searching
  if (searching && !previouslyOpen) previouslyOpen = new Set(answers.filter(a => a.open))
  document.querySelectorAll('.guides mark').forEach(mark => mark.replaceWith(mark.textContent))
  let count = 0
  for (const guide of guides) {
    const heading = guide.querySelector('h2')
    let matches = 0
    for (const item of guide.querySelectorAll('.steps li, details')) {
      const isAnswer = item.matches('details')
      const content = isAnswer ? item : item.firstElementChild
      content.normalize()
      const body = isAnswer
        ? item.querySelector('summary').textContent + ' ' + item.querySelector('p').textContent
        : content.textContent
      const text = normalize([heading.textContent, guide.id, body, item.id, aliases[item.id]].join(' '))
      item.hidden = !words.every(word => text.includes(word))
      if (isAnswer && previouslyOpen) item.open = searching ? !item.hidden : previouslyOpen.has(item)
      if (item.hidden) continue
      matches++
      if (searching) highlight(content, words)
    }
    guide.hidden = !matches
    heading.normalize()
    if (searching && matches) highlight(heading, words)
    count += matches
  }
  steps.hidden = stepList.every(step => step.hidden)
  steps.classList.toggle('filtered', searching)
  if (!searching) previouslyOpen = null
  statusLine.textContent = !searching ? '' : count
    ? `${count} ${count === 1 ? 'result' : 'results'}`
    : 'No matches. Try “audio”, “calls” or “install”.'
}

function clearSearch() {
  input.value = ''
  filterHelp()
}

function revealAnswer() {
  const answer = document.getElementById(location.hash.slice(1))
  if (!answer?.matches('.guides details')) return
  if (input.value) clearSearch()
  answer.open = true
  answer.querySelector('summary').focus({ preventScroll: true })
  answer.scrollIntoView({ block: 'start' })
}

for (const answer of answers) {
  const copy = document.createElement('button')
  copy.type = 'button'
  copy.className = 'copy-answer'
  copy.textContent = 'Copy link'
  copy.setAttribute('aria-live', 'polite')
  let timer
  copy.addEventListener('click', async () => {
    const url = new URL(location.href)
    url.search = ''
    url.hash = answer.id
    try {
      await navigator.clipboard.writeText(url.href)
      copy.textContent = 'Link copied'
      clearTimeout(timer)
      timer = setTimeout(() => { copy.textContent = 'Copy link' }, 2000)
    } catch {
      window.prompt('Copy this link to the answer', url.href)
    }
  })
  answer.append(copy)
}

if (!/Mac|iPhone|iPad/.test(navigator.platform)) shortcut.textContent = 'Ctrl K'
search.hidden = false
filterHelp()
revealAnswer()
window.addEventListener('hashchange', revealAnswer)
for (const button of [clearButton, showAll]) {
  button.addEventListener('click', () => {
    clearSearch()
    input.focus()
  })
}
document.addEventListener('keydown', event => {
  if ((event.metaKey || event.ctrlKey) && !event.shiftKey && !event.altKey && event.key.toLowerCase() === 'k') {
    event.preventDefault()
    input.focus()
    input.select()
  }
})
input.addEventListener('input', filterHelp)
input.addEventListener('keydown', event => {
  if (event.key === 'Escape') clearSearch()
  if (event.key === 'Enter' && !event.isComposing && input.value.trim()) {
    event.preventDefault()
    const first = document.querySelector('.steps li:not([hidden]), details:not([hidden]) summary')
    first?.focus({ preventScroll: true })
    first?.scrollIntoView({ block: 'center' })
  }
})
document.addEventListener('click', event => {
  const link = event.target.closest('.topics a, .quick-links a, .steps a[href^="#"], footer a[href^="help.html#"]')
  if (!link || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
  clearSearch()
  if (link.hash === location.hash) revealAnswer()
})
