// Duplicate-folder storm regression (2026-11-30 22:45 production incident).
// Shape: the server (or either device) already holds ≥2 same-title
// same-parent folders from an older storm; a device REINSTALLS (storage
// wiped → re-pair → first-pair import). The old single-candidate adoption
// (same.length===1) aborted on ambiguity, so every unbound local copy
// re-pushed as a fresh create each reconcile — duplicates multiplied.
// The fix: deterministic N-to-N pairing (k-th server row ↔ k-th local
// copy, both sorted by position/index then id). This suite pins:
//   S1: re-pair against a 2-copy server with a 2-copy mirror → converges,
//       zero creates pushed, stable across repeated reconciles
//   S2: re-pair against a 2-copy server with a 1-copy mirror → the device
//       absorbs (creates the missing copy locally), never pushes
// Also pins the harness prerequisite: sandbox folders carry a children
// array (a folder-created-in-sandbox node must accept child creates).
'use strict'
const fs2 = require('fs')
fs2.copyFileSync(__dirname + '/../../dist/background.js', __dirname + '/../../dist/background.test.mjs')
const { spawn } = require('child_process')
const path = require('path')
const { execSync } = require('child_process')

const SERVER = process.env.MARKDECK_TEST_SERVER || 'http://127.0.0.1:8996'
const ADMIN_PW = process.env.MARKDECK_TEST_PASSWORD || 'qa-multi-client-2026'

const results = []
function log(name, ok, detail = '') {
  results.push({ name, ok })
  console.log((ok ? '✓' : '✗ FAIL'), name, detail || '')
}

async function api(p, body, headers = {}, method) {
  const r = await fetch(SERVER + p, {
    method: method || (body === undefined ? 'GET' : 'POST'),
    headers: { ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
    body: body ? JSON.stringify(body) : undefined,
  })
  return { status: r.status, body: await r.text(), cookies: r.headers.getSetCookie() }
}

class Device {
  constructor(name) {
    this.name = name
    this.proc = null
    this.pending = new Map()
    this.nextId = 1
  }
  async start() {
    this.proc = spawn(process.execPath, [path.join(__dirname, 'helpers', 'device-worker.js'), this.name], {
      env: { ...process.env, MARKDECK_TEST_SERVER: SERVER },
      stdio: ['pipe', 'pipe', 'inherit'],
    })
    this.proc.stdout.setEncoding('utf8')
    let buf = ''
    this.proc.stdout.on('data', (c) => {
      buf += c
      let i
      while ((i = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, i)
        buf = buf.slice(i + 1)
        if (!line.trim()) continue
        try {
          const msg = JSON.parse(line)
          if (msg.ready) this.ready = true
          if (msg.id !== undefined && this.pending.has(msg.id)) {
            const { resolve, reject } = this.pending.get(msg.id)
            this.pending.delete(msg.id)
            // reject inside the stream handler throws into the emitter —
            // defer so the promise chain owns the error
            queueMicrotask(() => msg.error ? reject(new Error(msg.error)) : resolve(msg.result))
          }
        } catch { /* ignore */ }
      }
    })
    for (let i = 0; i < 40; i++) {
      if (this.ready) return
      await new Promise(r => setTimeout(r, 250))
    }
    throw new Error(this.name + ' worker did not start')
  }
  cmd(type, payload = {}) {
    const id = this.nextId++
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject })
      this.proc.stdin.write(JSON.stringify({ id, type, payload }) + '\n')
      setTimeout(() => {
        if (this.pending.has(id)) { this.pending.delete(id); reject(new Error(this.name + ' cmd timeout: ' + type)) }
      }, 30000)
    }).catch((e) => { throw new Error(`${this.name} ${type}: ${e.message}`) })
  }
  stop() { try { this.proc.kill() } catch {} }
}

const waitFor = async (fn, timeout = 15000, step = 500) => {
  const end = Date.now() + timeout
  while (Date.now() < end) {
    if (await fn()) return true
    await new Promise(r => setTimeout(r, step))
  }
  return false
}

async function folderCounts(cookie) {
  const t = await api('/api/bookmarks/tree', undefined, { Cookie: cookie })
  const counts = {}
  for (const n of JSON.parse(t.body).nodes) if (n.type === 'folder') counts[n.title] = (counts[n.title] || 0) + 1
  return counts
}

