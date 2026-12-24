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

const CORDIS_ORIGINAL = Symbol.for('cordis.original')

function unwrapService(svc) {
  if (!svc || typeof svc !== 'object') return null
  return svc[CORDIS_ORIGINAL] || svc
}

function getTypertGateway(ctx) {
  const gw = typeof ctx?.get === 'function' ? ctx.get('typertGateway') : ctx?.typertGateway
  return unwrapService(gw)
}

function getAgentById(ctx, sessionId) {
  if (!sessionId) return null
  const agents = typeof ctx?.get === 'function' ? ctx.get('agents') : ctx?.agents
  const raw = unwrapService(agents)
  if (raw && typeof raw.get === 'function') {
    try {
      return raw.get(sessionId) || null
    } catch {
      return null
    }
  }
  return null
}

function resolveDisplayReason(req) {
  const dr = req?.displayReason
  if (dr && typeof dr === 'object') {
    const localized = dr.zh || dr['zh-CN'] || dr['zh-Hans'] || dr.en
    if (typeof localized === 'string' && localized.trim()) return localized.trim()
  }
  return typeof req?.reason === 'string' ? req.reason.trim() : ''
}

function parseToolCallArgs(rawArgs) {
  if (!rawArgs) return null
  if (typeof rawArgs === 'object') return rawArgs
  if (typeof rawArgs !== 'string') return null
  try {
    const parsed = JSON.parse(rawArgs)
    return parsed && typeof parsed === 'object' ? parsed : null
  } catch {
    return null
  }
}

function extractCommandFromArgs(toolName, args) {
  if (!args || typeof args !== 'object') return ''
  const candidates =
    toolName === 'terminal_send'
      ? [args.text, args.input, args.command]
      : [args.command, args.cmd, args.script, args.path, args.file_path, args.target_file, args.url]
  for (const val of candidates) {
    if (typeof val === 'string' && val.trim()) return val.trim()
  }
  return ''
}

function findToolCallInSession(agent, callId, fallbackToolName) {
  const out = { command: '', cwd: '', description: '', sandboxPermissions: '', detail: '' }
  const session = agent?.session
  if (!session) return out
  if (typeof session.header?.cwd === 'string') out.cwd = session.header.cwd
  if (!callId) return out

  const total = typeof session.seq === 'number' ? session.seq : 0
  const floor = Math.max(0, total - 120)
  for (let i = total - 1; i >= floor; i--) {
    let ev = null
    try {
      ev = typeof session.eventAt === 'function' ? session.eventAt(i) : null
    } catch {
      break
    }
    if (!ev || !ev.data) continue

    let rawArgs = null
    let matchedName = fallbackToolName || ''
    if (ev.type === 'tool/call' && ev.data.callId === callId) {
      rawArgs = ev.data.arguments
      matchedName = ev.data.name || matchedName
    } else if (ev.type === 'assistant/message' && Array.isArray(ev.data.message?.content)) {
      const blk = ev.data.message.content.find(
        (b) => b && b.type === 'tool-call' && b.id === callId,
      )
      if (blk) {
        rawArgs = blk.arguments
        matchedName = blk.name || matchedName
      }
    }
    if (rawArgs === null) continue

    const args = parseToolCallArgs(rawArgs)
    if (args) {
      out.command = extractCommandFromArgs(matchedName, args)
      if (typeof args.cwd === 'string' && args.cwd.trim()) out.cwd = args.cwd.trim()
      else if (typeof args.workingDirectory === 'string' && args.workingDirectory.trim()) {
        out.cwd = args.workingDirectory.trim()
      }
      if (typeof args.description === 'string' && args.description.trim()) {
        out.description = args.description.trim()
      } else if (typeof args.justification === 'string' && args.justification.trim()) {
        out.description = args.justification.trim()
      }
      if (typeof args.sandbox_permissions === 'string') {
        out.sandboxPermissions = args.sandbox_permissions.trim()
      }
      out.detail = out.command || JSON.stringify(args).slice(0, 2000)
    } else if (typeof rawArgs === 'string') {
      out.detail = rawArgs.slice(0, 2000)
    }
    break
  }
  return out
}

function formatPendingApproval(ctx, pending) {
  const frame = pending?.frame || {}
  const src = pending?.source || {}
  const req = src.request || frame.request || {}
  const sessionId = String(frame.agentId || src.context?.agentId || '').trim()
  const toolName = typeof req.toolName === 'string' ? req.toolName : ''
  const callId = typeof req.callId === 'string' ? req.callId : ''
  const agent = src.context?.subject || getAgentById(ctx, sessionId)
  const callDetail = findToolCallInSession(agent, callId, toolName)
  const displayReason = resolveDisplayReason(req)
  const rawReason = typeof req.reason === 'string' ? req.reason.trim() : ''
  return {
    approvalId: String(pending.id || frame.eventId || ''),
    sessionId,
    toolName,
    callId,
    reason: rawReason,
    displayReason: displayReason || rawReason,
    command: callDetail.command,
    cwd: callDetail.cwd,
    description: callDetail.description,
    sandboxPermissions: callDetail.sandboxPermissions,
    detail: callDetail.detail || callDetail.command,
    options: [
      { id: 'allow_once', label: '允许一次' },
      { id: 'deny', label: '拒绝' },
    ],
  }
}

