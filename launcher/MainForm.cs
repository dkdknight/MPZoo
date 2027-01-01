using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Forms;

namespace MPZoo
{
    static class Program
    {
        [STAThread]
        static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Theme.InitDpi();
            var args = Environment.GetCommandLineArgs();
            // Without a window, for scripts and for the tests of a release (exit code 0 = done, 1 = refused, reason in --result <file>):
            //   MPZoo.exe --install [game folder]      MPZoo.exe --uninstall [game folder]
            //   MPZoo.exe --config host|guest|solo [--peer address] [--port n] [--password text] [--game folder]
            Func<string, string> opt = name => { int k = Array.IndexOf(args, name); return k > 0 && k + 1 < args.Length && !args[k + 1].StartsWith("--") ? args[k + 1] : null; };
            //   MPZoo.exe --clear-session [--game folder]   what "Play" does to config.lua: no host / join order left in it
            if (Array.IndexOf(args, "--install") > 0 || Array.IndexOf(args, "--uninstall") > 0 || Array.IndexOf(args, "--config") > 0 || Array.IndexOf(args, "--clear-session") > 0)
            {
                string dir = opt("--install") ?? opt("--uninstall") ?? opt("--game") ?? Core.FindGame(), err = null;
                if (Array.IndexOf(args, "--uninstall") > 0) err = Core.Uninstall(dir);
                if (err == null && Array.IndexOf(args, "--install") > 0) err = Core.Install(dir);
                if (err == null && Array.IndexOf(args, "--config") > 0)
                {
                    var st = new Settings { Role = opt("--config") ?? "solo", Peer = opt("--peer") ?? "", Password = opt("--password") ?? "" };
                    if (int.TryParse(opt("--port"), out int port)) st.Port = port;
                    err = st.Role == "guest" && !Core.ValidPeer(st.Peer) ? "peer address missing" : Core.WriteConfig(dir, st);
                }
                if (err == null && Array.IndexOf(args, "--clear-session") > 0) err = Core.ClearSession(dir);
                try { if (opt("--result") != null) System.IO.File.WriteAllText(opt("--result"), err ?? "ok"); } catch { }
                Environment.ExitCode = err == null ? 0 : 1;
                return;
            }
            // Checks of the update without GitHub (tests of a release):
            //   MPZoo.exe --update-check <releases.json> [--current version] --result <file>   which release would be installed
            //   MPZoo.exe --update-from <zip> --result <file>                                  installs that archive over this folder
            //   MPZoo.exe --update-live --result <file>                                        asks GitHub, installs nothing
            if (opt("--update-check") != null || opt("--update-from") != null || Array.IndexOf(args, "--update-live") > 0)
            {
                string res;
                try
                {
                    if (Array.IndexOf(args, "--update-live") > 0)
                    {
                        var u = Updater.Check();
                        res = u == null ? "none" : u.Version + "|" + u.ZipUrl + "|" + u.ZipSize + "|" + u.Sha256;
                    }
                    else if (opt("--update-check") != null)
                    {
                        var u = Updater.Newest(System.IO.File.ReadAllText(opt("--update-check")), opt("--current") ?? Updater.Version);
                        res = u == null ? "none" : u.Version + "|" + u.ZipUrl + "|" + u.ZipSize + "|" + u.Sha256;
                    }
                    else
                    {
                        var tmp = Path.Combine(Path.GetTempPath(), "mpzoo_update", "cli" + Process.GetCurrentProcess().Id);
                        if (Directory.Exists(tmp)) Directory.Delete(tmp, true);
                        Updater.Unpack(opt("--update-from"), tmp);
                        Updater.Install(tmp, Updater.AppDir);
                        res = "ok";
                    }
                }
                catch (Exception e) { res = "error: " + Updater.Describe(e); Environment.ExitCode = 1; }
                try { if (opt("--result") != null) System.IO.File.WriteAllText(opt("--result"), res); } catch { }
                return;
            }
            // Checks of the problem report without a window:
            //   MPZoo.exe --report <zip> [--game folder] [--data mod's data folder] [--text "what happened"] [--report-to service on this PC] --result <file>
            if (opt("--report") != null)
            {
                string res;
                try
                {
                    string gd = opt("--game") ?? Settings.Load().GameDir, data = opt("--data") ?? Reporter.DataDir(gd), what = opt("--text") ?? "";
                    Reporter.Collect(gd, data, what, opt("--report"));
                    res = "ok";
                    if (Array.IndexOf(args, "--report-to") > 0)
                    {
                        var to = Reporter.LocalService(opt("--report-to"));
                        if (to == "") res = "refused address";
                        else { var a = Reporter.Send(to, opt("--report"), Reporter.Title(data, what), Reporter.Body(gd, data, what)); res = "sent|" + a.Issue + "|" + a.File; }
                    }
                }
                catch (Exception e) { res = "error: " + e.Message; Environment.ExitCode = 1; }
                try { if (opt("--result") != null) System.IO.File.WriteAllText(opt("--result"), res); } catch { }
                return;
            }
            // MPZoo.exe --game-report --report-to <service on this PC> [--game folder] [--data folder] --result <file>: sends the report of the game's form, as the window does
            if (Array.IndexOf(args, "--game-report") > 0)
            {
                string gd = opt("--game") ?? Settings.Load().GameDir, data = opt("--data") ?? Reporter.DataDir(gd), to = Reporter.LocalService(opt("--report-to"));
                var r = to == "" ? null : GameReport.Take(gd, data);
                r?.Send(data, to);
                try { System.IO.File.WriteAllText(opt("--result"), to == "" ? "refused address" : r == null ? "none" : r.Done ? "sent|" + r.Result.Issue : "unfinished|" + r.Error); } catch { }
                return;
            }
            int i = Array.IndexOf(args, "--shot");
            if (i > 0 && i + 1 < args.Length)
            {
                // draws the window into a picture and exits: used to check the layout without touching the screen
                // --report-dialog: the problem report's window instead of the main one
                if (Array.IndexOf(args, "--report-dialog") > 0)
                {
                    using (var d = new ReportDialog("", Path.GetTempPath(), opt("--report-to") ?? "", true, false) { StartPosition = FormStartPosition.CenterScreen })
                    {
                        d.Sample(Lang.T("Mon ami a posé un enclos et mon jeu a rechargé le zoo juste après.", "My friend built a habitat and my game reloaded the zoo right after."),
                            Lang.T("Dans le rapport : votre journal, et ceux de Alice, Bob.\nManquants : Chloé (pas de réponse)", "In the report: your log, and those of Alice, Bob.\nMissing: Chloe (no answer)"));
                        d.Show();
                        Application.DoEvents();
                        using (var bmp = new Bitmap(d.Width, d.Height))
                        {
                            d.DrawToBitmap(bmp, new Rectangle(0, 0, d.Width, d.Height));
                            bmp.Save(args[i + 1], System.Drawing.Imaging.ImageFormat.Png);
                        }
                    }
                    return;
                }
                // --thanks: the window shown when the game closes, instead of the main one
                if (Array.IndexOf(args, "--thanks") > 0)
                {
                    using (var d = new ThanksDialog())
                    {
                        d.StartPosition = FormStartPosition.CenterScreen;
                        d.Show();
                        Application.DoEvents();
                        using (var bmp = new Bitmap(d.Width, d.Height))
                        {
                            d.DrawToBitmap(bmp, new Rectangle(0, 0, d.Width, d.Height));
                            bmp.Save(args[i + 1], System.Drawing.Imaging.ImageFormat.Png);
                        }
                    }
                    return;
                }
                // --update-dialog: the update window instead of the main one
                if (Array.IndexOf(args, "--update-dialog") > 0)
                {
                    using (var d = new UpdateDialog(new UpdateInfo { Version = "9.9.9", PageUrl = Updater.ReleasesPage }, false))
                    {
                        d.StartPosition = FormStartPosition.CenterScreen;
                        d.Show();
                        Application.DoEvents();
                        using (var bmp = new Bitmap(d.Width, d.Height))
                        {
                            d.DrawToBitmap(bmp, new Rectangle(0, 0, d.Width, d.Height));
                            bmp.Save(args[i + 1], System.Drawing.Imaging.ImageFormat.Png);
                        }
                    }
                    return;
                }
                using (var f = new MainForm(false))
                {
                    f.Show();
                    if (opt("--pending") != null) f.SetUpdate(new UpdateInfo { Version = opt("--pending"), PageUrl = Updater.ReleasesPage }, null);
                    // --replay <out.log>: the status box as it would read after that log (checks the texts shown to the player)
                    if (opt("--replay") != null)
                        foreach (var line in System.IO.File.ReadAllLines(opt("--replay")))
                        {
                            var ev = LogWatcher.Translate(line);
                            if (ev != null) f.AddEvent(ev.Item1, ev.Item2, ev.Item3);
                        }
                    Application.DoEvents();
                    using (var bmp = new Bitmap(f.Width, f.Height))
                    {
                        f.DrawToBitmap(bmp, new Rectangle(0, 0, f.Width, f.Height));
                        bmp.Save(args[i + 1], System.Drawing.Imaging.ImageFormat.Png);
                    }
                }
                return;
            }
            // MPZoo.exe --thanks: the window shown when the game closes, alone
            if (Array.IndexOf(args, "--thanks") > 0) { using (var d = new ThanksDialog { StartPosition = FormStartPosition.CenterScreen, ShowInTaskbar = true }) Application.Run(d); return; }
            Application.Run(new MainForm(true) { JustUpdated = Array.IndexOf(args, "--updated") > 0 });
        }
    }

    /// <summary>The launcher's only window. It keeps MPZoo up to date from GitHub, installs the mod into the game by
    /// itself, starts the game through Steam and shows what the mod reports while the game runs. Hosting and joining
    /// are chosen in the game, on the Multiplayer card of the main menu.</summary>
    sealed class MainForm : Form
    {
        const string RepoUrl = "https://github.com/dkdknight/MPZoo";
        readonly Settings set = Settings.Load();
        readonly LogWatcher watcher = new LogWatcher();
        readonly Timer timer = new Timer { Interval = 1000 };
        readonly bool live;                 // false: drawn for a picture, nothing is installed and GitHub is not asked
        public bool JustUpdated;
        Label lblPath, lblStatus, lblRunning, lblUpdate;
        ModernButton btnInstall, btnUninstall, btnLaunch, btnUpdate;
        RichTextBox log;
        bool wasRunning, checking;
        string updateState = "", updateError;
        UpdateInfo pendingUpdate;
        DateTime nextCheck = DateTime.MaxValue, launchedAt = DateTime.MinValue;

        static int S(int px) => Theme.S(px);
        static string T(string fr, string en) => Lang.T(fr, en);

        public MainForm(bool live)
        {
            this.live = live;
            if (set.Language == "fr") Lang.Fr = true; else if (set.Language == "en") Lang.Fr = false;
            if (!Core.IsGameDir(set.GameDir)) set.GameDir = Core.FindGame() ?? "";
            Text = "MPZoo";
            Icon = Theme.AppIcon();
            BackColor = Theme.Bg;
            ForeColor = Theme.Text;
            Font = Theme.Ui(9.75f);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(S(820), S(798));
            AutoScaleMode = AutoScaleMode.None;
            BuildUi();
            timer.Tick += (s, e) => OnTick();
            timer.Start();
            FormClosing += (s, e) => { set.Save(); if (gameReport != null && !gameReportOver) { gameReport.Stop(); Reporter.Tell(Reporter.DataDir(set.GameDir), gameReport.Id, "unfinished"); } };
            if (live) Shown += (s, e) => Startup();
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            Theme.DarkTitleBar(Handle);
        }

        // ---------------------------------------------------------------- building the window

        Label Lbl(Control parent, string text, int x, int y, int w, int h, Font font, Color color)
        {
            var l = new Label { Text = text, Left = S(x), Top = S(y), Width = S(w), Height = S(h), Font = font, ForeColor = color, BackColor = Color.Transparent, AutoEllipsis = true, UseMnemonic = false };
            parent.Controls.Add(l);
            return l;
        }

        ModernButton Btn(Control parent, ButtonKind kind, string text, int x, int y, int w, EventHandler click)
        {
            var b = new ModernButton(kind) { Text = text, Left = S(x), Top = S(y), Width = S(w) };
            b.Click += click;
            parent.Controls.Add(b);
            return b;
        }

        Card NewCard(int y, int h, string title)
        {
            var c = new Card { Left = S(24), Top = S(y), Width = S(772), Height = S(h) };
            Controls.Add(c);
            Lbl(c, title.ToUpperInvariant(), 20, 14, 400, 18, Theme.Semibold(8f), Theme.Faint);
            return c;
        }

        void BuildUi()
        {
            SuspendLayout();
            var old = Controls.Cast<Control>().ToArray();
            Controls.Clear();
            foreach (var c in old) c.Dispose();

            // title
            Lbl(this, "MPZoo", 24, 16, 200, 40, Theme.Semibold(20f), Theme.Text);
            Lbl(this, T("Jouez à plusieurs dans le même zoo de Planet Zoo 2", "Several players in the same Planet Zoo 2 zoo"), 26, 56, 560, 20, Theme.Ui(9.5f), Theme.Muted);
            var bLang = Btn(this, ButtonKind.Ghost, Lang.Fr ? "English" : "Français", 706, 22, 90, (s, e) => { Lang.Fr = !Lang.Fr; set.Language = Lang.Fr ? "fr" : "en"; BuildUi(); });
            Btn(this, ButtonKind.Ghost, T("Aide", "Help"), 626, 22, 72, (s, e) => OpenHelp());

            // the game and the mod's installation
            var cg = NewCard(92, 124, "Planet Zoo 2");
            lblPath = Lbl(cg, "", 20, 38, 560, 22, Theme.Ui(10f), Theme.Text);
            lblStatus = Lbl(cg, "", 20, 62, 560, 20, Theme.Ui(9.5f), Theme.Muted);
            Btn(cg, ButtonKind.Ghost, T("Parcourir…", "Browse…"), 642, 34, 110, (s, e) => Browse());
            btnInstall = Btn(cg, ButtonKind.Secondary, "", 20, 86 - 6, 200, (s, e) => DoInstall(true));
            btnInstall.Height = S(32);
            btnUninstall = Btn(cg, ButtonKind.Ghost, T("Désinstaller", "Uninstall"), 230, 86 - 5, 130, (s, e) => DoUninstall());
            Btn(cg, ButtonKind.Ghost, T("Ouvrir le dossier du mod", "Open the mod folder"), 572, 86 - 5, 180, (s, e) => OpenModFolder());

            // MPZoo's own version and its updates
            var cu = NewCard(228, 78, "MPZoo");
            lblUpdate = Lbl(cu, "", 20, 40, 520, 22, Theme.Ui(10f), Theme.Text);
            btnUpdate = Btn(cu, ButtonKind.Secondary, T("Mettre à jour", "Update"), 572, 30, 180, (s, e) => RunUpdate(true));
            btnUpdate.Height = S(32);
            var notes = Btn(cu, ButtonKind.Ghost, T("Nouveautés", "What's new"), 452, 31, 110, (s, e) => OpenUrl(pendingUpdate?.PageUrl ?? Updater.ReleasesPage));

            // how to play
            var ch = NewCard(318, 160, T("Comment jouer", "How to play"));
            var steps = Lbl(ch, T("1.  Lancez le jeu avec le bouton ci-dessous : le mod est déjà installé.\n2.  Au menu principal du jeu, cliquez la carte « Multijoueur ».\n3.  L'hôte choisit une sauvegarde dans « Héberger une partie » : un salon s'ouvre, avec son adresse.\n4.  L'invité entre cette adresse dans « Rejoindre une partie » (ou accepte une invitation Steam), puis clique « Prêt ».\n5.  L'hôte lance la partie : son zoo est envoyé à l'invité et se charge tout seul.",
                "1.  Start the game with the button below: the mod is already installed.\n2.  On the game's main menu, click the \"Multiplayer\" card.\n3.  The host picks a savegame in \"Host a game\": a lobby opens, with its address.\n4.  The guest enters this address in \"Join a game\" (or accepts a Steam invitation), then clicks \"Ready\".\n5.  The host starts the game: the zoo is sent to the guest and loads by itself."), 20, 40, 732, 112, Theme.Ui(9.75f), Theme.Muted);
            steps.AutoEllipsis = false;

            // start
            btnLaunch = Btn(this, ButtonKind.Primary, T("Jouer à Planet Zoo 2", "Play Planet Zoo 2"), 24, 494, 772, (s, e) => DoLaunch());
            lblRunning = Lbl(this, "", 24, 544, 772, 18, Theme.Ui(9f), Theme.Muted);
            lblRunning.TextAlign = ContentAlignment.MiddleCenter;

            // what the mod reports
            var cl = NewCard(570, 146, T("État de la partie", "Session status"));
            log = new RichTextBox
            {
                Left = S(18), Top = S(38), Width = S(738), Height = S(98), ReadOnly = true, BorderStyle = BorderStyle.None, BackColor = Theme.Surface, ForeColor = Theme.Muted,
                Font = Theme.Ui(9.5f), ScrollBars = RichTextBoxScrollBars.Vertical, DetectUrls = false, TabStop = false
            };
            cl.Controls.Add(log);
            log.HandleCreated += (s, e) => Theme.DarkScrollBars(log);
            AddEvent(null, T("Les messages du mod s'affichent ici pendant que le jeu tourne.", "The mod's messages appear here while the game runs."), 0);

            var foot = Lbl(this, T("Mod gratuit et libre (GPL-3.0), sans lien avec Frontier Developments. Chaque joueur doit posséder le jeu.",
                "Free and open mod (GPL-3.0), not affiliated with Frontier Developments. Each player must own the game."), 24, 688 - 14 + 4, 772, 18, Theme.Ui(8.25f), Theme.Faint);
            foot.Top = S(798) - foot.Height - S(8);
            // supporting the mod, always at hand (the same links open by themselves when the game closes)
            int bx = S(24);
            foreach (var p in new[] { Tuple.Create(T("♥ Soutenir sur Ko-fi", "♥ Support on Ko-fi"), Links.KoFi, ButtonKind.Secondary), Tuple.Create("Discord", Links.Discord, ButtonKind.Ghost),
                Tuple.Create("GitHub", Links.GitHub, ButtonKind.Ghost), Tuple.Create(T("Signaler un problème", "Report a problem"), Links.Issues, ButtonKind.Ghost) })
            {
                var url = p.Item2;
                var b = new ModernButton(p.Item3) { Text = p.Item1, Left = bx, Top = S(726), Height = S(32) };
                b.Fit();
                b.Click += (s, e) => { if (url == Links.Issues) ShowReport(false); else Links.Open(url); };
                Controls.Add(b);
                bx = b.Right + S(8);
            }
            foot.TextAlign = ContentAlignment.MiddleCenter;

            ResumeLayout();
            watcher.SetGameDir(set.GameDir);
            RefreshGame();
            ShowUpdate();
        }

        // ---------------------------------------------------------------- state

        // ---------------------------------------------------------------- start, installation, updates

        string Now => DateTime.Now.ToString("HH:mm:ss");

        /// <summary>Once the window shows: the mod is put into the game, then GitHub is asked for a newer MPZoo.</summary>
        void Startup()
        {
            Updater.CleanUp();
            if (JustUpdated) AddEvent(Now, T("Mise à jour installée : MPZoo ", "Update installed: MPZoo ") + Updater.Version, 1);
            AutoInstall();
            if (!Updater.InReleaseFolder) { updateState = "dev"; ShowUpdate(); return; }
            if (set.AutoUpdate == "0") { updateState = "off"; ShowUpdate(); return; }
            CheckUpdate();
        }

        /// <summary>Installs or updates the mod in the game without being asked, unless the player removed it.</summary>
        void AutoInstall()
        {
            if (!live || !set.AutoInstall || !Core.IsGameDir(set.GameDir)) return;
            string pay = Core.PayloadVersion(), inst = Core.InstalledVersion(set.GameDir);
            if (pay == null || inst == pay || Core.GameRunning()) return;   // a running game: done when it closes (OnTick)
            var err = Core.Install(set.GameDir);
            RefreshGame();
            if (err != null) AddEvent(Now, T("Installation du mod impossible : ", "The mod could not be installed: ") + err, 3);
            else AddEvent(Now, inst == null ? T("Mod installé dans le dossier du jeu (", "Mod installed in the game folder (") + pay + ")." : T("Mod mis à jour dans le dossier du jeu : ", "Mod updated in the game folder: ") + inst + " → " + pay, 1);
        }

        void CheckUpdate()
        {
            if (checking) return;
            checking = true;
            nextCheck = DateTime.Now.AddMinutes(Updater.RecheckMinutes);
            if (pendingUpdate == null) { updateState = "checking"; ShowUpdate(); }
            new System.Threading.Thread(() =>
            {
                UpdateInfo u = null;
                string error = null;
                try { u = Updater.Check(); }
                catch (Exception e) { error = Updater.Describe(e); }
                try { if (IsHandleCreated && !IsDisposed) BeginInvoke((Action)(() => { checking = false; SetUpdate(u, error); if (u != null && !Core.GameRunning()) UpdateFound(); })); } catch { }
            }) { IsBackground = true, Name = "Update check" }.Start();
        }

        /// <summary>The answer of GitHub: a newer release, none, or the reason it could not be asked.</summary>
        internal void SetUpdate(UpdateInfo u, string error)
        {
            bool isNew = u != null && (pendingUpdate == null || pendingUpdate.Version != u.Version);
            if (u != null) pendingUpdate = u;
            updateError = error;
            updateState = pendingUpdate != null ? "pending" : error != null ? "error" : "ok";
            if (isNew) AddEvent(Now, T("MPZoo " + u.Version + " est disponible.", "MPZoo " + u.Version + " is available."), 2);
            ShowUpdate();
        }

        void ShowUpdate()
        {
            if (lblUpdate == null) return;
            string v = Updater.Version;
            Color c = Theme.Muted;
            string t;
            switch (updateState)
            {
                case "pending": t = T("● MPZoo " + v + "  ·  la version " + pendingUpdate.Version + " est disponible", "● MPZoo " + v + "  ·  version " + pendingUpdate.Version + " is available"); c = Theme.Warning; break;
                case "ok": t = T("● MPZoo " + v + "  ·  à jour", "● MPZoo " + v + "  ·  up to date"); c = Theme.Success; break;
                case "checking": t = T("● MPZoo " + v + "  ·  recherche de mises à jour…", "● MPZoo " + v + "  ·  looking for updates…"); break;
                case "error": t = T("● MPZoo " + v + "  ·  mises à jour : GitHub injoignable (" + updateError + ")", "● MPZoo " + v + "  ·  updates: GitHub could not be reached (" + updateError + ")"); break;
                case "off": t = T("● MPZoo " + v + "  ·  mises à jour automatiques désactivées", "● MPZoo " + v + "  ·  automatic updates are off"); break;
                default: t = "● MPZoo " + v; break;
            }
            lblUpdate.Text = t;
            lblUpdate.ForeColor = c;
            btnUpdate.Visible = updateState == "pending";
        }

        /// <summary>An update found by the automatic check: it would close the window of a report being written or sent, so it waits for it.</summary>
        void UpdateFound() { updateWaits = reportOpen || gameReport != null; if (!updateWaits) AutoUpdate(); }
        void WaitingUpdate() { if (updateWaits && !reportOpen && !thanksOpen && gameReport == null) { updateWaits = false; AutoUpdate(); } }
        void AutoUpdate() { if (UpdateRun != null) UpdateRun(); else RunUpdate(false); }
        bool updateWaits, updateOpen;
        Action UpdateRun = null;            // (the tests: instead of the update window)

        /// <summary>The update window: it downloads and installs, then the new MPZoo.exe takes over.
        /// <paramref name="asked"/>: the player clicked "Update" (else: found by the automatic check).</summary>
        void RunUpdate(bool asked)
        {
            if (pendingUpdate == null || !live) return;
            updateOpen = true;
            try { using (var dlg = new UpdateDialog(pendingUpdate, asked || set.AutoUpdate != "ask")) if (dlg.ShowDialog(this) != DialogResult.OK) return; }
            finally { updateOpen = false; }
            try { Updater.Restart(); }
            catch (Exception e) { Error(T("MPZoo est à jour mais n'a pas pu redémarrer : relancez-le. ", "MPZoo is updated but could not restart: start it again. ") + e.Message); }
            Close();
        }

        void RefreshGame()
        {
            bool ok = Core.IsGameDir(set.GameDir);
            lblPath.Text = ok ? set.GameDir : T("Planet Zoo 2 n'a pas été trouvé : indiquez son dossier.", "Planet Zoo 2 was not found: choose its folder.");
            lblPath.ForeColor = ok ? Theme.Text : Theme.Warning;
            string inst = ok ? Core.InstalledVersion(set.GameDir) : null, pay = Core.PayloadVersion();
            if (!ok) { lblStatus.Text = ""; }
            else if (inst == null) { lblStatus.Text = T("● Mod non installé", "● Mod not installed"); lblStatus.ForeColor = Theme.Muted; }
            else if (pay != null && inst != pay) { lblStatus.Text = T("● Mod installé : " + inst + " (ce launcher apporte " + pay + ")", "● Mod installed: " + inst + " (this launcher brings " + pay + ")"); lblStatus.ForeColor = Theme.Warning; }
            else { lblStatus.Text = T("● Mod installé : ", "● Mod installed: ") + inst; lblStatus.ForeColor = Theme.Success; }
            btnInstall.Text = inst == null ? T("Installer le mod", "Install the mod") : (pay != null && inst != pay) ? T("Mettre à jour le mod", "Update the mod") : T("Réparer le mod", "Repair the mod");
            btnInstall.Enabled = ok && pay != null;
            btnUninstall.Enabled = ok && inst != null;
            btnLaunch.Enabled = ok && !Core.GameRunning() && launchedAt == DateTime.MinValue;
            watcher.SetGameDir(set.GameDir);
        }

        void OnTick()
        {
            bool run = Core.GameRunning();
            if (run != wasRunning)
            {
                wasRunning = run;
                lblRunning.Text = run ? T("Planet Zoo 2 est en cours d'exécution : au menu principal, cliquez la carte « Multijoueur ».",
                    "Planet Zoo 2 is running: on its main menu, click the \"Multiplayer\" card.") : "";
                btnLaunch.Enabled = !run && Core.IsGameDir(set.GameDir);
                if (!run) AutoInstall();   // what waited for the game to close
                if (!run && live && !reportOpen) ShowThanks();
            }
            // the game did not appear a minute after "Play": the button comes back
            if (!run && launchedAt != DateTime.MinValue && (DateTime.Now - launchedAt).TotalSeconds > 60) { launchedAt = DateTime.MinValue; btnLaunch.Enabled = Core.IsGameDir(set.GameDir); }
            if (run) launchedAt = DateTime.MinValue;
            if (live && !run && nextCheck != DateTime.MaxValue && DateTime.Now >= nextCheck && set.AutoUpdate != "0") CheckUpdate();
            if (!run) WaitingUpdate();
            foreach (var e in watcher.Poll()) AddEvent(e.Item1, e.Item2, e.Item3);
            // a report written in the game's form: sent from here, without a window over the game
            if (live && gameReport == null) SendGameReport();
            // one that could not be sent: finished here, once the player is back from the game
            if (live && gameReport != null && gameReportOver && (!run || ActiveForm == this) && !reportOpen && !thanksOpen && !updateOpen) FinishGameReport();
            // every player's log is there
            if (live && !reportOpen && !thanksOpen && !updateOpen && Reporter.Ready(Reporter.DataDir(set.GameDir)))
            {
                bool unwanted = DateTime.Now < reportUnwanted;
                reportUnwanted = DateTime.MinValue;
                if (unwanted) Reporter.Forget(Reporter.DataDir(set.GameDir)); else ShowReport(true);
            }
        }

        void SendGameReport()
        {
            string data = Reporter.DataDir(set.GameDir), service = Reporter.Service(set.ReportUrl);
            var r = GameReport.Take(set.GameDir, data);
            if (r == null) return;
            gameReport = r;
            gameReportOver = false;
            AddEvent(Now, T("Envoi du rapport écrit dans le jeu…", "Sending the report written in the game…"), 0);
            new System.Threading.Thread(() =>
            {
                r.Send(data, service);
                try { BeginInvoke((Action)(() => GameReportSent(r))); } catch { }
            }) { IsBackground = true, Name = "Game report" }.Start();
        }
        void GameReportSent(GameReport r)
        {
            if (r.Done) { gameReport = null; AddEvent(Now, T("Rapport envoyé, merci : ", "Report sent, thank you: ") + r.Result.Issue, 1); return; }
            gameReportOver = true;
            AddEvent(Now, T("Le rapport écrit dans le jeu n'a pas pu être envoyé jusqu'au bout.", "The report written in the game could not be sent completely."), 2);
        }
        void FinishGameReport()
        {
            var r = gameReport;
            gameReport = null;
            if (r.Zip == "" ) { AddEvent(Now, T("Le rapport n'a pas pu être fait : ", "The report could not be made: ") + r.Error, 3); return; }
            reportOpen = true;
            try { using (var d = ReportDialog.Unfinished(set.GameDir, Reporter.DataDir(set.GameDir), set.ReportUrl, r)) d.ShowDialog(this); }
            finally { reportOpen = false; }
        }
        GameReport gameReport;
        bool gameReportOver;

        /// <summary>The problem report's window; gathered: the game already has every player's log ready.</summary>
        void ShowReport(bool gathered)
        {
            if (reportOpen || IsDisposed || !live) return;
            reportOpen = true;
            try
            {
                if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
                Activate();
                using (var d = new ReportDialog(set.GameDir, Reporter.DataDir(set.GameDir), set.ReportUrl, gathered, true)) { d.ShowDialog(this); if (d.Abandoned) reportUnwanted = DateTime.Now.AddMinutes(3); }
            }
            finally { reportOpen = false; }
        }
        bool reportOpen;
        DateTime reportUnwanted;            // a report asked here, then cancelled before it was gathered

        /// <summary>The game just closed: a thank you and the ways to support the mod, once per game run.</summary>
        void ShowThanks()
        {
            if (thanksOpen || IsDisposed) return;
            thanksOpen = true;
            bool quit, report;
            try
            {
                if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
                Activate();
                using (var d = new ThanksDialog()) { d.ShowDialog(this); quit = d.QuitAll; report = d.Report; }
            }
            finally { thanksOpen = false; }
            if (report) ShowReport(false);
            if (quit) Close();
        }
        bool thanksOpen;

        internal void AddEvent(string time, string text, int kind)
        {
            if (log == null || log.IsDisposed) return;
            if (log.TextLength > 20000) log.Clear();
            log.SelectionStart = log.TextLength;
            if (time != null) { log.SelectionColor = Theme.Faint; log.AppendText(time + "   "); }
            log.SelectionColor = kind == 1 ? Theme.Success : kind == 2 ? Theme.Warning : kind == 3 ? Theme.Danger : (time == null ? Theme.Faint : Theme.Text);
            log.AppendText(text + "\n");
            log.SelectionStart = log.TextLength;
            log.ScrollToCaret();
        }

        // ---------------------------------------------------------------- actions

        void Error(string msg) => MessageBox.Show(this, msg, "MPZoo", MessageBoxButtons.OK, MessageBoxIcon.Warning);

        void Browse()
        {
            using (var d = new FolderBrowserDialog { Description = T("Dossier de Planet Zoo 2 (celui qui contient PlanetZoo2.exe)", "Planet Zoo 2 folder (the one that holds PlanetZoo2.exe)"), ShowNewFolderButton = false })
            {
                if (Core.IsGameDir(set.GameDir)) d.SelectedPath = set.GameDir;
                if (d.ShowDialog(this) != DialogResult.OK) return;
                if (!Core.IsGameDir(d.SelectedPath)) { Error(T("PlanetZoo2.exe n'est pas dans ce dossier.", "PlanetZoo2.exe is not in this folder.")); return; }
                set.GameDir = d.SelectedPath;
                set.Save();
                RefreshGame();
                AutoInstall();
            }
        }

        bool DoInstall(bool tell)
        {
            var err = Core.Install(set.GameDir);
            RefreshGame();
            if (err != null) { Error(err); return false; }
            set.AutoInstall = true;
            if (tell) AddEvent(DateTime.Now.ToString("HH:mm:ss"), T("Mod installé dans le dossier du jeu.", "Mod installed in the game folder."), 1);
            return true;
        }

        void DoUninstall()
        {
            if (MessageBox.Show(this, T("Retirer MPZoo du dossier du jeu ? Le jeu et vos sauvegardes ne sont pas touchés.", "Remove MPZoo from the game folder? The game and your saves are not touched."),
                "MPZoo", MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK) return;
            var err = Core.Uninstall(set.GameDir);
            RefreshGame();
            if (err != null) Error(err);
            else { set.AutoInstall = false; set.Save(); AddEvent(Now, T("Mod retiré du dossier du jeu. Il sera remis par « Installer le mod » ou « Jouer ».", "Mod removed from the game folder. \"Install the mod\" or \"Play\" puts it back."), 0); }
        }

        void DoLaunch()
        {
            if (!Core.IsGameDir(set.GameDir)) { Error(T("Indiquez d'abord le dossier de Planet Zoo 2.", "Choose the Planet Zoo 2 folder first.")); return; }
            if (Core.GameRunning()) { Error(T("Planet Zoo 2 tourne déjà.", "Planet Zoo 2 is already running.")); return; }
            string inst = Core.InstalledVersion(set.GameDir), pay = Core.PayloadVersion();
            if (pay != null && inst != pay && !DoInstall(false)) return;
            if (Core.InstalledVersion(set.GameDir) == null) { Error(T("Le mod n'est pas installé : le dossier « files » manque à côté de MPZoo.exe.", "The mod is not installed: the \"files\" folder is missing next to MPZoo.exe.")); return; }
            var err = Core.ClearSession(set.GameDir) ?? Core.Launch();
            set.Save();
            if (err != null) { Error(err); return; }
            btnLaunch.Enabled = false;
            launchedAt = DateTime.Now;
            AddEvent(Now, T("Jeu lancé par Steam… Au menu principal, cliquez la carte « Multijoueur ».", "Game started through Steam… On the main menu, click the \"Multiplayer\" card."), 0);
        }

        void OpenUrl(string url)
        {
            try { if (url != null && url.StartsWith("https://github.com/", StringComparison.OrdinalIgnoreCase)) Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
        }

        void OpenModFolder()
        {
            try
            {
                var d = Path.Combine(set.GameDir, "MPZoo");
                Process.Start(new ProcessStartInfo("explorer.exe", "\"" + (Directory.Exists(d) ? d : set.GameDir) + "\"") { UseShellExecute = true });
            }
            catch { }
        }

        void OpenHelp()
        {
            try
            {
                var f = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, Lang.Fr ? "LISEZMOI.txt" : "README.txt");
                Process.Start(new ProcessStartInfo(File.Exists(f) ? f : RepoUrl) { UseShellExecute = true });
            }
            catch { }
        }
    }
}
