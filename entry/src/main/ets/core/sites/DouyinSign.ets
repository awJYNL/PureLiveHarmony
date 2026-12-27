import { md5Hex, utf8ToBytes } from '../../common/CryptoUtils';

/**
 * Pure TypeScript / ArkTS port of PureLive's douyin_sign.dart:
 * SM3, RC4, msToken, a_bogus (API signing), X-Bogus (danmaku signature), visitorId.
 */
const MS_TOKEN_ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789=';
const ALPHABET_0: string = 'Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe';
const ALPHABET_1: string = 'ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe';
const X_BOGUS_ALPHABET: string = 'Dkdpgh4ZKsQB80/Mfvw36XI1R25+WUAlEi7NLboqYTOPuzmFjJnryx9HVGcaStCe';

const ORDER_INDEX: number[] = [
  18, 20, 52, 26, 30, 34, 58, 38, 40, 53, 42, 21, 27, 54, 55, 31, 35, 57, 39, 41, 43, 22, 28, 32,
  60, 36, 23, 29, 33, 37, 44, 45, 59, 46, 47, 48, 49, 50, 24, 25, 65, 66, 70, 71
];

const CHECK_ORDER: number[] = [
  18, 20, 26, 30, 34, 38, 40, 42, 21, 27, 31, 35, 39, 41, 43, 22, 28, 32, 36, 23, 29, 33, 37, 44,
  45, 46, 47, 48, 49, 50, 24, 25, 52, 53, 54, 55, 57, 58, 59, 60, 65, 66, 70, 71
];

const CIPHER_TABLE: number[] = [
  121, 243, 55, 234, 103, 36, 47, 228, 30, 231, 106, 6, 115, 95, 78, 101, 250, 207, 198, 50, 139, 227, 220, 105,
  97, 143, 34, 28, 194, 215, 18, 100, 159, 160, 43, 8, 169, 217, 180, 120, 247, 45, 90, 11, 27, 197, 46, 3,
  84, 72, 5, 68, 62, 56, 221, 75, 144, 79, 73, 161, 178, 81, 64, 187, 134, 117, 186, 118, 16, 241, 130, 71,
  89, 147, 122, 129, 65, 40, 88, 150, 110, 219, 199, 255, 181, 254, 48, 4, 195, 248, 208, 32, 116, 167, 69, 201,
  17, 124, 125, 104, 96, 83, 80, 127, 236, 108, 154, 126, 204, 15, 20, 135, 112, 158, 13, 1, 188, 164, 210, 237,
  222, 98, 212, 77, 253, 42, 170, 202, 26, 22, 29, 182, 251, 10, 173, 152, 58, 138, 54, 141, 185, 33, 157, 31,
  252, 132, 233, 235, 102, 196, 191, 223, 240, 148, 39, 123, 92, 82, 128, 109, 57, 24, 38, 113, 209, 245, 2, 119,
  153, 229, 189, 214, 230, 174, 232, 63, 52, 205, 86, 140, 66, 175, 111, 171, 246, 133, 238, 193, 99, 60, 74, 91,
  225, 51, 76, 37, 145, 211, 166, 151, 213, 206, 0, 200, 244, 176, 218, 44, 184, 172, 49, 216, 93, 168, 53, 21,
  183, 41, 67, 85, 224, 155, 226, 242, 87, 177, 146, 70, 190, 12, 162, 19, 137, 114, 25, 165, 163, 192, 23, 59,
  9, 94, 179, 107, 35, 7, 142, 131, 239, 203, 149, 136, 61, 249, 14, 156
];

const SM3_IV: number[] = [
  0x7380166f, 0x4914b2b9, 0x172442d7, 0xda8a0600,
  0xa96f30bc, 0x163138aa, 0xe38dee4d, 0xb0fb0e4e
];

function rotl32(x: number, n: number): number {
  const s = n & 31;
  return s === 0 ? (x >>> 0) : (((x << s) | (x >>> (32 - s))) >>> 0);
}

