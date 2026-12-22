// Injected on demand in Ghostdesk's isolated WebKit world. Keep one board per document.
;(() => {
  if (typeof globalThis.gdeskInk === 'function') return
  let board, nextID = 0, lastTool = 'circle'
  const tools = ['circle', 'pen', 'arrow', 'number', 'highlight']

  globalThis.gdeskInk = command => {
    board?.checkPage()
    if (command === 'state') return board?.mode || 'closed'
    if (command === 'hidden') return board?.hidden || Promise.resolve('closed')
    if (command === 'read' || command === 'marks') return board?.marks || []
    if (command === 'selection') return board?.selection() || null
    if (command === 'toggle') command = !board || board.mode === 'closed' ? lastTool : 'close'
    if (command === 'on') command = 'circle'
    if (command === 'off') command = 'browse'
    if (!board && tools.includes(command)) board = mount()
    return board ? board.choose(command) : 'Markup closed'
  }

  function mount() {
    const host = document.createElement('div')
    host.setAttribute('data-gdesk-ink', '')
    const root = host.attachShadow({mode:'closed'})
    const style = new CSSStyleSheet()
    style.replaceSync(`
      :host {all:initial!important;position:fixed!important;inset:0!important;z-index:2147483647!important;
        margin:0!important;border:0!important;padding:0!important;background:transparent!important;
        display:block!important;pointer-events:none!important;direction:ltr!important}
      :host::backdrop {background:transparent!important;pointer-events:none!important}
      svg {position:absolute;inset:0;width:100%;height:100%;cursor:crosshair;touch-action:none}
      svg * {pointer-events:none}
      nav {position:absolute;display:flex;flex-wrap:wrap;align-items:center;gap:3px;width:max-content;max-width:calc(100% - 16px);
        background:#142038;padding:4px;border-radius:11px;box-shadow:0 2px 9px #0006;pointer-events:auto;
        color:#d2dcef;-webkit-user-select:none;user-select:none}
      span {font:600 17px system-ui;cursor:grab;padding:0 3px;touch-action:none}
      span:active {cursor:grabbing}
      button {border:0;cursor:pointer;background:#293a59;color:#f7f9ff;border-radius:7px;
        padding:6px 8px;font:600 13px system-ui}
      button:hover {background:#3a4f75}
      button[aria-pressed=true] {background:#8ef6d6;color:#112536}
      button:disabled {opacity:.55;cursor:default}
      select {display:none;background:#8ef6d6;color:#112536;font:600 13px system-ui;border:0;border-radius:7px;height:28px}
      @media (max-width:640px), (max-height:320px) {
        button.tool {display:none}
        select {display:block}
        button {padding:5px}
      }
      @media (max-width:390px) {
        button.history {font-size:0}
        button.history::before {content:attr(data-symbol);font-size:16px}
      }
    `)
    root.adoptedStyleSheets = [style]
    const svg = tag => document.createElementNS('http://www.w3.org/2000/svg', tag)
    const ink = svg('svg'), layer = svg('g')
    ink.setAttribute('aria-hidden', 'true')
    ink.append(layer)
    const nav = document.createElement('nav'), grip = document.createElement('span')
    nav.setAttribute('aria-label', 'Draw on this page')
    grip.textContent = '⠿'
    grip.title = 'Move toolbar'
    nav.append(grip)
    root.append(ink, nav)
    const marks = [], tips = new WeakMap(), buttons = {}
    const past = [], future = []
    const menu = document.createElement('select')
    menu.setAttribute('aria-label', 'Drawing tool')
    menu.onchange = () => choose(menu.value)
    let page = location.href, draft, drag, events, left, top = 7
    const api = {mode:'closed', marks, choose, checkPage, selection}
    for (const key of ['browse', ...tools, 'undo', 'redo', 'clear', 'close']) {
      const button = buttons[key] = document.createElement('button')
      button.type = 'button'
      button.textContent = key === 'close' ? '×' : key[0].toUpperCase() + key.slice(1)
      if (tools.includes(key) || key === 'browse') {
        menu.add(new Option(button.textContent, key))
        if (key === 'browse') nav.append(menu)
        button.className = 'tool'
      }
      if (key === 'undo' || key === 'redo') {
        button.className = 'history'
        button.title = button.textContent
        button.dataset.symbol = key === 'undo' ? '↶' : '↷'
      }
      if (key === 'close') {
        button.title = 'Hide drawing tools and marks'
        button.setAttribute('aria-label', 'Hide markup')
      }
      button.onclick = () => choose(key)
      nav.append(button)
    }
    function position() {
      left = Math.max(0, Math.min(left ?? (innerWidth-nav.offsetWidth)/2, innerWidth-nav.offsetWidth))
      top = Math.max(0, Math.min(top, innerHeight-nav.offsetHeight))
      nav.style.left = left + 'px'
      nav.style.top = top + 'px'
    }
    grip.onpointerdown = e => {
      if (e.button !== 0 || drag || draft) return
      e.preventDefault()
      drag = {id:e.pointerId, dx:e.clientX-left, dy:e.clientY-top}
      if (e.isTrusted) grip.setPointerCapture(e.pointerId)
    }
    grip.onpointermove = e => {
      if (!drag || drag.id !== e.pointerId) return
      left = e.clientX - drag.dx
      top = e.clientY - drag.dy
      position()
    }
    grip.onpointerup = grip.onpointercancel = grip.onlostpointercapture = () => { drag = null }
    function refresh() {
      for (const key of ['browse', ...tools]) buttons[key].setAttribute('aria-pressed', key === api.mode)
      menu.value = api.mode
      buttons.undo.disabled = !past.length
      buttons.redo.disabled = !future.length
      buttons.clear.disabled = !marks.length
      ink.style.pointerEvents = api.mode === 'browse' ? 'none' : 'auto'
    }
    function remember(added, pairs) {
      past.push({added,pairs})
      if (past.length > 128) past.shift()
      future.length = 0
    }
    function replay(from, to) {
      const change = from.pop()
      if (!change) return
      for (const [m,node] of change.pairs) {
        if (change.added === (from === future)) {
          marks.push(m)
          layer.append(node)
        } else {
          marks.pop()
          node.remove()
        }
      }
      to.push(change)
    }
    function cancel() {
      draft?.shape.remove()
      draft = drag = null
    }
    function choose(command) {
      cancel()
      if (command === 'close' || (command === 'browse' && api.mode === 'closed')) {
        events?.abort()
        host.remove()
        api.mode = 'closed'
        return 'Markup hidden'
      }
      if (command === 'undo') {
        replay(past, future)
      } else if (command === 'redo') {
        replay(future, past)
      } else if (command === 'clear') {
        if (marks.length) remember(false, marks.map((m,i) => [m,layer.children[i]]))
        marks.length = 0
        layer.replaceChildren()
      } else if (command === 'browse' || tools.includes(command)) {
        api.mode = command
        if (command !== 'browse') lastTool = command
        if (!host.isConnected) show()
      } else return 'Unknown markup tool'
      refresh()
      return 'Markup ' + api.mode + ' (' + marks.length + (marks.length === 1 ? ' mark)' : ' marks)')
    }
    // Page scripts can change the route or replace the host without a document load.
    function checkPage() {
      if (!host.isConnected && api.mode !== 'closed') choose('close')
      if (page !== location.href) {
        page = location.href
        choose('clear')
        past.length = future.length = 0
        refresh()
      }
    }
    function sync() {
      checkPage()
      layer.setAttribute('transform', `translate(${-scrollX} ${-scrollY})`)
    }
    function viewport([x,y,w,h]) { return [x-scrollX, y-scrollY, w, h] }
    function lookup(mark) {
      // Let hit testing see the page underneath the drawing surface.
      const tip = tips.get(mark)
      ink.style.pointerEvents = nav.style.pointerEvents = 'none'
      try {
        return globalThis.gdeskTargets(viewport(mark.box), tip && [tip[0]-scrollX,tip[1]-scrollY])
      } catch { return [] }
      finally {
        ink.style.pointerEvents = api.mode === 'browse' ? 'none' : 'auto'
        nav.style.pointerEvents = ''
      }
    }
    function selection() {
      const mark = marks.at(-1)
      if (!mark || draft || drag || api.mode === 'closed') return null
      const r = nav.getBoundingClientRect()
      const before = mark.targets[0], now = lookup(mark)[0]
      const stale = ['label','tag','id','path'].some(key => before?.[key] !== now?.[key])
      return {...mark, stale, box:viewport(mark.box), viewport:[innerWidth,innerHeight], toolbar:[r.x,r.y,r.width,r.height]}
    }

    ink.onpointerdown = e => {
      sync()
      if (draft || drag || e.button !== 0 || api.mode === 'browse') return
      e.preventDefault()
      if (e.isTrusted) ink.setPointerCapture(e.pointerId)
      const shape = svg(({circle:'ellipse', number:'g', highlight:'rect'})[api.mode] || 'path')
      const x = e.clientX + scrollX, y = e.clientY + scrollY
      draft = {id:e.pointerId, shape, x, y, path:'M'+x+','+y}
      for (const [k,v] of Object.entries({stroke:'#ff3159',fill:'none','stroke-width':4,
          'stroke-linecap':'round','stroke-linejoin':'round'})) shape.setAttribute(k,v)
      if (api.mode === 'number') {
        const number = marks.filter(m => m.type === 'number').length + 1
        const dot = svg('circle'), label = svg('text')
        dot.setAttribute('r', Math.max(14, String(number).length * 5 + 4))
        dot.setAttribute('fill','#ce154c')
        dot.setAttribute('stroke','white')
        dot.setAttribute('stroke-width',2)
        label.setAttribute('style','text-anchor:middle;font:700 15px system-ui;fill:white;stroke:none')
        label.setAttribute('y',5)
        label.textContent = String(number)
        shape.append(dot,label)
        draft.number = number
        draw(e)
      } else if (api.mode === 'highlight') {
        shape.setAttribute('stroke','none')
        shape.setAttribute('fill','#ffd135')
        shape.setAttribute('fill-opacity','.45')
        shape.setAttribute('rx',3)
      }
      layer.append(shape)
    }
    function draw(e) {
      if (!draft || draft.id !== e.pointerId) return
      const {shape,x,y} = draft
      const a = e.clientX + scrollX, b = e.clientY + scrollY
      if (api.mode === 'number') {
        shape.setAttribute('transform', 'translate('+a+' '+b+')')
      } else if (api.mode === 'highlight') {
        const h = Math.max(18,Math.abs(b-y))
        shape.setAttribute('x',Math.min(x,a))
        shape.setAttribute('y',(y+b-h)/2)
        shape.setAttribute('width',Math.abs(a-x))
        shape.setAttribute('height',h)
      } else if (api.mode === 'circle') {
        shape.setAttribute('cx', (x+a)/2)
        shape.setAttribute('cy', (y+b)/2)
        shape.setAttribute('rx', Math.abs(a-x)/2)
        shape.setAttribute('ry', Math.abs(b-y)/2)
      } else if (api.mode === 'arrow') {
        const angle = Math.atan2(b-y, a-x)
        const leg = t => [a-15*Math.cos(angle+t), b-15*Math.sin(angle+t)]
        shape.setAttribute('d', `M${x},${y}L${a},${b}M${leg(.52)}L${a},${b}L${leg(-.52)}`)
      } else if (draft.path.length < 65536) {
        draft.path += 'L'+a+','+b
        shape.setAttribute('d', draft.path)
      }
    }
    ink.onpointermove = draw
    ink.onpointerup = e => {
      checkPage()
      if (!draft || draft.id !== e.pointerId) return
      draw(e)
      const {shape,x,y,number} = draft
      const b = shape.getBBox(), type = api.mode
      if (type === 'highlight' && b.width < 4) return cancel()
      if (b.width+b.height < 4 || (type === 'circle' && Math.min(b.width,b.height) < 2) ||
          (type === 'arrow' && Math.hypot(e.clientX+scrollX-x,e.clientY+scrollY-y) < 4)) return cancel()
      draft = null
      const box = [b.x,b.y,b.width,b.height].map(Math.round)
      const mark = {id:++nextID, type, box}
      if (type === 'number') {
        mark.number = number
        box[0] += Math.round(e.clientX+scrollX)
        box[1] += Math.round(e.clientY+scrollY)
      }
      if (type === 'arrow') tips.set(mark, [e.clientX+scrollX,e.clientY+scrollY])
      mark.targets = lookup(mark)
      marks.push(mark)
      remember(true, [[mark,shape]])
      refresh()
    }
    ink.onpointercancel = ink.onlostpointercapture = e => { if (draft?.id === e.pointerId) cancel() }
    for (const event of ['pointerdown','pointermove','pointerup','click','dblclick']) {
      root.addEventListener(event, e => e.stopPropagation())
    }
    // A high z-index still sits behind a site's video, popover or modal dialog.
    // Inside a modal, everything outside the dialog is inert, including page overlays.
    function place() {
      const modal = document.activeElement?.closest('dialog:modal') || [...document.querySelectorAll('dialog:modal')].at(-1)
      const parent = modal || document.documentElement
      if (host.parentElement !== parent) parent.append(host)
      if (host.showPopover) {
        host.popover = 'manual'
        if (!host.matches(':popover-open')) host.showPopover()
      }
    }
    // Hiding detaches every page listener and keeps the original drawings for reopening.
    function show() {
      place()
      events = new AbortController()
      const opts = {signal:events.signal}
      api.hidden = new Promise(resolve => events.signal.addEventListener('abort', () => resolve('closed'), {once:true}))
      addEventListener('blur', cancel, opts)
      addEventListener('fullscreenchange', () => {
        host.hidePopover?.()
        place()
        position()
      }, opts)
      document.addEventListener('focusin', place, {...opts, capture:true})
      document.addEventListener('close', place, {...opts, capture:true})
      addEventListener('keydown', e => {
        if (e.key === 'Escape' && api.mode !== 'browse') {
          e.preventDefault()
          choose('browse')
        }
      }, opts)
      addEventListener('resize', position, opts)
      addEventListener('scroll', sync, opts)
      addEventListener('popstate', checkPage, opts)
      addEventListener('hashchange', checkPage, opts)
      globalThis.navigation?.addEventListener?.('currententrychange', checkPage, opts)
      addEventListener('pagehide', () => choose('close'), opts)
      position()
      sync()
    }
    return api
  }
})();
