"""Windows NTRIP receiver with a loopback-only semantic GGA/RTCM interface."""
import base64
import collections
import ctypes
from ctypes import wintypes
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import select
import socket
import socketserver
import threading
import time

from protocol import RtcmParser, body_blocks, read_response, refresh_gga_time, validate_gga

ROOT = Path(__file__).resolve().parent
PRIVATE = ROOT.parent / '.local-tools' / 'ntrip'
PRIVATE.mkdir(parents=True, exist_ok=True)
HOST, PORT, MOUNT = 'rtk.ntrip.qxwz.com', 8002, 'AUTO'
STOP = threading.Event()
LOCK = threading.RLock()
CONDITION = threading.Condition(LOCK)
CONFIG = {'username': '', 'password': '', 'enabled': False}
STATUS = {'state': 'STOPPED', 'message': '请填写差分账号和密码', 'frames': 0, 'bytes': 0,
          'bad_crc': 0, 'gga_sent': 0, 'last_rtcm': None, 'message_types': {}, 'connections': 0}
GGA, GGA_AT, GGA_SOURCE, REVISION = '', 0.0, '', 0
HISTORY = collections.deque(maxlen=128)
CSRF = secrets.token_urlsafe(32)
BRIDGE_STATUS = PRIVATE / 'semantic-bridge-status.json'


class Blob(ctypes.Structure):
    _fields_ = [('size', wintypes.DWORD), ('data', ctypes.POINTER(ctypes.c_ubyte))]


def dpapi(raw, protect=True):
    buf = ctypes.create_string_buffer(raw)
    src = Blob(len(raw), ctypes.cast(buf, ctypes.POINTER(ctypes.c_ubyte)))
    dst = Blob()
    crypt = ctypes.WinDLL('crypt32', use_last_error=True)
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    method = crypt.CryptProtectData if protect else crypt.CryptUnprotectData
    method.argtypes = [ctypes.POINTER(Blob), ctypes.c_void_p, ctypes.POINTER(Blob), ctypes.c_void_p,
                       ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(Blob)]
    method.restype = wintypes.BOOL
    kernel.LocalFree.argtypes = [ctypes.c_void_p]
    if not method(ctypes.byref(src), None, None, None, None, 1, ctypes.byref(dst)):
        raise OSError('Windows 本用户凭据加密/解密失败')
    try:
        return ctypes.string_at(dst.data, dst.size)
    finally:
        kernel.LocalFree(dst.data)


def save_config():
    protected = dpapi(json.dumps(CONFIG).encode('utf8'))
    target = PRIVATE / 'credentials.dpapi'
    temp = target.with_suffix('.tmp')
    temp.write_bytes(protected)
    os.replace(temp, target)


def load_config():
    path = PRIVATE / 'credentials.dpapi'
    if path.exists():
        CONFIG.update(json.loads(dpapi(path.read_bytes(), False)))
    # Never persist a manually entered receiver position or reuse one after restart.


def state(name, message):
    with LOCK:
        STATUS.update(state=name, message=message)


def fresh_gga():
    with LOCK:
        ttl = 15 if GGA_SOURCE == 'semantic_auto' else 120
        return refresh_gga_time(GGA) if GGA and time.monotonic() - GGA_AT <= ttl else None


def set_gga(value, source):
    global GGA, GGA_AT, GGA_SOURCE
    checked = validate_gga(value)
    with LOCK:
        GGA, GGA_AT, GGA_SOURCE = checked, time.monotonic(), source


def bridge_snapshot():
    try:
        age = time.time() - BRIDGE_STATUS.stat().st_mtime
        value = json.loads(BRIDGE_STATUS.read_text(encoding='utf8'))
        if age <= 15 and value.get('service') == 'semantic-rtcm-ground-bridge':
            value['status_age_s'] = round(age, 1)
            return value
    except (OSError, ValueError, TypeError):
        pass
    return {'connected': False, 'status_age_s': None, 'rtcm_frames': 0, 'rtcm_bytes': 0}


def snapshot():
    with LOCK:
        bridge = bridge_snapshot()
        ttl = 15 if GGA_SOURCE == 'semantic_auto' else 120
        result = dict(STATUS)
        result.update(service='uavusv-ntrip-local', server=HOST, port=PORT, mountpoint=MOUNT, coordinate_frame='WGS84',
                      enabled=CONFIG['enabled'], credentials_configured=bool(CONFIG['username'] and CONFIG['password']),
                      gga_age_s=round(time.monotonic()-GGA_AT, 1) if GGA else None,
                      gga_valid=bool(GGA and time.monotonic()-GGA_AT <= ttl), gga_source=GGA_SOURCE or None,
                      rtcm_age_s=round(time.monotonic()-HISTORY[-1][1], 1) if HISTORY else None,
                      output='tcp://127.0.0.1:18086', gga_input='tcp://127.0.0.1:18087',
                      deployment='semantic_rtcm', inject_enabled=bool(bridge.get('connected')),
                      semantic_bridge=bridge)
        if result['state'] == 'STREAMING' and (result['rtcm_age_s'] is None or result['rtcm_age_s'] > 10):
            result.update(state='WAITING_RTCM', message='已连接，等待有效 RTCM 数据')
        return result


