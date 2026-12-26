import Foundation

@MainActor
enum KownMCPServerService {
    private static var installDir: URL {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory,
                                in: .userDomainMask,
                                appropriateFor: nil,
                                create: true))
            ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("Kown/MCPServer", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var scriptURL: URL {
        installDir.appendingPathComponent("kown-mcp-server.js")
    }

    static var dataDir: URL { Platform.syncedDataDir }

    /// 供单测校验内置 MCP server 脚本内容。
    static var generatedServerScript: String { serverScript }

    static func installOrUpdate() throws -> URL {
        let script = serverScript
        try script.data(using: .utf8)?.write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755 as NSNumber],
                                              ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    static func claudeConfigSnippet() -> String {
        """
        {
          "mcpServers": {
            "kown": {
              "command": "\(scriptURL.path)",
              "env": {
                "KOWN_DATA_DIR": "\(dataDir.path)"
              }
            }
          }
        }
        """
    }

    static func cursorConfigSnippet() -> String {
        """
        {
          "kown": {
            "command": "\(scriptURL.path)",
            "env": {
              "KOWN_DATA_DIR": "\(dataDir.path)"
            }
          }
        }
        """
    }

    private static var serverScript: String {
        #"""
        #!/usr/bin/env node
        const fs = require('fs');
        const path = require('path');
        const os = require('os');
        const crypto = require('crypto');

        const dataDir = process.env.KOWN_DATA_DIR || path.join(os.homedir(), '.kown');
        const convDir = path.join(dataDir, 'conversations');
        const knowledgeFile = path.join(dataDir, 'knowledge', 'folders.json');
        const memoriesFile = path.join(dataDir, 'memories.json');
        const APPLE_REF_EPOCH_SECONDS = 978307200; // 2001-01-01T00:00:00Z
        const MAX_MEMORIES = 200;

        function send(id, result) {
          if (id === undefined || id === null) return;
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, result }) + '\n');
        }

        function sendError(id, message, code = -32000) {
          if (id === undefined || id === null) return;
          process.stdout.write(JSON.stringify({ jsonrpc: '2.0', id, error: { code, message } }) + '\n');
        }

        function readJSON(file, fallback) {
          try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return fallback; }
        }

        function writeJSONAtomic(file, obj) {
          const dir = path.dirname(file);
          fs.mkdirSync(dir, { recursive: true });
          const tmp = `${file}.tmp.${process.pid}.${Date.now()}`;
          fs.writeFileSync(tmp, JSON.stringify(obj), 'utf8');
          fs.renameSync(tmp, file);
        }

        function conversations(limit = 100) {
          let files = [];
          try {
            files = fs.readdirSync(convDir)
              .filter(f => f.endsWith('.json'))
              .map(f => {
                const p = path.join(convDir, f);
                return { path: p, mtime: fs.statSync(p).mtimeMs };
              })
              .sort((a, b) => b.mtime - a.mtime)
              .slice(0, limit);
          } catch { return []; }
          return files.map(f => readJSON(f.path, null)).filter(Boolean);
        }

        function memories() {
          return readJSON(memoriesFile, []);
        }

        function knowledgeFolders() {
          const list = readJSON(knowledgeFile, []);
          return Array.isArray(list) ? list : [];
        }

        function convText(c) {
          const parts = [c.title || '', c.contextSummary || ''];
          for (const t of (c.turns || [])) {
            parts.push(t.prompt || '');
            for (const value of Object.values(t.responses || {})) parts.push(value || '');
            parts.push(t.chairSummary || '', t.summaryText || '');
          }
          return parts.join('\n');
        }

        function compactConversation(c) {
          const turns = (c.turns || []).slice(-8).map((t, i) => {
            const answers = Object.values(t.responses || {}).filter(Boolean).slice(0, 3).join('\n---\n');
            return `## Turn ${i + 1}\nUser: ${t.prompt || ''}\n\nAssistant:\n${answers || t.chairSummary || ''}`;
          }).join('\n\n');
          return `# ${c.title || c.id}\n\nID: ${c.id}\nUpdated: ${c.updatedAt || ''}\nMode: ${c.mode || ''}\n\n${turns}`;
        }

        function searchConversations(args) {
          const query = String(args.query || '').toLowerCase();
          const limit = Math.min(Number(args.limit || 8), 20);
          const hits = conversations(200)
            .map(c => ({ c, text: convText(c) }))
            .filter(x => !query || x.text.toLowerCase().includes(query))
            .slice(0, limit)
            .map(x => `- ${x.c.title || '(untitled)'} (${x.c.id})\n  ${x.text.slice(0, 360).replace(/\s+/g, ' ')}`);
          return hits.length ? hits.join('\n') : 'No matching conversations.';
        }

        function getConversation(args) {
          const id = String(args.id || '');
          const found = conversations(300).find(c => c.id === id || String(c.id || '').startsWith(id));
          return found ? compactConversation(found) : 'Conversation not found.';
        }

        function searchMemories(args) {
          const query = String(args.query || '').toLowerCase();
          const limit = Math.min(Number(args.limit || 12), 30);
          const hits = memories()
            .filter(m => !query || String(m.text || '').toLowerCase().includes(query))
            .slice(0, limit)
            .map(m => `- ${m.text} (${m.id})`);
          return hits.length ? hits.join('\n') : 'No matching memories.';
        }

        function tokenize(str) {
          const lower = String(str || '').toLowerCase();
          const tokens = lower.split(/[\s,.;:!?/\\()[\]{}"'`，。！？、；：（）【】]+/).filter(Boolean);
          return Array.from(new Set(tokens));
        }

        function searchKnowledge(args) {
          const query = String(args.query || '').trim();
          const folderFilter = String(args.folder || '').trim().toLowerCase();
          const limit = Math.max(1, Math.min(Number(args.limit || 6), 20));
          const folders = knowledgeFolders().filter(f =>
            !folderFilter || String(f.name || '').toLowerCase().includes(folderFilter)
          );
          if (!folders.length) return 'No knowledge folders found.';

          const qLower = query.toLowerCase();
          const terms = tokenize(query);
          const scored = [];

          for (const folder of folders) {
            for (const doc of (folder.docs || [])) {
              const chunks = Array.isArray(doc.chunks) && doc.chunks.length > 0
                ? doc.chunks.map(ch => ({ text: String(ch.text || ''), page: ch.page }))
                : [{ text: String(doc.text || ''), page: null }];

              for (const ch of chunks) {
                const hay = `${folder.name || ''} ${doc.name || ''} ${ch.text}`.toLowerCase();
                let score = 0;
                if (!qLower) {
                  score = 1;
                } else {
                  if (hay.includes(qLower)) score += 5;
                  for (const term of terms) {
                    if (hay.includes(term)) score += 2;
                  }
                }
                if (score > 0) {
                  scored.push({
                    score,
                    folder: folder.name || '(untitled)',
                    doc: doc.name || '(doc)',
                    page: ch.page,
                    excerpt: ch.text.trim().slice(0, 600)
                  });
                }
              }
            }
          }

          scored.sort((a, b) => b.score - a.score);
          const top = scored.slice(0, limit);
          if (!top.length) return 'No matching knowledge entries.';
          return top.map((h, i) => {
            const pageLabel = h.page ? ` (p.${h.page})` : '';
            return `[${i + 1}] ${h.folder} / ${h.doc}${pageLabel}\n${h.excerpt}`;
          }).join('\n\n---\n\n');
        }

        function addMemory(args) {
          const text = String(args.text || '').trim();
          if (!text) return 'Error: memory text cannot be empty.';
          const tags = Array.isArray(args.tags)
            ? args.tags.map(t => String(t).trim()).filter(Boolean)
            : [];
          const pinned = Boolean(args.pinned);

          const list = memories();
          const norm = s => String(s || '').trim().toLowerCase();
          if (list.some(m => norm(m.text) === norm(text))) {
            return `Memory already exists: ${text}`;
          }

          const newItem = {
            id: crypto.randomUUID().toUpperCase(),
            text,
            createdAt: (Date.now() / 1000) - APPLE_REF_EPOCH_SECONDS,
            tags,
            pinned
          };
          list.unshift(newItem);

          // 保持与 MemoryStore 一致的 200 条上限：淘汰最旧的非置顶项。
          while (list.length > MAX_MEMORIES) {
            let dropIdx = -1;
            for (let i = list.length - 1; i >= 0; i--) {
              if (!list[i].pinned) { dropIdx = i; break; }
            }
            if (dropIdx === -1) break;
            list.splice(dropIdx, 1);
          }

          writeJSONAtomic(memoriesFile, list);
          return `Saved memory (${newItem.id}): ${text}`;
        }

        const tools = [
          {
            name: 'kown_search_conversations',
            description: 'Search recent Kown conversations by keyword.',
            inputSchema: { type: 'object', properties: { query: { type: 'string' }, limit: { type: 'number' } }, required: ['query'] }
          },
          {
            name: 'kown_get_conversation',
            description: 'Read one Kown conversation by id prefix.',
            inputSchema: { type: 'object', properties: { id: { type: 'string' } }, required: ['id'] }
          },
          {
            name: 'kown_search_memories',
            description: 'Search Kown long-term memories.',
            inputSchema: { type: 'object', properties: { query: { type: 'string' }, limit: { type: 'number' } }, required: ['query'] }
          },
          {
            name: 'kown_search_knowledge',
            description: 'Search Kown local RAG knowledge base folders and document chunks.',
            inputSchema: {
              type: 'object',
              properties: {
                query: { type: 'string', description: 'Keywords or phrase to search in the local RAG knowledge base.' },
                folder: { type: 'string', description: 'Optional knowledge folder name filter.' },
                limit: { type: 'number', description: 'Max snippets to return (default 6, max 20).' }
              },
              required: ['query']
            }
          },
          {
            name: 'kown_add_memory',
            description: 'Save a new long-term memory entry into Kown from an external IDE or agent.',
            inputSchema: {
              type: 'object',
              properties: {
                text: { type: 'string', description: 'Concise fact, preference, or decision to remember.' },
                tags: { type: 'array', items: { type: 'string' }, description: 'Optional lightweight tags.' },
                pinned: { type: 'boolean', description: 'Whether to pin this memory so it is never evicted.' }
              },
              required: ['text']
            }
          }
        ];

        function callTool(name, args) {
          if (name === 'kown_search_conversations') return searchConversations(args || {});
          if (name === 'kown_get_conversation') return getConversation(args || {});
          if (name === 'kown_search_memories') return searchMemories(args || {});
          if (name === 'kown_search_knowledge') return searchKnowledge(args || {});
          if (name === 'kown_add_memory') return addMemory(args || {});
          return `Unknown tool: ${name}`;
        }

        function handle(msg) {
          const { id, method, params } = msg;
          try {
            if (method === 'initialize') {
              send(id, { protocolVersion: '2024-11-05', capabilities: { tools: {}, resources: {} }, serverInfo: { name: 'Kown MCP', version: '0.2.0' } });
            } else if (method === 'notifications/initialized') {
              return;
            } else if (method === 'tools/list') {
              send(id, { tools });
            } else if (method === 'tools/call') {
              const text = callTool(params && params.name, params && params.arguments);
              send(id, { content: [{ type: 'text', text }], isError: false });
            } else if (method === 'resources/list') {
              const convRes = conversations(20).map(c => ({ uri: `kown://conversation/${c.id}`, name: c.title || c.id, mimeType: 'text/markdown' }));
              const kbRes = knowledgeFolders().map(f => ({ uri: `kown://knowledge/${f.id}`, name: `Knowledge: ${f.name || f.id}`, mimeType: 'text/plain' }));
              send(id, { resources: convRes.concat(kbRes) });
            } else if (method === 'resources/read') {
              const uri = String(params && params.uri || '');
              if (uri.startsWith('kown://knowledge/')) {
                const fid = uri.slice('kown://knowledge/'.length);
                const folder = knowledgeFolders().find(f => String(f.id) === fid);
                const body = folder
                  ? (folder.docs || []).map(d => `# ${d.name}\n\n${d.text || ''}`).join('\n\n---\n\n')
                  : 'Knowledge folder not found.';
                send(id, { contents: [{ uri, mimeType: 'text/plain', text: body }] });
              } else {
                const idPart = uri.split('/').pop();
                send(id, { contents: [{ uri, mimeType: 'text/markdown', text: getConversation({ id: idPart }) }] });
              }
            } else {
              sendError(id, `Unsupported method: ${method}`, -32601);
            }
          } catch (err) {
            sendError(id, err && err.message ? err.message : String(err));
          }
        }

        let buffer = '';
        process.stdin.on('data', chunk => {
          buffer += chunk.toString('utf8');
          let idx;
          while ((idx = buffer.indexOf('\n')) >= 0) {
            const line = buffer.slice(0, idx).trim();
            buffer = buffer.slice(idx + 1);
            if (!line) continue;
            try { handle(JSON.parse(line)); } catch (err) { sendError(null, String(err)); }
          }
        });
        """#
    }
}
