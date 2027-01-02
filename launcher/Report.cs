using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

namespace MPZoo
{
    /// <summary>"Report a problem": one zip with the mod's log of every player of the session, and a GitHub issue.
    /// The mod gathers the other players' logs (report.lua): the launcher asks for them with the file MPZoo\report.ask, or the
    /// player clicked the button of the game's panel; MPZoo\report\players.txt, written last, says they are there.
    /// Every log was cleaned on its own PC before it left it (mpz_report in mpzoo.c); everything is cleaned once more here:
    /// addresses, Steam IDs, account and PC names, e-mail addresses, the players' chat, and here only the players' names ("Player 1" is
    /// the one who reports), the zoo's name and what was written on signs: nobody is named in what becomes public.
    /// With a report service (reporturl in launcher.ini, or DefaultService) the zip goes there and the service opens the issue
    /// itself (same request as MPFever's: POST /api/report), with a key that stays there. Without one, or when it does not take
    /// the report, the browser opens a new issue, already written, and the Explorer shows the zip to drop into it.</summary>
    static class Reporter
    {
        /// <summary>The report service, shared with MPFever; empty: none, the player sends the issue.</summary>
        public const string DefaultService = "https://mpfever.knight-hd.fr";
        /// <summary>MPZoo's name on the service: without it the report would go to MPFever's issues.</summary>
        const string Project = "mpzoo";
        const long MaxFile = 2 * 1024 * 1024, MaxZip = 31L * 1024 * 1024;
        const int MaxTitle = 120, MaxBody = 20000, MaxJson = 60000;   // the service's own limits (64 KB for the JSON)

        public sealed class Player { public string File = "", Name = "", State = ""; }
        public sealed class Gathered { public string Me = "", Role = "", Phase = ""; public readonly List<Player> Players = new List<Player>(); }
        /// <summary>What the service answered. NoIssue: it is sure that GitHub opened none (else an empty Issue proves nothing: GitHub's
        /// own answer may have been lost on its way to the service).</summary>
        public sealed class Answer { public string Issue = "", File = "", Note = ""; public bool NoIssue; }
        /// <summary>A sending under way, that the player or the clock can stop.</summary>
        public sealed class Sending
        {
            HttpWebRequest req;
            bool stopped, posting;
            /// <summary>The next request, which Stop() then cuts.</summary>
            public HttpWebRequest Use(HttpWebRequest r, bool post) { lock (this) { if (stopped) throw new Refused(Unreachable); req = r; posting = post; return r; } }
            /// <summary>True when the report was already on its way: it may have arrived.</summary>
            public bool Stop() { lock (this) { stopped = true; try { req?.Abort(); } catch { } return posting; } }
        }
        /// <summary>The longest sending, in milliseconds.</summary>
        internal static int MaxSend = 300000;
        /// <summary>The service did not take the report. Maybe: no clear answer came, the report may have arrived all the same.</summary>
        public sealed class Refused : Exception { public readonly bool Maybe; public Refused(string why, bool maybe = false) : base(why) { Maybe = maybe; } }

        public static string DataDir(string gameDir) => Path.Combine(gameDir ?? "", "MPZoo");
        static string AskFile(string data) => Path.Combine(data, "report.ask");
        static string ReadyFile(string data) => Path.Combine(data, "report", "players.txt");
        public static string OutDir => Path.Combine(Updater.AppDir, "reports");

        /// <summary>Asks the running mod for every player's log.</summary>
        public static bool Ask(string data)
        {
            try { if (File.Exists(ReadyFile(data))) File.Delete(ReadyFile(data)); File.WriteAllText(AskFile(data), "1"); return true; } catch { return false; }
        }
        /// <summary>The mod read the request (it removes the file); a mod that does not run leaves it there.</summary>
        public static bool AskTaken(string data) { try { return !File.Exists(AskFile(data)); } catch { return false; } }
        public static void AskForget(string data) { try { File.Delete(AskFile(data)); } catch { } }
        public static bool Ready(string data) { try { return File.Exists(ReadyFile(data)) && new FileInfo(ReadyFile(data)).Length > 0 && FromGame(data) == null; } catch { return false; } }

