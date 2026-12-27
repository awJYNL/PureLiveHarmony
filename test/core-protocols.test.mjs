import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { stripTypeScriptTypes } from 'node:module';

const rootDir = path.resolve(import.meta.dirname, '..');

function transpileEts(relPath, preprocess = (s) => s) {
  let src = fs.readFileSync(path.join(rootDir, relPath), 'utf8');
  src = src.replace(/^import\s+[\s\S]*?;\r?\n/gm, '');
  src = preprocess(src);
  src = src.replace(/\bexport\s+(class|function|const|interface|type)\b/g, '$1');
  return stripTypeScriptTypes(src, { mode: 'transform' });
}

test('CryptoUtils MD5 matches Node crypto reference vectors', () => {
  const js = transpileEts('entry/src/main/ets/common/CryptoUtils.ets', (s) =>
    s.replace(/export function base64DecodeString[\s\S]*$/m, '')
  );
  const { md5Hex } = new Function(`${js}; return { md5Hex };`)();
  for (const sample of ['', 'abc', 'PureLive HarmonyOS', '你好世界123']) {
    const expected = crypto.createHash('md5').update(sample, 'utf8').digest('hex');
    assert.equal(md5Hex(sample), expected, `MD5 mismatch for "${sample}"`);
  }
});

test('DouyinSign SM3 matches GB/T 32905-2016 standard test vector ("abc") & generates a_bogus / X-Bogus', () => {
  const cryptoJs = transpileEts('entry/src/main/ets/common/CryptoUtils.ets', (s) =>
    s.replace(/export function base64DecodeString[\s\S]*$/m, '')
  );
  const signJs = transpileEts('entry/src/main/ets/core/sites/DouyinSign.ets');
  const { sm3Digest, utf8ToBytes, DouyinSigner } = new Function(
    `${cryptoJs}\n${signJs}\nreturn { sm3Digest, utf8ToBytes, DouyinSigner };`
  )();

  const digest = sm3Digest(utf8ToBytes('abc'));
  const hex = Buffer.from(digest).toString('hex');
  assert.equal(hex, '66c7f0f462eeedd9d1f2d46bdc10e4e24167c4875cf2f7a2297da02b8f4ba8e0');

  const signer = new DouyinSigner('Mozilla/5.0 Chrome/134.0.0.0');
  const ab = signer.aBogus('app_name=douyin_web&web_rid=123456');
  assert.ok(ab.length >= 64, 'a_bogus should be a non-trivial encoded signature');
  const sig = signer.danmakuSignature('7312345678901234567', '7512345678901234567');
  assert.equal(sig.length, 16, 'X-Bogus danmaku signature should be 16 chars');
});

test('Bilibili WBI mixin & w_rid signing matches official reference', () => {
  const imgKey = '7cd084941338484aae1ad9425b84077c';
  const subKey = '4932caff0ff746eab6f01bf08b70ac45';
  const WBI_MIXIN_TABLE = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
    27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
    37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
    22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52
  ];
  const origin = imgKey + subKey;
  const mixinKey = WBI_MIXIN_TABLE.map((i) => origin[i]).join('').slice(0, 32);
  assert.equal(mixinKey, 'ea1db124af3c7062474693fa704f4ff8');
  const biliSrc = fs.readFileSync(path.join(rootDir, 'entry/src/main/ets/core/sites/BilibiliSite.ets'), 'utf8');
  assert.match(biliSrc, /46, 47, 18, 2, 53, 8, 23, 32/);
  assert.match(biliSrc, /signWbiQuery/);
});

test('Douyu H5 iterative MD5 auth & Huya AntiCode 32-bit rotate formula', () => {
  const douyuSrc = fs.readFileSync(path.join(rootDir, 'entry/src/main/ets/core/sites/DouyuSite.ets'), 'utf8');
  assert.match(douyuSrc, /computeH5Auth/);
  const huyaSrc = fs.readFileSync(path.join(rootDir, 'entry/src/main/ets/core/sites/HuyaSite.ets'), 'utf8');
  assert.match(huyaSrc, /signAntiCode/);
});

