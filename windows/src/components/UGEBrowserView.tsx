import React, { useEffect, useRef, useState } from 'react';
import {
  ArrowLeft,
  ArrowRight,
  Bookmark,
  Download,
  Home,
  RotateCw,
  Trash2,
  Volume2,
  VolumeX,
} from 'lucide-react';
import { SniffedMedia, SniffedMediaKind, UGEBookmarkState, WebviewElement } from '../types';

interface Props {
  initialURL?: string;
}

type UAPreset = 'edge-win' | 'ios-safari' | 'chrome-win';

const USER_AGENTS: Record<UAPreset, string> = {
  'edge-win':
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36 Edg/131.0.0.0',
  'chrome-win':
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
  'ios-safari':
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1',
};

function classifyMediaKind(url: string, mime: string, source: string): SniffedMediaKind {
  const lower = url.toLowerCase();
  const lowerMime = mime.toLowerCase();
  if (lower.includes('.m3u8') || lowerMime.includes('mpegurl')) return 'hls';
  if (lower.includes('.mpd') || lowerMime.includes('dash+xml')) return 'dash';
  if (lower.includes('.vtt') || lower.includes('.srt')) return 'subtitle';
  if (lower.includes('.mp3') || lower.includes('.m4a') || lowerMime.startsWith('audio/')) return 'audio';
  if (source === 'iframe') return 'embed';
  return 'video';
}

