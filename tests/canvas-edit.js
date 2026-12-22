// Run on a fresh canvas.html in a disposable browser pane.
if (window.webkit?.messageHandlers?.desk || items.length) return 'FAIL  expected an empty test page'
const results = []
const ok = (name, pass) => results.push((pass ? 'ok    ' : 'FAIL  ') + name)
const key = (key, options = {}, target = S) => target.dispatchEvent(
  new KeyboardEvent('keydown', {key, bubbles:true, cancelable:true, ...options}))
function drag(x, y, endX=x, endY=y) {
  for (const [type,clientX,clientY] of [['down',x,y],['move',endX,endY],['up',endX,endY]])
    S.dispatchEvent(new PointerEvent('pointer'+type, {clientX,clientY,pointerId:1,button:0,bubbles:true}))
}
function select(id) {
  pick('Move')
  sel = id
  outline()
}
async function test(section, run) {
  try { await run() }
  catch (e) { ok(section + ' threw ' + e.message, false) }
}

await test('number and highlight', async () => {
  key('n')
  ok('N selects Number in the compact toolbar too', tool === 'Number' && $('toolList').value === tool)
  drag(80,90)
  drag(180,90)
  const [one,two] = items
  ok('clicks stamp numbered markers in order', one.type === 'marker' && one.number === 1 &&
     two.number === 2 && els.get(two.id).textContent.trim() === '2')
  ok('marker centered on the click', Math.abs((one.x+one.w/2)*v.k+v.x-80) < 1 &&
     Math.abs((one.y+one.h/2)*v.k+v.y-90) < 1)
  undo()
  ok('undo removes only the second marker', get(one.id) && !get(two.id))
  redo()
  key('h')
  key('n', {}, $('text'))
  ok('H selects Highlight and typing a draft keeps it selected', tool === 'Highlight' && $('toolList').value === tool)
  drag(200,140)
  ok('highlight click leaves no dot', items.length === 2)
  drag(200,140,60,140)
  const band = items.at(-1)
  ok('backward horizontal swipe highlights a band', band.type === 'highlight' &&
     Math.abs(band.w*v.k-140) < 1 && band.h > 1 && Math.abs(band.x*v.k+v.x-60) < 1)
  const paint = els.get(band.id).querySelector('rect')
  const opacity = Number(getComputedStyle(paint).opacity) * Number(getComputedStyle(paint).fillOpacity)
  ok('highlight stays translucent', opacity > 0 && opacity < 1)
  load(JSON.stringify(items))
  const saved = JSON.parse(read())
  ok('AI can read the restored markers and highlight', saved[1].number === 2 &&
     saved[2].type === 'highlight' && saved[2].box.every(Number.isFinite))
  await draw([{id:'a',type:'marker'}, {id:'b',type:'marker'}], 'AI')
  ok('same-batch AI numbering continues from the board', get('a').number === 3 && get('b').number === 4)
  select('a')
  key('d', {metaKey:true})
  ok('duplicated marker gets its own number', get(sel).number === 5 && get('a').number === 3)
  for (const shape of [{type:'marker',number:0}, {type:'highlight',w:0,h:34}]) {
    let failed = false
    try { await draw([{type:'rect',id:'partial'},shape], 'AI') } catch { failed = true }
    ok('invalid '+shape.type+' rejects the whole batch', failed && !get('partial'))
  }
})

await test('selection edits', async () => {
  load('[]')
  await draw([{type:'rect',id:'start',label:'Start',x:0,y:0}, {type:'rect',id:'end',x:400,y:0},
    {type:'arrow',id:'link',from:'start',to:'end'}], 'AI')
  select('start')
  const original = get('start')
  $('duplicate').click()
  const copy = get(sel)
  ok('duplicate selects a new, offset copy', copy.id !== original.id && copy.label === 'Start' &&
     copy.by === 'User' && (copy.x !== original.x || copy.y !== original.y) && get('start') === original)
  undo()
  ok('one undo removes the duplicate and preserves the original connection', !get(copy.id) &&
     get('start') === original && get('link').from === 'start')
  select('start')
  key('d', {metaKey:true})
  ok('Command-D duplicates the selection', items.length === 4 && sel !== 'start' && get(sel).label === 'Start')
  select('start')
  const initial = ends(get('link'))[0]
  key('ArrowRight')
  ok('arrow nudge updates the attached line', get('start').x === 1 && ends(get('link'))[0] > initial)
  key('ArrowDown', {shiftKey:true})
  ok('Shift-arrow nudges by ten', get('start').y === 10)
  undo()
  ok('one undo reverses only the last nudge', get('start').x === 1 && get('start').y === 0)
  const before = JSON.stringify(items)
  key('ArrowRight', {}, $('text'))
  key('d', {metaKey:true}, $('text'))
  ok('draft keyboard shortcuts leave the selection alone', JSON.stringify(items) === before)
  select('link')
  key('ArrowRight')
  key('d', {metaKey:true})
  ok('linked arrows cannot be detached or duplicated', JSON.stringify(items) === before)
})

