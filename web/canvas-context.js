// A small, read-only hint for the picture being sent. Coordinates are board units.
function canvasContext(id = sel) {
  const mark = id != null && get(id)
  if (!mark) return null
  const safeID = s => typeof s === 'string' && /^[-\p{L}\p{N}_. #/]{1,96}$/u.test(s)
  const visible = b => b && b.every(Number.isFinite) &&
    (b[0]+b[2])*v.k+v.x >= 0 && (b[1]+b[3])*v.k+v.y >= 0 &&
    b[0]*v.k+v.x < innerWidth && b[1]*v.k+v.y < innerHeight
  const box = size(mark)
  if (!safeID(mark.id) || !visible(box)) return null
  const [x,y,w,h] = box
  const arrow = mark.type === 'arrow' || mark.type === 'line'
  const [px,py] = arrow ? ends(mark).slice(2) : [x+w/2,y+h/2]
  const solid = i => ['image','table','checklist','diagram'].includes(i.type) ||
    (i.fill && i.fill !== 'none' && i.fill !== 'transparent')
  const covers = [], hits = []
  function consider(i, b, key = i.id, type = i.type) {
    if (!safeID(key) || !visible(b)) return
    const [a,c,width,height] = b
    const dx = Math.max(0,a-px,px-a-width), dy = Math.max(0,c-py,py-c-height)
    const distance = Math.hypot(dx,dy)
    if (arrow ? distance > 30 : mark.type === 'ellipse'
      ? Math.hypot(dx/(w/2||1),dy/(h/2||1)) > 1 : dx > w/2 || dy > h/2) return
    hits.push({i, b, key, type, depth:covers.length, distance:arrow && mark.to === key ? -1 : distance})
    hits.sort((a,b) => a.distance-b.distance || a.b[2]*a.b[3]-b.b[2]*b.b[3])
    if (hits.length > 5) hits.pop()
  }
  let depth = 0
  const points = arrow || (['pen','ellipse','rect','marker','highlight'].includes(mark.type) && !solid(mark))
  for (let k=items.length-1; k>=0; k--) {
    const i = items[k]
    if (i === mark) { depth = covers.length; continue }
    if (linked(i)) continue
    const b = size(i)
    if (!visible(b)) continue
    if (points) {
      if (i.type === 'diagram') {
        for (const [node,r] of plan(i).box)
          consider(i,[i.x+r.x,i.y+r.y,r.w,r.h],i.id+'/'+node,'node')
        if (!hits.some(hit => hit.i === i)) consider(i,b)
      } else consider(i,b)
    }
    if (solid(i)) covers.push(b)
  }

  // Only rendered SVG text can supply a label. Never inspect a page, image or stored metadata.
  function describe({i, b, key, type, depth}) {
    const item = {id:key, type}
    if (type === 'marker') item.number = i.number
    if (type === 'image' || type === 'html' || type === 'diagram') return item
    let closest = Infinity, budget = 160
    for (const line of els.get(i.id)?.getElementsByTagName('text') || []) {
      if (!budget--) break
      const r = line.getBoundingClientRect()
      if (!r.width || !r.height || r.left < 0 || r.top < 0 || r.right > innerWidth || r.bottom > innerHeight) continue
      const a=(r.left-v.x)/v.k, c=(r.top-v.y)/v.k, right=(r.right-v.x)/v.k, bottom=(r.bottom-v.y)/v.k
      const midX=(a+right)/2, midY=(c+bottom)/2
      if (midX<b[0] || midX>b[0]+b[2] || midY<b[1] || midY>b[1]+b[3]) continue
      const d = Math.hypot(midX-px,midY-py)
      if (d >= closest || covers.some(([x,y,w,h],n) => n<depth && a<x+w && right>x && c<y+h && bottom>y)) continue
      const style = getComputedStyle(line)
      if (style.visibility !== 'visible' || style.opacity === '0' || style.fill === 'none' ||
          style.fillOpacity === '0' || /, 0\)$/.test(style.fill)) continue
      const text = line.textContent.slice(0,256).replace(/[\p{Cc}\p{Cf}]+/gu,'').replace(/\s+/g,' ').trim()
      if (!text || /[<>]|data\s*:/i.test(text)) continue
      item.label = [...text].slice(0,80).join('')
      closest = d
    }
    return item
  }
  return {...describe({i:mark,b:box,key:id,type:mark.type,depth}), box:box.map(Math.round), targets:hits.map(describe)}
}
