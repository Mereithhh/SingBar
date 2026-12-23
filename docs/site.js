const preview = document.querySelector('#preview')
const links = document.querySelectorAll('.switch a')
for (const link of links) {
  link.addEventListener('click', event => {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    event.preventDefault()
    for (const item of links) item.removeAttribute('aria-current')
    link.setAttribute('aria-current', 'true')
    preview.src = document.querySelector('#enlarge').href = link.href
    preview.alt = link.dataset.note
    document.querySelector('.legend').textContent = preview.alt + ' · 示例数据'
  })
}
const dialog = document.querySelector('#demo')
const movie = dialog.querySelector('video')
document.querySelector('#watch').addEventListener('click', event => {
  if (!dialog.showModal || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
  event.preventDefault()
  dialog.showModal()
  movie.play().catch(() => {}) // Native controls remain available.
})
dialog.addEventListener('close', () => movie.pause())
const setup = document.querySelector('#setup')
for (const panel of [dialog, setup]) {
  panel.querySelector('button').onclick = () => panel.close()
  panel.addEventListener('click', event => {
    if (event.target === panel) panel.close()
  })
}
// Preserve the native link even when scripts, popups or clipboard access are blocked.
for (const link of document.querySelectorAll('main a[href$="/SingBar-macOS.dmg"]')) {
  link.addEventListener('click', event => {
    if (!setup.showModal || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    setup.showModal()
    setup.scrollTop = 0
  })
}
const share = document.querySelector('#share')
if (navigator.clipboard?.writeText) {
  share.hidden = false
  share.onclick = async () => {
    try {
      await navigator.clipboard.writeText(document.querySelector('link[rel="canonical"]').href)
      share.textContent = '官网链接已复制'
    } catch {
      share.textContent = '请复制地址栏链接'
    }
  }
}
function openHelp() {
  if (location.hash === '#trust') document.querySelector('#trust').open = true
  if (location.hash === '#mac-app-store') document.querySelector('#mac-app-store').open = true
}
window.addEventListener('hashchange', openHelp)
for (const anchor of document.querySelectorAll('a[href="#trust"]')) anchor.onclick = () => {
  if (setup.open) setup.close()
  document.querySelector('#trust').open = true
}
openHelp()
