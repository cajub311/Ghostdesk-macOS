// Runs on an empty, local test page with no connection to real chats.
if (window.webkit?.messageHandlers?.desk) return 'FAIL  never run on a live canvas'
const results=[]
const ok=(name,pass)=>results.push((pass?'ok    ':'FAIL  ')+name)
const posts=[]
Object.defineProperty(window,'webkit',{configurable:true,value:{messageHandlers:{desk:{postMessage:m=>posts.push(m)}}}})
function scrub(n){
  $('timeline').value=n
  $('timeline').dispatchEvent(new Event('input'))
}
const caption=s=>({id:'caption',type:'text',text:s,x:20,y:20,size:30})
await draw([caption('First draft'),{id:'panel',type:'html',html:'<i>PRIVATE</i>',x:40,y:160,w:100,h:40}],'AI')
ok('first drawing has no previous step', $('compare').hidden)
await draw([caption('Second draft')],'AI')
ok('Compare becomes available after a change', !$('compare').hidden)
const iframe=els.get('panel'), count=posts.length, selectedTool=tool
$('compare').click()
const review=$('review')
ok('rewind shows the earlier version', compare.active && review.textContent.includes('First draft') && !review.textContent.includes('Second draft'))
ok('historical pages never re-execute scripts', !review.querySelector('iframe,script') && !review.innerHTML.includes('PRIVATE'))
const bounds=review.querySelector('text').getBoundingClientRect()
for(const [action,clientX,clientY] of [['down',bounds.left-5,bounds.top-5],['up',bounds.right+5,bounds.bottom+5]])
  review.dispatchEvent(new PointerEvent('pointer'+action,{pointerId:7,clientX,clientY,button:0,bubbles:true}))
ok('a circle stays off the live board',review.querySelectorAll('ellipse').length===1 && items.length===2 && posts.length===count)
scrub(1)
ok('stepping forward hides the earlier circle', !review.querySelector('ellipse') && review.textContent.includes('Second draft'))
scrub(0)
ok('returning to a step restores the circle',!!review.querySelector('ellipse'))
await preparePicture()
ok('ordinary screenshots show live work without private circles',getComputedStyle(review).display==='none' && getComputedStyle($('stage')).display!=='none')
const pendingShare=preparePicture(true)
await new Promise(r=>setTimeout(r,100))
ok('a marked step waits for another screenshot',getComputedStyle(review).display==='none')
endPicture()
await pendingShare
ok('explicit sharing includes the circle and hides the controls',getComputedStyle(review).display!=='none' && getComputedStyle($('bar')).visibility==='hidden' && !!review.querySelector('ellipse'))
endPicture()
await frame(['caption'])
ok('a close-up always uses live objects',getComputedStyle(review).display==='none' && getComputedStyle($('stage')).display!=='none')
unframe()
ok('the marked step returns after a close-up',getComputedStyle(review).display!=='none' && !!review.querySelector('ellipse'))
$('ghost').click()
ok('overlay compares both versions',review.textContent.includes('First draft') && review.textContent.includes('Second draft'))
$('ghost').click()
merge({caption:JSON.stringify(caption('Third draft'))},[],['caption','panel'])
ok('a live update does not move the reviewed step',!review.textContent.includes('Third draft') && $('live').textContent.includes('•'))
chats([{id:'7',name:'Test'}])
$('text').value='Make it brighter'
$('f').requestSubmit()
const sent=posts.at(-1)
ok('Send includes the chosen step, circle and new-ID request',sent.op==='send'&&sent.to==='7'&&sent.text.includes('step 1 of 2')&&sent.text.includes('"caption"')&&sent.text.includes('new IDs')&&!sent.text.includes('PRIVATE'))
scrub(1)
ok('the view stays still while sending', review.textContent.includes('First draft')&&$('timeline').value==='0')
sendResult('Chat closed')
ok('send failure keeps the draft and mark', $('text').value==='Make it brighter' && !!review.querySelector('ellipse'))
$('backMark').click()
ok('local undo does not undo the live drawing', !review.querySelector('ellipse') && get('caption').text==='Third draft')
$('live').click()
ok('live returns to the newest version with the original iframe',!compare.active && get('caption').text==='Third draft' && els.get('panel')===iframe && tool===selectedTool)
for(let n=0;n<45;n++)merge({caption:JSON.stringify(caption('Step '+n))},[],['caption','panel'])
$('compare').click()
ok('history is bounded and opens one step back',Number($('timeline').max)===39 && review.textContent.includes('Step 43'))
$('live').click()
const left={type:'rect',id:'left',x:0,y:0,w:100,h:100}
const right={...left,id:'right',x:300}
load(JSON.stringify([left,right,{type:'arrow',id:'link',from:'left',to:'right'}]))
const originalLine=els.get('link').querySelector('path').getAttribute('d')
await draw([{...right,x:600}],'AI')
$('compare').click()
ok('arrows stay attached to their original targets',review.querySelector('path').getAttribute('d')===originalLine)
$('live').click()
wipe()
$('compare').click()
ok('an empty live board keeps quick draw out of the review', getComputedStyle($('start')).display==='none')
$('live').click()
load('[]')
ok('reloading drops the previous history', $('compare').hidden)

// Leave a blue step with a pink circle ready for check.sh to capture through WebKit.
await draw([{...left,fill:'#2288ee'}],'AI')
await draw([{...left,fill:'#23dd55'}],'AI')
$('compare').click()
const tile=review.querySelector('rect').getBoundingClientRect()
for(const [action,t] of [['down',0.2],['up',0.8]])review.dispatchEvent(new PointerEvent('pointer'+action,
  {pointerId:8,clientX:tile.left+t*tile.width,clientY:tile.top+t*tile.height,button:0,bubbles:true}))
await preparePicture(true)
window.verifyCanvasPicture=async png=>{
  const im=new Image(); im.src=png; await im.decode()
  const ctx=document.createElement("canvas").getContext("2d")
  ctx.drawImage(im,0,0,300,150)
  const rgb=ctx.getImageData(0,0,300,150).data
  let blue=0,green=0,pink=0
  for(let k=0;k<rgb.length;k+=4){
    const r=rgb[k],g=rgb[k+1],b=rgb[k+2]
    if(b>190&&r<90&&g>80)blue++
    if(g>185&&b<120&&r<110)green++
    if(r>200&&g<125&&b<155)pink++
  }
  endPicture()
  return blue>100&&pink>5&&!green?"marked previous step":JSON.stringify({blue,green,pink})
}
return results.join('\n')
