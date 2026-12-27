import { socket } from '@kit.NetworkKit';
import { bytesToUtf8 } from '../../common/CryptoUtils';
import { HttpClient } from '../net/HttpClient';

export interface DlnaDevice {
  id: string;
  name: string;
  location: string;
  avTransportControlUrl: string;
  manufacturer: string;
}

function xmlEscape(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

function extractXmlTag(xml: string, tag: string): string {
  const re = new RegExp(`<${tag}[^>]*>([\\s\\S]*?)<\\/${tag}>`, 'i');
  const m = xml.match(re);
  return m && m[1] ? m[1].trim() : '';
}

function resolveRelativeUrl(baseUrl: string, rel: string): string {
  if (!rel) {
    return '';
  }
  if (rel.startsWith('http://') || rel.startsWith('https://')) {
    return rel;
  }
  const m = baseUrl.match(/^(https?:\/\/[^\/]+)/i);
  if (!m) {
    return rel;
  }
  const origin = m[1];
  if (rel.startsWith('/')) {
    return `${origin}${rel}`;
  }
  return `${origin}/${rel}`;
}

/**
 * Pure ArkTS DLNA / UPnP SSDP device discovery + AVTransport SOAP casting service.
 * Ported in spirit from PureLive packages/live_cast.
 */
export class DlnaCastService {
  static async discoverDevices(timeoutMs: number = 3500): Promise<DlnaDevice[]> {
    const udp = socket.constructUDPSocketInstance();
    const locations = new Set<string>();

    try {
      await udp.bind({ address: '0.0.0.0', port: 0, family: 1 });
      udp.on('message', (info: socket.SocketMessageInfo) => {
        try {
          const text = bytesToUtf8(new Uint8Array(info.message));
          const locMatch = text.match(/^LOCATION:\s*(.+)$/im);
          if (locMatch && locMatch[1]) {
            locations.add(locMatch[1].trim());
          }
        } catch (_e) {
          // ignore malformed packet
        }
      });

      const mSearch =
        'M-SEARCH * HTTP/1.1\r\n' +
        'HOST: 239.255.255.250:1900\r\n' +
        'MAN: "ssdp:discover"\r\n' +
        'MX: 2\r\n' +
        'ST: urn:schemas-upnp-org:service:AVTransport:1\r\n\r\n';

      await udp.send({
        address: { address: '239.255.255.250', port: 1900, family: 1 },
        data: mSearch
      });

      await new Promise<void>((resolve) => {
        setTimeout(() => resolve(), timeoutMs);
      });
    } catch (_e) {
      // network/multicast might be unavailable on emulator
    } finally {
      try {
        udp.off('message');
        await udp.close();
      } catch (_e) {
        // ignore
      }
    }

    const devices: DlnaDevice[] = [];
    const locList: string[] = [];
    locations.forEach((loc: string) => locList.push(loc));

    for (let i = 0; i < locList.length; i++) {
      const dev = await DlnaCastService.inspectDeviceDescription(locList[i]);
      if (dev) {
        devices.push(dev);
      }
    }
    return devices;
  }

  static async inspectDeviceDescription(location: string): Promise<DlnaDevice | null> {
    try {
      const resp = await HttpClient.get(location, {}, 4000);
      const xml = resp.body;
      const friendlyName = extractXmlTag(xml, 'friendlyName') || 'DLNA 投屏设备';
      const manufacturer = extractXmlTag(xml, 'manufacturer') || '';
      const udn = extractXmlTag(xml, 'UDN') || location;

      // Locate AVTransport service block
      const serviceRegex = /<service>([\s\S]*?)<\/service>/gi;
      let match = serviceRegex.exec(xml);
      let controlUrl = '';
      while (match !== null) {
        const block = match[1];
        if (block.includes('AVTransport')) {
          controlUrl = extractXmlTag(block, 'controlURL');
          if (controlUrl) {
            break;
          }
        }
        match = serviceRegex.exec(xml);
      }
      if (!controlUrl) {
        return null;
      }
      return {
        id: udn,
        name: friendlyName,
        location,
        avTransportControlUrl: resolveRelativeUrl(location, controlUrl),
        manufacturer
      };
    } catch (_e) {
      return null;
    }
  }

  static async castStream(device: DlnaDevice, streamUrl: string, title: string): Promise<void> {
    const escapedUrl = xmlEscape(streamUrl);
    const didl =
      `<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" ` +
      `xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">` +
      `<item id="0" parentID="-1" restricted="1">` +
      `<dc:title>${xmlEscape(title || 'PureLive')}</dc:title>` +
      `<upnp:class>object.item.videoItem.videoBroadcast</upnp:class>` +
      `<res protocolInfo="http-get:*:video/*:*">${escapedUrl}</res>` +
      `</item></DIDL-Lite>`;

    const setUriBody =
      '<?xml version="1.0" encoding="utf-8"?>' +
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
      '<s:Body>' +
      '<u:SetAVTransportURI xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">' +
      '<InstanceID>0</InstanceID>' +
      `<CurrentURI>${escapedUrl}</CurrentURI>` +
      `<CurrentURIMetaData>${xmlEscape(didl)}</CurrentURIMetaData>` +
      '</u:SetAVTransportURI>' +
      '</s:Body></s:Envelope>';

    await DlnaCastService.sendSoapAction(
      device.avTransportControlUrl,
      '"urn:schemas-upnp-org:service:AVTransport:1#SetAVTransportURI"',
      setUriBody
    );

    const playBody =
      '<?xml version="1.0" encoding="utf-8"?>' +
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
      '<s:Body>' +
      '<u:Play xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">' +
      '<InstanceID>0</InstanceID><Speed>1</Speed>' +
      '</u:Play>' +
      '</s:Body></s:Envelope>';

    await DlnaCastService.sendSoapAction(
      device.avTransportControlUrl,
      '"urn:schemas-upnp-org:service:AVTransport:1#Play"',
      playBody
    );
  }

  static async stopCast(device: DlnaDevice): Promise<void> {
    const stopBody =
      '<?xml version="1.0" encoding="utf-8"?>' +
      '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">' +
      '<s:Body>' +
      '<u:Stop xmlns:u="urn:schemas-upnp-org:service:AVTransport:1">' +
      '<InstanceID>0</InstanceID>' +
      '</u:Stop>' +
      '</s:Body></s:Envelope>';

    await DlnaCastService.sendSoapAction(
      device.avTransportControlUrl,
      '"urn:schemas-upnp-org:service:AVTransport:1#Stop"',
      stopBody
    );
  }

  private static async sendSoapAction(controlUrl: string, soapAction: string, xmlBody: string): Promise<void> {
    const resp = await HttpClient.postJson(controlUrl, xmlBody, {
      'Content-Type': 'text/xml; charset="utf-8"',
      'SOAPACTION': soapAction
    }, 6000);
    if (resp.statusCode >= 400) {
      throw new Error(`投屏指令被设备拒绝 (HTTP ${resp.statusCode})`);
    }
  }
}
