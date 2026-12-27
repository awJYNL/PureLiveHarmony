import { IptvChannel, IptvParseResult } from '../../model/LiveModels';

const M3U_SCHEMES: string[] = ['http://', 'https://', 'rtmp://', 'rtsp://', 'rtp://', 'udp://', 'mms://'];
const TXT_SCHEMES: string[] = ['http://', 'https://', 'rtmp://', 'rtsp://', 'rtp://', 'udp://', 'mms://', 'p2p://'];

function hasAllowedScheme(url: string, schemes: string[]): boolean {
  const lower = url.trim().toLowerCase();
  for (let i = 0; i < schemes.length; i++) {
    if (lower.startsWith(schemes[i])) {
      return true;
    }
  }
  return false;
}

function normalizeHeaderKey(key: string): string {
  const k = key.trim().replace(/^!/, '').toLowerCase();
  if (k === 'http-user-agent' || k === 'user-agent') {
    return 'User-Agent';
  }
  if (k === 'http-referrer' || k === 'http-referer' || k === 'referrer' || k === 'referer') {
    return 'Referer';
  }
  if (k === 'cookies' || k === 'cookie') {
    return 'Cookie';
  }
  if (k === 'origin') {
    return 'Origin';
  }
  if (k === 'authorization') {
    return 'Authorization';
  }
  return '';
}

function mergeHeaders(target: Record<string, string>, extra: Record<string, string>): void {
  const keys = Object.keys(extra);
  for (let i = 0; i < keys.length; i++) {
    target[keys[i]] = extra[keys[i]];
  }
}

interface ParsedMetaLine {
  attrs: Record<string, string>;
  displayName: string;
}

function parseExtMetaLine(raw: string): ParsedMetaLine {
  const attrs: Record<string, string> = {};
  let displayName = '';
  let inQuote = '';
  let commaIndex = -1;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw.charAt(i);
    if (inQuote) {
      if (ch === inQuote) {
        inQuote = '';
      }
    } else if (ch === '"' || ch === "'") {
      inQuote = ch;
    } else if (ch === ',') {
      commaIndex = i;
      break;
    }
  }

  const head = commaIndex >= 0 ? raw.substring(0, commaIndex) : raw;
  displayName = commaIndex >= 0 ? raw.substring(commaIndex + 1).trim() : '';

  // Parse key="val" or key=val pairs
  let pos = 0;
  while (pos < head.length) {
    while (pos < head.length && (head.charAt(pos) === ' ' || head.charAt(pos) === '\t')) {
      pos++;
    }
    if (pos >= head.length) {
      break;
    }
    const startKey = pos;
    while (pos < head.length && head.charAt(pos) !== '=' && head.charAt(pos) !== ' ' && head.charAt(pos) !== '\t') {
      pos++;
    }
    if (pos >= head.length || head.charAt(pos) !== '=') {
      // bare token (e.g. #EXTINF:-1), skip
      continue;
    }
    const key = head.substring(startKey, pos).trim().toLowerCase();
    pos++; // skip '='
    let val = '';
    if (pos < head.length && (head.charAt(pos) === '"' || head.charAt(pos) === "'")) {
      const q = head.charAt(pos);
      pos++;
      const startVal = pos;
      while (pos < head.length && head.charAt(pos) !== q) {
        pos++;
      }
      val = head.substring(startVal, pos);
      if (pos < head.length) {
        pos++;
      }
    } else {
      const startVal = pos;
      while (pos < head.length && head.charAt(pos) !== ' ' && head.charAt(pos) !== '\t') {
        pos++;
      }
      val = head.substring(startVal, pos);
    }
    if (key) {
      attrs[key] = val;
    }
  }

  return { attrs, displayName };
}

function extractHeadersFromAttrs(attrs: Record<string, string>): Record<string, string> {
  const out: Record<string, string> = {};
  const keys = Object.keys(attrs);
  for (let i = 0; i < keys.length; i++) {
    const canon = normalizeHeaderKey(keys[i]);
    if (canon && attrs[keys[i]]) {
      out[canon] = attrs[keys[i]];
    }
  }
  return out;
}

interface UrlWithHeaders {
  url: string;
  headers: Record<string, string>;
}

