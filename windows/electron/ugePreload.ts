import { ipcRenderer } from 'electron';

(function installUGEMediaSniffer() {
  if ((window as unknown as Record<string, boolean>).__downbieSnifferInstalled) return;
  (window as unknown as Record<string, boolean>).__downbieSnifferInstalled = true;

  const reported = new Set<string>();

  function getPageTitle(): string {
    try {
      const og = document.querySelector('meta[property="og:title"], meta[name="twitter:title"]');
      const ogContent = og?.getAttribute('content')?.trim() || '';
      if (ogContent) return ogContent;
      const h1 = document.querySelector('h1');
      const h1Text = h1?.textContent?.trim() || '';
      if (h1Text) return h1Text;
      return (document.title || '').trim();
    } catch {
      return '';
    }
  }

  function report(rawUrl: string, source: string, mime: string, title?: string): void {
    try {
      if (!rawUrl || typeof rawUrl !== 'string') return;
      if (rawUrl.startsWith('blob:') || rawUrl.startsWith('data:')) return;
      const resolved = new URL(rawUrl, window.location.href).href;
      if (!resolved.startsWith('http://') && !resolved.startsWith('https://')) return;
      if (reported.has(resolved)) return;

      const lower = resolved.toLowerCase();
      const lowerMime = (mime || '').toLowerCase();
      const isDirectMedia =
        lower.includes('.m3u8') ||
        lower.includes('.mpd') ||
        lower.includes('.mp4') ||
        lower.includes('.m4v') ||
        lower.includes('.webm') ||
        lower.includes('.mov') ||
        lower.includes('.mp3') ||
        lower.includes('.m4a') ||
        lower.includes('.vtt') ||
        lower.includes('.srt') ||
        lowerMime.includes('mpegurl') ||
        lowerMime.includes('dash+xml') ||
        lowerMime.startsWith('video/') ||
        lowerMime.startsWith('audio/');

      const isEmbeddedVideo =
        lower.includes('youtube.com/embed/') ||
        lower.includes('youtube-nocookie.com/embed/') ||
        lower.includes('youtube.com/shorts/') ||
        lower.includes('player.vimeo.com/video/') ||
        lower.includes('player.bilibili.com/') ||
        lower.includes('dailymotion.com/embed/video/') ||
        lower.includes('player.twitch.tv/') ||
        lower.includes('loom.com/embed/') ||
        lower.includes('wistia.net/embed/') ||
        lower.includes('streamable.com/e/');

      if (!isDirectMedia && !isEmbeddedVideo) return;
      reported.add(resolved);

      const effectiveTitle = title && title.trim() ? title.trim() : getPageTitle();
      ipcRenderer.sendToHost('downbie-sniffed-media', {
        url: resolved,
        source: source || 'dom',
        mime: mime || '',
        title: effectiveTitle,
      });
    } catch {
      // ignore
    }
  }

  // 1. Hook fetch()
  const origFetch = window.fetch;
  if (origFetch) {
    window.fetch = function (input: RequestInfo | URL, init?: RequestInit) {
      const reqUrl = typeof input === 'string' ? input : input instanceof URL ? input.href : input?.url || '';
      report(reqUrl, 'fetch', '');
      return origFetch.apply(this, [input, init]).then((response) => {
        try {
          const ct = response.headers?.get('content-type') || '';
          report(response.url || reqUrl, 'fetch', ct);
        } catch {
          // ignore
        }
        return response;
      });
    };
  }

  // 2. Hook XMLHttpRequest
  const origOpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (
    method: string,
    url: string | URL,
    async?: boolean,
    username?: string | null,
    password?: string | null
  ) {
    const strUrl = typeof url === 'string' ? url : url.href;
    (this as unknown as { __downbieUrl: string }).__downbieUrl = strUrl;
    report(strUrl, 'xhr', '');
    this.addEventListener('readystatechange', () => {
      if (this.readyState === 2) {
        try {
          const ct = this.getResponseHeader('content-type') || '';
          report(this.responseURL || strUrl, 'xhr', ct);
        } catch {
          // ignore
        }
      }
    });
    return origOpen.apply(this, [method, url, async ?? true, username, password]);
  };

  // 3. Scan DOM elements & iframes
  function scanMediaElements(): void {
    document.querySelectorAll('video, audio, source').forEach((el) => {
      const mediaEl = el as HTMLMediaElement;
      const title = el.getAttribute('title') || el.getAttribute('aria-label') || '';
      if (mediaEl.currentSrc) report(mediaEl.currentSrc, 'dom', el.getAttribute('type') || '', title);
      if (mediaEl.src) report(mediaEl.src, 'dom', el.getAttribute('type') || '', title);
    });
    document.querySelectorAll('iframe').forEach((el) => {
      const src = el.getAttribute('src') || el.getAttribute('data-src') || '';
      const title = el.getAttribute('title') || el.getAttribute('aria-label') || '';
      if (src) report(src, 'iframe', '', title);
    });
  }

  (window as unknown as { __downbieScanMedia: () => void }).__downbieScanMedia = scanMediaElements;

  document.addEventListener(
    'play',
    (e) => {
      const t = e.target as HTMLMediaElement | null;
      if (t && (t.currentSrc || t.src)) {
        report(t.currentSrc || t.src, 'play', '', t.getAttribute?.('title') || '');
      }
      scanMediaElements();
    },
    true
  );

  const observer = new MutationObserver(() => scanMediaElements());

  function startObserving(): void {
    scanMediaElements();
    if (document.documentElement) {
      observer.observe(document.documentElement, {
        childList: true,
        subtree: true,
        attributes: true,
        attributeFilter: ['src', 'data-src'],
      });
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', startObserving);
  } else {
    startObserving();
  }
})();
