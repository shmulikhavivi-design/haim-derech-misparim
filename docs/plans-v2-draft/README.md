# חיים דרך מספרים — עדכון מסלולים (טיוטה מבודדת, ללא פריסה)
Owner request 19 Dec 2026: 5 free likes per Israel-local day, unlimited conversation after mutual likes, Basic sees who likes them. No price, checkout, subscription or billing changes. VIP remains off sale.

| Plan | Monthly price | Proposed entitlement |
|---|---:|---|
| Free | ₪0 | 5 new outgoing likes/day, unlimited incoming likes and mutual chats, match category |
| Basic | ₪29.90 | unlimited outgoing likes and mutual chats; see who liked me, match category |
| Plus | ₪48.90 | Basic plus existing short numerology explanation |
| VIP | ₪79.90 | existing VIP benefits; NOT on sale |

Basic's previous 5-new-chats/month quota is removed too; otherwise a free user can be blocked by a Basic match's quota. This preserves all paid benefits and gives Basic unlimited likes and access to incoming likes. Existing likes and chats remain; repeated existing like is idempotent, removal/re-like consumes another slot. Reset at midnight Israel time; count starts at activation. No price changes, ads, new purchases, or real user messages.

## Candidate
- server-candidate.sql: changes existing authenticated RPC and entitlement plan rows, private quota ledger, RLS + revoked access; no payment SQL. Existing hdm_who_targeted_me RPC already checks server plan flag, so Basic access uses the same permission path as Plus. Rechecks age/hidden/block restrictions for new conversations.
- prepare-frontend.mjs: guarded transformation of current main index.html to a separate candidate file; updates terms, comparison table, plan descriptions, errors and server-authoritative permissions. Preserves checkout. Existing mutual likes may open a conversation via the existing RPC. No runtime changes in this PR.
- rollback-candidate.sql: restores previous RPCs and plan flags; does not delete chats, likes or ledger. Production rollback should be reviewed to avoid losing access to newly created free chats.
- fixture.sql, check-candidate.mjs, test-frontend.mjs, test-plans.mjs: synthetic local verification only.

## Local verification
Re-fetched main index.html (blob b8415b4ec2ddb28bf6be38d2dd8303c8e9e2e7ca), verified current production plan rows, function definitions and chat policies read-only. 
Run from this folder:
```
npm ci --ignore-scripts --no-audit --no-fund
node prepare-frontend.mjs ../../index.html /tmp/hdm-review.html
node check-candidate.mjs /tmp/hdm-review.html
node test-frontend.mjs /tmp/hdm-review.html
npm test
```
All 24 inline scripts compile; tested entitlement helpers, quota message and prices. PGlite synthetic PostgreSQL fixture checks mutual chat, fifth/sixth like, duplicate, daily reset, paid unlimited, expired subscriptions, Basic incoming like visibility, blocking, age restrictions, access control, old chat history and rollback.

## Release gate
Supabase staging currently INACTIVE. No hosted end-to-end Auth, real schema integration, multi-client concurrency, iPhone browser or billing integration tests completed. Prior to deployment: create/restore an isolated test environment with synthetic accounts and no payment/email access, rerun tests and advisors on hosted schema, verify multi-session simultaneous likes and old mutual conversations, verify pricing/checkout/cancellation, and test iPhone plan screen. Review global quota pruning for inactive users. Re-fetch main and production schema before applying; backup and coordinate frontend/database activation only after separate owner approval. Do not merge directly to live or apply SQL to production now.
