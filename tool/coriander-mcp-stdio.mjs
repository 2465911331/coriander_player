// Node 20+. No npm dependencies. Logs never enter the JSON-RPC stdout stream.
import { createInterface } from 'node:readline';

const endpoint = process.env.CORIANDER_MCP_URL ?? 'http://127.0.0.1:17683/mcp';
const token = process.env.CORIANDER_MCP_TOKEN;
const url = new URL(endpoint);
if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1' || url.pathname !== '/mcp' ||
    url.username || url.password || url.search || url.hash || !token) {
  process.stderr.write('Provide a loopback MCP URL and CORIANDER_MCP_TOKEN.\n');
  process.exit(1);
}
let session;
let protocol = '2025-11-25';
let tail = Promise.resolve();
async function forward(line) {
  let message;
  try {
    message = JSON.parse(line);
    const headers = { 'Authorization': `Bearer ${token}`, 'Content-Type': 'application/json',
      'Accept': 'application/json, text/event-stream', 'MCP-Protocol-Version': protocol };
    if (session) headers['Mcp-Session-Id'] = session;
    const response = await fetch(endpoint, { method: 'POST', headers, body: line,
      redirect: 'error', signal: AbortSignal.timeout(15000) });
    if (!response.ok) throw new Error('Connection rejected');
    if (response.headers.has('mcp-session-id')) session = response.headers.get('mcp-session-id');
    if (response.status === 202) return;
    const result = await response.json();
    if (message.method === 'initialize' && result.result?.protocolVersion) protocol = result.result.protocolVersion;
    process.stdout.write(JSON.stringify(result) + '\n');
  } catch {
    process.stderr.write('Player connection failed. Check that MCP is enabled and the URL/token are current.\n');
    if (message && Object.hasOwn(message, 'id')) process.stdout.write(JSON.stringify({ jsonrpc: '2.0',
      id: message.id, error: { code: -32000, message: 'Player connection failed' } }) + '\n');
  }
}
const input = createInterface({ input: process.stdin, crlfDelay: Infinity });
input.on('line', line => { if (line.length) tail = tail.then(() => forward(line)); });
input.on('close', () => { tail.then(async () => {
  if (session) {
    try { await fetch(endpoint, { method: 'DELETE', redirect: 'error',
      headers: { 'Authorization': `Bearer ${token}`, 'Mcp-Session-Id': session,
        'MCP-Protocol-Version': protocol }, signal: AbortSignal.timeout(2000) }); } catch {}
  }
}); });
