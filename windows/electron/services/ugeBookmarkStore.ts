import { app } from 'electron';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { randomUUID } from 'node:crypto';
import { UGEBookmark } from '../models/types';

export interface UGEBookmarkState {
  defaultHomepageURL: string;
  bookmarks: UGEBookmark[];
}

const DEFAULT_HOMEPAGE = 'https://www.youtube.com';

export class UGEBookmarkStore {
  private state: UGEBookmarkState = {
    defaultHomepageURL: DEFAULT_HOMEPAGE,
    bookmarks: [],
  };
  private filePath: string;

  constructor(userDataDir?: string) {
    const dir = userDataDir ?? app.getPath('userData');
    this.filePath = path.join(dir, 'uge_bookmarks.json');
    this.load();
  }

  getState(): UGEBookmarkState {
    return {
      defaultHomepageURL: this.state.defaultHomepageURL,
      bookmarks: [...this.state.bookmarks],
    };
  }

  setDefaultHomepage(rawUrl: string): UGEBookmarkState {
    const normalized = normalizeUrl(rawUrl);
    if (normalized) {
      this.state.defaultHomepageURL = normalized;
      this.save();
    }
    return this.getState();
  }

  addBookmark(title: string, rawUrl: string): UGEBookmarkState {
    const normalized = normalizeUrl(rawUrl);
    if (!normalized) return this.getState();

    const cleanTitle = title.trim() || normalized;
    const existingIdx = this.state.bookmarks.findIndex((b) => b.url === normalized);
    if (existingIdx >= 0) {
      this.state.bookmarks[existingIdx] = {
        ...this.state.bookmarks[existingIdx],
        title: cleanTitle,
      };
    } else {
      this.state.bookmarks.unshift({
        id: randomUUID(),
        title: cleanTitle,
        url: normalized,
        createdAt: new Date().toISOString(),
      });
    }
    this.save();
    return this.getState();
  }

  removeBookmark(id: string): UGEBookmarkState {
    this.state.bookmarks = this.state.bookmarks.filter((b) => b.id !== id);
    this.save();
    return this.getState();
  }

  restore(bookmarks: UGEBookmark[], defaultHomepage: string): UGEBookmarkState {
    const normalized = normalizeUrl(defaultHomepage);
    if (normalized) {
      this.state.defaultHomepageURL = normalized;
    }
    const existingByUrl = new Map<string, UGEBookmark>();
    for (const b of this.state.bookmarks) {
      existingByUrl.set(b.url, b);
    }
    for (const b of bookmarks) {
      if (!existingByUrl.has(b.url)) {
        existingByUrl.set(b.url, b);
      }
    }
    this.state.bookmarks = Array.from(existingByUrl.values());
    this.save();
    return this.getState();
  }

  private load(): void {
    try {
      if (!fs.existsSync(this.filePath)) return;
      const raw = fs.readFileSync(this.filePath, 'utf-8');
      const parsed = JSON.parse(raw) as Partial<UGEBookmarkState>;
      this.state = {
        defaultHomepageURL: normalizeUrl(parsed.defaultHomepageURL || '') || DEFAULT_HOMEPAGE,
        bookmarks: Array.isArray(parsed.bookmarks) ? parsed.bookmarks : [],
      };
    } catch {
      // ignore corrupt file
    }
  }

  private save(): void {
    try {
      fs.mkdirSync(path.dirname(this.filePath), { recursive: true });
      fs.writeFileSync(this.filePath, JSON.stringify(this.state, null, 2), 'utf-8');
    } catch {
      // non-fatal
    }
  }
}

function normalizeUrl(raw: string): string | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;
  const withScheme = /^https?:\/\//i.test(trimmed) ? trimmed : `https://${trimmed}`;
  try {
    const u = new URL(withScheme);
    return u.toString();
  } catch {
    return null;
  }
}
