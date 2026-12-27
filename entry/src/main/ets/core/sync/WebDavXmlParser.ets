import { bytesToUtf8, md5Hex } from '../../common/CryptoUtils';
import { WebDavProfile } from '../../model/LiveModels';

export { WebDavProfile };

export interface WebDavEntry {
  path: string[];
  name: string;
  isDir: boolean;
  modifiedMs: number;
  size: number;
}

export interface ParsedHttpUrl {
  scheme: 'http' | 'https';
  host: string;
  port: number;
  hostHeader: string;
  path: string;
  query: string;
  origin: string;
}

export interface RawHttpResponse {
  statusCode: number;
  headers: Record<string, string>;
  body: Uint8Array;
}

export function isValidWebDavUrl(url: string): boolean {
  const trimmed = url.trim();
  if (!trimmed || /[\x00-\x1f\x7f\\]/.test(trimmed)) {
    return false;
  }
  return parseHttpUrl(trimmed) !== null;
}

export function parseHttpUrl(rawUrl: string): ParsedHttpUrl | null {
  const trimmed = rawUrl.trim();
  const m = trimmed.match(/^(https?):\/\/([^\/?#]+)(\/[^?#]*)?(\?[^#]*)?/i);
  if (!m) {
    return null;
  }
  const scheme = m[1].toLowerCase() === 'https' ? 'https' : 'http';
  const authority = m[2];
  if (!authority || authority.indexOf('@') >= 0) {
    return null;
  }
  let host = authority;
  let port = scheme === 'https' ? 443 : 80;
  if (authority.startsWith('[')) {
    const closeIdx = authority.indexOf(']');
    if (closeIdx < 0) {
      return null;
    }
    host = authority.substring(1, closeIdx);
    const rest = authority.substring(closeIdx + 1);
    if (rest.startsWith(':')) {
      const p = parseInt(rest.substring(1), 10);
      if (isNaN(p) || p <= 0 || p > 65535) {
        return null;
      }
      port = p;
    }
  } else {
    const colonIdx = authority.lastIndexOf(':');
    if (colonIdx > 0) {
      const p = parseInt(authority.substring(colonIdx + 1), 10);
      if (isNaN(p) || p <= 0 || p > 65535) {
        return null;
      }
      host = authority.substring(0, colonIdx);
      port = p;
    }
  }
  if (!host) {
    return null;
  }
  const path = m[3] && m[3].length > 0 ? m[3] : '/';
  const query = m[4] ?? '';
  const defaultPort = scheme === 'https' ? 443 : 80;
  const hostHeader = port === defaultPort ? host : `${host}:${port}`;
  const origin = `${scheme}://${hostHeader}`;
  return {
    scheme,
    host,
    port,
    hostHeader,
    path,
    query,
    origin
  };
}

export function decodeSegmentSafe(seg: string): string {
  try {
    return decodeURIComponent(seg);
  } catch (_e) {
    return seg;
  }
}

export function decodePathSegments(rawPath: string): string[] {
  const noQuery = rawPath.split('?')[0].split('#')[0];
  const parts = noQuery.split('/');
  const out: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i];
    if (!p || p === '.') {
      continue;
    }
    if (p === '..') {
      if (out.length > 0) {
        out.pop();
      }
      continue;
    }
    out.push(decodeSegmentSafe(p));
  }
  return out;
}

export function getBasePathSegments(baseUrl: string): string[] {
  const parsed = parseHttpUrl(baseUrl);
  if (!parsed) {
    return [];
  }
  return decodePathSegments(parsed.path);
}

export function buildWebDavUrl(baseUrl: string, pathSegments: string[], isDir: boolean): string {
  const parsed = parseHttpUrl(baseUrl);
  if (!parsed) {
    return baseUrl.trim();
  }
  const baseSegs = decodePathSegments(parsed.path);
  const combined: string[] = [];
  for (let i = 0; i < baseSegs.length; i++) {
    combined.push(encodeURIComponent(baseSegs[i]));
  }
  for (let i = 0; i < pathSegments.length; i++) {
    if (pathSegments[i]) {
      combined.push(encodeURIComponent(pathSegments[i]));
    }
  }
  const joined = combined.length > 0 ? `/${combined.join('/')}` : '/';
  const suffix = (isDir || pathSegments.length === 0) && !joined.endsWith('/') ? '/' : '';
  return `${parsed.origin}${joined}${suffix}`;
}

export function resolveRedirectUrl(currentUrl: string, location: string): string {
  const loc = location.trim();
  if (!loc) {
    return currentUrl;
  }
  if (/^https?:\/\//i.test(loc)) {
    return loc;
  }
  const parsed = parseHttpUrl(currentUrl);
  if (!parsed) {
    return loc;
  }
  if (loc.startsWith('/')) {
    return `${parsed.origin}${loc}`;
  }
  const lastSlash = parsed.path.lastIndexOf('/');
  const prefix = lastSlash >= 0 ? parsed.path.substring(0, lastSlash + 1) : '/';
  return `${parsed.origin}${prefix}${loc}`;
}

function unescapeXmlText(text: string): string {
  return text.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);/g, (_m: string, code: string) => {
    if (code === 'amp') {
      return '&';
    }
    if (code === 'lt') {
      return '<';
    }
    if (code === 'gt') {
      return '>';
    }
    if (code === 'quot') {
      return '"';
    }
    if (code === 'apos') {
      return '\'';
    }
    if (code.startsWith('#x') || code.startsWith('#X')) {
      const n = parseInt(code.substring(2), 16);
      return isNaN(n) ? '' : String.fromCharCode(n);
    }
    if (code.startsWith('#')) {
      const n = parseInt(code.substring(1), 10);
      return isNaN(n) ? '' : String.fromCharCode(n);
    }
    return '';
  });
}