export function sm3Digest(data: Uint8Array): Uint8Array {
  const bitLen = data.length * 8;
  const padZeroCount = (56 - ((data.length + 1) % 64) + 64) % 64;
  const totalLen = data.length + 1 + padZeroCount + 8;
  const padded = new Uint8Array(totalLen);
  padded.set(data, 0);
  padded[data.length] = 0x80;
  const hi = Math.floor(bitLen / 0x100000000);
  const lo = bitLen >>> 0;
  const view = new DataView(padded.buffer);
  view.setUint32(totalLen - 8, hi, false);
  view.setUint32(totalLen - 4, lo, false);

  const v: number[] = SM3_IV.slice();
  const w: number[] = new Array<number>(68).fill(0);
  const w1: number[] = new Array<number>(64).fill(0);

  for (let offset = 0; offset < totalLen; offset += 64) {
    for (let j = 0; j < 16; j++) {
      w[j] = view.getUint32(offset + 4 * j, false);
    }
    for (let j = 16; j < 68; j++) {
      const x = (w[j - 16] ^ w[j - 9] ^ rotl32(w[j - 3], 15)) >>> 0;
      const p1 = (x ^ rotl32(x, 15) ^ rotl32(x, 23)) >>> 0;
      w[j] = (p1 ^ rotl32(w[j - 13], 7) ^ w[j - 6]) >>> 0;
    }
    for (let j = 0; j < 64; j++) {
      w1[j] = (w[j] ^ w[j + 4]) >>> 0;
    }

    let a = v[0];
    let b = v[1];
    let c = v[2];
    let d = v[3];
    let e = v[4];
    let f = v[5];
    let g = v[6];
    let h = v[7];

    for (let j = 0; j < 64; j++) {
      const t = j < 16 ? 0x79cc4519 : 0x7a879d8a;
      const ss1 = rotl32((rotl32(a, 12) + e + rotl32(t, j)) >>> 0, 7);
      const ss2 = (ss1 ^ rotl32(a, 12)) >>> 0;
      const ff = j < 16 ? ((a ^ b ^ c) >>> 0) : (((a & b) | (a & c) | (b & c)) >>> 0);
      const gg = j < 16 ? ((e ^ f ^ g) >>> 0) : (((e & f) | ((~e >>> 0) & g)) >>> 0);
      const tt1 = (ff + d + ss2 + w1[j]) >>> 0;
      const tt2 = (gg + h + ss1 + w[j]) >>> 0;
      d = c;
      c = rotl32(b, 9);
      b = a;
      a = tt1;
      h = g;
      g = rotl32(f, 19);
      f = e;
      e = (tt2 ^ rotl32(tt2, 9) ^ rotl32(tt2, 17)) >>> 0;
    }

    v[0] = (v[0] ^ a) >>> 0;
    v[1] = (v[1] ^ b) >>> 0;
    v[2] = (v[2] ^ c) >>> 0;
    v[3] = (v[3] ^ d) >>> 0;
    v[4] = (v[4] ^ e) >>> 0;
    v[5] = (v[5] ^ f) >>> 0;
    v[6] = (v[6] ^ g) >>> 0;
    v[7] = (v[7] ^ h) >>> 0;
  }

  const out = new Uint8Array(32);
  const outView = new DataView(out.buffer);
  for (let i = 0; i < 8; i++) {
    outView.setUint32(4 * i, v[i], false);
  }
  return out;
}

function rc4(key: number[], data: number[]): number[] {
  const s: number[] = [];
  for (let i = 0; i < 256; i++) {
    s.push(i);
  }
  let j = 0;
  for (let i = 0; i < 256; i++) {
    j = (j + s[i] + key[i % key.length]) & 255;
    const tmp = s[i];
    s[i] = s[j];
    s[j] = tmp;
  }
  let i = 0;
  j = 0;
  const out: number[] = [];
  for (let idx = 0; idx < data.length; idx++) {
    i = (i + 1) & 255;
    j = (j + s[i]) & 255;
    const tmp = s[i];
    s[i] = s[j];
    s[j] = tmp;
    out.push((data[idx] ^ s[(s[i] + s[j]) & 255]) & 255);
  }
  return out;
}

function customBase64(bytes: number[], alphabet: string, padToFour: boolean): string {
  let out = '';
  let count = 0;
  for (let i = 0; i < bytes.length; i += 3) {
    const remaining = bytes.length - i;
    const n = (bytes[i] << 16) | (remaining > 1 ? bytes[i + 1] << 8 : 0) | (remaining > 2 ? bytes[i + 2] : 0);
    const chars = remaining > 2 ? 4 : remaining + 1;
    for (let j = 0; j < chars; j++) {
      out += alphabet.charAt((n >> (18 - 6 * j)) & 0x3f);
      count++;
    }
    if (!padToFour && remaining < 3) {
      out += '='.repeat(3 - remaining);
    }
  }
  if (padToFour) {
    const pad = (4 - (count % 4)) % 4;
    if (pad > 0) {
      out += '='.repeat(pad);
    }
  }
  return out;
}

