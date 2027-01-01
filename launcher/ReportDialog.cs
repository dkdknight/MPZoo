using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Forms;

namespace MPZoo
{
    /// <summary>The window of a problem report: gathers the logs (or finds them gathered by the game's button), says what goes
    /// in, asks what happened, and sends. Nothing leaves this PC before the player clicks; what goes to the report service
    /// becomes public at once, so the player first ticks that he knows it.</summary>
    sealed class ReportDialog : Form
    {
        readonly string gameDir, data, service;
        readonly Label status = new Label { AutoSize = false, BackColor = Color.Transparent, UseMnemonic = false };
        readonly TextBox what = new TextBox { Multiline = true, BorderStyle = BorderStyle.None, MaxLength = 3000 };
        readonly ModernButton send = new ModernButton(ButtonKind.Primary), look = new ModernButton(ButtonKind.Ghost), close = new ModernButton(ButtonKind.Secondary);
        readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 300 };
        readonly TickBox agree = new TickBox();
        readonly List<Control> notes = new List<Control>();   // what is said before the sending; the answer takes the room
        DateTime askedAt;
        bool asked, taken, ready, busy, done;
        Reporter.Sending sending;
        Action finish;                                        // the sending by hand, when the player has to choose it
        // where a page and a file are shown (replaced by the tests)
        internal Action<string> OpenPage = Links.Open, ShowFile = Reporter.ShowFile;

        /// <summary>Closed while the game still gathers: the report that comes is not wanted any more.</summary>
        public bool Abandoned => asked && taken && !ready;

        static int S(int px) => Theme.S(px);
        static string T(string fr, string en) => Lang.T(fr, en);