await test('AI selection context', async () => {
  load(JSON.stringify([
    {id:'card',type:'rect',label:'Lake view',x:40,y:30,w:160,h:80},
    {id:'pin',type:'marker',number:7,x:110,y:50},
    {id:'wash',type:'highlight',x:50,y:60,w:130,h:14},
    {id:'page',type:'html',html:'<input value="PRIVATE">',label:'PRIVATE',x:280,y:30,w:150,h:90},
    {id:'covered',type:'rect',label:'PRIVATE',x:280,y:30,w:120,h:80},
    {id:'photo',type:'image',src:'data:image/svg+xml,'+encodeURIComponent(
       '<svg xmlns="http://www.w3.org/2000/svg" width="120" height="80"><title>PRIVATE</title><rect width="120" height="80"/></svg>'),
       x:280,y:30,w:120,h:80},
    {id:'point',type:'arrow',x1:120,y1:60,x2:330,y2:70}
  ]))
  select('pin')
  const mark = canvasContext()
  ok('selected number identifies the card below', mark.id === 'pin' && mark.type === 'marker' &&
     mark.number === 7 && mark.box.every(Number.isFinite) &&
     mark.targets.some(t => t.id === 'card' && t.label === 'Lake view'))
  ok('highlight describes what it covers', canvasContext('wash').targets.some(t => t.id === 'card'))
  const tip = canvasContext('point')
  ok('arrow context uses its tip', tip.targets.some(t => t.id === 'photo' || t.id === 'page') &&
     !tip.targets.some(t => t.id === 'card'))
  const summary = JSON.stringify([tip,canvasContext('page'),canvasContext('photo'),canvasContext('covered')])
  ok('context excludes HTML, image sources and hidden labels', !/PRIVATE|data:image|<input/.test(summary))
  const sent = []
  Object.defineProperty(window, 'webkit', {configurable:true, value:{messageHandlers:{
    desk:{postMessage:message => sent.push(message)}
  }}})
  chats([{id:'12',name:'Test'}])
  $('text').value = 'Review this'
  $('f').requestSubmit()
  const msg = sent.at(-1)
  ok('Send includes the selected marker and preserves the draft', msg.op === 'send' && msg.to === '12' &&
     msg.text.startsWith('Review this') && msg.text.includes(JSON.stringify(mark)) && !msg.text.includes('PRIVATE'))
  sendResult('Chat closed')
  ok('retry restores only the original words', $('text').value === 'Review this')
  select('page')
  const frameNode = els.get('page')
  key('ArrowLeft')
  ok('nudging a live page keeps its frame', get('page').x === 279 && els.get('page') === frameNode &&
     parseFloat(frameNode.style.left) === 279)
  key('Escape')
  ok('clearing selection drops its AI context', canvasContext() === null)
})
await test('text and label editing', async () => {
  load(JSON.stringify([
    {id:'note',type:'text',text:'Old note',by:'AI',x:37,y:62,size:22,color:'red'},
    {id:'lake',type:'ellipse',label:'First',x:100,y:100,w:120,h:50}
  ]))
  select('note')
  $('edit').click()
  $('source').value='New note'
  $('quick').requestSubmit()
  const note=get('note')
  ok('edit text keeps its owner, place and style', note.text==='New note' && note.by==='AI' &&
     note.x===37 && note.size===22 && note.color==='red' && note.edited==='User')
  undo()
  ok('undo restores the original note', get('note').text==='Old note')
  select('lake')
  $('edit').click()
  $('source').value='New label'
  $('quick').requestSubmit()
  ok('edit label keeps the original shape', get('lake').label==='New label' && get('lake').type==='ellipse')
  $('edit').click()
  $('source').value='Draft'
  merge({lake:JSON.stringify({...get('lake'),label:'Updated elsewhere'})},[],['note','lake'])
  $('quick').requestSubmit()
  ok('concurrent edits preserve the new label and the unsaved draft', $('compose').open &&
     get('lake').label==='Updated elsewhere' && $('source').value==='Draft')
  $('cancel').click()
})
return results.join('\n')
