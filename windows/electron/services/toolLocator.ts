import { execFile } from 'node:child_process';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { ToolEnvironmentStatus, ToolInfo } from '../models/types';

const isWindows = process.platform === 'win32';

function getWindowsSearchDirs(): string[] {
  const localAppData = process.env.LOCALAPPDATA || '';
  const programData = process.env.ProgramData || 'C:\\ProgramData';
  const userProfile = process.env.USERPROFILE || '';
  const programFiles = process.env.ProgramFiles || 'C:\\Program Files';

  const dirs = [
    path.join(process.resourcesPath || '', 'bin'),
    localAppData ? path.join(localAppData, 'Microsoft', 'WinGet', 'Links') : '',
    path.join(programData, 'chocolatey', 'bin'),
    userProfile ? path.join(userProfile, 'scoop', 'shims') : '',
    userProfile ? path.join(userProfile, 'bin') : '',
    path.join(programFiles, 'ffmpeg', 'bin'),
    path.join(programFiles, 'yt-dlp'),
    path.join(programFiles, 'aria2'),
  ];
  return dirs.filter(Boolean);
}

function getPosixSearchDirs(): string[] {
  const home = process.env.HOME || '';
  return [
    path.join(process.resourcesPath || '', 'bin'),
    '/opt/homebrew/bin',
    '/usr/local/bin',
    '/usr/bin',
    home ? path.join(home, '.local', 'bin') : '',
    home ? path.join(home, 'bin') : '',
  ].filter(Boolean);
}

function isExecutable(filePath: string): boolean {
  try {
    if (!fs.existsSync(filePath)) return false;
    const stat = fs.statSync(filePath);
    if (!stat.isFile()) return false;
    if (isWindows) {
      return /\.(exe|cmd|bat)$/i.test(filePath);
    }
    fs.accessSync(filePath, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

export function locateBinary(name: string, customPath = ''): string | undefined {
  const trimmed = customPath.trim();
  if (trimmed) {
    if (isExecutable(trimmed)) {
      return trimmed;
    }
  }

  const candidates = isWindows ? [`${name}.exe`, name] : [name];
  const searchDirs = isWindows ? getWindowsSearchDirs() : getPosixSearchDirs();

  for (const dir of searchDirs) {
    for (const file of candidates) {
      const full = path.join(dir, file);
      if (isExecutable(full)) return full;
    }
  }

  const envPath = process.env.PATH || '';
  const sep = isWindows ? ';' : ':';
  for (const dir of envPath.split(sep).filter(Boolean)) {
    for (const file of candidates) {
      const full = path.join(dir, file);
      if (isExecutable(full)) return full;
    }
  }

  return undefined;
}

function readFirstLineOutput(executable: string, args: string[]): Promise<string | undefined> {
  return new Promise((resolve) => {
    execFile(executable, args, { timeout: 8000 }, (err, stdout) => {
      if (err && !stdout) {
        resolve(undefined);
        return;
      }
      const line = stdout
        .split(/\r?\n/)
        .map((s) => s.trim())
        .find(Boolean);
      resolve(line);
    });
  });
}

export async function inspectToolEnvironment(
  customYtDlp = '',
  customFFmpeg = '',
  customAria2c = ''
): Promise<ToolEnvironmentStatus> {
  const ytDlpPath = locateBinary('yt-dlp', customYtDlp);
  const ffmpegPath = locateBinary('ffmpeg', customFFmpeg);
  const aria2cPath = locateBinary('aria2c', customAria2c);

  const [ytVersion, ffRawVersion, ariaRawVersion] = await Promise.all([
    ytDlpPath ? readFirstLineOutput(ytDlpPath, ['--version']) : Promise.resolve(undefined),
    ffmpegPath ? readFirstLineOutput(ffmpegPath, ['-version']) : Promise.resolve(undefined),
    aria2cPath ? readFirstLineOutput(aria2cPath, ['--version']) : Promise.resolve(undefined),
  ]);

  let ffVersion = ffRawVersion;
  if (ffRawVersion) {
    const parts = ffRawVersion.split(/\s+/);
    if (parts.length >= 3 && parts[0] === 'ffmpeg' && parts[1] === 'version') {
      ffVersion = parts[2];
    }
  }

  let ariaVersion = ariaRawVersion;
  if (ariaRawVersion) {
    const parts = ariaRawVersion.split(/\s+/);
    if (parts.length >= 3 && parts[0] === 'aria2' && parts[1] === 'version') {
      ariaVersion = parts[2];
    }
  }

  const ytDlp: ToolInfo = {
    name: 'yt-dlp',
    path: ytDlpPath,
    version: ytVersion,
    isAvailable: Boolean(ytDlpPath),
  };
  const ffmpeg: ToolInfo = {
    name: 'ffmpeg',
    path: ffmpegPath,
    version: ffVersion,
    isAvailable: Boolean(ffmpegPath),
  };
  const aria2c: ToolInfo = {
    name: 'aria2c',
    path: aria2cPath,
    version: ariaVersion,
    isAvailable: Boolean(aria2cPath),
  };

  return {
    ytDlp,
    ffmpeg,
    aria2c,
    isReadyForDownload: ytDlp.isAvailable,
  };
}