function streamTransform(bytes: number[]): number[] {
  const table = CIPHER_TABLE.slice();
  const len = table.length;
  const out: number[] = [];
  let indexB = table[1];
  let initial = 0;
  let valueE = 0;
  for (let idx = 0; idx < bytes.length; idx++) {
    let sum = 0;
    if (idx === 0) {
      initial = table[indexB];
      sum = indexB + initial;
      table[1] = initial;
      table[indexB] = indexB;
    } else {
      sum = initial + valueE;
    }
    out.push((bytes[idx] ^ table[sum % len]) & 255);
    const next = (idx + 2) % len;
    valueE = table[next];
    sum = (indexB + valueE) % len;
    initial = table[sum];
    table[sum] = table[next];
    table[next] = initial;
    indexB = sum;
  }
  return out;
}

export class DouyinSigner {
  private readonly userAgent: string;
  private readonly fingerprint: string;

  constructor(userAgent: string) {
    this.userAgent = userAgent;
    this.fingerprint = '1920|1080|1948|1160|0|0|0|0|1920|1080|1920|1040|1920|1080|24|24|Win32';
  }

  static generateMsToken(length: number = 184): string {
    let out = '';
    for (let i = 0; i < length; i++) {
      out += MS_TOKEN_ALPHABET.charAt(Math.floor(Math.random() * MS_TOKEN_ALPHABET.length));
    }
    return out;
  }

  static generateVisitorId(): string {
    let out = '7' + String(3 + Math.floor(Math.random() * 7));
    for (let i = 0; i < 17; i++) {
      out += String(Math.floor(Math.random() * 10));
    }
    return out;
  }

  aBogus(query: string, body: string = ''): string {
    const start = Date.now();
    const paramsHash = sm3Digest(sm3Digest(utf8ToBytes(query + 'cus')));
    const bodyHash = sm3Digest(sm3Digest(utf8ToBytes(body + 'cus')));
    const uaUnits: number[] = [];
    for (let i = 0; i < this.userAgent.length; i++) {
      uaUnits.push(this.userAgent.charCodeAt(i) & 0xff);
    }
    const uaB64 = customBase64(rc4([0, 1, 14], uaUnits), ALPHABET_1, false);
    const uaHash = sm3Digest(utf8ToBytes(uaB64));
    const end = Date.now();

    const aid = 6383;
    const fields = new Map<number, number>();
    fields.set(8, 3);
    fields.set(18, 44);
    fields.set(20, (start >>> 24) & 255);
    fields.set(21, (start >>> 16) & 255);
    fields.set(22, (start >>> 8) & 255);
    fields.set(23, start & 255);
    fields.set(24, 0);
    fields.set(25, 0);
    fields.set(26, 0);
    fields.set(27, 0);
    fields.set(28, 0);
    fields.set(29, 0);
    fields.set(30, 0);
    fields.set(31, 1);
    fields.set(32, 0);
    fields.set(33, 0);
    fields.set(34, 0);
    fields.set(35, 0);
    fields.set(36, 0);
    fields.set(37, 14);
    fields.set(38, paramsHash[21]);
    fields.set(39, paramsHash[22]);
    fields.set(40, bodyHash[21]);
    fields.set(41, bodyHash[22]);
    fields.set(42, uaHash[23]);
    fields.set(43, uaHash[24]);
    fields.set(44, (end >>> 24) & 255);
    fields.set(45, (end >>> 16) & 255);
    fields.set(46, (end >>> 8) & 255);
    fields.set(47, end & 255);
    fields.set(48, 3);
    fields.set(49, 0);
    fields.set(50, 0);
    fields.set(51, 0);
    fields.set(52, 0);
    fields.set(53, 0);
    fields.set(54, 0);
    fields.set(55, 0);
    fields.set(56, aid);
    fields.set(57, aid & 255);
    fields.set(58, (aid >>> 8) & 255);
    fields.set(59, (aid >>> 16) & 255);
    fields.set(60, (aid >>> 24) & 255);
    fields.set(64, this.fingerprint.length);
    fields.set(65, this.fingerprint.length);
    fields.set(66, 0);
    fields.set(69, 0);
    fields.set(70, 0);
    fields.set(71, 0);

    const values: number[] = [];
    for (let i = 0; i < ORDER_INDEX.length; i++) {
      values.push(fields.get(ORDER_INDEX[i]) ?? 0);
    }
    for (let i = 0; i < this.fingerprint.length; i++) {
      values.push(this.fingerprint.charCodeAt(i) & 0xff);
    }
    let check = 0;
    for (let i = 0; i < CHECK_ORDER.length; i++) {
      check ^= fields.get(CHECK_ORDER[i]) ?? 0;
    }
    values.push(check & 255);

    const prefix: number[] = [];
    for (let g = 0; g < 3; g++) {
      const val = Math.floor(Math.random() * 10000);
      prefix.push((val & 255 & 170) | 1);
      prefix.push((val & 255 & 85) | 2);
      prefix.push(((val >>> 8) & 170) | 5);
      prefix.push(((val >>> 8) & 85) | 40);
    }

    const transformed = streamTransform(values);
    return customBase64(prefix.concat(transformed), ALPHABET_0, true);
  }

