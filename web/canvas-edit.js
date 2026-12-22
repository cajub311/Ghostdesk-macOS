// Work on the current selection. A second canvas may have replaced or deleted it.
;(() => {
  const button = $('duplicate')
  const arrows = {ArrowUp:[0,-1], ArrowDown:[0,1], ArrowLeft:[-1,0], ArrowRight:[1,0]}
  function selected() {
    if (compare.active || compose.open || typing || cur || grab || pan || pointer !== null || space || pictures) return
    const item = sel && get(sel)
    if (item && !linked(item)) return item
  }
  function duplicate(item) {
    if (!item) return
    const id = uid(), offset = 24 / v.k
    if (get(id)) return say('Try Duplicate again')
    const copy = {...shifted(item, offset, offset), id, by:'User'}
    delete copy.edited
    if (copy.type === 'marker') delete copy.number
    let next
    try { next = clean(copy) } catch (error) { return say(error.message) }
    lastTouch = Date.now()
    change([[id, next]])
    sel = id
    outline()
  }
  button.title = 'Duplicate (⌘D). Move the selection with arrows, hold Shift for larger steps.'
  button.onclick = () => duplicate(selected())
  addEventListener('keydown', e => {
    if (e.defaultPrevented || e.isComposing || e.ctrlKey || e.altKey || e.target.isContentEditable ||
        e.target.closest?.('button,input,select,textarea,.tick')) return
    const item = selected()
    if (!item) return
    if (e.metaKey) {
      if (!e.shiftKey && e.key.toLowerCase() === 'd') {
        e.preventDefault()
        if (!e.repeat) duplicate(item)
      }
      return
    }
    if (!Object.hasOwn(arrows, e.key)) return
    e.preventDefault()
    const [dx, dy] = arrows[e.key], distance = e.shiftKey ? 10 : 1
    lastTouch = Date.now()
    change([[item.id, shifted(item, dx * distance, dy * distance)]])
  })
})()
