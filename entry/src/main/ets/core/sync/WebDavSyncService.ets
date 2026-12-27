import { connection, http, socket } from '@kit.NetworkKit';
import { zlib } from '@kit.BasicServicesKit';
import { base64EncodeBytes, bytesToUtf8, utf8ToBytes } from '../../common/CryptoUtils';
import {
  buildDigestAuthHeader,
  buildPureLiveBackupFileName,
  buildWebDavUrl,
  concatUint8Arrays,
  findHeaderEndIndex,
  isChunkedBodyComplete,
  isValidWebDavUrl,
  parseHttpUrl,
  parseMultistatusXml,
  parseRawHttpResponse,
  RawHttpResponse,
  resolveRedirectUrl,
  WebDavEntry,
  WebDavProfile
} from './WebDavXmlParser';

export {
  buildPureLiveBackupFileName,
  buildWebDavUrl,
  formatWebDavTime,
  isBackupFileName,
  isValidWebDavUrl,
  parseMultistatusXml,
  WebDavEntry,
  WebDavProfile
} from './WebDavXmlParser';

export interface WebDavConfig {
  serverUrl: string;
  username: string;
  password: string;
  remotePath: string;
}

const PROPFIND_BODY: string =
  '<?xml version="1.0" encoding="utf-8"?>' +
  '<d:propfind xmlns:d="DAV:"><d:prop>' +
  '<d:resourcetype/><d:getlastmodified/><d:getcontentlength/>' +
  '</d:prop></d:propfind>';

/**
 * Full-featured ArkTS WebDAV client compatible with PureLive (Nutstore, Nextcloud, Alist, Cloudflare WebDAV).
 * - Uses raw HTTP/1.1 over HarmonyOS TLSSocket/TCPSocket for PROPFIND & MKCOL (since @ohos.net.http lacks WebDAV verbs)
 * - Supports HTTP Basic & Digest authentication + redirects + chunked transfer decoding
 * - Uses @ohos.net.http binary ArrayBuffer for GET/PUT/DELETE + @ohos.zlib gzip compress/decompress for `.json.gz`
 */
export class WebDavSyncService {
  private static buildBasicAuth(username: string, password: string): string {
    if (!username && !password) {
      return '';
    }
    return `Basic ${base64EncodeBytes(utf8ToBytes(`${username}:${password}`))}`;
  }

  static isGzipBytes(data: Uint8Array): boolean {
    return data.length >= 2 && data[0] === 0x1f && data[1] === 0x8b;
  }

  static async gunzipBytes(input: Uint8Array): Promise<Uint8Array> {
    if (!WebDavSyncService.isGzipBytes(input)) {
      return input;
    }
    const zip = zlib.createZipSync();
    let capacity = Math.min(16 * 1024 * 1024, Math.max(128 * 1024, input.length * 16));
    for (let attempt = 0; attempt < 4; attempt++) {
      const inBuf = input.slice().buffer;
      const outBuf = new ArrayBuffer(capacity);
      const strm: zlib.ZStream = {
        nextIn: inBuf,
        availableIn: input.length,
        nextOut: outBuf,
        availableOut: capacity
      };
      await zip.inflateInit2(strm, 31);
      try {
        const status = await zip.inflate(strm, zlib.CompressFlushMode.FINISH);
        const written = strm.totalOut ?? (capacity - (strm.availableOut ?? capacity));
        if (status === zlib.ReturnStatus.STREAM_END && written > 0 && written <= capacity) {
          return new Uint8Array(outBuf, 0, written).slice();
        }
        if ((strm.availableOut ?? 0) === 0 && capacity < 16 * 1024 * 1024) {
          capacity = Math.min(16 * 1024 * 1024, capacity * 2);
          continue;
        }
        if (written > 0 && written <= capacity) {
          return new Uint8Array(outBuf, 0, written).slice();
        }
      } finally {
        try {
          await zip.inflateEnd(strm);
        } catch (_e) {
          // ignore cleanup failure
        }
      }
      break;
    }
    throw new Error('解压 .json.gz 备份文件失败');
  }

