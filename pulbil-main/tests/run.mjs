import assert from 'node:assert'
import { execSync } from 'node:child_process'
import { makeWorker } from '../src/app.ts'

let role = 'teacher', deleted = false, rpc
const q = () => { const o = { select: () => o, eq: () => o, single: async () => ({ data: { role, is_active: true } }), insert: async () => ({ error: Error('x') }) }; return o }
const worker = makeWorker(() => ({ from: q, rpc: async n => (rpc = n, {}), auth: { getUser: async t => ({ data: { user: t ? { id: '1' } : null } }), admin: {
  createUser: async () => ({ data: { user: { id: '2' } } }), deleteUser: async () => (deleted = true, {}) } } }))
const env = { SUPABASE_URL: 'https://x.supabase.co', SUPABASE_ANON_KEY: 'anon', SUPABASE_SERVICE_ROLE_KEY: 'srv' }
const config = key => worker.fetch(new Request('http://x/config.js'), { ...env, SUPABASE_ANON_KEY: key })
assert((await (await config('anon')).text()).includes('"anon"'))
for (const bad of ['srv', 'sb_secret_x', '', 'a.' + btoa('{"role":"service_role"}') + '.b']) assert.equal((await config(bad)).status, 500)
const call = async (body, token = 't') => (await worker.fetch(new Request('http://x/api/admin', { method: 'POST', body: JSON.stringify(body), headers: token ? { authorization: 'Bearer ' + token } : {} }), env)).status
assert.equal(await call({}, ''), 401); assert.equal(await call({ action: 'list' }), 403)
role = 'super_admin'; console.error = () => {}
const good = { action: 'create', email: 'a@b.az', full_name: 'A', password: '1234567890', expires_on: '2027-01-01' }
assert.equal(await call({ ...good, expires_on: '2027-02-31' }), 400); assert.equal(await call({ ...good, password: 'short' }), 400)
assert.equal(await call(good), 400); assert(deleted)
await worker.scheduled({}, env); assert.equal(rpc, 'run_daily')
execSync('node --check public/app.js')
console.log('all tests passed')