        /// <summary>gathered: the game already has every player's log ready. live false: drawn for a picture.</summary>
        public ReportDialog(string gameDir, string data, string serviceSetting, bool gathered, bool live)
        {
            this.gameDir = gameDir;
            this.data = data;
            service = Reporter.Service(serviceSetting);
            Text = "MPZoo";
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = MinimizeBox = false;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.CenterParent;
            BackColor = Theme.Bg;
            ForeColor = Theme.Text;
            Font = Theme.Ui(9.75f);
            AutoScaleMode = AutoScaleMode.None;
            var icon = Theme.AppIcon();
            if (icon != null) Icon = icon;
            HandleCreated += (s, e) => Theme.DarkTitleBar(Handle);
            ClientSize = new Size(S(660), S(470));

            var card = new Card { Left = S(14), Top = S(14), Width = S(632), Height = S(442) };
            Controls.Add(card);
            Func<string, int, int, Font, Color, Label> lbl = (text, y, h, font, color) =>
            {
                var l = new Label { Text = text, Left = S(22), Top = S(y), Width = S(588), Height = S(h), Font = font, ForeColor = color, BackColor = Color.Transparent, UseMnemonic = false };
                card.Controls.Add(l);
                return l;
            };
            lbl(T("Signaler un problème", "Report a problem"), 16, 30, Theme.Semibold(13f), Theme.Text);
            lbl(T("Que s'est-il passé ? Dites ce que vous faisiez juste avant, et ce que les autres joueurs ont vu.",
                  "What happened? Say what you were doing just before, and what the other players saw."), 50, 22, Theme.Ui(9.5f), Theme.Muted);
            var frame = new Panel { Left = S(22), Top = S(78), Width = S(588), Height = S(128), BackColor = Theme.Raised, Padding = new Padding(S(10), S(8), S(6), S(8)) };
            what.Dock = DockStyle.Fill;
            what.BackColor = Theme.Raised;
            what.ForeColor = Theme.Text;
            what.Font = Theme.Ui(10f);
            frame.Controls.Add(what);
            card.Controls.Add(frame);
            status.Left = S(22); status.Top = S(218); status.Width = S(588); status.Height = S(44); status.Font = Theme.Ui(9.75f); status.ForeColor = Theme.Text;
            card.Controls.Add(status);
            string holds = T("Toutes les données envoyées sont automatiquement anonymisées : adresses IP, identifiants Steam, noms de compte, noms des joueurs, nom du zoo et discussion sont retirés avant l'envoi. Restent le journal du mod de chaque joueur et les versions du jeu et de Windows.",
                "All the data sent is anonymised automatically: IP addresses, Steam IDs, account names, players' names, the zoo's name and the chat are taken out before it is sent. What is left: every player's mod log, and the game's and Windows' versions.");
            if (service == "")
            {
                notes.Add(lbl(holds + T(" Il sera public, sur GitHub : n'écrivez rien de personnel ci-dessus.", " It will be public, on GitHub: write nothing personal above."), 266, 56, Theme.Ui(9f), Theme.Muted));
                notes.Add(lbl(T("Votre navigateur ouvrira le message, déjà rédigé : glissez-y le fichier affiché, puis envoyez-le.",
                      "Your browser opens the message, already written: drop the file shown into it, then send it."), 330, 22, Theme.Ui(9f), Theme.Muted));
            }
            else
            {
                notes.Add(lbl(holds + T(" N'écrivez rien de personnel ci-dessus.", " Write nothing personal above."), 266, 52, Theme.Ui(9f), Theme.Muted));
                agree.Text = T("J'accepte que ce rapport soit public : sur GitHub, tout le monde pourra lire mon message, et télécharger les journaux anonymisés de tous les joueurs pendant 60 jours.",
                    "I agree that this report is public: on GitHub, anyone will be able to read my message, and to download every player's anonymised logs for 60 days.");
                agree.SetBounds(S(22), S(323), S(588), S(54));
                agree.Font = Theme.Ui(9.5f);
                agree.CheckedChanged += (s, e) => Buttons();
                card.Controls.Add(agree);
                notes.Add(agree);
            }

            send.Text = service != "" ? T("Envoyer le rapport", "Send the report") : T("Préparer le rapport", "Prepare the report");
            look.Text = T("Voir le contenu", "See what is in it");
            close.Text = T("Annuler", "Cancel");
            foreach (var b in new[] { send, look, close }) { b.Top = S(388); b.Height = S(34); b.Fit(); card.Controls.Add(b); }
            send.Left = S(22);
            look.Left = send.Right + S(8);
            close.Left = card.Width - S(22) - close.Width;
            send.Click += (s, e) => Send();
            look.Click += (s, e) => { try { ShowFile(MakeZip()); } catch (Exception x) { Fail(x.Message); } };
            close.Click += (s, e) => { if (busy) StopSending(); else Close(); };
            CancelButton = close;
            close.DialogResult = DialogResult.None;   // (CancelButton sets it: "Cancel" would close the window over the answer)

            if (gathered || !live) ready = true;
            else if (Core.GameRunning() && Reporter.Ask(data))
            {
                asked = true;
                askedAt = DateTime.Now;
                status.Text = T("Je demande les journaux des autres joueurs…", "Asking for the other players' logs…");
            }
            else { Reporter.Forget(data); ready = true; }
            Buttons();
            if (ready) ShowReady();
            timer.Tick += (s, e) => Poll();
            if (live) timer.Start();
            FormClosing += (s, e) =>
            {
                // a sending is stopped first, and what became of it said; Windows shutting down does not wait for that
                if (busy && (e.CloseReason == CloseReason.UserClosing || e.CloseReason == CloseReason.None)) { e.Cancel = true; StopSending(); return; }
                sending?.Stop();
                timer.Stop();
                if (asked && !taken) Reporter.AskForget(data);
                if (live && ready) Reporter.Forget(data);
            };
        }

        void Buttons()
        {
            look.Enabled = ready && !busy && !done && finish == null;
            send.Enabled = ready && !busy && !done && (service == "" || agree.Checked);
            agree.Enabled = !busy;
        }

