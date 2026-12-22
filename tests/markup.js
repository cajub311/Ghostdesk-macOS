// Runs after targets.js and markup.js on a disposable local page in WebKit.
const results = []
const ok = (name, pass) => results.push((pass ? 'ok    ' : 'FAIL  ') + name)
const ink = globalThis.gdeskInk, targets = globalThis.gdeskTargets
document.body.innerHTML = `
  <style>
    body { margin: 0; height: 200vh }
    main { position: absolute; left: 30px; top: 112px; width: 180px }
    main > * { display: block; width: 180px; height: 32px; margin: 0 0 18px;
               box-sizing: border-box; text-align: center; font: 16px/32px sans-serif }
  </style>
  <main>
    <a id="headline" href="?token=PRIVATE">New moon tonight<span hidden>PRIVATE</span></a>
    <button id="2:more">See more headlines</button>
    <input type="password" value="PRIVATE" aria-label="PRIVATE">
    <textarea>PRIVATE</textarea>
    <div contenteditable><b>PRIVATE</b></div>
  </main>`
const [link, more, ...fields] = document.querySelector('main').children
function box(el) {
  const { x, y, width, height } = el.getBoundingClientRect()
  return [x, y, width, height]
}
const [x, y, w, h] = box(link)
const center = [x + w/2, y + h/2]
const both = [x, y, w, box(more)[1] + h - y]
const headline = targets(box(link))[0]
ok('headline text, tag, ID and usable selector', headline?.label === 'New moon tonight' &&
   headline.tag === 'a' && headline.id === 'headline' && document.querySelector(headline.path) === link)
ok('hidden text and link query stay private', !JSON.stringify(headline || {}).includes('PRIVATE'))
const pair = targets(both)
ok('one circle can include two stories', pair.some(t => t.label === 'New moon tonight') &&
   pair.some(t => t.label === more.textContent) && pair.length <= 3)
const tip = [center[0], box(more)[1] + h/2]
const button = targets(both, tip)[0]
ok('arrow picks the tip and resolves an unusual ID', button?.label === more.textContent &&
   document.querySelector(button.path) === more)
ok('password, textarea and editable text stay private',
   fields.every(el => !JSON.stringify(targets(box(el))).includes('PRIVATE')))
ok('bad coordinates give no target', !targets([x, NaN, w, h]).length)

