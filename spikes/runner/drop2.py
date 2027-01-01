import os, socket, subprocess, sys, time
for early in (True, False):
    s = socket.create_server(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
    p = subprocess.Popen([sys.argv[1]], cwd="examples/pong", env={**os.environ, "ROCCO_BRIDGE": str(port)}, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    while True:
        try: c = socket.create_connection(("127.0.0.1", port)); break
        except OSError: time.sleep(.005)
    c.sendall(b'{"op":"hello"}\n')
    if not early: c.recv(4096); time.sleep(1)
    p.stdout.close(); p.stdin.close(); c.close(); time.sleep(2)
    print("  all pipes close", "during start:" if early else "after start:", "lives" if p.poll() is None else p.returncode)
    if p.poll() is None: p.kill()
