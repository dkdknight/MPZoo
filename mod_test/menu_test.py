"""Checks of the main-menu multiplayer dialog (dev/menu.lua) without the game: address reading, the three states of
the dialog, what each button does. Run: python menu_test.py"""
import os, sys, lupa
HERE = os.path.dirname(os.path.abspath(__file__))
L = lupa.LuaRuntime(unpack_returned_tuples=True)
L.execute('''
api = { localisation = { GetLocalisedText = function(k) return k == "Cancel" and "Annuler" or "" end } }
CLIP, ADDRS, LOGS, WRITTEN = "", "192.168.0.10,25.1.2.3,127.0.0.1", {}, nil
local cur = ""
MPZ = { log = function(s) LOGS[#LOGS + 1] = s end, tConfig = { port = 47800, password = "pw" },
  N = { text = function(k) cur = (k == 2) and CLIP or ADDRS return #cur end,
        text_word = function(i) local s = cur:sub(i * 8 + 1, i * 8 + 8) s = s .. string.rep("\\0", 8 - #s) return (string.unpack("<i8", s)) end,
        file_write = function(n, s) WRITTEN = s return 1 end },
  Link = { Start = function(r, p, n, pw) MPZ.Link.sRole, MPZ.Link.sPeer, MPZ.Link.nPort, MPZ.Link.sPw = r, p, n, pw return "started" end,
           Stop = function() MPZ.Link.sRole = nil return "stopped" end } }
HUD = { uiHUD = { ConnectionErrorSetFrontendHome = function() HOME = (HOME or 0) + 1 end },
        RunPrompt = function(self, d, cb) self.d, self.cb = d, cb end }
''')
L.execute(open(os.path.join(HERE, 'dev', 'menu.lua'), encoding='utf8').read().replace('return "menu ready"', ''))
ok = n = 0
def check(name, cond, info=''):
    global ok, n; n += 1; ok += bool(cond); print(('PASS ' if cond else 'FAIL ') + name + ('' if cond else '   ' + str(info)))
A = L.eval('function(s) local h, p = MPZ.Menu.Address(s) return tostring(h) .. "/" .. tostring(p) end')
for s, want in (('192.168.1.20', '192.168.1.20/nil'), (' 10.0.0.5:47811 ', '10.0.0.5/47811'), ('my-pc.example.org', 'my-pc.example.org/nil'),
                ('300.1.1.1', 'nil/nil'), ('1.2.3', 'nil/nil'), ('hello', 'nil/nil'), ('a b.c', 'nil/nil'), ('1.2.3.4:99999', 'nil/nil'),
                ('https://x.y', 'nil/nil'), ('', 'nil/nil'), ('..', 'nil/nil')):
    check('adresse %r' % s, A(s) == want, A(s))