function extractXmlTagInner(xml: string, localName: string): string | null {
  const re = new RegExp(
    `<(?:[\\w.-]+:)?${localName}(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[\\w.-]+:)?${localName}\\s*>`,
    'i'
  );
  const m = xml.match(re);
  if (!m) {
    return null;
  }
  return unescapeXmlText(m[1].trim());
}

function extractAllXmlResponses(xml: string): string[] {
  const re = /<(?:[\w.-]+:)?response(?:\s[^>]*)?>([\s\S]*?)<\/(?:[\w.-]+:)?response\s*>/gi;
  const out: string[] = [];
  let match: RegExpExecArray | null = re.exec(xml);
  while (match !== null) {
    out.push(match[1]);
    match = re.exec(xml);
  }
  return out;
}

function extractHrefPath(href: string): string {
  const trimmed = href.trim();
  if (/^https?:\/\//i.test(trimmed)) {
    const p = parseHttpUrl(trimmed);
    return p ? p.path : '/';
  }
  return trimmed.split('?')[0].split('#')[0];
}

function segmentsStartWith(list: string[], prefix: string[]): boolean {
  if (list.length < prefix.length) {
    return false;
  }
  for (let i = 0; i < prefix.length; i++) {
    if (list[i] !== prefix[i]) {
      return false;
    }
  }
  return true;
}

function segmentsEqual(a: string[], b: string[]): boolean {
  return a.length === b.length && segmentsStartWith(a, b);
}

export function parseHttpDateMs(raw: string): number {
  const trimmed = raw.trim();
  if (!trimmed) {
    return 0;
  }
  const ms = Date.parse(trimmed);
  return isNaN(ms) ? 0 : ms;
}

/**
 * Parses WebDAV `207 Multi-Status` XML (namespace-agnostic) matching PureLive's `parseMultistatus`.
 */
