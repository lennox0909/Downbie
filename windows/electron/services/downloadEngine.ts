import { ChildProcess, execFile, spawn } from 'node:child_process';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { DownloadOptions, DownloadStatus } from '../models/types';
import { parseAria2Progress, resolvePreferredTitle, sanitizeFilename } from '../utils/format';

export interface VideoMetadata {
  title?: string;
  uploader?: string;
  duration?: number;
  thumbnailURL?: string;
  extractor?: string;
  webpageURL?: string;
  mediaURL?: string;
}

export type DownloadEvent =
  | { type: 'stageChanged'; status: DownloadStatus }
  | { type: 'metadataLoaded'; metadata: VideoMetadata }
  | { type: 'progress'; fraction: number; speed: string; eta: string }
  | { type: 'detail'; message: string }
  | { type: 'outputFile'; filePath: string };

function killProcessTree(proc: ChildProcess): void {
  const pid = proc.pid;
  if (!pid) return;
  if (process.platform === 'win32') {
    execFile('taskkill', ['/pid', String(pid), '/T', '/F'], () => {});
  } else {
    try {
      proc.kill('SIGTERM');
    } catch {
      // ignore
    }
  }
}

export class DownloadEngine {
  private activeProcesses = new Map<string, ChildProcess>();
  private cancelledIds = new Set<string>();

  cancel(id: string): void {
    this.cancelledIds.add(id);
    const proc = this.activeProcesses.get(id);
    if (proc) {
      killProcessTree(proc);
      this.activeProcesses.delete(id);
    }
  }

  terminateAllSync(): void {
    for (const [, proc] of this.activeProcesses) {
      killProcessTree(proc);
    }
    this.activeProcesses.clear();
  }

  async executeDownload(
    id: string,
    url: string,
    options: DownloadOptions,
    ytDlpPath: string,
    ffmpegPath: string | undefined,
    aria2cPath: string | undefined,
    onEvent: (event: DownloadEvent) => void
  ): Promise<string | undefined> {
    this.cancelledIds.delete(id);
    fs.mkdirSync(options.outputDirectory, { recursive: true });

    // 1. Fetch metadata
    onEvent({ type: 'stageChanged', status: { kind: 'fetchingMetadata' } });
    const metadata = await this.fetchMetadata(id, url, options, ytDlpPath);
    const resolvedTitle = resolvePreferredTitle(
      metadata?.title,
      metadata?.extractor,
      url,
      options.suggestedTitle
    );

    if (metadata || resolvedTitle) {
      onEvent({
        type: 'metadataLoaded',
        metadata: {
          ...metadata,
          title: resolvedTitle ?? metadata?.title,
        },
      });
    }

    if (this.cancelledIds.has(id)) {
      throw new Error('已取消');
    }

    // 2. Run yt-dlp download
    onEvent({ type: 'stageChanged', status: { kind: 'downloading' } });
    const args = this.buildYtDlpArguments(url, options, ffmpegPath, aria2cPath, resolvedTitle);
    let capturedFilePath: string | undefined;

    const result = await this.runProcessStreaming(id, ytDlpPath, args, (line) => {
      if (line.startsWith('DOWNBIE|')) {
        const parts = line.split('|');
        if (parts.length >= 5) {
          const percentStr = parts[1].replace(/%/g, '').trim();
          const speed = parts[2].trim();
          const eta = parts[3].trim();
          const status = parts[4].trim();

          let fraction: number | undefined;
          const pct = Number.parseFloat(percentStr);
          if (!Number.isNaN(pct)) {
            fraction = Math.min(Math.max(pct / 100, 0), 1);
          } else if (parts.length >= 7) {
            const fragIdx = Number.parseFloat(parts[5].trim());
            const fragCount = Number.parseFloat(parts[6].trim());
            if (!Number.isNaN(fragIdx) && !Number.isNaN(fragCount) && fragCount > 0) {
              fraction = Math.min(Math.max(fragIdx / fragCount, 0), 1);
            }
          }

          if (status === 'downloading') {
            onEvent({ type: 'stageChanged', status: { kind: 'downloading' } });
          } else if (status === 'finished') {
            onEvent({ type: 'progress', fraction: 1, speed: '', eta: '' });
            onEvent({ type: 'stageChanged', status: { kind: 'postprocessing' } });
          }

          if (fraction !== undefined) {
            const cleanSpeed = speed === 'Unknown B/s' || speed === 'NA' || speed === 'N/A' ? '' : speed;
            const cleanEta = eta === 'Unknown' || eta === 'NA' || eta === 'N/A' ? '' : eta;
            onEvent({ type: 'progress', fraction, speed: cleanSpeed, eta: cleanEta });
          }
        }
      } else {
        const ariaProgress = parseAria2Progress(line);
        if (ariaProgress) {
          onEvent({ type: 'stageChanged', status: { kind: 'downloading' } });
          onEvent({
            type: 'progress',
            fraction: ariaProgress.fraction,
            speed: ariaProgress.speed,
            eta: ariaProgress.eta,
          });
        } else if (line.startsWith('DOWNBIE_FILE|')) {
          const filePath = line.slice('DOWNBIE_FILE|'.length).trim();
          if (filePath) {
            capturedFilePath = filePath;
            onEvent({ type: 'outputFile', filePath });
          }
        } else if (
          line.includes('[Merger]') ||
          line.includes('[VideoRemuxer]') ||
          line.includes('[ExtractAudio]') ||
          line.includes('[EmbedSubtitle]')
        ) {
          onEvent({ type: 'stageChanged', status: { kind: 'postprocessing' } });
          onEvent({ type: 'detail', message: line });
        }
      }
    });

    if (this.cancelledIds.has(id)) {
      throw new Error('已取消');
    }

    if (result.exitCode !== 0) {
      throw new Error(result.lastErrorLine || `下載程序結束異常（代碼 ${result.exitCode}）`);
    }

    let finalFilePath = capturedFilePath;

    // 3. Optional Windows Hardware-Accelerated H.264 MP4 transcoding
    if (
      options.quality !== 'audio' &&
      options.postprocess === 'hwMP4' &&
      ffmpegPath &&
      finalFilePath &&
      fs.existsSync(finalFilePath)
    ) {
      onEvent({ type: 'stageChanged', status: { kind: 'postprocessing' } });
      onEvent({ type: 'detail', message: '正在使用硬體加速轉檔為相容 MP4…' });
      finalFilePath = await this.transcodeHardwareMP4(id, finalFilePath, ffmpegPath);
      onEvent({ type: 'outputFile', filePath: finalFilePath });
    }

    // 4. Optional custom postprocessing script with Downbie_progress protocol
    if (options.postprocessScriptPath && finalFilePath && fs.existsSync(finalFilePath)) {
      onEvent({ type: 'stageChanged', status: { kind: 'postprocessing' } });
      onEvent({ type: 'detail', message: '執行自訂後製腳本…' });
      await this.runCustomPostprocessScript(id, options.postprocessScriptPath, finalFilePath, url, onEvent);
    }

    return finalFilePath;
  }