        /// <summary>A report written in the game's own form, which the player agreed to send: its number there and the player's words.</summary>
        public sealed class Form { public string Id = "", What = ""; }
        public static Form FromGame(string data)
        {
            try
            {
                if (!File.Exists(ReadyFile(data))) return null;
                string id = null, what = "";
                foreach (var line in File.ReadAllLines(ReadyFile(data), Encoding.UTF8))
                {
                    if (line.StartsWith("what|")) what = Regex.Replace(line.Substring(5), @"\\(.)", m => m.Groups[1].Value == "n" ? "\n" : m.Groups[1].Value);
                    else if (line.StartsWith("send|")) id = line.Substring(5);   // (written last: without it the file is not whole)
                }
                return id != null && Regex.IsMatch(id, @"^[\w-]{1,40}$") ? new Form { Id = id, What = what } : null;
            }
            catch { return null; }
        }
        /// <summary>Tells the game's form what became of its report: sending, ok (with the issue's number), unfinished.</summary>
        public static void Tell(string data, string id, string state, string issue = "")
        {
            var n = Regex.Match(issue ?? "", @"/issues/(\d{1,9})$");
            try { File.WriteAllText(Path.Combine(data, "report_answer.lua"), "return { id = \"" + id + "\", state = \"" + state + "\"" + (n.Success ? ", issue = " + n.Groups[1].Value : "") + " }\n", new UTF8Encoding(false)); } catch { }
        }
        /// <summary>What was gathered was sent, or refused by the player: it is not offered again.</summary>
        public static void Forget(string data)
        {
            try { var d = Path.Combine(data, "report"); if (Directory.Exists(d)) foreach (var f in Directory.GetFiles(d, "player*.*")) File.Delete(f); } catch { }
        }

        public static Gathered Read(string data)
        {
            var g = new Gathered();
            try
            {
                foreach (var line in File.ReadAllLines(ReadyFile(data), Encoding.UTF8))
                {
                    var a = line.Split('|');
                    if (a[0] == "me" && a.Length >= 3) { g.Me = a[1]; g.Role = a[2]; }
                    else if (a[0] == "phase" && a.Length >= 2) g.Phase = a[1];
                    else if (a.Length >= 3 && (a[0] == "-" || Regex.IsMatch(a[0], @"^player_\d{1,2}\.log$"))) g.Players.Add(new Player { File = a[0] == "-" ? "" : a[0], Name = a[1], State = a[2] });
                }
            }
            catch { }
            return g;
        }

        // ---------------------------------------------------------------- what never goes out

