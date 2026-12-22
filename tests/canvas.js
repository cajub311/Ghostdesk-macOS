// the user's hands on the canvas: pretend pen, mouse and keys. check.sh runs this in a browser pane on web/canvas.html.
const J=[];const ok=(n,c)=>J.push((c?'ok   ':'FAIL ')+n);
const st=document.getElementById('stage');const pe=(t,x,y,o={})=>st.dispatchEvent(new PointerEvent('pointer'+t,{clientX:x,clientY:y,pointerId:1,button:0,bubbles:true,...o}));
const drag=(...p)=>{pe('down',...p[0]);p.slice(1).forEach(q=>pe('move',...q));pe('up',...p.at(-1))};
const C=(x,y,r)=>Array.from({length:30},(_,k)=>[x+r*Math.cos(k/29*6.28),y+r*Math.sin(k/29*6.28)]);
const key=(k,o={})=>dispatchEvent(new KeyboardEvent('keydown',{key:k,code:k,...o}));
const sent=[];Object.defineProperty(window,'webkit',{configurable:true,value:{messageHandlers:{desk:{postMessage:m=>sent.push(m)}}}});
await draw([{type:'diagram',id:'flow',nodes:[{id:'a',label:'Start'},{id:'b',label:'Check it'},{id:'c',label:'Done'}],edges:[['a','b','go'],['b','c','yes'],['b','a','no']]}],'Claude');
const p=plan(get('flow')).box,scr=id=>{const b=p.get(id),f=get('flow');return[(f.x+b.x+b.w/2)*v.k+v.x,(f.y+b.y+b.h/2)*v.k+v.y]};
let [bx,by]=scr('b');pick('Pen');drag(...C(bx,by,70));
let r=JSON.parse(read());ok('pen circle around node: '+JSON.stringify(r[1].around),(r[1].around||[]).includes('flow/b'));
pick('Arrow');const[cx,cy]=scr('c');drag([cx+20,cy+160],[cx,cy+50],[cx,cy+36]);r=JSON.parse(read());ok('arrow to node: '+r[2].to,r[2].to=='flow/c');
pick('Box');drag([40,40],[60,60],[140,110]);ok('box',items.at(-1).type=='rect'&&Math.abs(items.at(-1).w*v.k-100)<2);
drag([300,30],[300,30]);ok('plain click with box draws nothing',items.length==4);
pick('Circle');drag([200,110],[160,40]);ok('circle dragged backwards',items.at(-1).type=='ellipse'&&items.at(-1).w>0);
pick('Text');pe('down',250,60);pe('up',250,60);let t=document.querySelector('.typing');t.value='<b>hi</b><img src=x onerror="window.pwn=1">';t.onkeydown({key:'Enter'});ok('text kept as text',items.at(-1).text.startsWith('<b>')&&!window.pwn&&!document.querySelector('#world b'));
let n=items.length;undo();ok('undo text',items.length==n-1);
key('Z',{metaKey:true,shiftKey:true});ok('redo with shift+cmd+z',items.length==n&&items.at(-1).type=='text');
key('z',{metaKey:true});ok('cmd+z after redo',items.length==n-1&&!$('redo').disabled);
// AI draws in the middle of a stroke
pick('Pen');pe('down',300,40);pe('move',320,60);const vv=JSON.stringify(v);await draw([{type:'text',id:'mid',text:'from AI',x:900,y:900}],'Claude');pe('move',340,40);pe('up',340,40);
ok('mid-stroke draw keeps both',get('mid')&&items.at(-1).type=='pen'&&items.at(-1).points.length==3);ok('view did not jump',JSON.stringify(v)==vv);
ok('a new stroke retires the old redo',$('redo').disabled);
undo();ok('undo took the stroke, not the AI text',get('mid')&&items.at(-1).id=='mid');
// AI changes then the user's undo of a move
const box1=items.find(i=>i.type=='rect');pick('Move');const s0=[box1.x*v.k+v.x,box1.y*v.k+v.y+20];drag(s0,[s0[0]+30,s0[1]+30],[s0[0]+50,s0[1]+50]);ok('move',Math.abs((get(box1.id).x-box1.x)*v.k-50)<1);ok('order kept',items.indexOf(get(box1.id))==3);
await draw([{type:'rect',id:box1.id,color:'#00ff00'}],'Claude');ok('AI update keeps maker + place',get(box1.id).by=='User'&&get(box1.id).edited=='Claude'&&items.indexOf(get(box1.id))==3);
undo();ok('undo 1 = AI change to their box',get(box1.id).color!='#00ff00');undo();ok('undo 2 = their move',get(box1.id).x==box1.x);
await draw([{type:'rect',id:box1.id,color:'#00ff00'}],'Claude');
// erase
pick('Erase');n=items.length;drag([s0[0],s0[1]-60],[s0[0],s0[1]]);ok('erase',items.length==n-1&&!get(box1.id));undo();ok('undo erase, same place',items.indexOf(get(box1.id))==3);
// moving a flow item, then AI updates it, then undo must not revert the AI
pick('Move');const f0=scr('a');drag(f0,[f0[0]+20,f0[1]+20]);await draw([{type:'text',id:'mid',text:'newer'}],'Claude');const moved=get('flow');ok('AI item moved by them',moved.edited=='User');await draw([{type:'diagram',id:'flow',nodes:['x'],edges:[]}],'Claude');n=get('flow');undo();ok('undo leaves newer AI work',get('flow')===n&&get('mid').text=='newer');
sel='mid';key('Backspace');ok('delete key',!get('mid'));undo();
let bad='';try{await draw([{type:'rect',id:'half'},{type:'blob'}],'AI')}catch(e){bad=e.message}ok('bad batch changes nothing: '+bad,!get('half')&&/Unknown type/.test(bad));
try{await draw([{type:'diagram',nodes:['a'],edges:[['a','zz']]}],'AI')}catch(e){bad=e.message}ok('lost edge: '+bad,/zz/.test(bad));
const duplicate={type:'diagram',id:'flow',nodes:[{id:1,label:'Start'},{id:'1',label:'Finish'}],edges:[]},original=get('flow');
try{await draw([{type:'rect',id:'half'},duplicate],'AI')}catch(e){bad=e.message}
ok('duplicate node ids keep the old diagram and reject the batch',/duplicate node id "1"/.test(bad)&&get('flow')===original&&!get('half'));
ok('older drawings with duplicate nodes still load',clean(duplicate,true).nodes.length==2);
try{await draw({type:'diagram',nodes:['a',{}]},'AI')}catch(e){bad=e.message}ok('missing node id identifies the node',/node 2/.test(bad));
try{await draw({type:'diagram',nodes:['a'],edges:[null]},'AI')}catch(e){bad=e.message}ok('incomplete edge identifies the edge',/edge 1/.test(bad));
ok('numeric ids, label shorthand and object edges still work',plan(clean({type:'diagram',nodes:[0,{label:'End'}],edges:[{from:0,to:'End'}]})).E.length==1);
try{await draw([{type:'image',src:'data:image/png;base64,AAAA'}],'AI')}catch(e){bad=e.message}ok('bad picture: '+bad,/could not be opened/.test(bad));
st.dispatchEvent(new WheelEvent('wheel',{deltaY:-50,ctrlKey:true,clientX:200,clientY:200,cancelable:true}));ok('zoom in',v.k>1&&ownView||v.k>0.5);
const k1=JSON.stringify(v);lastTouch=0;await draw([{type:'text',text:'far',x:5000,y:5000,id:'far'}],'Codex');ok('own view kept, told: '+$('msg').textContent,JSON.stringify(v)==k1&&/Codex drew/.test($('msg').textContent));
ok('offscreen flag',JSON.parse(read()).find(i=>i.id=='far').offscreen);fit();
$('colors').children[2].click();pick('Pen');drag([10,10],[20,30]);ok('color',items.at(-1).color=='#6fe09a');
n=items.map(i=>i.id).join();$('clear').click();ok('clear',!items.length&&!$('g').children.length);undo();ok('undo clear, same order',items.map(i=>i.id).join()==n);
$('redo').click();ok('redo clear',!items.length);undo();ok('undo after redo keeps stacking order',items.map(i=>i.id).join()==n);
pick('Pen');pe('down',10,20);pe('move',250,30,{pointerId:2});pe('up',260,30,{pointerId:2});pe('up',80,20);
const stroke=items.at(-1);ok('quick stroke uses its own release point only',stroke.points.length==2&&Math.abs(stroke.points[1][0]*v.k+v.x-80)<1);
undo();await draw({type:'text',id:'next',text:'nearby'},'AI');redo();ok('redo keeps unrelated AI work',get('next')&&get(stroke.id)===stroke);
undo();await draw({type:'text',id:stroke.id,text:'replaced'},'AI');redo();ok('redo skips a changed item',get(stroke.id)?.text=='replaced');
drag([50,30],[52,30]);drag([125,30],[130,30]);const beforeErase=items.map(i=>i.id).join();n=sent.length;pick('Erase');drag([50,30],[125,30]);
ok('one save per eraser sweep',sent.length==n+1&&sent.at(-1).del.length==2);undo();ok('one undo restores both strokes in order',items.map(i=>i.id).join()==beforeErase);
redo();ok('one redo erases both again',sent.at(-1).del.length==2);
ok('box label size stays usable',clean({type:'rect',size:'large'}).size==20&&clean({type:'ellipse',size:1e99}).size<=256);
ok('wrap keeps emoji together in narrow boxes',wrap('👋👋',20,1).join('|')=='👋|👋');
const poly={type:'pen',id:'filled',points:[[10,10],[100,10],[100,100],[10,100],[10,10]],fill:'#6fe09a'};
await draw(poly,'AI');ok('pen fill reaches the rendered path',els.get('filled').firstChild.getAttribute('fill')==poly.fill);
try{await draw([{type:'rect',id:'partial'},{...poly,fill:true}],'AI')}catch(e){bad=e.message}
ok('boolean fill explains the fix and leaves the board alone',/fill.*color.*#/.test(bad)&&!get('partial')&&get('filled').fill==poly.fill);
ok('old invalid fills still keep the outline',!clean({...poly,fill:true},true).fill);
await Promise.all(Array.from({length:6},(_,j)=>draw({type:'rect',id:'stack'+j,h:80,width:60},'AI'+j)));
const stack=items.filter(i=>i.id.startsWith('stack')).sort((a,b)=>a.y-b.y);
ok('parallel drawings clear each other including thick strokes',stack.length==6&&stack.every((s,j)=>!j||s.y>stack[j-1].y+140));
await draw([{type:'ellipse',id:'after'},{id:stack[5].id,h:500}],'AI');
ok('auto placement accounts for a resize in the same batch',get('after').y>stack[5].y+500);
await Promise.all(['row1','row2'].map(id=>draw({type:'rect',id,y:95},'AI')));
ok('parallel items with only y specified share a row',get('row1').y==95&&get('row2').y==95&&Math.abs(get('row1').x-get('row2').x)>180);
chats([{id:'7',name:'Claude <b>Red</b>'}]);$('text').value='look';$('f').requestSubmit();const m=sent.at(-1);ok('send',m.op=='send'&&m.to=='7'&&m.text=='look');
n=sent.length;$('f').requestSubmit();ok('no repeat send while waiting',sent.length==n);sendResult('Chat closed');ok('failed send keeps draft',$('text').value=='look'&&!$('text').disabled);
chats([{id:'8',name:'Codex Blue'},{id:'9',name:'Codex Blue'}]);$('f').requestSubmit();ok('closed recipient cannot redirect the draft',!$('to').value&&sent.length==n);
ok('same color chats have numbers',$('to').options[1].text.includes('#8')&&$('to').options[2].text.includes('#9'));
$('to').value='9';$('f').requestSubmit();sendResult('');ok('retry goes to chosen chat, then clears draft',sent.at(-1).to=='9'&&sent.at(-1).text=='look'&&!$('text').value);
// Arrows that name what they join, tables, wrapped text and the newest-drawing view
await draw([{type:'rect',id:'L',x:0,y:0},{type:'rect',id:'M',x:600,y:0},{type:'arrow',id:'lk',from:'L',to:'M'},{type:'diagram',id:'dg',x:0,y:400,nodes:['p','q'],edges:[['p','q']]},{type:'arrow',id:'ld',from:'dg/q',to:'M'}],'AI');
const e0=ends(get('lk'));ok('arrow stops at the edges of both boxes',e0[0]>180&&e0[0]<200&&e0[2]>580&&e0[2]<600);
await draw({type:'rect',id:'M',x:900,y:300},'AI');ok('arrow follows a moved box',ends(get('lk'))[2]>800&&els.get('lk').firstChild.getAttribute('d').includes(' '+ends(get('lk'))[3]));
ok('arrow to one box of a diagram',!!ends(get('ld')));
change([['M',null]]);ok('erasing a box takes its arrows',!get('lk')&&!get('ld')&&get('L'));undo();ok('undo brings back the box and its arrows',!!ends(get('lk'))&&!!ends(get('ld'))&&els.get('lk').childNodes.length>1);
await draw({type:'remove',id:'dg'},'AI');ok('removing a diagram takes arrows to its boxes',!get('ld')&&get('lk'));
pick('Move');{const q=ends(get('lk')),m=[(q[0]+q[2])/2*v.k+v.x,(q[1]+q[3])/2*v.k+v.y],was=get('lk');drag(m,[m[0]+30,m[1]+30]);ok('a joined arrow cannot be dragged off',get('lk')===was)}
try{await draw([{type:'text',id:'half',text:'x'},{type:'arrow',from:'L',to:'nowhere'}],'AI')}catch(e){bad=e.message}ok('arrow to nothing changes nothing: '+bad,/nowhere/.test(bad)&&!get('half'));
wipe();load(JSON.stringify([{type:'arrow',id:'k',from:'A',to:'B'},{type:'rect',id:'A',x:0,y:0},{type:'rect',id:'B',x:400,y:0},{type:'arrow',id:'orphan',from:'A',to:'gone'}]));
ok('saved arrows draw even before their boxes',els.get('k').childNodes.length>1);ok('an orphan arrow does no harm',!size(get('orphan'))&&box().every(Number.isFinite)&&!!JSON.parse(read()));
await draw([{type:'table',id:'tb',title:'T',rows:[['a','b'],['long '.repeat(60),7],['x']]},{type:'text',id:'wr',text:'word '.repeat(40),w:300}],'AI');
ok('table wraps long cells and allows short rows',size(get('tb'))[2]<500&&size(get('tb'))[3]>100);ok('text wraps to w',size(get('wr'))[2]<=300&&els.get('wr').childNodes.length>3);
try{await draw({type:'table',rows:['a']},'AI')}catch(e){bad=e.message}ok('bad table explains itself',/rows: \[\[/.test(bad));
wipe();lastTouch=0;await draw({type:'rect',id:'huge',x:0,y:0,w:6000,h:6000},'Old');await draw({type:'rect',id:'tiny',x:0,y:6100,w:200,h:100},'New');
const seen=id=>{const[x,y,w]=size(get(id));return x*v.k+v.x>=0&&y*v.k+v.y>=0&&w*v.k};
ok('newest drawing is shown at a readable size',seen('tiny')>150);$('fit').click();ok('Fit still shows everything',seen('huge')>100&&seen('tiny')<50);
zoom(100,100,1);const own=JSON.stringify(v);await draw({type:'rect',id:'t2',x:9000,y:0},'New');ok('their own view still wins',JSON.stringify(v)==own);
await frame(['tiny']);ok('a close-up leaves the real view alone',JSON.stringify(v)==own&&$('bar').style.visibility=='hidden');unframe();ok('and puts the board back',$('world').style.transform.includes(`scale(${v.k})`)&&!$('bar').style.visibility);
wipe();
// Quick draw and shared task lists
{
const submit=()=>document.getElementById('quick').requestSubmit()
const startPane=$('start'),quick=$('compose'),field=$('source')
ok('examples on blank board',getComputedStyle(startPane).display!=='none')
startPane.querySelector('button').click()
ok('checklist starter',quick.open&&field.value.includes('[x]'))
field.value='# Today\nOne\n[x] 二\n<img src=x>'
submit()
const id=items.at(-1)?.id,first=()=>get(id),tick=()=>els.get(id).querySelector('.tick')
ok('quick list is plain text',!quick.open&&first().tasks.length===3&&first().tasks[1].done&&!document.querySelector('#world img')&&getComputedStyle(startPane).display==='none')
const rect=tick().getBoundingClientRect()
ok('checkbox receives real pointer hits',document.elementFromPoint(rect.x+rect.width/2,rect.y+rect.height/2)?.closest('.tick')===tick())
tick().dispatchEvent(new MouseEvent('click',{bubbles:true}))
ok('click ticks a task and read sees it',first().tasks[0].done&&JSON.parse(read()).at(-1).tasks[0].done)
undo();ok('undo one tick',!first().tasks[0].done);redo()
ok('redo restores the tick',first().tasks[0].done)
tick().dispatchEvent(new KeyboardEvent('keydown',{key:' ',bubbles:true}))
ok('keyboard can uncheck',!first().tasks[0].done&&!space)
await draw({id,tasks:['Two',{text:'One',done:true}]},'Codex')
ok('refresh respects a manual uncheck after reorder',!first().tasks[1].done)
$('edit').click();field.value='This should never replace an update'
merge({[id]:JSON.stringify({...first(),title:'Newer'})},[],[id])
submit();ok('list changed in other window keeps its update',quick.open&&first().title==='Newer'&&$('feedback').textContent.includes('changed'))
$('cancel').click();$('edit').click();field.value='# Edit\nOne\nTwo';submit()
ok('edit in place',!quick.open&&first().title==='Edit'&&items.length===1)
undo();ok('undo list edit',first().title==='Newer')
const snapshot=JSON.stringify(items);load(snapshot)
ok('checked state reloads',first().tasks[1].marked&&!first().tasks[1].done)
key('q');ok('Q opens quick draw',quick.open)
field.value='Draft';field.dispatchEvent(new Event('input'))
await preparePicture();ok('board shot hides the draft',getComputedStyle(quick).opacity==='0')
const queuedFrame=frame([id])
await new Promise(resolve=>setTimeout(resolve,100))
ok('a close-up waits its turn without exposing the draft',getComputedStyle(quick).opacity==='0'&&!$('bar').style.visibility)
endPicture()
ok('draft stays hidden between shots',getComputedStyle(quick).opacity==='0')
await queuedFrame
ok('overlapping shot keeps draft hidden',getComputedStyle(quick).opacity==='0'&&$('bar').style.visibility==='hidden')
unframe();ok('draft restored',field.value==='Draft'&&quick.open&&getComputedStyle(quick).opacity==='1')
$('kind').value='flow';$('kind').onchange()
field.value='Start →';submit();ok('bad flow leaves board alone',quick.open&&items.length===1)
field.value='Start -> End\nEnd → Start';submit()
ok('flow makes ordinary shapes',items.at(-1).edges.length===2&&items.at(-1).type==='diagram')
undo();ok('one undo for the new drawing',items.length===1&&get(id))
start('table');field.value='Name\tChoice\nCats\tYes';submit()
ok('paste spreadsheet cells',items.at(-1).rows[1][1]==='Yes')
start('note');field.value='<script>window.unsafe=true</script>';submit()
ok('notes never run',items.at(-1).type==='text'&&!window.unsafe&&!document.querySelector('#world iframe'))
let rejected=0
for(const tasks of [[],[null],[{text:'a',done:'false'}],Array(101).fill('x')])try{await draw({type:'checklist',tasks},'AI')}catch{rejected++}
ok('invalid tasks rejected',rejected===4)
wipe()
}
// app-side board replay must equal the page
const app={};let ord=[];for(const m of sent)if(m.op=='save'){for(const d of m.del)delete app[d];Object.assign(app,m.set);ord=m.order}ok('saved = shown',JSON.stringify(ord.map(i=>JSON.parse(app[i])))==JSON.stringify(items));
merge({zz:JSON.stringify({type:'text',text:'other window',x:0,y:0,id:'zz'})},['far'],['zz',...items.map(i=>i.id)]);ok('merge',items[0].id=='zz'&&!get('far'));
return J.join('\n');
