import React, { useState } from 'react';
import { Download, Search } from 'lucide-react';
import { SearchPlatform, SearchResultItem } from '../types';

interface Props {
  onDownload: (url: string, title?: string) => void;
}

export const SearchView: React.FC<Props> = ({ onDownload }) => {
  const [query, setQuery] = useState('');
  const [platform, setPlatform] = useState<SearchPlatform>('ytsearch12');
  const [results, setResults] = useState<SearchResultItem[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handleSearch = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!query.trim() || loading) return;
    setLoading(true);
    setError(null);
    try {
      const items = await window.downbieAPI.searchVideos(query.trim(), platform);
      setResults(items);
    } catch (err) {
      setError(err instanceof Error ? err.message : '搜尋失敗');
    } finally {
      setLoading(false);
    }
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <form onSubmit={handleSearch} style={{ display: 'flex', gap: 8 }}>
        <select value={platform} onChange={(e) => setPlatform(e.target.value as SearchPlatform)}>
          <option value="ytsearch12">YouTube</option>
          <option value="bilisearch12">Bilibili</option>
        </select>
        <input
          type="text"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          placeholder="輸入關鍵字搜尋影片…"
          style={{ flex: 1 }}
        />
        <button type="submit" className="primary" disabled={loading || !query.trim()}>
          <Search size={14} /> {loading ? '搜尋中…' : '搜尋'}
        </button>
      </form>

      {error && <div style={{ color: '#fca5a5' }}>{error}</div>}

      {results.length === 0 && !loading && (
        <div className="empty-state">
          <div>輸入關鍵字即可直接搜尋 YouTube 或 Bilibili 影片並一鍵下載</div>
        </div>
      )}

      <div className="card-list">
        {results.map((item) => (
          <div key={item.id} className="card" style={{ flexDirection: 'row', alignItems: 'center', gap: 12 }}>
            {item.thumbnailURL && (
              <img
                src={item.thumbnailURL}
                alt=""
                style={{ width: 112, height: 63, objectFit: 'cover', borderRadius: 6, flexShrink: 0 }}
              />
            )}
            <div style={{ flex: 1, minWidth: 0 }}>
              <div style={{ fontWeight: 600, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                {item.title}
              </div>
              <div style={{ fontSize: 12, color: 'var(--text-secondary)', marginTop: 4 }}>
                {item.channel || '未知頻道'}
                {item.durationSeconds ? ` • ${Math.floor(item.durationSeconds / 60)}:${String(Math.floor(item.durationSeconds % 60)).padStart(2, '0')}` : ''}
                {item.viewCount ? ` • ${item.viewCount.toLocaleString()} 次觀看` : ''}
              </div>
            </div>
            <button className="primary" onClick={() => onDownload(item.url, item.title)}>
              <Download size={14} /> 下載
            </button>
          </div>
        ))}
      </div>
    </div>
  );
};
