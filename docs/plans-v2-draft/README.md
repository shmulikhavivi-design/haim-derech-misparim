# חיים דרך מספרים — מסלולים v2 (טיוטה בלבד)
Approved direction, not approved for production deployment. No app runtime files changed in this branch; no DB writes, payments or user notifications performed.

| Plan | Monthly price | Proposed base entitlement |
|---|---:|---|
| Free | ₪0 | 20 new outgoing targets/day (Israel local midnight); incoming unlimited; unlimited mutual chats; category only |
| Basic | ₪29.90 | unlimited targets and mutual chats; category only |
| Plus | ₪48.90 | Basic plus existing short rating explanation and who targeted me |
| VIP | ₪79.90 | Plus, existing proposed extended analysis and 30% Limor discount; remains NOT on sale |

Future development/activation: paid ad-free experience after approved ad integration; Basic+ undo of an explicit skip (not ordinary profile browsing or slideshow navigation); Plus profile boost; VIP higher priority. Do not list those as delivered or turn on VIP checkout until implemented and reviewed. All existing paid benefits and price/payment records preserved. Free changes from unlimited targets/non-chat to 20/day + mutual chat.

## Candidate files
- `server-candidate.sql`: draft based on read-only production inspection. Private RLS quota ledger, existing authenticated RPC only, canonical pair advisory locks, no changes to billing or paid rating permissions. Previously sent targets can be clicked again without quota if still present; unlike/re-like counts as a new target. No daily carryover. No direct API access to the ledger. Quota starts at activation without backfill.
- `prepare-frontend.mjs`: exact-source guarded transformation, writes to a new file only. Run against reviewed main index.html to produce a candidate outside the served app. It changes plan cards/terms, errors, and entitlement-aware chat behavior; old mutual likes can open chat from conversations. It never changes checkout status or prices.
- `rollback-candidate.sql`: emergency draft only, restores the old RPC and Free/Basic chat entitlements; does not delete likes/chats or ledger. Reverting free chat after launch is material customer impact; review before using.
- `check-candidate.mjs`: local source/syntax checks, does not connect to backend.

## Tests
Syntax compilation of all 24 inline JS scripts in generated HTML passed during preparation. SQL candidate executed in local in-memory PostgreSQL 19 (PGlite 0.6.3) with synthetic fixture and relevant existing functions/policies. 13 test groups passed: mutual chat, quota, retry, reset, paid plans, expiry, access boundaries, legacy hidden/age-blocked pair, history, and quota cleanup. Run `npm ci --ignore-scripts --no-audit --no-fund` then `npm test` inside this draft folder. Fixture identity and selected schema/policies are simplified; this does NOT test hosted Supabase Auth, complete production schema, browser, payment integration, multi-connection concurrency or real deployment. No live customer data used.

## Required before release
1. Re-fetch main index and production function definitions, constraints, grants and RPC usages to ensure base unchanged. Check current Supabase documentation and advisors. Use isolated staging/test database or a local Supabase clone populated only with synthetic data; staging currently unavailable under free-project limit. Never use a real customer account for test actions.
2. Apply candidate to test DB, generate frontend outside production, configure isolated auth/keys and disable all billing/email. Test two synthetic Free users: no unilateral chat, mutual opens once; existing mutual without chat opens from list; send/read messages; existing conversation history unchanged; blocked and underage boundaries. Test 20 successes, 21st rejected, duplicate existing like idempotent, removal/re-like consumes a slot, simultaneous calls and midnight Israel/DST reset. Test paid Basic/Plus/VIP unlimited likes/chats and no rating/analysis regression. Direct REST interest/chat write and internal RPC bypass must remain denied; verify ACLs, RLS, profile-deletion cascade and current-day preservation in private ledger (locally tested; validate on hosted schema), global pruning for inactive profiles. Confirm cancellation/downgrade, payment webhooks and administrator flows unchanged; preview responsive iPhone and slideshow controls.
3. Reconcile all legal/checkout descriptions and plan management screens, confirm full production backup and rollback sequence. Do not sell future benefits: implement and separately validate them first or explicitly approve a core-only release. AdSense consent/privacy and non-personalized ad configuration are a separate task; no ad network deployed here.
4. Only after tests and owner approval, coordinate DB and frontend release. No changes to live app, DB, payment providers, launch or ad approval until explicit release decision. Existing old frontend may still lock free chat before deployment; avoid mismatched rollout. Verify live after deployment.

Base: main commit 64b956dc51dc64e7036dd40f34a313750a98c2b6. Staging is not an active test environment; this branch is a draft, not a staging deployment.
