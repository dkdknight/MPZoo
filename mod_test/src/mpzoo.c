// MPZoo native library: log, network link, file transfer. Loaded by the game's own Lua through package.loadlib.
// It does not patch or hook any game code. Lua arguments are read straight from the Lua stack
// (Frontier Lua 5.3: TValue = 16-byte value + type tag, 24 bytes). Strings cannot be created from here, so text goes
// back to Lua as 64-bit integers (mpz_*_word) and is rebuilt there with string.pack.
//
// Folders: the library sits either in the game folder (release: data in <game>\MPZoo\) or in the development folder
// (data in <dll folder>\dev\). The data folder holds the Lua files, out.log and config.lua.
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <tlhelp32.h>
#pragma comment(lib, "ws2_32.lib")
#include <stdio.h>
#include <string.h>
#include <stddef.h>

#define TV 24
#define BUFSZ (4 << 20)
#define CHUNK 60000
#define FILE_MARK 0x01          // first byte of a frame that carries file bytes (never shown to Lua)
#define REP_MARK 0x02           // first byte of a frame that carries a part of a problem report (never shown to Lua)
static void rep_bytes(int slot, const char* p, int n);   // (problem reports, below)
static void rep_pump(void);
static void rep_forget(int slot);

static char g_dir[MAX_PATH * 3];   // data folder, UTF-8, ends with a backslash
static char g_exe[MAX_PATH * 3];   // folder of the game executable, UTF-8, ends with a backslash
static CRITICAL_SECTION g_cs; static int g_init;
#define MAXP 8                  // players besides this one (the host's guests); a guest has one peer, its host, in slot 1
static SOCKET g_listen = INVALID_SOCKET, g_peers[MAXP + 1];
static unsigned char* g_inP[MAXP + 1]; static int g_inLenP[MAXP + 1];
static unsigned char* g_frame; static int g_frameLen;
static HANDLE g_tx = INVALID_HANDLE_VALUE, g_rx = INVALID_HANDLE_VALUE;
static long long g_txLeft, g_txSize, g_rxGot;

static HANDLE open_utf8(const char* p, int write) {
    wchar_t w[MAX_PATH * 2]; if (!MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2)) return INVALID_HANDLE_VALUE;
    return write ? CreateFileW(w, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL)
                 : CreateFileW(w, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
}
BOOL WINAPI DllMain(HINSTANCE h, DWORD r, LPVOID p) {
    if (r == DLL_PROCESS_ATTACH) {
        // The library stays loaded until the game's process is gone. Lua unloads what it loaded when the game closes, while the interface's
        // thread still calls js_completed at the end of each script: that call went nowhere, and the game never closed (black screen).
        { HMODULE self; GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN, (LPCWSTR)DllMain, &self); }
        wchar_t w[MAX_PATH]; GetModuleFileNameW(h, w, MAX_PATH); wchar_t* s = wcsrchr(w, L'\\'); if (s) s[1] = 0;
        wchar_t d[MAX_PATH + 16]; wcscpy(d, w); wcscat(d, L"MPZoo\\");
        DWORD a = GetFileAttributesW(d);
        if (a == INVALID_FILE_ATTRIBUTES || !(a & FILE_ATTRIBUTE_DIRECTORY)) { wcscpy(d, w); wcscat(d, L"dev\\"); }
        WideCharToMultiByte(CP_UTF8, 0, d, -1, g_dir, sizeof g_dir, NULL, NULL);
        {   // the log of the previous runs is kept once it is over 4 MB (out.old.log), so that out.log never grows without end
            wchar_t lg[MAX_PATH + 32], lo[MAX_PATH + 32]; wcscpy(lg, d); wcscat(lg, L"out.log"); wcscpy(lo, d); wcscat(lo, L"out.old.log");
            WIN32_FILE_ATTRIBUTE_DATA fa;
            if (GetFileAttributesExW(lg, GetFileExInfoStandard, &fa) && (fa.nFileSizeHigh || fa.nFileSizeLow > 4u * 1024 * 1024))
                MoveFileExW(lg, lo, MOVEFILE_REPLACE_EXISTING);
        }
        wchar_t e[MAX_PATH]; GetModuleFileNameW(NULL, e, MAX_PATH); s = wcsrchr(e, L'\\'); if (s) s[1] = 0;
        WideCharToMultiByte(CP_UTF8, 0, e, -1, g_exe, sizeof g_exe, NULL, NULL);
        InitializeCriticalSection(&g_cs); WSADATA ws; g_init = WSAStartup(MAKEWORD(2, 2), &ws) == 0;
        for (int k = 0; k <= MAXP; k++) { g_peers[k] = INVALID_SOCKET; g_inP[k] = NULL; g_inLenP[k] = 0; }
        g_frame = (unsigned char*)VirtualAlloc(NULL, BUFSZ + 16, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    }
    return TRUE;
}
static void path(char* out, const char* name) { sprintf(out, "%s%s", g_dir, name); }
static unsigned char* arg(void* L, int i) {   // 1-based, NULL if absent
    unsigned char* l = (unsigned char*)L; unsigned char* top = *(unsigned char**)(l + 0x10);
    unsigned char* ci = *(unsigned char**)(l + 0x20); unsigned char* func = *(unsigned char**)ci;
    unsigned char* tv = func + TV * i; return tv < top ? tv : NULL;
}
static const char* str(unsigned char* tv, size_t* len) {
    if (!tv) return NULL; int tt = *(int*)(tv + 16) & 0x3F; unsigned char* ts = *(unsigned char**)tv;
    if (tt == 0x04) { *len = ts[11]; return (const char*)ts + 24; }
    if (tt == 0x14) { *len = *(size_t*)(ts + 16); return (const char*)ts + 24; }
    return NULL;
}
static long long num(unsigned char* tv, long long def) {
    if (!tv) return def; int tt = *(int*)(tv + 16) & 0x3F;
    if (tt == 0x13) return *(long long*)tv;
    if (tt == 0x03) return (long long)*(float*)tv;
    return def;
}
static int ret_int(void* L, long long v) {
    unsigned char** ptop = (unsigned char**)((unsigned char*)L + 0x10);
    *(long long*)(*ptop) = v; *(long long*)(*ptop + 8) = 0; *(int*)(*ptop + 16) = 0x13; *ptop += TV; return 1;
}
static int arg_path(void* L, int i, char* out, size_t cap) {   // copies a Lua string argument, 0 if absent / too long
    size_t n = 0; const char* s = str(arg(L, i), &n); if (!s || n == 0 || n >= cap) return 0;
    memcpy(out, s, n); out[n] = 0; return 1;
}

// ---------------------------------------------------------------- log, folder, development console
// mpz_log(s): append s to out.log
__declspec(dllexport) int mpz_log(void* L) {
    __try {
        size_t n = 0; const char* s = str(arg(L, 1), &n);
        char p[MAX_PATH * 3]; path(p, "out.log"); HANDLE f = INVALID_HANDLE_VALUE;
        wchar_t w[MAX_PATH * 2]; MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2);
        f = CreateFileW(w, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
        if (f == INVALID_HANDLE_VALUE) return 0;
        SYSTEMTIME t; GetLocalTime(&t); char h[32]; DWORD wr;
        int k = sprintf(h, "[%02d:%02d:%02d.%03d] ", t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
        WriteFile(f, h, k, &wr, NULL);
        if (s) WriteFile(f, s, (DWORD)n, &wr, NULL); else WriteFile(f, "<non-string>", 12, &wr, NULL);
        WriteFile(f, "\n", 1, &wr, NULL); CloseHandle(f);
    } __except (1) {}
    return 0;
}
// mpz_dir_len(kind) / mpz_dir_word(i, kind): a folder as text, 8 bytes per word. kind 0 = data folder, 1 = game folder
__declspec(dllexport) int mpz_dir_len(void* L) { __try { return ret_int(L, (long long)strlen(num(arg(L, 1), 0) == 1 ? g_exe : g_dir)); } __except (1) { return 0; } }
__declspec(dllexport) int mpz_dir_word(void* L) {
    __try { long long i = num(arg(L, 1), 0), v = 0; const char* d = num(arg(L, 2), 0) == 1 ? g_exe : g_dir; size_t n = strlen(d);
        if (i >= 0 && (size_t)(i * 8) < n) { size_t k = n - i * 8; if (k > 8) k = 8; memcpy(&v, d + i * 8, k); }
        return ret_int(L, v); } __except (1) { return 0; }
}
// mpz_mkdir(path) -> 1 if the folder exists afterwards
__declspec(dllexport) int mpz_mkdir(void* L) {
    __try { char p[MAX_PATH * 3]; wchar_t w[MAX_PATH * 2]; long long r = 0;
        if (arg_path(L, 1, p, sizeof p) && MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2)) {
            CreateDirectoryW(w, NULL); DWORD a = GetFileAttributesW(w); r = a != INVALID_FILE_ATTRIBUTES && (a & FILE_ATTRIBUTE_DIRECTORY); }
        return ret_int(L, r); } __except (1) { return 0; }
}
// mpz_poll(): last-write time of cmd.lua (0 if missing)
__declspec(dllexport) int mpz_poll(void* L) {
    char p[MAX_PATH * 3]; path(p, "cmd.lua"); WIN32_FILE_ATTRIBUTE_DATA d; long long v = 0;
    wchar_t w[MAX_PATH * 2]; MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2);
    if (GetFileAttributesExW(w, GetFileExInfoStandard, &d)) v = ((long long)d.ftLastWriteTime.dwHighDateTime << 32) | d.ftLastWriteTime.dwLowDateTime;
    __try { return ret_int(L, v); } __except (1) { return 0; }
}
// mpz_tid(): current thread id
__declspec(dllexport) int mpz_tid(void* L) { __try { return ret_int(L, GetCurrentThreadId()); } __except (1) { return 0; } }
// mpz_exists(path): 1 if the file exists, and its size through mpz_fsize(path) (-1 if missing)
static long long fsize_utf8(const char* p) {
    wchar_t w[MAX_PATH * 2]; WIN32_FILE_ATTRIBUTE_DATA d;
    if (!MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2) || !GetFileAttributesExW(w, GetFileExInfoStandard, &d)) return -1;
    return ((long long)d.nFileSizeHigh << 32) | d.nFileSizeLow;
}
__declspec(dllexport) int mpz_fsize(void* L) {
    __try { char p[MAX_PATH * 3]; long long r = -1; if (arg_path(L, 1, p, sizeof p)) r = fsize_utf8(p); return ret_int(L, r); } __except (1) { return 0; }
}

