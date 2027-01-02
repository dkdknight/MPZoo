-- The multiplayer window, written for the game's interface page (the page of the main menu, which also stays loaded in
-- a zoo). It is plain HTML built by the script below, which mpzoo.dll runs in that page (see mpzoo.c). The script adds:
--   - the "Multiplayer" card of the main menu;
--   - the menu: "Host a game" (choice of a savegame), "Join a game" (address), the lobby with its chat;
--   - in a zoo: a small MPZoo button, the session panel with the chat, and the chat messages shown for a few seconds.
-- The page says what the player did with window.__mpzOut (read by lobby.lua); lobby.lua answers with MPZ.set / MPZ.saves /
-- MPZ.chat / MPZ.open. Nothing of the game's own page is changed apart from the added card.
return function(bFrench)
  return "(function main(){\nvar FR = " .. (bFrench and "true" or "false") .. ";\n" .. [==[
if (location.href.indexOf('Frontend.html') < 0) return 'other page';
if (window.MPZ) return 'already there';
if (!document.body || !document.head) {   // handed over while the page is still being read
  if (!window.__mpzWait) { window.__mpzWait = true; document.addEventListener('DOMContentLoaded', main); }
  return 'waiting for the page';
}
function T(f, e) { return FR ? f : e; }
var out = window.__mpzOut = [];
function send() { out.push(Array.prototype.slice.call(arguments).join('\u001f')); }
var S = { phase: 'none', where: 'menu', role: '', players: [], addrs: [], error: '', name: '', save: '', clip: '', last: '', port: 47800, version: '' };
var shownErr = '', saves = [], opened = false, tab = 'host', panelOpen = false, unread = 0, filter = '', typing = {}, lists = [];

function h(tag, cls, txt) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (txt != null) e.textContent = txt;
  for (var i = 3; i < arguments.length; i++) if (arguments[i]) e.appendChild(arguments[i]);
  return e;
}
function btn(cls, txt, fn) {
  var b = h('div', 'mpz-btn ' + (cls || ''), txt);
  b.addEventListener('click', function (ev) { if (b.className.indexOf('mpz-off') < 0) fn(ev, b); });
  return b;
}
function show(e, on) { e.style.display = on ? '' : 'none'; }
function off(b, on) { var c = b.className.replace(/ mpz-off/g, ''); b.className = on ? c + ' mpz-off' : c; }
function input(ph, max) {
  var i = h('input', 'mpz-in');
  i.type = 'text'; i.placeholder = ph || ''; i.maxLength = max || 80;
  // while the player types, the keys must not reach the game's own shortcuts
  ['keydown', 'keyup', 'keypress'].forEach(function (n) { i.addEventListener(n, function (ev) { ev.stopPropagation(); }); });
  return i;
}
function onEnter(i, fn) { i.addEventListener('keydown', function (ev) { if (ev.keyCode === 13) fn(); }); }

var css = [
'#mpz_root{position:absolute;left:0;top:0;width:100vw;height:100vh;z-index:90000;display:flex;align-items:center;justify-content:center;background-color:rgba(18,32,22,0.62);}',
'.mpz-win{width:150vh;height:82vh;background-color:#fbf1da;border-radius:2.2vh;border:0.35vh solid #e4d3a8;display:flex;flex-direction:column;color:#5b4633;font-size:1.9vh;box-shadow:0 1vh 4vh rgba(0,0,0,0.45);}',
'.mpz-head{display:flex;flex-direction:row;align-items:center;padding:1.5vh 2.4vh;background-color:#4f6440;border-radius:1.8vh 1.8vh 0 0;color:#fbf1da;}',
'.mpz-title{font-size:2.7vh;font-weight:bold;margin-right:3vh;}',
'.mpz-tab{padding:1vh 2vh;margin-right:1vh;border-radius:1.2vh;background-color:rgba(255,255,255,0.14);font-weight:bold;}',
'.mpz-tab:hover{background-color:rgba(255,255,255,0.26);}',
'.mpz-tab.mpz-on{background-color:#fbf1da;color:#4f6440;}',
'.mpz-grow{flex:1 1 auto;}',
'.mpz-row{display:flex;flex-direction:row;align-items:center;}',
'.mpz-col{display:flex;flex-direction:column;}',
'.mpz-in{height:4.4vh;border-radius:1vh;border:0.25vh solid #d6c391;background-color:#fffaf0;color:#5b4633;font-size:1.9vh;padding:0 1.2vh;}',
'.mpz-btn{padding:1.1vh 2.4vh;border-radius:1.2vh;background-color:#556b3f;color:#fbf1da;font-weight:bold;text-align:center;margin-right:1.2vh;}',
'.mpz-btn:hover{background-color:#6a8450;}',
'.mpz-btn.mpz-sec{background-color:#e9dcb8;color:#5b4633;}',
'.mpz-btn.mpz-sec:hover{background-color:#f3e8c9;}',
'.mpz-btn.mpz-warn{background-color:#b85c4a;}',
'.mpz-btn.mpz-off{opacity:0.4;}',
'.mpz-x{width:4vh;height:4vh;line-height:4vh;text-align:center;border-radius:2vh;background-color:rgba(255,255,255,0.16);font-weight:bold;margin-left:1.5vh;}',
'.mpz-x:hover{background-color:rgba(255,255,255,0.32);}',
'.mpz-body{flex:1 1 auto;display:flex;flex-direction:column;padding:2vh 2.4vh;overflow:hidden;}',
'.mpz-err{background-color:#f6c9c3;color:#7a2a22;border-radius:1vh;padding:1vh 1.6vh;margin-bottom:1.4vh;}',
'.mpz-h{font-size:2.3vh;font-weight:bold;margin-bottom:1vh;}',
'.mpz-mut{color:#8a765c;}',
'.mpz-small{font-size:1.6vh;}',
'.mpz-grid{flex:1 1 auto;display:flex;flex-direction:row;flex-wrap:wrap;align-content:flex-start;overflow-y:scroll;margin-top:1.2vh;}',
'.mpz-tile{width:33.6vh;margin:0 1.4vh 1.4vh 0;padding:1.4vh;border-radius:1.4vh;background-color:#fffaf0;border:0.25vh solid #e4d3a8;display:flex;flex-direction:column;}',
'.mpz-tile .mpz-btn{margin:1vh 0 0 0;}',
'.mpz-name{font-weight:bold;font-size:2.1vh;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}',
'.mpz-box{background-color:#fffaf0;border:0.25vh solid #e4d3a8;border-radius:1.4vh;padding:1.4vh 1.6vh;margin-bottom:1.4vh;}',
'.mpz-addr{font-size:2.8vh;font-weight:bold;color:#4f6440;}',
'.mpz-tag{font-size:1.5vh;border-radius:0.8vh;padding:0.2vh 0.9vh;margin-left:1vh;background-color:#e9dcb8;}',
'.mpz-tag.mpz-ok{background-color:#cfe3b9;color:#3d5a2a;}',
'.mpz-tag.mpz-no{background-color:#f3d9b0;color:#8a5a1a;}',
'.mpz-chat{flex:1 1 auto;display:flex;flex-direction:column;overflow:hidden;}',
'.mpz-lines{flex:1 1 auto;overflow-y:scroll;background-color:#fffaf0;border:0.25vh solid #e4d3a8;border-radius:1.4vh;padding:1vh 1.2vh;margin-bottom:1vh;}',
'.mpz-line{margin-bottom:0.6vh;display:flex;flex-direction:row;flex-wrap:wrap;align-items:baseline;}',
'.mpz-line .mpz-t{color:#a8977d;font-size:1.5vh;margin-right:0.8vh;}',
'.mpz-line .mpz-n{font-weight:bold;color:#3f6f9a;margin-right:0.6vh;}',
'.mpz-line .mpz-n.mpz-me{color:#4f7a35;}',
'.mpz-line.mpz-sys{color:#9a7b3c;}',
'.mpz-line .mpz-x2{flex:1 1 0;min-width:60%;word-wrap:break-word;}',
'#mpz_tog{position:absolute;right:1.6vh;top:10vh;z-index:89000;padding:0.9vh 1.6vh;border-radius:1.4vh;background-color:#4f6440;color:#fbf1da;font-weight:bold;font-size:1.8vh;border:0.3vh solid #fbf1da;display:flex;flex-direction:row;align-items:center;}',
'#mpz_tog:hover{background-color:#6a8450;}',
'.mpz-badge{margin-left:0.8vh;background-color:#e0705c;border-radius:1.2vh;padding:0 0.8vh;font-size:1.5vh;}',
'#mpz_panel{position:absolute;right:1.6vh;top:15.5vh;width:50vh;height:62vh;z-index:89000;background-color:#fbf1da;border-radius:1.8vh;border:0.35vh solid #e4d3a8;display:flex;flex-direction:column;color:#5b4633;font-size:1.8vh;box-shadow:0 0.6vh 2.4vh rgba(0,0,0,0.4);}',
'#mpz_panel .mpz-head{padding:1vh 1.6vh;border-radius:1.4vh 1.4vh 0 0;}',
'#mpz_panel .mpz-title{font-size:2.1vh;}',
'#mpz_panel .mpz-body{padding:1.4vh 1.6vh;}',
'#mpz_toasts{position:absolute;right:1.6vh;top:15.5vh;width:46vh;z-index:88000;display:flex;flex-direction:column;}',
'#mpz_rep{position:absolute;left:0;top:0;width:100vw;height:100vh;z-index:90500;display:flex;align-items:center;justify-content:center;background-color:rgba(18,32,22,0.62);}',
'#mpz_rep .mpz-win{width:100vh;height:auto;}',
'#mpz_rep .mpz-body{flex:0 0 auto;}',
'.mpz-area{font-family:inherit;display:block;width:100%;box-sizing:border-box;height:20vh;padding:1vh 1.2vh;margin:1.2vh 0 1.4vh 0;resize:none;line-height:2.6vh;}',
'.mpz-ok2{background-color:#cfe3b9;color:#3d5a2a;}',
'.mpz-warn2{background-color:#f3d9b0;color:#7a4d12;}',
'.mpz-safe{background-color:#dfeccf;color:#3d5a2a;border-radius:1vh;padding:1vh 1.6vh;margin-bottom:1.4vh;font-size:1.7vh;}',
'.mpz-tick{display:flex;flex-direction:row;align-items:flex-start;margin-bottom:1.6vh;}',
'.mpz-tickbox{width:2.6vh;height:2.6vh;line-height:2.4vh;flex:0 0 auto;text-align:center;font-weight:bold;border-radius:0.6vh;border:0.25vh solid #8a765c;background-color:#fffaf0;margin-right:1.2vh;}',
'.mpz-tickbox.mpz-on{background-color:#556b3f;border-color:#556b3f;color:#fbf1da;}',
'.mpz-tick .mpz-grow{flex:1 1 0;}',
'.mpz-toast{background-color:rgba(251,241,218,0.95);color:#5b4633;border-radius:1.2vh;border:0.25vh solid #e4d3a8;padding:0.9vh 1.3vh;margin-bottom:0.8vh;font-size:1.8vh;}'
].join('\n');

// ---------------------------------------------------------------- chat (the same lines in the lobby and in the zoo's panel)
function two(n) { return (n < 10 ? '0' : '') + n; }
function chatBox() {
  var lines = h('div', 'mpz-lines');
  var inp = input(T('Écrire un message…', 'Write a message…'), 300);
  inp.className += ' mpz-grow';
  inp.style.marginRight = '1vh';
  function say() { var v = inp.value.replace(/^\s+|\s+$/g, ''); if (v) send('chat', v); inp.value = ''; }
  onEnter(inp, say);
  var box = h('div', 'mpz-chat', null, lines, h('div', 'mpz-row', null, inp, btn('', T('Envoyer', 'Send'), say)));
  lists.push(lines);
  return box;
}
function addLine(c) {
  var d = new Date(), time = two(d.getHours()) + ':' + two(d.getMinutes());
  lists.forEach(function (l) {
    var e = c.kind === 'sys' ? h('div', 'mpz-line mpz-sys', null, h('span', 'mpz-t', time), h('span', 'mpz-x2', c.text))
      : h('div', 'mpz-line', null, h('span', 'mpz-t', time), h('span', 'mpz-n' + (c.me ? ' mpz-me' : ''), c.name + ' :'), h('span', 'mpz-x2', c.text));
    l.appendChild(e);
    while (l.children.length > 100) l.removeChild(l.children[0]);
    l.scrollTop = l.scrollHeight;
  });
  if (S.where === 'game' && !panelOpen) {
    if (!c.me) { unread++; toast(c.kind === 'sys' ? c.text : c.name + ' : ' + c.text); }
    paint();
  }
}
function bottom() { lists.forEach(function (l) { l.scrollTop = l.scrollHeight; }); }
function toast(text) {
  var e = h('div', 'mpz-toast', text.length > 110 ? text.slice(0, 110) + '…' : text);
  toasts.appendChild(e);
  while (toasts.children.length > 4) toasts.removeChild(toasts.children[0]);
  setTimeout(function () { if (e.parentNode) e.parentNode.removeChild(e); }, 7000);
}

// closes what is open of the window or the panel -> whether there was something to close
function shut() {
  var game = S.where === 'game', was = game ? panelOpen && !!S.role : opened;
  if (game) { panelOpen = false; if (was) send('panel', '0'); } else { opened = false; if (was) send('shut'); }
  if (rep.open) { repShut(); return true; }
  if (document.activeElement && document.activeElement.blur) document.activeElement.blur();   // (or the keys would still go to a hidden field)
  paint();
  return was;
}
// Escape, also while something is being typed; the game's own Escape is held by lobby.lua meanwhile
window.addEventListener('keydown', function (ev) { if (ev.keyCode === 27 && shut()) { ev.stopPropagation(); ev.preventDefault(); } }, true);

// ---------------------------------------------------------------- the menu
var root = h('div'); root.id = 'mpz_root';
var tabHost = h('div', 'mpz-tab', T('Héberger une partie', 'Host a game'));
var tabJoin = h('div', 'mpz-tab', T('Rejoindre une partie', 'Join a game'));
tabHost.addEventListener('click', function () { tab = 'host'; paint(); });
tabJoin.addEventListener('click', function () { tab = 'join'; paint(); });
var tabs = h('div', 'mpz-row', null, tabHost, tabJoin);
var nameIn = input(T('Votre pseudo', 'Your name'), 24);
nameIn.style.width = '26vh';
function sayName() { var v = nameIn.value.replace(/^\s+|\s+$/g, ''); if (v && v !== S.name) send('name', v); }
nameIn.addEventListener('focus', function () { typing.name = true; });
nameIn.addEventListener('blur', function () { typing.name = false; sayName(); });
onEnter(nameIn, function () { nameIn.blur(); });
var closeX = h('div', 'mpz-x', '×');
closeX.addEventListener('click', shut);
var headVer = h('div', 'mpz-small');   // the installed version of the mod: every player needs the same
var head = h('div', 'mpz-head', null, h('div', 'mpz-title', 'MPZoo – ' + T('Multijoueur', 'Multiplayer')), headVer, tabs, h('div', 'mpz-grow'),
  h('div', 'mpz-small', T('Pseudo', 'Player name')), (function () { nameIn.style.marginLeft = '1vh'; return nameIn; })(), closeX);
var err = h('div', 'mpz-err'); var note = h('div', 'mpz-err');

// host tab: the savegames
var filterIn = input(T('Filtrer les sauvegardes…', 'Filter savegames…'), 40);
filterIn.style.width = '32vh';
filterIn.addEventListener('input', function () { filter = filterIn.value.toLowerCase(); paintSaves(); });
var grid = h('div', 'mpz-grid');
var hostPass = input(T('aucun', 'none'), 60);
hostPass.style.width = '24vh'; hostPass.style.marginRight = '2vh';
hostPass.addEventListener('input', function () { typing.hostpass = true; });
var pHost = h('div', 'mpz-col mpz-grow', null,
  h('div', 'mpz-row', null, h('div', 'mpz-h mpz-grow', T('Choisissez la sauvegarde à partager', 'Choose the savegame to share')), (function () { var l = h('div', 'mpz-small mpz-mut', T('Mot de passe (facultatif)', 'Password (optional)')); l.style.marginRight = '1vh'; return l; })(), hostPass,
    (function () { var l = h('div', 'mpz-small mpz-mut', T('Filtrer', 'Filter')); l.style.marginRight = '1vh'; return l; })(), filterIn),
  h('div', 'mpz-mut mpz-small', T('Les autres joueurs n\'ont pas besoin de cette sauvegarde : votre zoo leur est envoyé au lancement. Un zoo de franchise ou de carrière s\'ouvre en défi ou en bac à sable, comme dans le menu du jeu.',
    'The other players do not need this savegame: your zoo is sent to them at the start. A franchise or career zoo opens as a challenge or a sandbox, as in the game\'s menu.')),
  grid);
pHost.style.overflow = 'hidden';
function modeName(m) {
  return ({ Sandbox: T('Bac à sable', 'Sandbox'), Challenge: T('Défi', 'Challenge'), Franchise: T('Franchise', 'Franchise'),
    ScenarioCareer: T('Carrière', 'Career'), ScenarioChallenge: T('Défi de scénario', 'Scenario challenge') })[m] || m;
}
function paintSaves() {
  while (grid.firstChild) grid.removeChild(grid.firstChild);
  var n = 0;
  saves.forEach(function (s) {
    var name = s.park || s.save || ('#' + s.i);
    if (filter && (name + ' ' + s.save).toLowerCase().indexOf(filter) < 0) return;
    n++;
    var tile = h('div', 'mpz-tile', null, h('div', 'mpz-name', name),
      h('div', 'mpz-mut mpz-small', (s.save && s.save !== name ? s.save + ' · ' : '') + s.date),
      h('div', 'mpz-small', modeName(s.mode) + ' · ' + s.animals + T(' animaux · ', ' animals · ') + s.guests + T(' visiteurs', ' guests')));
    var as = s.as || [];
    if (!as.length) tile.appendChild(btn('mpz-off', T('Héberger', 'Host'), function () { }));
    as.forEach(function (m) {
      var label = as.length === 1 && m === s.mode ? T('Héberger', 'Host') : m === 'ScenarioCareer' ? T('Héberger la carrière', 'Host the career') : m === 'Challenge' ? T('Héberger en défi', 'Host as a challenge') : T('Héberger en bac à sable', 'Host as a sandbox');
      tile.appendChild(btn(m !== as[0] ? 'mpz-sec' : '', label, function () { send('host', String(s.i), hostPass.value.replace(/^\s+|\s+$/g, ''), m); }));
    });
    grid.appendChild(tile);
  });
  if (!n) grid.appendChild(h('div', 'mpz-mut', saves.length ? T('Aucune sauvegarde ne correspond.', 'No savegame matches.')
    : T('Aucune sauvegarde trouvée. Créez un zoo en bac à sable et sauvegardez-le pour pouvoir l\'héberger.', 'No savegame found. Create a sandbox zoo and save it to host it.')));
}

// join tab
var addrIn = input('192.168.1.20:47800  ou  steam:7656…', 200), passIn = input(T('seulement si l\'hôte en a mis un', 'only if the host set one'), 60);
addrIn.style.width = passIn.style.width = '60vh';
function join() { var v = addrIn.value.replace(/\s/g, ''); if (v) send('join', v, passIn.value); }
onEnter(addrIn, join); onEnter(passIn, join);
addrIn.addEventListener('input', function () { typing.addr = true; });
var pJoin = h('div', 'mpz-col', null,
  h('div', 'mpz-h', T('Rejoindre une partie', 'Join a game')),
  h('div', 'mpz-mut', T('Entrez l\'adresse que l\'hôte vous a donnée. Il ouvre d\'abord un salon, puis lance la partie quand tout le monde est là.',
    'Enter the address the host gave you. The host first opens a lobby, then starts the game when everybody is here.')),
  h('div', 'mpz-small', T('Adresse de l\'hôte (exemple : 192.168.1.20 ou 192.168.1.20:47800), ou son code Steam (steam:…)', 'Host address (example: 192.168.1.20 or 192.168.1.20:47800), or their Steam code (steam:…)')), addrIn,
  h('div', 'mpz-small', T('Mot de passe (seulement si l\'hôte en a mis un)', 'Password (only if the host set one)')), passIn,
  h('div', 'mpz-row', null, btn('', T('Rejoindre', 'Join'), join)),
  h('div', 'mpz-mut mpz-small', T('Avec Steam, vous pouvez aussi rejoindre un ami depuis votre liste d\'amis (« Rejoindre la partie ») ou accepter son invitation.',
    'With Steam, you can also join a friend from your friends list ("Join Game") or accept their invitation.')));
[1, 2, 4, 6, 7].forEach(function (i) { pJoin.children[i].style.marginTop = '1.6vh'; });
pJoin.children[2].style.marginTop = pJoin.children[4].style.marginTop = '2.4vh';

// lobby
var lobTitle = h('div', 'mpz-h'), lobInfo = h('div', 'mpz-box'), lobPlayers = h('div', 'mpz-box'), lobHint = h('div', 'mpz-mut mpz-small');
var bStart = btn('', T('Lancer la partie', 'Start the game'), function () { send('start'); });
var bInvite = btn('mpz-sec', T('Inviter des amis Steam', 'Invite Steam friends'), function () { send('invite'); });
var bReady = btn('', '', function () { send('ready', S.ready ? '0' : '1'); });
var bLeave = btn('mpz-sec', '', function () { send('leave'); });
var lobLeft = h('div', 'mpz-col', null, lobTitle, lobInfo, lobPlayers, lobHint, h('div', 'mpz-grow'), h('div', 'mpz-row', null, bStart, bReady, bInvite, bLeave));
lobLeft.style.width = '78vh'; lobLeft.style.marginRight = '2.4vh';
var lobChat = chatBox();
var pLobby = h('div', 'mpz-row mpz-grow', null, lobLeft, h('div', 'mpz-col mpz-grow', null, h('div', 'mpz-h', T('Discussion', 'Chat')), lobChat));
pLobby.style.alignItems = 'stretch'; pLobby.style.overflow = 'hidden';
pLobby.children[1].style.overflow = 'hidden';

// connecting / starting
var waitText = h('div', 'mpz-h'), waitSub = h('div', 'mpz-mut');
var bCancel = btn('mpz-sec', '', function () { send('leave'); });
var pWait = h('div', 'mpz-col', null, waitText, waitSub, h('div', 'mpz-row', null, bCancel));
pWait.children[2].style.marginTop = '2.4vh';

var body = h('div', 'mpz-body', null, note, err, pHost, pJoin, pLobby, pWait);
root.appendChild(h('div', 'mpz-win', null, head, body));

function playersInto(box, title) {
  while (box.firstChild) box.removeChild(box.firstChild);
  box.appendChild(h('div', 'mpz-small mpz-mut', title + ' (' + S.players.length + ')'));
  S.players.forEach(function (p) {
    var r = h('div', 'mpz-row', null, h('div', 'mpz-name', p.name));
    r.style.marginTop = '0.8vh';
    if (p.host) r.appendChild(h('span', 'mpz-tag', T('hôte', 'host')));
    if (p.me) r.appendChild(h('span', 'mpz-tag', T('vous', 'you')));
    if (!p.host && S.phase.indexOf('lobby') === 0) r.appendChild(h('span', 'mpz-tag ' + (p.ready ? 'mpz-ok' : 'mpz-no'), p.ready ? T('prêt', 'ready') : T('pas prêt', 'not ready')));
    var inZoo = S.phase === 'game' && !p.me && p.up !== false;
    if (inZoo && p.st === 'p') r.appendChild(h('span', 'mpz-tag mpz-ok', T('dans le zoo', 'in the zoo')));
    if (inZoo && p.st === 'l') r.appendChild(h('span', 'mpz-tag', T('charge le zoo…', 'loading the zoo…')));
    if (inZoo && p.st === 'h') r.appendChild(h('span', 'mpz-tag', T('dans le hub', 'in the hub')));
    if (inZoo && p.st === 's') r.appendChild(h('span', 'mpz-tag mpz-no', T('ne répond plus', 'not responding')));
    if (inZoo && p.st === 'u') r.appendChild(h('span', 'mpz-tag mpz-no', T('inconnu', 'unknown')));
    if (!p.me && p.up === false) r.appendChild(h('span', 'mpz-tag mpz-no', T('connexion perdue', 'connection lost')));
    box.appendChild(r);
  });
  if (S.role === 'host' && S.phase === 'lobbyHost') box.appendChild(h('div', 'mpz-mut mpz-small', S.players.length < 2 ? T('En attente des autres joueurs (8 invités au plus)…', 'Waiting for the other players (8 guests at most)…') : T('D\'autres joueurs peuvent encore rejoindre (8 invités au plus).', 'More players can still join (8 guests at most).')));
}

// ---------------------------------------------------------------- in a zoo: button, panel, messages
var badge = h('span', 'mpz-badge');
var tog = h('div', null, null, h('span', null, 'MPZoo'), badge); tog.id = 'mpz_tog';
tog.addEventListener('click', function () { panelOpen = !panelOpen; if (panelOpen) unread = 0; send('panel', panelOpen ? '1' : '0'); paint(); bottom(); });
var panTitle = h('div', 'mpz-title mpz-grow'), panPlayers = h('div', 'mpz-box'), panState = h('div', 'mpz-small mpz-mut');
var panX = h('div', 'mpz-x', '×');
panX.addEventListener('click', shut);
var bResync = btn('mpz-sec', T('Resynchroniser', 'Resynchronise'), function (ev, b) {
  send('resync'); off(b, true); setTimeout(function () { off(b, false); }, 120000);
});
var bInvite2 = btn('mpz-sec', T('Inviter', 'Invite'), function () { send('invite'); });
var quitArmed = 0;
var bStopWait = btn('mpz-sec', T('Ne plus attendre', 'Stop waiting'), function () { send('stopwait'); });
bStopWait.className += ' mpz-small';
var bReport = btn('mpz-sec', T('Signaler un problème', 'Report a problem'), function (ev, b) {
  send('report');
});
bReport.className += ' mpz-small';
var bQuit = btn('mpz-warn', '', function () {
  if (Date.now() - quitArmed < 4000) { quitArmed = 0; send('leave'); }
  else { quitArmed = Date.now(); paint(); setTimeout(paint, 4100); }
});
bResync.className += ' mpz-small'; bInvite2.className += ' mpz-small'; bQuit.className += ' mpz-small';
var panBtns = h('div', 'mpz-row', null, bResync, bInvite2, bStopWait, h('div', 'mpz-grow'), bQuit);
panBtns.style.marginBottom = '0.8vh';
var panBtns2 = h('div', 'mpz-row', null, bReport);
panBtns2.style.marginBottom = '1.2vh'; bQuit.style.marginRight = '0';
var panel = h('div', null, null, h('div', 'mpz-head', null, panTitle, panX), h('div', 'mpz-body', null, panPlayers, panState, panBtns, panBtns2, chatBox()));
panel.id = 'mpz_panel';
panState.style.marginBottom = '1.2vh';
var toasts = h('div'); toasts.id = 'mpz_toasts';

// ---------------------------------------------------------------- "Report a problem", over the game (report.lua says what it is in)
var rep = { open: false, step: 'write', agree: false };
var repRoot = h('div'); repRoot.id = 'mpz_rep';
var repText = h('textarea', 'mpz-in mpz-area');
repText.maxLength = 3000;
['keydown', 'keyup', 'keypress'].forEach(function (n) { repText.addEventListener(n, function (ev) { ev.stopPropagation(); }); });
var repAsk = h('div', null, T('Que s\'est-il passé ? Dites ce que vous faisiez juste avant, et ce que les autres joueurs ont vu.', 'What happened? Say what you were doing just before, and what the other players saw.'));
var repSay = h('div', 'mpz-box');
var repSafe = h('div', 'mpz-safe', T('Toutes les données envoyées sont automatiquement anonymisées : adresses IP, identifiants Steam, noms de compte, noms des joueurs, nom du zoo et discussion sont retirés avant l\'envoi.',
  'All the data sent is anonymised automatically: IP addresses, Steam IDs, account names, players\' names, the zoo\'s name and the chat are taken out before it is sent.'));
var repBox = h('div', 'mpz-tickbox');
var repTick = h('div', 'mpz-tick', null, repBox, h('div', 'mpz-grow mpz-small', T('J\'accepte que ce rapport soit public : sur GitHub, tout le monde pourra lire mon message, et télécharger les journaux anonymisés de tous les joueurs pendant 60 jours. Je n\'y écris rien de personnel.',
  'I agree that this report is public: on GitHub, anyone will be able to read my message, and to download every player\'s anonymised logs for 60 days. I write nothing personal in it.')));
repTick.addEventListener('click', function () { rep.agree = !rep.agree; repPaint(); });
var repSend = btn('', T('Envoyer le rapport', 'Send the report'), function () { if (rep.agree && rep.step === 'write') { repText.blur(); send('reportsend', repText.value.replace(/[\u001e\u001f]/g, ' ')); } });
var repClose = btn('mpz-sec', '', repShut);
var repX = h('div', 'mpz-x', '×');
repX.addEventListener('click', repShut);
repRoot.appendChild(h('div', 'mpz-win', null, h('div', 'mpz-head', null, h('div', 'mpz-title mpz-grow', T('Signaler un problème', 'Report a problem')), repX),
  h('div', 'mpz-body', null, repAsk, repText, repSay, repSafe, repTick, h('div', 'mpz-row', null, repSend, h('div', 'mpz-grow'), repClose))));
repClose.style.marginRight = '0';
function repPaint() {
  var w = rep.step === 'write';
  show(repRoot, rep.open);
  show(repAsk, w); show(repText, w); show(repSafe, w); show(repTick, w); show(repSend, w);
  repBox.className = 'mpz-tickbox' + (rep.agree ? ' mpz-on' : ''); repBox.textContent = rep.agree ? '✓' : '';
  off(repSend, !rep.agree);
  repSay.textContent = rep.text || '';
  repSay.className = 'mpz-box' + (rep.kind === 'ok' ? ' mpz-ok2' : rep.kind === 'warn' ? ' mpz-warn2' : rep.kind === 'err' ? ' mpz-err' : '');
  repClose.textContent = w ? T('Annuler', 'Cancel') : T('Fermer', 'Close');
}
function repShut() {
  if (!rep.open) return;
  rep.open = false; rep.agree = false; repText.blur(); send('reportshut'); repPaint();
}

// ---------------------------------------------------------------- everything shown according to the state
function linkText() {
  if (S.link === 'saving' || S.link === 'sending') return T('Envoi du zoo aux autres joueurs…', 'Sending the zoo to the other players…');
  if (S.link === 'waiting for guest') return T('Les autres joueurs chargent le zoo…', 'The other players are loading the zoo…');
  if (S.link === 'receiving') return T('Réception du zoo de l\'hôte…', 'Receiving the host\'s zoo…');
  if (S.link === 'loading') return T('Chargement du zoo de l\'hôte…', 'Loading the host\'s zoo…');
  if (!S.up) return S.role === 'host' ? T('Aucun joueur connecté : en attente.', 'No player connected: waiting.') : T('Connexion à l\'hôte perdue : nouvelle tentative…', 'Connection to the host lost: trying again…');
  return S.session ? T('Connecté : le zoo est partagé.', 'Connected: the zoo is shared.') : T('Connecté.', 'Connected.');
}
function paint() {
  var game = S.where === 'game', ph = S.phase, lobby = ph === 'lobbyHost' || ph === 'lobbyGuest', host = S.role === 'host';
  var wasRoot = root.style.display !== 'none';
  show(root, opened && !game);
  if (!wasRoot && opened && !game) setTimeout(bottom, 50);
  show(tog, game && !!S.role); show(panel, game && !!S.role && panelOpen); show(toasts, game && !panelOpen);
  show(badge, unread > 0); badge.textContent = String(unread);
  show(tabs, ph === 'none'); show(pHost, ph === 'none' && tab === 'host'); show(pJoin, ph === 'none' && tab === 'join');
  tabHost.className = 'mpz-tab' + (tab === 'host' ? ' mpz-on' : ''); tabJoin.className = 'mpz-tab' + (tab === 'join' ? ' mpz-on' : '');
  show(pLobby, lobby); show(pWait, !lobby && ph !== 'none');
  headVer.textContent = S.version ? 'v' + S.version : ''; headVer.style.marginRight = '3vh';
  err.textContent = S.error; show(err, !!S.error);
  note.textContent = S.notice || ''; show(note, !!S.notice && !S.error);
  if (!typing.name && nameIn.value !== S.name) nameIn.value = S.name;
  if (!typing.addr && !addrIn.value) addrIn.value = S.clip || S.last || '';
  if (!typing.hostpass && hostPass.value !== S.hostpass) hostPass.value = S.hostpass || '';
  if (S.error !== shownErr) { shownErr = S.error; if (S.error && ph === 'none' && S.error.indexOf(T('mot de passe', 'password')) >= 0) tab = 'join'; }
  var port = S.port !== 47800 ? ':' + S.port : '';
  if (lobby) {
    lobTitle.textContent = host ? T('Votre salon', 'Your lobby') : T('Dans le salon de ', 'In the lobby of ') + ((S.players[0] && S.players[0].host && S.players[0].name) || T('l\'hôte', 'the host'));
    while (lobInfo.firstChild) lobInfo.removeChild(lobInfo.firstChild);
    if (host) {
      lobInfo.appendChild(h('div', 'mpz-small mpz-mut', T('Adresse à donner aux autres joueurs', 'Address to give to the other players')));
      lobInfo.appendChild(h('div', 'mpz-addr', S.addrs.length ? S.addrs[0] + port : T('aucun réseau', 'no network')));
      if (S.addrs.length > 1) lobInfo.appendChild(h('div', 'mpz-small mpz-mut', T('Autres réseaux (VPN…) : ', 'Other networks (VPN…): ') + S.addrs.slice(1, 4).map(function (a) { return a + port; }).join(', ')));
      if (S.steamid) lobInfo.appendChild(h('div', 'mpz-small', T('Par Steam, sans adresse ni port : « Inviter des amis Steam », ou donnez le code ', 'Through Steam, with no address or port: "Invite Steam friends", or give the code ') + 'steam:' + S.steamid));
      lobInfo.appendChild(h('div', 'mpz-small', T('Zoo : ', 'Zoo: ') + S.save + ' · ' + (S.hostpass ? T('mot de passe demandé', 'password required') : T('sans mot de passe', 'no password'))));
      lobHint.textContent = T('Même réseau local : l\'adresse suffit. Par Internet : redirigez le port TCP ' + S.port + ' de votre box vers ce PC, ou utilisez tous les deux un réseau privé (Hamachi, ZeroTier, Radmin VPN…).',
        'Same local network: the address is enough. Over the Internet: forward TCP port ' + S.port + ' of your router to this PC, or both use a private network (Hamachi, ZeroTier, Radmin VPN…).');
    } else {
      lobInfo.appendChild(h('div', 'mpz-small mpz-mut', T('Zoo de l\'hôte', 'The host\'s zoo')));
      lobInfo.appendChild(h('div', 'mpz-addr', S.save || '…'));
      lobInfo.appendChild(h('div', 'mpz-small', T('Il vous sera envoyé au lancement : rien à télécharger avant.', 'It will be sent to you at the start: nothing to download before.')));
      lobHint.textContent = T('Cliquez « Prêt » : l\'hôte lance ensuite la partie, et le zoo se charge tout seul chez vous.', 'Click "Ready": the host then starts the game, and the zoo loads by itself on your side.');
    }
    playersInto(lobPlayers, T('Joueurs', 'Players'));
    var guests = S.players.filter(function (p) { return !p.host; }), guest = guests[0];
    var notReady = guests.filter(function (p) { return !p.ready; }).length;
    show(bStart, host); show(bInvite, host && S.steam); show(bReady, !host);
    off(bStart, notReady > 0);
    bStart.textContent = guest ? T('Lancer la partie', 'Start the game') : T('Lancer la partie seul', 'Start the game alone');
    bReady.textContent = S.ready ? T('✓ Prêt (annuler)', '✓ Ready (cancel)') : T('Je suis prêt', 'I am ready');
    bReady.className = 'mpz-btn' + (S.ready ? ' mpz-sec' : '');
    bLeave.textContent = host ? T('Fermer le salon', 'Close the lobby') : T('Quitter le salon', 'Leave the lobby');
  } else if (ph !== 'none') {
    if (ph === 'legacy') {
      waitText.textContent = host ? T('Vous hébergez une partie', 'You are hosting a game') : T('Vous rejoignez ', 'You are joining ') + (S.peer || '');
      waitSub.textContent = T('Session lancée par la configuration du mod. ', 'Session started by the mod\'s configuration. ') + linkText();
      bCancel.textContent = T('Arrêter le multijoueur', 'Stop multiplayer');
    } else if (ph === 'connecting') {
      waitText.textContent = T('Connexion à ', 'Connecting to ') + (S.peer || '') + '…';
      waitSub.textContent = T('L\'hôte doit avoir ouvert son salon.', 'The host must have opened their lobby.');
      bCancel.textContent = T('Annuler', 'Cancel');
    } else {
      waitText.textContent = host ? T('Chargement de votre zoo…', 'Loading your zoo…') : T('L\'hôte lance la partie', 'The host starts the game');
      waitSub.textContent = host ? '' : T('Restez sur le menu principal : le zoo de l\'hôte arrive et se charge tout seul (20 à 40 secondes). ', 'Stay on the main menu: the host\'s zoo arrives and loads by itself (20 to 40 seconds). ') + linkText();
      bCancel.textContent = T('Quitter la partie', 'Leave the game');
    }
  }
  if (game && S.role) {
    panTitle.textContent = 'MPZoo · ' + (host ? T('vous hébergez', 'you host') : T('invité', 'guest')) + ' · v' + S.version;
    playersInto(panPlayers, T('Joueurs', 'Players'));
    panState.textContent = S.wait || linkText();
    show(bStopWait, host && !!S.wait && !S.waitplay);
    show(bResync, true); show(bInvite2, host && S.steam);
    bQuit.textContent = Date.now() - quitArmed < 4000 ? T('Confirmer ?', 'Confirm?') : T('Quitter', 'Leave');
  }
}

// ---------------------------------------------------------------- the card of the main menu
function all(c) { var r = [c], a = c.querySelectorAll('*'); for (var i = 0; i < a.length; i++) r.push(a[i]); return r; }
function lit(c, on) {
  all(c).forEach(function (e) {
    if (typeof e.className !== 'string' || e.className.indexOf('HomeButtons') < 0) return;
    var s = e.className.replace(/\s+(hover|focused)(?=\s|$)/g, '');
    e.className = on ? s + ' hover focused' : s;
  });
}
var cardFast = 0;   // looked for often until it is there the first time
function card() {
  try {
    if (document.getElementById('mpzoo_card')) return;
    var boxes = document.querySelectorAll('.HomeButtons_root .HomeButtons_buttonsHBox');
    var box = boxes[boxes.length - 1]; if (!box) return;
    var src = box.querySelector('.sandbox'); if (!src) return;
    var c = src.cloneNode(true); c.id = 'mpzoo_card';
    lit(c, false);
    var e = c.querySelector('.ImageButton_label'); if (e) e.textContent = T('Multijoueur', 'Multiplayer');
    e = c.querySelector('.ImageButton_subLabel'); if (e) e.textContent = T('Jouez à plusieurs dans le même zoo avec MPZoo !', 'Play together in the same zoo with MPZoo!');
    e = c.querySelector('.ImageButton_image'); if (e) e.style.backgroundImage = 'url(img/Frontend/Textures/HomeButton_Background_Career.png)';
    e = c.querySelector('.ImageButton_labelIcon'); if (e) e.style.backgroundImage = 'url(img/icons/Icon_Platform_PC.svg)';
    c.addEventListener('mouseenter', function () { lit(c, true); });
    c.addEventListener('mouseleave', function () { lit(c, false); });
    c.addEventListener('click', function () { lit(c, false); MPZ.open(); });
    box.appendChild(c);
    if (cardFast) { clearInterval(cardFast); cardFast = 0; }
    send('card');
  } catch (ex) { }
}

window.MPZ = {
  set: function (s) { var k; for (k in s) S[k] = s[k]; if (s.fr !== undefined) FR = !!s.fr; paint(); },
  saves: function (l) { saves = l || []; paintSaves(); },
  chat: function (c) { addLine(c); },
  close: shut,
  report: function (r) {
    var was = rep.open;
    for (var k in r) rep[k] = r[k];
    if (rep.step === 'over' && rep.kind === 'ok') repText.value = '';   // (kept until then: closed by mistake, it is still there)
    if (!was && rep.open) rep.agree = false;
    repPaint();
    if (!was && rep.open && rep.step === 'write') setTimeout(function () { repText.focus(); }, 50);
  },
  open: function (keep) { opened = true; send('open', keep ? 'keep' : ''); paint(); }
};
var st = document.createElement('style'); st.textContent = css; document.head.appendChild(st);
document.body.appendChild(root); document.body.appendChild(tog); document.body.appendChild(panel); document.body.appendChild(toasts); document.body.appendChild(repRoot);
repPaint(); paint(); paintSaves();
cardFast = setInterval(card, 50); card(); setInterval(card, 500);
send('hello');
return 'installed';
})()]==]
end
