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

function isExistingDir(targetPath) {
  if (!targetPath || typeof targetPath !== 'string') return false
  try {
    return fs.statSync(targetPath).isDirectory()
  } catch {
    return false
  }
}

function extractEntryText(entry) {
  if (!entry || !Array.isArray(entry.content)) return ''
  return entry.content
    .filter((b) => b && b.type === 'text' && typeof b.text === 'string')
    .map((b) => b.text.trim())
    .filter(Boolean)
    .join('\n')
    .trim()
}

async function findSessionById(sessionController, sessionId, signal) {
  const list = await sessionController.list({}, signal)
  const items = list?.items || []
  return items.find((it) => it && it.sessionId === sessionId) || null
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

async function handleCreate(ctx, req, res, signal) {
  const body = await readJsonBody(req)
  const rawCwd = typeof body.cwd === 'string' ? body.cwd.trim() : ''
  if (rawCwd && rawCwd !== '/' && rawCwd !== '\\' && !isExistingDir(rawCwd)) {
    return sendJson(res, 400, {
      ok: false,
      code: 'WORKDIR_NOT_FOUND',
      error: `工作目录不存在：${rawCwd}`,
      fixHint: '请选择本机仍存在的项目目录，或先恢复该目录后再创建 DSH 会话。',
    })
  }
  const cwd = rawCwd && rawCwd !== '/' && rawCwd !== '\\' ? rawCwd : os.homedir()
  if (!isExistingDir(cwd)) {
    return sendJson(res, 400, {
      ok: false,
      code: 'WORKDIR_NOT_FOUND',
      error: `工作目录不存在：${cwd}`,
      fixHint: '请确认本机目录有效后再创建 DSH 会话。',
    })
  }
  const workspaceId = findWorkspaceIdByPath(ctx.workspaceRegistry, cwd)
  const createReq = workspaceId ? { workspaceId } : { cwd }
  const created = await ctx.sessionController.create(createReq)
  const sessionId = created?.sessionId
  if (sessionId && body.prompt && String(body.prompt).trim().length > 0) {
    const promptRes = await ctx.sessionController.prompt(
      {
        sessionId,
        requestId: crypto.randomUUID(),
        content: [{ type: 'text', text: String(body.prompt) }],
      },
      signal,
    )
    if (promptRes && promptRes.accepted === false) {
      return sendJson(res, 409, {
        ok: false,
        sessionId,
        accepted: false,
        code: 'PROMPT_REJECTED',
        error: 'DSH 会话已创建，但首条消息未被桌面端接受。',
        fixHint: '请在 DeepSeek Harness 桌面端检查该会话状态后重试。',
      })
    }
  }
  return sendJson(res, 200, {
    ok: true,
    sessionId,
    workspaceId: workspaceId || null,
    mode: 'desktop_live',
  })
}

async function handlePrompt(ctx, req, res, signal) {
  const body = await readJsonBody(req)
  const sid = typeof body.sessionId === 'string' ? body.sessionId.trim() : ''
  const promptText = typeof body.prompt === 'string' ? body.prompt : ''
  if (!sid || !promptText.trim()) {
    return sendJson(res, 400, { ok: false, error: 'sessionId and prompt required' })
  }
  const existing = await findSessionById(ctx.sessionController, sid, signal)
  if (existing) {
    const sessionCwd = existing?.projections?.values?.workingDirectory || existing?.cwd || ''
    if (sessionCwd && !isExistingDir(sessionCwd)) {
      return sendJson(res, 400, {
        ok: false,
        sessionId: sid,
        code: 'WORKDIR_NOT_FOUND',
        error: `该 DSH 会话绑定的工作目录已不存在（${sessionCwd}），无法继续发送消息。`,
        fixHint: '请确认目录是否已移动或删除，或在有效项目目录下新建 DSH 会话后再发送。',
      })
    }
    const nextTurn = existing?.projections?.values?.inbox?.['next-turn']
    if (!existing.running && Array.isArray(nextTurn) && nextTurn.length > 0) {
      const trimmedPrompt = promptText.trim()
      if (nextTurn.some((entry) => extractEntryText(entry) === trimmedPrompt)) {
        return sendJson(res, 409, {
          ok: false,
          sessionId: sid,
          code: 'PROMPT_ALREADY_QUEUED',
          error: '该 DSH 会话已有相同的未执行排队消息，已阻止重复入队。',
          fixHint: '请先在 DeepSeek Harness 桌面端查看该会话的失败原因或清空排队消息。',
        })
      }
    }
  }
  const result = await ctx.sessionController.prompt(
    {
      sessionId: sid,
      requestId: crypto.randomUUID(),
      content: [{ type: 'text', text: promptText }],
    },
    signal,
  )
  if (result && result.accepted === false) {
    return sendJson(res, 409, {
      ok: false,
      sessionId: sid,
      accepted: false,
      code: 'PROMPT_REJECTED',
      error: 'DSH 桌面端未接受该消息，请检查桌面端会话状态后重试。',
    })
  }
  return sendJson(res, 200, {
    ok: true,
    sessionId: sid,
    accepted: result?.accepted !== false,
    mode: 'desktop_live',
  })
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
        return await handleCreate(ctx, req, res, ac.signal)
      }
      if (req.method === 'POST' && url.pathname === '/prompt') {
        return await handlePrompt(ctx, req, res, ac.signal)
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
