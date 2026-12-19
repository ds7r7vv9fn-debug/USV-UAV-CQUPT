"""Bridge validated RTCM and live GGA between localhost and the semantic TCP route."""
import json
from pathlib import Path
import select
import socket
import time

from protocol import RtcmParser, validate_gga

ROOT = Path(__file__).resolve().parent
STATUS_PATH = ROOT.parent / '.local-tools' / 'ntrip' / 'semantic-bridge-status.json'
SEMANTIC = ('192.168.10.32', 18768)
RTCM_SOURCE = ('127.0.0.1', 18086)
GGA_TARGET = ('127.0.0.1', 18087)


def write_status(**updates):
    value = {'service': 'semantic-rtcm-ground-bridge', 'connected': False,
             'rtcm_frames': 0, 'rtcm_bytes': 0, 'gga_updates': 0,
             'last_error': '', 'updated_at': time.time()}
    try:
        if STATUS_PATH.exists():
            value.update(json.loads(STATUS_PATH.read_text(encoding='utf8')))
    except (OSError, ValueError, TypeError):
        pass
    value.update(updates)
    value['updated_at'] = time.time()
    STATUS_PATH.parent.mkdir(parents=True, exist_ok=True)
    temp = STATUS_PATH.with_suffix('.tmp')
    temp.write_text(json.dumps(value, ensure_ascii=False), encoding='utf8')
    temp.replace(STATUS_PATH)


def run_connection():
    semantic = socket.create_connection(SEMANTIC, 8)
    rtcm = socket.create_connection(RTCM_SOURCE, 5)
    gga = socket.create_connection(GGA_TARGET, 5)
    for sock in (semantic, rtcm, gga):
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
    semantic.setblocking(False)
    rtcm.setblocking(False)
    parser = RtcmParser()
    gga_buffer = bytearray()
    stats = {'rtcm_frames': 0, 'rtcm_bytes': 0, 'gga_updates': 0}
    last_status = 0.0
    write_status(connected=True, last_error='')
    try:
        while True:
            ready, _, _ = select.select([semantic, rtcm], [], [], 1)
            if semantic in ready:
                block = semantic.recv(4096)
                if not block:
                    raise ConnectionError('semantic route closed')
                gga_buffer.extend(block)
                if len(gga_buffer) > 4096:
                    raise ValueError('GGA input overflow')
                while b'\n' in gga_buffer:
                    line, _, rest = gga_buffer.partition(b'\n')
                    gga_buffer[:] = rest
                    checked = validate_gga(line.decode('ascii').rstrip('\r'))
                    gga.sendall(checked.encode('ascii'))
                    stats['gga_updates'] += 1
            if rtcm in ready:
                block = rtcm.recv(8192)
                if not block:
                    raise ConnectionError('local RTCM source closed')
                for frame in parser.feed(block):
                    semantic.sendall(frame)
                    stats['rtcm_frames'] += 1
                    stats['rtcm_bytes'] += len(frame)
            if time.monotonic() - last_status >= 5:
                write_status(connected=True, bad_crc=parser.bad_crc, **stats)
                last_status = time.monotonic()
    finally:
        for sock in (semantic, rtcm, gga):
            try:
                sock.close()
            except OSError:
                pass


def main():
    delay = 2
    while True:
        try:
            run_connection()
            delay = 2
        except KeyboardInterrupt:
            write_status(connected=False, last_error='stopped')
            return
        except Exception as error:
            write_status(connected=False, last_error=type(error).__name__)
            time.sleep(delay)
            delay = min(15, delay * 2)


if __name__ == '__main__':
    main()
