import { execFile } from 'node:child_process';
import { SearchPlatform, SearchResultItem, URLInspectionResult } from '../models/types';

function runCapture(executable: string, args: string[]): Promise<string> {
  return new Promise((resolve, reject) => {
    execFile(executable, args, { maxBuffer: 20 * 1024 * 1024, timeout: 60000 }, (err, stdout, stderr) => {
      if (err) {
        reject(new Error((stderr || err.message || '搜尋失敗').trim()));
        return;
      }
      resolve(stdout);
    });
  });
}

export async function searchVideos(
  query: string,
  platform: SearchPlatform,
  ytDlpPath: string
): Promise<SearchResultItem[]> {
  const trimmed = query.trim();
  if (!trimmed) return [];

  const searchTarget = `${platform}:${trimmed}`;
  const args = [
    '--flat-playlist',
    '--dump-single-json',
    '--no-warnings',
    '--skip-download',
    searchTarget,
  ];

  const output = await runCapture(ytDlpPath, args);
  const json = JSON.parse(output) as { entries?: Array<Record<string, unknown>> };
  const entries = json.entries ?? [];

  const results: SearchResultItem[] = [];
  for (const entry of entries) {
    const title = typeof entry.title === 'string' ? entry.title : '';
    if (!title) continue;

    const rawUrl =
      (typeof entry.webpage_url === 'string' && entry.webpage_url) ||
      (typeof entry.url === 'string' && entry.url) ||
      '';

    let resolvedUrl = '';
    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      resolvedUrl = rawUrl;
    } else if (platform === 'ytsearch12' && typeof entry.id === 'string' && entry.id) {
      resolvedUrl = `https://www.youtube.com/watch?v=${entry.id}`;
    }
    if (!resolvedUrl) continue;

    let thumbnailURL: string | undefined;
    if (Array.isArray(entry.thumbnails) && entry.thumbnails.length > 0) {
      const last = entry.thumbnails[entry.thumbnails.length - 1] as { url?: unknown };
      if (typeof last?.url === 'string') thumbnailURL = last.url;
    } else if (typeof entry.thumbnail === 'string') {
      thumbnailURL = entry.thumbnail;
    }

    results.push({
      id: (typeof entry.id === 'string' && entry.id) || resolvedUrl,
      title,
      url: resolvedUrl,
      channel:
        (typeof entry.channel === 'string' && entry.channel) ||
        (typeof entry.uploader === 'string' && entry.uploader) ||
        undefined,
      durationSeconds: typeof entry.duration === 'number' ? entry.duration : undefined,
      thumbnailURL,
      viewCount: typeof entry.view_count === 'number' ? entry.view_count : undefined,
    });
  }

  return results;
}

export async function inspectURL(urlString: string, ytDlpPath: string): Promise<URLInspectionResult> {
  const args = [
    '--dump-single-json',
    '--no-download',
    '--no-playlist',
    '--no-warnings',
    '--skip-download',
    urlString,
  ];

  try {
    const output = await runCapture(ytDlpPath, args);
    const json = JSON.parse(output) as Record<string, unknown>;
    const title = typeof json.title === 'string' ? json.title : undefined;
    const uploader =
      (typeof json.uploader === 'string' && json.uploader) ||
      (typeof json.channel === 'string' && json.channel) ||
      undefined;
    const extractor =
      (typeof json.extractor_key === 'string' && json.extractor_key) ||
      (typeof json.extractor === 'string' && json.extractor) ||
      undefined;
    const durationSeconds = typeof json.duration === 'number' ? json.duration : undefined;

    let maxHeight: number | undefined;
    if (Array.isArray(json.formats)) {
      const heights = json.formats
        .map((f) => (f && typeof f === 'object' ? (f as { height?: unknown }).height : undefined))
        .filter((h): h is number => typeof h === 'number');
      if (heights.length > 0) {
        maxHeight = Math.max(...heights);
      }
    }

    return {
      supported: true,
      title,
      uploader,
      extractor,
      durationSeconds,
      maxHeight,
    };
  } catch (err) {
    return {
      supported: false,
      errorMessage: err instanceof Error ? err.message : '無法解析該網址的影片資訊',
    };
  }
}