function splitUrlHeaders(rawUrl: string): UrlWithHeaders {
  const pipeIdx = rawUrl.indexOf('|');
  if (pipeIdx < 0) {
    return { url: rawUrl.trim(), headers: {} };
  }
  const url = rawUrl.substring(0, pipeIdx).trim();
  const suffix = rawUrl.substring(pipeIdx + 1).trim();
  const headers: Record<string, string> = {};
  const parts = suffix.split('&');
  for (let i = 0; i < parts.length; i++) {
    const eq = parts[i].indexOf('=');
    if (eq > 0) {
      const k = decodeURIComponent(parts[i].substring(0, eq).replace(/\+/g, ' '));
      const v = decodeURIComponent(parts[i].substring(eq + 1).replace(/\+/g, ' '));
      const canon = normalizeHeaderKey(k);
      if (canon && v) {
        headers[canon] = v;
      }
    }
  }
  return { url, headers };
}

/**
 * IPTV M3U / M3U8 & TXT playlist parser faithfully ported from PureLive packages/live_iptv.
 */
export class IptvParser {
  static detectFormat(content: string, pathHint: string = ''): 'm3u' | 'txt' | 'unknown' {
    const trimmed = content.trim();
    if (trimmed.startsWith('#EXTM3U')) {
      return 'm3u';
    }
    if (trimmed.includes(',#genre#') || pathHint.toLowerCase().endsWith('.txt')) {
      return 'txt';
    }
    const lowerPath = pathHint.toLowerCase();
    if (lowerPath.endsWith('.m3u') || lowerPath.endsWith('.m3u8')) {
      return 'm3u';
    }
    if (trimmed.includes('#EXTINF:')) {
      return 'm3u';
    }
    return 'txt';
  }

  static parse(content: string, pathHint: string = ''): IptvParseResult {
    const format = IptvParser.detectFormat(content, pathHint);
    if (format === 'm3u') {
      return IptvParser.parseM3u(content);
    }
    return IptvParser.parseTxt(content);
  }

  static parseM3u(content: string): IptvParseResult {
    const lines = content.split(/\r\n?|\n/);
    const epgUrls: string[] = [];
    const globalHeaders: Record<string, string> = {};
    let directiveGroup = '';

    let hasPending = false;
    let pendingAttrs: Record<string, string> = {};
    let pendingName = '';
    let pendingHeaders: Record<string, string> = {};

    const channelOrder: string[] = [];
    const channelMap = new Map<string, IptvChannel>();
    let seq = 0;

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i].trim();
      if (!line) {
        continue;
      }
      if (line.startsWith('#EXTM3U')) {
        const meta = parseExtMetaLine(line.substring(7));
        mergeHeaders(globalHeaders, extractHeadersFromAttrs(meta.attrs));
        const epg = meta.attrs['x-tvg-url'] || meta.attrs['url-tvg'] || '';
        if (epg) {
          const urls = epg.split(',');
          for (let j = 0; j < urls.length; j++) {
            const u = urls[j].trim();
            if (u) {
              epgUrls.push(u);
            }
          }
        }
        continue;
      }

      if (line.startsWith('#EXTINF:')) {
        const meta = parseExtMetaLine(line.substring(8));
        hasPending = true;
        pendingAttrs = meta.attrs;
        pendingName = meta.displayName || meta.attrs['tvg-name'] || '';
        if (meta.attrs['group-title'] !== undefined) {
          directiveGroup = '';
        }
        continue;
      }

      if (line.startsWith('#EXTGRP:')) {
        directiveGroup = line.substring(8).trim();
        continue;
      }

      if (line.startsWith('#EXTVLCOPT:')) {
        const kv = line.substring(11);
        const eq = kv.indexOf('=');
        if (eq > 0) {
          const canon = normalizeHeaderKey(kv.substring(0, eq));
          const val = kv.substring(eq + 1).trim();
          if (canon && val) {
            pendingHeaders[canon] = val;
          }
        }
        continue;
      }

      if (line.startsWith('#EXTHTTP:')) {
        const raw = line.substring(9).trim();
        try {
          const obj = JSON.parse(raw) as Record<string, Object>;
          const keys = Object.keys(obj);
          for (let k = 0; k < keys.length; k++) {
            const canon = normalizeHeaderKey(keys[k]);
            if (canon && obj[keys[k]]) {
              pendingHeaders[canon] = String(obj[keys[k]]);
            }
          }
        } catch (_e) {
          // ignore invalid json
        }
        continue;
      }