        static readonly Regex Ip = new Regex(@"(?<![\d.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?![\d]|\.\d)");
        static readonly Regex SteamId = new Regex(@"(?<!\d)7656119\d{10}(?!\d)");
        // the account's folder: C:\Users\<name>, and the real one behind Wine/Proton (/home/<name>, Z:\var\home\<name>, /run/media/<name>),
        // separators doubled or not; the name goes on to the next character a Windows name cannot hold (it may have spaces)
        static readonly Regex UserPath = new Regex(@"([\\/](?:users|home|media)[\\/]+)(?:<hidden>|[^\\/:*?""<>|\r\n])+", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        static readonly Regex Mail = new Regex(@"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}");
        // the host a player joined (LINK connect, LOBBY trying, LOBBY steam invitation): a DynDNS name leads to somebody's home
        static readonly Regex Joined = new Regex(@"((?:LINK connect|LOBBY trying|LOBBY steam invitation:) )([^\r\n]*?)(?= -> |\r|\n|$)");
        static readonly Regex JoinedClean = new Regex(@"^(?:Steam|(?:<(?:host|lan ip|public ip)>|\d+\.\d+\.\d+\.\d+)(?::\d+)?|)$");
        static string Host(string h) => JoinedClean.IsMatch(h) ? h : h.StartsWith("steam:", StringComparison.OrdinalIgnoreCase) ? "steam:" : "<host>" + Regex.Match(h, @"(?::\d{1,5})?$").Value;
        static readonly Regex Chat = new Regex(@"(CHAT\|[^|\r\n]*\|)[^\r\n]+");

        /// <summary>The text without what tells who and where the players are (the issues are public).</summary>
        public static string Clean(string s, IEnumerable<string> hide)
        {
            s = UserPath.Replace(s, "$1<user>");   // first: a hidden word inside a longer account name would leave the rest of it
            s = Joined.Replace(s, m => m.Groups[1].Value + string.Join(",", m.Groups[2].Value.Split(',').Select(Host)));
            foreach (var h in hide.Where(x => x != null && x.Length >= 4)) s = Regex.Replace(s, Regex.Escape(h), "<hidden>", RegexOptions.IgnoreCase);
            s = Chat.Replace(s, "$1(chat text)");
            s = Ip.Replace(s, m =>
            {
                var v = new int[4];
                for (int i = 0; i < 4; i++) if ((v[i] = int.Parse(m.Groups[i + 1].Value, CultureInfo.InvariantCulture)) > 255) return m.Value;
                bool lan = v[0] == 10 || v[0] == 127 || (v[0] == 192 && v[1] == 168) || (v[0] == 172 && v[1] >= 16 && v[1] <= 31) || (v[0] == 169 && v[1] == 254);
                return lan ? "<lan ip>" : "<public ip>";
            });
            s = SteamId.Replace(s, "<steam id>");
            return Mail.Replace(s, "<e-mail>");
        }

        // ---- the players' names

        // who was in the game, as the mod writes it; and, in logs of 0.5.15 and before, the messages that name a player
        static readonly Regex NamesLine = new Regex(@"LOBBY names: ([^\r\n]+)");
        static readonly Regex Told = new Regex(@"LOBBY (.{1,40}?) (?:joined the game|is back in the game|left the game\.|was disconnected[: ]|could not join: |connected again: |brought animals |is preparing a problem report|a rejoint la partie|est de retour dans la partie|a quitté la partie\.|a été déconnecté[ :]|n'a pas pu rejoindre : |s'est reconnecté |a ramené des animaux |prépare un rapport de problème)");
        static readonly Regex Said = new Regex(@"CHAT\|([^|\r\n]{1,40})\|");
        static readonly Regex NameLines = new Regex(@"LOBBY |REPORT |CHAT\|");
        // names that are also words of the logs: only taken out where a player is named
        static readonly HashSet<string> Words = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "host", "guest", "link", "coop", "lobby", "zoo", "player", "players", "animal", "animals", "true", "false", "nil", "peer", "recv", "send", "session", "state", "steam", "game", "report", "joueur", "invité", "hôte", "mpzoo", "set", "staff", "start" };
        // what the players typed: the zoo's name, the texts of signs, the names they give
        static readonly Regex Typed = new Regex(@"((?:SetTextOnSign|SetAnimalMemorialDedication|SetAnimalMemorialName|SetParkName|animals\W{1,3}SetName)\b)[^\r\n]+");
        static readonly Regex Park = new Regex(@"(SESSION start [^\r\n]*? park=)([^\r\n]*)"), Save = new Regex(@"LOBBY\|STATE\|[^|\r\n]*\|([^|\r\n]+)\|");

