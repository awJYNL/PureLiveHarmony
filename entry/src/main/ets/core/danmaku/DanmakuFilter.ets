import { DanmakuMessage } from '../../model/LiveModels';

export interface DanmakuFilterConfig {
  blockKeywords: string[];
  highlightKeywords: string[];
  dedupEnabled: boolean;
  dedupWindowMs: number;
  similarityEnabled: boolean;
  similarityThreshold: number;
}

export interface DanmakuFilterResult {
  allowed: boolean;
  highlighted: boolean;
  message: DanmakuMessage;
}

interface RecentDanmakuEntry {
  normalized: string;
  ts: number;
}

/**
 * PureLive's multi-stage danmaku filter pipeline:
 * 1. Block keywords & /regex/ rules
 * 2. Highlight (标星) keywords -> golden star highlight
 * 3. Repeated message dedup within sliding window
 * 4. Character bigram similarity collapse (Jaccard/Dice ratio)
 */
export class DanmakuFilterEngine {
  private blockPlain: string[] = [];
  private blockRegex: RegExp[] = [];
  private highlightPlain: string[] = [];
  private dedupEnabled: boolean = true;
  private dedupWindowMs: number = 4000;
  private similarityEnabled: boolean = false;
  private similarityThreshold: number = 0.8;
  private recent: RecentDanmakuEntry[] = [];

  configure(cfg: DanmakuFilterConfig): void {
    this.blockPlain = [];
    this.blockRegex = [];
    for (let i = 0; i < cfg.blockKeywords.length; i++) {
      const raw = cfg.blockKeywords[i].trim();
      if (!raw) {
        continue;
      }
      if (raw.startsWith('/') && raw.endsWith('/') && raw.length > 2) {
        try {
          this.blockRegex.push(new RegExp(raw.slice(1, -1), 'i'));
          continue;
        } catch (_e) {
          // fallback to plain match
        }
      }
      this.blockPlain.push(raw.toLowerCase());
    }

    this.highlightPlain = [];
    for (let i = 0; i < cfg.highlightKeywords.length; i++) {
      const raw = cfg.highlightKeywords[i].trim().toLowerCase();
      if (raw) {
        this.highlightPlain.push(raw);
      }
    }

    this.dedupEnabled = cfg.dedupEnabled;
    this.dedupWindowMs = Math.max(1000, cfg.dedupWindowMs);
    this.similarityEnabled = cfg.similarityEnabled;
    this.similarityThreshold = Math.max(0.5, Math.min(0.99, cfg.similarityThreshold));
  }

  clearHistory(): void {
    this.recent = [];
  }

  evaluate(msg: DanmakuMessage): DanmakuFilterResult {
    const text = msg.message.trim();
    if (!text) {
      return { allowed: false, highlighted: false, message: msg };
    }
    const lower = text.toLowerCase();

    // 1. Keyword & Regex block
    for (let i = 0; i < this.blockPlain.length; i++) {
      if (lower.includes(this.blockPlain[i])) {
        return { allowed: false, highlighted: false, message: msg };
      }
    }
    for (let i = 0; i < this.blockRegex.length; i++) {
      if (this.blockRegex[i].test(text)) {
        return { allowed: false, highlighted: false, message: msg };
      }
    }

    // 2. Highlight (标星) check — highlighted messages bypass dedup
    let highlighted = false;
    for (let i = 0; i < this.highlightPlain.length; i++) {
      if (lower.includes(this.highlightPlain[i])) {
        highlighted = true;
        break;
      }
    }
    if (highlighted) {
      return {
        allowed: true,
        highlighted: true,
        message: {
          id: msg.id,
          type: msg.type,
          userName: msg.userName,
          message: `★ ${text}`,
          color: '#FACC15',
          timestamp: msg.timestamp,
          onlineCount: msg.onlineCount
        }
      };
    }

    // 3. Sliding window dedup & similarity filter
    const now = msg.timestamp || Date.now();
    const norm = lower.replace(/[\s,.!?，。！？~～]+/g, '');
    if ((this.dedupEnabled || this.similarityEnabled) && norm.length > 0) {
      const cutoff = now - this.dedupWindowMs;
      const kept: RecentDanmakuEntry[] = [];
      for (let i = 0; i < this.recent.length; i++) {
        if (this.recent[i].ts >= cutoff) {
          kept.push(this.recent[i]);
        }
      }
      this.recent = kept;

      for (let i = 0; i < this.recent.length; i++) {
        const prev = this.recent[i].normalized;
        if (this.dedupEnabled && prev === norm) {
          return { allowed: false, highlighted: false, message: msg };
        }
        if (this.similarityEnabled && norm.length >= 4 && prev.length >= 4) {
          if (DanmakuFilterEngine.diceSimilarity(prev, norm) >= this.similarityThreshold) {
            return { allowed: false, highlighted: false, message: msg };
          }
        }
      }

      this.recent.push({ normalized: norm, ts: now });
      if (this.recent.length > 120) {
        this.recent.shift();
      }
    }

    return { allowed: true, highlighted: false, message: msg };
  }

  static diceSimilarity(a: string, b: string): number {
    if (a === b) {
      return 1.0;
    }
    if (a.length < 2 || b.length < 2) {
      return 0.0;
    }
    const bigrams = new Map<string, number>();
    for (let i = 0; i < a.length - 1; i++) {
      const bg = a.substring(i, i + 2);
      bigrams.set(bg, (bigrams.get(bg) ?? 0) + 1);
    }
    let overlap = 0;
    for (let i = 0; i < b.length - 1; i++) {
      const bg = b.substring(i, i + 2);
      const cnt = bigrams.get(bg) ?? 0;
      if (cnt > 0) {
        overlap++;
        bigrams.set(bg, cnt - 1);
      }
    }
    return (2.0 * overlap) / (a.length - 1 + (b.length - 1));
  }
}
