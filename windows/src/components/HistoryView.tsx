import React, { useMemo, useState } from 'react';
import { Copy, ExternalLink, FolderOpen, Play, RotateCcw, Trash2 } from 'lucide-react';
import { HistoryRecord } from '../types';

interface Props {
  records: HistoryRecord[];
  onRemove: (id: string) => void;
  onClearAll: () => void;
  onRedownload: (url: string, title?: string) => void;
}

export const HistoryView: React.FC<Props> = ({ records, onRemove, onClearAll, onRedownload }) => {
  const [filter, setFilter] = useState('');

  const filtered = useMemo(() => {
    const q = filter.trim().toLowerCase();
    if (!q) return records;
    return records.filter(
      (r) =>
        r.title.toLowerCase().includes(q) ||
        r.hostLabel.toLowerCase().includes(q) ||
        (r.uploader || '').toLowerCase().includes(q)
    );
  }, [records, filter]);

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
      <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
        <input
          type="text"
          value={filter}
          onChange={(e) => setFilter(e.target.value)}
          placeholder="篩選歷史紀錄（標題、平台、作者）…"
          style={{ flex: 1 }}
        />
        {records.length > 0 && (
          <button className="danger" onClick={onClearAll}>
            <Trash2 size={14} /> 清空歷史
          </button>
        )}
      </div>

      {filtered.length === 0 ? (
        <div className="empty-state">
          <div>{records.length === 0 ? '尚無下載歷史紀錄' : '找不到符合條件的紀錄'}</div>
        </div>
      ) : (
        <div className="card-list">
          {filtered.map((rec) => (
            <div key={rec.id} className="card">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12 }}>
                <div style={{ minWidth: 0, flex: 1 }}>
                  <div
                    style={{
                      fontWeight: 600,
                      whiteSpace: 'nowrap',
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                    }}
                    title={rec.title}
                  >
                    {rec.title}
                  </div>
                  <div style={{ fontSize: 12, color: 'var(--text-secondary)', marginTop: 4, display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                    <span>{rec.hostLabel}</span>
                    {rec.uploader && <span>• {rec.uploader}</span>}
                    <span className="badge">{rec.qualityLabel}</span>
                    <span>{new Date(rec.completedAt).toLocaleString()}</span>
                  </div>
                </div>

                <div style={{ display: 'flex', gap: 6, flexShrink: 0 }}>
                  {rec.outputFilePath && rec.fileExists && (
                    <>
                      <button onClick={() => window.downbieAPI.openFile(rec.outputFilePath!)} title="開啟檔案">
                        <Play size={14} /> 開啟
                      </button>
                      <button
                        onClick={() => window.downbieAPI.showInFolder(rec.outputFilePath!)}
                        title="在檔案總管中顯示"
                      >
                        <FolderOpen size={14} />
                      </button>
                    </>
                  )}
                  <button onClick={() => onRedownload(rec.sourceURL, rec.title)} title="重新下載">
                    <RotateCcw size={14} />
                  </button>
                  <button
                    onClick={() => window.downbieAPI.copyText(rec.pageURL || rec.sourceURL)}
                    title="複製來源網址"
                  >
                    <Copy size={14} />
                  </button>
                  <button
                    onClick={() => window.downbieAPI.openExternal(rec.pageURL || rec.sourceURL)}
                    title="開啟來源網頁"
                  >
                    <ExternalLink size={14} />
                  </button>
                  <button className="danger" onClick={() => onRemove(rec.id)} title="刪除紀錄">
                    <Trash2 size={14} />
                  </button>
                </div>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
};
