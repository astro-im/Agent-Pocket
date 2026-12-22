import http from 'node:http'
import crypto from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

export const name = 'agent-pocket-dsh-bridge'
export const inject = ['sessionController', 'workspaceRegistry']

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = []
    req.on('data', (c) => chunks.push(c))
    req.on('end', () => {
      try {
        const raw = Buffer.concat(chunks).toString('utf8').trim()
        resolve(raw ? JSON.parse(raw) : {})
      } catch (err) {
        reject(err)
      }
    })
    req.on('error', reject)
  })
}

function sendJson(res, status, data) {
  const body = JSON.stringify(data)
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  })
  res.end(body)
}

function findWorkspaceIdByPath(workspaceRegistry, targetPath) {
  if (!workspaceRegistry || !targetPath) return undefined
  const normalized = path.resolve(targetPath)
  const list =
    typeof workspaceRegistry.list === 'function'
      ? workspaceRegistry.list()
      : typeof workspaceRegistry.all === 'function'
        ? workspaceRegistry.all()
        : []
  for (const ws of list || []) {
    if (ws && ws.path && path.resolve(ws.path) === normalized) {
      return ws.id
    }
  }
  return undefined
}

export function apply(ctx) {
  const token = crypto.randomBytes(24).toString('hex')
  const stateDir = path.join(os.homedir(), '.agent-pocket')
  const stateFile = path.join(stateDir, 'dsh-bridge.json')

  const server = http.createServer(async (req, res) => {
    if (req.headers['x-agent-pocket-token'] !== token) {
      return sendJson(res, 401, { ok: false, error: 'unauthorized' })
    }
    const url = new URL(req.url || '/', 'http://127.0.0.1')
    const ac = new AbortController()
    res.on('close', () => {
      if (!res.writableEnded) ac.abort()
    })

    try {
      if (req.method === 'GET' && url.pathname === '/health') {
        return sendJson(res, 200, { ok: true, pid: process.pid, profile: 'desktop' })
      }
      if (req.method === 'GET' && url.pathname === '/sessions') {
        const list = await ctx.sessionController.list({}, ac.signal)
        return sendJson(res, 200, { ok: true, items: list?.items || [] })
      }
      if (req.method === 'GET' && url.pathname === '/pending') {
        const sid = url.searchParams.get('sessionId') || ''
        let approvals = []
        let questions = []
        if (typeof ctx.sessionController.listPendingApprovals === 'function') {
          const r = await ctx.sessionController.listPendingApprovals({ sessionId: sid }, ac.signal)
          approvals = r?.items || r || []
        }
        if (typeof ctx.sessionController.listPendingQuestions === 'function') {
          const r = await ctx.sessionController.listPendingQuestions({ sessionId: sid }, ac.signal)
          questions = r?.items || r || []
        }
        return sendJson(res, 200, { ok: true, approvals, questions })
      }
      if (req.method === 'POST' && url.pathname === '/create') {
        const body = await readJsonBody(req)
        const cwd = body.cwd || os.homedir()
        const workspaceId = findWorkspaceIdByPath(ctx.workspaceRegistry, cwd)
        const createReq = workspaceId ? { workspaceId } : { cwd }
        const created = await ctx.sessionController.create(createReq)
        const sessionId = created?.sessionId
        if (sessionId && body.prompt && String(body.prompt).trim().length > 0) {
          await ctx.sessionController.prompt(
            {
              sessionId,
              requestId: crypto.randomUUID(),
              content: [{ type: 'text', text: String(body.prompt) }],
            },
            ac.signal,
          )
        }
        return sendJson(res, 200, {
          ok: true,
          sessionId,
          workspaceId: workspaceId || null,
          mode: 'desktop_live',
        })
      }
      if (req.method === 'POST' && url.pathname === '/prompt') {
        const body = await readJsonBody(req)
        if (!body.sessionId || !body.prompt) {
          return sendJson(res, 400, { ok: false, error: 'sessionId and prompt required' })
        }
        const result = await ctx.sessionController.prompt(
          {
            sessionId: String(body.sessionId),
            requestId: crypto.randomUUID(),
            content: [{ type: 'text', text: String(body.prompt) }],
          },
          ac.signal,
        )
        return sendJson(res, 200, {
          ok: true,
          sessionId: body.sessionId,
          accepted: Boolean(result?.accepted),
          mode: 'desktop_live',
        })
      }
      return sendJson(res, 404, { ok: false, error: 'not_found' })
    } catch (err) {
      return sendJson(res, 500, {
        ok: false,
        error: err instanceof Error ? err.message : String(err),
      })
    }
  })

  ctx.effect(() => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address()
      if (addr && typeof addr === 'object') {
        fs.mkdirSync(stateDir, { recursive: true, mode: 0o700 })
        fs.writeFileSync(
          stateFile,
          JSON.stringify({ port: addr.port, token, pid: process.pid }, null, 2),
          { mode: 0o600 },
        )
      }
    })
    return () => {
      server.close()
      try {
        if (fs.existsSync(stateFile)) {
          const cur = JSON.parse(fs.readFileSync(stateFile, 'utf8'))
          if (cur.pid === process.pid) fs.unlinkSync(stateFile)
        }
      } catch {
        // ignore cleanup error
      }
    }
  })
}