  buildYtDlpArguments(
    url: string,
    options: DownloadOptions,
    ffmpegPath: string | undefined,
    aria2cPath: string | undefined,
    preferredFilenameTitle: string | undefined
  ): string[] {
    let outputTemplate = '%(title).180B.%(ext)s';
    if (preferredFilenameTitle) {
      const sanitized = sanitizeFilename(preferredFilenameTitle);
      if (sanitized) {
        outputTemplate = `${sanitized.replace(/%/g, '%%')}.%(ext)s`;
      }
    }

    const bufferMB = Math.max(1, options.bufferSizeMB ?? 16);
    const fragments = Math.max(1, Math.min(16, options.concurrentFragments ?? 4));

    const args: string[] = [
      '--continue',
      '--part',
      '--buffer-size',
      `${bufferMB}M`,
      '-N',
      String(fragments),
      '--progress',
      '--progress-delta',
      '0.2',
      '--newline',
      '--no-colors',
      '--no-playlist',
      '--progress-template',
      'download:DOWNBIE|%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s|%(progress.status)s|%(progress.fragment_index)s|%(progress.fragment_count)s',
      '--print',
      'after_move:DOWNBIE_FILE|%(filepath)s',
      '-P',
      options.outputDirectory,
      '-o',
      outputTemplate,
    ];

    if (options.tempDirectory) {
      args.push('-P', `temp:${options.tempDirectory}`);
    }

    if (options.minimizeDiskMetadataWrites ?? true) {
      args.push('--no-mtime');
    }

    if (options.enableAria2Acceleration && aria2cPath) {
      const conn = Math.max(1, Math.min(16, options.aria2Connections ?? 16));
      const cacheMB = Math.max(16, Math.min(128, bufferMB * 2));
      args.push(
        '--downloader',
        `http,https:${aria2cPath}`,
        '--downloader-args',
        `aria2c:-x ${conn} -s ${conn} -k 1M --disk-cache=${cacheMB}M --file-allocation=none --summary-interval=1 --console-log-level=warn`
      );
    }

    if (ffmpegPath) {
      args.push('--ffmpeg-location', path.dirname(ffmpegPath));
    }

    if (options.refererURL) {
      args.push('--referer', options.refererURL);
    }
    if (options.userAgent) {
      args.push('--user-agent', options.userAgent);
    }
    if (options.cookiesFilePath && fs.existsSync(options.cookiesFilePath)) {
      args.push('--cookies', options.cookiesFilePath);
    }

    switch (options.quality) {
      case 'best':
        args.push('-f', 'bv*+ba/b');
        break;
      case '2160':
        args.push('-f', 'bv*[height<=2160]+ba/b[height<=2160]/bv*+ba/b');
        break;
      case '1080':
        args.push('-f', 'bv*[height<=1080]+ba/b[height<=1080]/bv*+ba/b');
        break;
      case '720':
        args.push('-f', 'bv*[height<=720]+ba/b[height<=720]/bv*+ba/b');
        break;
      case 'audio':
        args.push('-x', '--audio-format', options.audioFormat, '--audio-quality', '0');
        break;
    }

    if (options.quality !== 'audio') {
      if (options.postprocess === 'remuxMP4') {
        args.push('--merge-output-format', 'mp4', '--remux-video', 'mp4');
      } else if (options.postprocess === 'hwMP4') {
        args.push('--merge-output-format', 'mp4');
      }
    }

    if (options.subtitleMode === 'separateSRT') {
      args.push(
        '--write-subs',
        '--write-auto-subs',
        '--sub-langs',
        options.subtitleLanguages,
        '--convert-subs',
        'srt'
      );
    } else if (options.subtitleMode === 'embed') {
      args.push(
        '--write-subs',
        '--write-auto-subs',
        '--sub-langs',
        options.subtitleLanguages,
        '--convert-subs',
        'srt',
        '--embed-subs'
      );
    }

    args.push(url);
    return args;
  }

