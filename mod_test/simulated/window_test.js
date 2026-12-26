// The multiplayer window (dev/ui.lua) in a real browser page made like the game's main menu: the card, Escape, the script handed over while
// the page is still being read. Needs Playwright and python with lupa.   node window_test.js
const { chromium } = require('playwright'), { execFileSync } = require('child_process'), path = require('path'), fs = require('fs'), os = require('os');
const dev = path.join(__dirname, '..', 'dev', 'ui.lua');
const js = execFileSync('python3', ['-c', 'import sys, lupa; sys.stdout.buffer.write(lupa.LuaRuntime().eval("dofile")(sys.argv[1])(False).encode("utf8"))', dev]).toString();
let ok = 0, n = 0; const check = (s, b, x) => { n++; if (b) ok++; console.log((b ? 'PASS ' : 'FAIL ') + s + (b ? '' : '   ' + JSON.stringify(x))); };
(async () => {
  const f = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'mpz')), 'Frontend.html');
  fs.writeFileSync(f, '<!doctype html><html><head><script>var R = ' + JSON.stringify(js).replace(/<\//g, '<\\/') + '; var FIRST = eval(R);</script></head><body style="margin:0"><div id=later></div></body></html>');
  const b = await chromium.launch(), p = await b.newPage({ viewport: { width: 1600, height: 900 } }), errs = [];
  p.on('pageerror', e => errs.push(String(e)));
  await p.goto('file://' + f);
  check('handed over before the page has a body: waits for it, then installs', await p.evaluate(() => FIRST === 'waiting for the page' && !!window.MPZ && !!document.getElementById('mpz_root')), errs);
  const ms = await p.evaluate(() => new Promise(r => { const t = performance.now(); document.getElementById('later').innerHTML = '<div class="HomeButtons_root"><div class="HomeButtons_buttonsHBox"><div class="sandbox HomeButtons_b"><div class="ImageButton_label">Sandbox</div></div></div></div>'; const i = setInterval(() => { if (document.getElementById('mpzoo_card')) { clearInterval(i); r(performance.now() - t); } }, 5); }));
  check('the card comes with the others (' + Math.round(ms) + ' ms)', ms < 150, ms);
  const vis = id => p.evaluate(i => getComputedStyle(document.getElementById(i)).display !== 'none', id), out = () => p.evaluate(() => window.__mpzOut.splice(0).join(' ').replace(/\u001f/g, ':'));
  await p.click('#mpzoo_card'); check('a click opens the window', await vis('mpz_root')); await out();
  await p.keyboard.press('Escape'); check('Escape closes it and says so', !(await vis('mpz_root')) && /shut/.test(await out()));
  await p.evaluate(() => { window.SEEN = 0; window.addEventListener('keydown', () => SEEN++); });
  await p.keyboard.press('Escape'); check('nothing open: Escape stays the page\'s', await p.evaluate(() => SEEN) === 1);
  await p.click('#mpzoo_card'); await p.click('#mpz_root input'); await p.keyboard.type('Dana'); await p.keyboard.press('Escape');
  check('Escape while typing closes it too, the field lets go', !(await vis('mpz_root')) && await p.evaluate(() => document.activeElement === document.body));
  await p.evaluate(() => MPZ.set({ where: 'game', role: 'guest', phase: 'game', up: true })); await p.click('#mpz_tog'); check('in a zoo: the panel opens', await vis('mpz_panel') && /panel:1/.test(await out()));
  await p.keyboard.press('Escape'); check('... and Escape closes it', !(await vis('mpz_panel')) && /panel:0/.test(await out()));
  await p.click('#mpz_tog'); await p.evaluate(() => MPZ.close()); check('... so does the game\'s own Escape', !(await vis('mpz_panel')));
  check('no script error', errs.length === 0, errs);
  console.log(ok + ' / ' + n); await b.close(); process.exit(ok === n ? 0 : 1);
})();