  danmakuSignature(roomId: string, userUniqueId: string): string {
    const stub = [
      'live_id=1',
      'aid=6383',
      'version_code=180800',
      'webcast_sdk_version=1.0.15',
      `room_id=${roomId}`,
      'sub_room_id=',
      'sub_channel_id=',
      'did_rule=3',
      `user_unique_id=${userUniqueId}`,
      'device_platform=web',
      'device_type=',
      'ac=',
      'identity=audience'
    ].join(',');
    return this.xBogus(md5Hex(stub));
  }

  xBogus(msStubHex: string): string {
    const r1 = Math.floor(Math.random() * 256);
    const r2 = Math.floor(Math.random() * 255);
    let rawBin = '';
    for (let i = 0; i < 16; i++) {
      rawBin += String.fromCharCode(parseInt(msStubHex.substring(i * 2, i * 2 + 2), 16));
    }
    // MD5 over raw 16 bytes
    const hex2 = md5HexBytes(hexToUint8Array(msStubHex));
    const d14 = parseInt(hex2.substring(28, 30), 16);
    const d15 = parseInt(hex2.substring(30, 32), 16);
    const payload: number[] = [1, 0, 1, 0x0e, 0x45, 0x3f, d14, d15, r2, 0];
    for (let i = 0; i < 9; i++) {
      payload[9] ^= payload[i];
    }
    const encrypted = rc4([r2], payload);
    const allBytes: number[] = [0x40 | (r1 & 0x1f), r2].concat(encrypted);
    let out = '';
    for (let i = 0; i < allBytes.length; i += 3) {
      const n = (allBytes[i] << 16) | (allBytes[i + 1] << 8) | allBytes[i + 2];
      for (let j = 0; j < 4; j++) {
        out += X_BOGUS_ALPHABET.charAt((n >> (18 - 6 * j)) & 0x3f);
      }
    }
    return out;
  }
}

function hexToUint8Array(hex: string): Uint8Array {
  const bytes = new Uint8Array(Math.floor(hex.length / 2));
  for (let i = 0; i < bytes.length; i++) {
    bytes[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
  }
  return bytes;
}

function md5HexBytes(bytes: Uint8Array): string {
  const len = bytes.length;
  const wordCount = (((len + 8) >> 6) + 1) * 16;
  const words = new Int32Array(wordCount);
  for (let i = 0; i < len; i++) {
    words[i >> 2] |= bytes[i] << ((i % 4) * 8);
  }
  words[len >> 2] |= 0x80 << ((len % 4) * 8);
  words[wordCount - 2] = (len * 8) | 0;
  words[wordCount - 1] = Math.floor(len / 0x20000000);

  let a = 0x67452301;
  let b = 0xefcdab89 | 0;
  let c = 0x98badcfe | 0;
  let d = 0x10325476;
  const s: number[] = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
  ];
  const k: number[] = [
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391
  ];
  for (let i = 0; i < wordCount; i += 16) {
    let aa = a;
    let bb = b;
    let cc = c;
    let dd = d;
    for (let j = 0; j < 64; j++) {
      let f = 0;
      let g = 0;
      if (j < 16) {
        f = (bb & cc) | (~bb & dd);
        g = j;
      } else if (j < 32) {
        f = (dd & bb) | (~dd & cc);
        g = (5 * j + 1) % 16;
      } else if (j < 48) {
        f = bb ^ cc ^ dd;
        g = (3 * j + 5) % 16;
      } else {
        f = cc ^ (bb | ~dd);
        g = (7 * j) % 16;
      }
      const temp = dd;
      dd = cc;
      cc = bb;
      const sum = (aa + f + (k[j] | 0) + words[i + g]) | 0;
      const rot = (sum << s[j]) | (sum >>> (32 - s[j]));
      bb = (bb + rot) | 0;
      aa = temp;
    }
    a = (a + aa) | 0;
    b = (b + bb) | 0;
    c = (c + cc) | 0;
    d = (d + dd) | 0;
  }
  const hexChars = '0123456789abcdef';
  const toHex = (w: number): string => {
    let r = '';
    for (let i = 0; i < 4; i++) {
      const bVal = (w >>> (i * 8)) & 0xff;
      r += hexChars.charAt((bVal >>> 4) & 0x0f) + hexChars.charAt(bVal & 0x0f);
    }
    return r;
  };
  return toHex(a) + toHex(b) + toHex(c) + toHex(d);
}
