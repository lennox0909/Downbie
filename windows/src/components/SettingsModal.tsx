import React, { useEffect, useState } from 'react';
import { RefreshCw, X } from 'lucide-react';
import {
  AppSettings,
  AudioFormat,
  PostprocessMode,
  QualityPreset,
  SubtitleMode,
  ToolEnvironmentStatus,
} from '../types';

interface Props {
  settings: AppSettings;
  toolStatus: ToolEnvironmentStatus;
  onClose: () => void;
  onUpdate: (patch: Partial<AppSettings>) => Promise<void>;
  onRefreshTools: () => Promise<void>;
  onNotice: (msg: string) => void;
}

type SettingsTab = 'general' | 'tools' | 'performance' | 'postprocess' | 'mcp';

export const SettingsModal: React.FC<Props> = ({
  settings,
  toolStatus,
  onClose,
  onUpdate,
  onRefreshTools,
  onNotice,
}) => {
  const [tab, setTab] = useState<SettingsTab>('general');
  const [mcpStatus, setMcpStatus] = useState<{
    isRunning: boolean;
    port: number;
    endpoint: string;
    lastError?: string;
  } | null>(null);

  useEffect(() => {
    void window.downbieAPI.getMCPStatus().then(setMcpStatus);
  }, [settings.enableMCPServer, settings.mcpPort]);

  const handleBrowseOutput = async () => {
    const dir = await window.downbieAPI.selectDirectory(settings.outputDirectoryPath);
    if (dir) await onUpdate({ outputDirectoryPath: dir });
  };

  const handleBrowseTemp = async () => {
    const dir = await window.downbieAPI.selectDirectory(settings.customTempDirPath || undefined);
    if (dir) await onUpdate({ customTempDirPath: dir });
  };

  const handleBrowseScript = async () => {
    const file = await window.downbieAPI.selectFile([
      { name: 'Scripts', extensions: ['bat', 'cmd', 'ps1', 'sh'] },
    ]);
    if (file) await onUpdate({ postprocessScriptPath: file });
  };

  const handleExport = async () => {
    const res = await window.downbieAPI.exportBackup();
    if (res.ok && res.filePath) {
      onNotice(`已匯出設定備份至 ${res.filePath}`);
    } else if (res.error) {
      onNotice(`匯出失敗：${res.error}`);
    }
  };

  const handleImport = async () => {
    const res = await window.downbieAPI.importBackup();
    if (res.ok && res.message) {
      onNotice(res.message);
    } else if (res.error) {
      onNotice(`匯入失敗：${res.error}`);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ maxWidth: 740 }} onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <span>偏好設定</span>
          <button onClick={onClose} style={{ padding: 4 }}>
            <X size={16} />
          </button>
        </div>

        <div style={{ display: 'flex', gap: 6, padding: '10px 16px', borderBottom: '1px solid var(--border-subtle)' }}>
          {(
            [
              ['general', '一般'],
              ['tools', '核心工具'],
              ['performance', '效能與緩衝'],
              ['postprocess', '後製與腳本'],
              ['mcp', 'AI 代理 (MCP)'],
            ] as Array<[SettingsTab, string]>
          ).map(([id, label]) => (
            <button
              key={id}
              className={`tab-btn ${tab === id ? 'active' : ''}`}
              onClick={() => setTab(id)}
            >
              {label}
            </button>
          ))}
        </div>

        <div className="modal-body">
          {tab === 'general' && (
            <>
              <div className="form-row">
                <div className="form-label">
                  <span>下載輸出資料夾</span>
                  <span className="form-hint">{settings.outputDirectoryPath}</span>
                </div>
                <button onClick={handleBrowseOutput}>選擇資料夾…</button>
              </div>

              <div className="form-row">
                <label>同時下載上限 (1–10)</label>
                <input
                  type="number"
                  min={1}
                  max={10}
                  value={settings.maxConcurrentDownloads}
                  onChange={(e) => onUpdate({ maxConcurrentDownloads: Number(e.target.value) })}
                  style={{ width: 80 }}
                />
              </div>

              <div className="form-row">
                <label>預設畫質</label>
                <select
                  value={settings.defaultQuality}
                  onChange={(e) => onUpdate({ defaultQuality: e.target.value as QualityPreset })}
                >
                  <option value="best">最高畫質（含 4K/8K）</option>
                  <option value="2160">4K UHD (2160p)</option>
                  <option value="1080">Full HD (1080p)</option>
                  <option value="720">HD (720p)</option>
                  <option value="audio">僅音訊</option>
                </select>
              </div>

              <div className="form-row">
                <label>預設純音訊格式</label>
                <select
                  value={settings.defaultAudioFormat}
                  onChange={(e) => onUpdate({ defaultAudioFormat: e.target.value as AudioFormat })}
                >
                  <option value="mp3">MP3</option>
                  <option value="m4a">M4A</option>
                  <option value="flac">FLAC</option>
                </select>
              </div>

              <div className="form-row">
                <label>預設字幕模式</label>
                <select
                  value={settings.defaultSubtitleMode}
                  onChange={(e) => onUpdate({ defaultSubtitleMode: e.target.value as SubtitleMode })}
                >
                  <option value="none">不下載字幕</option>
                  <option value="separateSRT">獨立 .srt 字幕檔</option>
                  <option value="embed">內嵌軟字幕</option>
                </select>
              </div>

              <div className="form-row">
                <label>字幕語系（逗號分隔）</label>
                <input
                  type="text"
                  value={settings.subtitleLanguages}
                  onChange={(e) => onUpdate({ subtitleLanguages: e.target.value })}
                  style={{ width: 240 }}
                />
              </div>

              <div className="form-row">
                <label>顯示於系統匣 (System Tray)</label>
                <input
                  type="checkbox"
                  checked={settings.showInSystemTray}
                  onChange={(e) => onUpdate({ showInSystemTray: e.target.checked })}
                />
              </div>

              <div className="form-row">
                <label>關閉視窗時最小化到系統匣</label>
                <input
                  type="checkbox"
                  checked={settings.minimizeToTrayOnClose}
                  onChange={(e) => onUpdate({ minimizeToTrayOnClose: e.target.checked })}
                />
              </div>

              <div className="form-row">
                <label>下載完成時顯示 Windows 通知</label>
                <input
                  type="checkbox"
                  checked={settings.notifyOnComplete}
                  onChange={(e) => onUpdate({ notifyOnComplete: e.target.checked })}
                />
              </div>

              <div className="form-row">
                <label>UGE 內建瀏覽器預設靜音</label>
                <input
                  type="checkbox"
                  checked={settings.ugeDefaultMuted}
                  onChange={(e) => onUpdate({ ugeDefaultMuted: e.target.checked })}
                />
              </div>

              <div className="form-row" style={{ paddingTop: 8, borderTop: '1px solid var(--border-subtle)' }}>
                <div className="form-label">
                  <span>設定、書籤與歷史紀錄備份</span>
                  <span className="form-hint">可匯出或匯入 JSON 備份檔</span>
                </div>
                <div style={{ display: 'flex', gap: 8 }}>
                  <button onClick={handleExport}>匯出 JSON</button>
                  <button onClick={handleImport}>匯入還原</button>
                </div>
              </div>
            </>
          )}

          {tab === 'tools' && (
            <>
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <span className="form-hint">Windows 11 可透過 winget / scoop / chocolatey 安裝 yt-dlp、ffmpeg、aria2</span>
                <button onClick={() => void onRefreshTools()}>
                  <RefreshCw size={14} /> 重新偵測
                </button>
              </div>

              <div className="card">
                <div className="form-row">
                  <strong>yt-dlp</strong>
                  <span className={`badge ${toolStatus.ytDlp.isAvailable ? 'success' : 'danger'}`}>
                    {toolStatus.ytDlp.isAvailable ? `v${toolStatus.ytDlp.version || 'OK'}` : '未安裝'}
                  </span>
                </div>
                <div className="form-hint">{toolStatus.ytDlp.path || '未偵測到 yt-dlp.exe'}</div>
                <input
                  type="text"
                  placeholder="自訂 yt-dlp.exe 路徑（留空自動偵測）"
                  value={settings.customYtDlpPath}
                  onChange={(e) => onUpdate({ customYtDlpPath: e.target.value })}
                />
              </div>

              <div className="card">
                <div className="form-row">
                  <strong>FFmpeg</strong>
                  <span className={`badge ${toolStatus.ffmpeg.isAvailable ? 'success' : 'danger'}`}>
                    {toolStatus.ffmpeg.isAvailable ? `v${toolStatus.ffmpeg.version || 'OK'}` : '未安裝'}
                  </span>
                </div>
                <div className="form-hint">{toolStatus.ffmpeg.path || '未偵測到 ffmpeg.exe'}</div>
                <input
                  type="text"
                  placeholder="自訂 ffmpeg.exe 路徑（留空自動偵測）"
                  value={settings.customFFmpegPath}
                  onChange={(e) => onUpdate({ customFFmpegPath: e.target.value })}
                />
              </div>

              <div className="card">
                <div className="form-row">
                  <strong>aria2c</strong>
                  <span className={`badge ${toolStatus.aria2c.isAvailable ? 'success' : 'danger'}`}>
                    {toolStatus.aria2c.isAvailable ? `v${toolStatus.aria2c.version || 'OK'}` : '未安裝'}
                  </span>
                </div>
                <div className="form-hint">{toolStatus.aria2c.path || '未偵測到 aria2c.exe'}</div>
                <input
                  type="text"
                  placeholder="自訂 aria2c.exe 路徑（留空自動偵測）"
                  value={settings.customAria2cPath}
                  onChange={(e) => onUpdate({ customAria2cPath: e.target.value })}
                />
              </div>
            </>
          )}

          {tab === 'performance' && (
            <>
              <div className="form-row">
                <label>啟用 aria2c 單檔多連線加速</label>
                <input
                  type="checkbox"
                  checked={settings.enableAria2Acceleration}
                  onChange={(e) => onUpdate({ enableAria2Acceleration: e.target.checked })}
                />
              </div>

              <div className="form-row">
                <label>aria2c 連線數 (1–16)</label>
                <input
                  type="number"
                  min={1}
                  max={16}
                  value={settings.aria2Connections}
                  onChange={(e) => onUpdate({ aria2Connections: Number(e.target.value) })}
                  style={{ width: 80 }}
                />
              </div>

              <div className="form-row">
                <label>HLS/DASH 分片併發數 (1–16)</label>
                <input
                  type="number"
                  min={1}
                  max={16}
                  value={settings.concurrentFragments}
                  onChange={(e) => onUpdate({ concurrentFragments: Number(e.target.value) })}
                  style={{ width: 80 }}
                />
              </div>

              <div className="form-row">
                <label>寫入緩衝區大小 (MB)</label>
                <select
                  value={settings.downloadBufferSizeMB}
                  onChange={(e) => onUpdate({ downloadBufferSizeMB: Number(e.target.value) })}
                >
                  <option value={1}>1 MB</option>
                  <option value={4}>4 MB</option>
                  <option value={16}>16 MB</option>
                  <option value={64}>64 MB</option>
                </select>
              </div>

              <div className="form-row">
                <label>減少磁碟時間戳記寫入 (--no-mtime)</label>
                <input
                  type="checkbox"
                  checked={settings.minimizeDiskMetadataWrites}
                  onChange={(e) => onUpdate({ minimizeDiskMetadataWrites: e.target.checked })}
                />
              </div>

              <div className="form-row">
                <div className="form-label">
                  <span>自訂暫存資料夾（如 ImDisk / RAM Disk 磁碟機）</span>
                  <span className="form-hint">{settings.customTempDirPath || '未設定'}</span>
                </div>
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <input
                    type="checkbox"
                    checked={settings.enableCustomTempDir}
                    onChange={(e) => onUpdate({ enableCustomTempDir: e.target.checked })}
                  />
                  <button onClick={handleBrowseTemp}>選擇…</button>
                </div>
              </div>
            </>
          )}

          {tab === 'postprocess' && (
            <>
              <div className="form-row">
                <label>預設封裝 / 轉碼模式</label>
                <select
                  value={settings.defaultPostprocess}
                  onChange={(e) => onUpdate({ defaultPostprocess: e.target.value as PostprocessMode })}
                >
                  <option value="remuxMP4">智慧無損封裝 MP4</option>
                  <option value="hwMP4">相容 MP4 轉碼（NVENC / QSV / AMF 硬體加速）</option>
                  <option value="original">保留原始格式</option>
                </select>
              </div>

              <div className="form-row">
                <label>下載完成後執行自訂後製腳本</label>
                <input
                  type="checkbox"
                  checked={settings.enablePostprocessScript}
                  onChange={(e) => onUpdate({ enablePostprocessScript: e.target.checked })}
                />
              </div>

              <div className="form-row">
                <div className="form-label">
                  <span>腳本路徑 (.bat / .cmd / .ps1)</span>
                  <span className="form-hint">
                    自動傳入 DOWNBIE_FILE、DOWNBIE_URL、DOWNBIE_DIR，支援 stdout Downbie_progress(0.75, "...")
                  </span>
                </div>
                <button onClick={handleBrowseScript}>選擇腳本…</button>
              </div>
              <input
                type="text"
                value={settings.postprocessScriptPath}
                onChange={(e) => onUpdate({ postprocessScriptPath: e.target.value })}
                placeholder="例如 C:\Scripts\postprocess.ps1"
              />
            </>
          )}

          {tab === 'mcp' && (
            <>
              <div className="form-row">
                <div className="form-label">
                  <span>啟用本地端 MCP 伺服器 (127.0.0.1)</span>
                  <span className="form-hint">開放 downbie_check_url / add_download / list_downloads / list_history</span>
                </div>
                <input
                  type="checkbox"
                  checked={settings.enableMCPServer}
                  onChange={(e) => onUpdate({ enableMCPServer: e.target.checked })}
                />
              </div>

              <div className="form-row">
                <label>監聽連接埠 (Port)</label>
                <input
                  type="number"
                  min={1024}
                  max={65535}
                  value={settings.mcpPort}
                  onChange={(e) => onUpdate({ mcpPort: Number(e.target.value) })}
                  style={{ width: 100 }}
                />
              </div>

              {mcpStatus && (
                <div className="card">
                  <div className="form-row">
                    <span>狀態</span>
                    <span className={`badge ${mcpStatus.isRunning ? 'success' : ''}`}>
                      {mcpStatus.isRunning ? '運行中' : '已停止'}
                    </span>
                  </div>
                  <div className="form-hint">Endpoint: {mcpStatus.endpoint}</div>
                  {mcpStatus.lastError && <div style={{ color: '#fca5a5' }}>{mcpStatus.lastError}</div>}
                </div>
              )}
            </>
          )}
        </div>

        <div className="modal-footer">
          <button className="primary" onClick={onClose}>
            完成
          </button>
        </div>
      </div>
    </div>
  );
};
