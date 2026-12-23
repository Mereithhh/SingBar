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
const dialog = document.querySelector('dialog')
const movie = dialog.querySelector('video')
document.querySelector('#watch').addEventListener('click', event => {
  if (!dialog.showModal || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
  event.preventDefault()
  dialog.showModal()
  movie.play().catch(() => {}) // Native controls remain available.
})
dialog.querySelector('button').onclick = () => dialog.close()
dialog.addEventListener('close', () => movie.pause())
dialog.addEventListener('click', event => {
  if (event.target === dialog) dialog.close()
})
function openHelp() {
  if (location.hash === '#trust') document.querySelector('#trust').open = true
}
window.addEventListener('hashchange', openHelp)
for (const anchor of document.querySelectorAll('a[href="#trust"]')) anchor.onclick = () => { document.querySelector('#trust').open = true }
openHelp()
