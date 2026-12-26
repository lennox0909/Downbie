import * as http from 'node:http';
import { DownloadManager } from './downloadManager';
import { HistoryStore } from './historyStore';
import { SettingsStore } from './settingsStore';
import { inspectURL } from './videoSearchService';
import { AudioFormat, QualityPreset } from '../models/types';

export class LocalMCPServer {
  private server: http.Server | null = null;
  private isRunning = false;
  private activePort = 41920;
  private lastError: string | undefined;

  constructor(
    private downloadManager: DownloadManager,
    private settingsStore: SettingsStore,
    private historyStore: HistoryStore,
    private onStatusChanged?: () => void
  ) {}

  getStatus(): { isRunning: boolean; port: number; endpoint: string; lastError?: string } {
    return {
      isRunning: this.isRunning,
      port: this.activePort,
      endpoint: `http://127.0.0.1:${this.activePort}/mcp`,
      lastError: this.lastError,
    };
  }

  start(port: number): void {
    this.stop();
    this.lastError = undefined;
    const targetPort = port >= 1024 && port <= 65535 ? port : 41920;

    const srv = http.createServer((req, res) => {
      void this.handleRequest(req, res);
    });

    srv.on('error', (err) => {
      this.isRunning = false;
      this.lastError = err.message;
      this.onStatusChanged?.();
    });

    srv.listen(targetPort, '127.0.0.1', () => {
      this.isRunning = true;
      this.activePort = targetPort;
      this.lastError = undefined;
      this.onStatusChanged?.();
    });

    this.server = srv;
  }

  stop(): void {
    if (this.server) {
      try {
        this.server.close();
      } catch {
        // ignore
      }
      this.server = null;
    }
    this.isRunning = false;
    this.onStatusChanged?.();
  }

  private async handleRequest(req: http.IncomingMessage, res: http.ServerResponse): Promise<void> {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader('Content-Type', 'application/json; charset=utf-8');

    if (req.method === 'GET' && req.url === '/health') {
      res.writeHead(200);
      res.end(JSON.stringify({ status: 'ok', server: 'downbie-mcp' }));
      return;
    }

    if (req.method !== 'POST' || (req.url !== '/mcp' && req.url !== '/')) {
      res.writeHead(404);
      res.end(JSON.stringify({ error: 'Not Found' }));
      return;
    }

    const chunks: Buffer[] = [];
    for await (const chunk of req) {
      chunks.push(chunk as Buffer);
    }

    let json: Record<string, unknown>;
    try {
      json = JSON.parse(Buffer.concat(chunks).toString('utf-8')) as Record<string, unknown>;
    } catch {
      res.writeHead(400);
      res.end(JSON.stringify({ jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Invalid JSON-RPC request' } }));
      return;
    }

    const method = typeof json.method === 'string' ? json.method : '';
    const id = json.id ?? null;
    const params = (json.params && typeof json.params === 'object' ? json.params : {}) as Record<string, unknown>;

    if (json.id === undefined) {
      res.writeHead(202);
      res.end();
      return;
    }

    if (method === 'initialize') {
      res.writeHead(200);
      res.end(
        JSON.stringify({
          jsonrpc: '2.0',
          id,
          result: {
            protocolVersion: '2024-11-05',
            capabilities: { tools: {} },
            serverInfo: { name: 'downbie-windows', version: '1.1.0' },
          },
        })
      );
      return;
    }

    if (method === 'tools/list') {
      res.writeHead(200);
      res.end(JSON.stringify({ jsonrpc: '2.0', id, result: { tools: TOOL_DEFINITIONS } }));
      return;
    }

    if (method === 'tools/call') {
      const toolName = typeof params.name === 'string' ? params.name : '';
      const args = (params.arguments && typeof params.arguments === 'object' ? params.arguments : {}) as Record<string, unknown>;
      const result = await this.executeTool(toolName, args);
      res.writeHead(200);
      res.end(JSON.stringify({ jsonrpc: '2.0', id, result }));
      return;
    }

    res.writeHead(200);
    res.end(
      JSON.stringify({
        jsonrpc: '2.0',
        id,
        error: { code: -32601, message: `Method not found: ${method}` },
      })
    );
  }

  private async executeTool(name: string, args: Record<string, unknown>): Promise<Record<string, unknown>> {
    switch (name) {
      case 'downbie_check_url': {
        const url = typeof args.url === 'string' ? args.url : '';
        if (!url) return toolText('Missing required argument: url', true);
        let status = this.downloadManager.getToolStatus();
        if (!status.isReadyForDownload) {
          status = await this.downloadManager.refreshTools();
        }
        if (!status.ytDlp.path) {
          return toolText('yt-dlp is not installed on this system.', true);
        }
        const info = await inspectURL(url, status.ytDlp.path);
        return toolJSON(info, !info.supported);
      }

      case 'downbie_add_download': {
        const url = typeof args.url === 'string' ? args.url : '';
        if (!url) return toolText('Missing required argument: url', true);
        const defaults = this.settingsStore.makeCurrentOptions();
        const quality = (typeof args.quality === 'string' ? args.quality : defaults.quality) as QualityPreset;
        const audioFormat = (typeof args.audio_format === 'string' ? args.audio_format : defaults.audioFormat) as AudioFormat;
        const count = this.downloadManager.enqueueURLs([url], {
          quality,
          audioFormat,
          suggestedTitle: typeof args.title === 'string' ? args.title : undefined,
        });
        return toolJSON({ queued: count > 0, count, url }, count === 0);
      }

      case 'downbie_list_downloads': {
        const items = this.downloadManager.getItems().slice(0, 50).map((i) => ({
          id: i.id,
          title: i.title,
          url: i.sourceURL,
          status: i.status.kind,
          progress: i.progress,
          speed: i.speedText,
          eta: i.etaText,
          outputFilePath: i.outputFilePath,
        }));
        return toolJSON({ items });
      }

      case 'downbie_list_history': {
        const records = this.historyStore.getAll().slice(0, 50);
        return toolJSON({ records });
      }

      default:
        return toolText(`Unknown tool: ${name}`, true);
    }
  }
}

function toolText(text: string, isError = false): Record<string, unknown> {
  return { content: [{ type: 'text', text }], isError };
}

function toolJSON(data: unknown, isError = false): Record<string, unknown> {
  return { content: [{ type: 'text', text: JSON.stringify(data, null, 2) }], isError };
}

const TOOL_DEFINITIONS = [
  {
    name: 'downbie_check_url',
    description: 'Inspect a video/media URL using yt-dlp to verify support and retrieve metadata.',
    inputSchema: {
      type: 'object',
      properties: { url: { type: 'string', description: 'The URL to inspect.' } },
      required: ['url'],
    },
  },
  {
    name: 'downbie_add_download',
    description: 'Add a video/audio URL to the Downbie download queue.',
    inputSchema: {
      type: 'object',
      properties: {
        url: { type: 'string', description: 'The URL to download.' },
        quality: { type: 'string', enum: ['best', '2160', '1080', '720', 'audio'] },
        audio_format: { type: 'string', enum: ['mp3', 'm4a', 'flac'] },
        title: { type: 'string' },
      },
      required: ['url'],
    },
  },
  {
    name: 'downbie_list_downloads',
    description: 'List current active, queued, and recent download tasks.',
    inputSchema: { type: 'object', properties: {} },
  },
  {
    name: 'downbie_list_history',
    description: 'List completed download history records.',
    inputSchema: { type: 'object', properties: {} },
  },
];
