import { admin } from './admin.ts'

export type Env = { SUPABASE_URL: string; SUPABASE_ANON_KEY: string; SUPABASE_SERVICE_ROLE_KEY: string }

// Never send a secret key to the browser
function publicConfig(env: Env) {
  const key = env.SUPABASE_ANON_KEY ?? ''
  let role
  try { role = JSON.parse(atob(key.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).role } catch {}
  if (!env.SUPABASE_URL || !key || key.startsWith('sb_secret_') || role === 'service_role' || key === env.SUPABASE_SERVICE_ROLE_KEY)
    return new Response('Konfiqurasiya səhvdir', { status: 500 })
  return new Response(`const CONFIG = ${JSON.stringify({ url: env.SUPABASE_URL, key })}\n`,
    { headers: { 'content-type': 'text/javascript; charset=utf-8', 'cache-control': 'no-store' } })
}

export function makeWorker(createClient: any) {
  const db = (env: Env) => createClient(env.SUPABASE_URL, env.SUPABASE_SERVICE_ROLE_KEY, { auth: { persistSession: false } })
  return {
    async fetch(req: Request, env: Env) {
      const { pathname } = new URL(req.url)
      if (pathname === '/config.js') return publicConfig(env)
      if (pathname === '/api/admin') return admin(req, db(env))
      return new Response('Tapılmadı', { status: 404 })
    },
    async scheduled(_event: unknown, env: Env) {
      const { error } = await db(env).rpc('run_daily')
      if (error) throw error
    }
  }
}
