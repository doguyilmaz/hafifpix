const root = document.documentElement
const language = document.querySelector('.language')
const slider = document.querySelector('input[type=range]')
const message = document.querySelector('[role=status]')
const translate = (en, tr) => root.lang === 'tr' ? tr : en

function compare() {
  slider.parentElement.style.setProperty('--position', slider.value + '%')
  slider.setAttribute('aria-valuetext', translate(slider.value + '%', '%' + slider.value))
}
slider.hidden = false
slider.addEventListener('input', () => {
  slider.parentElement.classList.add('interacted')
  compare()
})
compare()

function changeLanguage() {
  const lang = location.pathname === '/tr' ? 'tr' : 'en'
  if (lang === root.lang) return
  language.lang = language.hreflang = root.lang
  language.href = root.lang === 'tr' ? '/tr' : '/'
  root.lang = lang
  for (const node of document.querySelectorAll('[data-alt]')) {
    const attribute = node.dataset.swap
    const old = attribute ? node.getAttribute(attribute) : node.textContent
    if (attribute) node.setAttribute(attribute, node.dataset.alt)
    else node.textContent = node.dataset.alt
    node.dataset.alt = old
  }
  const canonical = document.querySelector('[rel=canonical]')
  canonical.href = document.querySelector('link[hreflang="' + lang + '"]').href
  document.querySelector('[property="og:url"]').content = canonical.href
  message.textContent = ''
  compare()
  if (!reduceMotion.matches) {
    document.querySelector('.intro').animate([{ opacity: .65 }, { opacity: 1 }], { duration: 180 })
  }
}
language.addEventListener('click', event => {
  if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
  event.preventDefault()
  history.pushState(null, '', language.pathname + location.search + location.hash)
  changeLanguage()
})
window.addEventListener('popstate', changeLanguage)

const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)')
const theme = document.querySelector('#theme')
const system = matchMedia('(prefers-color-scheme: dark)')
const screenshot = document.querySelector('picture source')
function applyTheme(choice) {
  const dark = choice ? choice === 'dark' : system.matches
  root.dataset.theme = dark ? 'dark' : 'light'
  theme.setAttribute('aria-pressed', String(dark))
  screenshot.media = dark ? 'all' : 'not all'
}
let choice
try { choice = localStorage.getItem('theme') } catch {}
applyTheme(choice)
theme.hidden = false
system.addEventListener('change', () => applyTheme(choice))
theme.addEventListener('click', () => {
  const dark = root.dataset.theme === 'light'
  choice = dark === system.matches ? null : dark ? 'dark' : 'light'
  if (document.startViewTransition && !reduceMotion.matches) {
    document.startViewTransition(() => applyTheme(choice))
  } else applyTheme(choice)
  try {
    if (choice) localStorage.setItem('theme', choice)
    else localStorage.removeItem('theme')
  } catch {}
})

const formats = document.querySelector('.formats')
const options = [...formats.querySelectorAll('button')]
const labels = document.querySelectorAll('.after, .savings')
const result = document.querySelector('#result')
let requested
formats.hidden = false
options.forEach((option, index) => option.addEventListener('click', async () => {
  requested = option
  document.querySelector('#sample-error').hidden = true
  if (option.getAttribute('aria-pressed') === 'true') return
  const image = new Image()
  image.src = option.dataset.src
  try {
    await image.decode()
  } catch {
    if (requested === option) document.querySelector('#sample-error').hidden = false
    return
  }
  if (requested !== option) return
  result.src = image.src
  for (const button of options) button.setAttribute('aria-pressed', String(button === option))
  for (const label of labels) {
    Array.from(label.children).forEach((child, i) => { child.hidden = i !== index })
  }
}))

const command = document.querySelector('code')
const copy = document.querySelector('.command button')
copy.hidden = false
copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(command.textContent)
    message.textContent = translate('Command copied.', 'Komut kopyalandı.')
  } catch {
    window.getSelection().selectAllChildren(command)
    message.textContent = translate('Press ⌘C to copy.', 'Kopyalamak için ⌘C tuşlarına bas.')
  }
})

async function updateDownload() {
  const repo = 'doguyilmaz/hafifpix'
  const response = await fetch('https://api.github.com/repos/' + repo + '/releases/latest', {
    credentials: 'omit', referrerPolicy: 'no-referrer', signal: AbortSignal.timeout(5000)
  })
  if (!response.ok) return
  const { tag_name: tag, assets } = await response.json()
  if (!/^v\d+\.\d+\.\d+$/.test(tag)) return
  const name = 'HafifPix-' + tag.slice(1) + '.dmg'
  if (!assets.some(asset => asset.name === name && asset.state === 'uploaded')) return
  const releases = 'https://github.com/' + repo + '/releases/'
  document.querySelectorAll('.download').forEach(link => {
    link.href = releases + 'download/' + tag + '/' + name
  })
  const notes = document.querySelector('#release')
  notes.href = releases + 'tag/' + tag
  notes.prepend(tag + ' · ')
}
updateDownload().catch(() => {
  // The static links open the latest release when the API is unavailable.
})
