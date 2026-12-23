#!/bin/zsh
# Builds, then tests hidden copies with their own folders. Never touches open chats. The parts that don't need each other
# run at the same time, each on its own copy. One part alone: ./check.sh panes
# How much processor time busy chats take: tests/chaos.py busy
cd ${0:A:h}
# One check at a time on this Mac. Several at once slow each other down and fail for no reason.
[[ -n $GHOSTDESK_CHECKING ]] || GHOSTDESK_CHECKING=1 exec lockf -k /tmp/ghostdesk-check.lock ./check.sh "$@"
if [[ -z $GHOSTDESK_PART ]]; then
  was=$(git rev-parse HEAD 2>/dev/null) edits=$(git status --porcelain 2>/dev/null)
  ./build.sh >/dev/null || exit 1
  out=$(mktemp -d /tmp/gdesk-out.XXXXXX) || exit 1
  bad=0
  # Runs parts together and shows each one's results when all are done.
  together() {
    local part jobs=()
    for part in $@; do
      { s=$SECONDS; case $part in # the first ones start their own copies
        chaos) python3 -u tests/chaos.py ${SEED:-1} 100 ;;
        leaks) python3 -u tests/chaos.py leaks ;;
        filter|again|teamwork|rules|lost|keep|keys|pagejs|since|deliver|next|made|newver|team|carry|owners|freeze|tools) python3 -u tests/$part.py ;;
        *) GHOSTDESK_PART=$part ./check.sh ;;
      esac; code=$?; echo "      $part took $(( SECONDS - s )) s"; exit $code } >$out/$part 2>&1 &
      jobs+=($!)
    done
    trap "kill $jobs 2>/dev/null; exit 1" INT TERM HUP
    for part in $@; do wait $jobs[1] || { bad=1; echo "FAIL  $part did not pass"; }; shift jobs; cat $out/$part; done
  }
  if (( $# )); then together $@
  else
    together basics ais logs addons panes teamwork rules filter
    together chaos leaks keep again lost
    together keys pagejs since deliver
    together next made newver team
    together carry owners freeze
    together windows # about timing, so alone
    together tools
  fi
  n=$(cat $out/* | grep -c '^ok') f=$(cat $out/* | grep -c '^FAIL')
  echo "$n ok, $f failed"
  # What `gdesk copies` calls tested: all of it, on files that did not change meanwhile.
  if [[ $bad == 0 && $f == 0 && $# == 0 && -n $was && -z $edits && $was == $(git rev-parse HEAD) && -z $(git status --porcelain) ]]; then
    print -r -- "$was $n ${GHOSTDESK_KEEP:-0}" >> .build/passed
  fi
  rm -r $out
  exit $(( bad || f ))
fi
GHOSTDESK_HOME=$(mktemp -d /tmp/gdesk.XXXXXX) || exit 1
[[ -n $GHOSTDESK_HOME && -d $GHOSTDESK_HOME ]] || exit 1
export GHOSTDESK_HOME
unset DESK_PANE CODEX_THREAD_ID OPENCODE_SESSION_ID
export GHOSTDESK_LOGS=$GHOSTDESK_HOME/ai   # made-up AI logs
A=$GHOSTDESK_LOGS; mkdir -p $A/bin $A/.codex/sessions/2026/01/01
# A pretend AI: a script with an AI's name that keeps a log in its real format.
cat > $A/bin/codex <<'X'
#!/bin/zsh
exec 3>>$1
printf '\e]11;#0b2a4a\a'
while read -r l; do echo "got:$l"; if [[ $l == bell ]]; then printf '\a'; fi; done
X
chmod +x $A/bin/codex
GHOSTDESK_QUIET=1 dist/Ghostdesk.app/Contents/MacOS/Ghostdesk >$GHOSTDESK_HOME/log 2>&1 &
pid=$!
# With holders on, end the ones this copy started, by their own numbers.
holders() { for j in $GHOSTDESK_HOME/keep/*.json(N); do kill $(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["holder"])' $j) 2>/dev/null; done }
done_() { kill $pid $outside $web 2>/dev/null; holders; [[ $bad == 0 && $GHOSTDESK_HOME == /tmp/gdesk.* ]] && { sleep .5; rm -rf $GHOSTDESK_HOME }; }
trap done_ EXIT
trap 'exit 1' INT TERM HUP
for i in {1..60}; do [[ -S $GHOSTDESK_HOME/gdesk.sock ]] && break; sleep .25; done
[[ -S $GHOSTDESK_HOME/gdesk.sock ]] || { echo "FAIL  test socket did not start"; exit 1; }
bad=0
ok() { if [[ "$2" == *"$3"* ]]; then echo "ok    $1"; else echo "FAIL  $1: got '${2[1,160]}', wanted '$3'"; bad=1; fi }
g() { ./gdesk "$@" 2>&1; }
page() { print '<title>T</title><input placeholder=name oninput="document.title=value"><button onclick="document.body.append(1+41)">Go</button>' > $GHOSTDESK_HOME/t.html; g browse $GHOSTDESK_HOME/t.html >/dev/null; }
sleep 2

basics() {
g type 1 'echo "h=$HISTFILE"' >/dev/null; sleep 1
ok "test commands stay out of their shell history" "$(g read 1)" "h=$GHOSTDESK_HOME/shell"
g type 1 'echo "sum $((40+2))"' >/dev/null; sleep 1.2
ok "typing and reading" "$(g read 1)" "sum 42"
g type 1 'sleep 30' >/dev/null; sleep .4; g key 1 ctrl+c >/dev/null; g type 1 'echo back$((1+1))' >/dev/null; sleep 1
ok "ctrl+c" "$(g read 1)" "back2"
ok "terminal picture" "$(g shot 1)" ".png"
two=$(g new); sleep 1
ok "overlapping stays apart" "$(g raw "{\"op\":\"stack-test\",\"to\":\"$two\",\"text\":\"1\",\"dx\":200,\"dy\":-90}")" false
ok "stacking joins" "$(g raw "{\"op\":\"stack-test\",\"to\":\"$two\",\"text\":\"1\",\"dx\":30,\"dy\":-8}")" true
wins() { g who --json | python3 -c 'import json,sys;print([c.get("window") for c in json.load(sys.stdin) if c["in"]=="Ghostdesk"])' }
ok "both in one window" "$(wins)" "[1, 1]"
g split-off $two >/dev/null
ok "split off again" "$(wins)" "[1, 2]"
g type $two 'echo still$((2+2))' >/dev/null; sleep 1
ok "chat survives moving" "$(g read $two)" "still4"
id=$(g draw '{"type":"rect","label":"one"}')
g draw '{"type":"diagram","nodes":["a","b"],"edges":[["a","b"]]}' >/dev/null
ok "drawing" "$(g canvas read)" '"diagram"'
ok "first drawing kept" "$(g canvas read)" "$id"
ok "bad drawing refused" "$(g draw '{"type":"blob"}')" "Unknown type"
ok "canvas picture" "$(g canvas shot)" ".png"
python3 -u tests/board.py || bad=1
python3 -u tests/drawings.py || bad=1
page
ok "browser look" "$(g page look)" "button Go"
g page fill 1 zed >/dev/null; g page click 2 >/dev/null
ok "browser fill" "$(g page text)" "zed"
ok "browser click" "$(g page text)" "42"
ok "code changes" "$(g changes .)" ""
g close $two >/dev/null
ok "close" "$(wins)" "[1]"
ok "help lists spread" "$(g help)" "gdesk spread"
ok "mistyped command suggests one" "$(g wjo)" "Did you mean: who?"
ok "mistyped command suggests spread" "$(g spred)" "Did you mean: spread?"
ok "unknown command with no close match" "$(g zzzzz)" "Unknown command zzzzz. Run: gdesk help"
}

ais() {
page; g page look >/dev/null; g page click 2 >/dev/null # an ordinary browser, which the add-ons must leave alone
# Pretend AIs: scripts with an AI's name that keep a log in its real format. No real AI is used.
u1=01a00000-0000-7000-8000-000000000001 u2=01a00000-0000-7000-8000-000000000002
log() { print $A/.codex/sessions/2026/01/01/rollout-2026-01-01T00-00-00-$1.jsonl }
print '#!/bin/zsh\nseq 100; echo "Run this command?"; echo "❯ 1. Yes"; echo "  2. No"; read x; echo "answered:$x"; sleep 99' > $A/bin/agy
chmod +x $A/bin/*
user() { print -r -- '{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"'$1'"}]}}' }
event() { print -r -- '{"type":"event_msg","payload":{"type":"'$1'"'$2'}}' }
{ event task_started; user '# AGENTS.md instructions'; user '<environment_context>'; user 'Fix the menu'
  event item_completed ',"item":{"type":"FileChange","changes":{"/x/menu.swift":{"type":"update"}}}' } > $(log $u1)
ai=$(g new "$A/bin/codex $(log $u1)"); ask=$(g new "$A/bin/agy"); sleep 6
w=$(g who)
ok "color name" "$w" "Codex Blue  [Codex, working"
ok "codex task" "$w" "doing: Fix the menu"
ok "codex files" "$w" "menu.swift"
{ event user_message ',"message":"Old style ask"'; user '[From Grok Red, chat 9] thanks'; event task_complete } >> $(log $u1)
sleep 3; w=$(g who)
ok "older codex log" "$w" "doing: Old style ask"
ok "codex done" "$w" "Codex Blue  [Codex, done"
ok "wait" "$(g wait $ai 9)" done
ok "question seen" "$w" "[Antigravity, needs you"
g raw '{"op":"test-scroll","to":'$ask',"y":60}' >/dev/null; sleep 3
ok "scrolling up keeps needs you" "$(g who | grep "^ *$ask ")" "[Antigravity, needs you"
g raw '{"op":"test-scroll","to":'$ask',"y":-600}' >/dev/null
alerts() { g raw '{"op":"test-alerts"'$1'}'; }
ok "notification shows the question" "$(alerts)" '"Run this command?'
ok "one notification per question" "$(alerts | grep -o Antigravity | wc -l)" 1
alerts ',"to":'$ask',"text":"click"' >/dev/null
ok "clicking it goes to that chat" "$(g raw '{"op":"test-state"}' | python3 -c 'import json,sys;print([p["id"] for w in json.load(sys.stdin)["windows"] for p in w["panes"] if p["typing"] and w["focused"]==p["id"]])')" "$ask"
g raw '{"op":"test-front","to":'$ask'}' >/dev/null
ok "looking at it takes the notification away" "$(alerts)" "[]"
sleep 3; ok "looking at it keeps needs you" "$(g who | grep "^ *$ask ")" "[Antigravity, needs you"
g raw '{"op":"test-front"}' >/dev/null
ok "message can't answer a question" "$(g tell $ask yes)" "waiting for the user"
ok "question still open" "$(g read $ask)" "2. No"
ok "no message to a plain terminal" "$(g tell 1 hi)" "No AI is running"
g type 1 "env -u DESK_PANE GHOSTDESK_HOME=$GHOSTDESK_HOME ${(q)PWD}/gdesk tell $ai 'héllo 👋'" >/dev/null; sleep 2
ok "sender found without DESK_PANE" "$(g read $ai | grep -A1 -F '[From' | head -2)" ", chat 1. Only if"
ok "unicode" "$(g read $ai)" "héllo 👋"
# Codex can run its commands from a shared background server that belongs to no chat.
print 'import subprocess, sys; subprocess.run(sys.argv[2:], start_new_session=True)' > $A/server.py
ok "sender behind a shared server" "$(DESK_PANE=1 CODEX_THREAD_ID=$u1 python3 $A/server.py app-server ./gdesk who)" "Codex Blue (you)"
ok "shared server identifies just the caller" "$(DESK_PANE=1 CODEX_THREAD_ID=$u1 python3 $A/server.py app-server ./gdesk me)" "$ai"
ok "no guessed identity" "$(g me)" "Could not identify"
ok "exact chat number includes a leading hash" "$(g check "#$ai")" "Codex Blue"
ok "task words cannot address a message" "$(g tell menu hello)" "No chat called menu."
ok "monitor the first chat needing input" "$(g watch $ai $ask --until 'needs you' --timeout 8)" "#$ask  needs you"
ok "show unanswered questions" "$(g recap --attention)" "gdesk check $ask"
ok "file lookup in a specific chat" "$(g files menu --in $ai)" "/x/menu.swift"
ok "doctor checks connection and matches" "$(g doctor --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["connection"],[str(c["id"]) for c in d["chats"] if c["matched"]])')" "connected ['$ai'"
g tell $ai $'line one\nline two' >/dev/null
ok "several lines stay in order" "$(g read $ai | tail -3)" "line two"
js=(); for i in {1..5}; do g tell $ai "note-$i" >/dev/null & js+=($!); done; wait $js
ok "five at once stay apart" "$(g read $ai | grep -c '^got:.*note-[1-5]$')" 5
ok "reject invalid timeout" "$(g wait $ai nan)" "Usage:"
ok "search reads chat scrollback" "$(g search --in $ai 'NOTE-5')" 'note-5'
sid=$(g panel search)
ok "search panel" "$(g page look --in $sid >/dev/null; g page fill 1 NOTE-5 --in $sid; g page text --in $sid)" 'note-5'
ok "search refreshes in place" "$(g panel search)" "$sid"
ok "search keeps query" "$(g page text --in $sid)" 'note-5'
ok "no saved chat text" "$([[ ! -e $GHOSTDESK_HOME/addons/search/data.js ]] && echo yes)" yes
ok "ordinary browser stays separate" "$(g page text)" "42"
g close $sid >/dev/null
ok "closed browser ID cannot act on another pane" "$(g page text --in $sid)" "No browser with that number"
python3 -u tests/connections.py || bad=1
python3 tests/skills.py || bad=1
for module in search doctor files watch copies; do python3 modules/$module/test.py || bad=1; done
python3 tests/recap.py || bad=1
for t in welcome past carry_rules carry_secrets; do python3 tests/$t.py || bad=1; done
python3 tests/limits.py || bad=1
python3 -u tests/outside.py || bad=1
python3 tests/history.py $ai $u1 || bad=1
# Callers that hang, send rubbish or leave early.
python3 - $GHOSTDESK_HOME/gdesk.sock <<'X' &
import socket, sys, time
def c(): s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); return s
stuck = [c() for _ in range(70)]
for junk in (b"\xff\x00{{\n", b"[]\n", b'{"op":7,"to":[1]}\n'): s = c(); s.sendall(junk); s.recv(200)
s = c(); s.sendall(b'{"op":"who"}\n'); s.close()
time.sleep(4)
X
hang=$!; sleep .5; js=()
for i in {1..20}; do g who > $A/who$i & js+=($!); done; wait $js
ok "20 callers beside 70 stuck ones" "$(grep -l 'Codex Blue' $A/who* | wc -l)" 20
wait $hang
ok "typos are explained" "$(g new --bogus; g read 1 --al; g changes /nope; g draw --image /nope; g draw --w x --svg /etc/hosts; g raw x; g page nope; g canvas nope; g join 1 1)" "Unknown option --bogus. Run: gdesk help
Unknown option --al. Run: gdesk help
No folder /nope
Can't read /nope: No such file or directory
--w, --h, --x and --y need numbers
Usage: gdesk raw '{\"op\": \"views\"}'
Unknown page command nope. Usage: gdesk page look|text|errors|shot|back|scroll [up]|click N|fill N TEXT|enter N|js CODE|wait TEXT [--timeout SECONDS]
Usage: gdesk canvas [read|shot [ID...]|remove ID...|clear]
Those are the same chat."
ok "more keys" "$(g key 1 7; g key 1 pageup)" "pressed
pressed"
g key 1 ctrl+c >/dev/null
ok "bad arguments" "$(g wait $ai soon; g tell '' x; g tell 99 x)" "Usage: gdesk wait CHAT[,CHAT...] [SECONDS] [--any]
Which chat? Run: gdesk who
No chat called 99"
mkfile -n 31m $A/big.png
ok "picture too big" "$(g draw --image $A/big.png)" "too big to send"
# A chat in some other app.
mkdir -p "$A/my proj"
{ print -r -- '{"type":"session_meta","payload":{"cwd":"'"$A/my proj"'"}}'; user 'Outside job'; } > $(log $u2)
python3 -c 'import os, pty, sys; os.setsid(); pty.spawn(sys.argv[1:])' $A/bin/codex $(log $u2) </dev/null >/dev/null 2>&1 &
outside=$!; sleep 1
far=$(g who | grep -B1 'Outside job' | grep -o 'g[0-9]*' | head -1)
ok "chat in another app" "$far" g
ok "two of a kind" "$(g tell codex x)" "Use the number"
pull_cmd=$(g pull $far --show)
ok "pull" "$pull_cmd" "codex fork $u2"
ok "pull quotes folder" "$pull_cmd" "cd '$A/my proj' && "
ok "pull what is here" "$(g pull $ai)" "already in Ghostdesk"
g close $ai >/dev/null; g close $ask >/dev/null
python3 -u tests/clients.py || bad=1 # uses the OpenCode chats that history.py made
}

logs() {
# Two Cursor chats in one folder cannot be told apart: show nothing rather than the wrong one.
cdir=$(python3 -c 'import os,sys; os.makedirs(sys.argv[1], exist_ok=True); print(os.path.realpath(sys.argv[1]))' "$A/cursor-proj")
csum=$(printf '%s' "$cdir" | md5)
mkdir -p "$A/.cursor/chats/$csum/cid1" "$A/.cursor/projects/p/agent-transcripts/cid1"
print '#!/bin/zsh\nsleep 99' > $A/bin/cursor-agent; chmod +x $A/bin/cursor-agent
cur1=$(g new --cwd "$cdir" "$A/bin/cursor-agent"); sleep .5
print '{}' > "$A/.cursor/chats/$csum/cid1/meta.json"
print -r -- '{"role":"user","message":{"content":"First cursor task"}}' > "$A/.cursor/projects/p/agent-transcripts/cid1/cid1.jsonl"
sleep 3
ok "one cursor chat" "$(g who)" "First cursor task"
cur2=$(g new --cwd "$cdir" "$A/bin/cursor-agent"); sleep .5
mkdir -p "$A/.cursor/chats/$csum/cid2" "$A/.cursor/projects/p/agent-transcripts/cid2"
print '{}' > "$A/.cursor/chats/$csum/cid2/meta.json"
print -r -- '{"role":"user","message":{"content":"Second cursor task"}}' > "$A/.cursor/projects/p/agent-transcripts/cid2/cid2.jsonl"
sleep 3
cw=$(g who | grep -A2 'Cursor')
ok "two cursor chats hide wrong task" "$([[ $cw == *"cursor task"* ]] && echo WRONG || echo clear)" "clear"
g close $cur1 >/dev/null; g close $cur2 >/dev/null
python3 -u tests/claude.py || bad=1
python3 -u tests/codex_resume.py || bad=1
}

addons() {
# Add-ons, tried on a copy of the folder with some broken ones added.
p=$GHOSTDESK_HOME/copy; mkdir $p; cp -R gdesk modules $p/
mkdir -p $p/modules/{noise,nostart,empty}
print '#!/bin/sh\necho oops >&2; exit 3' > $p/modules/noise/run; echo 'x<script src="data.js"></script><script>document.body.append(window.ERROR)</script>' > $p/modules/noise/panel.html
echo 'no first line' > $p/modules/nostart/run; print '#!/no/such/program' >> $p/modules/empty/run
chmod +x $p/modules/*/run
a() { $p/gdesk "$@" 2>&1; }
ok "add-on list survives broken ones" "$(a addons)" "recap"
ok "add-on command" "$(a recap; echo code $?)" "code 0"
ok "add-on that cannot start" "$(a empty)" "did not start"
rec=$(a panel recap); sleep .5
ok "add-on panel gets its data" "$(a page text --in $rec)" "Open Recap again"
ok "add-on panel refreshes in place" "$(a panel recap)" "$rec"
ok "broken add-on panel says why" "$(noise=$($p/gdesk panel noise 2>/dev/null); sleep .5; a page text --in $noise)" "oops"
ok "add-on page cannot call the app" "$(a page js 'return typeof (window.webkit?.messageHandlers?.desk)' --in $rec)" "undefined"
ok "upgrade add-on" "$(./modules/upgrade/test.sh 2>&1)" "all good"
ok "still running after add-ons" "$(g who >/dev/null && echo yes)" yes
}

panes() {
python3 -u tests/side_preview.py || bad=1
python3 -u tests/browser_ink.py || bad=1
page
g browse "$PWD/examples/lake-adventure.html" >/dev/null
ok "adventure has editable choices" "$(g page js 'const button = id => document.getElementById(id); button("edit").click(); button("left").value="Look for loons"; button("save").click(); return button("choice-a").textContent')" "Look for loons"
g browse "$GHOSTDESK_HOME/t.html" >/dev/null
r=$(g page js "$(<web/targets.js)
;$(<web/markup.js)
;$(<tests/markup.js)")
print -r -- "$r"
[[ "$r" == ok* && "$r" != *FAIL* ]] || { echo "FAIL  browser drawing checks"; bad=1; }
# Canvas, browser and changes panes
g browse $PWD/web/changes.html >/dev/null
r=$(g page js "$(<tests/changes.js)")
ok "review notes ($(print -r -- $r | grep -c '^ok')): $(print -r -- $r | grep -v '^ok')" "$(print -r -- $r | grep -vc '^ok')" 0
g browse $PWD/web/canvas.html >/dev/null
r=$(g page js "$(<tests/canvas.js)"); ok "canvas tools ($(print -r -- $r | grep -c '^ok')): $(print -r -- $r | grep -v '^ok')" "$(print -r -- $r | grep -vc '^ok')" 0
g browse "$PWD/web/canvas.html" >/dev/null
r=$(g page js "$(<tests/canvas-edit.js)")
print -r -- "$r"
[[ "$r" == ok* && "$r" != *FAIL* ]] || { echo "FAIL  canvas editing checks"; bad=1; }
g browse "$PWD/web/canvas.html" >/dev/null
r=$(g page js "$(<tests/canvas-compare.js)")
print -r -- "$r"
[[ "$r" == ok* && "$r" != *FAIL* ]] || { echo "FAIL  canvas compare checks"; bad=1; }
png=$(g page shot)
if [[ -f $png ]]; then
  ok "canvas picture is private" "$(stat -f %Lp "$png")" 600
  r=$(g page js "return await verifyCanvasPicture('data:image/png;base64,$(base64 < "$png")')")
  ok "canvas PNG shows the earlier step and circle" "$r" "marked previous step"
else echo "FAIL  canvas PNG missing"; bad=1; fi
views() { g raw '{"op":"views"}' | python3 -c 'import json,sys;print(*[v[sys.argv[2]] for v in json.load(sys.stdin) if v["kind"]==sys.argv[1]])' $1 $2; }
print '<script>webkit.messageHandlers.desk.postMessage({op:"save",set:{},del:["keep"],order:[]});top.location="https://example.com"</script>' > $GHOSTDESK_HOME/evil.html
g draw '{"type":"text","id":"keep","text":"<b>x</b>"}' >/dev/null; g draw --html $GHOSTDESK_HOME/evil.html >/dev/null; sleep .5
ok "page on the canvas cannot reach the app" "$(cat $GHOSTDESK_HOME/canvas.json; g canvas read)" '"keep"'
g close $(views canvas id) >/dev/null; print '[{"id":"ke' > $GHOSTDESK_HOME/canvas.json
ok "damaged drawing comes back" "$(g canvas read)" '"keep"'
ok "damaged file is kept" "$(ls $GHOSTDESK_HOME)" "canvas-damaged"
# Two chats, each with its own page. A closed page stops.
w=$GHOSTDESK_HOME/web; mkdir $w; print '<title>Tick</title><script>setInterval(()=>fetch("/tick"),200)</script>' > $w/a.html; print '<title>Other</title>' > $w/b.html
for i in $(views browser id); do g close $i >/dev/null; done
print 'import http.server, sys
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), http.server.SimpleHTTPRequestHandler); print(s.server_port, flush=True); s.serve_forever()' > $w/s.py
(cd $w; exec python3 s.py >port 2>log) & web=$!; sleep 1
two=$(g new); sleep 1; say="env -u DESK_PANE GHOSTDESK_HOME=$GHOSTDESK_HOME ${(q)PWD}/gdesk"
g type 1 "$say browse localhost:$(<$w/port)/a.html" >/dev/null; sleep 2
g type $two "$say browse $w/b.html" >/dev/null; sleep 2
g type 1 "clear; $say page text" >/dev/null; sleep 2
ok "each chat keeps its own page" "$(views browser title | xargs) $(g read 1)" "Tick Other"
ok "and reads its own page" "$(g read 1)" "Tick"
for i in $(views browser id) $two; do g close $i >/dev/null; done; sleep .5
n=$(grep -c tick $w/log); sleep 2; ok "a closed page stops running" "$n more $(( $(grep -c tick $w/log) - n ))" "more 0"
ok "and it was running before" "$(( n > 0 ))" 1
cat > $GHOSTDESK_HOME/f.html <<'P'
<title>Form</title><input type=password aria-label=Key value=hunter2><select aria-label=Size><option>Small<option>Large</select><input type=file aria-label=Up>
<button onclick="document.title='said '+confirm('Sure?')">Ask</button><a href="t.html" target=_blank>Go on</a>
P
g browse $GHOSTDESK_HOME/f.html >/dev/null; r=$(g page look)
ok "look hides passwords" "$r $([[ $r == *hunter2* ]] && echo LEAK)" "Key (filled, hidden)"; [[ $r == *hunter2* ]] && bad=1
ok "choose from a list" "$(g page fill 2 large)" "chose Large"
ok "give a page a file" "$(g page fill 3 $GHOSTDESK_HOME/t.html)" "chose t.html"
ok "a question never hangs an AI" "$(g page click 4)" "told no"
ok "click waits for the next page" "$(g page click 5)" "Now on: T"
ok "failed page says why" "$(g browse localhost:9)$(g browse /tmp/no-such-page.html)" "There is no file"
source tests/browser.sh
python3 -u tests/ownership.py || bad=1
python3 -u tests/page_wait.py || bad=1
r=$GHOSTDESK_HOME/repo; mkdir -p $r/sub; git -C $r init -q; print a > "$r/ü b.txt"; git -C $r add .
g changes $r/sub >/dev/null; sleep .8; ok "changes before any commit" "$(views changes title)" "repo: 1 file"
print b > $r/new.txt; g shot $(views changes id) >/dev/null; ok "changes sees new files" "$(views changes title)" "repo: 2 files"
g changes $GHOSTDESK_HOME >/dev/null; sleep .8; ok "folder without git" "$(views changes title)" "Changes · ${GHOSTDESK_HOME:t}"
r=$GHOSTDESK_HOME/team; mkdir $r; git -C $r init -q; git -C $r -c user.name=t -c user.email=t@t commit -q --allow-empty -m x
team=($(./gdesk new echo,printf,echo "it's the \$SAME job" --cwd $r --copy fix 2>/dev/null)); sleep 1.5
ok "one job goes to several AIs" "$(for i in $team; do g read $i; done | grep -c "^it's the \$SAME job")" 3
ok "they share one new window" "$(g raw '{"op":"test-state"}' | python3 -c 'import json,sys;print([sorted(int(p["id"]) for p in w["panes"]) for w in json.load(sys.stdin)["windows"]])')" "[${(j:, :)team}]"
ok "each gets its own copy" "$(ls $GHOSTDESK_HOME/.gdesk-copies | xargs)" "team-fix-echo-1 team-fix-echo-3 team-fix-printf"
for i in $team; do g close $i >/dev/null; done
}

windows() {
python3 -u tests/extras.py || bad=1
python3 -u tests/windows.py || bad=1 # quits the test copy at the end
}

$GHOSTDESK_PART
if [[ $GHOSTDESK_PART != windows ]]; then ok "$GHOSTDESK_PART: still running" "$(kill -0 $pid && echo yes)" yes; kill $pid; fi
for i in {1..20}; do kill -0 $pid 2>/dev/null || break; sleep .25; done
kids=$(ps -axo ppid= | grep -cw $pid)
ok "$GHOSTDESK_PART: nothing left behind" "$kids $(kill -0 $pid 2>/dev/null && echo running)" "0 "
exit $bad