        void Poll()
        {
            if (ready || !asked) return;
            double sec = (DateTime.Now - askedAt).TotalSeconds;
            if (!taken && Reporter.AskTaken(data)) taken = true;
            if (Reporter.Ready(data)) ready = true;
            else if (!taken && sec > 8) { Reporter.AskForget(data); ready = true; }   // the game runs without the mod, or it is stuck: this player's log only
            else if (sec > 150 || !Core.GameRunning()) ready = true;
            else if (taken) status.Text = T("Je rassemble les journaux de tous les joueurs… ", "Gathering every player's log… ") + (int)sec + " s";
            if (ready) { Buttons(); ShowReady(); }
        }

        void ShowReady()
        {
            var g = Reporter.Read(data);
            var ok = g.Players.Where(p => p.State == "ok").Select(p => p.Name).ToList();
            var no = g.Players.Where(p => p.State != "ok").Select(p => p.Name + " (" + State(p.State) + ")").ToList();
            status.ForeColor = Theme.Text;
            status.Text = T("Dans le rapport : votre journal", "In the report: your log") + (ok.Count > 0 ? T(", et ceux de ", ", and those of ") + string.Join(", ", ok) : "") + "."
                + (no.Count > 0 ? "\n" + T("Manquants : ", "Missing: ") + string.Join(", ", no) : "");
        }

        static string State(string s)
        {
            switch (s)
            {
                case "kept": return T("ne partage pas son journal", "does not share its log");
                case "left": return T("parti", "left");
                case "no answer": return T("pas de réponse", "no answer");
                case "connection lost": return T("connexion perdue", "connection lost");
                case "unreadable": return T("illisible", "unreadable");
                case "busy with another report": return T("un autre rapport vient d'être fait, réessayez dans une minute", "another report was just made, try again in a minute");
                default: return s;
            }
        }

        string MakeZip()
        {
            var zip = Reporter.NewZipPath();
            Reporter.Collect(gameDir, data, what.Text, zip);
            return zip;
        }

        void Fail(string why)
        {
            status.ForeColor = Theme.Danger;
            status.Text = T("Le rapport n'a pas pu être fait : ", "The report could not be made: ") + why;
        }

        void Send()
        {
            if (busy || done || !send.Enabled) return;
            if (finish != null) { finish(); return; }
            string zip, title, body;
            try { zip = MakeZip(); body = Reporter.Body(gameDir, data, what.Text); title = Reporter.Title(data, what.Text); }
            catch (Exception e) { Fail(e.Message); return; }
            if (service == "") { ByHand(zip, title, body, null); return; }
            busy = true;
            Buttons();
            var run = sending = new Reporter.Sending();
            uncertain = why => Maybe(why, () => ByHand(zip, title, body, null));
            status.ForeColor = Theme.Text;
            status.Text = T("Envoi du rapport…", "Sending the report…");
            new Thread(() =>
            {
                Reporter.Answer a = null;
                string error = null;
                bool maybe = false;
                try { a = Reporter.Send(service, zip, title, body, run); } catch (Exception e) { error = e.Message; maybe = e is Reporter.Refused r && r.Maybe; }
                try { BeginInvoke((Action)(() => { if (sending == run) Answered(a, error, maybe, zip, title, body); })); } catch { }
            }) { IsBackground = true, Name = "Report" }.Start();
        }

        Action<string> uncertain;

        /// <summary>"Cancel" while the report leaves: what is already on its way may arrive.</summary>
        void StopSending()
        {
            var run = sending;
            sending = null;   // its answer is not waited for any more
            busy = false;
            if (run.Stop()) { uncertain(T("l'envoi a été interrompu", "the sending was stopped")); return; }
            status.ForeColor = Theme.Text;
            status.Text = T("Envoi annulé : rien n'est parti.", "Sending cancelled: nothing was sent.");
            Buttons();
        }

