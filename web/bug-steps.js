// Runs only in a private WKContentWorld, on request. No page scripts, events
// or attributes can invoke native code. No input values, keys or form data.
if (!globalThis.ghostSteps) {
  globalThis.ghostSteps = (() => {
    let recording = false, events = [], untrusted = false, baseline;
    const selector = el => {
      const path = [];
      for (let p = el; p && p !== document.documentElement; p = p.parentElement) {
        if (p.id && document.querySelectorAll('#' + CSS.escape(p.id)).length === 1) {
          path.unshift('#' + CSS.escape(p.id));
          break;
        }
        const n = [...p.parentElement.children].indexOf(p) + 1;
        path.unshift(p.localName + ':nth-child(' + n + ')');
      }
      return path.join(' > ');
    };
    function target(el) {
      if (!(el instanceof HTMLElement) || el.closest('a, form, input, textarea, select, [contenteditable], [disabled], [aria-disabled=true]')) return;
      const button = el.closest('button,[role=button],[role=tab],summary');
      if (!button || button.form || !button.getClientRects().length) return;
      return button;
    }
    function label(el) {
      return (el.getAttribute('aria-label') || el.innerText || el.localName).trim().replace(/\s+/g,' ').slice(0,80);
    }
    function add(ev) {
      if (!recording || (!ev.isTrusted && !untrusted) || ev.button !== 0 || events.length >= 40) return;
      const el = target(ev.target);
      if (!el) return;
      const css = selector(el);
      if (css && css.length <= 500) events.push({css, label:label(el), tag:el.localName});
    }
    function stop() {
      recording = false;
      document.removeEventListener('click', add, true);
      window.removeEventListener('pagehide',stop);
    }
    return async function(action, steps, expected, testing) {
      if (action === 'start') {
        stop(); events = []; baseline = location.href;
        recording = true; untrusted = testing;
        document.addEventListener('click', add, true);
        window.addEventListener('pagehide', stop);
        return {ok:true};
      }
      if (action === 'stop') {
        const active = recording;
        stop();
        if (!active || baseline !== location.href) return {error:'Page changed. Record again on one page.'};
        return {steps:events.splice(0)};
      }
      if (action !== 'replay' || recording) return {error:'Finish recording first.'};
      const page = location.href;
      const pause = () => new Promise(resolve => setTimeout(resolve,100));
      const end = Date.now() + 15000;
      for (const [i,s] of steps.entries()) {
        let el, tries = 15;
        while (tries-- && Date.now() < end && location.href === page) {
          const found = document.querySelectorAll(s.css);
          if (found.length === 1 && target(found[0]) === found[0]) { el=found[0]; break; }
          await pause();
        }
        if (!el || label(el) !== s.label || el.localName !== s.tag)
          return {error:'Stopped at step ' + (i+1) + '. The original control is missing or changed.'};
        el.click();
        await pause();
      }
      if (location.href !== page) return {error:'Navigation stopped the replay.'};
      if (!expected) return {message:'Replayed ' + steps.length + ' clicks. Check the result on the page.'};
      for (let n=0; n<25; n++) {
        if (document.body.innerText.includes(expected)) return {message:'Passed · Expected text appeared after replay.'};
        await pause();
      }
      return {error:'Failed · Expected text was missing after replay.'};
    };
  })();
}
return await globalThis.ghostSteps(action,steps,expected,testing);
