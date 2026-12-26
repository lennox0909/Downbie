import React, { useState } from 'react';
import { X } from 'lucide-react';
import {
  AppSettings,
  AudioFormat,
  DownloadOptions,
  PostprocessMode,
  QualityPreset,
  SubtitleMode,
} from '../types';

interface Props {
  settings: AppSettings;
  onClose: () => void;
  onSubmit: (text: string, overrides: Partial<DownloadOptions>) => void;
}

export const AddDownloadModal: React.FC<Props> = ({ settings, onClose, onSubmit }) => {
  const [text, setText] = useState('');
  const [quality, setQuality] = useState<QualityPreset>(settings.defaultQuality);
  const [audioFormat, setAudioFormat] = useState<AudioFormat>(settings.defaultAudioFormat);
  const [subtitleMode, setSubtitleMode] = useState<SubtitleMode>(settings.defaultSubtitleMode);
  const [postprocess, setPostprocess] = useState<PostprocessMode>(settings.defaultPostprocess);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!text.trim()) return;
    onSubmit(text, { quality, audioFormat, subtitleMode, postprocess });
    onClose();
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" onClick={(e) => e.stopPropagation()}>
        <div className="modal-header">
          <span>新增下載網址（支援多筆批次輸入）</span>
          <button onClick={onClose} style={{ padding: 4 }}>
            <X size={16} />
          </button>
        </div>

        <form onSubmit={handleSubmit}>
          <div className="modal-body">
            <textarea
              rows={5}
              autoFocus
              placeholder="貼上一個或多個影片網址（每行一個或空白分隔）…"
              value={text}
              onChange={(e) => setText(e.target.value)}
              style={{ width: '100%', resize: 'vertical' }}
            />

            <div className="form-row">
              <label>畫質 / 格式</label>
              <select value={quality} onChange={(e) => setQuality(e.target.value as QualityPreset)}>
                <option value="best">最高畫質（含 4K/8K）</option>
                <option value="2160">4K UHD (2160p)</option>
                <option value="1080">Full HD (1080p)</option>
                <option value="720">HD (720p)</option>
                <option value="audio">僅音訊</option>
              </select>
            </div>

            {quality === 'audio' ? (
              <div className="form-row">
                <label>音訊格式</label>
                <select value={audioFormat} onChange={(e) => setAudioFormat(e.target.value as AudioFormat)}>
                  <option value="mp3">MP3</option>
                  <option value="m4a">M4A</option>
                  <option value="flac">FLAC</option>
                </select>
              </div>
            ) : (
              <div className="form-row">
                <label>封裝 / 轉碼</label>
                <select value={postprocess} onChange={(e) => setPostprocess(e.target.value as PostprocessMode)}>
                  <option value="remuxMP4">智慧無損封裝 MP4</option>
                  <option value="hwMP4">相容 MP4 轉碼（NVENC / QSV / AMF 硬體加速）</option>
                  <option value="original">保留原始格式</option>
                </select>
              </div>
            )}

            <div className="form-row">
              <label>字幕處理</label>
              <select value={subtitleMode} onChange={(e) => setSubtitleMode(e.target.value as SubtitleMode)}>
                <option value="none">不下載字幕</option>
                <option value="separateSRT">獨立 .srt 字幕檔</option>
                <option value="embed">內嵌軟字幕</option>
              </select>
            </div>
          </div>

          <div className="modal-footer">
            <button type="button" onClick={onClose}>
              取消
            </button>
            <button type="submit" className="primary" disabled={!text.trim()}>
              加入下載佇列
            </button>
          </div>
        </form>
      </div>
    </div>
  );
};
