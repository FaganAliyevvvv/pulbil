const sb = supabase.createClient(CONFIG.url, CONFIG.key)
const $ = s => document.querySelector(s)
class Safe { constructor(s) { this.s = s } toString() { return this.s } }
const esc = v => v instanceof Safe ? v.s : Array.isArray(v) ? v.map(esc).join('') :
  String(v ?? '').replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`)
const h = (t, ...v) => new Safe(t.reduce((a, s, i) => a + esc(v[i - 1]) + s))
const azn = n => Number(n || 0).toFixed(2) + ' AZN'
const date = d => d ? d.slice(0, 10).split('-').reverse().join('.') : '—'
const today = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Baku' })
const sum = (a, k = 'amount') => a.reduce((t, x) => t + Number(x[k]), 0)
const get = async q => { const { data, error } = await q; if (error) throw error; return data }
const card = (t, v) => h`<section class="card">${t}<b>${v}</b></section>`
const badge = v => { const c = { 'Ödənilib': 'ok', 'Aktiv': 'ok', 'Qismən ödənilib': 'part', 'Yaxınlaşan': 'part', 'Ödənilməyib': 'no', 'Gecikmiş': 'no', 'Deaktiv': 'no' }[v]; return c ? h`<span class="badge ${c}">${v}</span>` : v }
const toast = m => { const d = document.createElement('div'); d.className = 'toast'; d.setAttribute('role', 'status'); d.textContent = m; document.body.append(d); setTimeout(() => d.remove(), 4000) }
const table = (head, rows) => rows.length ? h`<section class="tbl"><table><tr>${head.map(x => h`<th>${x}</th>`)}</tr>${rows.map(r => h`<tr>${r.map(c => h`<td>${badge(c)}</td>`)}</tr>`)}</table></section>` : h`<section>Məlumat yoxdur</section>`
const btn = (act, id, text) => h`<button data-act="${act}" data-id="${id}">${text}</button>`
const field = (name, label, type = 'text', value = '', req = true) =>
  h`<label>${label} <input name="${name}" type="${type}" value="${value}" step="0.01" ${req ? 'required' : ''}></label>`
const form = (id, body, text) => h`<section><form id="${id}">${body}<button>${text}</button></form></section>`
const wa = p => { let n = (p || '').replace(/\D/g, ''); if (n[0] === '0') n = '994' + n.slice(1)
  return n ? h`<a href="https://wa.me/${n}" target="_blank" rel="noopener">WhatsApp ilə əlaqə saxla</a>` : '' }
let me, edit, adminRows = [], recovering = location.hash.includes('type=recovery'), range = [today().slice(0, 8) + '01', today()]

const views = {
  async dashboard() {
    const month = today().slice(0, 7), from = new Date(month + '-01'); from.setMonth(from.getMonth() - 5)
    const [b, p, o] = await Promise.all([get(sb.from('student_balances').select('*')),
      get(sb.from('payments').select('*,students(first_name,last_name)').is('reversed_at', null).gte('paid_on', from.toISOString().slice(0, 10)).order('paid_on', { ascending: false })),
      get(sb.from('payment_obligations').select('amount,due_date').gte('due_date', month + '-01'))])
    const months = [...Array(6)].map((_, i) => { const d = new Date(from); d.setMonth(d.getMonth() + i); return d.toISOString().slice(0, 7) })
    const inc = months.map(m => sum(p.filter(x => x.paid_on.startsWith(m)))), max = Math.max(1, ...inc)
    return h`<div class="cards">${card('Gözlənilən aylıq gəlir', azn(sum(o.filter(x => x.due_date.startsWith(month)))))}${card('Bu ay alınan', azn(inc[5]))}${card('Ümumi borc', azn(sum(b, 'remaining')))}${card('Aktiv şagirdlər', b.filter(x => x.is_active).length)}</div>
    <div class="actions"><a href="#students">Şagird əlavə et</a><a href="#payments">Ödəniş qeyd et</a></div>
    <section>Aylıq gəlir${months.map((m, i) => h`<div class="month"><span>${m.split('-').reverse().join('.')}</span><div><div class="bar" style="width:${inc[i] / max * 100}%"></div></div><span>${azn(inc[i])}</span></div>`)}</section>
    <h3>Borclar və yaxınlaşan tarixlər</h3>${table(['Şagird', 'Borc', 'Son tarix'], b.filter(x => x.remaining > 0 || x.is_active).sort((x, y) => x.due_date.localeCompare(y.due_date)).slice(0, 15).map(x => [x.first_name + ' ' + x.last_name, azn(x.remaining), date(x.due_date)]))}
    <h3>Son ödənişlər</h3>${table(['Şagird', 'Məbləğ', 'Tarix'], p.slice(0, 5).map(x => [x.students.first_name + ' ' + x.students.last_name, azn(x.amount), date(x.paid_on)]))}`
  },
  async students() {
    const b = await get(sb.from('student_balances').select('*').order('first_name'))
    const s = edit ? await get(sb.from('students').select('*').eq('id', edit).single()) : {}
    return h`<h2>Şagirdlər</h2>${form('student', h`${field('first_name', 'Ad', 'text', s.first_name)}${field('last_name', 'Soyad', 'text', s.last_name)}${field('phone', 'Telefon', 'tel', s.phone, false)}${field('monthly_fee', 'Aylıq ödəniş', 'number', s.monthly_fee)}${edit ? '' : field('first_due_date', 'İlk ödəniş tarixi', 'date', today())}`, edit ? 'Yadda saxla' : 'Əlavə et')}
    <input id="search" placeholder="Axtar: ad və ya status">
    ${table(['Şagird', 'Aylıq', 'Əvvəlki borc', 'Cari ay', 'Ödənilib', 'Qalıq', 'Status', 'Növbəti tarix', ''], b.map(x => [x.first_name + ' ' + x.last_name + (x.is_active ? '' : ' (deaktiv)'), azn(x.monthly_fee), azn(x.previous_debt), azn(x.current_fee), azn(x.paid), azn(x.remaining), x.status, date(x.due_date), h`${btn('edit', x.id, 'Düzəlt')}${btn(x.is_active ? 'off' : 'on', x.id, x.is_active ? 'Deaktiv et' : 'Aktiv et')} ${wa(x.phone)}`]))}`
  },
  async payments() {
    const [b, p] = await Promise.all([get(sb.from('student_balances').select('*').order('first_name')),
      get(sb.from('payments').select('*,students(first_name,last_name)').order('seq', { ascending: false }).limit(200))])
    return h`<h2>Ödənişlər</h2>${form('payment', h`<input type="hidden" name="p_request_id" value="${crypto.randomUUID()}"><select name="p_student" required>${b.map(x => h`<option value="${x.id}">${x.first_name} ${x.last_name} — borc ${azn(x.remaining)}</option>`)}</select>${field('p_amount', 'Məbləğ', 'number')}${field('p_paid_on', 'Tarix', 'date', today())}${field('p_note', 'Qeyd', 'text', '', false)}`, 'Ödənişi saxla')}
    ${table(['Şagird', 'Məbləğ', 'Tarix', 'Qeyd', ''], p.map(x => [x.students.first_name + ' ' + x.students.last_name, azn(x.amount), date(x.paid_on), x.note, x.reversed_at ? 'Ləğv edilib: ' + x.reversal_reason : btn('reverse', x.id, 'Ləğv et')]))}`
  },
  async reports() {
    const [p, o, b] = await Promise.all([get(sb.from('payments').select('amount,paid_on').is('reversed_at', null).gte('paid_on', range[0]).lte('paid_on', range[1]).order('paid_on')),
      get(sb.from('payment_obligations').select('status').gte('due_date', range[0]).lte('due_date', range[1])),
      get(sb.from('student_balances').select('remaining'))])
    const group = n => Object.entries(p.reduce((a, x) => { const k = x.paid_on.slice(0, n); a[k] = (a[k] || 0) + Number(x.amount); return a }, {})).map(([k, v]) => [k.split('-').reverse().join('.'), azn(v)])
    return h`<h2>Hesabatlar</h2>${form('range', h`${field('from', 'Başlanğıc', 'date', range[0])}${field('to', 'Son', 'date', range[1])}`, 'Göstər')}
    <div class="cards">${card('Toplanan', azn(sum(p)))}${card('Hazırkı ümumi borc', azn(sum(b, 'remaining')))}${['Ödənilib', 'Qismən ödənilib', 'Ödənilməyib'].map(s => card(s, o.filter(x => x.status === s).length))}</div>
    ${table(['Gün', 'Gəlir'], group(10))}${table(['Ay', 'Gəlir'], group(7))}${table(['İl', 'Gəlir'], group(4))}`
  },
  async notifications() {
    const n = await get(sb.from('notifications').select('*').order('created_at', { ascending: false }).limit(100))
    return h`<h2>Bildirişlər</h2>${table(['Növ', 'Mesaj', ''], n.map(x => [x.type === 'overdue' ? 'Gecikmiş' : 'Yaxınlaşan', x.message, x.read_at ? 'Oxunub' : btn('read', x.id, 'Oxundu')]))}`
  },
  async admin() {
    adminRows = await api({ action: 'list' })
    const exp = t => (Array.isArray(t.subscriptions) ? t.subscriptions[0] : t.subscriptions)?.expires_on
    const live = adminRows.filter(t => exp(t) >= today()).length, on = adminRows.filter(t => t.is_active).length
    return h`<h2>Super Admin</h2><div class="cards">${card('Müəllimlər', adminRows.length)}${card('Aktiv', on)}${card('Deaktiv', adminRows.length - on)}${card('Aktiv abunə', live)}${card('Bitmiş abunə', adminRows.length - live)}</div>
    ${form('teacher', h`${field('full_name', 'Ad Soyad')}${field('email', 'E-poçt', 'email')}${field('password', 'Şifrə (min. 10)', 'password')}${field('expires_on', 'Abunə bitir', 'date')}`, 'Müəllim yarat')}
    ${table(['Ad', 'E-poçt', 'Qeydiyyat', 'Status', 'Abunə', ''], adminRows.map(t => [t.full_name, t.email, date(t.created_at), t.is_active ? 'Aktiv' : 'Deaktiv', date(exp(t)) + (exp(t) >= today() ? '' : ' (bitib)'), h`${btn('toggle', t.id, t.is_active ? 'Deaktiv et' : 'Aktiv et')}${btn('sub', t.id, 'Abunə')}${btn('reset', t.id, 'Şifrə linki')}`]))}`
  }
}

async function api(body) {
  const { data } = await sb.auth.getSession()
  const r = await fetch('/api/admin', { method: 'POST', body: JSON.stringify(body), headers: { authorization: 'Bearer ' + data.session.access_token } })
  const j = await r.json(); if (!r.ok) throw Error(j.error); return j
}

async function render() {
  try {
    if (recovering) return $('#app').innerHTML = h`<main>${form('newpass', field('password', 'Yeni şifrə', 'password'), 'Yadda saxla')}</main>`
    const { data: { session } } = await sb.auth.getSession()
    if (!session) return $('#app').innerHTML = h`<main class="login"><h1>Pul-Bil</h1><p>PULUNU BİL. QAZANCINI İZLƏ.</p>${form('login', h`${field('email', 'E-poçt', 'email')}${field('password', 'Şifrə', 'password')}`, 'Daxil ol')}<button data-act="forgot">Şifrəni unutdum</button></main>`
    me = await get(sb.from('profiles').select('*').eq('id', session.user.id).single())
    const admin = me.role === 'super_admin'
    const menu = admin ? { admin: 'İdarəetmə' } : { dashboard: 'Panel', students: 'Şagirdlər', payments: 'Ödənişlər', reports: 'Hesabatlar', notifications: 'Bildirişlər' }
    let page = location.hash.slice(1); if (!menu[page]) page = Object.keys(menu)[0]
    let warn = ''
    if (!me.is_active) warn = 'Hesabınız deaktivdir.'
    else if (!admin) {
      const s = await get(sb.from('subscriptions').select('expires_on').maybeSingle())
      if (!s || s.expires_on < today()) warn = 'Abunəlik bitib: yalnız baxış mümkündür.'
      const { count } = await sb.from('notifications').select('id', { count: 'exact', head: true }).is('read_at', null)
      if (count) menu.notifications += ` (${count})`
    }
    const body = me.is_active ? await views[page]() : ''
    $('#app').innerHTML = h`<nav><h2>Pul-Bil</h2>${Object.entries(menu).map(([k, v]) => h`<a href="#${k}" class="${k === page ? 'on' : ''}">${v}</a>`)}<button data-act="logout">Çıxış</button></nav><main>${warn ? h`<section>${warn}</section>` : ''}${body}</main>`
  } catch (e) { toast('Xəta: ' + e.message) }
}

document.addEventListener('submit', async e => {
  e.preventDefault()
  const f = e.target, v = Object.fromEntries(new FormData(f)), b = f.querySelector('button')
  b.disabled = true
  try {
    if (f.id === 'login') { const { error } = await sb.auth.signInWithPassword(v); if (error) throw Error('E-poçt və ya şifrə yanlışdır') }
    if (f.id === 'newpass') { const { error } = await sb.auth.updateUser(v); if (error) throw error; recovering = false }
    if (f.id === 'student') { await get(edit ? sb.from('students').update(v).eq('id', edit).select('id').single() : sb.from('students').insert(v)); edit = null }
    if (f.id === 'payment') await get(sb.rpc('record_payment', v))
    if (f.id === 'teacher') await api({ action: 'create', ...v })
    if (f.id === 'range') range = [v.from, v.to]
    if (f.id !== 'login' && f.id !== 'range') toast('Uğurla yadda saxlanıldı')
    await render()
  } catch (err) { toast('Xəta: ' + err.message); b.disabled = false }
})

document.addEventListener('click', async e => {
  const { act, id } = e.target.dataset; if (!act) return
  try {
    if (act === 'logout') { edit = null; await sb.auth.signOut() }
    if (act === 'forgot') { const email = prompt('E-poçt'); if (!email) return
      await sb.auth.resetPasswordForEmail(email, { redirectTo: location.origin }); return toast('Hesab varsa, link göndərildi') }
    if (act === 'edit') edit = id
    if ((act === 'on' || act === 'off') && confirm('Təsdiq edirsiniz?')) await get(sb.from('students').update({ is_active: act === 'on' }).eq('id', id).select('id').single())
    if (act === 'reverse') { const p_reason = prompt('Ləğv səbəbi'); if (!p_reason) return; await get(sb.rpc('reverse_payment', { p_payment: id, p_reason })) }
    if (act === 'read') await get(sb.from('notifications').update({ read_at: new Date().toISOString() }).eq('id', id).select('id').single())
    const t = adminRows.find(x => x.id === id)
    if (act === 'toggle' && confirm('Təsdiq edirsiniz?')) await api({ action: 'set_active', id, is_active: !t.is_active })
    if (act === 'sub') { const expires_on = prompt('Bitmə tarixi (İİİİ-AA-GG)'); if (!expires_on) return; await api({ action: 'set_subscription', id, expires_on }) }
    if (act === 'reset') { await sb.auth.resetPasswordForEmail(t.email, { redirectTo: location.origin }); return toast('Link göndərildi') }
    await render()
  } catch (err) { toast('Xəta: ' + err.message) }
})
document.addEventListener('input', e => { if (e.target.id === 'search') document.querySelectorAll('table tr:has(td)').forEach(r => r.hidden = !r.textContent.toLocaleLowerCase('az').includes(e.target.value.toLocaleLowerCase('az'))) })
addEventListener('hashchange', () => { edit = null; render() })
sb.auth.onAuthStateChange(ev => { if (ev === 'PASSWORD_RECOVERY') { recovering = true; setTimeout(render) } })
render()
