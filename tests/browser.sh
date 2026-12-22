# Sourced by check.sh after the browser form checks.
cat > "$GHOSTDESK_HOME/load.html" <<'HTML'
<!doctype html><meta charset="utf-8"><div id="host"></div>
<script>
document.title = confirm('Agree on load?') ? 'Accepted' : 'Declined';
document.querySelector('#host').attachShadow({mode:'open'}).innerHTML =
  '<input aria-label="Search" oninput="document.title=this.value">';
</script>
HTML
ok "page-load dialog declined" "$(g browse "$GHOSTDESK_HOME/load.html")" "Declined"
ok "look finds a shadow-root field" "$(g page look)" "[1] text Search"
g page fill 1 'café 🌱' >/dev/null
ok "shadow-root input event" "$(g page text)" "café 🌱"
ok "unsupported address rejected" "$(g browse 'unknown://example')" "Enter a web address"
ok "invalid address leaves the page alone" "$(g page text)" "café 🌱"

# Hold a connection open on loopback until a second chat replaces the page.
ok "interrupted browse gets its own reply" "$(python3 - "$GHOSTDESK_HOME/t.html" <<'PY'
import socket, subprocess, sys
with socket.socket() as server:
    server.bind(("127.0.0.1", 0))
    server.listen()
    server.settimeout(5)
    first = subprocess.Popen(["./gdesk", "browse", "127.0.0.1:%d" % server.getsockname()[1]], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    with server.accept()[0]:
        second = subprocess.check_output(["./gdesk", "browse", sys.argv[1]], text=True, timeout=5)
        _, error = first.communicate(timeout=3)
        if first.returncode and second.splitlines()[0] == 'T':
            print(error.decode())
PY
)" "Another page interrupted"

# What broke on a page. Served, because the Mac hides the details of a page opened as a file.
cat > "$GHOSTDESK_HOME/bad page.html" <<'HTML'
<title>Bad</title><img src="gone.png"><script>
const same = () => setTimeout(() => console.error('again'), 0); same(); same(); same();
setTimeout(() => { Promise.reject(new Error('no level')); }, 0);
</script><script>player.x = 1</script>
HTML
(cd "$GHOSTDESK_HOME"; exec python3 -c 'import http.server as h
s = h.ThreadingHTTPServer(("127.0.0.1", 0), h.SimpleHTTPRequestHandler); print(s.server_port, flush=True); s.serve_forever()' >"$GHOSTDESK_HOME/errport" 2>/dev/null) & errs=$!
for i in {1..30}; do [[ -s $GHOSTDESK_HOME/errport ]] && break; sleep .1; done
g browse "127.0.0.1:$(<$GHOSTDESK_HOME/errport)/bad%20page.html" >/dev/null; sleep .8; r=$(g page errors)
ok "page errors name the mistake and its line" "$r" "Can't find variable: player"$'\n'"   global code@http://127.0.0.1:$(<$GHOSTDESK_HOME/errport)/bad%20page.html:4:"
ok "a repeated error is listed once" "$(grep -c again <<<$r) $r" "1 "
ok "and counted" "$r" "3 times"
ok "failed promises and missing files too" "$(grep -cE 'Unhandled promise: Error: no level|Did not load: http.*gone.png' <<<$r)" 2
kill $errs
g browse "$GHOSTDESK_HOME/bad page.html" >/dev/null; sleep .8
ok "a page opened as a file says how to see more" "$(g page errors)" "--directory '$GHOSTDESK_HOME'"
ok "a good page has no errors" "$(g browse "$GHOSTDESK_HOME/t.html" >/dev/null; g page errors)" "No errors"
