# =====================================================================
# חיים דרך מספרים — בדיקת דפדפן מול Staging בלבד: מסלול חינם שולח 🎯, התאמה הדדית בלי צ'אט, מסלולים בתשלום ללא שינוי.
# משתמשי בדיקה נוצרים ישירות במסד (מאומתים, בלי שליחת מיילים), נמחקים בסוף ובכל כישלון. בלי חיובים.
# =====================================================================
import base64, json, os, random, string, subprocess, sys, http.server, threading, functools
from playwright.sync_api import sync_playwright

DB = os.environ['STAGING_DB_URL']; KEY = os.environ.get('STAGING_PUBLISHABLE_KEY', ''); PAGE = os.environ['PAGE_NEW']
RUN = ''.join(random.choice(string.ascii_lowercase + string.digits) for _ in range(6))
PFX = f'ft{RUN}_'; MAIL = f'hdm-freetarget-{RUN}-'; DOM = 'example.invalid'
PW = 'Fl-' + ''.join(random.choice(string.ascii_letters + string.digits) for _ in range(18)) + '1!'
LABELS = ['❤️ התאמה גבוהה מאוד', '🩷 התאמה טובה', '💔 התאמה מאתגרת']
if not KEY.startswith('sb_publishable_'): print('⛔ no publishable key'); sys.exit(2)