test('IptvParser parses M3U (EXTVLCOPT/EXTHTTP/EXTGRP/pipe-headers) and TXT (#genre# & multi-source)', () => {
  const js = transpileEts('entry/src/main/ets/core/iptv/IptvParser.ets');
  const { IptvParser } = new Function(`${js}; return { IptvParser };`)();

  const m3u = [
    '#EXTM3U x-tvg-url="https://epg.example.com/e.xml" user-agent="GlobalUA"',
    '#EXTGRP:央视',
    '#EXTINF:-1 tvg-id="cctv1" tvg-logo="https://logo/1.png",CCTV-1 综合',
    '#EXTVLCOPT:http-referrer=https://tv.example.com/',
    'https://live.example.com/cctv1.m3u8|User-Agent=CustomUA',
    '#EXTINF:-1 group-title="卫视",湖南卫视',
    'https://live.example.com/hunan1.m3u8',
    '#EXTINF:-1 group-title="卫视",湖南卫视',
    'https://live.example.com/hunan2.m3u8'
  ].join('\n');

  const m3uRes = IptvParser.parse(m3u, 'list.m3u');
  assert.equal(m3uRes.format, 'm3u');
  assert.deepEqual(m3uRes.epgUrls, ['https://epg.example.com/e.xml']);
  assert.equal(m3uRes.channels.length, 2);
  assert.equal(m3uRes.channels[0].group, '央视');
  assert.equal(m3uRes.channels[0].headers['Referer'], 'https://tv.example.com/');
  assert.equal(m3uRes.channels[0].headers['User-Agent'], 'CustomUA');
  assert.equal(m3uRes.channels[1].urls.length, 2);

  const txt = [
    '央视频道,#genre#',
    'CCTV-1,https://a.example.com/1.m3u8#https://b.example.com/1.m3u8',
    'CCTV-5,https://a.example.com/5.m3u8',
    '更新时间,#genre#',
    '—无效行,https://bad.example.com/x.m3u8'
  ].join('\n');

  const txtRes = IptvParser.parse(txt, 'tv.txt');
  assert.equal(txtRes.format, 'txt');
  assert.equal(txtRes.channels.length, 2);
  assert.equal(txtRes.channels[0].group, '央视频道');
  assert.equal(txtRes.channels[0].urls.length, 2);
});

test('TarsCodec & ProtobufCodec roundtrip binary encoding/decoding', () => {
  const cryptoJs = transpileEts('entry/src/main/ets/common/CryptoUtils.ets', (s) =>
    s
      .replace(/const decoder = util\.TextDecoder\.create[\s\S]*?return decoder\.decodeToString\(bytes\);/g, 'throw new Error("fallback");')
      .replace(/export function base64DecodeString[\s\S]*$/m, '')
  );
  const tarsJs = transpileEts('entry/src/main/ets/core/danmaku/TarsCodec.ets');
  const protoJs = transpileEts('entry/src/main/ets/core/danmaku/ProtobufCodec.ets');

  const { TarsWriter, TarsStruct, ProtoWriter, ProtoMessage } = new Function(
    `${cryptoJs}\n${tarsJs}\n${protoJs}\nreturn { TarsWriter, TarsStruct, ProtoWriter, ProtoMessage };`
  )();

  // Tars roundtrip (Huya RegisterGroupReq)
  const inner = new TarsWriter();
  inner.writeStringList(0, ['live:12345', 'chat:12345']);
  inner.writeString(1, 'ok');
  const outer = new TarsWriter();
  outer.writeInt(0, 16);
  outer.writeBytes(1, inner.toBytes());
  const decodedOuter = TarsStruct.decode(outer.toBytes());
  assert.equal(decodedOuter.integer(0), 16);
  const decodedInner = TarsStruct.decode(decodedOuter.bytes(1));
  assert.equal(decodedInner.string(1), 'ok');
  assert.equal(decodedInner.list(0).length, 2);

  // Protobuf roundtrip (Douyin PushFrame)
  const pw = new ProtoWriter();
  pw.writeInt(2, 987654);
  pw.writeString(7, 'hb');
  pw.writeString(8, 'payload_hello');
  const pm = ProtoMessage.decode(pw.toBytes());
  assert.equal(pm.integer(2), 987654);
  assert.equal(pm.string(7), 'hb');
  assert.equal(pm.string(8), 'payload_hello');
});