      if (line.startsWith('#KODIPROP:')) {
        const kv = line.substring(10);
        const eq = kv.indexOf('=');
        if (eq > 0) {
          const propKey = kv.substring(0, eq).trim().toLowerCase();
          const propVal = kv.substring(eq + 1).trim();
          if (propKey.endsWith('.stream_headers') || propKey.endsWith('.manifest_headers')) {
            const parsed = splitUrlHeaders(`x|${propVal}`);
            mergeHeaders(pendingHeaders, parsed.headers);
          } else {
            const canon = normalizeHeaderKey(propKey);
            if (canon && propVal) {
              pendingHeaders[canon] = propVal;
            }
          }
        }
        continue;
      }

      if (line.startsWith('#')) {
        continue;
      }

      // Stream URL line
      if (!hasPending) {
        continue;
      }
      const split = splitUrlHeaders(line);
      const url = split.url;
      const name = pendingName.trim();

      const mergedHeaders: Record<string, string> = {};
      mergeHeaders(mergedHeaders, globalHeaders);
      mergeHeaders(mergedHeaders, extractHeadersFromAttrs(pendingAttrs));
      mergeHeaders(mergedHeaders, pendingHeaders);
      mergeHeaders(mergedHeaders, split.headers);

      const group = (pendingAttrs['group-title'] || directiveGroup || '未分组').trim() || '未分组';
      const logo = (pendingAttrs['tvg-logo'] || '').trim();
      const tvgId = (pendingAttrs['tvg-id'] || '').trim();
      const tvgName = (pendingAttrs['tvg-name'] || '').trim();
      const catchup = (pendingAttrs['catchup'] || pendingAttrs['catchup-type'] || '').trim();

      hasPending = false;
      pendingAttrs = {};
      pendingName = '';
      pendingHeaders = {};

      if (!name || !hasAllowedScheme(url, M3U_SCHEMES)) {
        continue;
      }

      // Merge multi-source channels with same group + name
      const key = `${group}::${name}`;
      const existing = channelMap.get(key);
      if (existing) {
        if (!existing.urls.includes(url)) {
          existing.urls.push(url);
        }
      } else {
        const ch: IptvChannel = {
          id: `m3u_${seq++}`,
          name,
          group,
          logo,
          tvgId,
          tvgName,
          urls: [url],
          headers: mergedHeaders,
          catchup
        };
        channelMap.set(key, ch);
        channelOrder.push(key);
      }
    }

    const channels: IptvChannel[] = [];
    for (let i = 0; i < channelOrder.length; i++) {
      const ch = channelMap.get(channelOrder[i]);
      if (ch) {
        channels.push(ch);
      }
    }
    return { format: 'm3u', epgUrls, channels };
  }

  static parseTxt(content: string): IptvParseResult {
    const lines = content.split(/\r\n?|\n/);
    let currentGroup = '未分组';
    const channelOrder: string[] = [];
    const channelMap = new Map<string, IptvChannel>();
    let seq = 0;

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i].trim();
      if (!line) {
        continue;
      }
      if (/,\s*#genre#\s*$/i.test(line)) {
        const g = line.split(',')[0].trim();
        if (g && !g.includes('更新时间') && !g.includes('提示')) {
          currentGroup = g;
        }
        continue;
      }
      const commaIdx = line.indexOf(',');
      if (commaIdx <= 0) {
        continue;
      }
      const name = line.substring(0, commaIdx).trim();
      const urlPart = line.substring(commaIdx + 1).trim();
      if (!name || !urlPart || name.startsWith('—') || name.startsWith('[')) {
        continue;
      }
      const rawUrls = urlPart.split('#');
      const validUrls: string[] = [];
      for (let j = 0; j < rawUrls.length; j++) {
        const u = rawUrls[j].trim();
        if (u && hasAllowedScheme(u, TXT_SCHEMES)) {
          validUrls.push(u);
        }
      }
      if (validUrls.length === 0) {
        continue;
      }

      const key = `${currentGroup}::${name}`;
      const existing = channelMap.get(key);
      if (existing) {
        for (let j = 0; j < validUrls.length; j++) {
          if (!existing.urls.includes(validUrls[j])) {
            existing.urls.push(validUrls[j]);
          }
        }
      } else {
        const ch: IptvChannel = {
          id: `txt_${seq++}`,
          name,
          group: currentGroup,
          logo: '',
          tvgId: '',
          tvgName: '',
          urls: validUrls,
          headers: {},
          catchup: ''
        };
        channelMap.set(key, ch);
        channelOrder.push(key);
      }
    }

    const channels: IptvChannel[] = [];
    for (let i = 0; i < channelOrder.length; i++) {
      const ch = channelMap.get(channelOrder[i]);
      if (ch) {
        channels.push(ch);
      }
    }
    return { format: 'txt', epgUrls: [], channels };
  }
}
