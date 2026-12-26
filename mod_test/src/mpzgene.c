// MPZoo, second small library: the genes and the age of a living animal, which the game's own functions show and do not let anybody set.
// A lookalike made for an animal of another player's zoo gets that animal's own (dev/gene.lua). Loaded by the game's Lua through
// package.loadlib; without this file the lookalikes keep the genes the game gave them.
//
// Nothing of the game is patched. The values are looked for in the game's memory (its private read-write blocks), by a thread of low priority, and
// what is found is only believed when everything known about that animal stands around it (real game, 26/12/2026, 16 animals of 5 species):
//   the record     float pattern, float colour, 4 bytes, then the 72 genes (one byte each, 0 to 3 for A to D: size, longevity, a dozen without
//                  a name, fertility, immunity, another dozen), and at +204 from the first gene the age in seconds, as a float
//   the animal     the 72 genes, at +122 the number of its entity, at +174 its age in seconds, as a float, which goes on while it lives
// The game keeps old copies of both, and all living animals move to another place when one is made or removed. mpzg_put reads each place again, and
// writes only if a record and the animal that is as old as the game says right now are still there.
#include <windows.h>
#include <emmintrin.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define TV 24
#define JOBS 5
#define HITS 8
#define GENES 72
#define AGE 204
#define ENT 122
#define LIVE 174
#define BLOCK (1 << 20)
#define EDGE 256
typedef struct { unsigned id, pat, col; unsigned char g[GENES]; int nA, nB; unsigned char *a[HITS], *b[HITS]; unsigned char ga[HITS][GENES], gb[HITS][GENES]; float age[HITS], live[HITS]; } job;
static job g_job[JOBS]; static int g_n;
static volatile LONG g_state;          // 0 nothing asked, 1 looking, 2 done
static double g_mb; static DWORD g_ms;
static unsigned char g_buf[BLOCK + 2 * EDGE + 16];   // (part of the library's image: never searched itself)
static char g_txt[JOBS * 700 + 64];

static unsigned char* arg(void* L, int i) {
    unsigned char* l = (unsigned char*)L; unsigned char* top = *(unsigned char**)(l + 0x10);
    unsigned char* ci = *(unsigned char**)(l + 0x20); unsigned char* func = *(unsigned char**)ci;
    unsigned char* tv = func + TV * i; return tv < top ? tv : NULL;
}
static const char* str(unsigned char* tv, size_t* len) {
    int tt; unsigned char* ts; if (!tv) return NULL; tt = *(int*)(tv + 16) & 0x3F; ts = *(unsigned char**)tv;
    if (tt == 0x04) { *len = ts[11]; return (const char*)ts + 24; }
    if (tt == 0x14) { *len = *(size_t*)(ts + 16); return (const char*)ts + 24; }
    return NULL;
}
static long long num(unsigned char* tv, long long def) {
    int tt; if (!tv) return def; tt = *(int*)(tv + 16) & 0x3F;
    return tt == 0x13 ? *(long long*)tv : tt == 0x03 ? (long long)*(float*)tv : def;
}
static int ret_int(void* L, long long v) {
    unsigned char** ptop = (unsigned char**)((unsigned char*)L + 0x10);
    *(long long*)(*ptop) = v; *(long long*)(*ptop + 8) = 0; *(int*)(*ptop + 16) = 0x13; *ptop += TV; return 1;
}
static int peek(const void* at, void* to, size_t n) { SIZE_T r = 0; return ReadProcessMemory(GetCurrentProcess(), at, to, n, &r) && r == n; }   // (a block may be gone by now)
static int poke(void* at, const void* from, size_t n) { SIZE_T r = 0; return WriteProcessMemory(GetCurrentProcess(), at, from, n, &r) && r == n; }
// the four groups with a name: what the game's own function shows
static int same(const unsigned char* x, const unsigned char* g) { return !memcmp(x, g, 24) && !memcmp(x + 36, g + 36, 24); }
static int upTo3(const unsigned char* x) { int i; for (i = 0; i < GENES; i++) if (x[i] > 3) return 0; return 1; }

