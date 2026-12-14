const tr = document.documentElement.lang === 'tr'
const slider = document.querySelector('input[type=range]')
function compare() {
  slider.parentElement.style.setProperty('--position', slider.value + '%')
  slider.setAttribute('aria-valuetext', tr ? '%' + slider.value : slider.value + '%')
}
slider.hidden = false
slider.addEventListener('input', compare)
compare()

const command = document.querySelector('code')
const message = document.querySelector('[role=status]')
const copy = document.querySelector('button')
copy.hidden = false
copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(command.textContent)
    message.textContent = tr ? 'Komut kopyalandı.' : 'Command copied.'
  } catch {
    window.getSelection().selectAllChildren(command)
    message.textContent = tr ? 'Kopyalamak için ⌘C tuşlarına bas.' : 'Press ⌘C to copy.'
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
