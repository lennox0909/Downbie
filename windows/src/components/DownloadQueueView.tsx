import React from 'react';
import {
  CheckCircle2,
  Copy,
  ExternalLink,
  FolderOpen,
  Globe,
  Play,
  RotateCcw,
  Trash2,
  XCircle,
} from 'lucide-react';
import { DownloadItem } from '../types';

interface Props {
  items: DownloadItem[];
  onCancel: (id: string) => void;
  onRetry: (id: string) => void;
  onRemove: (id: string) => void;
  onClearFinished: () => void;
  onOpenAdd: () => void;
  onOpenUGE: (url?: string) => void;
}

function getStatusLabel(item: DownloadItem): string {
  switch (item.status.kind) {
    case 'queued':
      return '排隊中';
    case 'fetchingMetadata':
      return '解析影片資訊…';
    case 'downloading':
      return '下載中';
    case 'postprocessing':
      return 'FFmpeg 後製處理中…';
    case 'completed':
      return '已完成';
    case 'failed':
      return `失敗：${item.status.error || '未知錯誤'}`;
    case 'cancelled':
      return '已取消';
  }
}

function formatDuration(sec?: number): string | null {
  if (!sec || sec <= 0) return null;
  const total = Math.floor(sec);
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  return h > 0
    ? `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`
    : `${m}:${String(s).padStart(2, '0')}`;
}

export const DownloadQueueView: React.FC<Props> = ({
  items,
  onCancel,
  onRetry,
  onRemove,
  onClearFinished,
  onOpenAdd,
  onOpenUGE,
}) => {
  if (items.length === 0) {
    return (
      <div className="empty-state">
        <div style={{ fontSize: 16, fontWeight: 600, color: 'var(--text-primary)' }}>
          拖放網址到此處，或按 Ctrl+V / Ctrl+N 開始下載
        </div>
        <div>支援 YouTube、Bilibili、X、TikTok、Instagram、Twitch 與 1,000+ 網站</div>
        <div style={{ display: 'flex', gap: 8, marginTop: 8 }}>
          <button className="primary" onClick={onOpenAdd}>
            新增下載網址
          </button>
          <button onClick={() => onOpenUGE()}>開啟 UGE 嗅探瀏覽器 (Ctrl+B)</button>
        </div>
      </div>
    );
  }

  const hasFinished = items.some(
    (i) => i.status.kind === 'completed' || i.status.kind === 'failed' || i.status.kind === 'cancelled'
  );

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
      {hasFinished && (
        <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
          <button onClick={onClearFinished}>
            <Trash2 size={14} /> 清除已結束項目
          </button>
        </div>
      )}

      <div className="card-list">
        {items.map((item) => {
          const isActive =
            item.status.kind === 'queued' ||
            item.status.kind === 'fetchingMetadata' ||
            item.status.kind === 'downloading' ||
            item.status.kind === 'postprocessing';
          const isCompleted = item.status.kind === 'completed';
          const isFailed = item.status.kind === 'failed';
          const duration = formatDuration(item.durationSeconds);

          return (
            <div key={item.id} className="card">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', gap: 12 }}>
                <div style={{ minWidth: 0, flex: 1 }}>
                  <div
                    style={{
                      fontWeight: 600,
                      fontSize: 14,
                      whiteSpace: 'nowrap',
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                    }}
                    title={item.title}
                  >
                    {item.title}
                  </div>
                  <div
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: 8,
                      flexWrap: 'wrap',
                      marginTop: 4,
                      color: 'var(--text-secondary)',
                      fontSize: 12,
                    }}
                  >
                    <span>{item.extractorName || 'Web'}</span>
                    {item.uploader && <span>• {item.uploader}</span>}
                    {duration && <span>• {duration}</span>}
                    <span className="badge">{item.options.quality === 'audio' ? item.options.audioFormat.toUpperCase() : item.options.quality}</span>
                    {item.options.enableAria2Acceleration && <span className="badge accent">aria2c</span>}
                    {item.options.cookiesFilePath && <span className="badge accent">UGE Cookie</span>}
                  </div>
                </div>

                <div style={{ display: 'flex', alignItems: 'center', gap: 6, flexShrink: 0 }}>
                  {isActive && (
                    <button onClick={() => onCancel(item.id)} title="取消下載">
                      <XCircle size={14} /> 取消
                    </button>
                  )}
                  {(isFailed || item.status.kind === 'cancelled') && (
                    <button onClick={() => onRetry(item.id)} title="重試">
                      <RotateCcw size={14} /> 重試
                    </button>
                  )}
                  {isCompleted && item.outputFilePath && (
                    <>
                      <button onClick={() => window.downbieAPI.openFile(item.outputFilePath!)} title="開啟檔案">
                        <Play size={14} /> 開啟
                      </button>
                      <button
                        onClick={() => window.downbieAPI.showInFolder(item.outputFilePath!)}
                        title="在檔案總管中顯示"
                      >
                        <FolderOpen size={14} /> 資料夾
                      </button>
                    </>
                  )}
                  <button
                    onClick={() => window.downbieAPI.copyText(item.pageURL || item.sourceURL)}
                    title="複製來源網址"
                  >
                    <Copy size={14} />
                  </button>
                  <button
                    onClick={() => window.downbieAPI.openExternal(item.pageURL || item.sourceURL)}
                    title="在預設瀏覽器開啟來源網頁"
                  >
                    <ExternalLink size={14} />
                  </button>
                  <button
                    onClick={() => onOpenUGE(item.pageURL || item.sourceURL)}
                    title="在 UGE 內建瀏覽器開啟"
                  >
                    <Globe size={14} />
                  </button>
                  {!isActive && (
                    <button className="danger" onClick={() => onRemove(item.id)} title="移除">
                      <Trash2 size={14} />
                    </button>
                  )}
                </div>
              </div>

              <div className="progress-track">
                <div
                  className={`progress-fill ${isCompleted ? 'completed' : isFailed ? 'failed' : ''}`}
                  style={{ width: `${Math.round((isCompleted ? 1 : item.progress) * 100)}%` }}
                />
              </div>

              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  fontSize: 12,
                  color: isFailed ? '#fca5a5' : isCompleted ? '#86efac' : 'var(--text-secondary)',
                }}
              >
                <span style={{ display: 'inline-flex', alignItems: 'center', gap: 5 }}>
                  {isCompleted && <CheckCircle2 size={13} />}
                  {getStatusLabel(item)}
                  {item.detailMessage ? ` — ${item.detailMessage}` : ''}
                </span>
                <span>
                  {isActive && `${Math.round(item.progress * 100)}%`}
                  {item.speedText ? ` • ${item.speedText}` : ''}
                  {item.etaText ? ` • ETA ${item.etaText}` : ''}
                </span>
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};
