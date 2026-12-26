"""Where every thread of a process waits (Windows, 64 bits, standard library only): python thread_stacks.py <pid> [depth]
For a game that does not close: says which library each thread is in, without changing anything in the process."""
import ctypes as C, sys
from ctypes import wintypes as W
k, d = C.WinDLL('kernel32', use_last_error=True), C.WinDLL('dbghelp', use_last_error=True)
pid, depth = int(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 24
class THREADENTRY32(C.Structure): _fields_ = [(n, W.DWORD) for n in ('dwSize', 'cntUsage', 'tid', 'pid')] + [('pri', W.LONG), ('dpri', W.LONG), ('flags', W.DWORD)]
class ADDRESS64(C.Structure): _fields_ = [('Offset', C.c_uint64), ('Segment', W.WORD), ('Mode', C.c_int)]
class STACKFRAME64(C.Structure):
    _fields_ = [('PC', ADDRESS64), ('Ret', ADDRESS64), ('Frame', ADDRESS64), ('Stack', ADDRESS64), ('BStore', ADDRESS64), ('FuncTable', C.c_void_p),
                ('Params', C.c_uint64 * 4), ('Far', W.BOOL), ('Virtual', W.BOOL), ('Reserved', C.c_uint64 * 3), ('KdHelp', C.c_byte * 256)]
class SYMBOL_INFO(C.Structure):
    _fields_ = [('SizeOfStruct', C.c_ulong), ('TypeIndex', C.c_ulong), ('Reserved', C.c_uint64 * 2), ('Index', C.c_ulong), ('Size', C.c_ulong), ('ModBase', C.c_uint64),
                ('Flags', C.c_ulong), ('Value', C.c_uint64), ('Address', C.c_uint64), ('Register', C.c_ulong), ('Scope', C.c_ulong), ('Tag', C.c_ulong),
                ('NameLen', C.c_ulong), ('MaxNameLen', C.c_ulong), ('Name', C.c_char * 512)]
class MODULE64(C.Structure):
    _fields_ = [('SizeOfStruct', W.DWORD), ('BaseOfImage', C.c_uint64), ('ImageSize', W.DWORD), ('TimeDateStamp', W.DWORD), ('CheckSum', W.DWORD), ('NumSyms', W.DWORD), ('SymType', C.c_int),
                ('ModuleName', C.c_char * 32), ('ImageName', C.c_char * 256), ('LoadedImageName', C.c_char * 256)]
for f, r, a in ((k.OpenProcess, W.HANDLE, [W.DWORD, W.BOOL, W.DWORD]), (k.OpenThread, W.HANDLE, [W.DWORD, W.BOOL, W.DWORD]), (k.CreateToolhelp32Snapshot, W.HANDLE, [W.DWORD, W.DWORD]),
                (k.Thread32First, W.BOOL, [W.HANDLE, C.c_void_p]), (k.Thread32Next, W.BOOL, [W.HANDLE, C.c_void_p]), (k.SuspendThread, W.DWORD, [W.HANDLE]), (k.ResumeThread, W.DWORD, [W.HANDLE]),
                (k.GetThreadContext, W.BOOL, [W.HANDLE, C.c_void_p]), (k.CloseHandle, W.BOOL, [W.HANDLE]), (d.SymInitialize, W.BOOL, [W.HANDLE, C.c_char_p, W.BOOL]),
                (d.SymFromAddr, W.BOOL, [W.HANDLE, C.c_uint64, C.c_void_p, C.c_void_p]), (d.SymGetModuleInfo64, W.BOOL, [W.HANDLE, C.c_uint64, C.c_void_p]),
                (d.StackWalk64, W.BOOL, [W.DWORD, W.HANDLE, W.HANDLE, C.c_void_p, C.c_void_p, C.c_void_p, C.c_void_p, C.c_void_p, C.c_void_p])): f.restype, f.argtypes = r, a
h = k.OpenProcess(0x0400 | 0x0010, False, pid)
if not h: sys.exit('cannot open the process: %d' % C.get_last_error())
d.SymSetOptions(0x2 | 0x4 | 0x200)
if not d.SymInitialize(h, None, True): sys.exit('no symbols: %d' % C.get_last_error())
FT, GB = C.cast(d.SymFunctionTableAccess64, C.c_void_p), C.cast(d.SymGetModuleBase64, C.c_void_p)
def name(a):
    s = SYMBOL_INFO(); s.SizeOfStruct = 88; s.MaxNameLen = 500; off = C.c_uint64()
    m = MODULE64(); m.SizeOfStruct = C.sizeof(MODULE64)
    ok = d.SymGetModuleInfo64(h, a, C.byref(m)); mod = m.ModuleName.decode(errors='replace') if ok else '?'
    if d.SymFromAddr(h, a, C.byref(off), C.byref(s)) and off.value < 0x4000: return '%s!%s+%x' % (mod, s.Name.decode(errors='replace')[:70], off.value)
    return '%s+%x' % (mod, a - m.BaseOfImage if ok else a)
snap = k.CreateToolhelp32Snapshot(4, 0); te = THREADENTRY32(); te.dwSize = C.sizeof(te); tids = []
b = k.Thread32First(snap, C.byref(te))
while b:
    if te.pid == pid: tids.append(te.tid)
    b = k.Thread32Next(snap, C.byref(te))
seen = {}
for n, tid in enumerate(tids):
    t = k.OpenThread(0x0002 | 0x0008 | 0x0040, False, tid)
    if not t: continue
    raw = C.create_string_buffer(1232 + 64); p = (C.addressof(raw) + 15) & ~15; C.c_uint32.from_address(p + 0x30).value = 0x10000B
    k.SuspendThread(t); out = []
    try:
        if k.GetThreadContext(t, p):
            r = lambda o: C.c_uint64.from_address(p + o).value
            f = STACKFRAME64()
            for x, o in ((f.PC, 0xF8), (f.Stack, 0x98), (f.Frame, 0xA0)): x.Offset, x.Mode = r(o), 3
            while len(out) < depth and d.StackWalk64(0x8664, h, t, C.byref(f), p, None, FT, GB, None) and f.PC.Offset: out.append(f.PC.Offset)
    finally: k.ResumeThread(t)
    k.CloseHandle(t); seen.setdefault(' < '.join(name(a) for a in out), []).append((n, tid))
for s, l in sorted(seen.items(), key=lambda x: x[1][0]): print('threads %s\n    %s' % (', '.join('%d(%d)' % x for x in l[:6]) + (' ... %d in all' % len(l) if len(l) > 6 else ''), s.replace(' < ', '\n    ')))
