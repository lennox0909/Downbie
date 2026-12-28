import { DownloadOptions, QualityPreset } from '../models/types';

export function getQualityShortLabel(quality: QualityPreset): string {
  switch (quality) {
    case 'best':
      return '最高畫質';
    case '2160':
      return '4K';
    case '1080':
      return '1080p';
    case '720':
      return '720p';
    case 'audio':
      return '純音訊';
  }
}

export function getPostprocessShortLabel(mode: DownloadOptions['postprocess']): string {
  switch (mode) {
    case 'remuxMP4':
      return '無損 MP4';
    case 'hwMP4':
      return '硬體轉碼 MP4';
    case 'original':
      return '原始格式';
  }
}

export function sanitizeFilename(raw: string): string {
  // Full-width mapping for illegal characters
  const fullWidthMap: Record<string, string> = {
    '/': '／',
    ':': '：',
    '\\': '＼',
    '*': '＊',
    '?': '？',
    '"': '＂',
    '<': '＜',
    '>': '＞',
    '|': '｜',
  };

  let mapped = '';
  for (const ch of raw) {
    if (fullWidthMap[ch]) {
      mapped += fullWidthMap[ch];
    } else if (ch.charCodeAt(0) < 32) {
      mapped += ' ';
    } else {
      mapped += ch;
    }
  }

  // Collapse multiple spaces and trim
  let collapsed = mapped.replace(/\s+/g, ' ').trim();
  if (collapsed.startsWith('.') || collapsed.startsWith(' ')) {
    collapsed = collapsed.replace(/^[. ]+/, '');
  }
  if (collapsed.endsWith('.') || collapsed.endsWith(' ')) {
    collapsed = collapsed.replace(/[. ]+$/, '');
  }

  // Enforce UTF-8 byte limit (approx 200 bytes) to prevent filesystem errors
  const MAX_BYTES = 200;
  let byteCount = 0;
  let truncated = '';
  for (const ch of collapsed) {
    const charBytes = new TextEncoder().encode(ch).length;
    if (byteCount + charBytes > MAX_BYTES) break;
    truncated += ch;
    byteCount += charBytes;
  }

  return truncated.trim();
}

export function extractURLs(text: string): string[] {
  const regex = /(https?:\/\/[^\s"'<>]+|downbie:\/\/[^\s"'<>]+)/gi;
  const matches = text.match(regex) ?? [];
  const results: string[] = [];
  const seen = new Set<string>();

  for (const m of matches) {
    const trimmed = m.replace(/[),.;!?]+$/, '');
    try {
      const u = new URL(trimmed);
      if (u.protocol === 'http:' || u.protocol === 'https:' || u.protocol === 'downbie:') {
        const str = u.toString();
        if (!seen.has(str)) {
          seen.add(str);
          results.push(str);
        }
      }
    } catch {
      // ignore invalid URL
    }
  }
  return results;
}

export function parseIncomingURL(rawUrl: string): { url: string; title?: string } | null {
  try {
    const parsed = new URL(rawUrl.trim());
    if (parsed.protocol === 'downbie:') {
      const target = parsed.searchParams.get('url');
      if (!target) return null;
      const targetUrl = new URL(target);
      if (targetUrl.protocol !== 'http:' && targetUrl.protocol !== 'https:') return null;
      const title = parsed.searchParams.get('title')?.trim() || undefined;
      return { url: targetUrl.toString(), title };
    }
    if (parsed.protocol === 'http:' || parsed.protocol === 'https:') {
      return { url: parsed.toString() };
    }
    return null;
  } catch {
    return null;
  }
}

export function parseAria2Progress(
  line: string
): { fraction: number; speed: string; eta: string } | null {
  // Example: [#1a2b3c 12MiB/100MiB(12%) CN:16 DL:8.5MiB ETA:10s]
  if (!line.includes('%') || !line.includes('DL:')) return null;
  const pctMatch = line.match(/\((\d{1,3})%\)/);
  if (!pctMatch) return null;
  const pct = Number(pctMatch[1]);
  if (Number.isNaN(pct)) return null;

  const dlMatch = line.match(/DL:([^\s\]]+)/);
  const etaMatch = line.match(/ETA:([^\s\]]+)/);
  return {
    fraction: Math.min(Math.max(pct / 100, 0), 1),
    speed: dlMatch ? `${dlMatch[1]}/s` : '',
    eta: etaMatch ? etaMatch[1] : '',
  };
}

export function isGenericWebTitle(title: string | undefined, sourceURL: string): boolean {
  const t = (title || '').trim();
  if (!t) return true;
  if (t.startsWith('http://') || t.startsWith('https://')) return true;
  try {
    const host = new URL(sourceURL).hostname.replace(/^www\./, '').toLowerCase();
    const lower = t.toLowerCase();
    if (lower === host) return true;
    const genericNames = new Set(['index', 'video', 'watch', 'play', 'player', 'stream', 'playlist', 'embed']);
    if (genericNames.has(lower)) return true;
  } catch {
    // ignore
  }
  return false;
}

export function resolvePreferredTitle(
  metadataTitle: string | undefined,
  extractor: string | undefined,
  sourceURL: string,
  suggestedTitle: string | undefined
): string | undefined {
  const trimmedMeta = metadataTitle?.trim();
  const trimmedSuggested = suggestedTitle?.trim();
  const isGenericExtractor =
    !extractor || extractor.toLowerCase() === 'generic' || extractor.toLowerCase() === 'html5';

  if (trimmedSuggested && (!trimmedMeta || isGenericExtractor || isGenericWebTitle(trimmedMeta, sourceURL))) {
    return trimmedSuggested;
  }
  if (trimmedMeta) return trimmedMeta;
  if (trimmedSuggested) return trimmedSuggested;
  return undefined;
}