  private async fetchMetadata(
    id: string,
    url: string,
    options: DownloadOptions,
    ytDlpPath: string
  ): Promise<VideoMetadata | undefined> {
    const args = ['--dump-single-json', '--no-download', '--no-playlist', '--no-warnings', '--skip-download'];
    if (options.refererURL) args.push('--referer', options.refererURL);
    if (options.userAgent) args.push('--user-agent', options.userAgent);
    if (options.cookiesFilePath && fs.existsSync(options.cookiesFilePath)) {
      args.push('--cookies', options.cookiesFilePath);
    }
    args.push(url);

    const output = await this.runProcessCapture(id, ytDlpPath, args);
    if (!output) return undefined;

    try {
      const json = JSON.parse(output) as Record<string, unknown>;
      return {
        title: typeof json.title === 'string' ? json.title : undefined,
        uploader:
          (typeof json.uploader === 'string' && json.uploader) ||
          (typeof json.channel === 'string' && json.channel) ||
          undefined,
        duration: typeof json.duration === 'number' ? json.duration : undefined,
        thumbnailURL: typeof json.thumbnail === 'string' ? json.thumbnail : undefined,
        extractor:
          (typeof json.extractor_key === 'string' && json.extractor_key) ||
          (typeof json.extractor === 'string' && json.extractor) ||
          undefined,
        webpageURL: typeof json.webpage_url === 'string' ? json.webpage_url : undefined,
        mediaURL:
          (typeof json.manifest_url === 'string' && json.manifest_url) ||
          (typeof json.url === 'string' && json.url) ||
          undefined,
      };
    } catch {
      return undefined;
    }
  }

  private async transcodeHardwareMP4(id: string, inputPath: string, ffmpegPath: string): Promise<string> {
    const dir = path.dirname(inputPath);
    const base = path.basename(inputPath, path.extname(inputPath));
    const tempOut = path.join(dir, `${base}.hwtmp.mp4`);
    const finalOut = path.join(dir, `${base}.mp4`);

    const encoders =
      process.platform === 'win32'
        ? ['h264_nvenc', 'h264_qsv', 'h264_amf', 'libx264']
        : ['h264_videotoolbox', 'libx264'];

    let succeeded = false;
    let lastError = 'FFmpeg 轉檔失敗';

    for (const encoder of encoders) {
      if (this.cancelledIds.has(id)) throw new Error('已取消');
      const args = [
        '-y',
        '-i',
        inputPath,
        '-c:v',
        encoder,
        '-b:v',
        '8M',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        tempOut,
      ];
      const res = await this.runProcessStreaming(id, ffmpegPath, args, () => {});
      if (res.exitCode === 0 && fs.existsSync(tempOut)) {
        succeeded = true;
        break;
      }
      lastError = res.lastErrorLine || lastError;
      try {
        if (fs.existsSync(tempOut)) fs.unlinkSync(tempOut);
      } catch {
        // ignore
      }
    }

    if (!succeeded) {
      throw new Error(lastError);
    }

    if (path.resolve(inputPath) !== path.resolve(finalOut) && fs.existsSync(inputPath)) {
      fs.unlinkSync(inputPath);
    }
    if (fs.existsSync(finalOut)) {
      fs.unlinkSync(finalOut);
    }
    fs.renameSync(tempOut, finalOut);
    return finalOut;
  }

