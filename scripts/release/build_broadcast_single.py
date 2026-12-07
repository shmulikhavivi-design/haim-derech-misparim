#!/usr/bin/env python3
# בונה את scripts/release/hdm-broadcast-mailer.single.ts (קובץ יחיד לפריסה ידנית) מ-index.ts + _shared/broadcast.ts
import pathlib
R = pathlib.Path(__file__).resolve().parents[2]
b = (R / 'supabase/functions/_shared/broadcast.ts').read_text(encoding='utf-8')
i = (R / 'supabase/functions/hdm-broadcast-mailer/index.ts').read_text(encoding='utf-8')
imp = "import { sendBroadcastQueue, type Rpc } from '../_shared/broadcast.ts';\n"
assert imp in i; i = i.replace(imp, '')
k = i.index('import { createClient }'); first, rest = i[k:].split('\n', 1)
hdr = ("// =====================================================================\n"
       "// hdm-broadcast-mailer — גרסת קובץ יחיד לפריסה ידנית (נבנית אוטומטית מ-\n"
       "//   supabase/functions/hdm-broadcast-mailer/index.ts + supabase/functions/_shared/broadcast.ts — אותו קוד בדיוק).\n"
       "// לפרוס כ-index.ts יחיד, עם verify_jwt = false.\n"
       "// =====================================================================\n")
out = hdr + i[:k] + first + '\n\n// ---------- broadcast.ts ----------\n' + b.replace('export ', '') + '\n// ---------- index.ts ----------\n' + rest
(R / 'scripts/release/hdm-broadcast-mailer.single.ts').write_text(out, encoding='utf-8')
print('ok')