        /// <summary>The report may be there: a second one is the player's choice, after a look at the issues.</summary>
        void Maybe(string why, Action byHand)
        {
            finish = byHand;
            Say(T("Le rapport est peut-être arrivé : ", "The report may have arrived: ") + why
                + T(". Regardez d'abord dans la page ouverte dans votre navigateur. S'il n'y est pas, finissez à la main.", ". Look first at the page open in your browser. If it is not there, finish by hand."), Theme.Warning);
            send.Text = T("Finir à la main", "Finish by hand");
            close.Text = T("Fermer", "Close");
            Buttons();
            OpenPage(Links.Issues);
        }

        void Answered(Reporter.Answer a, string error, bool maybe, string zip, string title, string body)
        {
            busy = false;
            sending = null;
            if (a != null && a.Issue != "")
            {
                Sent(T("Rapport envoyé, merci ! La page qui s'ouvre permet de le suivre.", "Report sent, thank you! The page that opens lets you follow it."));
                OpenPage(a.Issue);
            }
            else if (a != null)
            {
                Action link = () => Linked(a, title, body);
                if (a.NoIssue) link(); else Maybe(T("le service ne sait pas si l'issue est ouverte", "the service does not know whether the issue is open"), link);
            }
            else if (maybe) uncertain(error);
            else ByHand(zip, title, body, error);
        }

        void Linked(Reporter.Answer a, string title, string body)
        {
            Sent(T("Les journaux sont sur le service", "The logs are on the service") + (a.NoIssue ? T(", mais il n'a pas pu ouvrir l'issue (", ", but it could not open the issue (") + a.Note + ")" : "")
                + T(". Il reste à envoyer le message ouvert dans votre navigateur : le lien des journaux y est déjà.", ". Now send the message open in your browser: the link to the logs is already in it."), Theme.Warning);
            OpenPage(Reporter.IssueUrl(title, body, "\n### Logs\n" + a.File + "\n"));
        }

        /// <summary>A report of the game's form whose sending did not end well: what is known of it, and the rest by hand. Nothing opens
        /// before the player clicks.</summary>
        internal static ReportDialog Unfinished(string gameDir, string data, string service, GameReport r)
        {
            var d = new ReportDialog(gameDir, data, service, true, false);
            d.what.Text = r.What;
            d.what.ReadOnly = true;
            d.agree.Checked = true;   // (in the game)
            if (r.Result != null) d.finish = () => d.Linked(r.Result, r.Title, r.Body);
            else d.finish = () => d.ByHand(r.Zip, r.Title, r.Body, null);
            bool sure = r.Result != null ? r.Result.NoIssue : !r.Maybe;
            d.Say((sure ? T("Le rapport fait dans le jeu n'a pas pu être envoyé : ", "The report made in the game could not be sent: ") + (r.Result != null ? r.Result.Note : r.Error) + T(". Vous pouvez le finir à la main.", ". You can finish it by hand.")
                : T("Le rapport fait dans le jeu est peut-être arrivé. Regardez d'abord sur la page GitHub de MPZoo ; s'il n'y est pas, finissez à la main.", "The report made in the game may have arrived. Look first at MPZoo's GitHub page; if it is not there, finish by hand.")), Theme.Warning);
            d.send.Text = T("Finir à la main", "Finish by hand");
            d.send.Fit();
            d.look.Left = d.send.Right + S(8);
            d.close.Text = T("Fermer", "Close");
            d.Buttons();
            return d;
        }

        void ByHand(string zip, string title, string body, string error)
        {
            OpenPage(Reporter.IssueUrl(title, body, "\n### Logs\n_(drop the file " + Path.GetFileName(zip) + " here)_\n"));
            ShowFile(zip);
            Sent((error == null ? "" : T("Le rapport n'est pas parti : ", "The report was not sent: ") + error + T(". Pour finir à la main :\n", ". To finish by hand:\n"))
                + T("Glissez le fichier affiché (", "Drop the file shown (") + Path.GetFileName(zip)
                + T(") dans le message ouvert dans votre navigateur, puis envoyez-le. Merci !", ") into the message open in your browser, then send it. Thank you!"), error == null ? Theme.Success : Theme.Warning);
        }

