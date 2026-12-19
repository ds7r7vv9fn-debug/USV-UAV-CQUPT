"""Pure RTCM3 and NMEA validation; no hardware or network side effects."""
import datetime
import math


def crc24q(data):
    crc = 0
    for b in data:
        crc ^= b << 16
        for _ in range(8):
            crc <<= 1
            if crc & 0x1000000:
                crc ^= 0x1864CFB
    return crc & 0xffffff


class RtcmParser:
    def __init__(self):
        self.buffer = bytearray()
        self.bad_crc = 0

    def feed(self, data):
        self.buffer.extend(data)
        frames = []
        while self.buffer:
            if self.buffer[0] != 0xd3:
                del self.buffer[0]
                continue
            if len(self.buffer) < 3:
                break
            if self.buffer[1] & 0xfc:
                del self.buffer[0]
                continue
            size = ((self.buffer[1] & 3) << 8 | self.buffer[2]) + 6
            if len(self.buffer) < size:
                break
            candidate = bytes(self.buffer[:size])
            if crc24q(candidate[:-3]) != int.from_bytes(candidate[-3:], 'big'):
                self.bad_crc += 1
                del self.buffer[0]
                continue
            del self.buffer[:size]
            frames.append(candidate)
        return frames


def validate_gga(text):
    text = text.strip()
    if len(text) > 256 or '\r' in text or '\n' in text:
        raise ValueError('请输入单条完整的真实 GGA 语句')
    if not text.startswith('$') or '*' not in text:
        raise ValueError('GGA 缺少 $ 或校验和')
    body, checksum = text[1:].split('*')
    check = 0
    for char in body:
        check ^= ord(char)
    if len(checksum) != 2 or check != int(checksum, 16):
        raise ValueError('GGA 校验和不正确')
    f = body.split(',')
    if len(f) < 15 or f[0] not in ('GPGGA', 'GNGGA') or int(f[6] or 0) not in (1, 2, 4, 5):
        raise ValueError('需要具有有效定位的 GPGGA 或 GNGGA')
    for value, direction, limit, digits in [(f[2], f[3], 90, 2), (f[4], f[5], 180, 3)]:
        degrees, minutes = int(value[:digits]), float(value[digits:])
        if not math.isfinite(minutes) or minutes < 0 or minutes >= 60 or degrees + minutes/60 > limit:
            raise ValueError('GGA 经纬度无效')
        if direction not in (('N', 'S') if digits == 2 else ('E', 'W')):
            raise ValueError('GGA 经纬度方向无效')
    return text + '\r\n'


def refresh_gga_time(gga):
    # Position remains explicitly supplied by the operator, never fabricated.
    f = validate_gga(gga).strip()[1:].split('*')[0].split(',')
    f[1] = datetime.datetime.now(datetime.timezone.utc).strftime('%H%M%S.00')
    body = ','.join(f)
    check = 0
    for char in body:
        check ^= ord(char)
    return '$' + body + '*%02X\r\n' % check


def read_response(stream):
    line = stream.readline(4096)
    if not line or len(line) >= 4096:
        raise ValueError('无效的 NTRIP 响应')
    status = line.decode('ascii', 'replace').strip()
    if not (status.startswith('ICY 200 ') or status.startswith('HTTP/1.0 200 ') or status.startswith('HTTP/1.1 200 ')):
        # Do not log bodies or credentials returned by an upstream server.
        if '401' in status or '403' in status:
            raise ValueError('千寻认证失败：检查差分账号、密码、有效期及权限')
        raise ValueError('千寻未返回差分流：' + status[:80])
    headers = {}
    for _ in range(100):
        line = stream.readline(4096)
        if line in (b'\r\n', b'\n'):
            break
        if not line or len(line) >= 4096:
            raise ValueError('NTRIP 响应头不完整')
        k, _, v = line.decode('ascii', 'replace').partition(':')
        headers[k.lower()] = v.strip()
    else:
        raise ValueError('NTRIP 响应头过长')
    if 'sourcetable' in headers.get('content-type', '').lower():
        raise ValueError('收到源表而非差分数据，请检查接入点')
    return headers


def body_blocks(stream, headers):
    if 'chunked' not in headers.get('transfer-encoding', '').lower():
        while True:
            data = stream.read1(8192)
            if not data:
                return
            yield data
    else:
        while True:
            line = stream.readline(128)
            size = int(line.split(b';')[0].strip(), 16)
            if not 0 <= size <= 1024*1024:
                raise ValueError('NTRIP 分块长度异常')
            if size == 0:
                return
            data = stream.read(size)
            if len(data) != size or stream.read(2) != b'\r\n':
                raise ValueError('NTRIP 分块不完整')
            yield data