static void look(const unsigned char* p, unsigned char* real) {   // p: a value of 4 bytes that stands in a job, with EDGE bytes readable on both sides
    unsigned v = *(const unsigned*)p; int j;
    for (j = 0; j < g_n; j++) {
        job* J = &g_job[j];
        if (v == J->pat && *(const unsigned*)(p + 4) == J->col && same(p + 12, J->g) && upTo3(p + 12) && J->nA < HITS) {
            float age = *(const float*)(p + 12 + AGE);
            if (age >= 0 && age < 1e7f) { memcpy(J->ga[J->nA], p + 12, GENES); J->age[J->nA] = age; J->a[J->nA++] = real + 12; }
        }
        if (v == J->id && same(p - ENT, J->g) && J->nB < HITS) { memcpy(J->gb[J->nB], p - ENT, GENES); J->live[J->nB] = *(const float*)(p - ENT + LIVE); J->b[J->nB++] = real - ENT; }
    }
}
static DWORD WINAPI scan(LPVOID unused) {
    MEMORY_BASIC_INFORMATION mi; unsigned char *at = NULL; DWORD t0 = GetTickCount(); int j, nk = 0; __m128i key[2 * JOBS]; double bytes = 0;
    unsigned char* w = (unsigned char*)(((size_t)g_buf + 15) & ~(size_t)15);
    for (j = 0; j < g_n; j++) { key[nk++] = _mm_set1_epi32((int)g_job[j].pat); key[nk++] = _mm_set1_epi32((int)g_job[j].id); }
    while (VirtualQuery(at, &mi, sizeof mi)) {
        unsigned char *b = (unsigned char*)mi.BaseAddress, *e = b + mi.RegionSize, *p;
        if (mi.State == MEM_COMMIT && mi.Type == MEM_PRIVATE && (mi.Protect & 0xFF) == PAGE_READWRITE && !(mi.Protect & (PAGE_GUARD | PAGE_NOCACHE | PAGE_WRITECOMBINE)))
            for (p = b; p < e; p += BLOCK) {
                size_t n = (size_t)(e - p) < BLOCK ? (size_t)(e - p) : BLOCK, before = p > b ? EDGE : 0, after = (size_t)(e - p) - n < EDGE ? (size_t)(e - p) - n : EDGE, i;
                memset(w, 0, EDGE);
                if (!peek(p - before, w + EDGE - before, before + n + after)) continue;
                memset(w + EDGE + n + after, 0, EDGE - after);
                bytes += (double)n;
                for (i = 0; i + 16 <= n; i += 16) {
                    __m128i x = _mm_load_si128((const __m128i*)(w + EDGE + i)), y = _mm_setzero_si128(); int k, m;
                    for (k = 0; k < nk; k++) y = _mm_or_si128(y, _mm_cmpeq_epi32(x, key[k]));
                    m = _mm_movemask_epi8(y);
                    if (m) for (k = 0; k < 4; k++) if (m >> (4 * k) & 1) look(w + EDGE + i + 4 * k, p + i + 4 * k);
                }
            }
        if (e <= at) break;
        at = e;
    }
    memset(g_buf, 0, sizeof g_buf);
    g_mb = bytes / 1048576; g_ms = GetTickCount() - t0;
    InterlockedExchange(&g_state, 2);
    return 0;
}
static int hexval(int c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1; }
static int genes(const char* s, unsigned char* g) { int i; for (i = 0; i < GENES; i++) { if (s[i] < '0' || s[i] > '3') return 0; g[i] = (unsigned char)(s[i] - '0'); } return 1; }