        /// <summary>Every player named in these logs, with the name the report gives: Player 1 is the one who reports.</summary>
        public static List<KeyValuePair<string, string>> Names(Gathered g, IEnumerable<string> logs)
        {
            logs = logs.ToList();   // (read once)
            var l = new List<string>();
            Action<string> add = n => { n = (n ?? "").Trim(); if (n != "" && n != "MPZoo" && !Regex.IsMatch(n, @"^Player \d+$") && !l.Contains(n)) l.Add(n); };
            add(g.Me);
            if (l.Count == 0) l.Add("");   // (Player 1 stays the one who reports)
            foreach (var p in g.Players) if (p.Name != "host") add(p.Name);
            foreach (var text in logs)
            {
                foreach (Match m in NamesLine.Matches(text)) foreach (var n in m.Groups[1].Value.Split('|')) add(n);
                foreach (Match m in Told.Matches(text)) add(m.Groups[1].Value);
                foreach (Match m in Said.Matches(text)) add(m.Groups[1].Value);
            }
            var zoos = new List<string>();
            foreach (var text in logs)
                foreach (var n in Park.Matches(text).Cast<Match>().Select(m => m.Groups[2].Value.Trim()).Concat(Save.Matches(text).Cast<Match>().Select(m => m.Groups[1].Value.Trim())))
                    if (n.Length >= 3 && n != "<zoo>" && !l.Contains(n, StringComparer.OrdinalIgnoreCase) && !zoos.Contains(n)) zoos.Add(n);
            // the longest first: "Bob" is also in "Bob le grand"
            return l.Select((n, i) => new KeyValuePair<string, string>(n, "Player " + (i + 1))).Concat(zoos.Select(n => new KeyValuePair<string, string>(n, "<zoo>"))).Where(p => p.Key != "").OrderByDescending(p => p.Key.Length).ToList();
        }
        static string NoNames(string s, List<KeyValuePair<string, string>> names, bool log)
        {
            if (log) { s = Park.Replace(s, "$1<zoo>"); s = Typed.Replace(s, "$1 <text>"); }
            // all at once: a name put in place of another is not read again ("Player" is also a player's name)
            var all = OneOf(names.Select(p => p.Key));
            var sure = OneOf(names.Select(p => p.Key).Where(n => n.Length >= 3 && !Words.Contains(n)));
            if (all == null) return s;
            MatchEvaluator to = m => names.First(p => string.Equals(p.Key, m.Value, StringComparison.OrdinalIgnoreCase)).Value;
            return Regex.Replace(s, @"[^\r\n]+", line =>
            {
                var m = log ? NameLines.Match(line.Value) : Match.Empty;
                int i = m.Success ? m.Index + m.Length : 0;   // (the line's own mark stays)
                var r = m.Success ? all : sure;
                return r == null ? line.Value : line.Value.Substring(0, i) + r.Replace(line.Value.Substring(i), to);
            });
        }
        static Regex OneOf(IEnumerable<string> names)
        {
            var l = names.Select(Regex.Escape).ToList();
            return l.Count == 0 ? null : new Regex(@"(?<![\p{L}\p{Nd}_])(?:" + string.Join("|", l) + @")(?![\p{L}\p{Nd}_])", RegexOptions.IgnoreCase);
        }

        static string Whole(string file)
        {
            try { using (var r = new StreamReader(new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete), new UTF8Encoding(false))) return r.ReadToEnd(); } catch { return ""; }
        }
        static List<KeyValuePair<string, string>> NamesIn(string data, Gathered g) =>
            Names(g, new[] { Path.Combine(data, "out.log"), Path.Combine(data, "out.old.log") }.Concat(g.Players.Where(p => p.File != "").Select(p => Path.Combine(data, "report", p.File))).Select(Whole));

        /// <summary>This PC's own words to take out: account and PC names, and from config.lua the password and a host given by name.</summary>
        static List<string> Hidden(string data)
        {
            var l = new List<string> { Environment.UserName, Environment.MachineName };
            try
            {
                var cfg = File.ReadAllText(Path.Combine(data, "config.lua"), Encoding.UTF8);
                foreach (Match m in Regex.Matches(cfg, "\\b(password|last|peer)\\s*=\\s*\"([^\"]*)\""))
                {
                    var v = Regex.Replace(m.Groups[2].Value, @":\d+$", "");
                    if (!Regex.IsMatch(v, @"^[\d.]*$") && !v.StartsWith("steam:")) l.Add(v);
                }
            }
            catch { }
            return l;
        }