// Development console: only started when token.txt exists in the data folder (never shipped in a release).
// A client sends one frame (4-byte length, then "token\nlua code"); with the right token the code is written to cmd.lua
// (which the Lua tick runs) and every new byte of out.log is streamed back until the client closes.
static int g_conPort; static HANDLE g_conThread;
static int rd(SOCKET s, char* b, int n) { int g = 0; while (g < n) { int k = recv(s, b + g, n - g, 0); if (k <= 0) return 0; g += k; } return 1; }
static DWORD WINAPI con_thread(LPVOID x) {
    SOCKET ls = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in a; memset(&a, 0, sizeof a); a.sin_family = AF_INET; a.sin_port = htons((u_short)g_conPort);
    a.sin_addr.s_addr = htonl(GetEnvironmentVariableA("MPZOO_CONSOLE_LAN", NULL, 0) ? INADDR_ANY : INADDR_LOOPBACK);   // (from another PC: only when asked for)
    if (ls == INVALID_SOCKET || bind(ls, (struct sockaddr*)&a, sizeof a) || listen(ls, 2)) return 0;
    static char buf[1 << 20]; char tok[128], want[128], pOut[MAX_PATH * 3], pCmd[MAX_PATH * 3], pTmp[MAX_PATH * 3], pTok[MAX_PATH * 3];
    path(pOut, "out.log"); path(pCmd, "cmd.lua"); path(pTmp, "cmd.net.tmp"); path(pTok, "token.txt");
    for (;;) {
        SOCKET c = accept(ls, NULL, NULL); if (c == INVALID_SOCKET) { Sleep(100); continue; }
        unsigned int len = 0;
        if (rd(c, (char*)&len, 4) && len > 0 && len < sizeof buf - 1 && rd(c, buf, (int)len)) {
            buf[len] = 0; char* nl = strchr(buf, '\n'); want[0] = 0;
            FILE* ft = fopen(pTok, "rb"); if (ft) { if (!fgets(want, sizeof want, ft)) want[0] = 0; fclose(ft); }
            want[strcspn(want, "\r\n")] = 0;
            if (nl && want[0] && (size_t)(nl - buf) < sizeof tok) {
                memcpy(tok, buf, nl - buf); tok[nl - buf] = 0; tok[strcspn(tok, "\r\n")] = 0;
                if (strcmp(tok, want) == 0) {
                    long long pos = fsize_utf8(pOut); if (pos < 0) pos = 0;
                    FILE* f = fopen(pTmp, "wb");
                    if (f) { fwrite(nl + 1, 1, len - (nl + 1 - buf), f); fclose(f); MoveFileExA(pTmp, pCmd, MOVEFILE_REPLACE_EXISTING); }
                    u_long nb = 1; ioctlsocket(c, FIONBIO, &nb);
                    for (;;) {
                        char probe; int k = recv(c, &probe, 1, 0);
                        if (k == 0 || (k < 0 && WSAGetLastError() != WSAEWOULDBLOCK)) break;
                        long long sz = fsize_utf8(pOut);
                        if (sz > pos) {
                            FILE* fo = fopen(pOut, "rb"); int ok = 1;
                            if (fo) { _fseeki64(fo, pos, SEEK_SET); size_t n;
                                while (ok && (n = fread(buf, 1, 65536, fo)) > 0) { size_t s2 = 0; pos += n;
                                    while (s2 < n) { int q = send(c, buf + s2, (int)(n - s2), 0); if (q > 0) s2 += q; else if (WSAGetLastError() == WSAEWOULDBLOCK) Sleep(2); else { ok = 0; break; } } }
                                fclose(fo); }
                            if (!ok) break;
                        }
                        Sleep(50);
                    }
                }
            }
        }
        closesocket(c);
    }
}
__declspec(dllexport) int mpz_console(void* L) {
    __try {
        int port = (int)num(arg(L, 1), 0); char pTok[MAX_PATH * 3]; path(pTok, "token.txt");
        if (!g_conThread && port > 0 && g_init && fsize_utf8(pTok) > 0) { g_conPort = port; g_conThread = CreateThread(NULL, 0, con_thread, NULL, 0, NULL); }
        return ret_int(L, g_conThread ? 1 : 0);
    } __except (1) { return 0; }
}

// ---------------------------------------------------------------- network link: TCP peers, length-prefixed frames
// The host accepts up to MAXP guests (slots 1..MAXP); a guest connects to its host in slot 1. Frames from every peer come
// through mpz_net_poll (mpz_net_from tells whose), mpz_net_send goes to every peer, mpz_net_send_to to one. Peers that
// arrive or leave are reported by mpz_net_event.
static void nonblock(SOCKET s) { u_long m = 1; ioctlsocket(s, FIONBIO, &m); int one = 1, big = 8 << 20; setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (char*)&one, sizeof one);
    setsockopt(s, SOL_SOCKET, SO_SNDBUF, (char*)&big, sizeof big); setsockopt(s, SOL_SOCKET, SO_RCVBUF, (char*)&big, sizeof big); }