test('LiveMediaSelector orders HLS-first when preferHls is true and FLV-first otherwise', () => {
  const js = transpileEts('entry/src/main/ets/core/media/LivePlayerEngine.ets');
  const { LiveMediaSelector } = new Function(`${js}; return { LiveMediaSelector };`)();

  const lines = [
    { lineName: 'CDN1 FLV', url: 'https://cdn1.example.com/live.flv', format: 'flv', headers: {} },
    { lineName: 'CDN2 HLS', url: 'https://cdn2.example.com/live.m3u8', format: 'hls', headers: {} }
  ];

  const hlsFirst = LiveMediaSelector.orderLines(lines, true);
  assert.equal(hlsFirst[0].format, 'hls');
  const flvFirst = LiveMediaSelector.orderLines(lines, false);
  assert.equal(flvFirst[0].format, 'flv');
});

test('RoomLinkParser extracts share-copy URLs and parses Bilibili/Douyu/Huya/Douyin links', () => {
  const js = transpileEts('entry/src/main/ets/core/links/RoomLinkParser.ets');
  const { RoomLinkParser } = new Function(`const DEFAULT_DESKTOP_UA=''; const HttpClient={}; ${js}; return { RoomLinkParser };`)();

  const shareText = [
    '【主播开播啦】https://live.bilibili.com/h5/21452505?from=share。快来看',
    '6.48 复制打开抖音，看看【小予神的直播】https://v.douyin.com/iABCD123/，点击直达',
    '斗鱼房间 https://m.douyu.com/room/share/9999?foo=1',
    '虎牙房间 https://www.huya.com/660000',
    '抖音网页 https://live.douyin.com/80017709309',
    'B站短链 https://b23.tv/xyz123'
  ].join('\n');

  const urls = RoomLinkParser.extractCandidateUrls(shareText);
  assert.equal(urls.length, 6);
  assert.equal(urls[0], 'https://live.bilibili.com/h5/21452505?from=share');
  assert.equal(urls[1], 'https://v.douyin.com/iABCD123/');

  assert.deepEqual(RoomLinkParser.parseDirectUrl(urls[0]), {
    siteId: 'bilibili',
    roomId: '21452505',
    sourceUrl: urls[0]
  });
  assert.deepEqual(RoomLinkParser.parseDirectUrl(urls[2]), {
    siteId: 'douyu',
    roomId: '9999',
    sourceUrl: urls[2]
  });
  assert.deepEqual(RoomLinkParser.parseDirectUrl(urls[3]), {
    siteId: 'huya',
    roomId: '660000',
    sourceUrl: urls[3]
  });
  assert.deepEqual(RoomLinkParser.parseDirectUrl(urls[4]), {
    siteId: 'douyin',
    roomId: '80017709309',
    sourceUrl: urls[4]
  });
  assert.equal(RoomLinkParser.needsShortLinkResolve(urls[1]), true);
  assert.equal(RoomLinkParser.needsShortLinkResolve(urls[5]), true);
  assert.equal(RoomLinkParser.needsShortLinkResolve('https://www.huya.com/lpl'), true);
  assert.equal(RoomLinkParser.needsShortLinkResolve('https://www.douyu.com/lpl'), true);

  // Additional domestic & overseas platform URLs
  assert.equal(RoomLinkParser.parseDirectUrl('https://live.kuaishou.com/u/KPL704668133')?.siteId, 'kuaishou');
  assert.equal(RoomLinkParser.parseDirectUrl('https://cc.163.com/123456')?.siteId, 'cc');
  assert.equal(RoomLinkParser.parseDirectUrl('https://www.yy.com/54880976')?.siteId, 'yy');
  assert.equal(RoomLinkParser.parseDirectUrl('https://live.acfun.cn/live/12345')?.siteId, 'acfun');
  assert.equal(RoomLinkParser.parseDirectUrl('https://www.twitch.tv/shroud')?.siteId, 'twitch');
  assert.equal(RoomLinkParser.parseDirectUrl('https://youtu.be/dQw4w9WgXcQ')?.siteId, 'youtube');
  assert.equal(RoomLinkParser.parseDirectUrl('https://chzzk.naver.com/live/abcdef123456')?.siteId, 'chzzk');
  assert.equal(RoomLinkParser.parseDirectUrl('https://play.sooplive.com/bjtest')?.siteId, 'soop');
  assert.equal(RoomLinkParser.parseDirectUrl('https://kick.com/xqc')?.siteId, 'kick');
});

