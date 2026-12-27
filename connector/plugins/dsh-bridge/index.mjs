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

function expandHome(targetPath) {
  if (!targetPath || typeof targetPath !== 'string') return ''
  const t = targetPath.trim()
  if (t === '~') return os.homedir()
  if (t.startsWith('~/') || t.startsWith('~\\')) return path.join(os.homedir(), t.slice(2))
  return t
}

async function handleCreate(ctx, req, res, signal) {
  const body = await readJsonBody(req)
  const rawCwd = expandHome(typeof body.cwd === 'string' ? body.cwd : '')
  let cwd = os.homedir()
  if (rawCwd && rawCwd !== '/' && rawCwd !== '\\') {
    cwd = path.resolve(rawCwd)
    if (!isExistingDir(cwd)) {
      try { fs.mkdirSync(cwd, { recursive: true }) } catch (err) {
        return sendJson(res, 400, {
          ok: false, code: 'WORKDIR_CREATE_FAILED',
          error: `无法创建工作目录：${cwd}（${err instanceof Error ? err.message : String(err)}）`,
          fixHint: '请检查目录路径与读写权限后重试。',
        })
      }
      if (!isExistingDir(cwd)) {
        return sendJson(res, 400, { ok: false, code: 'WORKDIR_CREATE_FAILED', error: `目标路径不是有效目录：${cwd}`, fixHint: '请检查目录路径与读写权限后重试。' })
      }
    }
  } else if (!isExistingDir(cwd)) {
    return sendJson(res, 400, { ok: false, code: 'WORKDIR_CREATE_FAILED', error: `工作目录不存在：${cwd}`, fixHint: '请确认本机目录有效后再创建 DSH 会话。' })
  }
  const registry = ctx.workspaceRegistry
  let workspaceId = findWorkspaceIdByPath(registry, cwd)
  let workspaceCreated = false
  if (!workspaceId && typeof registry?.resolveByPath === 'function') {
    try { workspaceId = (await registry.resolveByPath(cwd))?.id } catch {}
  }
  if (!workspaceId && typeof registry?.create === 'function') {
    try {
      const ws = await registry.create(cwd)
      if (ws?.id) { workspaceId = ws.id; workspaceCreated = true }
    } catch {}
  }
  const created = await ctx.sessionController.create(workspaceId ? { workspaceId } : { cwd })
  const sessionId = created?.sessionId
  if (sessionId && body.prompt && String(body.prompt).trim().length > 0) {
    const promptRes = await ctx.sessionController.prompt(
      { sessionId, requestId: crypto.randomUUID(), content: [{ type: 'text', text: String(body.prompt) }] },
      signal,
    )
    if (promptRes && promptRes.accepted === false) {
      return sendJson(res, 409, {
        ok: false, sessionId, accepted: false, code: 'PROMPT_REJECTED',
        error: 'DSH 会话已创建，但首条消息未被桌面端接受。',
        fixHint: '请在 DeepSeek Harness 桌面端检查该会话状态后重试。',
      })
    }
  }
  return sendJson(res, 200, { ok: true, sessionId, workspaceId: workspaceId || null, workspaceCreated, mode: 'desktop_live' })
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
const CORDIS_ROOT = Symbol.for('cordis.root')

function unwrapService(svc) {
  if (!svc || typeof svc !== 'object') return null
  return svc[CORDIS_ORIGINAL] || svc
}

function getService(ctx, serviceName) {
  if (!ctx) return null
  const root = ctx[CORDIS_ROOT] || ctx
  const getters = [
    () => (typeof ctx.get === 'function' ? ctx.get(serviceName) : null),
    () => (typeof root?.get === 'function' ? root.get(serviceName) : null),
    () => (typeof ctx.reflect?.get === 'function' ? ctx.reflect.get(serviceName, false) : null),
    () => (typeof root?.reflect?.get === 'function' ? root.reflect.get(serviceName, false) : null),
    () => ctx[serviceName],
  ]
  for (const getter of getters) {
    try {
      const val = getter()
      if (val) return unwrapService(val)
    } catch {
      // ignore isolated/unavailable service lookup
    }
  }
  return null
}

function getTypertGateway(ctx) {
  return getService(ctx, 'typertGateway')
}

function normalizeSessionId(raw) {
  let sid = String(raw || '').trim()
  while (sid.startsWith('session-session-')) sid = sid.slice(8)
  return sid
}

function isSameSessionId(a, b) {
  const na = normalizeSessionId(a)
  const nb = normalizeSessionId(b)
  if (!na || !nb) return false
  if (na === nb) return true
  const sa = na.startsWith('session-') ? na.slice(8) : na
  const sb = nb.startsWith('session-') ? nb.slice(8) : nb
  return sa === sb
}

function getAgentById(ctx, sessionId) {
  if (!sessionId) return null
  const raw = getService(ctx, 'agents')
  if (raw && typeof raw.get === 'function') {
    try {
      return raw.get(sessionId) || raw.get(normalizeSessionId(sessionId)) || null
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
    const sid = normalizeSessionId(pending?.frame?.agentId || pending?.source?.context?.agentId || '')
    if (evName === 'approval/request' && sid) {
      approvalSessionIds.add(sid)
    }
    if (filterSessionId && !isSameSessionId(sid, filterSessionId)) continue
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
  if (['allow_once', 'allow_session', 'allowed-once', 'allow', 'approve', 'approved'].includes(d)) {
    return 'allowed-once'
  }
  return d === 'cancelled' || d === 'cancel' ? 'cancelled' : 'rejected'
}

function findPendingApprovalTarget(gw, sessionId, approvalId) {
  if (approvalId && gw.pendingRemoteEvents.has(approvalId)) {
    const candidate = gw.pendingRemoteEvents.get(approvalId)
    const candSid = String(candidate?.frame?.agentId || candidate?.source?.context?.agentId || '')
    const candEv = candidate?.frame?.event || candidate?.source?.event || ''
    if (candEv === 'approval/request' && (!sessionId || isSameSessionId(candSid, sessionId))) {
      return candidate
    }
  }
  const sessionMatches = []
  for (const pending of gw.pendingRemoteEvents.values()) {
    const evName = pending?.frame?.event || pending?.source?.event || ''
    if (evName !== 'approval/request') continue
    const sid = String(pending?.frame?.agentId || pending?.source?.context?.agentId || '')
    const pid = String(pending.id || '')
    const eid = String(pending?.frame?.eventId || '')
    const callId = String(pending?.source?.request?.callId || pending?.frame?.request?.callId || '')
    if (
      approvalId &&
      (approvalId === pid || approvalId === eid || (callId && approvalId === callId)) &&
      (!sessionId || isSameSessionId(sid, sessionId))
    ) {
      return pending
    }
    if (sessionId && isSameSessionId(sid, sessionId)) {
      sessionMatches.push(pending)
    }
  }
  if (sessionMatches.length > 0 && (!approvalId || approvalId.startsWith('dsh-file-'))) {
    return sessionMatches[0]
  }
  return null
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

  const target = findPendingApprovalTarget(gw, sessionId, approvalId)
  if (!target) {
    return sendJson(res, 404, {
      ok: false,
      code: 'APPROVAL_NOT_FOUND',
      error: '该待审批请求已失效或已在桌面端处理完成',
      pendingCount: gw.pendingRemoteEvents.size,
    })
  }

  const outcome = mapDecisionToDshOutcome(decision)
  const targetId = String(target.id || target?.frame?.eventId || approvalId)
  const targetSid = String(target?.frame?.agentId || target?.source?.context?.agentId || sessionId)
  gw.settleRemoteEvent(target, { kind: 'result', value: outcome })

  if (decision === 'abort' && targetSid) {
    const sc = ctx.sessionController
    const cancelFn = typeof sc?.cancel === 'function' ? sc.cancel.bind(sc)
      : typeof sc?.abort === 'function' ? sc.abort.bind(sc) : null
    if (cancelFn) {
      try { await cancelFn({ sessionId: targetSid }) } catch {}
    }
  }

  return sendJson(res, 200, {
    ok: true, approvalId: targetId, sessionId: targetSid, outcome, mode: 'desktop_live',
  })
}

async function handlePending(ctx, url, res, signal) {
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
    const r = await ctx.sessionController.listPendingApprovals({ sessionId: sid }, signal)
    approvals = r?.items || r || []
  }
  if (typeof ctx.sessionController.listPendingQuestions === 'function') {
    const r = await ctx.sessionController.listPendingQuestions({ sessionId: sid }, signal)
    questions = r?.items || r || []
  }
  return sendJson(res, 200, { ok: true, supportsApproval: false, approvals, questions })
}

async function routeRequest(ctx, req, res, url, signal) {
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
    const list = await ctx.sessionController.list({}, signal)
    const pendingInfo = collectPendingFromGateway(ctx, '')
    const items = (list?.items || []).map((it) =>
      it && typeof it === 'object'
        ? { ...it, hasPendingApproval: pendingInfo.approvalSessionIds.has(normalizeSessionId(it.sessionId)) }
        : it,
    )
    return sendJson(res, 200, { ok: true, items })
  }
  if (req.method === 'GET' && url.pathname === '/pending') return await handlePending(ctx, url, res, signal)
  if (req.method === 'POST' && url.pathname === '/approval/decide') return await handleApprovalDecide(ctx, req, res)
  if (req.method === 'POST' && url.pathname === '/create') return await handleCreate(ctx, req, res, signal)
  if (req.method === 'POST' && url.pathname === '/prompt') return await handlePrompt(ctx, req, res, signal)
  return sendJson(res, 404, { ok: false, error: 'not_found' })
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
    res.on('close', () => { if (!res.writableEnded) ac.abort() })
    try {
      return await routeRequest(ctx, req, res, url, ac.signal)
    } catch (err) {
      return sendJson(res, 500, { ok: false, error: err instanceof Error ? err.message : String(err) })
    }
  })

  ctx.effect(() => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address()
      if (addr && typeof addr === 'object') {
        fs.mkdirSync(stateDir, { recursive: true, mode: 0o700 })
        fs.writeFileSync(stateFile, JSON.stringify({ port: addr.port, token, pid: process.pid }, null, 2), {
          mode: 0o600,
        })
      }
    })
    return () => {
      server.close()
      try {
        if (fs.existsSync(stateFile) && JSON.parse(fs.readFileSync(stateFile, 'utf8')).pid === process.pid) {
          fs.unlinkSync(stateFile)
        }
      } catch {}
    }
  })
}