check('adresses de ce PC : reseau local d\'abord, pas de boucle locale', L.eval('table.concat(MPZ.Menu.MyAddresses(), ",")') == '192.168.0.10,25.1.2.3')
ids = L.eval('function() local d = MPZ.Menu.Data() local t = {} for _, it in ipairs(d.items) do t[#t + 1] = it.id end return table.concat(t, " "), d.label, d.header end')
def press(i): L.eval('function(i) HUD.cb(nil, i) MPZ.Menu.hudAgain = nil end')(i)
def opened(): L.execute('GO = nil MPZ.Menu.Open(HUD, function() GO = true end)')
i, lab, head = ids()
check('seul : jouer seul, heberger, fermer', i == 'mpz_solo mpz_host mpz_close', i)
check('texte en francais, sans crochets', 'Jouez' in lab and 'Multijoueur' in head and lab.count('[') == 1, lab)
check('sans adresse : explique comment rejoindre', 'Ctrl+C' in lab)
L.execute('CLIP = "192.168.0.11"'); i, lab, _ = ids()
check('adresse copiee : bouton rejoindre', i == 'mpz_solo mpz_host mpz_join1 mpz_close' and 'Ctrl+C' not in lab, i)
L.execute('CLIP = "un texte quelconque" MPZ.tConfig.last = "10.1.1.1:5000" MPZ.tConfig.peer = "10.2.2.2"'); i, _, _ = ids()
check('presse-papiers ignore s\'il n\'est pas une adresse ; derniere adresse et celle du launcher', i == 'mpz_solo mpz_host mpz_join1 mpz_join2 mpz_close', i)
opened(); press('mpz_solo'); check('jouer seul : ouvre le bac a sable, pas de lien', L.eval('GO') and L.eval('MPZ.Link.sRole') is None)
opened(); press('mpz_close'); check('fermer : retour aux cartes, pas de bac a sable', not L.eval('GO') and L.eval('HOME') == 1)
opened(); press('mpz_join1')
check('rejoindre : invite de la derniere adresse, port et mot de passe', L.eval('MPZ.Link.sRole .. " " .. MPZ.Link.sPeer .. " " .. MPZ.Link.nPort .. " " .. MPZ.Link.sPw') == 'guest 10.1.1.1 5000 pw')
check('rejoindre : adresse gardee dans config.lua', 'last = "10.1.1.1:5000"' in (L.eval('WRITTEN') or '') and 'role' not in L.eval('WRITTEN'), L.eval('WRITTEN'))
i, lab, _ = ids(); check('invite : quitter, fermer', i == 'mpz_stop mpz_close' and '10.1.1.1' in lab, i)
opened(); press('mpz_stop'); check('quitter : lien arrete', L.eval('MPZ.Link.sRole') is None)
opened(); press('mpz_host'); check('heberger : hote sur le port', L.eval('MPZ.Link.sRole .. " " .. MPZ.Link.nPort') == 'host 47800')
i, lab, _ = ids(); check('hote : choisir un zoo, arreter, fermer ; adresse affichee', i == 'mpz_go mpz_stop mpz_close' and '192.168.0.10' in lab, lab)
opened(); press('mpz_go'); check('choisir un zoo : ouvre le bac a sable, reste hote', L.eval('GO') and L.eval('MPZ.Link.sRole') == 'host')
L.execute('MPZ.Link.Stop() CLIP = "" MPZ.tConfig.last = nil MPZ.tConfig.peer = nil')
idc = L.eval('function() local d = MPZ.Menu.Data(true) local t = {} for _, it in ipairs(d.items) do t[#t + 1] = it.id end return table.concat(t, " "), d.label end')
i, lab = idc(); check('carte, seul : heberger, fermer (pas de « jouer seul »)', i == 'mpz_host mpz_close', i)
L.execute('HOME = 0 GO = nil MPZ.Menu.Open(HUD, nil, true)'); press('mpz_close')
check('carte, fermer : rien d\'autre ne bouge', L.eval('HOME') == 0 and not L.eval('GO'))
L.execute('MPZ.Menu.Open(HUD, nil, true)'); L.eval('function() HUD.cb(nil, "mpz_host") end')()
check('carte, heberger : hote, fenetre rouverte en mode carte', L.eval('MPZ.Link.sRole') == 'host' and L.eval('MPZ.Menu.bAgainCard') is True and L.eval('MPZ.Menu.hudAgain ~= nil'))
L.execute('MPZ.Menu.hudAgain = nil'); i, lab = idc()
check('carte, hote : arreter, fermer ; dit de charger un zoo', i == 'mpz_stop mpz_close' and 'Reprendre' in lab and '192.168.0.10' in lab, lab)
ui = L.eval('dofile')(os.path.join(HERE, 'dev', 'ui.lua').replace('\\', '/'))
js = ui(True)
check('script de la fenetre : page du menu seulement, carte, objets du pont', "Frontend.html" in js and "mpzoo_card" in js and "window.MPZ = {" in js and "__mpzOut" in js
      and 'var FR = true' in js and js.count('(') == js.count(')') and js.count('{') == js.count('}') and js.count('[') == js.count(']'))
check('script de la fenetre : aucun texte du joueur mis en HTML', 'innerHTML' not in js and 'eval(' not in js and 'engine.' not in js)
L.execute('SET = nil MPZ.sBase = "%s/" MPZ.N.js_push = function() end MPZ.N.js_init = function() INIT = (INIT or 0) + 1 return 2 end MPZ.N.js_set = function(k, s) SET = k SETS = s return 1 end MPZ.Menu.nTick = 500 MPZ.Menu.Card()'
          % os.path.join(HERE, 'dev').replace('\\', '/'))