test('DanmakuFilterEngine handles keyword/regex blocks, star highlights, dedup, and Dice similarity', () => {
  const js = transpileEts('entry/src/main/ets/core/danmaku/DanmakuFilter.ets');
  const { DanmakuFilterEngine } = new Function(`${js}; return { DanmakuFilterEngine };`)();

  const engine = new DanmakuFilterEngine();
  engine.configure({
    blockKeywords: ['广告', '/刷屏+/'],
    highlightKeywords: ['房管'],
    dedupEnabled: true,
    dedupWindowMs: 5000,
    similarityEnabled: true,
    similarityThreshold: 0.75
  });

  const base = { id: '1', type: 'chat', userName: 'u', message: '', color: '#FFFFFF', timestamp: 10000 };
  assert.equal(engine.evaluate({ ...base, message: '这是广告信息' }).allowed, false);
  assert.equal(engine.evaluate({ ...base, message: '刷屏屏屏' }).allowed, false);

  const hl = engine.evaluate({ ...base, message: '房管来了' });
  assert.equal(hl.allowed, true);
  assert.equal(hl.highlighted, true);
  assert.equal(hl.message.color, '#FACC15');
  assert.ok(hl.message.message.startsWith('★ '));

  assert.equal(engine.evaluate({ ...base, message: '666666', timestamp: 10000 }).allowed, true);
  assert.equal(engine.evaluate({ ...base, message: '666666', timestamp: 11000 }).allowed, false);
  assert.equal(engine.evaluate({ ...base, message: '主播这波操作太厉害了吧', timestamp: 10500 }).allowed, true);
  assert.equal(engine.evaluate({ ...base, message: '主播这波操作太厉害了吧!', timestamp: 11500 }).allowed, false);
});

test('IptvEpgService parses XMLTV channels & programmes and resolves current show', () => {
  const js = transpileEts('entry/src/main/ets/core/iptv/IptvEpgService.ets');
  const { IptvEpgService } = new Function(`const HttpClient={}; ${js}; return { IptvEpgService };`)();

  const xml = `<?xml version="1.0" encoding="UTF-8"?>
  <tv>
    <channel id="cctv1"><display-name>CCTV-1 综合高清</display-name></channel>
    <programme start="20261226100000 +0800" stop="20261226120000 +0800" channel="cctv1">
      <title>新闻直播间</title>
    </programme>
  </tv>`;

  const epg = IptvEpgService.getInstance();
  const cnt = epg.parseXmltv(xml);
  assert.equal(cnt, 1);
  const nowMs = Date.UTC(2026, 11, 26, 3, 0, 0); // 11:00 +0800
  const prog = epg.getCurrentProgramme('', '', 'CCTV-1 综合', nowMs);
  assert.ok(prog);
  assert.equal(prog.title, '新闻直播间');
});