// mpzg_find("entity,pattern,colour,72 genes;...") -> 1 looking, 0 not now or not understood. Numbers in hexadecimal, 8 digits (the floats by their
// bits); genes as digits 0 to 3 (those without a name are not compared). At most JOBS animals at a time.
__declspec(dllexport) int mpzg_find(void* L) {
    size_t n = 0, i; const char* s = str(arg(L, 1), &n); int m = 0, k; HANDLE h;
    const size_t one = 27 + GENES + 1;
    if (InterlockedCompareExchange(&g_state, 0, 0) == 1 || !s || !n || n % one || n / one > JOBS) return ret_int(L, 0);
    memset(g_job, 0, sizeof g_job);
    for (i = 0; i < n; i += one, m++) {
        unsigned v[3] = { 0, 0, 0 };
        for (k = 0; k < 27; k++) { int x = hexval(s[i + k]); if (k % 9 == 8) { if (s[i + k] != ',') return ret_int(L, 0); } else if (x < 0) return ret_int(L, 0); else v[k / 9] = v[k / 9] << 4 | (unsigned)x; }
        if (!v[0] || !genes(s + i + 27, g_job[m].g) || s[i + one - 1] != ';') return ret_int(L, 0);
        g_job[m].id = v[0]; g_job[m].pat = v[1]; g_job[m].col = v[2];
    }
    g_n = m; InterlockedExchange(&g_state, 1);
    h = CreateThread(NULL, 0, scan, NULL, 0, NULL);
    if (!h) { InterlockedExchange(&g_state, 0); return ret_int(L, 0); }
    SetThreadPriority(h, THREAD_PRIORITY_BELOW_NORMAL); CloseHandle(h);
    return ret_int(L, 1);
}
// mpzg_state() -> 0, 1 looking, 2 done
__declspec(dllexport) int mpzg_state(void* L) { return ret_int(L, InterlockedCompareExchange(&g_state, 0, 0)); }
// mpzg_text() -> length of "entity,records,animals,72 genes of the record,age,72 genes of the animal;...megabytes,milliseconds", read with
// mpzg_word(i), 8 bytes at a time. Of several records (the game keeps old copies) the one with the greatest age speaks,
// and so for the animals.
__declspec(dllexport) int mpzg_text(void* L) {
    char* o = g_txt; int j, i; g_txt[0] = 0;
    if (InterlockedCompareExchange(&g_state, 0, 0) == 2) {
        for (j = 0; j < g_n; j++) {
            job* J = &g_job[j]; int a = 0, b = 0;
            for (i = 1; i < J->nA; i++) if (J->age[i] > J->age[a]) a = i;
            for (i = 1; i < J->nB; i++) if (J->live[i] > J->live[b]) b = i;
            o += sprintf(o, "%08x,%d,%d,", J->id, J->nA, J->nB);
            if (J->nA) for (i = 0; i < GENES; i++) *o++ = (char)('0' + J->ga[a][i]);
            o += sprintf(o, ",%.1f,", J->nA ? J->age[a] : -1.0f);
            if (J->nB) for (i = 0; i < GENES; i++) { unsigned char c = J->gb[b][i]; o += sprintf(o, "%02x", c); }
            *o++ = ';';
        }
        sprintf(o, "%.0f,%lu", g_mb, (unsigned long)g_ms);
    }
    return ret_int(L, (long long)strlen(g_txt));
}
__declspec(dllexport) int mpzg_word(void* L) {
    long long i = num(arg(L, 1), 0), v = 0; size_t n = strlen(g_txt);
    if (i >= 0 && (size_t)(i * 8) < n) { size_t k = n - (size_t)i * 8; if (k > 8) k = 8; memcpy(&v, g_txt + i * 8, k); }
    return ret_int(L, v);
}
// mpzg_put(i, genes, age, tail, age now, look): what the last search found for its animal number i (from 0) gets these 72 genes and this age in seconds (below 0: left as it
// is); tail: the last 12 values of the living animal, 24 hexadecimal digits, or ""; age now: what
// the game says it is, in seconds; look: pattern and colour shown now, 16 hexadecimal digits, for the record, which keeps the first ones, or "". -> 100 * records + animals written, 0 when it is not the same animal any more.
__declspec(dllexport) int mpzg_put(void* L) {
    size_t n = 0, nt = 0, nk = 0; const char *s = str(arg(L, 2), &n), *t = str(arg(L, 4), &nt), *k = str(arg(L, 6), &nk); unsigned look2[2] = { 0, 0 }; long long j = num(arg(L, 1), -1), age = num(arg(L, 3), -1), cur = num(arg(L, 5), -1); int inA[HITS], inB[HITS]; unsigned char g[GENES], tail[12], x[AGE + 32]; int i, a = 0, b = 0;
    job* J;
    if (InterlockedCompareExchange(&g_state, 0, 0) != 2 || j < 0 || j >= g_n || !s || n != GENES || !genes(s, g)) return ret_int(L, 0);
    J = &g_job[j];
    if (t && nt == 24) for (i = 0; i < 12; i++) { int p = hexval(t[2 * i]), q = hexval(t[2 * i + 1]); if (p < 0 || q < 0) return ret_int(L, 0); tail[i] = (unsigned char)(p << 4 | q); }
    if (k && nk == 16) for (i = 0; i < 16; i++) { int p = hexval(k[i]); if (p < 0) return ret_int(L, 0); look2[i / 8] = look2[i / 8] << 4 | (unsigned)p; }
    if (!J->nA || !J->nB) return ret_int(L, 0);
    for (i = 0; i < J->nA; i++) {
        inA[i] = peek(J->a[i] - 12, x, 12 + AGE + 4) && *(unsigned*)x == J->pat && *(unsigned*)(x + 4) == J->col && same(x + 12, J->g);
        a += inA[i];
    }
    for (i = 0; i < J->nB; i++) {
        float f = -1; inB[i] = peek(J->b[i], x, LIVE + 4) && *(unsigned*)(x + ENT) == J->id && same(x, J->g);
        memcpy(&f, x + LIVE, 4);
        if (inB[i] && !(f > (float)cur - 5 && f < (float)cur + 5)) inB[i] = 0;
        b += inB[i];
    }
    if (!a || !b) return ret_int(L, 0);   // (both or none: with one of them changed the other would never be found again)
    a = b = 0;
    for (i = 0; i < J->nA; i++) if (inA[i] && poke(J->a[i], g, GENES)) { float f = (float)age; if (age >= 0) poke(J->a[i] + AGE, &f, 4); if (k && nk == 16) poke(J->a[i] - 12, look2, 8); a++; }
    for (i = 0; i < J->nB; i++) if (inB[i] && poke(J->b[i], g, GENES - 12)) {
        float f = (float)age;
        if (t && nt == 24) poke(J->b[i] + GENES - 12, tail, 12);
        if (age >= 0) poke(J->b[i] + LIVE, &f, 4);
        b++;
    }
    return ret_int(L, 100 * a + b);
}