static void sn_unblock(void);   // (Steam tunnel) lets the tunnel move while the link waits to send
static int g_from;              // the slot of the last frame given to Lua
static int g_ev[64]; static int g_evN;   // +slot: a peer arrived, -slot: a peer left
static unsigned int g_txTo;     // the slots the file being sent goes to (bit k)
static unsigned int g_admit;    // the peers admitted by the mod (bit k: a guest that gave a valid HELLO; a guest's host): only they get frames and files
static void net_event(int e) { if (g_evN < 64) g_ev[g_evN++] = e; }
static int peer_count(void) { int n = 0; for (int k = 1; k <= MAXP; k++) if (g_peers[k] != INVALID_SOCKET) n++; return n; }
static void close_files(void) {
    if (g_tx != INVALID_HANDLE_VALUE) CloseHandle(g_tx); g_tx = INVALID_HANDLE_VALUE; g_txLeft = 0; g_txTo = 0;
    if (g_rx != INVALID_HANDLE_VALUE) CloseHandle(g_rx); g_rx = INVALID_HANDLE_VALUE;
}
// a graceful end: what was sent still arrives (a socket closed with unread data would be reset, losing the last frames, BYE
// or LOBBY|CLOSED)
static void drop_slot(int k, int bEvent) {
    SOCKET s = g_peers[k];
    if (s != INVALID_SOCKET) { char b[4096]; int n = 0; shutdown(s, SD_SEND); while (n++ < 256 && recv(s, b, sizeof b, 0) > 0) { } closesocket(s); if (bEvent) net_event(-k); }
    g_peers[k] = INVALID_SOCKET; g_inLenP[k] = 0;
    g_txTo &= ~(1u << k); g_admit &= ~(1u << k); rep_forget(k);
    if (peer_count() == 0) close_files();
}
static void drop_all(void) { for (int k = 1; k <= MAXP; k++) drop_slot(k, 0); g_evN = 0; close_files(); }
static int take_slot(SOCKET s) {   // a new peer: the first free slot (its buffer made once)
    for (int k = 1; k <= MAXP; k++) if (g_peers[k] == INVALID_SOCKET) {
        if (!g_inP[k]) g_inP[k] = (unsigned char*)VirtualAlloc(NULL, BUFSZ, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (!g_inP[k]) return 0;
        nonblock(s); g_peers[k] = s; g_inLenP[k] = 0; net_event(k); return k;
    }
    return 0;
}
// sends one whole frame to one peer (blocks a little when the socket buffer is full); 0 = that peer is lost
static int send_frame_to(int k, const char* head, int nHead, const char* body, int nBody) {
    unsigned int len = (unsigned int)(nHead + nBody); char hdr[4]; memcpy(hdr, &len, 4);
    const char* parts[3] = { hdr, head, body }; int sizes[3] = { 4, nHead, nBody }; int tries = 0;
    if (k < 1 || k > MAXP || g_peers[k] == INVALID_SOCKET) return 0;
    for (int p = 0; p < 3; p++) {
        int sent = 0;
        while (sent < sizes[p]) {
            int n = send(g_peers[k], parts[p] + sent, sizes[p] - sent, 0);
            if (n > 0) sent += n;
            else if (WSAGetLastError() == WSAEWOULDBLOCK && tries++ < 5000) { sn_unblock(); Sleep(1); }
            else { drop_slot(k, 1); return 0; }
        }
    }
    return 1;
}
static int send_frame_all(const char* head, int nHead, const char* body, int nBody) {
    int n = 0;
    for (int k = 1; k <= MAXP; k++) if (g_peers[k] != INVALID_SOCKET && (g_admit & (1u << k)) && send_frame_to(k, head, nHead, body, nBody)) n++;
    return n;
}
// mpz_net_listen(port) -> 1 ok / 0 failed. Listens on all interfaces.
__declspec(dllexport) int mpz_net_listen(void* L) {
    long long r = 0;
    __try {
        int port = (int)num(arg(L, 1), 0);
        EnterCriticalSection(&g_cs);
        if (g_init && g_listen == INVALID_SOCKET && port > 0) {
            SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
            struct sockaddr_in a; memset(&a, 0, sizeof a); a.sin_family = AF_INET; a.sin_port = htons((u_short)port);
            a.sin_addr.s_addr = htonl(INADDR_ANY);
            if (s != INVALID_SOCKET && bind(s, (struct sockaddr*)&a, sizeof a) == 0 && listen(s, MAXP) == 0) { nonblock(s); g_listen = s; r = 1; }
            else if (s != INVALID_SOCKET) closesocket(s);
        } else if (g_listen != INVALID_SOCKET) r = 1;
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// mpz_net_connect(host, port) -> 1 ok / 0 failed. host is an IPv4 address or a name. Waits at most 2 s. The host is slot 1.
__declspec(dllexport) int mpz_net_connect(void* L) {
    long long r = 0;
    __try {
        char host[256]; int port = (int)num(arg(L, 2), 0);
        if (!arg_path(L, 1, host, sizeof host)) host[0] = 0;
        EnterCriticalSection(&g_cs);
        if (g_init && host[0] && port > 0) {
            drop_all();
            struct addrinfo hints, *res = NULL; memset(&hints, 0, sizeof hints); hints.ai_family = AF_INET; hints.ai_socktype = SOCK_STREAM;
            char sp[16]; sprintf(sp, "%d", port);
            if (getaddrinfo(host, sp, &hints, &res) == 0 && res) {
                SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
                if (s != INVALID_SOCKET) {
                    u_long m = 1; ioctlsocket(s, FIONBIO, &m);
                    connect(s, res->ai_addr, (int)res->ai_addrlen);
                    fd_set w; FD_ZERO(&w); FD_SET(s, &w); struct timeval tv = { 2, 0 };   // the game waits meanwhile: kept short (link.lua spaces the attempts out)
                    int err = 0, el = sizeof err;
                    if (select(0, NULL, &w, NULL, &tv) == 1 && getsockopt(s, SOL_SOCKET, SO_ERROR, (char*)&err, &el) == 0 && err == 0) { int k = take_slot(s); r = k ? 1 : 0; if (!r) closesocket(s); else g_admit |= 1u << k; }
                    else closesocket(s);
                }
                freeaddrinfo(res);
            }
        }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// mpz_net_send(s) -> bytes queued, or -1 when there is no peer. Goes to every admitted peer.
__declspec(dllexport) int mpz_net_send(void* L) {
    long long r = -1;
    __try {
        size_t n = 0; const char* s = str(arg(L, 1), &n);
        EnterCriticalSection(&g_cs);
        if (s && n < BUFSZ - 8 && !(n > 0 && ((unsigned char)s[0] == FILE_MARK || (unsigned char)s[0] == REP_MARK))) { if (send_frame_all(s, (int)n, NULL, 0) > 0) r = (long long)n; }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// mpz_net_send_to(slot, s) -> bytes queued, or -1 when that peer is not there
__declspec(dllexport) int mpz_net_send_to(void* L) {
    long long r = -1;
    __try {
        int k = (int)num(arg(L, 1), 0); size_t n = 0; const char* s = str(arg(L, 2), &n);
        EnterCriticalSection(&g_cs);
        if (s && n < BUFSZ - 8 && !(n > 0 && ((unsigned char)s[0] == FILE_MARK || (unsigned char)s[0] == REP_MARK))) { if (send_frame_to(k, s, (int)n, NULL, 0)) r = (long long)n; }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// pushes a part of the file being sent to its peers; ends with the text frame "FILE|END|<size>|<sent>"
static void pump_file(void) {
    static char buf[CHUNK]; char mark = FILE_MARK;
    for (int i = 0; i < 6 && g_tx != INVALID_HANDLE_VALUE; i++) {
        DWORD got = 0;
        if (!g_txTo) { CloseHandle(g_tx); g_tx = INVALID_HANDLE_VALUE; g_txLeft = 0; return; }   // every receiver left
        if (g_txLeft > 0 && ReadFile(g_tx, buf, CHUNK, &got, NULL) && got > 0) {
            for (int k = 1; k <= MAXP; k++) if (g_txTo & (1u << k)) send_frame_to(k, &mark, 1, buf, (int)got);
            g_txLeft -= got;
        } else {
            char end[64]; int n = sprintf(end, "FILE|END|%lld|%lld", g_txSize, g_txSize - g_txLeft);
            CloseHandle(g_tx); g_tx = INVALID_HANDLE_VALUE;
            for (int k = 1; k <= MAXP; k++) if (g_txTo & (1u << k)) send_frame_to(k, end, n, NULL, 0);
            g_txTo = 0;
        }
    }
}
// mpz_net_poll() -> length of the next received text frame (readable with mpz_net_word; its sender: mpz_net_from), -1 if
// none, -2 if there is no peer at all. File frames are written to the file opened by mpz_file_recv and never shown to Lua.
static int g_rr;   // the next slot read first: every peer is served in turn
__declspec(dllexport) int mpz_net_poll(void* L) {
    long long r = -1;
    __try {
        EnterCriticalSection(&g_cs);
        if (g_listen != INVALID_SOCKET) {
            for (int i = 0; i < MAXP; i++) {
                SOCKET s = accept(g_listen, NULL, NULL);
                if (s == INVALID_SOCKET) break;
                if (!take_slot(s)) { closesocket(s); break; }   // full: refused
            }
        }
        if (peer_count() == 0) r = -2;
        else {
            pump_file(); rep_pump();
            for (int j = 0; j < MAXP && r == -1; j++) {
                int k = 1 + (g_rr + j) % MAXP;
                for (int round = 0; round < 64 && g_peers[k] != INVALID_SOCKET && r == -1; round++) {
                    unsigned char* in = g_inP[k];
                    if (g_inLenP[k] < BUFSZ) {
                        int n = recv(g_peers[k], (char*)in + g_inLenP[k], BUFSZ - g_inLenP[k], 0);
                        if (n > 0) g_inLenP[k] += n;
                        else if (n == 0 || WSAGetLastError() != WSAEWOULDBLOCK) { drop_slot(k, 1); break; }
                    }
                    if (g_inLenP[k] < 4) break;
                    unsigned int len; memcpy(&len, in, 4);
                    if (len >= BUFSZ - 4) { drop_slot(k, 1); break; }
                    if ((unsigned int)g_inLenP[k] < 4 + len) break;
                    if (len > 0 && in[4] == REP_MARK) rep_bytes(k, (const char*)in + 5, (int)len - 1);
                    else if (len > 0 && in[4] == FILE_MARK) {
                        DWORD wr = 0;
                        if (g_rx != INVALID_HANDLE_VALUE) { WriteFile(g_rx, in + 5, len - 1, &wr, NULL); g_rxGot += wr; }
                    } else {
                        memset(g_frame, 0, ((len + 15) & ~7u) < BUFSZ ? ((len + 15) & ~7u) : BUFSZ); memcpy(g_frame, in + 4, len); g_frameLen = (int)len;
                        r = len; g_from = k; g_rr = k % MAXP;   // next time the following slot is read first
                    }
                    memmove(in, in + 4 + len, g_inLenP[k] - 4 - len); g_inLenP[k] -= 4 + len;
                }
            }
            if (r == -1 && peer_count() == 0) r = -2;
        }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// mpz_net_word(i) -> 8 bytes of the current frame at offset i*8, as an integer
__declspec(dllexport) int mpz_net_word(void* L) {
    __try {
        long long i = num(arg(L, 1), 0), v = 0;
        if (i >= 0 && i * 8 < BUFSZ) memcpy(&v, g_frame + i * 8, 8);
        return ret_int(L, v);
    } __except (1) { return 0; }
}
// mpz_net_from() -> the slot (1..MAXP) of the peer that sent the last frame given by mpz_net_poll
__declspec(dllexport) int mpz_net_from(void* L) { return ret_int(L, g_from); }
// mpz_net_event() -> +slot: a peer arrived, -slot: a peer left, 0: nothing new (oldest first)
__declspec(dllexport) int mpz_net_event(void* L) {
    __try {
        int e = 0;
        EnterCriticalSection(&g_cs);
        if (g_evN > 0) { e = g_ev[0]; memmove(g_ev, g_ev + 1, (g_evN - 1) * sizeof(int)); g_evN--; }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, e);
    } __except (1) { return 0; }
}
// mpz_net_drop(slot) -> 1: that peer is closed (gracefully), its departure reported
__declspec(dllexport) int mpz_net_drop(void* L) {
    __try { int k = (int)num(arg(L, 1), 0); EnterCriticalSection(&g_cs); if (k >= 1 && k <= MAXP) drop_slot(k, 1); LeaveCriticalSection(&g_cs); return ret_int(L, 1); }
    __except (1) { return 0; }
}
// mpz_net_admit(slot, 1|0) -> 1: that peer gets (or no longer gets) the frames sent to every peer and the files
__declspec(dllexport) int mpz_net_admit(void* L) {
    __try { int k = (int)num(arg(L, 1), 0); long long on = num(arg(L, 2), 1); EnterCriticalSection(&g_cs);
        if (k >= 1 && k <= MAXP && g_peers[k] != INVALID_SOCKET) { if (on) g_admit |= 1u << k; else g_admit &= ~(1u << k); }
        LeaveCriticalSection(&g_cs); return ret_int(L, 1); } __except (1) { return 0; }
}
// mpz_net_count() -> the peers connected now
__declspec(dllexport) int mpz_net_count(void* L) { return ret_int(L, peer_count()); }
// mpz_net_close(): every peer, and the listening socket
__declspec(dllexport) int mpz_net_close(void* L) {
    EnterCriticalSection(&g_cs); drop_all();
    if (g_listen != INVALID_SOCKET) closesocket(g_listen); g_listen = INVALID_SOCKET;
    LeaveCriticalSection(&g_cs); return 0;
}

// ---------------------------------------------------------------- file transfer over the link (save games)
// mpz_file_send(path [, mask]) -> size, or -1. Sends "FILE|BEGIN|<size>" to every admitted peer connected now (or those of mask), then the bytes a part at a time
// from mpz_net_poll, then "FILE|END|<size>|<sent>". A peer that arrives meanwhile is not sent this file.
__declspec(dllexport) int mpz_file_send(void* L) {
    long long r = -1;
    __try {
        char p[MAX_PATH * 3];
        EnterCriticalSection(&g_cs);
        unsigned int mask = (unsigned int)num(arg(L, 2), 0xFFFF);   // optional: the slots it goes to (bit k), every admitted peer by default
        if (arg_path(L, 1, p, sizeof p) && peer_count() > 0 && g_tx == INVALID_HANDLE_VALUE) {
            HANDLE f = open_utf8(p, 0); LARGE_INTEGER sz;
            if (f != INVALID_HANDLE_VALUE && GetFileSizeEx(f, &sz)) {
                char b[64]; int k = sprintf(b, "FILE|BEGIN|%lld", sz.QuadPart);
                g_txTo = 0;
                for (int j = 1; j <= MAXP; j++) if (g_peers[j] != INVALID_SOCKET && (g_admit & (1u << j)) && (mask & (1u << j)) && send_frame_to(j, b, k, NULL, 0)) g_txTo |= 1u << j;
                if (g_txTo) { g_tx = f; g_txLeft = g_txSize = sz.QuadPart; r = sz.QuadPart; } else CloseHandle(f);
            } else if (f != INVALID_HANDLE_VALUE) CloseHandle(f);
        }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// mpz_file_recv(path) -> 1 if the file could be created: the file frames that follow go into it
__declspec(dllexport) int mpz_file_recv(void* L) {
    long long r = 0;
    __try {
        char p[MAX_PATH * 3];
        EnterCriticalSection(&g_cs);
        if (g_rx != INVALID_HANDLE_VALUE) { CloseHandle(g_rx); g_rx = INVALID_HANDLE_VALUE; }
        if (arg_path(L, 1, p, sizeof p)) { g_rx = open_utf8(p, 1); g_rxGot = 0; r = g_rx != INVALID_HANDLE_VALUE; }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// mpz_file_done() -> bytes written; closes the received file
__declspec(dllexport) int mpz_file_done(void* L) {
    __try {
        EnterCriticalSection(&g_cs);
        if (g_rx != INVALID_HANDLE_VALUE) { CloseHandle(g_rx); g_rx = INVALID_HANDLE_VALUE; }
        long long r = g_rxGot;
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
// mpz_file_progress() -> bytes still to send, 0 when nothing is being sent (a receiver that left ends the sending);
// mpz_file_progress(1) -> bytes received so far
__declspec(dllexport) int mpz_file_progress(void* L) {
    __try {
        if (num(arg(L, 1), 0) == 1) return ret_int(L, g_rxGot);
        return ret_int(L, g_tx != INVALID_HANDLE_VALUE ? g_txLeft : 0);
    } __except (1) { return 0; }
}
// mpz_file_copy(from, to) -> 1 ok. Plain local copy (used to put a received save in the game's save folder).
__declspec(dllexport) int mpz_file_copy(void* L) {
    long long r = 0;
    __try {
        char a[MAX_PATH * 3], b[MAX_PATH * 3]; wchar_t wa[MAX_PATH * 2], wb[MAX_PATH * 2];
        if (arg_path(L, 1, a, sizeof a) && arg_path(L, 2, b, sizeof b) && MultiByteToWideChar(CP_UTF8, 0, a, -1, wa, MAX_PATH * 2) && MultiByteToWideChar(CP_UTF8, 0, b, -1, wb, MAX_PATH * 2))
            r = CopyFileW(wa, wb, FALSE) ? 1 : 0;
        return ret_int(L, r);
    } __except (1) { return 0; }
}

// ---------------------------------------------------------------- small texts for the menu
#pragma comment(lib, "user32.lib")
static char g_txt[1024];
// mpz_text(kind) -> length of the text now held. kind 2: the clipboard's text (start of its first line, printable ASCII only,
// 255 characters at most; read only when the player opens the multiplayer menu, to offer the host's address without typing),
// kind 3: this PC's IPv4 addresses, comma separated. Read with mpz_text_word(i), 8 bytes per word.
__declspec(dllexport) int mpz_text(void* L) {
    __try {
        long long k = num(arg(L, 1), 0); g_txt[0] = 0;
        if (k == 2) {
            if (OpenClipboard(NULL)) {
                HANDLE h = GetClipboardData(CF_UNICODETEXT);
                if (h) { const wchar_t* w = (const wchar_t*)GlobalLock(h);
                    if (w) { int n = 0; while (*w == L' ' || *w == L'\t') w++;
                        for (; *w >= 0x20 && *w < 0x7f && n < 255; w++) g_txt[n++] = (char)*w;
                        g_txt[n] = 0; GlobalUnlock(h); } }
                CloseClipboard();
            }
        } else if (k == 3) {
            char hn[256];
            if (g_init && gethostname(hn, sizeof hn) == 0) {
                struct addrinfo hints, *res = NULL, *p; memset(&hints, 0, sizeof hints); hints.ai_family = AF_INET; hints.ai_socktype = SOCK_STREAM;
                if (getaddrinfo(hn, NULL, &hints, &res) == 0) {
                    for (p = res; p; p = p->ai_next) {
                        unsigned char* b = (unsigned char*)&((struct sockaddr_in*)p->ai_addr)->sin_addr; char a[32];
                        sprintf(a, "%u.%u.%u.%u", b[0], b[1], b[2], b[3]);
                        if (strlen(g_txt) + strlen(a) + 2 < sizeof g_txt) { if (g_txt[0]) strcat(g_txt, ","); strcat(g_txt, a); }
                    }
                    freeaddrinfo(res);
                }
            }
        }
        return ret_int(L, (long long)strlen(g_txt));
    } __except (1) { return 0; }
}
__declspec(dllexport) int mpz_text_word(void* L) {
    __try { long long i = num(arg(L, 1), 0), v = 0; size_t n = strlen(g_txt);
        if (i >= 0 && (size_t)(i * 8) < n) { size_t k = n - i * 8; if (k > 8) k = 8; memcpy(&v, g_txt + i * 8, k); }
        return ret_int(L, v); } __except (1) { return 0; }
}
// mpz_file_write(name, text) -> 1 written. A small text file of the data folder (a bare file name, no folder).
__declspec(dllexport) int mpz_file_write(void* L) {
    __try {
        char name[128], p[MAX_PATH * 3]; long long r = 0; size_t n = 0; const char* t = str(arg(L, 2), &n);
        if (arg_path(L, 1, name, sizeof name) && t && n < 65536 && !strpbrk(name, "\\/:")) {
            path(p, name); HANDLE h = open_utf8(p, 1);
            if (h != INVALID_HANDLE_VALUE) { DWORD w = 0; r = WriteFile(h, t, (DWORD)n, &w, NULL) && w == n; CloseHandle(h); }
        }
        return ret_int(L, r);
    } __except (1) { return 0; }
}

// ---------------------------------------------------------------- JavaScript of the game's interface pages
// The game's interface is made of web pages run by V8 (v8.dll, a library shipped next to the game). Through V8's public,
// exported API only, a script given by the mod is run in the page: no file and no code of the game is modified.
// mpz_js_init must only be called once the main menu is displayed: before that, V8 may not be initialised by the game.
//   mpz_js_init()          -> 1 ready, 0 v8.dll or one of its functions missing, -1 no JavaScript engine on this thread yet
//   mpz_js_set(slot, code) -> 1. slot 0: run once, in the next page that runs JavaScript (development); its result goes to
//                             js_out.txt. slot 1: run once in every page (each page tests by itself whether it is its own).
//   mpz_js_stat(k)         -> counters: 0 runs, 1 errors, 2 callbacks seen (+1000000 per engine hooked), 3 pages seen, 4 engines found
typedef void (*js_cb)(void*);
static struct {
    void* (*TryGetCurrent)(void);
    void  (*AddCallCompleted)(void*, js_cb);
    void** (*EnteredContext)(void*, void**);
    void  (*HandleScopeNew)(void*, void*); void (*HandleScopeDel)(void*);
    void  (*TryCatchNew)(void*, void*);    void (*TryCatchDel)(void*);
    char  (*HasCaught)(void*);             void** (*Exception)(void*, void**);
    void** (*NewFromUtf8)(void**, void*, const char*, int, int);
    void** (*Compile)(void**, void*, void*, void*);
    void** (*Run)(void*, void**, void*);
    void  (*Utf8New)(void*, void*, void*); void (*Utf8Del)(void*); char* (*Utf8Str)(void*);
    void** (*Global)(void*, void**);       int (*IdentityHash)(void*);
} V;
static void* g_iso; static int g_jsReady, g_jsIn;
static char* g_jsCode[2]; static volatile long g_jsArmed[2];
static int g_jsSeen[64], g_jsSeenN; static long long g_jsStat[6];

static void js_out(const char* tag, const char* s) {
    char p[MAX_PATH * 3]; path(p, "js_out.txt"); HANDLE h = open_utf8(p, 1);
    if (h != INVALID_HANDLE_VALUE) { DWORD w; WriteFile(h, tag, (DWORD)strlen(tag), &w, NULL); WriteFile(h, s, (DWORD)strlen(s), &w, NULL); CloseHandle(h); }
}
// runs one script in the context that has just finished a call; returns 1 when it ran without a JavaScript error
static int js_run(void* iso, void* ctx, const char* code, int keep) {
    char tc[256], u8[64]; void *src = NULL, *scr = NULL, *val = NULL; int ok = 0;
    V.TryCatchNew(tc, iso);
    V.NewFromUtf8((void**)&src, iso, code, 0, -1);
    if (src) V.Compile((void**)&scr, ctx, src, NULL);
    if (scr) V.Run(scr, (void**)&val, ctx);
    if (val && !V.HasCaught(tc)) { ok = 1;
        if (keep) { V.Utf8New(u8, iso, val); char* t = V.Utf8Str(u8); js_out("OK\n", t ? t : ""); V.Utf8Del(u8); }
    } else { void* ex = NULL; g_jsStat[1]++;
        if (V.HasCaught(tc)) V.Exception(tc, (void**)&ex);
        if (ex) { V.Utf8New(u8, iso, ex); char* t = V.Utf8Str(u8); js_out(keep ? "ERROR\n" : "ERROR (page script)\n", t ? t : "?"); V.Utf8Del(u8); }
        else js_out("ERROR\n", src ? (scr ? "run failed" : "compile failed") : "string failed");
    }
    V.TryCatchDel(tc);
    return ok;
}
// ---- the bridge between the mod's Lua and the script it installed in the page (window.MPZ)
// Lua -> page: mpz_js_push(code) queues a piece of script; page -> Lua: the page pushes texts into window.__mpzOut, which
// the library collects (about 30 times per second) into an inbox read by mpz_js_take() / mpz_big_word(i).
static CRITICAL_SECTION g_jsLock; static int g_jsLockInit;
static char* g_jsQueue; static size_t g_jsQueueLen;       // waiting to be run in the page (Lua thread writes)
static char* g_jsPending; static size_t g_jsPendingLen;   // taken by the page's thread, not delivered yet
static char* g_jsInbox; static size_t g_jsInboxLen;       // what the page said, entries separated by \x1e
static char* g_big; static size_t g_bigLen;               // the large text now held for Lua
static ULONGLONG g_jsLastPump; static volatile long g_jsBridge;
static void js_lock(void) { if (!g_jsLockInit) { InitializeCriticalSection(&g_jsLock); g_jsLockInit = 1; } EnterCriticalSection(&g_jsLock); }
static void js_unlock(void) { LeaveCriticalSection(&g_jsLock); }
static int buf_add(char** b, size_t* n, const char* t, size_t k, size_t cap) {
    if (*n + k + 1 > cap) return 0;
    char* r = *b ? (char*)HeapReAlloc(GetProcessHeap(), 0, *b, *n + k + 1) : (char*)HeapAlloc(GetProcessHeap(), 0, k + 1);
    if (!r) return 0;
    memcpy(r + *n, t, k); r[*n + k] = 0; *b = r; *n += k; return 1;
}
static void big_set(const char* t, size_t k) {
    if (g_big) { HeapFree(GetProcessHeap(), 0, g_big); g_big = NULL; } g_bigLen = 0;
    if (t && k) buf_add(&g_big, &g_bigLen, t, k, 64u * 1024 * 1024);
}
static void js_pump(void* iso, void* ctx) {
    static const char head[] = "(function(){if(!window.MPZ||!window.__mpzOut)return '\\u0001';try{";
    static const char tail[] = "\n}catch(e){window.__mpzOut.push('err\\u001f'+String(e));}var o=window.__mpzOut;return o.length?o.splice(0,o.length).join('\\u001e'):'';})()";
    char* code = NULL; size_t n = 0; char tc[256], u8[64]; void *src = NULL, *scr = NULL, *val = NULL; int back = 1;
    js_lock();
    if (g_jsQueue) { buf_add(&g_jsPending, &g_jsPendingLen, g_jsQueue, g_jsQueueLen, 16u * 1024 * 1024); HeapFree(GetProcessHeap(), 0, g_jsQueue); g_jsQueue = NULL; g_jsQueueLen = 0; }
    js_unlock();
    buf_add(&code, &n, head, sizeof head - 1, 32u * 1024 * 1024);
    if (g_jsPending) buf_add(&code, &n, g_jsPending, g_jsPendingLen, 32u * 1024 * 1024);
    buf_add(&code, &n, tail, sizeof tail - 1, 32u * 1024 * 1024);
    if (!code) return;
    V.TryCatchNew(tc, iso);
    V.NewFromUtf8((void**)&src, iso, code, 0, (int)n);
    if (src) V.Compile((void**)&scr, ctx, src, NULL);
    if (scr) V.Run(scr, (void**)&val, ctx);
    if (val && !V.HasCaught(tc)) {
        V.Utf8New(u8, iso, val); char* t = V.Utf8Str(u8);
        if (t && t[0] == 1) back = 0;                        // not the mod's page (or not installed yet): the queue waits
        else if (t && t[0]) { js_lock(); if (g_jsInboxLen) buf_add(&g_jsInbox, &g_jsInboxLen, "\x1e", 1, 8u * 1024 * 1024); buf_add(&g_jsInbox, &g_jsInboxLen, t, strlen(t), 8u * 1024 * 1024); js_unlock(); }
        V.Utf8Del(u8);
    } else { g_jsStat[1]++;   // a queued piece that does not compile is dropped, with a trace
        void* ex = NULL; if (V.HasCaught(tc)) V.Exception(tc, (void**)&ex);
        if (ex) { V.Utf8New(u8, iso, ex); char* t = V.Utf8Str(u8); js_out("ERROR (bridge)\n", t ? t : "?"); V.Utf8Del(u8); }
    }
    V.TryCatchDel(tc);
    HeapFree(GetProcessHeap(), 0, code);
    if (back && g_jsPending) { HeapFree(GetProcessHeap(), 0, g_jsPending); g_jsPending = NULL; g_jsPendingLen = 0; }
}
static void js_completed(void* iso) {
    g_jsStat[2]++;
    if (g_jsIn) return;
    if (!g_jsArmed[0] && !g_jsArmed[1]) {
        if (!g_jsBridge) return;
        ULONGLONG t = GetTickCount64(); if (t - g_jsLastPump < 30) return;
    }
    g_jsIn = 1;
    __try {
        char hs[64]; void *ctx = NULL, *glob = NULL;
        V.HandleScopeNew(hs, iso);
        V.EnteredContext(iso, (void**)&ctx);
        if (ctx) {
            if (g_jsArmed[0] && g_jsCode[0]) { g_jsArmed[0] = 0; g_jsStat[0]++; js_run(iso, ctx, g_jsCode[0], 1); }
            if (g_jsArmed[1] && g_jsCode[1]) {
                V.Global(ctx, (void**)&glob);
                int h = glob ? V.IdentityHash(glob) : 0, i, seen = 0;
                for (i = 0; i < 64 && i < g_jsSeenN; i++) if (g_jsSeen[i] == h) { seen = 1; break; }
                if (h && !seen) { g_jsSeen[g_jsSeenN % 64] = h; g_jsSeenN++; g_jsStat[3]++; g_jsStat[0]++; js_run(iso, ctx, g_jsCode[1], 0); }
            }
            if (g_jsBridge) { ULONGLONG t = GetTickCount64(); if (t - g_jsLastPump >= 30) { g_jsLastPump = t; js_pump(iso, ctx); } }
        }
        V.HandleScopeDel(hs);
    } __except (1) { g_jsStat[1] += 1000000; g_jsArmed[0] = g_jsArmed[1] = 0; }   // never again after a fault
    g_jsIn = 0;
}
static void* g_isoAll[4]; static int g_isoN;
static DWORD g_jsKey; static HANDLE g_jsScan;
static void (*g_jsReqInt)(void*, void (*)(void*, void*), void*);
static long (__stdcall *g_jsNtQ)(HANDLE, int, void*, unsigned long, unsigned long*);
static void js_interrupt(void* iso, void* data);
// An engine is attached to its thread only while JavaScript runs: a watcher looks at the threads' slot about once per
// millisecond until it has seen the engine (2 minutes at most), then asks V8 to call back on the engine's own thread.
static DWORD WINAPI js_scan(LPVOID p) {
    unsigned char* teb[256]; int nTeb = 0, round;
    for (round = 0; round < 120000 && g_isoN < 4; round++) {
        if (round % 1000 == 0) {   // the list of threads, once per second
            HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0); THREADENTRY32 te; te.dwSize = sizeof te; nTeb = 0;
            if (snap != INVALID_HANDLE_VALUE) {
                if (Thread32First(snap, &te)) do {
                    if (te.th32OwnerProcessID != GetCurrentProcessId() || te.th32ThreadID == GetCurrentThreadId()) continue;
                    HANDLE th = OpenThread(THREAD_QUERY_INFORMATION, FALSE, te.th32ThreadID); if (!th) continue;
                    struct { long st; void* teb; void* a; void* b; void* c; long d; long e; } bi; memset(&bi, 0, sizeof bi);
                    if (g_jsNtQ(th, 0, &bi, sizeof bi, NULL) >= 0 && bi.teb && nTeb < 256) teb[nTeb++] = (unsigned char*)bi.teb;
                    CloseHandle(th);
                } while (Thread32Next(snap, &te));
                CloseHandle(snap);
            }
        }
        int i;
        for (i = 0; i < nTeb; i++) {
            void* iso = NULL;
            __try {
                if (g_jsKey < 64) iso = *(void**)(teb[i] + 0x1480 + g_jsKey * 8);
                else { void** ex = *(void***)(teb[i] + 0x1780); if (ex) iso = ex[g_jsKey - 64]; }
            } __except (1) { iso = NULL; }
            if (iso) { int k, dup = 0; for (k = 0; k < g_isoN; k++) if (g_isoAll[k] == iso) dup = 1;
                if (!dup && g_isoN < 4) {
                    // an engine is a large block of private, writable memory: anything else in the slot is ignored
                    MEMORY_BASIC_INFORMATION mi; int good = 0;
                    if (((size_t)iso & 7) == 0 && VirtualQuery(iso, &mi, sizeof mi) && mi.State == MEM_COMMIT && mi.Type == MEM_PRIVATE
                        && (mi.Protect & PAGE_READWRITE) && !(mi.Protect & PAGE_GUARD)
                        && (size_t)((char*)mi.BaseAddress + mi.RegionSize - (char*)iso) >= 0x8000) good = 1;
                    if (good) { g_isoAll[g_isoN++] = iso; g_jsStat[4]++;
                        __try { g_jsReqInt(iso, js_interrupt, NULL); } __except (1) { g_jsStat[1] += 1000000; return 0; } }
                    else g_jsStat[5]++;
                } }
        }
        if (g_isoN && round % 1000 == 999 && g_jsStat[2] >= 1000000) break;   // found and the callback is in place
        Sleep(1);
    }
    return 0;
}
static void js_interrupt(void* iso, void* data) { g_jsStat[2] += 1000000; g_jsReady = 1; V.AddCallCompleted(iso, js_completed); }   // on the engine's own thread
__declspec(dllexport) int mpz_js_init(void* L) {
    __try {
        if (g_jsReady) return ret_int(L, 1);
        HMODULE h = GetModuleHandleA("v8.dll"); if (!h) return ret_int(L, 0);
        static const char* n[] = { "?TryGetCurrent@Isolate@v8@@SAPEAV12@XZ", "?AddCallCompletedCallback@Isolate@v8@@QEAAXP6AXPEAV12@@Z@Z",
            "?GetEnteredOrMicrotaskContext@Isolate@v8@@QEAA?AV?$Local@VContext@v8@@@2@XZ",
            "??0HandleScope@v8@@QEAA@PEAVIsolate@1@@Z", "??1HandleScope@v8@@QEAA@XZ", "??0TryCatch@v8@@QEAA@PEAVIsolate@1@@Z", "??1TryCatch@v8@@QEAA@XZ",
            "?HasCaught@TryCatch@v8@@QEBA_NXZ", "?Exception@TryCatch@v8@@QEBA?AV?$Local@VValue@v8@@@2@XZ",
            "?NewFromUtf8@String@v8@@SA?AV?$MaybeLocal@VString@v8@@@2@PEAVIsolate@2@PEBDW4NewStringType@2@H@Z",
            "?Compile@Script@v8@@SA?AV?$MaybeLocal@VScript@v8@@@2@V?$Local@VContext@v8@@@2@V?$Local@VString@v8@@@2@PEAVScriptOrigin@2@@Z",
            "?Run@Script@v8@@QEAA?AV?$MaybeLocal@VValue@v8@@@2@V?$Local@VContext@v8@@@2@@Z",
            "??0Utf8Value@String@v8@@QEAA@PEAVIsolate@2@V?$Local@VValue@v8@@@2@@Z", "??1Utf8Value@String@v8@@QEAA@XZ", "??DUtf8Value@String@v8@@QEAAPEADXZ",
            "?Global@Context@v8@@QEAA?AV?$Local@VObject@v8@@@2@XZ", "?GetIdentityHash@Object@v8@@QEAAHXZ" };
        void** f = (void**)&V; int i;
        for (i = 0; i < (int)(sizeof n / sizeof n[0]); i++) { f[i] = (void*)GetProcAddress(h, n[i]); if (!f[i]) return ret_int(L, 0); }
        g_iso = V.TryGetCurrent();
        if (g_iso) { V.AddCallCompleted(g_iso, js_completed); g_jsReady = 1; return ret_int(L, 1); }
        // The pages run on another thread. V8 keeps each thread's engine in a Windows thread-local slot: the slot number is
        // read from V8's own TryGetCurrent (mov ecx,[key] ; jmp TlsGetValue), then looked up in the other threads.
        // The callback is installed by V8's thread-safe RequestInterrupt, which runs it on the engine's own thread.
        {
            unsigned char* c = (unsigned char*)V.TryGetCurrent; int hop = 0, found = 0; DWORD key;
            void (*ReqInt)(void*, void (*)(void*, void*), void*) = (void (*)(void*, void (*)(void*, void*), void*))GetProcAddress(h, "?RequestInterrupt@Isolate@v8@@QEAAXP6AXPEAV12@PEAX@Z1@Z");
            long (__stdcall *NtQ)(HANDLE, int, void*, unsigned long, unsigned long*) = (long (__stdcall *)(HANDLE, int, void*, unsigned long, unsigned long*))GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtQueryInformationThread");
            while (c[0] == 0xE9 && hop++ < 3) c = c + 5 + *(int*)(c + 1);
            if (!ReqInt || !NtQ || c[0] != 0x8B || c[1] != 0x0D || c[6] != 0x48 || c[7] != 0xFF || c[8] != 0x25) return ret_int(L, -3);
            key = *(DWORD*)(c + 6 + *(int*)(c + 2));
            if (key >= 1088) return ret_int(L, -4);
            g_jsKey = key; g_jsReqInt = ReqInt; g_jsNtQ = NtQ; (void)found;
            if (!g_jsScan) g_jsScan = CreateThread(NULL, 0, js_scan, NULL, 0, NULL);
            return ret_int(L, g_jsScan ? 2 : -5);   // 2: looking for the engine (mpz_js_stat(4) says when it is found)
        }
    } __except (1) { return ret_int(L, -2); }
}
__declspec(dllexport) int mpz_js_set(void* L) {
    __try {
        long long k = num(arg(L, 1), 0); size_t n = 0; const char* t = str(arg(L, 2), &n);
        if (k < 0 || k > 1 || !t || n == 0 || n > 4 * 1024 * 1024) return ret_int(L, 0);
        char* c = (char*)HeapAlloc(GetProcessHeap(), 0, n + 1); if (!c) return ret_int(L, 0);
        memcpy(c, t, n); c[n] = 0;
        g_jsArmed[k] = 0; g_jsCode[k] = c;            // the previous text is left allocated: a callback may still read it
        if (k == 1) g_jsSeenN = 0;
        g_jsArmed[k] = 1;
        return ret_int(L, 1);
    } __except (1) { return 0; }
}
__declspec(dllexport) int mpz_js_stat(void* L) {
    __try { long long k = num(arg(L, 1), 0); return ret_int(L, k >= 0 && k < 6 ? g_jsStat[k] : 0); } __except (1) { return 0; }
}

// mpz_js_push(code) -> 1: a piece of script for the mod's page, run in order with the others
__declspec(dllexport) int mpz_js_push(void* L) {
    __try {
        size_t n = 0; const char* t = str(arg(L, 1), &n); int ok;
        if (!t || !n) return ret_int(L, 0);
        js_lock(); ok = buf_add(&g_jsQueue, &g_jsQueueLen, t, n, 8u * 1024 * 1024) && buf_add(&g_jsQueue, &g_jsQueueLen, "\n;", 2, 8u * 1024 * 1024); js_unlock();
        g_jsBridge = 1;
        return ret_int(L, ok);
    } __except (1) { return 0; }
}
// mpz_js_take() -> length of what the page said since the last call (entries separated by \x1e), read with mpz_big_word(i)
__declspec(dllexport) int mpz_js_take(void* L) {
    __try {
        js_lock(); big_set(g_jsInbox, g_jsInboxLen);
        if (g_jsInbox) { HeapFree(GetProcessHeap(), 0, g_jsInbox); g_jsInbox = NULL; g_jsInboxLen = 0; }
        js_unlock();
        return ret_int(L, (long long)g_bigLen);
    } __except (1) { return 0; }
}
__declspec(dllexport) int mpz_big_word(void* L) {
    __try { long long i = num(arg(L, 1), 0), v = 0;
        if (g_big && i >= 0 && (size_t)(i * 8) < g_bigLen) { size_t k = g_bigLen - i * 8; if (k > 8) k = 8; memcpy(&v, g_big + i * 8, k); }
        return ret_int(L, v); } __except (1) { return 0; }
}

// ---------------------------------------------------------------- Steam (the game's own, already started, steam_api64.dll)
// Only public functions of Steam's API are called, as any game or mod does: the player's name, the "join" line shown to
// friends, the invitation window, and the invitation a friend accepted. Nothing is started or initialised by the mod.
//   mpz_steam(1)        -> the player's Steam name (text read with mpz_big_word)
//   mpz_steam(3, text)  -> 1: friends may join, and invitations carry this text ("+mpzoo_connect address:port,...")
//   mpz_steam(4, text)  -> 1: opens Steam's invitation window
//   mpz_steam(5)        -> 1: the "join" line is removed
//   mpz_steam(6)        -> the invitation accepted since the last call (the text after +mpzoo_connect), also the one the
//                          game was started with; length 0 when there is none
static struct { void** vt; unsigned char flags; int id; } g_steamCb;
static void* g_steamVt[3]; static int g_steamReg, g_steamCmdSeen; static char g_steamJoin[300];
static void steam_run_result(void* self, void* p, char io, unsigned long long h) { }
static void steam_run(void* self, void* p) {   // GameRichPresenceJoinRequested_t { CSteamID friend; char connect[256]; }
    __try { if (p) { js_lock(); memcpy(g_steamJoin, (char*)p + 8, 256); g_steamJoin[256] = 0; js_unlock(); } } __except (1) { }
}
static int steam_size(void* self) { return 8 + 256; }
static void* steam_fn(const char* name) { HMODULE h = GetModuleHandleA("steam_api64.dll"); return h ? (void*)GetProcAddress(h, name) : NULL; }
static void* steam_friends(void) { void* (*f)(void) = (void* (*)(void))steam_fn("SteamAPI_SteamFriends_v018"); return f ? f() : NULL; }
__declspec(dllexport) int mpz_steam(void* L) {
    __try {
        long long k = num(arg(L, 1), 0); size_t n = 0; const char* t = str(arg(L, 2), &n); char text[256];
        void* fr = steam_friends();
        if (!fr) return ret_int(L, k == 1 || k == 6 ? 0 : -1);
        if (t && n < sizeof text) { memcpy(text, t, n); text[n] = 0; } else text[0] = 0;
        if (k == 1) {
            const char* (*f)(void*) = (const char* (*)(void*))steam_fn("SteamAPI_ISteamFriends_GetPersonaName");
            const char* name = f ? f(fr) : NULL; big_set(name, name ? strlen(name) : 0);
            return ret_int(L, (long long)g_bigLen);
        }
        if (k == 3) {
            char (*f)(void*, const char*, const char*) = (char (*)(void*, const char*, const char*))steam_fn("SteamAPI_ISteamFriends_SetRichPresence");
            if (!f || !text[0]) return ret_int(L, 0);
            f(fr, "status", "MPZoo"); return ret_int(L, f(fr, "connect", text) ? 1 : 0);
        }
        if (k == 4) {
            void (*f)(void*, const char*) = (void (*)(void*, const char*))steam_fn("SteamAPI_ISteamFriends_ActivateGameOverlayInviteDialogConnectString");
            if (!f || !text[0]) return ret_int(L, 0);
            f(fr, text); return ret_int(L, 1);
        }
        if (k == 5) {
            void (*f)(void*) = (void (*)(void*))steam_fn("SteamAPI_ISteamFriends_ClearRichPresence");
            if (f) f(fr); return ret_int(L, f ? 1 : 0);
        }
        if (k == 6) {
            char got[300]; const char* key = "+mpzoo_connect"; const char* q;
            if (!g_steamReg) {   // told by Steam when the player accepts an invitation or clicks "Join game" on a friend
                void (*reg)(void*, int) = (void (*)(void*, int))steam_fn("SteamAPI_RegisterCallback");
                g_steamVt[0] = (void*)steam_run_result; g_steamVt[1] = (void*)steam_run; g_steamVt[2] = (void*)steam_size;   // MSVC's order for CCallbackBase
                g_steamCb.vt = g_steamVt; g_steamCb.flags = 0; g_steamCb.id = 337;
                if (reg) reg(&g_steamCb, 337);
                g_steamReg = 1;
            }
            js_lock(); memcpy(got, g_steamJoin, sizeof got); g_steamJoin[0] = 0; js_unlock();
            if (!got[0] && !g_steamCmdSeen) {   // the game was started by an accepted invitation
                const char* cl = GetCommandLineA(); g_steamCmdSeen = 1;
                if (cl) { size_t m = strlen(cl); if (m >= sizeof got) m = sizeof got - 1; memcpy(got, cl, m); got[m] = 0; if (!strstr(got, key)) got[0] = 0; }
            }
            q = strstr(got, key);
            if (!q) { big_set(NULL, 0); return ret_int(L, 0); }
            q += strlen(key); while (*q == ' ') q++;
            { size_t m = 0; while (q[m] > ' ' && q[m] != '"' && q[m] != '+' && m < 200) m++; big_set(q, m); }
            return ret_int(L, (long long)g_bigLen);
        }
        return ret_int(L, 0);
    } __except (1) { return ret_int(L, -2); }
}

// ---------------------------------------------------------------- the link through Steam's network (P2P and relays)
// For players who cannot reach each other's address (no forwarded port): the game's own steam_api64.dll (already started and
// pumped by the game) carries the link. As in MPFever, the Steam connection is tunnelled to a loopback TCP connection, so the
// link's protocol does not change at all:
//   host:  listens on Steam (virtual port 0); for the connection it accepts, it dials its own link at 127.0.0.1:<port>;
//   guest: listens on a loopback port that its link dials; that connection is carried to the host's Steam ID.
// Everything runs from the mod's per-frame tick (the game's thread): mpz_steamnet(3) pumps the bytes both ways. Only public
// functions of Steam's API are used; the game's executable is not touched.
#pragma pack(push, 1)
typedef struct { unsigned char ip[16]; unsigned short port; } SnIPAddr;
typedef struct { int type; int size; union { unsigned long long sid; SnIPAddr ip; unsigned int raw[32]; } u; } SnIdentity;
#pragma pack(pop)
typedef struct { int id; int type; union { int i; long long l; float f; const char* s; void* p; } v; } SnConfig;
typedef struct SnMessage {
    void* data; int size; unsigned int conn; SnIdentity peer; long long connUser; long long usecRecv; long long num;
    void (*freeData)(struct SnMessage*); void (*release)(struct SnMessage*); int channel; int flags; long long user; unsigned short lane; unsigned short pad;
} SnMessage;
typedef struct {
    SnIdentity remote; long long user; unsigned int listen; SnIPAddr addr; unsigned short pad; unsigned int popRemote, popRelay;
    int state, endReason; char endDebug[128]; char desc[128]; int flags; unsigned int rsv[63];
} SnConnInfo;
typedef struct { unsigned int conn; SnConnInfo info; int oldState; } SnStatusChanged;
typedef char sn_check1[(sizeof(SnIdentity) == 136 && sizeof(SnConfig) == 16 && sizeof(SnMessage) == 216) ? 1 : -1];
typedef char sn_check2[(sizeof(SnConnInfo) == 696 && sizeof(SnStatusChanged) == 712 && offsetof(SnStatusChanged, info) == 8) ? 1 : -1];
typedef char sn_check3[(offsetof(SnConnInfo, listen) == 144 && offsetof(SnConnInfo, state) == 176 && offsetof(SnConnInfo, flags) == 440) ? 1 : -1];

static struct {
    void* (*sockets)(void); void* (*utils)(void); void* (*user)(void);
    unsigned long long (*steamId)(void*);
    unsigned int (*listenP2P)(void*, int, int, const SnConfig*);
    unsigned int (*connectP2P)(void*, const SnIdentity*, int, int, const SnConfig*);
    int (*accept)(void*, unsigned int);
    char (*close)(void*, unsigned int, int, const char*, char);
    char (*closeListen)(void*, unsigned int);
    int (*send)(void*, unsigned int, const void*, unsigned int, int, long long*);
    int (*receive)(void*, unsigned int, SnMessage**, int);
    char (*info)(void*, unsigned int, SnConnInfo*);
    void (*runCallbacks)(void*);
    void (*initRelay)(void*);
    void (*setSid)(SnIdentity*, unsigned long long);
    void (*release)(SnMessage*);
} SF;
static int g_snReady;                       // 1: every function found, -1: Steam networking unavailable
static void* g_sn;                          // ISteamNetworkingSockets
static unsigned int g_snListen;             // host: our Steam listen socket
static int g_snRole;                        // 1 host, 2 guest
static int g_snLinkPort;                    // host: its link's port
static unsigned long long g_snHost;         // guest: the host's Steam ID
static SOCKET g_snLoopL = INVALID_SOCKET;   // guest: loopback listener dialled by the link
static char g_snWhy[160];                   // the last end of a Steam connection, for the log
static long long g_snBytesOut, g_snBytesIn;
// One tunnel per Steam connection: the host has one per guest that came through Steam, a guest one (to its host), tunnel 0.
#define SN_TUN 8
typedef struct {
    unsigned int conn;                      // the Steam connection (0: free)
    int state;                              // its last Steam state (3: connected)
    SOCKET tcp; int tcpUp;                  // the loopback side
    unsigned char* toSteam; int toSteamLen; // bytes of the link waiting for Steam (before it connects)
    unsigned char* toTcp; int toTcpLen;     // bytes from Steam waiting for the loopback socket
} SnTun;
static SnTun g_tun[SN_TUN];
static int g_snTunInit;
static void sn_tun_init(void) { if (!g_snTunInit) { for (int i = 0; i < SN_TUN; i++) { memset(&g_tun[i], 0, sizeof g_tun[i]); g_tun[i].tcp = INVALID_SOCKET; } g_snTunInit = 1; } }
#define SN_EV 32
static struct { unsigned int conn, listen; int state; int endReason; char why[128]; } g_snEv[SN_EV];
static volatile long g_snEvN;

static void sn_status(SnStatusChanged* p) {   // called by Steam inside RunCallbacks: only noted
    __try {
        long i = g_snEvN; if (i >= SN_EV) return;
        g_snEv[i].conn = p->conn; g_snEv[i].listen = p->info.listen; g_snEv[i].state = p->info.state; g_snEv[i].endReason = p->info.endReason;
        memcpy(g_snEv[i].why, p->info.endDebug, 127); g_snEv[i].why[127] = 0;
        g_snEvN = i + 1;
    } __except (1) { }
}
static int sn_load(void) {
    if (g_snReady) return g_snReady;
    HMODULE h = GetModuleHandleA("steam_api64.dll"); g_snReady = -1;
    if (!h) return -1;
    void** slots[] = { (void**)&SF.sockets, (void**)&SF.utils, (void**)&SF.user, (void**)&SF.steamId, (void**)&SF.listenP2P, (void**)&SF.connectP2P,
        (void**)&SF.accept, (void**)&SF.close, (void**)&SF.closeListen, (void**)&SF.send, (void**)&SF.receive, (void**)&SF.info,
        (void**)&SF.runCallbacks, (void**)&SF.initRelay, (void**)&SF.setSid, (void**)&SF.release };
    const char* names[] = { "SteamAPI_SteamNetworkingSockets_SteamAPI_v012", "SteamAPI_SteamNetworkingUtils_SteamAPI_v004", "SteamAPI_SteamUser_v023",
        "SteamAPI_ISteamUser_GetSteamID", "SteamAPI_ISteamNetworkingSockets_CreateListenSocketP2P", "SteamAPI_ISteamNetworkingSockets_ConnectP2P",
        "SteamAPI_ISteamNetworkingSockets_AcceptConnection", "SteamAPI_ISteamNetworkingSockets_CloseConnection", "SteamAPI_ISteamNetworkingSockets_CloseListenSocket",
        "SteamAPI_ISteamNetworkingSockets_SendMessageToConnection", "SteamAPI_ISteamNetworkingSockets_ReceiveMessagesOnConnection",
        "SteamAPI_ISteamNetworkingSockets_GetConnectionInfo", "SteamAPI_ISteamNetworkingSockets_RunCallbacks", "SteamAPI_ISteamNetworkingUtils_InitRelayNetworkAccess",
        "SteamAPI_SteamNetworkingIdentity_SetSteamID64", "SteamAPI_SteamNetworkingMessage_t_Release" };
    for (int i = 0; i < (int)(sizeof names / sizeof names[0]); i++) { *slots[i] = (void*)GetProcAddress(h, names[i]); if (!*slots[i]) return -1; }
    g_sn = SF.sockets();
    if (!g_sn) return -1;
    { void* u = SF.utils(); if (u) SF.initRelay(u); }   // the relays' pings are measured from now on
    g_snReady = 1;
    return 1;
}
static int sn_options(SnConfig* o) {
    int n = 0;
    o[n].id = 201; o[n].type = 5; o[n].v.l = 0; o[n].v.p = (void*)sn_status; n++;        // Callback_ConnectionStatusChanged
    o[n].id = 24; o[n].type = 1; o[n].v.l = 0; o[n].v.i = 20000; n++;                   // TimeoutInitial
    o[n].id = 25; o[n].type = 1; o[n].v.l = 0; o[n].v.i = 60000; n++;                   // TimeoutConnected (a zoo loading stops the game's frames)
    o[n].id = 9; o[n].type = 1; o[n].v.l = 0; o[n].v.i = 32 << 20; n++;                 // SendBufferSize: a whole zoo
    return n;
}
static void sn_drop_tcp(SnTun* t) {
    if (t->tcp != INVALID_SOCKET) { char b[4096]; int n = 0; shutdown(t->tcp, SD_SEND); while (n++ < 256 && recv(t->tcp, b, sizeof b, 0) > 0) { } closesocket(t->tcp); }
    t->tcp = INVALID_SOCKET; t->tcpUp = 0; t->toTcpLen = 0;
}
static void sn_drop_conn(SnTun* t, const char* why) {
    if (t->conn) { SF.close(g_sn, t->conn, 0, why, 1 /* linger: what was sent still arrives */); t->conn = 0; }
    t->state = 0; t->toSteamLen = 0;
}
static int sn_grow(unsigned char** b, int* n, const void* p, int k) {
    unsigned char* r = *b ? (unsigned char*)HeapReAlloc(GetProcessHeap(), 0, *b, *n + k + 1) : (unsigned char*)HeapAlloc(GetProcessHeap(), 0, *n + k + 1);
    if (!r) return 0;
    memcpy(r + *n, p, k); *b = r; *n += k; return 1;
}
static void sn_eat(unsigned char* b, int* n, int k) { if (k >= *n) *n = 0; else { memmove(b, b + k, *n - k); *n -= k; } }
static SnTun* sn_tun_of(unsigned int c) { for (int i = 0; i < SN_TUN; i++) if (g_tun[i].conn == c && c) return &g_tun[i]; return NULL; }
static void sn_connect_p2p(SnTun* t) {   // guest: a new Steam connection to the host
    SnConfig o[8]; SnIdentity id; memset(&id, 0, sizeof id); SF.setSid(&id, g_snHost);
    t->conn = SF.connectP2P(g_sn, &id, 0, sn_options(o), o); t->state = 1;
}
// one tunnel: the loopback side and the bytes both ways
static void sn_pump_tun(SnTun* t) {
    char buf[65536]; int k, i, eof = 0;
    if (g_snRole == 1 && t->conn && t->state == 3 && t->tcp == INVALID_SOCKET) {   // host: dials its own link for this guest
        SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP); struct sockaddr_in a; memset(&a, 0, sizeof a);
        a.sin_family = AF_INET; a.sin_port = htons((u_short)g_snLinkPort); a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (s != INVALID_SOCKET) { nonblock(s); connect(s, (struct sockaddr*)&a, sizeof a); t->tcp = s; t->tcpUp = 0; }
    }
    if (t->tcp != INVALID_SOCKET && !t->tcpUp) {   // is the dial through?
        fd_set w, e; struct timeval tv = { 0, 0 }; FD_ZERO(&w); FD_ZERO(&e); FD_SET(t->tcp, &w); FD_SET(t->tcp, &e);
        if (select(0, NULL, &w, &e, &tv) > 0) { if (FD_ISSET(t->tcp, &e)) sn_drop_tcp(t); else t->tcpUp = 1; }
    }
    if (t->tcp == INVALID_SOCKET || !t->tcpUp) return;
    for (i = 0; i < 64; i++) {   // link -> Steam (kept while the Steam connection is not up yet)
        k = recv(t->tcp, buf, sizeof buf, 0);
        if (k > 0) { sn_grow(&t->toSteam, &t->toSteamLen, buf, k); continue; }
        if (k == 0 || WSAGetLastError() != WSAEWOULDBLOCK) eof = 1;   // the link closed its side: after its last bytes, the tunnel closes too
        break;
    }
    if (t->conn && t->state == 3) {
        while (t->toSteamLen > 0) {
            int n = t->toSteamLen > 262144 ? 262144 : t->toSteamLen;
            int r = SF.send(g_sn, t->conn, t->toSteam, (unsigned int)n, 8 /* reliable */, NULL);
            if (r != 1) break;   // full (25): the rest waits for the next frame
            g_snBytesOut += n; sn_eat(t->toSteam, &t->toSteamLen, n);
        }
        for (i = 0; i < 16; i++) {   // Steam -> link
            SnMessage* m[64]; int got = SF.receive(g_sn, t->conn, m, 64), j;
            for (j = 0; j < got; j++) { sn_grow(&t->toTcp, &t->toTcpLen, m[j]->data, m[j]->size); g_snBytesIn += m[j]->size; SF.release(m[j]); }
            if (got < 64) break;
        }
    }
    if (eof) { sn_drop_tcp(t); sn_drop_conn(t, "link closed"); return; }
    while (t->toTcpLen > 0) {
        k = send(t->tcp, (const char*)t->toTcp, t->toTcpLen, 0);
        if (k > 0) sn_eat(t->toTcp, &t->toTcpLen, k); else break;
    }
}
static void sn_pump(void) {
    int i;
    SF.runCallbacks(g_sn);
    for (i = 0; i < g_snEvN && i < SN_EV; i++) {   // the connections' changes
        unsigned int c = g_snEv[i].conn; int st = g_snEv[i].state; SnTun* t = sn_tun_of(c);
        if (st == 1 && g_snRole == 1 && g_snEv[i].listen == g_snListen && g_snListen && !t) {   // a guest calls: a free tunnel for it
            SnTun* f = NULL; for (int j = 0; j < SN_TUN && !f; j++) if (!g_tun[j].conn && g_tun[j].tcp == INVALID_SOCKET) f = &g_tun[j];
            if (f && SF.accept(g_sn, c) == 1) { f->conn = c; f->state = 1; f->toSteamLen = f->toTcpLen = 0; } else SF.close(g_sn, c, 0, f ? "not accepted" : "full", 0);
        } else if (t) {
            t->state = st;
            if (st == 4 || st == 5) {
                sprintf(g_snWhy, "%d %s", g_snEv[i].endReason, g_snEv[i].why);
                sn_drop_conn(t, "closed"); sn_drop_tcp(t);   // the link sees the end of its connection (a guest dials again)
            }
        } else if (st == 4 || st == 5) SF.close(g_sn, c, 0, "", 0);
    }
    g_snEvN = 0;
    if (g_snRole == 2 && g_snLoopL != INVALID_SOCKET) {   // guest: its link dials the loopback listener
        SOCKET c = accept(g_snLoopL, NULL, NULL);
        if (c != INVALID_SOCKET) { SnTun* t = &g_tun[0]; sn_drop_tcp(t); nonblock(c); t->tcp = c; t->tcpUp = 1; if (!t->conn) sn_connect_p2p(t); }
    }
    for (i = 0; i < SN_TUN; i++) if (g_tun[i].conn || g_tun[i].tcp != INVALID_SOCKET) sn_pump_tun(&g_tun[i]);
}
// the link's sending waits for room in the loopback socket, on the thread that also drains it: the tunnels move meanwhile
static int g_snInPump;
static void sn_unblock(void) { if (g_snReady == 1 && g_snRole && !g_snInPump) { g_snInPump = 1; __try { sn_pump(); } __except (1) { } g_snInPump = 0; } }
// closing a listen socket cuts the connections it accepted at once: it goes a few seconds after them (mpz_steamnet(3))
static unsigned int g_snOldListen; static ULONGLONG g_snOldListenAt;
static void sn_close_old_listen(int now) {
    if (g_snOldListen && (now || GetTickCount64() >= g_snOldListenAt)) { SF.closeListen(g_sn, g_snOldListen); g_snOldListen = 0; }
}
static void sn_stop(void) {
    int i;
    sn_tun_init();
    if (g_snRole && !g_snInPump) { g_snInPump = 1; __try { sn_pump(); } __except (1) { } g_snInPump = 0; }   // the links' last words (BYE, CLOSED) go first
    for (i = 0; i < SN_TUN; i++) { sn_drop_conn(&g_tun[i], "stopped"); sn_drop_tcp(&g_tun[i]); }
    if (g_snListen) { sn_close_old_listen(1); g_snOldListen = g_snListen; g_snOldListenAt = GetTickCount64() + 5000; g_snListen = 0; }
    if (g_snLoopL != INVALID_SOCKET) { closesocket(g_snLoopL); g_snLoopL = INVALID_SOCKET; }
    g_snRole = 0;
}
static int sn_state(void) { int best = 0; for (int i = 0; i < SN_TUN; i++) if (g_tun[i].conn && g_tun[i].state > best && g_tun[i].state <= 3) best = g_tun[i].state; return best; }
// mpz_steamnet(k, ...):
//   1, port   host: guests may join through Steam; their connection reaches this link's port -> 1, or <= 0
//   2, id64   guest: joins the host with this Steam ID -> the loopback port the link must dial, or <= 0
//   3         pumps the tunnel (every frame) -> Steam state of the connection (0 none, 1-2 connecting, 3 connected)
//   4         stops everything -> 1
//   5         this player's Steam ID (text, read with mpz_big_word) -> its length
//   6         a short status line (text) -> its length
__declspec(dllexport) int mpz_steamnet(void* L) {
    __try {
        long long k = num(arg(L, 1), 0);
        if (k == 4) { if (g_snReady == 1) sn_stop(); return ret_int(L, 1); }
        sn_tun_init();
        if (k == 6) { char t[320]; int nT = 0, nUp = 0, wS = 0, wT = 0; for (int i = 0; i < SN_TUN; i++) { if (g_tun[i].conn) nT++; if (g_tun[i].tcpUp) nUp++; wS += g_tun[i].toSteamLen; wT += g_tun[i].toTcpLen; }
            sprintf(t, "role=%d state=%d tcp=%d/%d out=%lld in=%lld waiting=%d/%d last=%s", g_snRole, sn_state(), nT, nUp, g_snBytesOut, g_snBytesIn, wS, wT, g_snWhy);
            big_set(t, strlen(t)); return ret_int(L, (long long)g_bigLen); }
        if (sn_load() != 1) return ret_int(L, -1);
        if (k == 5) {
            char t[32]; void* u = SF.user(); unsigned long long id = u ? SF.steamId(u) : 0;
            sprintf(t, "%llu", id); big_set(t, id ? strlen(t) : 0); return ret_int(L, (long long)g_bigLen);
        }
        if (k == 3) { sn_close_old_listen(0); if (g_snRole && !g_snInPump) { g_snInPump = 1; sn_pump(); g_snInPump = 0; } return ret_int(L, g_snRole ? sn_state() : 0); }
        if (k == 1) {
            SnConfig o[8]; sn_stop();
            g_snLinkPort = (int)num(arg(L, 2), 47800);
            g_snListen = SF.listenP2P(g_sn, 0, sn_options(o), o);
            if (!g_snListen) return ret_int(L, -2);
            g_snRole = 1; g_snWhy[0] = 0;
            return ret_int(L, 1);
        }
        if (k == 2) {
            size_t n = 0; const char* t = str(arg(L, 2), &n); unsigned long long id = 0; size_t i;
            struct sockaddr_in a; int al = sizeof a; SOCKET s;
            if (!t || !n || n > 20) return ret_int(L, -2);
            for (i = 0; i < n; i++) { if (t[i] < '0' || t[i] > '9') return ret_int(L, -2); id = id * 10 + (unsigned long long)(t[i] - '0'); }
            sn_stop();
            s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP); memset(&a, 0, sizeof a);
            a.sin_family = AF_INET; a.sin_port = 0; a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
            if (s == INVALID_SOCKET || bind(s, (struct sockaddr*)&a, sizeof a) != 0 || listen(s, 1) != 0 || getsockname(s, (struct sockaddr*)&a, &al) != 0) {
                if (s != INVALID_SOCKET) closesocket(s); return ret_int(L, -3); }
            nonblock(s); g_snLoopL = s; g_snHost = id; g_snRole = 2; g_snWhy[0] = 0;
            return ret_int(L, ntohs(a.sin_port));
        }
        return ret_int(L, 0);
    } __except (1) { return ret_int(L, -9); }
}

// ---------------------------------------------------------------- problem reports
// "Report a problem" gathers every player's log. Each game cleans its own log before a byte of it leaves the PC: IP
// addresses, Steam IDs, the Windows account name in paths, the players' chat, and the texts given by mpz_report(8) (the
// host's name, the password). What other players send is written under the data folder's report\ only, in files this
// library names itself (player_<n>.log), and only while this game is gathering.
//   mpz_report(1)              a new report: the folder is emptied -> 1; mpz_report(1, 1): only what was gathered for a guest
//                              (n 9 to 16, relay_<n>.log): this player's own report may still wait for the launcher
//   mpz_report(2, slot, n)     the parts that peer sends now go to player_<n>.log -> 1
//   mpz_report(3, slot)        that file is closed -> its size, -1 when none was open
//   mpz_report(4, slot, n, end) starts sending to that peer player_<n>.log, or this game's own cleaned log (n = 0), a part
//                              at a time so that the players' actions still go through, then the text frame "<end>|<bytes>"
//                              -> bytes, or -1 (nothing is sent then)
//   mpz_report(7, slot)        1 while that sending goes on, 0 once it is over
//   mpz_report(5, text)        writes players.txt, last: the launcher takes the report when it sees it -> 1
//   mpz_report(6)              1 when the launcher asked for a report (file report.ask, removed)
//   mpz_report(8, text)        one more text to take out of this game's log -> 1
#define REP_LOG (1024 * 1024)   // the end of out.log that goes in
#define REP_OLD (256 * 1024)    // the end of out.old.log
#define REP_CAP (6 * 1024 * 1024)
static HANDLE g_rep[MAXP + 1]; static long long g_repGot[MAXP + 1]; static int g_repInit;
static char g_repHide[8][128]; static int g_repHideN;
static void rep_init(void) { if (!g_repInit) { for (int k = 0; k <= MAXP; k++) g_rep[k] = INVALID_HANDLE_VALUE; g_repInit = 1; } }
static void rep_bytes(int slot, const char* p, int n) {
    DWORD w = 0;
    if (!g_repInit || slot < 1 || slot > MAXP || g_rep[slot] == INVALID_HANDLE_VALUE || n <= 0) return;   // nothing was asked of this peer
    if (g_repGot[slot] + n > REP_CAP) return;
    WriteFile(g_rep[slot], p, (DWORD)n, &w, NULL); g_repGot[slot] += w;
}
static void rep_file(char* out, int n) { sprintf(out, "%sreport\\%s_%d.log", g_dir, n > MAXP ? "relay" : "player", n); }
static int is_dig(char c) { return c >= '0' && c <= '9'; }
// an IPv4 address at p (not a part of a longer number): its length, and whether it is a private or loopback one
static int ip_at(const char* b, const char* p, const char* e, int* lan) {
    const char* q = p; int v[4], i;
    if (p > b && (is_dig(p[-1]) || p[-1] == '.')) return 0;
    for (i = 0; i < 4; i++) {
        int d = 0; v[i] = 0;
        while (q < e && is_dig(*q) && d < 4) { v[i] = v[i] * 10 + (*q - '0'); q++; d++; }
        if (!d || d > 3 || v[i] > 255) return 0;
        if (i < 3) { if (q >= e || *q != '.') return 0; q++; }
    }
    if (q < e && (is_dig(*q) || (*q == '.' && q + 1 < e && is_dig(q[1])))) return 0;
    *lan = v[0] == 10 || v[0] == 127 || (v[0] == 192 && v[1] == 168) || (v[0] == 172 && v[1] >= 16 && v[1] <= 31) || (v[0] == 169 && v[1] == 254);
    return (int)(q - p);
}
static int starts_ci(const char* p, const char* e, const char* t) {
    for (; *t; t++, p++) { char c; if (p >= e) return 0; c = *p; if (c >= 'A' && c <= 'Z') c += 32; if (c != *t) return 0; }
    return 1;
}
// the text without what tells who and where the player is; out holds at least 4 * n + 64 bytes. Returns its length.
static int rep_clean(const char* b, int n, char* out) {
    const char *p = b, *e = b + n; char* o = out; int i, k, lan;
    #define PUT(t) do { const char* t_ = (t); while (*t_) *o++ = *t_++; } while (0)
    while (p < e) {
        if (*p == 'C' && starts_ci(p, e, "chat|")) {   // CHAT|name|text: the text stays out
            for (i = 0; p < e && *p != '\n' && i < 2; p++) { *o++ = *p; if (*p == '|') i++; }
            if (i == 2) { k = 0; while (p < e && *p != '\n') { p++; k++; } PUT("(chat text)"); }
            continue;
        }
        for (i = 0; i < g_repHideN; i++) { k = (int)strlen(g_repHide[i]); if (p + k <= e && !memcmp(p, g_repHide[i], k)) break; }
        if (i < g_repHideN) { PUT("<hidden>"); p += strlen(g_repHide[i]); continue; }
        if (is_dig(*p)) {
            if ((k = ip_at(b, p, e, &lan)) > 0) { PUT(lan ? "<lan ip>" : "<public ip>"); p += k; continue; }
            for (k = 0; p + k < e && is_dig(p[k]); k++) { }
            if (k == 17 && !memcmp(p, "7656119", 7)) { PUT("<steam id>"); p += k; continue; }
            memcpy(o, p, k); o += k; p += k; continue;   // a number, whole
        }
        if ((*p == '\\' || *p == '/') && (starts_ci(p + 1, e, "users\\") || starts_ci(p + 1, e, "users/"))) {
            memcpy(o, p, 7); o += 7; p += 7;
            while (p < e && *p != '\\' && *p != '/' && *p != '\n' && *p != '"') p++;
            PUT("<user>"); continue;
        }
        *o++ = *p++;
    }
    #undef PUT
    return (int)(o - out);
}
// the end of one of this game's logs, from the start of a line, cleaned
static char* rep_own(const char* name, int max, int* len) {
    char p[MAX_PATH * 3]; HANDLE h; LARGE_INTEGER sz, at; char *raw, *out = NULL; DWORD got = 0; int skip = 0;
    *len = 0; path(p, name); h = open_utf8(p, 0);
    if (h == INVALID_HANDLE_VALUE) return NULL;
    if (GetFileSizeEx(h, &sz) && sz.QuadPart > 0) {
        int n = sz.QuadPart > max ? max : (int)sz.QuadPart;
        at.QuadPart = sz.QuadPart - n; SetFilePointerEx(h, at, NULL, FILE_BEGIN);
        raw = (char*)HeapAlloc(GetProcessHeap(), 0, n + 1);
        if (raw && ReadFile(h, raw, (DWORD)n, &got, NULL)) {
            if (at.QuadPart > 0) while (skip < (int)got && raw[skip++] != '\n') { }
            out = (char*)HeapAlloc(GetProcessHeap(), 0, 4 * (size_t)n + 64);
            if (out) *len = rep_clean(raw + skip, (int)got - skip, out);
        }
        if (raw) HeapFree(GetProcessHeap(), 0, raw);
    }
    CloseHandle(h); return out;
}
#define REP_PART 16384
#define REP_RATE 256            // bytes per millisecond, about 256 KB/s
static char* g_repOut[MAXP + 1]; static int g_repOutLen[MAXP + 1], g_repOutAt[MAXP + 1]; static char g_repEnd[MAXP + 1][96];
static ULONGLONG g_repTime;
static void rep_forget(int slot) { if (g_repOut[slot]) HeapFree(GetProcessHeap(), 0, g_repOut[slot]); g_repOut[slot] = NULL; }
static void rep_pump(void) {   // called by mpz_net_poll, at each frame of the game
    ULONGLONG t = GetTickCount64(); char mark = REP_MARK; int k;
    if (t - g_repTime < REP_PART / REP_RATE) return;
    g_repTime = t;
    for (k = 1; k <= MAXP; k++) if (g_repOut[k]) {
        int n = g_repOutLen[k] - g_repOutAt[k];
        if (n > REP_PART) n = REP_PART;
        if (n > 0) { if (send_frame_to(k, &mark, 1, g_repOut[k] + g_repOutAt[k], n)) g_repOutAt[k] += n; }   // a lost peer: drop_slot forgot it
        else { char e[128]; int m = sprintf(e, "%s|%d", g_repEnd[k], g_repOutLen[k]); rep_forget(k); send_frame_to(k, e, m, NULL, 0); }
    }
}
static long long rep_start(int slot, char* b, int n, const char* end) {   // b is freed when sent
    if (slot < 1 || slot > MAXP || g_peers[slot] == INVALID_SOCKET) { HeapFree(GetProcessHeap(), 0, b); return -1; }
    rep_forget(slot); g_repOut[slot] = b; g_repOutLen[slot] = n; g_repOutAt[slot] = 0; strcpy(g_repEnd[slot], end); return n;
}
__declspec(dllexport) int mpz_report(void* L) {
    long long r = 0; char p[MAX_PATH * 3];
    __try {
        long long k = num(arg(L, 1), 0); int slot = (int)num(arg(L, 2), 0), n = (int)num(arg(L, 3), 0), i;
        EnterCriticalSection(&g_cs); rep_init();
        if (k == 1) {
            wchar_t w[MAX_PATH * 2];
            for (i = 0; i <= MAXP; i++) if (g_rep[i] != INVALID_HANDLE_VALUE) { CloseHandle(g_rep[i]); g_rep[i] = INVALID_HANDLE_VALUE; }
            path(p, "report"); if (MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2)) CreateDirectoryW(w, NULL);
            path(p, "report\\players.txt"); if (slot != 1 && MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2)) DeleteFileW(w);
            for (i = slot == 1 ? MAXP + 1 : 1; i <= 16; i++) { rep_file(p, i); if (MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2)) DeleteFileW(w); }
            r = 1;
        } else if (k == 2 && slot >= 1 && slot <= MAXP && n >= 1 && n <= 16) {
            if (g_rep[slot] != INVALID_HANDLE_VALUE) CloseHandle(g_rep[slot]);
            rep_file(p, n); g_rep[slot] = open_utf8(p, 1); g_repGot[slot] = 0; r = g_rep[slot] != INVALID_HANDLE_VALUE;
        } else if (k == 3 && slot >= 1 && slot <= MAXP) {
            r = -1; if (g_rep[slot] != INVALID_HANDLE_VALUE) { CloseHandle(g_rep[slot]); g_rep[slot] = INVALID_HANDLE_VALUE; r = g_repGot[slot]; }
        } else if (k == 4) {
            char end[80]; r = -1;
            if (!arg_path(L, 4, end, sizeof end)) { }
            else if (n == 0) {
                int a = 0, b = 0; char *old = rep_own("out.old.log", REP_OLD, &a), *cur = rep_own("out.log", REP_LOG, &b);
                char* all = cur ? (char*)HeapAlloc(GetProcessHeap(), 0, (size_t)a + b + 1) : NULL;
                if (all) { if (old) memcpy(all, old, a); memcpy(all + a, cur, b); r = rep_start(slot, all, a + b, end); }
                if (old) HeapFree(GetProcessHeap(), 0, old); if (cur) HeapFree(GetProcessHeap(), 0, cur);
            } else if (n >= 1 && n <= 16) {   // another player's, already cleaned on its own PC
                HANDLE h; LARGE_INTEGER sz; DWORD got = 0; rep_file(p, n); h = open_utf8(p, 0);
                if (h != INVALID_HANDLE_VALUE) {
                    if (GetFileSizeEx(h, &sz) && sz.QuadPart > 0 && sz.QuadPart <= REP_CAP) {
                        char* b = (char*)HeapAlloc(GetProcessHeap(), 0, (size_t)sz.QuadPart);
                        if (b && ReadFile(h, b, (DWORD)sz.QuadPart, &got, NULL)) r = rep_start(slot, b, (int)got, end);
                        else if (b) HeapFree(GetProcessHeap(), 0, b);
                    }
                    CloseHandle(h);
                }
            }
        } else if (k == 5) {
            size_t len = 0; const char* t = str(arg(L, 2), &len); HANDLE h; DWORD w = 0;
            path(p, "report\\players.txt"); h = t ? open_utf8(p, 1) : INVALID_HANDLE_VALUE;
            if (h != INVALID_HANDLE_VALUE) { r = WriteFile(h, t, (DWORD)len, &w, NULL) && w == len; CloseHandle(h); }
        } else if (k == 6) {
            wchar_t w[MAX_PATH * 2]; path(p, "report.ask");
            if (MultiByteToWideChar(CP_UTF8, 0, p, -1, w, MAX_PATH * 2)) r = DeleteFileW(w) ? 1 : 0;
        } else if (k == 7 && slot >= 1 && slot <= MAXP) {
            r = g_repOut[slot] != NULL;
        } else if (k == 8) {
            size_t len = 0; const char* t = str(arg(L, 2), &len); int have = 0;
            if (t && len >= 4 && len < 128) {
                for (i = 0; i < g_repHideN; i++) if (strlen(g_repHide[i]) == len && !memcmp(g_repHide[i], t, len)) have = 1;
                if (!have) { i = g_repHideN < 8 ? g_repHideN++ : 7; memcpy(g_repHide[i], t, len); g_repHide[i][len] = 0; }
                r = 1;
            }
        }
        LeaveCriticalSection(&g_cs);
        return ret_int(L, r);
    } __except (1) { return 0; }
}