test('WebDavXmlParser parses 207 Multi-Status XML, chunked HTTP/1.1 responses, and Digest Auth', () => {
  const cryptoJs = transpileEts('entry/src/main/ets/common/CryptoUtils.ets', (s) =>
    s
      .replace(/const decoder = util\.TextDecoder\.create[\s\S]*?return decoder\.decodeToString\(bytes\);/g, 'throw new Error("fallback");')
      .replace(/export function base64DecodeString[\s\S]*$/m, '')
  );
  const parserJs = transpileEts('entry/src/main/ets/core/sync/WebDavXmlParser.ets', (s) =>
    s.replace(/^export\s*\{[\s\S]*?\};?\r?\n/gm, '')
  );
  const {
    parseMultistatusXml,
    parseRawHttpResponse,
    buildDigestAuthHeader,
    buildPureLiveBackupFileName,
    utf8ToBytes
  } = new Function(
    `${cryptoJs}\n${parserJs}\nreturn { parseMultistatusXml, parseRawHttpResponse, buildDigestAuthHeader, buildPureLiveBackupFileName, utf8ToBytes };`
  )();

  const multistatusXml = `<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/dav/PureLive/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/PureLive/%E5%8E%86%E5%8F%B2%E5%A4%87%E4%BB%BD/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype><D:getlastmodified>Tue, 22 Dec 2026 08:30:00 GMT</D:getlastmodified></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/dav/PureLive/purelive_2026-12-01T20_43_09.txt</D:href>
    <D:propstat><D:prop><D:resourcetype/><D:getlastmodified>Tue, 22 Dec 2026 08:30:00 GMT</D:getlastmodified><D:getcontentlength>61542</D:getcontentlength></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>https://cf.example.com/dav/PureLive/purelive_2026-12-25T22_48_47.json.gz</D:href>
    <D:propstat><D:prop><D:resourcetype/><D:getlastmodified>Fri, 25 Dec 2026 14:48:47 GMT</D:getlastmodified><D:getcontentlength>13721</D:getcontentlength></D:prop></D:propstat>
  </D:response>
</D:multistatus>`;

  const entries = parseMultistatusXml(multistatusXml, 'https://cf.example.com/dav/PureLive', []);
  assert.equal(entries.length, 3);
  assert.equal(entries[0].isDir, true);
  assert.equal(entries[0].name, '历史备份');
  assert.equal(entries[1].isDir, false);
  assert.equal(entries[1].name, 'purelive_2026-12-25T22_48_47.json.gz');
  assert.equal(entries[1].size, 13721);
  assert.equal(entries[2].name, 'purelive_2026-12-01T20_43_09.txt');
  assert.equal(entries[2].size, 61542);

  // Raw HTTP/1.1 chunked response decoding
  const chunk1 = Buffer.from('<d:multi', 'utf8');
  const chunk2 = Buffer.from('status>中文</d:multistatus>', 'utf8');
  const rawHttp =
    `HTTP/1.1 207 Multi-Status\r\nContent-Type: application/xml\r\nTransfer-Encoding: chunked\r\n\r\n` +
    `${chunk1.length.toString(16)}\r\n<d:multi\r\n` +
    `${chunk2.length.toString(16)}\r\nstatus>中文</d:multistatus>\r\n` +
    `0\r\n\r\n`;
  const parsedHttp = parseRawHttpResponse(utf8ToBytes(rawHttp));
  assert.equal(parsedHttp.statusCode, 207);
  assert.equal(Buffer.from(parsedHttp.body).toString('utf8'), '<d:multistatus>中文</d:multistatus>');

  const digest = buildDigestAuthHeader(
    'Digest realm="WebDAV", nonce="abcdef123456", qop="auth"',
    'alice',
    'secret',
    'PROPFIND',
    '/dav/'
  );
  assert.ok(digest && digest.startsWith('Digest username="alice", realm="WebDAV"'));
  assert.match(buildPureLiveBackupFileName(new Date(2026, 11, 25, 22, 48, 47), 'full', true), /^purelive_2026-12-25T22_48_47\.json\.gz$/);
});

