// Checks mpzgene.dll without the game: made-up animals in this process's own memory, laid out like the game's.
//   mpzgene_test.exe [path of mpzgene.dll]
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define TV 24
typedef int (*fn)(void*);
static unsigned char stack_[64 * TV], ci_[64], L_[256];
static unsigned char* top;
static void begin(void) { memset(stack_, 0, sizeof stack_); top = stack_ + TV; *(unsigned char**)ci_ = stack_; *(unsigned char**)(L_ + 0x20) = ci_; }
static void pint(long long v) { *(long long*)top = v; *(int*)(top + 16) = 0x13; top += TV; }
static void pstr(const char* s) { size_t n = strlen(s); unsigned char* t = (unsigned char*)calloc(1, n + 32); *(size_t*)(t + 16) = n; memcpy(t + 24, s, n); *(unsigned char**)top = t; *(int*)(top + 16) = 0x14; top += TV; }
static long long call(fn f) { *(unsigned char**)(L_ + 0x10) = top; f(L_); return *(long long*)(*(unsigned char**)(L_ + 0x10) - TV); }
static int ok, all; static void check(const char* s, int b) { all++; ok += !!b; printf("%s %s\n", b ? "PASS" : "FAIL", s); }
static unsigned bits(float f) { unsigned u; memcpy(&u, &f, 4); return u; }
int main(int c, char** v) {
    HMODULE h = LoadLibraryA(c > 1 ? v[1] : "mpzgene.dll"); if (!h) { printf("no library\n"); return 2; }
    fn find = (fn)GetProcAddress(h, "mpzg_find"), state = (fn)GetProcAddress(h, "mpzg_state"), text = (fn)GetProcAddress(h, "mpzg_text"), word = (fn)GetProcAddress(h, "mpzg_word"), put = (fn)GetProcAddress(h, "mpzg_put");
    unsigned char* big = (unsigned char*)VirtualAlloc(NULL, 256u << 20, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE); unsigned r = 12345; size_t i; int k;
    for (i = 0; i < (256u << 20); i += 4) { r = r * 1103515245 + 12345; *(unsigned*)(big + i) = r >> 8 & 0x03030303; }
    // animal 0: a record across the edge of a block of 1 MB, an older copy of it, the living one at the very end; animal 1 has the same genes and another colour
    unsigned char g[72], tail[12]; for (k = 0; k < 72; k++) g[k] = (unsigned char)(k * 7 % 4); for (k = 0; k < 12; k++) tail[k] = (unsigned char)(k + 40);
    unsigned id = 54351; float pat = 0.222953796f, col = 0.161599204f, age = 13603.5f, old = 9000;
    unsigned char *A = big + (3 << 20) - 40, *O = big + (77 << 20) + 4096, *B = big + (256u << 20) - 178, *X = big + (100 << 20);
    #define REC(at, p, q, a) *(float*)((at) - 12) = p; *(float*)((at) - 8) = q; memcpy(at, g, 72); *(float*)((at) + 204) = a;
    REC(A, pat, col, age) REC(O, pat, col, old) REC(X, pat, 0.5f, 100.0f)
    memcpy(B, g, 60); memcpy(B + 60, tail, 12); *(unsigned*)(B + 122) = id; *(float*)(B + 174) = 13620;
    unsigned char* S = big + (50 << 20) + 14; memcpy(S, g, 72); *(unsigned*)(S + 122) = id; *(float*)(S + 174) = 9100;   // an old copy of the living one
    char q[256], gs[73], out[4096]; for (k = 0; k < 72; k++) gs[k] = (char)('0' + (k >= 24 && k < 36 || k >= 60 ? 0 : g[k])); gs[72] = 0;
    sprintf(q, "%08x,%08x,%08x,%s;", id, bits(pat), bits(col), gs);
    begin(); pstr("nonsense"); check("what is not understood is refused", call(find) == 0);
    begin(); pstr(q); check("a search begins", call(find) == 1);
    begin(); pstr(q); check("one at a time", call(find) == 0);
    for (k = 0; k < 3000; k++) { begin(); if (call(state) == 2) break; Sleep(10); }
    begin(); { int n = (int)call(text); for (k = 0; k * 8 < n; k++) { long long w; begin(); pint(k); w = call(word); memcpy(out + 8 * k, &w, 8); } out[n] = 0; }
    printf("%s\n", out);
    { char want[256], *o = want; o += sprintf(o, "%08x,2,2,", id); for (k = 0; k < 72; k++) *o++ = (char)('0' + g[k]); sprintf(o, ",13603.5,"); check("both records and the living animal, the newest record speaks", !strncmp(out, want, strlen(want) - 1)); }
    char ng[73]; for (k = 0; k < 72; k++) ng[k] = (char)('3' - g[k]); ng[72] = 0;
    begin(); pint(0); pstr(ng); pint(7200); pstr("0102030405060708090a0b0c"); pint(500); check("no animal of that age there: nothing is written, the record neither", call(put) == 0 && A[0] == g[0]);
    check("the last twelve are the living one's", strstr(out, "28292a2b2c2d") != NULL);
    begin(); pint(0); pstr(ng); pint(7200); pstr("0102030405060708090a0b0c"); pint(13621); pstr("3e8000003f400000"); check("written in the records and the living animal, not in its old copy", call(put) == 201 && S[0] == g[0]);
    check("genes, age and the last twelve", A[0] == 3 - g[0] && A[71] == 3 - g[71] && *(float*)(A + 204) == 7200 && B[59] == 3 - g[59] && B[60] == 1 && B[71] == 12 && *(unsigned*)(B + 122) == id && *(float*)(B + 174) == 7200);
    check("the look shown now is in the records too", *(float*)(A - 12) == 0.25f && *(float*)(A - 8) == 0.75f && *(float*)(O - 12) == 0.25f);
    check("the animal of another colour is left alone", X[0] == g[0] && *(float*)(X + 204) == 100);
    begin(); pint(0); pstr(ng); pint(7200); pstr(""); pint(7200); check("not that animal any more: nothing is written", call(put) == 0);
    printf("%d / %d\n", ok, all); return ok != all;
}
