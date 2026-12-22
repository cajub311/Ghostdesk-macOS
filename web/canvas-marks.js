// Both marks use ordinary board bounds, IDs and undo. Numbers survive moves and reloads.
const canvasMarks = {
  next(pending) {
    const used = new Set()
    let last = 0
    function count(i) {
      if (i?.type !== 'marker') return
      used.add(i.number)
      last = Math.max(last, i.number)
    }
    for (const i of items) if (!pending?.has(i.id)) count(i)
    if (pending) for (const i of pending.values()) count(i)
    if (last < 999999) return last + 1
    let n = 1
    while (used.has(n)) n++
    return n
  },

  clean(i, pending) {
    const mark = {id:i.id, type:i.type, by:i.by, color:i.color, x:N(i.x), y:N(i.y)}
    if (i.edited) mark.edited = i.edited
    if (i.type === 'marker') {
      const number = i.number ?? this.next(pending)
      if (!Number.isInteger(number) || number < 1 || number > 999999)
        throw Error('marker needs a whole number from 1 to 999999, or omit number to count up')
      const h = Math.min(4096, Math.max(4, N(i.h, 36)))
      const w = h * Math.max(1, 0.38 + String(number).length * 0.32)
      return {...mark, number, w, h}
    }
    const w = N(i.w), h = N(i.h)
    if (!w || !h) throw Error('highlight needs a nonzero width (w) and height (h)')
    if (w < 0) mark.x += w
    if (h < 0) mark.y += h
    return {...mark, w:Math.abs(w), h:Math.abs(h)}
  },

  render(g, {type,x,y,w,h,color,number}) {
    if (type === 'highlight') {
      g.append(el('rect', {x,y,width:w,height:h,rx:Math.min(4,h/5),fill:color,'fill-opacity':0.33}))
      return
    }
    const p = h / 28
    g.append(el('rect', {x:x+p,y:y+p,width:w-2*p,height:h-2*p,rx:h/2,
      stroke:'#171222','stroke-width':2*p,fill:color}))
    g.append(el('text', {x:x+w/2,y:y+h*0.67,'text-anchor':'middle',fill:ink(color),
      style:'font:700 '+h*0.46+'px system-ui,sans-serif;font-variant-numeric:tabular-nums'},number))
  },

  stamp(x,y) {
    const i = this.clean({id:uid(),type:'marker',by:'User',color,h:36/v.k})
    i.x = x - i.w/2
    i.y = y - i.h/2
    change([[i.id,i]])
  },

  start(x,y) {
    return {id:uid(),type:'highlight',by:'User',color,from:[x,y],x,y,w:0,h:0}
  },

  drag(i,x,y) {
    const [a,b] = i.from
    i.x = Math.min(a,x)
    i.y = Math.min(b,y)
    i.w = Math.abs(x-a)
    i.h = Math.abs(y-b)
    // Swiping straight across a line of text should leave a readable band.
    if (i.w > i.h && i.w*v.k > 5 && i.h*v.k < 8) { i.h = 22/v.k; i.y = (y+b-i.h)/2 }
    else if (i.h > i.w && i.h*v.k > 5 && i.w*v.k < 8) { i.w = 22/v.k; i.x = (x+a-i.w)/2 }
  }
}