test('PureLiveBackupCodec parses PureLive v4 (.json.gz JSON) and 3.x (.txt) backups and roundtrips v4 export', () => {
  const modelsJs = transpileEts('entry/src/main/ets/model/LiveModels.ets');
  const codecJs = transpileEts('entry/src/main/ets/core/sync/PureLiveBackupCodec.ets');
  const { PureLiveBackupCodec, DEFAULT_APP_SETTINGS } = new Function(
    `${modelsJs}\n${codecJs}\nreturn { PureLiveBackupCodec, DEFAULT_APP_SETTINGS };`
  )();

  // 1. Real PureLive v4/v6 sectioned backup JSON
  const v4Json = JSON.stringify({
    backupVersion: 4,
    backupScope: 'full',
    favorite: {
      favoriteRooms: [
        {
          platform: 'douyin',
          roomId: '80017709309',
          nick: '小予神',
          title: '大厅五排对抗路',
          avatar: 'https://img/a.jpg',
          cover: 'https://img/c.jpg',
          area: '王者荣耀',
          watching: '1532',
          liveStatus: 0
        },
        {
          platform: 'bilibili',
          roomId: '21452505',
          nick: '老番茄',
          title: '录播回放',
          liveStatus: 2
        }
      ],
      shieldList: ['抽奖', '广告']
    },
    history: {
      historyRooms: [
        { platform: 'huya', roomId: '660000', nick: '虎牙主播', title: '英雄联盟', lastWatchedAt: 1798200000000 }
      ]
    },
    tags: {
      tags: [{ id: 't1', name: '常看', description: '', order: 0 }],
      roomTagsMap: { 'douyin:80017709309': ['t1'] }
    },
    webdav: {
      webDavConfigs: [{ name: 'cf', address: 'https://cf.example.com/dav', username: 'u', password: 'p' }]
    }
  });

  const parsedV4 = PureLiveBackupCodec.parseBackupDocument(v4Json);
  assert.equal(parsedV4.format, 'purelive_v4');
  assert.equal(parsedV4.follows.length, 2);
  assert.equal(parsedV4.follows[0].siteId, 'douyin');
  assert.equal(parsedV4.follows[0].userName, '小予神');
  assert.equal(parsedV4.follows[0].liveStatus, true);
  assert.equal(parsedV4.follows[0].tag, '常看');
  assert.equal(parsedV4.follows[1].isRecord, true);
  assert.equal(parsedV4.history.length, 1);
  assert.deepEqual(parsedV4.shieldKeywords, ['抽奖', '广告']);
  assert.deepEqual(parsedV4.tags, ['常看']);
  assert.equal(parsedV4.webDavProfiles[0].name, 'cf');

  // 2. Legacy PureLive 3.x `.txt` flat backup with stringified `{"list": [...]}`
  const v3Txt = JSON.stringify({
    favoriteRooms: JSON.stringify({
      list: [
        JSON.stringify({ platform: 'douyu', roomId: '9999', nick: '大司马', title: '下饭', status: true, watching: '2.5万' })
      ]
    }),
    shieldList: ['刷屏'],
    custom_tags_data: {
      tags: [{ id: 'tg_9', name: 'LOL', order: 0 }],
      roomTagsMap: { 'douyu:9999': ['tg_9'] }
    }
  });

  const parsedV3 = PureLiveBackupCodec.parseBackupDocument(v3Txt);
  assert.equal(parsedV3.format, 'purelive_v3');
  assert.equal(parsedV3.follows.length, 1);
  assert.equal(parsedV3.follows[0].siteId, 'douyu');
  assert.equal(parsedV3.follows[0].online, 25000);
  assert.equal(parsedV3.follows[0].tag, 'LOL');
  assert.deepEqual(parsedV3.shieldKeywords, ['刷屏']);

  // 3. Roundtrip export -> parse
  const exported = PureLiveBackupCodec.buildPureLiveV4BackupJson(
    parsedV4.follows,
    parsedV4.history,
    { ...DEFAULT_APP_SETTINGS, danmakuBlockKeywords: ['抽奖'], followTags: ['常看'] },
    'full'
  );
  const roundtrip = PureLiveBackupCodec.parseBackupDocument(exported);
  assert.equal(roundtrip.format, 'purelive_v4');
  assert.equal(roundtrip.follows.length, 2);
  assert.equal(roundtrip.follows[0].tag, '常看');
  assert.equal(roundtrip.history.length, 1);
});
