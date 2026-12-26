import test from 'node:test';
import assert from 'node:assert/strict';
import {
  extractURLs,
  parseAria2Progress,
  parseIncomingURL,
  resolvePreferredTitle,
  sanitizeFilename,
} from '../dist-electron/utils/format.js';

test('extractURLs extracts http, https, and downbie scheme URLs without trailing punctuation', () => {
  const input = 'Check https://www.youtube.com/watch?v=dQw4w9WgXcQ, and downbie://download?url=https%3A%2F%2Fexample.com%2Fvideo.mp4.';
  const urls = extractURLs(input);
  assert.deepEqual(urls, [
    'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
    'downbie://download?url=https%3A%2F%2Fexample.com%2Fvideo.mp4',
  ]);
});

test('parseIncomingURL decodes downbie:// scheme with optional title', () => {
  const parsed = parseIncomingURL(
    'downbie://download?url=https%3A%2F%2Fexample.com%2Fwatch%3Fv%3D1&title=My%20Video'
  );
  assert.deepEqual(parsed, {
    url: 'https://example.com/watch?v=1',
    title: 'My Video',
  });
});

test('sanitizeFilename removes Windows illegal characters and trailing dots', () => {
  assert.equal(sanitizeFilename('My: Video* "Test"? <2026>.. '), 'My Video Test 2026');
});

test('parseAria2Progress parses percentage, speed, and ETA', () => {
  const res = parseAria2Progress('[#1a2b3c 12MiB/100MiB(45%) CN:16 DL:8.5MiB ETA:10s]');
  assert.deepEqual(res, {
    fraction: 0.45,
    speed: '8.5MiB/s',
    eta: '10s',
  });
});

test('resolvePreferredTitle prefers suggestedTitle for generic extractor or generic web title', () => {
  assert.equal(
    resolvePreferredTitle('index', 'generic', 'https://cdn.example.com/index.m3u8', 'Episode 1'),
    'Episode 1'
  );
  assert.equal(
    resolvePreferredTitle('Official Music Video', 'Youtube', 'https://youtube.com/watch?v=1', 'Tab Title'),
    'Official Music Video'
  );
});