export const UGEBrowserView: React.FC<Props> = ({ initialURL }) => {
  const webviewRef = useRef<WebviewElement | null>(null);
  const [preloadPath, setPreloadPath] = useState<string>('');
  const [bookmarkState, setBookmarkState] = useState<UGEBookmarkState>({
    defaultHomepageURL: 'https://www.youtube.com',
    bookmarks: [],
  });
  const [address, setAddress] = useState(initialURL || 'https://www.youtube.com');
  const [currentURL, setCurrentURL] = useState(initialURL || 'https://www.youtube.com');
  const [pageTitle, setPageTitle] = useState('');
  const [muted, setMuted] = useState(false);
  const [uaPreset, setUaPreset] = useState<UAPreset>('edge-win');
  const [sniffed, setSniffed] = useState<SniffedMedia[]>([]);
  const [notice, setNotice] = useState<string | null>(null);

  useEffect(() => {
    void Promise.all([
      window.downbieAPI.getUGEPreloadPath(),
      window.downbieAPI.getUGEBookmarks(),
      window.downbieAPI.getSettings(),
    ]).then(([p, bm, settings]) => {
      setPreloadPath(p);
      setBookmarkState(bm);
      setMuted(settings.ugeDefaultMuted);
      if (!initialURL && bm.defaultHomepageURL) {
        setAddress(bm.defaultHomepageURL);
        setCurrentURL(bm.defaultHomepageURL);
      }
    });
  }, [initialURL]);

  useEffect(() => {
    const wv = webviewRef.current;
    if (!wv) return;

    const onDomReady = () => {
      wv.setAudioMuted(muted);
      setCurrentURL(wv.getURL());
      setAddress(wv.getURL());
      setPageTitle(wv.getTitle());
    };

    const onDidNavigate: EventListener = (e) => {
      const ev = e as Event & { url: string };
      setCurrentURL(ev.url);
      setAddress(ev.url);
    };

    const onTitleUpdated: EventListener = (e) => {
      const ev = e as Event & { title: string };
      setPageTitle(ev.title);
    };

    const onIpcMessage: EventListener = (e) => {
      const ev = e as Event & { channel: string; args: unknown[] };
      if (ev.channel === 'downbie-sniffed-media' && ev.args[0]) {
        const payload = ev.args[0] as { url: string; source: string; mime: string; title?: string };
        setSniffed((prev) => {
          if (prev.some((m) => m.url === payload.url)) return prev;
          const item: SniffedMedia = {
            id: `${Date.now()}-${Math.random()}`,
            url: payload.url,
            source: payload.source,
            mime: payload.mime,
            title: payload.title,
            kind: classifyMediaKind(payload.url, payload.mime, payload.source),
            detectedAt: new Date().toISOString(),
          };
          return [item, ...prev];
        });
      }
    };

    wv.addEventListener('dom-ready', onDomReady);
    wv.addEventListener('did-navigate', onDidNavigate);
    wv.addEventListener('page-title-updated', onTitleUpdated);
    wv.addEventListener('ipc-message', onIpcMessage);

    return () => {
      wv.removeEventListener('dom-ready', onDomReady);
      wv.removeEventListener('did-navigate', onDidNavigate);
      wv.removeEventListener('page-title-updated', onTitleUpdated);
      wv.removeEventListener('ipc-message', onIpcMessage);
    };
  }, [muted, preloadPath]);

  const navigateTo = (raw: string) => {
    const trimmed = raw.trim();
    if (!trimmed) return;
    const target = /^https?:\/\//i.test(trimmed) ? trimmed : `https://${trimmed}`;
    setSniffed([]);
    setCurrentURL(target);
    setAddress(target);
    webviewRef.current?.loadURL(target);
  };

  const toggleMute = () => {
    const next = !muted;
    setMuted(next);
    webviewRef.current?.setAudioMuted(next);
  };

  const showToast = (msg: string) => {
    setNotice(msg);
    setTimeout(() => setNotice(null), 2600);
  };

  const downloadMedia = async (items: SniffedMedia[]) => {
    if (items.length === 0) return;
    const cookiesPath = await window.downbieAPI.exportUGECookies(currentURL);
    for (const item of items) {
      await window.downbieAPI.enqueueText(item.url, {
        refererURL: currentURL,
        userAgent: USER_AGENTS[uaPreset],
        cookiesFilePath: cookiesPath,
        suggestedTitle: item.title || pageTitle,
      });
    }
    showToast(`已送出 ${items.length} 個媒體項目至 Downbie 下載佇列`);
  };

  const handleAddBookmark = async () => {
    const updated = await window.downbieAPI.addUGEBookmark(pageTitle || currentURL, currentURL);
    setBookmarkState(updated);
    showToast('已加入 UGE 書籤');
  };

  const handleSetHomepage = async () => {
    const updated = await window.downbieAPI.setUGEDefaultHomepage(currentURL);
    setBookmarkState(updated);
    showToast('已設為 UGE 預設首頁');
  };

  return (
    <div className="app-shell">
      <div className="toolbar" style={{ padding: '8px 12px', gap: 8 }}>
        <button onClick={() => webviewRef.current?.goBack()} title="上一頁">
          <ArrowLeft size={14} />
        </button>
        <button onClick={() => webviewRef.current?.goForward()} title="下一頁">
          <ArrowRight size={14} />
        </button>
        <button onClick={() => webviewRef.current?.reload()} title="重新整理">
          <RotateCw size={14} />
        </button>
        <button onClick={() => navigateTo(bookmarkState.defaultHomepageURL)} title="回到預設首頁">
          <Home size={14} />
        </button>

        <form
          onSubmit={(e) => {
            e.preventDefault();
            navigateTo(address);
          }}
          style={{ flex: 1, display: 'flex' }}
        >
          <input
            type="text"
            value={address}
            onChange={(e) => setAddress(e.target.value)}
            style={{ width: '100%' }}
            placeholder="輸入網址…"
          />
        </form>

        <select
          value={uaPreset}
          onChange={(e) => {
            const next = e.target.value as UAPreset;
            setUaPreset(next);
            webviewRef.current?.reload();
          }}
          title="切換 User-Agent"
        >
          <option value="edge-win">Windows Edge</option>
          <option value="chrome-win">Windows Chrome</option>
          <option value="ios-safari">iOS Safari (優先 HLS)</option>
        </select>

        <button onClick={toggleMute} title={muted ? '取消靜音' : '靜音'}>
          {muted ? <VolumeX size={14} /> : <Volume2 size={14} />}
        </button>
        <button onClick={() => void handleAddBookmark()} title="加入書籤">
          <Bookmark size={14} />
        </button>
        <button onClick={() => void handleSetHomepage()} title="將目前網址設為預設首頁">
          設為首頁
        </button>
      </div>

      {bookmarkState.bookmarks.length > 0 && (
        <div
          style={{
            display: 'flex',
            gap: 6,
            padding: '6px 12px',
            overflowX: 'auto',
            borderBottom: '1px solid var(--border-subtle)',
            background: 'rgba(15, 23, 42, 0.6)',
          }}
        >
          {bookmarkState.bookmarks.map((bm) => (
            <div key={bm.id} style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
              <button style={{ padding: '3px 8px', fontSize: 12 }} onClick={() => navigateTo(bm.url)}>
                {bm.title}
              </button>
              <button
                style={{ padding: '3px 6px', fontSize: 11 }}
                onClick={async () => setBookmarkState(await window.downbieAPI.removeUGEBookmark(bm.id))}
                title="移除書籤"
              >
                ×
              </button>
            </div>
          ))}
        </div>
      )}

      <div style={{ flex: 1, display: 'flex', minHeight: 0 }}>
        <div style={{ flex: 1, position: 'relative', background: '#000' }}>
          {preloadPath && (
            <webview
              ref={webviewRef as unknown as React.RefObject<HTMLWebViewElement>}
              src={currentURL}
              preload={preloadPath}
              partition="persist:downbie-uge"
              useragent={USER_AGENTS[uaPreset]}
              style={{ width: '100%', height: '100%' }}
            />
          )}
        </div>

        <aside
          style={{
            width: 340,
            borderLeft: '1px solid var(--border-subtle)',
            background: 'rgba(15, 23, 42, 0.92)',
            display: 'flex',
            flexDirection: 'column',
          }}
        >
          <div
            style={{
              padding: '10px 12px',
              borderBottom: '1px solid var(--border-subtle)',
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
            }}
          >
            <strong>嗅探媒體 ({sniffed.length})</strong>
            <div style={{ display: 'flex', gap: 6 }}>
              <button onClick={() => setSniffed([])} title="清空列表">
                <Trash2 size={13} />
              </button>
              <button
                className="primary"
                disabled={sniffed.length === 0}
                onClick={() => void downloadMedia(sniffed)}
              >
                <Download size={13} /> 全部下載
              </button>
            </div>
          </div>

          <div style={{ flex: 1, overflowY: 'auto', padding: 10, display: 'flex', flexDirection: 'column', gap: 8 }}>
            {sniffed.length === 0 ? (
              <div className="form-hint" style={{ padding: 12, textAlign: 'center' }}>
                播放網頁中的影片即可自動嗅探 HLS (.m3u8)、DASH (.mpd)、MP4、音訊與嵌入式播放器
              </div>
            ) : (
              sniffed.map((m) => (
                <div key={m.id} className="card" style={{ padding: 10 }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 6 }}>
                    <span className="badge accent">{m.kind.toUpperCase()}</span>
                    <span className="form-hint">{m.source}</span>
                  </div>
                  <div
                    style={{
                      fontSize: 12,
                      fontWeight: 500,
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                      whiteSpace: 'nowrap',
                    }}
                    title={m.title || m.url}
                  >
                    {m.title || m.url}
                  </div>
                  <div
                    className="form-hint"
                    style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}
                    title={m.url}
                  >
                    {m.url}
                  </div>
                  <button className="primary" onClick={() => void downloadMedia([m])}>
                    <Download size={13} /> 下載此媒體
                  </button>
                </div>
              ))
            )}
          </div>
        </aside>
      </div>

      {notice && <div className="notice-toast">{notice}</div>}
    </div>
  );
};