export function parseMultistatusXml(
  xml: string,
  baseUrl: string,
  currentDir: string[]
): WebDavEntry[] {
  const baseSegments = getBasePathSegments(baseUrl);
  const responses = extractAllXmlResponses(xml);
  const entries: WebDavEntry[] = [];
  const seenKeys = new Set<string>();

  for (let i = 0; i < responses.length; i++) {
    const body = responses[i];
    const href = extractXmlTagInner(body, 'href');
    if (!href) {
      continue;
    }
    const rawPath = extractHrefPath(href);
    const segments = decodePathSegments(rawPath);
    if (!segmentsStartWith(segments, baseSegments)) {
      continue;
    }
    const relPath = segments.slice(baseSegments.length);
    if (relPath.length === 0 || segmentsEqual(relPath, currentDir)) {
      continue;
    }
    // Keep only direct children of currentDir (in case a server ignores Depth: 1)
    if (relPath.length !== currentDir.length + 1 || !segmentsStartWith(relPath, currentDir)) {
      continue;
    }

    const resType = extractXmlTagInner(body, 'resourcetype') ?? '';
    const isDir = /<(?:[\w.-]+:)?collection\b/i.test(resType) || rawPath.endsWith('/');
    const lastModRaw = extractXmlTagInner(body, 'getlastmodified') ?? '';
    const modifiedMs = parseHttpDateMs(lastModRaw);
    const lenRaw = extractXmlTagInner(body, 'getcontentlength') ?? '';
    const parsedSize = parseInt(lenRaw, 10);
    const size = !isDir && !isNaN(parsedSize) && parsedSize >= 0 ? parsedSize : 0;
    const name = relPath[relPath.length - 1];
    const dedupKey = `${isDir ? 'd' : 'f'}:${relPath.join('/')}`;
    if (seenKeys.has(dedupKey)) {
      continue;
    }
    seenKeys.add(dedupKey);
    entries.push({
      path: relPath,
      name,
      isDir,
      modifiedMs,
      size
    });
  }

  entries.sort((a: WebDavEntry, b: WebDavEntry) => {
    if (a.isDir !== b.isDir) {
      return a.isDir ? -1 : 1;
    }
    if (a.isDir) {
      return a.name.toLowerCase().localeCompare(b.name.toLowerCase());
    }
    if (a.modifiedMs !== b.modifiedMs) {
      return b.modifiedMs - a.modifiedMs;
    }
    return b.name.toLowerCase().localeCompare(a.name.toLowerCase());
  });
  return entries;
}

