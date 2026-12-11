import ctypes as c
import sys
import time
X=c.CDLL('libX11.so.6')
T=c.CDLL('libXtst.so.6')
P,U,I=c.c_void_p,c.c_ulong,c.c_int
X.XOpenDisplay.argtypes=[c.c_char_p]
X.XOpenDisplay.restype=P
X.XDefaultRootWindow.argtypes=[P]
X.XDefaultRootWindow.restype=U
X.XTranslateCoordinates.argtypes=[P,U,U,I,I,c.POINTER(I),c.POINTER(I),c.POINTER(U)]
X.XSync.argtypes=[P,I]
T.XTestFakeMotionEvent.argtypes=[P,I,I,I,U]
T.XTestFakeButtonEvent.argtypes=[P,c.c_uint,I,U]
display=X.XOpenDisplay(None)
assert display
wid,x,y,button,count=map(int,sys.argv[1:])
dx,dy,child=I(),I(),U()
assert X.XTranslateCoordinates(display,wid,X.XDefaultRootWindow(display),x,y,c.byref(dx),c.byref(dy),c.byref(child))
T.XTestFakeMotionEvent(display,-1,dx.value,dy.value,0)
X.XSync(display,0)
for _ in range(count):
    T.XTestFakeButtonEvent(display,button,1,0)
    T.XTestFakeButtonEvent(display,button,0,0)
    X.XSync(display,0)
    time.sleep(.06)