  static async gzipBytes(input: Uint8Array): Promise<Uint8Array | null> {
    try {
      const zip = zlib.createZipSync();
      const inBuf = input.slice().buffer;
      const outCap = Math.max(4096, input.length + 1024);
      const outBuf = new ArrayBuffer(outCap);
      const strm: zlib.ZStream = {
        nextIn: inBuf,
        availableIn: input.length,
        nextOut: outBuf,
        availableOut: outCap
      };
      await zip.deflateInit2(
        strm,
        zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
        zlib.CompressMethod.DEFLATED,
        31,
        zlib.MemLevel.MEM_LEVEL_DEFAULT,
        zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY
      );
      try {
        const status = await zip.deflate(strm, zlib.CompressFlushMode.FINISH);
        const written = strm.totalOut ?? (outCap - (strm.availableOut ?? outCap));
        if ((status === zlib.ReturnStatus.STREAM_END || status === zlib.ReturnStatus.OK) && written > 0) {
          return new Uint8Array(outBuf, 0, written).slice();
        }
      } finally {
        try {
          await zip.deflateEnd(strm);
        } catch (_e) {
          // ignore
        }
      }
    } catch (_e) {
      // fall back to uncompressed json
    }
    return null;
  }

  private static async rawSocketExchange(
    method: string,
    url: string,
    extraHeaders: Record<string, string>,
    bodyBytes: Uint8Array | null,
    timeoutMs: number = 15000
  ): Promise<RawHttpResponse> {
    const parsed = parseHttpUrl(url);
    if (!parsed) {
      throw new Error('WebDAV 服务器地址格式无效');
    }

    const bodyLen = bodyBytes ? bodyBytes.length : 0;
    const reqPath = `${parsed.path}${parsed.query}`;
    const headerLines: string[] = [
      `${method} ${reqPath} HTTP/1.1`,
      `Host: ${parsed.hostHeader}`,
      'User-Agent: PureLive/6.0 (HarmonyOS)',
      'Accept: */*',
      'Accept-Encoding: identity',
      'Connection: close'
    ];
    const keys = Object.keys(extraHeaders);
    for (let i = 0; i < keys.length; i++) {
      if (extraHeaders[keys[i]]) {
        headerLines.push(`${keys[i]}: ${extraHeaders[keys[i]]}`);
      }
    }
    if (bodyLen > 0) {
      headerLines.push(`Content-Length: ${bodyLen}`);
    }
    headerLines.push('', '');
    const headBytes = utf8ToBytes(headerLines.join('\r\n'));
    const fullRequest = bodyBytes && bodyBytes.length > 0
      ? concatUint8Arrays([headBytes, bodyBytes])
      : headBytes;

    const tryHostAddress = async (addr: string, family: number): Promise<RawHttpResponse> => {
      if (parsed.scheme === 'https') {
        return await WebDavSyncService.exchangeViaTls(addr, parsed.port, family, fullRequest, timeoutMs);
      }
      return await WebDavSyncService.exchangeViaTcp(addr, parsed.port, family, fullRequest, timeoutMs);
    };

    try {
      // Prefer hostname directly so TLS SNI matches virtual hosts / Cloudflare Workers
      return await tryHostAddress(parsed.host, 1);
    } catch (firstErr) {
      // Fallback: resolve DNS explicitly if system socket requires numeric IP
      try {
        const addrs = await connection.getAddressesByName(parsed.host);
        if (addrs && addrs.length > 0) {
          const picked = addrs[0];
          return await tryHostAddress(picked.address, picked.family ?? 1);
        }
      } catch (_dnsErr) {
        // throw original error below
      }
      throw firstErr instanceof Error ? firstErr : new Error(String(firstErr));
    }
  }