        /// <summary>The answer, in the room of what was said before the sending.</summary>
        void Say(string text, Color color)
        {
            foreach (var c in notes) c.Visible = false;
            status.Height = S(140);
            status.ForeColor = color;
            status.Text = text;
        }

        void Sent(string text) => Sent(text, Theme.Success);
        void Sent(string text, Color color)
        {
            done = true;
            Say(text, color);
            Buttons();
            close.Text = T("Fermer", "Close");
        }

        /// <summary>For the pictures of the layout (--shot).</summary>
        internal void Sample(string text, string state) { what.Text = text; status.Text = state; }
    }

    /// <summary>A report made in the game's own form: sent from here with no window, so that the player stays in the game.</summary>
    sealed class GameReport
    {
        public string Id = "", What = "", Zip = "", Title = "", Body = "", Error = "";
        public Reporter.Answer Result;
        public bool Maybe, Done;
        readonly Reporter.Sending run = new Reporter.Sending();

        /// <summary>Takes the report out of the mod's folder: what follows holds it alone, and it cannot be sent twice.</summary>
        public static GameReport Take(string gameDir, string data)
        {
            var f = Reporter.FromGame(data);
            if (f == null) return null;
            var r = new GameReport { Id = f.Id, What = f.What };
            Reporter.Tell(data, r.Id, "sending");
            try { r.Zip = Reporter.NewZipPath(); Reporter.Collect(gameDir, data, r.What, r.Zip); r.Body = Reporter.Body(gameDir, data, r.What); r.Title = Reporter.Title(data, r.What); }
            catch (Exception e) { r.Error = e.Message; r.Zip = ""; }
            Reporter.Forget(data);
            return r;
        }

        /// <summary>Sends it, then tells the game. Not on the window's thread.</summary>
        public void Send(string data, string service)
        {
            if (Zip != "")
            {
                if (service == "") Error = Lang.T("aucun service de rapports n'est réglé", "no report service is set");
                else try { Result = Reporter.Send(service, Zip, Title, Body, run); } catch (Exception e) { Error = e.Message; Maybe = e is Reporter.Refused x && x.Maybe; }
            }
            Done = Result != null && Result.Issue != "";
            Reporter.Tell(data, Id, Done ? "ok" : "unfinished", Result?.Issue);
        }
        public void Stop() => run.Stop();
    }

    /// <summary>A tick box in the theme's colours, its text on several lines.</summary>
    sealed class TickBox : CheckBox
    {
        public TickBox()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            AutoSize = false;
            UseMnemonic = false;
            Cursor = Cursors.Hand;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.Clear(Theme.BackOf(this));
            g.SmoothingMode = SmoothingMode.AntiAlias;
            float a = Theme.S(18);
            using (var path = Theme.Round(new RectangleF(0.5f, 1.5f, a, a), Theme.S(4)))
            using (var fill = new SolidBrush(!Checked ? Theme.Raised : Enabled ? Theme.Accent : Theme.Faint))
            using (var pen = new Pen(Checked || (Focused && ShowFocusCues) ? Theme.Accent : Theme.Muted)) { g.FillPath(fill, path); g.DrawPath(pen, path); }
            if (Checked) using (var pen = new Pen(Theme.OnAccent, Theme.S(2))) g.DrawLines(pen, new[] { new PointF(a * 0.26f, a * 0.60f), new PointF(a * 0.45f, a * 0.78f), new PointF(a * 0.80f, a * 0.36f) });
            int x = Theme.S(28);
            TextRenderer.DrawText(g, Text, Font, new Rectangle(x, 0, Width - x, Height), Enabled ? Theme.Text : Theme.Faint, TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
        }
    }
}