// Capture the closed shadow root only in this fixture. Production needs no test hooks.
let tools
const attach = Element.prototype.attachShadow
Element.prototype.attachShadow = function(options) {
  tools = attach.call(this, options)
  return tools
}
function press(text) {
  const b = [...tools.querySelectorAll('button')].find(b => b.textContent.trim() === text)
  if (!b) throw new Error('Missing markup button ' + text)
  b.click()
}
function drag(...points) {
  const surface = tools.querySelector('svg')
  const send = (kind, [clientX, clientY]) => surface.dispatchEvent(new PointerEvent('pointer' + kind,
    { clientX, clientY, pointerId: 1, pointerType: 'mouse', isPrimary: true, button: 0,
      buttons: kind === 'up' ? 0 : 1, bubbles: true, cancelable: true, composed: true }))
  send('down', points[0])
  points.slice(1).forEach(p => send('move', p))
  send('up', points.at(-1))
}
try {
  ok('reading alone opens no tools', !ink('read').length && !document.querySelector('[data-gdesk-ink]'))
  ink('on')
  ok('drawing starts in Circle', ink('state') === 'circle' && tools.host.shadowRoot === null)
  ok('drawing surface receives page hits', document.elementFromPoint(...center) === tools.host)
  drag(center, center)
  ok('single click leaves no stray mark', !ink('read').length)
  drag([x + w, y + h], [x, y])
  const circle = ink('read')[0]
  ok('backwards circle finds the link beneath the ink', circle?.type === 'circle' &&
     circle.targets[0]?.id === 'headline' && circle.box[2] > 0 && circle.box[3] > 0)
  press('Pen')
  drag([x, y], center, [x + w, y])
  ok('pen adds a separate stroke', ink('read').map(m => m.type).join() === 'circle,pen')
  press('Arrow')
  drag(center, tip)
  const chosen = ink('selection')
  ok('latest arrow selects the button under its tip', chosen?.type === 'arrow' &&
     chosen.targets[0]?.label === more.textContent)
  ok('crop uses the current viewport', chosen?.viewport[0] === innerWidth &&
     chosen.viewport[1] === innerHeight && chosen.box[2] > 0 && chosen.box[3] > 0 &&
     chosen.toolbar[2] > 0 && chosen.toolbar[3] > 0)
  scrollTo(0, 24)
  ok('crop follows a scroll while the saved mark stays put', scrollY > 0 &&
     ink('selection').box[1] === chosen.box[1] - scrollY && ink('read').at(-1).box[1] === chosen.box[1])
  scrollTo(0, 0)
  press('Undo')
  ok('undo removes only the latest mark', ink('read').length === 2 && ink('selection')?.type === 'pen')
  press('Browse')
  ok('Browse lets clicks through and keeps marks', ink('state') === 'browse' &&
     document.elementFromPoint(...center) === link && ink('read').length === 2)
  press('Arrow')
  dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', cancelable: true }))
  ok('Escape returns to Browse without deleting marks', ink('state') === 'browse' && ink('read').length === 2)
  const saved = JSON.stringify(ink('read')), latest = ink('selection')?.id
  for (const action of ['×', 'close', 'toggle']) {
    if (action === '×') press(action)
    else ink(action)
    ok(action + ' hides markup and releases the page', ink('state') === 'closed' &&
       document.elementFromPoint(...center) === link && !tools.querySelector('nav').getClientRects().length)
    ok(action + ' keeps the marks but disables Send', JSON.stringify(ink('read')) === saved &&
       ink('selection') === null)
    ink('toggle')
    ok('shortcut after ' + action + ' restores the tool, marks and Send', ink('state') === 'arrow' &&
       document.querySelectorAll('[data-gdesk-ink]').length === 1 && tools.querySelector('nav').offsetWidth > 0 &&
       JSON.stringify(ink('read')) === saved && latest != null && ink('selection')?.id === latest)
  }
  drag(center, tip)
  ok('reopened toolbar can draw', ink('selection')?.type === 'arrow')
  press('Clear')
  ok('clear removes marks and the crop selection', !ink('read').length && !ink('selection'))
  press('Number')
  drag(center, center)
  drag(tip, tip)
  ok('numbered pins count up and match the headline under each click',
     ink('read')[0].targets[0]?.id === 'headline' && ink('selection')?.number === 2 &&
     ink('selection').targets[0]?.label === more.textContent)
  press('Highlight')
  drag([x, center[1]], [x+w, center[1]])
  ok('a horizontal swipe highlights a line of text', ink('selection')?.type === 'highlight' &&
     ink('selection').targets[0]?.id === 'headline' && ink('selection').box[3] >= 16)
  press('Clear')
  press('Undo')
  ok('undo restores all cleared marks in order', ink('read').map(m=>m.type).join() === 'number,number,highlight' &&
    ink('selection')?.targets[0]?.id === 'headline')
  press('Redo')
  ok('redo applies clear again', ink('read').length === 0)
  const menu = tools.querySelector('select')
  menu.value = 'arrow'
  menu.dispatchEvent(new Event('change'))
  ok('the compact picker changes drawing tools', ink('state') === 'arrow')
  ink('close')
  const dialog = document.createElement('dialog')
  dialog.innerHTML = '<button id="offer" style="width:160px;height:50px">View offer</button>'
  document.body.append(dialog)
  dialog.showModal()
  ink('on')
  const [left, top, width, height] = box(dialog.firstChild)
  ok('the drawing surface stays above a modal dialog',
     document.elementFromPoint(left + width/2, top + height/2) === tools.host)
  drag([left,top], [left + width,top + height])
  ok('a circle can select a button in the dialog', ink('selection')?.targets[0]?.id === 'offer')
  ink('close')
  ok('hiding ink leaves the site dialog open and usable', dialog.open &&
     document.elementFromPoint(left + width/2, top + height/2) === dialog.firstChild)
  dialog.close()
  dialog.remove()
  if (typeof HTMLElement.prototype.showPopover === 'function') {
    const player = document.createElement('div')
    player.popover = 'manual'
    player.style.cssText = 'position:fixed;inset:0;width:100%;height:100%'
    document.body.append(player)
    player.showPopover()
    ink('toggle')
    ok('drawing works above a video or menu in the top layer', document.elementFromPoint(...center) === tools.host)
    ink('close')
    ok('closing tools leaves the site popover intact', player.matches(':popover-open'))
    player.remove()
  }
} catch (error) {
  ok('markup test error ' + error.message, false)
} finally {
  Element.prototype.attachShadow = attach
  ink('close')
}
return results.join('\n')