  private async runCustomPostprocessScript(
    id: string,
    scriptPath: string,
    outputFile: string,
    sourceURL: string,
    onEvent: (event: DownloadEvent) => void
  ): Promise<void> {
    const ext = path.extname(scriptPath).toLowerCase();
    let command = scriptPath;
    let args: string[] = [outputFile];

    if (process.platform === 'win32') {
      if (ext === '.ps1') {
        command = 'powershell.exe';
        args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath, outputFile];
      } else if (ext === '.bat' || ext === '.cmd') {
        command = 'cmd.exe';
        args = ['/c', scriptPath, outputFile];
      }
    } else if (ext === '.sh' || ext === '.zsh') {
      command = '/bin/bash';
      args = [scriptPath, outputFile];
    }

    const env = {
      ...process.env,
      DOWNBIE_FILE: outputFile,
      DOWNBIE_URL: sourceURL,
      DOWNBIE_DIR: path.dirname(outputFile),
    };

    const res = await this.runProcessStreaming(
      id,
      command,
      args,
      (line) => {
        const match = line.match(/Downbie_progress\(\s*([0-9.]+)\s*(?:,\s*"([^"]*)")?\s*\)/i);
        if (match) {
          const val = Number.parseFloat(match[1]);
          if (!Number.isNaN(val)) {
            onEvent({
              type: 'progress',
              fraction: Math.min(Math.max(val, 0), 1),
              speed: '',
              eta: '',
            });
          }
          if (match[2]) {
            onEvent({ type: 'detail', message: match[2] });
          }
        }
      },
      env
    );

    if (res.exitCode !== 0 && !this.cancelledIds.has(id)) {
      throw new Error(res.lastErrorLine || `自訂後製腳本失敗（代碼 ${res.exitCode}）`);
    }
  }

  private runProcessCapture(id: string, executable: string, args: string[]): Promise<string | undefined> {
    return new Promise((resolve) => {
      const proc = spawn(executable, args, { windowsHide: true });
      this.activeProcesses.set(id, proc);

      let stdout = '';
      proc.stdout?.on('data', (chunk: Buffer) => {
        stdout += chunk.toString('utf-8');
      });

      proc.on('close', (code) => {
        this.activeProcesses.delete(id);
        resolve(code === 0 ? stdout : undefined);
      });

      proc.on('error', () => {
        this.activeProcesses.delete(id);
        resolve(undefined);
      });
    });
  }

  private runProcessStreaming(
    id: string,
    executable: string,
    args: string[],
    onLine: (line: string) => void,
    customEnv?: NodeJS.ProcessEnv
  ): Promise<{ exitCode: number; lastErrorLine: string }> {
    return new Promise((resolve) => {
      const proc = spawn(executable, args, {
        windowsHide: true,
        env: customEnv ?? process.env,
      });
      this.activeProcesses.set(id, proc);

      let lastErrorLine = '';
      let buffer = '';

      const handleChunk = (chunk: Buffer, isErr: boolean) => {
        buffer += chunk.toString('utf-8');
        const lines = buffer.split(/\r?\n|\r/);
        buffer = lines.pop() ?? '';
        for (const raw of lines) {
          const line = raw.trim();
          if (!line) continue;
          if (isErr && (line.includes('ERROR:') || !lastErrorLine)) {
            lastErrorLine = line;
          }
          onLine(line);
        }
      };

      proc.stdout?.on('data', (c: Buffer) => handleChunk(c, false));
      proc.stderr?.on('data', (c: Buffer) => handleChunk(c, true));

      proc.on('close', (code) => {
        if (buffer.trim()) {
          onLine(buffer.trim());
        }
        this.activeProcesses.delete(id);
        resolve({ exitCode: code ?? 1, lastErrorLine });
      });

      proc.on('error', (err) => {
        this.activeProcesses.delete(id);
        resolve({ exitCode: 1, lastErrorLine: err.message });
      });
    });
  }
}
