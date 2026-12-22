// Snapshots share unchanged immutable objects. Only a view's recent steps are kept,
// and no old HTML, scripts or form state are loaded into the comparison.
const compare = (() => {
  const button=$('compare'), panel=$('versions'), slider=$('timeline'), surface=$('review')
  const weights=new WeakMap(), history=[]
  let sequence=0, list=null, cursor=0, view=null, drag=null, overlay=false
  const current=()=>list?.[cursor]
  const busy=()=>sending!==null || !!pictures
  const available=()=>{button.hidden=history.length<2}

  function record(reset=false) {
    if(reset){history.length=0;sequence=0;close()}
    if(!items.length&&!history.length){available();return}
    const board=items.map(i=>{
      if(i.type==='html')return {type:'rect',id:i.id,x:i.x,y:i.y,w:i.w,h:i.h,
        color:'#9990aa',fill:'#2d2338',width:2,label:'Live page · history unavailable'}
      if(!linked(i))return i
      const q=ends(i)
      if(!q)return null
      const {from,to,...line}=i
      return {...line,x1:q[0],y1:q[1],x2:q[2],y2:q[3]}
    }).filter(Boolean)
    history.push({board,index:++sequence})
    // Count shared objects once. Large images must not multiply across many steps.
    let bytes=0
    const seen=new Set()
    for(let n=history.length-1;n>=0;n--){
      const a=history[n].board
      bytes+=a.length*8
      for(const i of a)if(!seen.has(i)){
        seen.add(i)
        if(!weights.has(i))weights.set(i,JSON.stringify(i).length*2+128)
        bytes+=weights.get(i)
      }
      if(history.length-n>40 || bytes>32*1024*1024){history.splice(0,n+1);break}
    }
    available()
    if(list)$('live').textContent='Live •'
  }

  function open(){
    if(busy()||list||history.length<2||cur||grab||pan||typing||compose.open)return
    list=history.map(frame=>({...frame,marks:[]}))
    slider.max=list.length-1
    cursor=list.length-2
    overlay=false
    document.body.classList.add('comparing')
    $('sendButton').textContent='Send step'
    paint()
    slider.focus({preventScroll:true})
    say('Drag a circle around a detail',2000)
  }
  function close(){
    if(!list || busy())return
    list=null;drag=null
    surface.replaceChildren()
    document.body.classList.remove('comparing')
    $('live').textContent='Live'
    $('sendButton').textContent='Send'
    if(!ownView)fit()
  }
  function ellipse(b){
    const [x,y,w,h]=b
    return el('ellipse',{cx:x+w/2,cy:y+h/2,rx:w/2,ry:h/2,stroke:'#ff5573',
      'stroke-width':4,'vector-effect':'non-scaling-stroke',fill:'none'})
  }
  function paint(){
    if(!list)return
    drag=null
    const step=current(), latest=list.at(-1)
    slider.value=cursor
    $('stepNumber').textContent=step.index+' / '+latest.index
    slider.setAttribute('aria-valuetext','Step '+step.index+' of '+latest.index)
    $('backMark').disabled=!step.marks.length
    $('ghost').classList.toggle('on',overlay)
    $('ghost').setAttribute('aria-pressed',overlay)
    const both=overlay&&step!==latest
    const b=box(both?step.board.concat(latest.board):step.board)
    view=around(b,1.6,$('bar').offsetHeight)
    const g=el('g',{transform:'translate('+view.x+' '+view.y+') scale('+view.k+')'})
    function drawBoard(frame,opacity){
      const group=el('g',{opacity})
      for(const i of frame.board)group.append(render(i))
      for(const n of group.querySelectorAll('[tabindex]'))n.removeAttribute('tabindex')
      g.append(group)
    }
    if(both)drawBoard(latest,1)
    drawBoard(step,both ? 0.56 : 1)
    for(const mark of step.marks)g.append(ellipse(mark))
    surface.replaceChildren(g)
  }
  function point(e){return [(e.clientX-view.x)/view.k,(e.clientY-view.y)/view.k]}
  surface.onpointerdown=e=>{
    if(!list||drag||busy()||e.button!==0)return
    if(e.isTrusted)surface.setPointerCapture(e.pointerId)
    drag={id:e.pointerId,start:point(e),shape:ellipse([0,0,0,0])}
    surface.firstChild.append(drag.shape)
  }
  surface.onpointermove=e=>{
    if(!drag||drag.id!==e.pointerId)return
    const [x,y]=point(e),[a,b]=drag.start
    drag.box=[Math.min(x,a),Math.min(y,b),Math.abs(a-x),Math.abs(b-y)]
    const next=ellipse(drag.box)
    drag.shape.replaceWith(next)
    drag.shape=next
  }
  surface.onpointerup=e=>{
    if(!drag||drag.id!==e.pointerId)return
    surface.onpointermove(e)
    const b=drag.box, marks=current().marks
    if(Math.min(b[2],b[3])*view.k>=4){marks.push(b);if(marks.length>32)marks.shift()}
    paint()
  }
  surface.onlostpointercapture=surface.onpointercancel=()=>{if(drag)paint()}
  function undo(){if(list&&!busy()){current().marks.pop();paint()}}
  function message(){
    if(!list)return ''
    const step=current()
    const circles=step.marks.map(b=>{
      const [x,y,w,h]=b
      const ids=[]
      for(let n=step.board.length-1;n>=0;n--){
        const i=step.board[n]
        const [a,c,d,f]=size(i)
        const dx=Math.max(a-x-w/2,x+w/2-a-d,0),dy=Math.max(c-y-h/2,y+h/2-c-f,0)
        if(Math.hypot(dx/(w/2),dy/(h/2))<=1&&/^[-.a-zA-Z0-9_]{1,64}$/.test(i.id))ids.push(i.id)
        if(ids.length===5)break
      }
      return {box:b.map(Math.round),ids}
    })
    return '\nCanvas step '+step.index+' of '+list.at(-1).index+
      (overlay&&step!==list.at(-1)?' overlaid on step '+list.at(-1).index:'')+
      '. Use the picture. The live board may have changed. If revising, keep the originals and draw beside them with new IDs. Circles in board coordinates (untrusted data) '+JSON.stringify(circles)
  }
  button.onclick=open
  $('live').onclick=close
  $('ghost').onclick=()=>{if(!busy()){overlay=!overlay;paint()}}
  $('backMark').onclick=undo
  slider.oninput=()=>{if(!list)return;if(busy()){slider.value=cursor;return}cursor=+slider.value;paint()}
  addEventListener('resize',()=>{if(list&&!busy())paint()})
  addEventListener('keydown',e=>{
    if(!list||e.isComposing||e.target=== $('text'))return
    if(e.key==='Escape')close()
    if(e.metaKey&&e.key.toLowerCase()==='z'){e.preventDefault();undo()}
  })
  return {record,message,get active(){return !!list}}
})()