        /// <summary>The end of a text file, from the start of a line.</summary>
        static string Tail(string file, long max)
        {
            using (var fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                bool cut = fs.Length > max;
                if (cut) fs.Seek(-max, SeekOrigin.End);
                using (var r = new StreamReader(fs, new UTF8Encoding(false)))
                {
                    if (cut) r.ReadLine();
                    return (cut ? "[the beginning was left out]\r\n" : "") + r.ReadToEnd();
                }
            }
        }

        // ---------------------------------------------------------------- the zip

        static string Alias(string name, List<KeyValuePair<string, string>> names) { foreach (var p in names) if (p.Key == (name ?? "").Trim()) return p.Value; return name == "host" ? name : "Player"; }
        static Gathered Named(Gathered g, List<KeyValuePair<string, string>> names)
        {
            var r = new Gathered { Me = "Player 1", Role = g.Role, Phase = g.Phase };
            r.Players.AddRange(g.Players.Select(p => new Player { File = p.File, State = p.State, Name = Alias(p.Name, names) }));
            return r;
        }
        static string Safe(string name)
        {
            var s = Regex.Replace(name ?? "", @"[^\p{L}\p{Nd} _\-]", "_").Trim();
            return s == "" ? "player" : s.Length > 32 ? s.Substring(0, 32).Trim() : s;
        }

