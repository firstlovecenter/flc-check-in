#!/usr/bin/env python3
"""Bridge WSL usbmuxd connections to Windows Apple Mobile Device Service (127.0.0.1:27015)."""
import os
import signal
import socket
import subprocess
import threading

NODE_EXE = "/mnt/c/Program Files/nodejs/node.exe"
NODE_RELAY_JS = (
    "const net=require('net');"
    "const s=net.connect(27015,'127.0.0.1');"
    "process.stdin.pipe(s);"
    "s.pipe(process.stdout);"
    "s.on('end',()=>process.exit(0));"
    "s.on('error',()=>process.exit(1));"
    "process.stdin.on('end',()=>s.end());"
)
UNIX_SOCK_PATH = "/tmp/hineni-usbmuxd.sock"


def pump_sock_to_pipe(sock, pipe):
    try:
        while True:
            data = sock.recv(65536)
            if not data:
                break
            pipe.write(data)
            pipe.flush()
    except OSError:
        pass
    finally:
        try:
            pipe.close()
        except OSError:
            pass


def pump_pipe_to_sock(pipe, sock):
    try:
        while True:
            data = pipe.read1(65536) if hasattr(pipe, "read1") else pipe.read(4096)
            if not data:
                break
            sock.sendall(data)
    except OSError:
        pass
    finally:
        try:
            sock.shutdown(socket.SHUT_WR)
        except OSError:
            pass


def handle_client(conn):
    proc = subprocess.Popen(
        [NODE_EXE, "-e", NODE_RELAY_JS],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        bufsize=0,
    )
    t1 = threading.Thread(target=pump_sock_to_pipe, args=(conn, proc.stdin), daemon=True)
    t2 = threading.Thread(target=pump_pipe_to_sock, args=(proc.stdout, conn), daemon=True)
    t1.start()
    t2.start()
    t1.join()
    t2.join()
    try:
        conn.close()
    except OSError:
        pass
    try:
        proc.terminate()
    except OSError:
        pass


def serve_listener(srv):
    while True:
        try:
            conn, _ = srv.accept()
            threading.Thread(target=handle_client, args=(conn,), daemon=True).start()
        except OSError:
            break


def main():
    if os.path.exists(UNIX_SOCK_PATH):
        os.unlink(UNIX_SOCK_PATH)

    tcp_srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    tcp_srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    tcp_srv.bind(("127.0.0.1", 27015))
    tcp_srv.listen(32)

    unix_srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    unix_srv.bind(UNIX_SOCK_PATH)
    os.chmod(UNIX_SOCK_PATH, 0o666)
    unix_srv.listen(32)

    stop = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: stop.set())
    signal.signal(signal.SIGINT, lambda *_: stop.set())

    threading.Thread(target=serve_listener, args=(tcp_srv,), daemon=True).start()
    threading.Thread(target=serve_listener, args=(unix_srv,), daemon=True).start()
    print("BRIDGE_READY", flush=True)
    stop.wait()


if __name__ == "__main__":
    main()
