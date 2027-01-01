"""PROTOTYPE child: stands in for a build or a game."""
import faulthandler, os, subprocess, sys, time
mode = sys.argv[1]
if mode == "lines":  # one timestamped line each 20 ms
    for _ in range(int(sys.argv[2])):
        print(f"T {time.time():.6f}", flush=True); time.sleep(0.02)
elif mode == "burst":  # many lines at once
    for i in range(int(sys.argv[2])): print(f"line {i} " + "x" * 80)
elif mode == "exit": print("last words", flush=True); sys.exit(int(sys.argv[2]))
elif mode == "fault": 
    print("last words", flush=True)
    if os.name == "nt":  # the exit code that Windows gives an access violation
        import ctypes; k = ctypes.windll.kernel32; k.GetCurrentProcess.restype = ctypes.c_void_p
        k.TerminateProcess(ctypes.c_void_p(k.GetCurrentProcess()), ctypes.c_uint(0xC0000005))
    faulthandler._sigsegv()
elif mode == "tree":
    kid = subprocess.Popen([sys.executable, __file__, "sleep"])
    print(f"KID {kid.pid}", flush=True); time.sleep(120)
elif mode == "eof":  # ends when its stdin pipe closes
    sys.stdin.read()
elif mode == "sleep": time.sleep(120)
elif mode == "bridge":  # a game whose host ends with its Driver
    import socket
    at = socket.create_server(("127.0.0.1", int(os.environ["ROCCO_BRIDGE"]))); conn, _ = at.accept()
    while conn.recv(4096): conn.sendall(b'{"ok":true}\n')
elif mode == "serve":  # a game that stays when its Driver leaves, as a real one does
    import socket
    at = socket.create_server(("127.0.0.1", int(os.environ["ROCCO_BRIDGE"])))
    while True:
        conn, _ = at.accept()
        try:
            while conn.recv(4096): conn.sendall(b'{"ok":true}\n')
        except OSError: pass
elif mode == "load":  # a build that keeps every core busy for some seconds
    kids = [subprocess.Popen([sys.executable, "-c", f"import time; t=time.time()+{sys.argv[2]}\nwhile time.time()<t: pass"]) for _ in range(os.cpu_count())]
    for kid in kids: kid.wait()
    print("built")
