import { HttpClient } from '../net/HttpClient';

export interface EpgProgramme {
  channelId: string;
  title: string;
  startMs: number;
  stopMs: number;
}

function parseXmltvTime(raw: string): number {
  // Format: YYYYMMDDHHMMSS +0800
  const m = raw.trim().match(/^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\s*([+-])(\d{2})(\d{2}))?/);
  if (!m) {
    return 0;
  }
  const year = Number(m[1]);
  const month = Number(m[2]) - 1;
  const day = Number(m[3]);
  const hour = Number(m[4]);
  const min = Number(m[5]);
  const sec = Number(m[6]);
  let utcMs = Date.UTC(year, month, day, hour, min, sec);
  if (m[7] && m[8] && m[9]) {
    const sign = m[7] === '+' ? 1 : -1;
    const offsetMin = sign * (Number(m[8]) * 60 + Number(m[9]));
    utcMs -= offsetMin * 60 * 1000;
  }
  return utcMs;
}

function decodeXmlEntities(s: string): string {
  return s
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'");
}

/**
 * Pure ArkTS XMLTV EPG parser & current-programme matcher ported from PureLive packages/live_iptv/guide.
 */
export class IptvEpgService {
  private static instance: IptvEpgService | null = null;
  private programmesByKey: Map<string, EpgProgramme[]> = new Map<string, EpgProgramme[]>();
  private channelNameToId: Map<string, string> = new Map<string, string>();
  private loadedUrl: string = '';

  private constructor() {}

  static getInstance(): IptvEpgService {
    if (!IptvEpgService.instance) {
      IptvEpgService.instance = new IptvEpgService();
    }
    return IptvEpgService.instance;
  }

  static normalizeKey(name: string): string {
    return name.toLowerCase().replace(/[\s\-_—·()（）\[\]高清超清标清hd4k]+/gi, '');
  }

  async loadFromUrl(epgUrl: string): Promise<number> {
    if (!epgUrl || epgUrl === this.loadedUrl) {
      return this.programmesByKey.size;
    }
    const resp = await HttpClient.get(epgUrl, {}, 15000);
    const count = this.parseXmltv(resp.body);
    this.loadedUrl = epgUrl;
    return count;
  }

  parseXmltv(xml: string): number {
    this.programmesByKey.clear();
    this.channelNameToId.clear();

    // Parse <channel id="..."><display-name>...</display-name></channel>
    const chRe = /<channel\s+[^>]*id="([^"]+)"[^>]*>([\s\S]*?)<\/channel>/gi;
    let cm = chRe.exec(xml);
    while (cm !== null) {
      const chId = decodeXmlEntities(cm[1]);
      const block = cm[2];
      const nameRe = /<display-name[^>]*>([\s\S]*?)<\/display-name>/gi;
      let nm = nameRe.exec(block);
      while (nm !== null) {
        const displayName = decodeXmlEntities(nm[1]).trim();
        if (displayName) {
          this.channelNameToId.set(IptvEpgService.normalizeKey(displayName), chId);
        }
        nm = nameRe.exec(block);
      }
      this.channelNameToId.set(IptvEpgService.normalizeKey(chId), chId);
      cm = chRe.exec(xml);
    }

    // Parse <programme start="..." stop="..." channel="..."><title>...</title></programme>
    const progRe = /<programme\s+([^>]+)>([\s\S]*?)<\/programme>/gi;
    let pm = progRe.exec(xml);
    let total = 0;
    while (pm !== null) {
      const attrs = pm[1];
      const body = pm[2];
      const startM = attrs.match(/start="([^"]+)"/i);
      const stopM = attrs.match(/stop="([^"]+)"/i);
      const chM = attrs.match(/channel="([^"]+)"/i);
      const titleM = body.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
      if (startM && stopM && chM && titleM) {
        const chId = decodeXmlEntities(chM[1]);
        const entry: EpgProgramme = {
          channelId: chId,
          title: decodeXmlEntities(titleM[1]).trim(),
          startMs: parseXmltvTime(startM[1]),
          stopMs: parseXmltvTime(stopM[1])
        };
        const arr = this.programmesByKey.get(chId) ?? [];
        arr.push(entry);
        this.programmesByKey.set(chId, arr);
        total++;
      }
      pm = progRe.exec(xml);
    }
    return total;
  }

  getCurrentProgramme(tvgId: string, tvgName: string, channelName: string, nowMs?: number): EpgProgramme | null {
    const now = nowMs ?? Date.now();
    const candidates: string[] = [];
    if (tvgId) {
      candidates.push(tvgId);
      const mapped = this.channelNameToId.get(IptvEpgService.normalizeKey(tvgId));
      if (mapped) {
        candidates.push(mapped);
      }
    }
    if (tvgName) {
      const mapped = this.channelNameToId.get(IptvEpgService.normalizeKey(tvgName));
      if (mapped) {
        candidates.push(mapped);
      }
    }
    if (channelName) {
      const mapped = this.channelNameToId.get(IptvEpgService.normalizeKey(channelName));
      if (mapped) {
        candidates.push(mapped);
      }
    }

    for (let i = 0; i < candidates.length; i++) {
      const list = this.programmesByKey.get(candidates[i]);
      if (!list) {
        continue;
      }
      for (let j = 0; j < list.length; j++) {
        const p = list[j];
        if (p.startMs <= now && now <= p.stopMs) {
          return p;
        }
      }
    }
    return null;
  }
}
