// Run in a browser pane on web/changes.html. No real clipboard reads or writes.
const results=[]
const ok=(label,pass)=>results.push((pass?'ok   ':'FAIL ')+label)
const q=sel=>document.querySelector(sel)
const lines=()=>[...document.querySelectorAll('pre .line button')]
const typeNote=text=>{
 $('draft').value=text
 $('draft').dispatchEvent(new Event('input'))
}
const diff=`diff --git a/my file.js b/my file.js
--- a/my file.js\t
+++ b/my file.js\t
@@ -8,3 +10,2 @@
 context
-first
-second
\\ No newline at end of file
+<b>code</b>
@@ -52 +90,2 @@
 keep
+next
`
const dir='~/Projects/Example'
show(diff,[],dir,'',false)
ok('counts both sides of a diff across hunks',lines().map(b=>b.dataset.line).join()==='9,10,11,91')
ok('only changed lines take notes',!q('pre .context button')&&!q('pre .h button'))
lines()[2].click()
ok('literal code in the note editor',$('source').textContent==='+<b>code</b>'&&!q('b'))
typeNote('   ')
ok('skips blank drafts',$('copy').hidden)
typeNote('Keep this\nand that')
ok('note marker and count',q('pre .a.marked')&&$('toggle').textContent==='Notes (1)')
show(diff.replace('+next','+more'),[],dir,'',false)
ok('live changes preserve draft and marker',!$('editor').hidden&&$('draft').value==='Keep this\nand that'&&q('pre .a.marked'))
show(diff.replace('<b>code</b>','different'),[],dir,'',false)
ok('replacement line does not inherit a note',!q('pre .marked')&&$('source').textContent==='+<b>code</b>')
$('draft').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',metaKey:true}))
ok('command return finishes',$('editor').hidden)
lines()[1].click()
typeNote('Bring <img> back')
$('toggle').click()
ok('review both notes as plain text',$('editor').hidden&&document.querySelectorAll('.entry').length===2&&!q('img'))
q('.entry button').click()
ok('reopen original note after the code changed',$('draft').value==='Keep this\nand that')
typeNote('Keep this\nplease')
$('done').click()
const fresh=[{name:'新 file.md',stamp:'1'}]
show(diff,fresh,dir,'',false)
const freshRow=rows.get(fresh[0].name).d
freshRow.open=true
freshRow.ontoggle()
file(fresh[0].name,'first\n\nlast\n','')
ok('new file includes blank lines',lines().slice(-3).map(b=>b.dataset.line).join()==='1,2,3')
lines().at(-1).click()
typeNote('New file note')
let copied
await copyNotes(text=>{copied=text})
ok('copy groups references without file contents',copied===`Review notes for ~/Projects/Example (line numbers at review time)

"my file.js"
- Removed line 10 — Bring <img> back
- Added line 11 — Keep this
  please

"新 file.md"
- Added line 3 — New file note`&&$('message').textContent.startsWith('Copied'))
await copyNotes(()=>Promise.reject(new Error('blocked')))
ok('blocked clipboard leaves selected text to copy',!$('manual').hidden&&$('manual').value===copied&&$('manual').selectionEnd===copied.length)
show(diff,[],'~/Different','',false)
ok('switching projects hides old notes',!q('.marked')&&$('manual').hidden&&$('editor').hidden&&$('copy').hidden)
show('',[],dir,'',false)
$('toggle').click()
ok('notes remain after files disappear',document.querySelectorAll('.entry').length===3)
const recipients=[{name:'Codex',id:'5'},{name:'Codex',id:'6'}], delivered=[]
chats(recipients)
ok('review requires a chosen chat',$('send').disabled)
$('destination').value='6'
$('destination').onchange()
sendNotes(m=>delivered.push(m))
sendNotes(m=>delivered.push(m))
ok('one message with all notes and no source',delivered.length===1&&delivered[0].to==='6'&&delivered[0].text===copied)
sendResult('Chat closed')
ok('failed send keeps notes and clears target',summaryText()===copied&&$('send').disabled&&$('message').textContent==='Chat closed')
q('.remove').click()
ok('remove just one',document.querySelectorAll('.entry').length===2&&!summaryText().includes('Keep this'))
q('.remove').click()
q('.remove').click()
ok('remove last closes review',$('review').hidden&&$('copy').hidden)
show('diff --git a/a b/a\n--- /dev/null\n+++ b/a\n@@ -0,0 +1,801 @@\n'+'+x\n'.repeat(801),[],dir,'',false)
q('.more').click()
ok('correct line after Show more',lines().length===801&&lines().at(-1).dataset.line==='801')
file('a','late untracked response','')
ok('late new file response cannot replace tracked diff',lines().length===801)
return results.join('\n')