  private static exchangeViaTls(
    address: string,
    port: number,
    family: number,
    payload: Uint8Array,
    timeoutMs: number
  ): Promise<RawHttpResponse> {
    return new Promise<RawHttpResponse>((resolve, reject) => {
      const tls = socket.constructTLSSocketInstance();
      const chunks: Uint8Array[] = [];
      let settled = false;
      let headerEnd = -1;
      let expectedLength = -1;
      let isChunked = false;

      const finish = (err?: Error): void => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        try {
          tls.off('message');
          tls.off('close');
          tls.off('error');
          void tls.close();
        } catch (_e) {
          // ignore
        }
        if (err) {
          reject(err);
          return;
        }
        try {
          resolve(parseRawHttpResponse(concatUint8Arrays(chunks)));
        } catch (parseErr) {
          reject(parseErr instanceof Error ? parseErr : new Error(String(parseErr)));
        }
      };

      const checkComplete = (): void => {
        const merged = concatUint8Arrays(chunks);
        if (headerEnd < 0) {
          headerEnd = findHeaderEndIndex(merged);
          if (headerEnd >= 0) {
            const headText = bytesToUtf8(merged.subarray(0, headerEnd)).toLowerCase();
            if (headText.indexOf('transfer-encoding: chunked') >= 0) {
              isChunked = true;
            } else {
              const clMatch = headText.match(/content-length:\s*(\d+)/);
              if (clMatch) {
                expectedLength = parseInt(clMatch[1], 10);
              }
            }
          }
        }
        if (headerEnd >= 0) {
          const bodyLen = merged.length - (headerEnd + 4);
          if (expectedLength >= 0 && bodyLen >= expectedLength) {
            finish();
          } else if (isChunked && isChunkedBodyComplete(merged.subarray(headerEnd + 4))) {
            finish();
          }
        }
      };

      const timer = setTimeout(() => {
        if (chunks.length > 0 && findHeaderEndIndex(concatUint8Arrays(chunks)) >= 0) {
          finish();
        } else {
          finish(new Error('WebDAV 连接超时'));
        }
      }, timeoutMs);

      const bindAddr: socket.NetAddress = { address: family === 2 ? '::' : '0.0.0.0', port: 0, family };
      tls.bind(bindAddr).then(() => {
        tls.on('message', (info: socket.SocketMessageInfo) => {
          if (info && info.message) {
            chunks.push(new Uint8Array(info.message).slice());
            checkComplete();
          }
        });
        tls.on('close', () => {
          if (chunks.length > 0) {
            finish();
          } else {
            finish(new Error('WebDAV 服务器主动关闭了连接'));
          }
        });
        tls.on('error', (err: Error) => {
          finish(new Error(`WebDAV TLS 通信失败: ${err.message || String(err)}`));
        });

        const connectOpts: socket.TLSConnectOptions = {
          address: { address, port, family },
          secureOptions: {
            protocols: [socket.Protocol.TLSv12, socket.Protocol.TLSv13]
          },
          ALPNProtocols: ['http/1.1']
        };
        return tls.connect(connectOpts);
      }).then(() => {
        return tls.send(payload.slice().buffer);
      }).catch((err: Error) => {
        finish(new Error(`WebDAV 连接失败: ${err.message || String(err)}`));
      });
    });
  }

  private static exchangeViaTcp(
    address: string,
    port: number,
    family: number,
    payload: Uint8Array,
    timeoutMs: number
  ): Promise<RawHttpResponse> {
    return new Promise<RawHttpResponse>((resolve, reject) => {
      const tcp = socket.constructTCPSocketInstance();
      const chunks: Uint8Array[] = [];
      let settled = false;
      let headerEnd = -1;
      let expectedLength = -1;
      let isChunked = false;

      const finish = (err?: Error): void => {
        if (settled) {
          return;
        }
        settled = true;
        clearTimeout(timer);
        try {
          tcp.off('message');
          tcp.off('close');
          tcp.off('error');
          void tcp.close();
        } catch (_e) {
          // ignore
        }
        if (err) {
          reject(err);
          return;
        }
        try {
          resolve(parseRawHttpResponse(concatUint8Arrays(chunks)));
        } catch (parseErr) {
          reject(parseErr instanceof Error ? parseErr : new Error(String(parseErr)));
        }
      };

      const checkComplete = (): void => {
        const merged = concatUint8Arrays(chunks);
        if (headerEnd < 0) {
          headerEnd = findHeaderEndIndex(merged);
          if (headerEnd >= 0) {
            const headText = bytesToUtf8(merged.subarray(0, headerEnd)).toLowerCase();
            if (headText.indexOf('transfer-encoding: chunked') >= 0) {
              isChunked = true;
            } else {
              const clMatch = headText.match(/content-length:\s*(\d+)/);
              if (clMatch) {
                expectedLength = parseInt(clMatch[1], 10);
              }
            }
          }
        }
        if (headerEnd >= 0) {
          const bodyLen = merged.length - (headerEnd + 4);
          if (expectedLength >= 0 && bodyLen >= expectedLength) {
            finish();
          } else if (isChunked && isChunkedBodyComplete(merged.subarray(headerEnd + 4))) {
            finish();
          }
        }
      };

      const timer = setTimeout(() => {
        if (chunks.length > 0 && findHeaderEndIndex(concatUint8Arrays(chunks)) >= 0) {
          finish();
        } else {
          finish(new Error('WebDAV 连接超时'));
        }
      }, timeoutMs);

      const bindAddr: socket.NetAddress = { address: family === 2 ? '::' : '0.0.0.0', port: 0, family };
      tcp.bind(bindAddr).then(() => {
        tcp.on('message', (info: socket.SocketMessageInfo) => {
          if (info && info.message) {
            chunks.push(new Uint8Array(info.message).slice());
            checkComplete();
          }
        });
        tcp.on('close', () => {
          if (chunks.length > 0) {
            finish();
          } else {
            finish(new Error('WebDAV 服务器主动关闭了连接'));
          }
        });
        tcp.on('error', (err: Error) => {
          finish(new Error(`WebDAV TCP 通信失败: ${err.message || String(err)}`));
        });

        const connectOpts: socket.TCPConnectOptions = {
          address: { address, port, family },
          timeout: timeoutMs
        };
        return tcp.connect(connectOpts);
      }).then(() => {
        const sendOpts: socket.TCPSendOptions = {
          data: payload.slice().buffer
        };
        return tcp.send(sendOpts);
      }).catch((err: Error) => {
        finish(new Error(`WebDAV 连接失败: ${err.message || String(err)}`));
      });
    });
  }

  private static async sendRawWebDav(
    profile: WebDavProfile,
    method: string,
    targetUrl: string,
    extraHeaders: Record<string, string>,
    bodyBytes: Uint8Array | null
  ): Promise<RawHttpResponse> {
    let url = targetUrl;
    let authHeader = WebDavSyncService.buildBasicAuth(profile.username, profile.password);

    for (let redirectCount = 0; redirectCount < 4; redirectCount++) {
      const headers: Record<string, string> = {};
      const keys = Object.keys(extraHeaders);
      for (let i = 0; i < keys.length; i++) {
        headers[keys[i]] = extraHeaders[keys[i]];
      }
      if (authHeader) {
        headers['Authorization'] = authHeader;
      }

      let resp = await WebDavSyncService.rawSocketExchange(method, url, headers, bodyBytes);

      if (resp.statusCode === 401 && resp.headers['www-authenticate']) {
        const parsed = parseHttpUrl(url);
        const uri = parsed ? `${parsed.path}${parsed.query}` : '/';
        const digest = buildDigestAuthHeader(
          resp.headers['www-authenticate'],
          profile.username,
          profile.password,
          method,
          uri
        );
        if (digest) {
          authHeader = digest;
          headers['Authorization'] = digest;
          resp = await WebDavSyncService.rawSocketExchange(method, url, headers, bodyBytes);
        }
      }

      if (
        (resp.statusCode === 301 || resp.statusCode === 302 || resp.statusCode === 307 || resp.statusCode === 308) &&
        resp.headers['location']
      ) {
        url = resolveRedirectUrl(url, resp.headers['location']);
        continue;
      }

      return resp;
    }
    throw new Error('WebDAV 重定向次数过多');
  }

  private static async sendHttpBinary(
    profile: WebDavProfile,
    method: http.RequestMethod,
    url: string,
    extraHeaders?: Record<string, string>,
    extraData?: string | ArrayBuffer
  ): Promise<RawHttpResponse> {
    const doReq = async (authHeader: string): Promise<RawHttpResponse> => {
      const req = http.createHttp();
      const headers: Record<string, string> = {
        'User-Agent': 'PureLive/6.0 (HarmonyOS)',
        'Accept': '*/*'
      };
      if (authHeader) {
        headers['Authorization'] = authHeader;
      }
      if (extraHeaders) {
        const keys = Object.keys(extraHeaders);
        for (let i = 0; i < keys.length; i++) {
          headers[keys[i]] = extraHeaders[keys[i]];
        }
      }
      try {
        const opts: http.HttpRequestOptions = {
          method,
          header: headers,
          extraData,
          expectDataType: http.HttpDataType.ARRAY_BUFFER,
          connectTimeout: 15000,
          readTimeout: 30000
        };
        const resp = await req.request(url, opts);
        const outHeaders: Record<string, string> = {};
        if (resp.header && typeof resp.header === 'object') {
          const hObj = resp.header as Record<string, Object>;
          const hk = Object.keys(hObj);
          for (let i = 0; i < hk.length; i++) {
            const val = hObj[hk[i]];
            if (val !== undefined && val !== null) {
              outHeaders[hk[i].toLowerCase()] = Array.isArray(val) ? val.join(', ') : String(val);
            }
          }
        }
        let body: Uint8Array;
        if (resp.result instanceof ArrayBuffer) {
          body = new Uint8Array(resp.result).slice();
        } else if (typeof resp.result === 'string') {
          body = utf8ToBytes(resp.result);
        } else {
          body = new Uint8Array(0);
        }
        return {
          statusCode: resp.responseCode,
          headers: outHeaders,
          body
        };
      } finally {
        req.destroy();
      }
    };

    const basic = WebDavSyncService.buildBasicAuth(profile.username, profile.password);
    let resp = await doReq(basic);
    if (resp.statusCode === 401 && resp.headers['www-authenticate']) {
      const parsed = parseHttpUrl(url);
      const uri = parsed ? `${parsed.path}${parsed.query}` : '/';
      const digest = buildDigestAuthHeader(
        resp.headers['www-authenticate'],
        profile.username,
        profile.password,
        method,
        uri
      );
      if (digest) {
        resp = await doReq(digest);
      }
    }
    return resp;
  }

  private static assertStatus(statusCode: number, actionLabel: string): void {
    if (statusCode === 401 || statusCode === 403) {
      throw new Error(`${actionLabel}认证失败 (HTTP ${statusCode})，请检查用户名与密码`);
    }
    if (statusCode === 404 || statusCode === 409) {
      throw new Error(`${actionLabel}失败：目录或文件不存在 (HTTP ${statusCode})`);
    }
    if (statusCode < 200 || statusCode >= 300) {
      throw new Error(`${actionLabel}失败 (HTTP ${statusCode})`);
    }
  }

  static async testProfile(profile: WebDavProfile): Promise<string> {
    if (!isValidWebDavUrl(profile.serverUrl)) {
      throw new Error('请输入有效的 http:// 或 https:// WebDAV 地址');
    }
    const url = buildWebDavUrl(profile.serverUrl, [], true);
    const resp = await WebDavSyncService.sendRawWebDav(
      profile,
      'PROPFIND',
      url,
      {
        'Depth': '0',
        'Content-Type': 'application/xml; charset=utf-8'
      },
      utf8ToBytes(PROPFIND_BODY)
    );
    WebDavSyncService.assertStatus(resp.statusCode, '连接 WebDAV ');
    return `连接成功 (HTTP ${resp.statusCode})`;
  }

  static async listDirectory(profile: WebDavProfile, dirSegments: string[]): Promise<WebDavEntry[]> {
    if (!isValidWebDavUrl(profile.serverUrl)) {
      throw new Error('WebDAV 服务器地址无效');
    }
    const url = buildWebDavUrl(profile.serverUrl, dirSegments, true);
    const resp = await WebDavSyncService.sendRawWebDav(
      profile,
      'PROPFIND',
      url,
      {
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8'
      },
      utf8ToBytes(PROPFIND_BODY)
    );
    WebDavSyncService.assertStatus(resp.statusCode, '读取目录');
    const rawBytes = WebDavSyncService.isGzipBytes(resp.body)
      ? await WebDavSyncService.gunzipBytes(resp.body)
      : resp.body;
    const xml = bytesToUtf8(rawBytes);
    return parseMultistatusXml(xml, profile.serverUrl, dirSegments);
  }

  static async createFolder(profile: WebDavProfile, dirSegments: string[]): Promise<void> {
    const url = buildWebDavUrl(profile.serverUrl, dirSegments, true);
    const resp = await WebDavSyncService.sendRawWebDav(profile, 'MKCOL', url, {}, null);
    if (resp.statusCode === 405) {
      return; // already exists
    }
    WebDavSyncService.assertStatus(resp.statusCode, '创建文件夹');
  }

  static async downloadFileText(profile: WebDavProfile, pathSegments: string[]): Promise<string> {
    const url = buildWebDavUrl(profile.serverUrl, pathSegments, false);
    const resp = await WebDavSyncService.sendHttpBinary(profile, http.RequestMethod.GET, url);
    WebDavSyncService.assertStatus(resp.statusCode, '下载备份');
    const plainBytes = WebDavSyncService.isGzipBytes(resp.body)
      ? await WebDavSyncService.gunzipBytes(resp.body)
      : resp.body;
    return bytesToUtf8(plainBytes);
  }

  static async uploadBackupFile(
    profile: WebDavProfile,
    dirSegments: string[],
    jsonText: string,
    scope: 'full' | 'follows' = 'full',
    preferGzip: boolean = true
  ): Promise<string> {
    const rawBytes = utf8ToBytes(jsonText);
    let payload: Uint8Array = rawBytes;
    let isGzipped = false;
    if (preferGzip) {
      const gz = await WebDavSyncService.gzipBytes(rawBytes);
      if (gz && gz.length > 0) {
        payload = gz;
        isGzipped = true;
      }
    }
    const fileName = buildPureLiveBackupFileName(new Date(), scope, isGzipped);
    const targetPath = dirSegments.concat([fileName]);
    const url = buildWebDavUrl(profile.serverUrl, targetPath, false);
    const resp = await WebDavSyncService.sendHttpBinary(
      profile,
      http.RequestMethod.PUT,
      url,
      {
        'Content-Type': isGzipped ? 'application/gzip' : 'application/json; charset=utf-8'
      },
      payload.slice().buffer
    );
    WebDavSyncService.assertStatus(resp.statusCode, '上传备份');
    return fileName;
  }

  static async deleteEntry(profile: WebDavProfile, pathSegments: string[], isDir: boolean): Promise<void> {
    const url = buildWebDavUrl(profile.serverUrl, pathSegments, isDir);
    const resp = await WebDavSyncService.sendHttpBinary(profile, http.RequestMethod.DELETE, url);
    WebDavSyncService.assertStatus(resp.statusCode, '删除');
  }

  // Legacy helpers kept for backward compatibility
  static async testConnection(cfg: WebDavConfig): Promise<string> {
    return WebDavSyncService.testProfile({
      id: 'default',
      name: '默认',
      serverUrl: cfg.serverUrl,
      username: cfg.username,
      password: cfg.password
    });
  }

  static async uploadBackup(cfg: WebDavConfig, backupJson: string): Promise<string> {
    const fileName = await WebDavSyncService.uploadBackupFile(
      {
        id: 'default',
        name: '默认',
        serverUrl: cfg.serverUrl,
        username: cfg.username,
        password: cfg.password
      },
      [],
      backupJson,
      'full',
      true
    );
    return `已上传 ${fileName}`;
  }

  static async downloadBackup(cfg: WebDavConfig): Promise<string> {
    const rel = (cfg.remotePath.trim() || 'purelive_harmony_backup.json').replace(/^\/+/, '');
    return WebDavSyncService.downloadFileText(
      {
        id: 'default',
        name: '默认',
        serverUrl: cfg.serverUrl,
        username: cfg.username,
        password: cfg.password
      },
      rel.split('/').filter((x: string) => x.length > 0)
    );
  }
}