function collectPendingFromGateway(ctx, filterSessionId) {
  const gw = getTypertGateway(ctx)
  if (!gw || !(gw.pendingRemoteEvents instanceof Map)) {
    return { available: false, approvals: [], questions: [], approvalSessionIds: new Set() }
  }
  const approvals = []
  const questions = []
  const approvalSessionIds = new Set()
  for (const pending of gw.pendingRemoteEvents.values()) {
    const evName = pending?.frame?.event || pending?.source?.event || ''
    const sid = String(pending?.frame?.agentId || pending?.source?.context?.agentId || '').trim()
    if (evName === 'approval/request' && sid) {
      approvalSessionIds.add(sid)
    }
    if (filterSessionId && sid !== filterSessionId) continue
    if (evName === 'approval/request') {
      approvals.push(formatPendingApproval(ctx, pending))
    } else if (evName === 'user-questions/request') {
      questions.push({
        questionId: String(pending.id || pending?.frame?.eventId || ''),
        sessionId: sid,
        request: pending?.frame?.request || {},
      })
    }
  }
  return { available: true, approvals, questions, approvalSessionIds }
}

function mapDecisionToDshOutcome(decision) {
  const d = String(decision || '').trim().toLowerCase()
  if (d === 'allow_once' || d === 'allow_session' || d === 'allowed-once' || d === 'allow') {
    return 'allowed-once'
  }
  if (d === 'cancelled' || d === 'cancel') return 'cancelled'
  return 'rejected'
}

async function handleApprovalDecide(ctx, req, res) {
  const body = await readJsonBody(req)
  const sessionId = typeof body.sessionId === 'string' ? body.sessionId.trim() : ''
  const approvalId = typeof body.approvalId === 'string' ? body.approvalId.trim() : ''
  const decision = typeof body.decision === 'string' ? body.decision.trim() : ''
  if (!decision) {
    return sendJson(res, 400, { ok: false, code: 'INVALID_DECISION', error: 'decision required' })
  }
  const gw = getTypertGateway(ctx)
  if (!gw || !(gw.pendingRemoteEvents instanceof Map) || typeof gw.settleRemoteEvent !== 'function') {
    return sendJson(res, 503, {
      ok: false,
      code: 'GATEWAY_UNAVAILABLE',
      error: 'DSH 内部审批通道不可用，请在 DeepSeek Harness 桌面端手动处理',
    })
  }

  let target = null
  if (approvalId && gw.pendingRemoteEvents.has(approvalId)) {
    const candidate = gw.pendingRemoteEvents.get(approvalId)
    const candSid = String(candidate?.frame?.agentId || candidate?.source?.context?.agentId || '')
    const candEv = candidate?.frame?.event || candidate?.source?.event || ''
    if (candEv === 'approval/request' && (!sessionId || candSid === sessionId)) {
      target = candidate
    }
  }
  if (!target && sessionId && (!approvalId || approvalId.startsWith('dsh-file-'))) {
    for (const pending of gw.pendingRemoteEvents.values()) {
      const evName = pending?.frame?.event || pending?.source?.event || ''
      const sid = String(pending?.frame?.agentId || pending?.source?.context?.agentId || '')
      if (evName === 'approval/request' && sid === sessionId) {
        target = pending
        break
      }
    }
  }
  if (!target) {
    return sendJson(res, 404, {
      ok: false,
      code: 'APPROVAL_NOT_FOUND',
      error: '该待审批请求已失效或已在桌面端处理完成',
    })
  }

  const outcome = mapDecisionToDshOutcome(decision)
  const targetId = String(target.id || target?.frame?.eventId || approvalId)
  const targetSid = String(target?.frame?.agentId || target?.source?.context?.agentId || sessionId)
  gw.settleRemoteEvent(target, { kind: 'result', value: outcome })

  if (decision === 'abort' && targetSid && typeof ctx.sessionController?.abort === 'function') {
    try {
      await ctx.sessionController.abort({ sessionId: targetSid })
    } catch {
      // ignore best-effort abort errors after rejection
    }
  }

  return sendJson(res, 200, {
    ok: true,
    approvalId: targetId,
    sessionId: targetSid,
    outcome,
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
        const gw = getTypertGateway(ctx)
        return sendJson(res, 200, {
          ok: true,
          pid: process.pid,
          profile: 'desktop',
          supportsApproval: Boolean(gw?.pendingRemoteEvents instanceof Map),
        })
      }
      if (req.method === 'GET' && url.pathname === '/sessions') {
        const list = await ctx.sessionController.list({}, ac.signal)
        const pendingInfo = collectPendingFromGateway(ctx, '')
        const items = (list?.items || []).map((it) =>
          it && typeof it === 'object'
            ? { ...it, hasPendingApproval: pendingInfo.approvalSessionIds.has(it.sessionId) }
            : it,
        )
        return sendJson(res, 200, { ok: true, items })
      }
      if (req.method === 'GET' && url.pathname === '/pending') {
        const sid = url.searchParams.get('sessionId') || ''
        const gwPending = collectPendingFromGateway(ctx, sid)
        if (gwPending.available) {
          return sendJson(res, 200, {
            ok: true,
            supportsApproval: true,
            approvals: gwPending.approvals,
            questions: gwPending.questions,
          })
        }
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
        return sendJson(res, 200, {
          ok: true,
          supportsApproval: false,
          approvals,
          questions,
        })
      }
      if (req.method === 'POST' && url.pathname === '/approval/decide') {
        return await handleApprovalDecide(ctx, req, res)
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