export function concatUint8Arrays(chunks: Uint8Array[]): Uint8Array {
  let total = 0;
  for (let i = 0; i < chunks.length; i++) {
    total += chunks[i].length;
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (let i = 0; i < chunks.length; i++) {
    out.set(chunks[i], offset);
    offset += chunks[i].length;
  }
  return out;
}

export function findHeaderEndIndex(buf: Uint8Array): number {
  for (let i = 0; i + 3 < buf.length; i++) {
    if (buf[i] === 13 && buf[i + 1] === 10 && buf[i + 2] === 13 && buf[i + 3] === 10) {
      return i;
    }
  }
  return -1;
}

export function decodeChunkedBody(body: Uint8Array): Uint8Array {
  const outChunks: Uint8Array[] = [];
  let pos = 0;
  while (pos < body.length) {
    let lineEnd = -1;
    for (let i = pos; i + 1 < body.length; i++) {
      if (body[i] === 13 && body[i + 1] === 10) {
        lineEnd = i;
        break;
      }
    }
    if (lineEnd < 0) {
      break;
    }
    const sizeLine = bytesToUtf8(body.subarray(pos, lineEnd)).split(';')[0].trim();
    const chunkSize = parseInt(sizeLine, 16);
    if (isNaN(chunkSize) || chunkSize < 0) {
      break;
    }
    pos = lineEnd + 2;
    if (chunkSize === 0) {
      break;
    }
    const end = Math.min(body.length, pos + chunkSize);
    outChunks.push(body.subarray(pos, end));
    pos = end + 2; // skip trailing CRLF
  }
  return concatUint8Arrays(outChunks);
}

export function isChunkedBodyComplete(body: Uint8Array): boolean {
  let pos = 0;
  while (pos < body.length) {
    let lineEnd = -1;
    for (let i = pos; i + 1 < body.length; i++) {
      if (body[i] === 13 && body[i + 1] === 10) {
        lineEnd = i;
        break;
      }
    }
    if (lineEnd < 0) {
      return false;
    }
    const sizeLine = bytesToUtf8(body.subarray(pos, lineEnd)).split(';')[0].trim();
    const chunkSize = parseInt(sizeLine, 16);
    if (isNaN(chunkSize) || chunkSize < 0) {
      return true;
    }
    pos = lineEnd + 2;
    if (chunkSize === 0) {
      return pos + 2 <= body.length || pos <= body.length;
    }
    if (pos + chunkSize + 2 > body.length) {
      return false;
    }
    pos += chunkSize + 2;
  }
  return false;
}

export function parseRawHttpResponse(raw: Uint8Array): RawHttpResponse {
  const headerEnd = findHeaderEndIndex(raw);
  if (headerEnd < 0) {
    throw new Error('服务器返回的 HTTP 响应不完整');
  }
  const headerText = bytesToUtf8(raw.subarray(0, headerEnd));
  const lines = headerText.split('\r\n');
  const statusLine = lines[0] ?? '';
  const sm = statusLine.match(/^HTTP\/\d+(?:\.\d+)?\s+(\d{3})/i);
  const statusCode = sm ? parseInt(sm[1], 10) : 0;
  const headers: Record<string, string> = {};
  for (let i = 1; i < lines.length; i++) {
    const idx = lines[i].indexOf(':');
    if (idx > 0) {
      const k = lines[i].substring(0, idx).trim().toLowerCase();
      const v = lines[i].substring(idx + 1).trim();
      headers[k] = headers[k] ? `${headers[k]}, ${v}` : v;
    }
  }
  let body = raw.subarray(headerEnd + 4);
  const te = (headers['transfer-encoding'] ?? '').toLowerCase();
  if (te.indexOf('chunked') >= 0) {
    body = decodeChunkedBody(body);
  } else if (headers['content-length']) {
    const cl = parseInt(headers['content-length'], 10);
    if (!isNaN(cl) && cl >= 0 && body.length > cl) {
      body = body.subarray(0, cl);
    }
  }
  return {
    statusCode,
    headers,
    body
  };
}

export function buildDigestAuthHeader(
  wwwAuth: string,
  username: string,
  password: string,
  method: string,
  uri: string
): string | null {
  if (!/^digest\s+/i.test(wwwAuth.trim())) {
    return null;
  }
  const params: Record<string, string> = {};
  const re = /(\w+)=(?:"([^"]*)"|([^,\s]+))/g;
  let m: RegExpExecArray | null = re.exec(wwwAuth);
  while (m !== null) {
    params[m[1].toLowerCase()] = m[2] !== undefined ? m[2] : (m[3] ?? '');
    m = re.exec(wwwAuth);
  }
  const realm = params['realm'];
  const nonce = params['nonce'];
  if (!realm || !nonce) {
    return null;
  }
  const qopRaw = params['qop'] ?? '';
  const hasAuthQop = qopRaw.split(',').some((x: string) => x.trim().toLowerCase() === 'auth');
  const ha1 = md5Hex(`${username}:${realm}:${password}`);
  const ha2 = md5Hex(`${method}:${uri}`);
  const nc = '00000001';
  const cnonce = md5Hex(`${Date.now()}_${Math.random()}`).substring(0, 16);
  const response = hasAuthQop
    ? md5Hex(`${ha1}:${nonce}:${nc}:${cnonce}:auth:${ha2}`)
    : md5Hex(`${ha1}:${nonce}:${ha2}`);

  const parts: string[] = [
    `username="${username}"`,
    `realm="${realm}"`,
    `nonce="${nonce}"`,
    `uri="${uri}"`,
    `response="${response}"`
  ];
  if (params['opaque']) {
    parts.push(`opaque="${params['opaque']}"`);
  }
  if (hasAuthQop) {
    parts.push('qop=auth');
    parts.push(`nc=${nc}`);
    parts.push(`cnonce="${cnonce}"`);
  }
  return `Digest ${parts.join(', ')}`;
}

export function formatWebDavTime(ms: number): string {
  if (!ms || ms <= 0) {
    return '';
  }
  const d = new Date(ms);
  const pad = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export function buildPureLiveBackupFileName(
  now: Date,
  scope: 'full' | 'follows' = 'full',
  gzipped: boolean = true
): string {
  const pad = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
  const stamp =
    `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}` +
    `T${pad(now.getHours())}_${pad(now.getMinutes())}_${pad(now.getSeconds())}`;
  const prefix = scope === 'follows' ? 'purelive_favorites' : 'purelive';
  return `${prefix}_${stamp}${gzipped ? '.json.gz' : '.json'}`;
}

export function isBackupFileName(name: string): boolean {
  const lower = name.trim().toLowerCase();
  return lower.endsWith('.json.gz') || lower.endsWith('.txt') || lower.endsWith('.json');
}
