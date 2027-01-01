const reply = (body: unknown, status = 200) => Response.json(body, { status })

export async function admin(req: Request, db: any) {
  if (req.method !== 'POST') return reply({ error: 'Method' }, 405)
  const token = req.headers.get('authorization')?.replace('Bearer ', '') ?? ''
  const { data: { user } } = await db.auth.getUser(token)
  if (!user) return reply({ error: 'Giriş tələb olunur' }, 401)
  const { data: me } = await db.from('profiles').select('role,is_active').eq('id', user.id).single()
  if (me?.role !== 'super_admin' || !me.is_active) return reply({ error: 'İcazə yoxdur' }, 403)

  try {
    const b = await req.json()
    const check = <T extends { error: unknown }>(r: T) => { if (r.error) throw r.error; return r }

    if (b.action === 'list') {
      const { data } = check(await db.from('profiles')
        .select('id,full_name,is_active,created_at,subscriptions(expires_on)').eq('role', 'teacher'))
      const users = check(await db.auth.admin.listUsers({ perPage: 1000 })).data.users
      return reply(data!.map((t: any) => ({ ...t, email: users.find((u: any) => u.id === t.id)?.email })))
    }
    const isDate = (d: unknown) => typeof d === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(d) && !isNaN(Date.parse(d)) && new Date(d).toISOString().startsWith(d)
    if (['create', 'set_subscription'].includes(b.action) && !isDate(b.expires_on)) return reply({ error: 'Tarix yanlışdır' }, 400)
    if (b.action === 'create' && !(/^\S+@\S+\.\S+$/.test(b.email ?? '') && String(b.full_name ?? '').trim()))
      return reply({ error: 'Ad və ya e-poçt yanlışdır' }, 400)
    if (b.action === 'set_active' && typeof b.is_active !== 'boolean') return reply({ error: 'Status yanlışdır' }, 400)
    if (b.password !== undefined && String(b.password).length < 10)
      return reply({ error: 'Şifrə ən azı 10 simvol olmalıdır' }, 400)

    if (b.action === 'create') {
      if (!b.password) return reply({ error: 'Şifrə tələb olunur' }, 400)
      const { data } = check(await db.auth.admin.createUser({
        email: b.email, password: b.password, email_confirm: true,
        user_metadata: { full_name: b.full_name } }))
      const sub = await db.from('subscriptions').insert({ teacher_id: data.user!.id, expires_on: b.expires_on })
      if (sub.error) { check(await db.auth.admin.deleteUser(data.user!.id)); throw sub.error } // no half-created accounts
      return reply({ id: data.user!.id })
    }

    const { data: target } = await db.from('profiles').select('role').eq('id', b.id).single()
    if (target?.role !== 'teacher') return reply({ error: 'Müəllim tapılmadı' }, 404)

    if (b.action === 'set_active')
      check(await db.from('profiles').update({ is_active: b.is_active === true }).eq('id', b.id))
    else if (b.action === 'reset_password' && b.password)
      check(await db.auth.admin.updateUserById(b.id, { password: b.password }))
    else if (b.action === 'set_subscription')
      check(await db.from('subscriptions').upsert({ teacher_id: b.id, expires_on: b.expires_on }))
    else return reply({ error: 'Naməlum əməliyyat' }, 400)
    return reply({ ok: true })
  } catch (e) {
    console.error(e)
    return reply({ error: 'Əməliyyat alınmadı' }, 400)
  }
}