def publish(frame):
    with CONDITION:
        if not CONFIG['enabled']:
            return
        STATUS['frames'] += 1
        STATUS['bytes'] += len(frame)
        STATUS['last_rtcm'] = time.strftime('%Y-%m-%d %H:%M:%S', time.localtime())
        if len(frame) >= 8:
            kind = str((frame[3] << 4) | (frame[4] >> 4))
            STATUS['message_types'][kind] = STATUS['message_types'].get(kind, 0) + 1
        HISTORY.append((STATUS['frames'], time.monotonic(), frame))
        CONDITION.notify_all()
        state('STREAMING', '正在接收并校验 RTCM，通过语义链路发送到机载电脑和飞控')


def connection(cfg, version):
    gga = fresh_gga()
    if not gga:
        return
    state('CONNECTING', '正在连接千寻服务器')
    with socket.create_connection((HOST, PORT), 10) as sock:
        sock.settimeout(10)
        auth = base64.b64encode((cfg['username']+':'+cfg['password']).encode('utf8')).decode('ascii')
        request = ('GET /%s HTTP/1.1\r\nHost: %s:%d\r\nUser-Agent: NTRIP UAVUSV-Local/1.0\r\n'
                   'Ntrip-Version: Ntrip/2.0\r\nAuthorization: Basic %s\r\nNtrip-GGA: %s\r\n'
                   'Connection: close\r\n\r\n') % (MOUNT, HOST, PORT, auth, gga.strip())
        sock.sendall(request.encode('ascii'))
        stream = sock.makefile('rb')
        try:
            headers = read_response(stream)
            with LOCK:
                STATUS['connections'] += 1
            state('WAITING_RTCM', '千寻认证成功，等待有效 RTCM 数据')
            done = threading.Event()

            def send_positions():
                last = 0.0
                try:
                    while not done.wait(.2):
                        with LOCK:
                            active = CONFIG['enabled'] and REVISION == version
                        current = fresh_gga()
                        if not active or not current:
                            sock.shutdown(socket.SHUT_RDWR)
                            return
                        if time.monotonic()-last >= 5:
                            sock.sendall(current.encode('ascii'))
                            with LOCK:
                                STATUS['gga_sent'] += 1
                            last = time.monotonic()
                except OSError:
                    pass

            sender = threading.Thread(target=send_positions, daemon=True)
            sender.start()
            parser = RtcmParser()
            try:
                for block in body_blocks(stream, headers):
                    with LOCK:
                        active = CONFIG['enabled'] and REVISION == version
                    if not active or not fresh_gga():
                        break
                    for frame in parser.feed(block):
                        publish(frame)
                    with LOCK:
                        STATUS['bad_crc'] += parser.bad_crc
                    parser.bad_crc = 0
            finally:
                done.set()
                sender.join(1)
        finally:
            stream.close()


def worker():
    delay = 2
    while not STOP.is_set():
        with LOCK:
            cfg, version = dict(CONFIG), REVISION
        if not cfg['enabled']:
            state('STOPPED', '已停止；填写凭据和有效 GGA 后启动')
            STOP.wait(1)
            continue
        if not cfg['username'] or not cfg['password']:
            state('WAITING_CREDENTIALS', '等待差分账号和密码')
            STOP.wait(1)
            continue
        if not fresh_gga():
            state('WAITING_GGA', '等待真实接收机 GGA；本机手工输入有效期为120秒')
            STOP.wait(1)
            continue
        try:
            connection(cfg, version)
            delay = 2
            state('RECONNECTING', '连接已关闭，等待位置更新或重新连接')
        except ValueError as error:
            state('ERROR', str(error))
            delay = min(60, delay * 2)
        except Exception:
            # Never write credentials, Authorization headers or locations to logs.
            state('RECONNECTING', '连接中断或超时，正在退避重试')
            delay = min(30, delay * 2)
        STOP.wait(delay)