check('fenetre : rien tant que le menu principal n\'est pas la', L.eval('INIT') is None and L.eval('SET') is None)
L.execute('''WORLD, SWITCH = "loadingscreen", true
api.world = { GetActive = function() return WORLD end } api.game = { IsInWorldSwitch = function() return SWITCH end, GetEnvironment = function() return { RequireInterface = function() return { HasPendingParkLoad = function() return false end } end } end }
MPZ.Menu.hudHooked = HUD MPZ.Menu.nHookTick = 100 MPZ.Menu.Card() MPZ.Menu.nTick = 700 MPZ.Menu.Card()''')
check('fenetre : rien pendant un ecran de chargement', L.eval('INIT') is None and L.eval('SET') is None)
L.execute('WORLD, SWITCH = "startscreenglobe", false MPZ.Menu.nTick = 760 MPZ.Menu.Card()'); check('fenetre : ni juste apres, le jeu doit etre calme un moment', L.eval('INIT') is None)
L.execute('MPZ.Menu.nTick = 820 MPZ.Menu.Card() MPZ.Menu.nTick = 880 MPZ.Menu.Card()')
check('fenetre : script remis une seule fois a l\'interface', L.eval('INIT') == 1 and L.eval('SET') == 1 and L.eval('SETS') == js)
L.execute('ORIG = nil MPZ.Menu.fnOrig = function(h, m) ORIG = m end MPZ.Menu.bCard = false MPZ.Link.sRole = nil MPZ.Menu.OnMode(HUD, "sandbox")')
check('sans la carte : la carte Bac a sable ouvre encore la fenetre de secours', L.eval('ORIG') is None)
L.execute('MPZ.Menu.OnPage("hello") MPZ.Menu.OnPage("card") MPZ.Menu.OnMode(HUD, "sandbox")')
check('carte en place : la carte Bac a sable redevient celle du jeu', L.eval('ORIG') == 'sandbox' and L.eval('MPZ.Menu.bPage') is True)
L.execute('MPZ.tConfig.name = "Zoé" MPZ.Menu.Save()')
check('config.lua : le pseudo est garde', 'name = "Zoé"' in L.eval('WRITTEN'), L.eval('WRITTEN'))
# Escape: the menu's own way back and the zoo's, held while the window has something to close
L.execute('''local B = {} BACK, ZOO, CLOSES = 0, 0, true MPZ.Lobby = { Escape = function() return CLOSES end }
  local hud = { uiHUD = { RemoveListener = function() end, AddListener_Frontend_ModeSelect = function() return 1 end }, tUIListeners = { 1 }, OnFrontend_ModeSelect = function() end, GoBack = function() BACK = BACK + 1 end }
  package.loaded["StartScreen.Shared.BaseStartScreenMode"] = { GetCurrentMode = function() return { startScreenHUD = hud } end }
  local E = setmetatable({}, { __index = { _HandleCancelOrSettings = function() ZOO = ZOO + 1 end } }) api.world.GetScript = function() return { escapeHandler = E } end
  MPZ.Menu.hudHooked = nil MPZ.Menu.Hook() MPZ.Menu.HookZooEscape() MPZ.Menu.HookZooEscape()
  hud:GoBack() E:_HandleCancelOrSettings(true, true, true, false) R1 = BACK .. ZOO E:_HandleCancelOrSettings(true, true, true, true) R1 = R1 .. ZOO CLOSES = false hud:GoBack() E:_HandleCancelOrSettings(true, true, true, false) R2 = BACK .. ZOO''')
check('Echap : ferme la fenetre, le jeu ne recule pas ; sinon la touche est au jeu', L.eval('R1') == '001' and L.eval('R2') == '12', (L.eval('R1'), L.eval('R2')))
print('%d / %d reussis' % (ok, n)); sys.exit(0 if ok == n else 1)