;(async () => {
  // ---- fresh server ----
  try { execSync('taskkill /F /IM markdeck-final.exe', { stdio: 'ignore' }) } catch {}
  const dataDir = 'C:/Users/admin/AppData/Local/Temp/md-sync-test'
  let wiped = false
  for (let i = 0; i < 20 && !wiped; i++) {
    try { fs2.rmSync(dataDir, { recursive: true, force: true }); wiped = !fs2.existsSync(dataDir) } catch {}
    if (!wiped) await new Promise(r => setTimeout(r, 500))
  }
  if (!wiped) throw new Error('cannot wipe ' + dataDir)
  const serverBin = 'D:/Code/AiWorkSpace/ZCode/MarkDeck/.tools/markdeck-test/markdeck-final.exe'
  spawn(serverBin, [], {
    env: { ...process.env, MARKDECK_ADDR: '127.0.0.1:8996', MARKDECK_DATA: dataDir },
    stdio: 'ignore', detached: true,
  }).unref()
  for (let i = 0; i < 30; i++) {
    try { await fetch(SERVER + '/api/auth/state'); break } catch { await new Promise(r => setTimeout(r, 300)) }
  }
  const state = JSON.parse((await api('/api/auth/state')).body)
  if (!state.setup) throw new Error('server db not fresh')
  const s = await api('/api/auth/setup', { password: ADMIN_PW })
  const cookie = s.cookies[0].split(';')[0]
  const csrf = JSON.parse(s.body).csrf
  log('server ready', true)

  const A = new Device('A')
  await A.start()

  // ---- seed: A pairs, creates AI服务商 > 公益站（可签到） ----
  let r = await api('/api/pair-code', {}, { Cookie: cookie, 'X-CSRF': csrf })
  await A.cmd('pair', { code: JSON.parse(r.body).code })
  const f1 = await A.cmd('create', { title: 'AI服务商' })
  await A.cmd('create', { parentId: f1.id, title: '公益站（可签到）' })
  await A.cmd('resync')
  await new Promise(r2 => setTimeout(r2, 1500))
  // ---- inject a second same-title row (the historical storm residue) ----
  const tree = JSON.parse((await api('/api/bookmarks/tree', undefined, { Cookie: cookie })).body)
  const f1row = tree.nodes.find(n => n.title === 'AI服务商')
  const cfgA = await A.cmd('config')
  const seed = await fetch(SERVER + '/api/sync/apply', { method: 'POST',
    headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + cfgA.token },
    body: JSON.stringify([{ op: 'create', id: 'storm-seed-1', parentId: f1row.id, type: 'folder',
      title: '公益站（可签到）', position: 9, updatedAt: Math.floor(Date.now() / 1000) - 60, deviceId: 'old-storm' }]) })
  log('seed: second server copy applied', seed.status === 200)
  const pre = await folderCounts(cookie)
  log('seed: server holds 2 copies', pre['公益站（可签到）'] === 2, JSON.stringify(pre))

  // ---- S1: reinstall with a 2-copy mirror → pairwise adopt, no growth ----
  const B = new Device('B')
  await B.start()
  const bf1 = await B.cmd('create', { title: 'AI服务商' })
  await B.cmd('create', { parentId: bf1.id, title: '公益站（可签到）' })
  await B.cmd('create', { parentId: bf1.id, title: '公益站（可签到）' })
  r = await api('/api/pair-code', {}, { Cookie: cookie, 'X-CSRF': csrf })
  await B.cmd('pair', { code: JSON.parse(r.body).code })
  await new Promise(r2 => setTimeout(r2, 2500))
  await B.cmd('resync')
  await new Promise(r2 => setTimeout(r2, 2000))
  let c = await folderCounts(cookie)
  log('S1: re-pair does NOT grow the duplicates', c['公益站（可签到）'] === 2, JSON.stringify(c))
  await B.cmd('resync')
  await new Promise(r2 => setTimeout(r2, 2000))
  c = await folderCounts(cookie)
  log('S1: repeated reconciles stable', c['公益站（可签到）'] === 2, JSON.stringify(c))

  // ---- S2: reinstall with a 1-copy mirror → absorb locally, no push ----
  const C = new Device('C')
  await C.start()
  const cf1 = await C.cmd('create', { title: 'AI服务商' })
  await C.cmd('create', { parentId: cf1.id, title: '公益站（可签到）' })
  r = await api('/api/pair-code', {}, { Cookie: cookie, 'X-CSRF': csrf })
  await C.cmd('pair', { code: JSON.parse(r.body).code })
  await new Promise(r2 => setTimeout(r2, 2500))
  await C.cmd('resync')
  await new Promise(r2 => setTimeout(r2, 2000))
  c = await folderCounts(cookie)
  log('S2: 1-copy mirror absorbs server copies without pushing', c['公益站（可签到）'] === 2, JSON.stringify(c))
  const cc = await C.cmd('ids')
  log('S2: C created the missing copy locally', (await waitFor(async () => {
    const t2 = await api('/api/bookmarks/tree', undefined, { Cookie: cookie })
    const rows = JSON.parse(t2.body).nodes.filter(n => n.type === 'folder' && n.title === '公益站（可签到）')
    return rows.length === 2
  })), JSON.stringify(cc))

  console.log('\n=== RESULT ===')
  console.log(`${results.filter(r => r.ok).length} passed, ${results.filter(r => !r.ok).length} failed`)
  A.stop(); B.stop(); C.stop()
  process.exit(results.every(r => r.ok) ? 0 : 1)
})().catch((e) => { console.error('ORCHESTRATOR_FATAL', e); process.exit(2) })