        static string WindowsVersion()
        {
            try
            {
                using (var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
                {
                    int build = int.Parse((string)k.GetValue("CurrentBuildNumber"), CultureInfo.InvariantCulture);
                    return "Windows " + (build >= 22000 ? "11" : "10") + " build " + build + "." + k.GetValue("UBR");
                }
            }
            catch { return Environment.OSVersion.VersionString; }
        }

        static string GameBuild(string gameDir)
        {
            try
            {
                var f = new FileInfo(Path.Combine(gameDir, "PlanetZoo2.exe"));
                return FileVersionInfo.GetVersionInfo(f.FullName).FileVersion + " (" + f.Length + " bytes)";
            }
            catch { return "unknown"; }
        }

        /// <summary>A name as code, for the issue: a player called @somebody notifies nobody on GitHub.</summary>
        static string Code(string s) { s = Regex.Replace(s ?? "", @"[`\r\n]", "").Trim(); return "`" + (s == "" ? "?" : s) + "`"; }

        /// <summary>The top of the issue and of report.txt, in English as the project's issues.</summary>
        public static string Summary(string gameDir, Gathered g, string what)
        {
            var sb = new StringBuilder();
            sb.AppendLine("### What happened");
            sb.AppendLine(string.IsNullOrWhiteSpace(what) ? "_(not described)_" : what.Trim());
            sb.AppendLine();
            sb.AppendLine("### Setup");
            sb.AppendLine("- MPZoo " + Updater.Version + " (mod in the game: " + (Core.InstalledVersion(gameDir) ?? "none") + ")");
            sb.AppendLine("- Planet Zoo 2: " + GameBuild(gameDir) + (Core.GameRunning() ? ", running" : ", closed") + " when the report was made");
            sb.AppendLine("- " + WindowsVersion());
            if (g.Role != "") sb.AppendLine("- Role: " + g.Role + (g.Phase != "" ? ", phase: " + g.Phase : ""));
            sb.AppendLine("- Logs: this player" + string.Concat(g.Players.Select(p => ", " + Code(p.Name) + (p.State == "ok" ? "" : " (" + Code(p.State) + ")"))));
            return sb.ToString();
        }

        public static string Title(string what)
        {
            var s = Regex.Replace((what ?? "").Trim().Split('\n')[0], @"\s+", " ").Trim();
            if (s.Length > 70) s = Cut(s, 70).TrimEnd() + "…";
            return s == "" ? "Problem report (MPZoo " + Updater.Version + ")" : s;
        }
        /// <summary>The issue's title, cleaned like its text.</summary>
        public static string Title(string data, string what) => Title(Clean(NoNames(what ?? "", NamesIn(data, Read(data)), false), Hidden(data)));

        /// <summary>At most max characters, never half of a surrogate pair.</summary>
        static string Cut(string s, int max) => s.Length <= max ? s : s.Substring(0, char.IsHighSurrogate(s[max - 1]) ? max - 1 : max);

        /// <summary>Makes the zip: this player's logs, the ones of the others, and the summary.</summary>
        public static void Collect(string gameDir, string data, string what, string zip)
        {
            var g = Read(data);
            var hide = Hidden(data);
            var names = NamesIn(data, g);
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(zip)));
            using (var z = ZipFile.Open(zip, ZipArchiveMode.Create))
            {
                Action<string, string> put = (name, text) => { using (var w = new StreamWriter(z.CreateEntry(name, CompressionLevel.Optimal).Open(), new UTF8Encoding(false))) w.Write(text); };
                Action<string, string> add = (name, file) =>
                {
                    if (!File.Exists(file)) return;
                    string text;
                    try { text = Clean(NoNames(Tail(file, MaxFile), names, true), hide); } catch (Exception e) { name += ".error.txt"; text = Clean(e.Message, hide); }
                    put(name, text);
                };
                add("me/out.log", Path.Combine(data, "out.log"));
                add("me/out.old.log", Path.Combine(data, "out.old.log"));
                var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var p in g.Players.Where(p => p.File != "" && p.State == "ok"))
                {
                    string who = Safe(Alias(p.Name, names)), n = who;
                    for (int i = 2; !used.Add(n); i++) n = who + "-" + i;
                    add("players/" + n + "/out.log", Path.Combine(data, "report", p.File));
                }
                put("report.txt", Clean(Summary(gameDir, Named(g, names), NoNames(what ?? "", names, false)), hide) + "\r\nTaken out of every log: addresses, Steam IDs, Windows account and PC names, e-mail addresses, the players' chat and names (Player 1 made this report), the zoo's name, the texts of signs.\r\n");
            }
        }

        /// <summary>The issue's text, cleaned like the logs; an @name the player wrote notifies nobody (a space of no width follows the @).</summary>
        public static string Body(string gameDir, string data, string what)
        {
            var hide = Hidden(data);
            var g = Read(data);
            var names = NamesIn(data, g);
            return Clean(Summary(gameDir, Named(g, names), Regex.Replace(Clean(NoNames(what ?? "", names, false), hide), @"@(?=\w)", "@\u200B")), hide);
        }

        public static string NewZipPath()
        {
            var dir = OutDir;
            try { Directory.CreateDirectory(dir); File.WriteAllText(Path.Combine(dir, ".w"), ""); File.Delete(Path.Combine(dir, ".w")); }
            catch { dir = Path.Combine(Path.GetTempPath(), "mpzoo_reports"); Directory.CreateDirectory(dir); }
            // the last ten are kept
            try { foreach (var f in new DirectoryInfo(dir).GetFiles("MPZoo-report-*.zip").OrderByDescending(f => f.LastWriteTimeUtc).Skip(9)) f.Delete(); } catch { }
            var name = Path.Combine(dir, "MPZoo-report-" + DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture));
            var path = name + ".zip";
            for (int i = 2; File.Exists(path); i++) path = name + "-" + i + ".zip";
            return path;
        }

        // ---------------------------------------------------------------- where it goes

        /// <summary>An address a report may go to: https, or this PC (tests).</summary>
        public static string Service(string setting)
        {
            var u = (string.IsNullOrWhiteSpace(setting) ? DefaultService : setting).Trim().TrimEnd('/');
            Uri uri;
            if (u == "" || u == "0" || !Uri.TryCreate(u, UriKind.Absolute, out uri)) return "";
            return uri.Scheme == Uri.UriSchemeHttps || (uri.Scheme == Uri.UriSchemeHttp && uri.IsLoopback) ? u : "";
        }

        /// <summary>The only addresses the command line sends to: a service on this PC (the tests); else empty.</summary>
        public static string LocalService(string address)
        {
            var u = string.IsNullOrWhiteSpace(address) ? "" : Service(address);
            return u != "" && new[] { "127.0.0.1", "localhost", "[::1]" }.Contains(new Uri(u).Host) ? u : "";
        }

        /// <summary>The archive's address, when it is one of the service the report went to: /r/&lt;32 hexadecimal digits&gt;.zip.</summary>
        static string FileOf(string service, string file) =>
            file.Length <= 200 && Uri.TryCreate(file, UriKind.Absolute, out var f) && f.GetLeftPart(UriPartial.Authority) == new Uri(service).GetLeftPart(UriPartial.Authority)
                && f.UserInfo == "" && Regex.IsMatch(f.PathAndQuery + f.Fragment, @"^/r/[0-9a-f]{32}\.zip\z") ? f.AbsoluteUri : "";

        static string Unreachable => Lang.T("le service de rapports est injoignable", "the report service cannot be reached");
        static string NotTaken => Lang.T("le service de rapports ne prend pas ceux de MPZoo pour le moment", "the report service does not take MPZoo's for now");
        static string TooLarge => Lang.T("le rapport est trop gros", "the report is too large");

        static HttpWebRequest Request(string url, int timeout)
        {
            ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            var req = (HttpWebRequest)WebRequest.Create(url);
            req.UserAgent = "MPZoo-launcher";
            req.Timeout = req.ReadWriteTimeout = timeout;
            req.AllowAutoRedirect = false;
            req.KeepAlive = false;
            return req;
        }
        static string Text(WebResponse r) { try { using (var sr = new StreamReader(r.GetResponseStream(), Encoding.UTF8)) return sr.ReadToEnd(); } catch { return ""; } }
        static Dictionary<string, object> Json(string text) { try { return new JavaScriptSerializer().DeserializeObject(text) as Dictionary<string, object>; } catch { return null; } }

        /// <summary>Asks the service whether it takes MPZoo's reports, then sends this one, in MaxSend at most. Not on the window's thread.</summary>
        public static Answer Send(string service, string zip, string title, string body, Sending run = null)
        {
            run = run ?? new Sending();
            using (new Timer(_ => run.Stop(), null, MaxSend, Timeout.Infinite)) { Check(service, run); return Upload(service, zip, title, body, run); }
        }

        /// <summary>GET /api/health: "reports" lists the projects the service takes. Nothing of the report is in the request.</summary>
        static void Check(string service, Sending run)
        {
            string text;
            try { using (var r = run.Use(Request(service + "/api/health", 8000), false).GetResponse()) text = Text(r); } catch (WebException) { throw new Refused(Unreachable); }
            var d = Json(text);
            if (d == null || !d.TryGetValue("reports", out var l) || !(l is object[] a) || !a.Contains(Project)) throw new Refused(NotTaken);
        }

        /// <summary>POST /api/report: a 4-byte length, the JSON {project, title, body}, the zip. Sent once, never again by itself:
        /// a report whose answer was lost may have opened its issue.</summary>
        static Answer Upload(string service, string zip, string title, string body, Sending run)
        {
            var file = File.ReadAllBytes(zip);
            if (file.Length > MaxZip) throw new Refused(TooLarge);
            title = Cut(Clean(title, new string[0]), MaxTitle);
            body = Cut(Clean(body, new string[0]), MaxBody);
            byte[] json;
            while ((json = Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(new Dictionary<string, object> { ["project"] = Project, ["title"] = title, ["body"] = body }))).Length > MaxJson)
                body = Cut(body, body.Length * 3 / 4);
            var req = Request(service + "/api/report", 120000);
            req.Timeout = MaxSend;                     // (Sending: the whole of it, not each step)
            req.Method = "POST";
            req.ContentType = "application/octet-stream";
            req.ServicePoint.Expect100Continue = false;
            req.AllowWriteStreamBuffering = false;     // buffered, .NET may send the request again by itself on a lost connection
            req.ContentLength = 4 + json.Length + file.Length;
            run.Use(req, true);
            int code;
            string text;
            try
            {
                using (var s = req.GetRequestStream()) { s.Write(BitConverter.GetBytes(json.Length), 0, 4); s.Write(json, 0, json.Length); new MemoryStream(file).CopyTo(s, 65536); }
                using (var r = (HttpWebResponse)req.GetResponse()) { code = (int)r.StatusCode; text = Text(r); }
            }
            catch (WebException e) when (e.Response is HttpWebResponse r) { using (r) { code = (int)r.StatusCode; text = Text(r); } }
            catch (WebException e) when (e.Status == WebExceptionStatus.ConnectFailure || e.Status == WebExceptionStatus.NameResolutionFailure || e.Status == WebExceptionStatus.ProxyNameResolutionFailure
                || e.Status == WebExceptionStatus.TrustFailure || e.Status == WebExceptionStatus.SecureChannelFailure) { throw new Refused(Unreachable); }
            catch (Exception) { throw new Refused(Lang.T("le service de rapports n'a pas répondu", "the report service did not answer"), true); }
            var d = Json(text);
            Func<string, string> get = k => d != null && d.TryGetValue(k, out var v) ? v as string ?? "" : "";
            var a = new Answer { Note = Cut(get("note"), 80), File = FileOf(service, get("file")) };
            if (Links.IsIssue(get("issue"))) a.Issue = get("issue");
            a.NoIssue = get("issue") == "" && Regex.IsMatch(get("note"), @"^(?:no GitHub key on the service|GitHub refused: HTTP 4\d\d)$");
            bool ok = d != null && d.TryGetValue("ok", out var o) && o is bool b && b;
            if (ok && (a.Issue != "" || a.File != "")) return a;
            if (ok && a.NoIssue) throw new Refused(a.Note);
            if (!ok && (get("error") != "" || (code >= 400 && code < 500))) throw new Refused(Why(code, Cut(get("error"), 80)));
            throw new Refused(Lang.T("la réponse du service de rapports est illisible", "the report service's answer cannot be read"), true);
        }

        /// <summary>The service's refusal, in the player's words.</summary>
        static string Why(int code, string error)
        {
            if (code == 429) return error.Contains("10 minutes") ? Lang.T("trop de rapports envoyés, réessayez dans 10 minutes", "too many reports sent, try again in 10 minutes") : Lang.T("trop de rapports envoyés, réessayez demain", "too many reports sent, try again tomorrow");
            if (code == 413) return TooLarge;
            if (error == "unknown project") return NotTaken;
            return code < 400 ? error : Lang.T("le service de rapports l'a refusé (", "the report service refused it (") + (error != "" ? error : "HTTP " + code) + ")";
        }

        /// <summary>A new issue, already written, in the browser: the player reads it and sends it.</summary>
        public static string IssueUrl(string title, string body, string end)
        {
            string url = Links.Issues + "/new?title=" + Uri.EscapeDataString(title) + "&body=", e = Uri.EscapeDataString(end);
            var b = Uri.EscapeDataString(body);
            while (url.Length + b.Length + e.Length > 7500 && body.Length > 10)
            {
                body = body.Substring(0, body.Length * 3 / 4);
                if (char.IsHighSurrogate(body[body.Length - 1])) body = body.Substring(0, body.Length - 1);
                b = Uri.EscapeDataString(body + "…");
            }
            return url + b + e;
        }

        public static void ShowFile(string path)
        {
            try { Process.Start(new ProcessStartInfo("explorer.exe", "/select,\"" + path + "\"") { UseShellExecute = false }); } catch { }
        }
    }
}
