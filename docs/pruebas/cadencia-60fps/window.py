import ctypes as ct
import os
import sys
import time

x = ct.CDLL("libX11.so.6")
p, u, i, l = ct.c_void_p, ct.c_ulong, ct.c_int, ct.c_long
ptr = ct.POINTER
x.XOpenDisplay.argtypes=[ct.c_char_p]
x.XOpenDisplay.restype=p
d=x.XOpenDisplay(None)
if not d: sys.exit("Could not open XWayland")
x.XDefaultRootWindow.argtypes=[p]
x.XDefaultRootWindow.restype=u
x.XInternAtom.argtypes=[p,ct.c_char_p,i]
x.XInternAtom.restype=u
x.XGetWindowProperty.argtypes=[p,u,u,l,l,i,u,ptr(u),ptr(i),ptr(u),ptr(u),ptr(p)]
x.XQueryTree.argtypes=[p,u,ptr(u),ptr(u),ptr(ptr(u)),ptr(ct.c_uint)]
x.XFree.argtypes=[p]
x.XGetGeometry.argtypes=[p,u,ptr(u),ptr(i),ptr(i),ptr(ct.c_uint),ptr(ct.c_uint),ptr(ct.c_uint),ptr(ct.c_uint)]
root=x.XDefaultRootWindow(d)
pid=int(sys.argv[1])
atom=x.XInternAtom(d,b"_NET_WM_PID",False)
if not atom: sys.exit("No PID atom")

def window_pid(window):
    kind,fmt,n,rest,data=u(),i(),u(),u(),p()
    if x.XGetWindowProperty(d,window,atom,0,1,False,0,ct.byref(kind),ct.byref(fmt),ct.byref(n),ct.byref(rest),ct.byref(data)):
        return None
    try:
        return ct.cast(data,ptr(u))[0] if data and n.value and fmt.value==32 else None
    finally:
        if data: x.XFree(data)

def children(window):
    result, parent, items, length=u(),u(),ptr(u)(),ct.c_uint()
    if not x.XQueryTree(d,window,ct.byref(result),ct.byref(parent),ct.byref(items),ct.byref(length)): return []
    try:
        return [items[i] for i in range(length.value)]
    finally:
        if items: x.XFree(items)

def size(window):
    root_ret=u()
    left,top=i(),i()
    w,h,b,depth=(ct.c_uint() for _ in range(4))
    if x.XGetGeometry(d,window,ct.byref(root_ret),ct.byref(left),ct.byref(top),ct.byref(w),ct.byref(h),ct.byref(b),ct.byref(depth)):
        return w.value,h.value
    return 0,0

limit=time.monotonic()+10
while time.monotonic() < limit:
    candidates=children(root)
    for window in candidates.copy(): candidates+=children(window)
    matches=[(size(window),window) for window in candidates if window_pid(window)==pid]
    if matches:
        (w,h),window=max(matches,key=lambda item:item[0][0]*item[0][1])
        if w>400 and h>300:
            print(window,w,h)
            break
    time.sleep(.2)
else:
    sys.exit(f"No mapped diagnostic window for PID {pid}")
