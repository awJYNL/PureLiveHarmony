import {
  LiveCategory,
  LivePageResult,
  LivePlayLine,
  LivePlayQuality,
  LiveRoomDetail,
  SiteId
} from '../../model/LiveModels';
import { BilibiliSite } from './BilibiliSite';
import { DouyuSite } from './DouyuSite';
import { HuyaSite } from './HuyaSite';
import { DouyinSite } from './DouyinSite';
import {
  AcfunSite,
  BaiduLiveSite,
  CcSite,
  InkeSite,
  KuaishouSite,
  MissevanSite,
  WeiboSite,
  YySite
} from './ExtraChineseSites';
import {
  ChzzkSite,
  KickSite,
  ShowroomSite,
  SoopSite,
  TwitcastingSite,
  TwitchSite,
  YoutubeSite
} from './OverseasSites';

export interface LiveSite {
  readonly id: SiteId;
  readonly name: string;
  getRecommendRooms(page: number): Promise<LivePageResult>;
  getCategories(): Promise<LiveCategory[]>;
  getCategoryRooms(parentId: string, areaId: string, page: number): Promise<LivePageResult>;
  searchRooms(keyword: string, page: number): Promise<LivePageResult>;
  getRoomDetail(roomId: string): Promise<LiveRoomDetail>;
  getPlayQualities(detail: LiveRoomDetail): Promise<LivePlayQuality[]>;
  getPlayUrls(detail: LiveRoomDetail, quality: LivePlayQuality): Promise<LivePlayLine[]>;
}

export class SiteRegistry {
  private static instance: SiteRegistry | null = null;
  private readonly sites: Map<SiteId, LiveSite> = new Map<SiteId, LiveSite>();

  private constructor() {
    this.register(new BilibiliSite());
    this.register(new DouyuSite());
    this.register(new HuyaSite());
    this.register(new DouyinSite());
    this.register(new KuaishouSite());
    this.register(new CcSite());
    this.register(new YySite());
    this.register(new AcfunSite());
    this.register(new WeiboSite());
    this.register(new InkeSite());
    this.register(new BaiduLiveSite());
    this.register(new MissevanSite());
    this.register(new TwitchSite());
    this.register(new YoutubeSite());
    this.register(new ChzzkSite());
    this.register(new SoopSite());
    this.register(new KickSite());
    this.register(new TwitcastingSite());
    this.register(new ShowroomSite());
  }

  static getInstance(): SiteRegistry {
    if (!SiteRegistry.instance) {
      SiteRegistry.instance = new SiteRegistry();
    }
    return SiteRegistry.instance;
  }

  private register(site: LiveSite): void {
    this.sites.set(site.id, site);
  }

  getSite(id: SiteId): LiveSite | undefined {
    return this.sites.get(id);
  }

  getAllSites(): LiveSite[] {
    const out: LiveSite[] = [];
    this.sites.forEach((site: LiveSite) => {
      out.push(site);
    });
    return out;
  }
}