class Output(socketserver.BaseRequestHandler):
    slots = threading.BoundedSemaphore(8)

    def handle(self):
        if not self.slots.acquire(False):
            return
        try:
            self.request.settimeout(2)
            with LOCK:
                cursor = STATUS['frames']
            while not STOP.is_set():
                with CONDITION:
                    CONDITION.wait_for(lambda: STATUS['frames'] > cursor or STOP.is_set(), timeout=1)
                    frames = [(seq, data) for seq, at, data in HISTORY if seq > cursor and time.monotonic()-at <= 2] if CONFIG['enabled'] else []
                    if not frames:
                        cursor = STATUS['frames']
                # This output is receive-only. Readability means EOF or unsupported input.
                if select.select([self.request], [], [], 0)[0]:
                    return
                for seq, data in frames:
                    self.request.sendall(data)
                    cursor = seq
        except OSError:
            pass
        finally:
            self.slots.release()


class GgaInput(socketserver.BaseRequestHandler):
    """Accept validated live GGA only from a local semantic bridge process."""
    slots = threading.BoundedSemaphore(2)

    def handle(self):
        if not self.slots.acquire(False):
            return
        try:
            self.request.settimeout(20)
            stream = self.request.makefile('rb')
            while not STOP.is_set():
                line = stream.readline(512)
                if not line or len(line) >= 512:
                    return
                try:
                    set_gga(line.decode('ascii'), 'semantic_auto')
                except (UnicodeError, ValueError):
                    return
        except OSError:
            pass
        finally:
            self.slots.release()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, code, value):
        raw = json.dumps(value, ensure_ascii=False).encode('utf8')
        self.send_response(code)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def allowed(self):
        return self.headers.get('Host') in ('127.0.0.1:18085', 'localhost:18085')

    def do_GET(self):
        if not self.allowed():
            return self.reply(403, {'error': 'Host rejected'})
        if self.path == '/api/status':
            return self.reply(200, snapshot())
        if self.path != '/':
            return self.reply(404, {'error': 'Not found'})
        page = (ROOT / 'index.html').read_text(encoding='utf8').replace('__CSRF__', CSRF).encode('utf8')
        self.send_response(200)
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(page)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Security-Policy', "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(page)

    def do_POST(self):
        global REVISION
        if (not self.allowed() or self.headers.get('Origin') not in ('http://127.0.0.1:18085', 'http://localhost:18085')
                or not hmac.compare_digest(self.headers.get('X-CSRF-Token', ''), CSRF)):
            return self.reply(403, {'error': '请求来源无效'})
        try:
            size = int(self.headers.get('Content-Length', 0))
            if not 0 < size <= 4096:
                raise ValueError('请求长度无效')
            body = json.loads(self.rfile.read(size))
            with LOCK:
                if self.path == '/api/config':
                    user, password = body.get('username', ''), body.get('password', '')
                    if not isinstance(user, str) or not isinstance(password, str) or len(user) > 200 or len(password) > 200:
                        raise ValueError('账号或密码长度无效')
                    if user:
                        if ':' in user or any(ord(x) < 32 or ord(x) > 126 for x in user):
                            raise ValueError('差分账号格式无效')
                        CONFIG['username'] = user
                    if password:
                        CONFIG['password'] = password
                    CONFIG['enabled'] = False
                    save_config()
                    REVISION += 1
                elif self.path == '/api/gga':
                    set_gga(body.get('gga', ''), 'manual')
                elif self.path in ('/api/start', '/api/stop'):
                    if self.path == '/api/start' and not (CONFIG['username'] and CONFIG['password']):
                        raise ValueError('请先保存千寻差分账号和密码')
                    CONFIG['enabled'] = self.path == '/api/start'
                    REVISION += 1
                    save_config()
                else:
                    return self.reply(404, {'error': 'Not found'})
            self.reply(200, {'ok': True})
        except (ValueError, TypeError, KeyError, AttributeError):
            self.reply(400, {'error': '输入无效：检查账号及GGA格式和校验和'})
        except Exception:
            self.reply(500, {'error': '本机保存失败，请检查文件权限'})


def main():
    load_config()
    # Binding both ports before starting prevents a second process from connecting to Qianxun.
    httpd = ThreadingHTTPServer(('127.0.0.1', 18085), Handler)
    class Server(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True
    output = Server(('127.0.0.1', 18086), Output)
    gga_input = Server(('127.0.0.1', 18087), GgaInput)
    threading.Thread(target=output.serve_forever, daemon=True).start()
    threading.Thread(target=gga_input.serve_forever, daemon=True).start()
    threading.Thread(target=worker, daemon=True).start()
    print('Local NTRIP client ready: http://127.0.0.1:18085 ; local RTCM TCP 18086', flush=True)
    try:
        httpd.serve_forever()
    finally:
        STOP.set()
        output.shutdown()
        httpd.server_close()
        gga_input.shutdown()
        output.server_close()
        gga_input.server_close()


if __name__ == '__main__':
    main()
