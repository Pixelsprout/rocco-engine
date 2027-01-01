"""PROTOTYPE: does a real game outlive its Driver, and its log pipe?"""
import os, socket, subprocess, sys, time
g = sys.argv[1]
for name in ("Driver leaves, log open", "log pipe closes, Driver stays", "both"):
    s = socket.create_server(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
    p = subprocess.Popen([g], cwd="examples/pong", env={**os.environ, "ROCCO_BRIDGE": str(port)}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    while True:
        try: c = socket.create_connection(("127.0.0.1", port)); break
        except OSError: time.sleep(.05)
    c.sendall(b'{"op":"hello"}\n'); c.recv(4096)
    if name != "Driver leaves, log open": p.stdout.close()
    c.sendall(b'{"op":"step","n":1}\n')
    if name != "log pipe closes, Driver stays": c.close()
    time.sleep(2); print(f"  {name}: {'lives' if p.poll() is None else p.returncode}")
    if p.poll() is None: p.kill()
    if p.stdout and not p.stdout.closed: print("   ", p.stdout.read()[-200:])
