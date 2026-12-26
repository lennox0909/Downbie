import React, { useCallback, useEffect, useState } from 'react';
import {
  ClipboardPaste,
  Globe,
  History,
  ListVideo,
  Plus,
  Search,
  Settings,
} from 'lucide-react';
import { AddDownloadModal } from './components/AddDownloadModal';
import { DownloadQueueView } from './components/DownloadQueueView';
import { HistoryView } from './components/HistoryView';
import { SearchView } from './components/SearchView';
import { SettingsModal } from './components/SettingsModal';
import { AppSettings, DownloadItem, HistoryRecord, ToolEnvironmentStatus } from './types';

type MainTab = 'queue' | 'search' | 'history';

export const App: React.FC = () => {
  const [tab, setTab] = useState<MainTab>('queue');
  const [items, setItems] = useState<DownloadItem[]>([]);
  const [history, setHistory] = useState<HistoryRecord[]>([]);
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [toolStatus, setToolStatus] = useState<ToolEnvironmentStatus | null>(null);

  const [showAddModal, setShowAddModal] = useState(false);
  const [showSettingsModal, setShowSettingsModal] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  const showToast = useCallback((msg: string) => {
    setNotice(msg);
    setTimeout(() => setNotice(null), 3200);
  }, []);

  const refreshAll = useCallback(async () => {
    const [nextItems, nextHistory, nextSettings, nextTools] = await Promise.all([
      window.downbieAPI.getItems(),
      window.downbieAPI.getHistory(),
      window.downbieAPI.getSettings(),
      window.downbieAPI.getToolStatus(),
    ]);
    setItems(nextItems);
    setHistory(nextHistory);
    setSettings(nextSettings);
    setToolStatus(nextTools);
  }, []);

  useEffect(() => {
    void refreshAll();
    const unsubState = window.downbieAPI.onStateChanged(() => {
      void window.downbieAPI.getItems().then(setItems);
      void window.downbieAPI.getHistory().then(setHistory);
      void window.downbieAPI.getToolStatus().then(setToolStatus);
    });
    const unsubNotice = window.downbieAPI.onNotice((msg) => showToast(msg));
    const unsubAdd = window.downbieAPI.onOpenAddModal(() => setShowAddModal(true));
    const unsubSettings = window.downbieAPI.onOpenSettingsModal(() => setShowSettingsModal(true));

    return () => {
      unsubState();
      unsubNotice();
      unsubAdd();
      unsubSettings();
    };
  }, [refreshAll, showToast]);

  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'n') {
        e.preventDefault();
        setShowAddModal(true);
      } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'b') {
        e.preventDefault();
        void window.downbieAPI.openUGEWindow();
      } else if ((e.ctrlKey || e.metaKey) && e.key === ',') {
        e.preventDefault();
        setShowSettingsModal(true);
      } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'v') {
        const activeTag = document.activeElement?.tagName.toLowerCase();
        if (activeTag !== 'input' && activeTag !== 'textarea') {
          e.preventDefault();
          void window.downbieAPI.enqueueFromClipboard();
        }
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, []);

  const handleDrop = async (e: React.DragEvent) => {
    e.preventDefault();
    const text = e.dataTransfer.getData('text/uri-list') || e.dataTransfer.getData('text/plain');
    if (text) {
      await window.downbieAPI.enqueueText(text);
    }
  };

  return (
    <div
      className="app-shell"
      onDragOver={(e) => e.preventDefault()}
      onDrop={(e) => void handleDrop(e)}
    >
      <div className="titlebar-drag">
        <span>Downbie for Windows 11</span>
        {toolStatus && !toolStatus.isReadyForDownload && (
          <span className="badge danger" style={{ WebkitAppRegion: 'no-drag' } as React.CSSProperties}>
            缺少 yt-dlp.exe
          </span>
        )}
      </div>

      <div className="toolbar">
        <div className="tab-group">
          <button
            className={`tab-btn ${tab === 'queue' ? 'active' : ''}`}
            onClick={() => setTab('queue')}
          >
            <ListVideo size={14} /> 下載佇列 ({items.length})
          </button>
          <button
            className={`tab-btn ${tab === 'search' ? 'active' : ''}`}
            onClick={() => setTab('search')}
          >
            <Search size={14} /> 內建搜尋
          </button>
          <button
            className={`tab-btn ${tab === 'history' ? 'active' : ''}`}
            onClick={() => setTab('history')}
          >
            <History size={14} /> 歷史紀錄 ({history.length})
          </button>
        </div>

        <div className="toolbar-actions">
          {settings && (
            <label style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 12, color: 'var(--text-secondary)' }}>
              併發
              <select
                value={settings.maxConcurrentDownloads}
                onChange={async (e) => {
                  const updated = await window.downbieAPI.updateSettings({
                    maxConcurrentDownloads: Number(e.target.value),
                  });
                  setSettings(updated);
                }}
              >
                {[1, 2, 3, 4, 5, 6, 8, 10].map((n) => (
                  <option key={n} value={n}>
                    {n}
                  </option>
                ))}
              </select>
            </label>
          )}

          <button onClick={() => void window.downbieAPI.openUGEWindow()} title="開啟 UGE 瀏覽器 (Ctrl+B)">
            <Globe size={14} /> UGE 瀏覽器
          </button>
          <button onClick={() => void window.downbieAPI.enqueueFromClipboard()} title="貼上網址 (Ctrl+V)">
            <ClipboardPaste size={14} /> 貼上網址
          </button>
          <button className="primary" onClick={() => setShowAddModal(true)} title="批次新增 (Ctrl+N)">
            <Plus size={14} /> 新增
          </button>
          <button onClick={() => setShowSettingsModal(true)} title="設定 (Ctrl+,)">
            <Settings size={14} /> 設定
          </button>
        </div>
      </div>

      <main className="main-content">
        {tab === 'queue' && (
          <DownloadQueueView
            items={items}
            onCancel={(id) => void window.downbieAPI.cancelDownload(id)}
            onRetry={(id) => void window.downbieAPI.retryDownload(id)}
            onRemove={(id) => void window.downbieAPI.removeDownload(id)}
            onClearFinished={() => void window.downbieAPI.clearFinished()}
            onOpenAdd={() => setShowAddModal(true)}
            onOpenUGE={(url) => void window.downbieAPI.openUGEWindow(url)}
          />
        )}

        {tab === 'search' && (
          <SearchView
            onDownload={(url, title) => {
              void window.downbieAPI.enqueueText(url, { suggestedTitle: title });
              setTab('queue');
            }}
          />
        )}

        {tab === 'history' && (
          <HistoryView
            records={history}
            onRemove={async (id) => setHistory(await window.downbieAPI.removeHistory(id))}
            onClearAll={async () => {
              await window.downbieAPI.clearHistory();
              setHistory([]);
            }}
            onRedownload={(url, title) => {
              void window.downbieAPI.enqueueText(url, { suggestedTitle: title });
              setTab('queue');
            }}
          />
        )}
      </main>

      {showAddModal && settings && (
        <AddDownloadModal
          settings={settings}
          onClose={() => setShowAddModal(false)}
          onSubmit={(text, overrides) => {
            void window.downbieAPI.enqueueText(text, overrides);
          }}
        />
      )}

      {showSettingsModal && settings && toolStatus && (
        <SettingsModal
          settings={settings}
          toolStatus={toolStatus}
          onClose={() => setShowSettingsModal(false)}
          onUpdate={async (patch) => {
            const updated = await window.downbieAPI.updateSettings(patch);
            setSettings(updated);
          }}
          onRefreshTools={async () => {
            const status = await window.downbieAPI.refreshTools();
            setToolStatus(status);
          }}
          onNotice={showToast}
        />
      )}

      {notice && <div className="notice-toast">{notice}</div>}
    </div>
  );
};
