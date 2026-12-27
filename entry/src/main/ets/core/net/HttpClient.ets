import { http } from '@kit.NetworkKit';

export interface HttpResponseData {
  statusCode: number;
  body: string;
  headers: Record<string, string>;
  setCookies: string[];
}

export const DEFAULT_DESKTOP_UA: string =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

export const DEFAULT_MOBILE_UA: string =
  'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

export class HttpClient {
  static async get(
    url: string,
    headers?: Record<string, string>,
    timeoutMs: number = 12000
  ): Promise<HttpResponseData> {
    return HttpClient.request(http.RequestMethod.GET, url, headers, undefined, timeoutMs);
  }

  static async getNoRedirect(
    url: string,
    headers?: Record<string, string>,
    timeoutMs: number = 10000
  ): Promise<HttpResponseData> {
    return HttpClient.request(http.RequestMethod.GET, url, headers, undefined, timeoutMs, 0);
  }

  static async postForm(
    url: string,
    formBody: string,
    headers?: Record<string, string>,
    timeoutMs: number = 12000
  ): Promise<HttpResponseData> {
    const merged: Record<string, string> = {};
    merged['Content-Type'] = 'application/x-www-form-urlencoded; charset=UTF-8';
    if (headers) {
      const keys = Object.keys(headers);
      for (let i = 0; i < keys.length; i++) {
        merged[keys[i]] = headers[keys[i]];
      }
    }
    return HttpClient.request(http.RequestMethod.POST, url, merged, formBody, timeoutMs);
  }

  static async postJson(
    url: string,
    jsonBody: string,
    headers?: Record<string, string>,
    timeoutMs: number = 12000
  ): Promise<HttpResponseData> {
    const merged: Record<string, string> = {};
    merged['Content-Type'] = 'application/json; charset=UTF-8';
    if (headers) {
      const keys = Object.keys(headers);
      for (let i = 0; i < keys.length; i++) {
        merged[keys[i]] = headers[keys[i]];
      }
    }
    return HttpClient.request(http.RequestMethod.POST, url, merged, jsonBody, timeoutMs);
  }

  static async request(
    method: http.RequestMethod,
    url: string,
    headers?: Record<string, string>,
    extraData?: string,
    timeoutMs: number = 12000,
    maxRedirects?: number
  ): Promise<HttpResponseData> {
    const req = http.createHttp();
    const reqHeaders: Record<string, string> = {
      'User-Agent': DEFAULT_DESKTOP_UA,
      'Accept': '*/*'
    };
    if (headers) {
      const keys = Object.keys(headers);
      for (let i = 0; i < keys.length; i++) {
        reqHeaders[keys[i]] = headers[keys[i]];
      }
    }

    try {
      const options: http.HttpRequestOptions = {
        method,
        header: reqHeaders,
        extraData: extraData,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: timeoutMs,
        readTimeout: timeoutMs
      };
      if (maxRedirects !== undefined) {
        options.maxRedirects = maxRedirects;
      }
      const resp = await req.request(url, options);

      const outHeaders: Record<string, string> = {};
      const setCookies: string[] = [];
      if (resp.header && typeof resp.header === 'object') {
        const headerObj = resp.header as Record<string, Object>;
        const keys = Object.keys(headerObj);
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          const val = headerObj[k];
          if (k.toLowerCase() === 'set-cookie') {
            if (Array.isArray(val)) {
              for (let j = 0; j < val.length; j++) {
                setCookies.push(String(val[j]));
              }
            } else if (val !== undefined && val !== null) {
              setCookies.push(String(val));
            }
          }
          if (val !== undefined && val !== null) {
            outHeaders[k.toLowerCase()] = Array.isArray(val) ? val.join('; ') : String(val);
          }
        }
      }

      const body = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result ?? '');
      return {
        statusCode: resp.responseCode,
        body,
        headers: outHeaders,
        setCookies
      };
    } finally {
      req.destroy();
    }
  }

  static extractCookieValue(setCookies: string[], name: string): string {
    const prefix = `${name}=`;
    for (let i = 0; i < setCookies.length; i++) {
      const raw = setCookies[i];
      const parts = raw.split(';');
      for (let j = 0; j < parts.length; j++) {
        const trimmed = parts[j].trim();
        if (trimmed.startsWith(prefix)) {
          return trimmed.substring(prefix.length);
        }
      }
    }
    return '';
  }

  static buildQuery(params: Record<string, string>): string {
    const keys = Object.keys(params);
    const pairs: string[] = [];
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      pairs.push(`${encodeURIComponent(k)}=${encodeURIComponent(params[k])}`);
    }
    return pairs.join('&');
  }
}