def sql(q):
    r = subprocess.run(['psql', DB, '-X', '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], capture_output=True, text=True)
    if r.returncode != 0: raise RuntimeError('sql: ' + r.stderr.strip()[:200])
    return r.stdout.strip()
results = []
def check(name, ok, got=''):
    results.append(bool(ok)); print(('PASS ' if ok else 'FAIL ') + name + ('' if ok else f'  ← {str(got)[:260]}'), flush=True)

CRYPT = 'extensions.crypt' if sql("select count(*) from pg_proc where proname='crypt' and pronamespace='extensions'::regnamespace") != '0' else 'crypt'
SALT = CRYPT.replace('crypt', 'gen_salt')
REQ = sql("select public.hdm_required_terms_version()")

def make_user(tag, gender, looking, birth, first, last):
    pid, email = PFX + tag, f'{MAIL}{tag}@{DOM}'
    profile = json.dumps({'currentName': 'בדיקה ' + tag, 'birthdate': birth, 'birthFirstName': first, 'birthLastName': last, 'gender': gender,
                          'lookingFor': looking, 'location': 'חיפה', 'photoUrl': 'data:image/png;base64,iVBORw0KGgo=', 'createdAt': 0}, ensure_ascii=False)
    sql(f"""begin;
      with u as (
        insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                                created_at, updated_at, confirmation_token, recovery_token, email_change_token_new, email_change)
        values ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated', 'authenticated', '{email}', {CRYPT}('{PW}', {SALT}('bf')), now(),
                '{{"provider":"email","providers":["email"]}}', '{{}}', now(), now(), '', '', '', '') returning id)
      , i as (insert into auth.identities (id, provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
              select gen_random_uuid(), u.id::text, u.id, jsonb_build_object('sub', u.id::text, 'email', '{email}', 'email_verified', true), 'email', now(), now(), now() from u)
      , a as (insert into public.hdm_accounts (auth_user_id, profile_id) select id, '{pid}' from u)
      insert into public.hdm_consents (user_id, profile_id, version, source) select id, '{pid}', '{REQ}', 'signup' from u;
      insert into public.docs (collection, id, data) values ('profiles', '{pid}', $j${profile}$j$::jsonb);
      commit;""")
    return pid, email

def cleanup():
    sql(f"""begin;
      do $d$ declare t text; begin
        foreach t in array array['hdm_subscription_events','hdm_chat_openings','hdm_subscriptions','hdm_hidden_profiles'] loop
          if to_regclass('public.' || t) is not null and exists (select 1 from information_schema.columns where table_schema='public' and table_name=t and column_name='profile_id') then
            execute format('delete from public.%I where profile_id like %L', t, '{PFX}%');
          end if; end loop; end $d$;
      delete from public.docs where id like '{PFX}%' or data::text like '%{PFX}%';
      delete from public.hdm_consents where user_id in (select id from auth.users where email like '{MAIL}%');
      delete from public.hdm_accounts where auth_user_id in (select id from auth.users where email like '{MAIL}%');
      delete from auth.users where email like '{MAIL}%'; commit;""")
    return sql(f"select (select count(*) from auth.users where email like '{MAIL}%') + (select count(*) from public.docs where id like '{PFX}%')")

def serve(page):
    d = os.path.dirname(os.path.abspath(page))
    s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(http.server.SimpleHTTPRequestHandler, directory=d))
    s.RequestHandlerClass.log_message = lambda *a: None; threading.Thread(target=s.serve_forever, daemon=True).start()
    return f'http://127.0.0.1:{s.server_address[1]}/{os.path.basename(page)}'

errors = []
def newpage(br):
    c = br.new_context(viewport={'width': 390, 'height': 844})
    c.add_init_script(f"try{{ localStorage.setItem('hdm_staging_publishable_key', {json.dumps(KEY)}); }}catch(e){{}}")
    pg = c.new_page(); pg.on('pageerror', lambda e: errors.append(str(e)[:200])); return c, pg

def login(pg, app, email):
    pg.goto(app, wait_until='networkidle'); pg.wait_for_timeout(1200)
    pg.evaluate("() => { try{ var i=document.getElementById('intro-screen'); if(i) i.style.display='none'; openLogin(); }catch(e){} }")
    pg.fill('#li-email', email); pg.fill('#li-pass', PW); pg.click('#li-submit')
    try: pg.wait_for_function("() => myId", timeout=20000)
    except Exception: pass
    try: pg.wait_for_function("() => hdmEnt && hdmEnt.forId === myId && !hdmEnt.error", timeout=15000)
    except Exception: pass
    pg.wait_for_timeout(1500)

def card_state(pg):
    for _ in range(8):
        try: pg.wait_for_function("() => currentMatchId && document.getElementById('match-pct').textContent.trim()", timeout=8000); break
        except Exception: pg.evaluate("() => { try{ navCard(1); }catch(e){} }"); pg.wait_for_timeout(1200)
    return pg.evaluate("""() => ({ id: (typeof currentMatchId!=='undefined' && currentMatchId) || null,
        pct: document.getElementById('match-pct').textContent.trim(),
        pctShown: getComputedStyle(document.getElementById('match-pct')).display !== 'none',
        whyShown: getComputedStyle(document.getElementById('match-why')).display !== 'none' && document.getElementById('match-why').textContent.trim() !== '',
        box: document.getElementById('hdm-card-plan').textContent.trim(), plan: hdmPlanId() })""")


def open_card(pg, pid):
    pg.evaluate("""async (id) => { const s = await dbCap.doc('profiles/' + id).get(); const p = s.data();
        currentMatchId = id; currentMatchData = p; renderMatchCard(p); go('screen-match'); }""", pid)
    pg.wait_for_timeout(300)
def marked(pg, expect, wait=6000):
    js = "() => document.getElementById('target-btn').classList.contains('is-targeted')"
    if expect:
        try: pg.wait_for_function(js, timeout=wait)
        except Exception: pass
    else: pg.wait_for_timeout(2500)
    return bool(pg.evaluate(js))
def press(pg):
    pg.click('#target-btn', force=True); pg.wait_for_timeout(2500)
def interests(a, b): return sql(f"select count(*) from public.docs where collection='interests' and id='{a}__{b}'")
def chats_of(a): return sql(f"select count(*) from public.docs where collection='chats' and data->'participants' ? '{a}'")


def layer_open(pg, id_): return bool(pg.evaluate("(id) => { var e=document.getElementById(id); return !!(e && e.classList.contains('open')); }", id_))
def close_layers(pg): pg.evaluate("() => { document.querySelectorAll('.hdm-layer.open').forEach(function(e){ e.classList.remove('open'); }); }")
def matches_of(a): return sql(f"select count(*) from public.docs where collection='matches' and id like '%{a}%'")
MUTUAL = '❤️ יש ביניכם התאמה הדדית! רוצים להתחיל לדבר? שדרגו למסלול בתשלום.'
print(f'ריצה {RUN}', flush=True)
code = 1
try:
    f, fm = make_user('free', 'אישה', 'גברים', '1990-07-03', 'דנה', 'כהן')
    b, bm = make_user('basic', 'גבר', 'נשים', '1986-04-12', 'אבי', 'שלום')
    p_, pm = make_user('plus', 'גבר', 'נשים', '1993-03-08', 'גיל', 'שקד')
    m, mm = make_user('manual', 'אישה', 'גברים', '1984-02-17', 'מיטל', 'לוי')
    t, _ = make_user('t', 'גבר', 'נשים', '1988-09-21', 'עמית', 'רז')
    sql(f"select public.hdm_admin_set_plan('{b}', 'basic'); select public.hdm_admin_set_plan('{p_}', 'plus');")
    sql(f"insert into public.hdm_subscriptions (profile_id, plan, status, period_anchor, current_period_end, source, note) values ('{m}', 'plus', 'active', now(), null, 'manual', 'בדיקה: Plus ידני ללא הגבלה')")
    # פלוס כבר סימן את החינמית
    sql(f"insert into public.docs (collection, id, data) values ('interests', '{p_}__{f}', jsonb_build_object('from', '{p_}', 'to', '{f}', 'ts', 1))")
    APP = serve(PAGE)
    with sync_playwright() as pw_:
        br = pw_.chromium.launch()
        # ---- חינם ----
        c, pg = newpage(br); login(pg, APP, fm)
        check('חינם: נכנסה, מסלול free', pg.evaluate("() => myId") == f and pg.evaluate("() => hdmPlanId()") == 'free', pg.evaluate("() => hdmPlanId()"))
        open_card(pg, t)
        box = pg.inner_text('#hdm-card-plan')
        check('חינם: בכרטיס — "צ׳אט במסלול בתשלום", בלי מנעול על 🎯', 'צ׳אט' in box and '🎯' not in box, box)
        press(pg)
        check('חינם: לחיצה על 🎯 — מסומן', marked(pg, True))
        check('חינם: העניין נשמר בשרת', interests(f, t) == '1', interests(f, t))
        check('חינם: לא נפתח מסך שדרוג על 🎯 רגיל', not layer_open(pg, 'hdm-plans-screen'))
        open_card(pg, b); press(pg)
        check('חינם → בסיסי: נשמר', interests(f, b) == '1' and marked(pg, True), interests(f, b))
        # הדדיות עם פלוס (פלוס סימן קודם)
        open_card(pg, p_); pg.click('#target-btn', force=True); pg.wait_for_timeout(700)
        hint = pg.inner_text('#match-hint')
        check('חינם ↔ פלוס: הודעת התאמה הדדית', 'התאמה הדדית' in hint, hint)
        pg.wait_for_timeout(1500)
        check('חינם ↔ פלוס: נפתח מסך המסלולים עם ההודעה המלאה', layer_open(pg, 'hdm-plans-screen') and MUTUAL in pg.inner_text('#hdm-plans-screen'), pg.inner_text('#hdm-plans-screen')[:200])
        check('חינם ↔ פלוס: לא נפתח צ\'אט ולא נוצרה התאמה בשרת', chats_of(f) == '0' and matches_of(f) == '0', [chats_of(f), matches_of(f)])
        check('חינם ↔ פלוס: לא עבר למסך הצ\'אט', not pg.evaluate("() => document.getElementById('screen-chat').classList.contains('active')"))
        close_layers(pg)
        # עקיפה מהדפדפן
        r = pg.evaluate(f"async () => {{ try {{ await window.__hdmRpc('hdm_open_chat', {{ p_target: '{p_}' }}); return 'opened'; }} catch(e) {{ return String(e.message||e); }} }}")
        check('חינם: קריאה ישירה ל-hdm_open_chat נחסמת', 'opened' != r and 'PLAN' in r.upper(), r)
        r = pg.evaluate(f"async () => {{ var x = await window.__sb.from('docs').insert({{ collection: 'chats', id: '{min(f,p_)}__{max(f,p_)}', data: {{ messages: [] }} }}); return x.error ? String(x.error.message) : 'inserted'; }}")
        check('חינם: יצירת צ\'אט ישירות במסד נחסמת', r != 'inserted', r)
        check('חינם: עדיין אין צ\'אט', chats_of(f) == '0', chats_of(f))
        # רשימת השיחות ומסך הצ'אט
        pg.evaluate("() => { listViewerId = null; go('screen-chats'); loadMyConversations(); }"); pg.wait_for_timeout(3500)
        lst = pg.inner_text('#chats-list')
        check('חינם: ברשימת השיחות — ההתאמה עם הודעת הצטרפות', 'התאמה הדדית' in lst, lst[:300])
        open_card(pg, p_); pg.evaluate("() => openChat()"); pg.wait_for_timeout(2500)
        lock = pg.inner_text('#hdm-chat-lock') if pg.is_visible('#hdm-chat-lock') else ''
        check('חינם: במסך הצ\'אט — הודעת ההתאמה ושדרוג', MUTUAL in lock, lock)
        c.close()
        # ---- בסיסי מסמן חזרה את החינמית ----
        c, pg = newpage(br); login(pg, APP, bm); open_card(pg, f); pg.click('#target-btn', force=True); pg.wait_for_timeout(2500)
        hint = pg.inner_text('#match-hint')
        check('בסיסי ↔ חינם: הודעה "השיחה תיפתח כשגם הצד השני…" (כמו קודם)', 'הצד השני' in hint, hint)
        check('בסיסי ↔ חינם: לא נפתח צ\'אט', chats_of(b) == '0', chats_of(b))
        c.close()
        # ---- Plus ידני ↔ פלוס: צ'אט נפתח כרגיל ----
        sql(f"insert into public.docs (collection, id, data) values ('interests', '{p_}__{m}', jsonb_build_object('from', '{p_}', 'to', '{m}', 'ts', 1))")
        c, pg = newpage(br); login(pg, APP, mm)
        check('Plus ידני: מסלול plus', pg.evaluate("() => hdmPlanId()") == 'plus', pg.evaluate("() => hdmPlanId()"))
        open_card(pg, p_); press(pg); pg.wait_for_timeout(1500)
        check('Plus ידני ↔ פלוס: נפתח צ\'אט כרגיל', chats_of(m) == '1', chats_of(m))
        check('Plus ידני: עבר למסך הצ\'אט בלי מנעול', pg.evaluate("() => document.getElementById('screen-chat').classList.contains('active')") and not pg.is_visible('#hdm-chat-lock'))
        c.close()
        br.close()
    check('Plus ידני: המנוי לא השתנה (manual, ללא תפוגה, ללא חידוש)', sql(f"select source||'|'||(current_period_end is null)::text||'|'||auto_renew::text from public.hdm_subscriptions where profile_id='{m}'") == 'manual|true|false')
    check('אין שגיאות JavaScript בדף', not errors, errors[:3])
    code = 0 if all(results) else 1
except Exception as e:
    print('ERROR', str(e)[:300], flush=True); code = 1
finally:
    try: left = cleanup(); print(f'ניקוי: נשארו {left} רשומות בדיקה', flush=True); code = code if left == '0' else 1
    except Exception as e: print('ניקוי נכשל', str(e)[:200], flush=True); code = 1
print(f'SUMMARY עברו {sum(results)} מתוך {len(results)}', flush=True)
sys.exit(code)
