# Expense Tracker — Project Overview

> Orientation for developers and collaborators. Everything here was read from the code and docs in this
> repository on **2026-12-03**. Where the code does not say, the text is marked **TODO** or **Unknown**
> rather than guessed. Paths are relative to the repository root unless stated otherwise.

**What it is:** a personal finance app (rupee-first, India-oriented) with a **React web app / installable PWA**
(`ui/`) and a **Flutter Android app** (`mobile/`) that share **one Supabase project** (Postgres + Auth + Edge Functions).
It tracks expenses, income, bank accounts and cash (as a ledger), credit cards, EMIs, money paid for someone
else, budgets, reports, bank-statement import, and has an AI assistant.

---

## 1. Tech stack & dependencies

### Web app (`ui/`)

| Concern | Choice | Source |
| --- | --- | --- |
| Language | TypeScript (strict, `~6.0.3`) | `ui/package.json`, `ui/tsconfig*.json` |
| UI | React `19.3`, React Router `8.4`, CSS Modules + CSS custom properties (no UI kit, hand-written SVG charts, `@mdi/js` icons) | `ui/package.json`, `ui/src/styles/` |
| Server state | TanStack Query `5` (user-scoped keys, cache cleared on sign-out) | `ui/src/state/queryClient.ts` |
| Backend client | `@supabase/supabase-js` `2.117` (REST/PostgREST + Auth + `functions.invoke`) | `ui/src/lib/supabase.ts` |
| On-device OCR | `tesseract.js` `7` (assets self-hosted, LSTM only) | `ui/vite.config.ts` |
| PDF reading | `pdfjs-dist` `6` (statement import) ; `.xlsx` read by a small built-in reader (`ui/src/services/statementImport/xlsx.ts`) | `ui/package.json` |
| Build / PWA | Vite `8`, `vite-plugin-pwa` (Workbox, `registerType: 'prompt'`), `@vite-pwa/assets-generator` | `ui/vite.config.ts` |
| Tests / lint | Vitest `5` (Node environment, `src/**/*.test.ts` only), ESLint `10` + typescript-eslint | `ui/vitest.config.ts`, `ui/eslint.config.js` |
| Runtime | Node `>=22.12` (`.node-version` = 22) | `ui/package.json`, `ui/.node-version` |
| Hosting | Cloudflare static-assets Worker (`wrangler.jsonc`, SPA fallback); `dist/_headers` with CSP is generated at build | `ui/wrangler.jsonc`, `ui/vite.config.ts` |

### Android app (`mobile/`)

| Concern | Choice | Source |
| --- | --- | --- |
| Language / framework | Dart `>=3.4.1 <4`, Flutter (built with **3.22.1** at `C:/src/flutter` — see `mobile/build_apk.sh`) | `mobile/pubspec.yaml`, `mobile/build_apk.sh` |
| State | `provider` (`ChangeNotifier` providers over repositories) | `mobile/lib/main.dart`, `mobile/lib/providers/` |
| Backend | `supabase_flutter ^2.15`, config from bundled `.env` via `flutter_dotenv` | `mobile/lib/core/config/env_config.dart` |
| On-device OCR | `google_mlkit_text_recognition` (receipts, card screenshots), `image` for upscaling | `mobile/pubspec.yaml` |
| Charts / export | `fl_chart`, `pdf`, `share_plus`, `path_provider` | `mobile/pubspec.yaml` |
| Statement + insights engine | The **web app's TypeScript** bundled to `mobile/assets/statement_engine/engine.js` and run in a hidden Android WebView (`MainActivity.kt`, method channel `expense_tracker/statement_engine`) | `ui/vite.engine.config.ts`, `ui/src/engine/` |
| Push | Firebase Cloud Messaging code exists but is **dormant** (no `google-services.json`; web push is the supported channel) | `mobile/README.md`, `mobile/android/app/build.gradle*` |
| CI | One GitHub workflow, iOS no-codesign build (`mobile/.github/workflows/ios-build.yml`) | see §7 |

### Backend (Supabase, SQL + Deno)

* **Database:** Postgres with row-level security (RLS) on every user table; business rules enforced by triggers,
  composite foreign keys and `SECURITY`-style RPC functions in the migrations. **No ORM** — the apps call PostgREST
  and `.rpc()` directly through per-table service/repository modules.
* **Auth:** Supabase Auth, email + password (sign-up with email confirmation, password reset, change password).
  Session kept in `localStorage` (`storageKey: 'et.auth'`) on web.
* **Edge Functions (Deno, `npm:@supabase/supabase-js@2`):**
  * `ai-chat` — `mobile/supabase/functions/ai-chat/` — LLM assistant (Gemini primary, Groq fallback).
  * `push-notify` — `ui/supabase/functions/push-notify/` — scheduled push sender (Web Push/VAPID; FCM optional).
* **Scheduling:** `pg_cron` (every 15 min) → `public.invoke_push_notify()` → `pg_net` → `push-notify` (migration 008).

### Key scripts

```text
ui/  (run inside ui/)
  npm run dev              Vite dev server, http://localhost:5173  (add ?demo for seeded UI, dev only)
  npm run build            tsc -b && vite build  → dist/ (fails if VITE_SUPABASE_* are missing)
  npm run preview          serves dist/ with the production CSP
  npm run typecheck | lint | test
  npm run check:pwa        validates manifest/icons/service worker/headers in dist/
  npm run check:supabase   read-only anon-key probe of the live project (tables, RLS isolation, ai-chat CORS)
  npm run validate         typecheck → lint → test → build → check:pwa
  npm run icons            regenerate PWA + mobile icons
  npm run build:engine     bundle src/engine → ../mobile/assets/statement_engine/engine.js
mobile/
  bash mobile/build_apk.sh        release APKs (universal + arm64) into mobile/apk/ (git-ignored)
  deno test supabase/functions/ai-chat/tests/     (from mobile/; needs Deno)
```

---

## 2. Project structure

The repository root holds three things; **there are two git repositories** (see §7).

```text
expense_tracker/
├─ PROJECT_OVERVIEW.md         this file
├─ .claude/launch.json         dev-server definitions (web-dev :5173, web-preview :4173)
├─ supabase/                   stray: only .temp/linked-project.json (Supabase CLI link state)
├─ mobile/                     Flutter Android app  (+ ios/ macos/ linux/ windows/ web/ scaffolds)
│  ├─ lib/
│  │  ├─ main.dart             entry: loads .env, inits Supabase, wires repositories → providers
│  │  ├─ core/                 config (env, dev auth bypass), theme tokens, constants, utils, errors/retry
│  │  ├─ models/               row models (ports of ui/src/domain/models.ts) incl. card_statement, insights, emi_plan
│  │  ├─ repositories/         the only code that queries Supabase (one per table/area)
│  │  ├─ providers/            ChangeNotifier state per feature
│  │  ├─ screens/              accounts, assistant, auth, cards, dashboard, expenses, export, income, reports, settings, shell, statement_import
│  │  ├─ services/             ai (ai-chat client), export (CSV/PDF), push, receipt (ML Kit OCR), sms (bank SMS parser), statement_import (engine bridge), schema_capabilities
│  │  └─ widgets/              shared widgets (charts, tiles, pickers, forms)
│  ├─ assets/statement_engine/engine.js   GENERATED bundle from ui/ (committed)
│  ├─ supabase/                001–003, 009 migrations + functions/ai-chat (+ tests, README)
│  ├─ test/                    50 Dart test files + fixtures
│  ├─ apk/                     latest built APKs (git-ignored, only README tracked)
│  └─ build_apk.sh, .github/workflows/ios-build.yml
└─ ui/                         React web app / PWA   (its own nested git repo)
   ├─ src/
   │  ├─ main.tsx, app/        bootstrap, routes (App.tsx), PWA update prompt, push sync
   │  ├─ config/               env validation (rejects service-role keys), public app URL
   │  ├─ lib/                  supabase client (+ timed fetch), money (cents), dates, formatting, errors, retry, validators
   │  ├─ domain/               PURE TypeScript business logic + most tests (no I/O) — see below
   │  ├─ services/             the only code that talks to Supabase: one module per table/area, capabilities probe, ai-chat client, OCR, statement importer
   │  ├─ state/                auth, settings (theme/currency/hide-balances), session bootstrap, AI chat, feedback/toasts, list state, query client
   │  ├─ hooks/                react-query read hooks (data.ts), write hooks (mutations.ts), UI hooks
   │  ├─ components/           ui/ (design system), finance/ (money widgets, pickers), charts/ (SVG), layout/ (shell, nav, notification bell)
   │  ├─ features/             screens, one folder per area (see §5)
   │  ├─ engine/               entry points bundled for the phone's WebView (statement, card statement, reconcile, insights)
   │  └─ dev/DemoApp.tsx       seeded demo, dev builds only
   ├─ supabase/                004–008, 010–025 migrations, checks/, functions/push-notify
   ├─ scripts/                 check-pwa, check-supabase, place-icons, mobile-icons
   ├─ docs/IMPLEMENTATION_PLAN.md   original port plan (historical; partly outdated)
   ├─ public/                  icons, theme-init.js, push-sw.js (service-worker push handlers)
   ├─ wrangler.jsonc, vite.config.ts, vite.engine.config.ts, vitest.config.ts
   └─ ui/                      stray: only supabase/.temp/linked-project.json
```

**`ui/src/domain/` — where the business rules live** (pure functions, unit-tested):
`models.ts` (row types + defensive mappers) · `statement.ts` (ledger → statement/balances) · `creditCards.ts`
(billing cycles, card statement, bill status) · `emi.ts`, `emiReimbursement.ts`, `receivables.ts` (EMI plans and
"paid for someone" claims) · `balanceAdjustment.ts`, `cardStatementAdjustment.ts` · `transfer.ts`, `treatment.ts` ·
`analytics.ts`, `insights/` (Reports highlights/spending/analytics) · `statementImport/` (bank parsers, classify,
duplicates, import plan) · `cardStatement/` (card-screenshot import) · `reconciliation/` · `sms/` · `receipt/` ·
`export/` (datasets → CSV/PDF) · `notifications/` · `aiChat.ts` (contract with the Edge Function).

---

## 3. Architecture & data flow

```text
                       ┌──────────── Supabase project (single, shared) ────────────┐
 React PWA (ui/) ──┐   │ Auth (JWT)                                                │
  Cloudflare       ├──►│ PostgREST ── tables + RLS (auth.uid() = user_id)          │
                   │   │ RPC functions (atomic multi-row writes, accounting rules) │
 Flutter app ──────┘   │ Edge fn ai-chat    ── Gemini / Groq  (user's JWT, RLS)    │
 (mobile/)             │ Edge fn push-notify ◄─ pg_cron → pg_net (service role)    │
                       └─────────────────────────────────────────────────────────────┘
                                         │ Web Push (VAPID) ──► installed PWA
```

**Layering (both apps mirror each other):**
`UI screens → hooks/providers → services/repositories → Supabase`, with pure `domain/` logic (web) or `models/`
(Dart) beneath. Components never call Supabase directly.

* **Web state:** TanStack Query owns server state (30 s stale time, 10 min GC, refetch on focus). Small React
  contexts hold auth (`state/auth.tsx`), settings (theme, currency, masked balances — device-local), the AI
  transcript (in memory, cleared on sign-out), and toasts/confirm dialogs. `SessionBootstrap`
  (`state/session.tsx`) runs after sign-in: probe schema capabilities → fetch-or-create `profiles` → seed
  default categories and payment methods (idempotent).
* **Mobile state:** `provider` `ChangeNotifier`s created in `main.dart`; repositories injected once.
* **Queries:** every query carries an explicit `user_id` filter; RLS is the actual enforcement.
* **Optional schema / "capabilities":** migrations are applied by hand, so the app asks the database what exists
  (`ui/src/services/capabilities.ts`, `mobile/lib/services/schema_capabilities.dart`) and hides features whose
  migration is missing (e.g. cards need 004, EMI needs 016). Optional columns are only `select`ed when probed.
* **Money model:** amounts are `numeric(14,2)`; client math is done in integer cents (`ui/src/lib/money.ts`).
  **Balances are derived, never stored**:
  * Bank/cash balance = `bank_accounts.opening_balance` + ledger credits − ledger debits (`account_transactions`).
  * Card outstanding = `credit_cards.opening_outstanding` + card purchases + card debits − card credits − bank debits linked to the card.
  * A bank-funded expense/income writes its own ledger row (`account_transactions.expense_id/income_id`, `ON DELETE CASCADE`);
    transfers are two legs sharing `transfer_group_id`; every movement is stored **once**.
* **Not spending:** transfers, card-bill payments, loans/repayments, refunds, EMI "conversion" rows, rows with
  `is_personal = false`, and purchases paid on someone else's behalf (`receivables.expense_id`). The shared list is the
  SQL function `spending_excluded_expense_ids()` (migration 022), restated in TypeScript and in the Deno functions.
* **Statement import (web and phone share the code):**
  `PDF/xlsx → text extractor → bank parser → normalize → classify → duplicate marking → review UI → import plan → writes`.
  Parsers: HDFC Bank, Airtel Payments Bank, Paytm UPI, generic table. On the phone the same TypeScript runs in the
  hidden WebView (network blocked) and the Dart side performs the writes. Card statements are imported from OCR'd
  **screenshots** (`domain/cardStatement/`).
* **AI assistant:** client → `supabase.functions.invoke('ai-chat', …)` with the user's JWT. Actions: `chat`,
  `confirm` (executes a user-approved `pending_action`), `classify` (payee → category, no tools). The function uses an
  allow-list of tools (no generic SQL), runs them *as the user* (RLS applies), and never reads service-role keys.
* **Push:** `pg_cron` every 15 min → `push-notify` (service role) reads each user's local time, claims a unique
  `notification_log` event key *before* sending (never twice), sends Web Push, and stores the text for the in-app
  bell (migrations 010/012). Four notifications: 10 PM spending reminder, summary on the 16th/last day, bank balance
  below ₹500, card bill due tomorrow.
* **Privacy design:** receipt photos, bank SMS text, statement PDFs and card screenshots are processed on-device;
  the service worker precaches the app shell only and never caches Supabase responses; a strict CSP is generated at build.

---

## 4. Data model / schema

### Caveat — the base schema is not in this repo

`profiles`, `categories`, `payment_methods`, `expenses`, `income` and `budgets` are **referenced everywhere but never
created by any file here** (migration 001 only adds `expenses.merchant`; 002 references `categories`, `expenses`,
`income`). Their shapes below are **inferred from the row mappers** (`ui/src/domain/models.ts`) and the migrations'
`ALTER`s. **TODO:** export the real DDL (`supabase db dump --schema public`) and commit it as `000_base_schema.sql`.

### Core entities

| Table | Key fields | Relationships / constraints | Defined in |
| --- | --- | --- | --- |
| `profiles` | `id`, `full_name`, `currency` (default INR) | one per auth user | inferred |
| `categories` | `id`, `user_id`, `name`, `icon`, `color`, `is_default` | seeded with 9 defaults (Food, Transport, Shopping, Bills, Entertainment, Health, Travel, Education, Other); unique-name check is app-side | inferred; `ui/src/domain/defaults.ts` |
| `payment_methods` | `id`, `user_id`, `name` | seeded: Cash, Credit Card, Debit Card, UPI, Net Banking, Wallet | inferred |
| `expenses` | `amount`, `expense_date`, `category_id`, `payment_method_id`, `merchant`, `description`, `notes`, + optional columns added by migrations: `bank_account_id` (002), `credit_card_id` (004), `emi_plan_id`/`emi_component`/`statement_date` (016), `is_personal` (019) | funded by **at most one** of bank account / card (trigger `expenses_single_funding_source`, 004); `emi_component` ∈ principal/interest/tax/fee/conversion | inferred + 002/004/016/019/022 |
| `income` | `amount`, `income_date`, `source`, `description`, `bank_account_id` (002), `is_personal` (019) | | inferred + 002/019 |
| `budgets` | `amount`, `month` (first of month), `category_id` (null = overall) | find-then-write in the app | inferred |
| `bank_accounts` | `bank_name`, `nickname`, `last4`, `opening_balance`, `is_active`, `kind` ('bank'\|'cash', 011) | max one `cash` account per user (partial unique index) | 002, 011 |
| `account_transactions` (the **ledger**) | `account_id`, `direction` (debit/credit), `amount > 0`, `txn_date`, `description`, `category_id`, `expense_id`, `income_id`, `transfer_group_id`, `counterparty_account_id` (003), `credit_card_id` (004), `receivable_id` (005), `reference`/`upi_id`/`txn_time` (007), `balance_adjustment_id` (021) | unique per `expense_id` / `income_id`; cascade-deleted with the source row | 002, 003, 004, 005, 007, 021 |
| `credit_cards` | `card_name`, `issuer`, `network`, `last4 ~ ^[0-9]{4}$`, `credit_limit`, `opening_outstanding`, `statement_day` 1–31, `payment_due_day` 1–31, `payment_account_id`, `is_active` | composite FKs `(id, user_id)` so rows can only reference the same user's data | 004 |
| `credit_card_transactions` | `card_id`, `kind` (refund/cashback/payment/fee/interest/adjustment), `direction`, `amount`, `txn_date`, `original_expense_id`, `emi_plan_id`, `emi_component`, `statement_date`, `statement_adjustment_id` | check: kind ↔ direction; refund link only for refunds | 004, 016, 023 |
| `emi_plans` | `card_id` (nullable after 020), `bank_account_id`, `title`, `reference`, `person`, `include_charges`, `purchase_amount`, `monthly_amount`, `tenure_months`, `start_date`, `category_id`, `pending_amount`, `pending_set_at`, `is_closed`, `closed_on`, `close_reason` | a plan has a card, an account, or both | 016, 020, 025 |
| `receivables` | `kind` (loan/reimbursable/emi), `person`, `ledger_entry_id`, `expense_id`, `emi_plan_id`, `due_date`, `accepted_overpayment`, `waived_shortfall` | shape enforced by check constraint per `kind`; EMI claims capped by `claim_principal()` + rounding allowance | 005, 016, 017, 024 |
| `tags`, `expense_tags`, `income_tags` | tag `name` (1–40, trimmed), link rows | unique `(user_id, lower(name))`; set via RPC `set_transaction_tags` | 006 |
| `balance_adjustments` | `account_id`, `adjusted_on`, `target_balance`, `previous_balance`, `remarks` | triggers re-anchor later adjustments when history changes | 021 |
| `card_statement_adjustments` | `card_id`, `statement_date`, `target_balance`, `calculated_balance` | unique `(card_id, statement_date)`; written via `adjust_card_statement` | 023 |
| `reconciliation_decisions` | `scope_type` (account/card), `scope_id`, `item_key`, `action` (link/separate/dismiss), `entry_id` | partial unique indexes: one link per row and per entry | 015 |
| `notification_preferences` | 4 booleans + `timezone` | PK = user | 008 |
| `push_subscriptions` | `endpoint`, `p256dh`, `auth`, `disabled_at` | written only via RPC `register_push_subscription` | 008 |
| `mobile_push_tokens` | FCM `token`, `platform` | dormant channel | `mobile/supabase/009` |
| `notification_log`, `low_balance_state` | event key claims; in-app inbox columns (`title`, `body`, `url`, `read_at`, `cleared_at`) | service-role bookkeeping + inbox | 008, 010, 012 |

RLS: every user table has own-row `select/insert/update/delete` policies keyed on `auth.uid() = user_id`;
`push_subscriptions` and `mobile_push_tokens` allow only select/delete (writes go through RPCs).

### Notable RPC functions (the transactional core)

`record_bank_movement`, `apply_bank_treatment` (replaced in 014, 016, 017, 024) · `set_transaction_tags`,
`tag_usage`, `delete_tag` · `emi_plan_balances` · `claim_principal`, `claim_rounding_allowance` ·
`adjust_account_balance`, `reanchor_balance_adjustments` · `record_card_payment`, `link_card_payment`,
`merge_card_payment`, `absorb_card_payment`, `spending_excluded_expense_ids`, `paid_for_category` ·
`adjust_card_statement`, `reanchor_card_statements` · `register_push_subscription`, `invoke_push_notify`.

### Migrations (run by hand in the Supabase SQL editor, in order)

| # | File (folder) | Adds |
| --- | --- | --- |
| 001–003 | `mobile/supabase/` | `expenses.merchant`; bank accounts + ledger; transfers |
| 004 | `ui/supabase/` | credit cards + card transactions |
| 005 | `ui/supabase/` | transaction treatments (loans/reimbursables) |
| 006 | `ui/supabase/` | tags |
| 007 | `ui/supabase/` | ledger statement details (reference, UPI id, time) |
| 008 | `ui/supabase/` | push notifications (prefs, subscriptions, cron hook) |
| 009 | `mobile/supabase/` | mobile push tokens (FCM, dormant) |
| 010, 012 | `ui/supabase/` | in-app notification inbox; clear read notifications |
| 011 | `ui/supabase/` | cash account (`bank_accounts.kind`) |
| **013** | — | **missing from the repo (gap in numbering) — TODO confirm it was intentionally skipped** |
| 014 | `ui/supabase/` | "paid for someone" |
| 015 | `ui/supabase/` | statement reconciliation decisions |
| 016, 017 | `ui/supabase/` | card statement import columns, EMI plans; EMI rounding |
| 018 | `ui/supabase/` | query indexes |
| 019 | `ui/supabase/` | `is_personal` flag |
| 020 | `ui/supabase/` | EMI bank accounts + pending balance; `delete_tag` |
| 021 | `ui/supabase/` | balance adjustments (+ re-anchoring triggers) |
| 022 | `ui/supabase/` | card accounting (bill payments once, EMI once, shared spending-exclusion list) |
| 023 | `ui/supabase/` | confirmed card bill per statement |
| 024 | `ui/supabase/` | approved repayment differences |
| 025 | `ui/supabase/` | EMI close date + reason |
| 026 | `ui/supabase/` | expense groups (`expense_groups`, `expenses.expense_group_id` with `ON DELETE SET NULL`) |
| 027 | `ui/supabase/` | savings: `bank_accounts.is_savings` (left out of the total balance) and the Savings category added to `spending_excluded_expense_ids` |

`ui/supabase/checks/022_find_duplicate_card_payments.sql` is a diagnostic query, not a migration.

**Which migrations are applied to the live project is Unknown from the code** (there is no migration runner or
ledger of applied versions). The apps degrade gracefully via the capabilities probe, so a missing migration hides
features instead of crashing. **TODO:** record applied state (e.g. adopt `supabase db push` / `supabase_migrations`).
Some Edge Functions must also be redeployed after specific migrations (011, 019, 022 per their notes).

### Validation rules worth knowing

* Password: 8+ chars with a letter and a number (`ui/src/lib/validators.ts`; sign-up/change flows in `services/auth.ts`).
* Transfers: two legs in one insert, sufficient-funds check derived from the ledger in cents.
* Imports: duplicate fingerprint = account | date | cents | direction | normalised narration, matched one-to-one against the ledger.
* EMI repayments: may exceed what is owed by up to ₹1 per billed instalment (`EMI_ROUNDING_PER_INSTALLMENT`), otherwise refused by `claim_principal()`.
* AI: 1000-char messages, 12 history turns, 20 requests / 5 min / user (`ai-chat/core/limits.ts`).

---

## 5. Current features (and where they live)

Web paths are under `ui/src/`; routes are in `app/App.tsx`. Mobile equivalents are under `mobile/lib/screens/`.

| Feature | Web | Mobile | Notes |
| --- | --- | --- | --- |
| Auth: sign-in, register, email verification, forgot/reset password, change password | `features/auth/`, `services/auth.ts`, `features/settings/ChangePasswordSheet.tsx` | `screens/auth/` | |
| Dashboard (net hero, charts, budget alert, recent, quick actions); category-wise monthly spending | `features/dashboard/` (`/`, `/spending/categories[/:key]`) | `screens/dashboard/` | |
| Expenses: list, search, filters, sort, swipe-delete, quick-add chips, "paid for someone" view, repayments | `features/expenses/`, `domain/expenseFilter.ts`, `domain/frequentExpenses.ts` | `screens/expenses/` | Quick-add logic is tested against a shared fixture (`frequentExpenses.fixture.json`) |
| Income, incl. card-EMI reimbursement | `features/income/` | `screens/income/` | |
| Bank accounts & cash, transfers, deposits, statement, balance adjustments, edit/delete movements | `features/accounts/`, `domain/statement.ts`, `domain/transfer.ts`, `domain/balanceAdjustment.ts` | `screens/accounts/` | |
| Credit cards: bills, cycles, bill payments, EMI plans & close, outstanding/statement adjustments | `features/creditCards/`, `domain/creditCards.ts`, `domain/emi.ts` | `screens/cards/` | Needs migrations 004, 016, 022–025 |
| Card statement import from screenshots | `features/creditCards/CardImport*`, `domain/cardStatement/` | `screens/cards/card_import_*` | OCR on device |
| Bank statement import (PDF / xlsx) with reconciliation | `features/statementImport/`, `domain/statementImport/`, `domain/reconciliation/` | `screens/statement_import/` | Parsers: HDFC, Airtel Payments Bank, Paytm UPI, generic |
| Budgets (overall + per category, copy last month, 80 % warning) | `features/budgets/`, `components/finance/Budget.tsx` | `screens/settings/budgets_screen.dart` | |
| Categories, payment methods, tags | `features/catalog/` | `screens/settings/` | Tags need 006; delete via 020 |
| Reports: highlights, spending, analytics, recurring, month report | `features/reports/`, `domain/insights/`, `domain/analytics.ts` | `screens/reports/` (computed by the shared engine) | Falls back to the month report where the WebView engine cannot run |
| Receipt scanner (OCR → parser → review) | `features/receipt/`, `domain/receipt/`, `services/ocr.ts` | `services/receipt/` | |
| Bank-SMS paste import | `features/sms/`, `domain/sms/` | `services/sms/`, `screens/expenses/paste_sms_screen.dart` | |
| AI assistant (chat, confirm-to-act, classify) | `features/assistant/`, `services/aiChat.ts`, `state/aiChat.tsx` | `screens/assistant/`, `services/ai/` | Edge function `ai-chat` |
| Export: bank statement, expenses, income, spending, category breakdown, income-vs-expense → CSV/PDF | `features/export/`, `domain/export/` | `services/export/`, `screens/export/` | CSV is formula-injection safe; generated on device |
| Notifications: push + in-app bell | `features/settings/NotificationsSection.tsx`, `components/layout/NotificationBell.tsx`, `hooks/notifications.ts`, `public/push-sw.js` | `screens/settings/notifications_section.dart` | Web Push supported; Android FCM dormant |
| Settings: profile name, currency (9), theme, hide balances | `features/settings/`, `state/settings.tsx` | `screens/settings/` | |
| PWA: installable, update prompt, offline shell | `app/UpdatePrompt.tsx`, `vite.config.ts` | — | |

Navigation: web bottom bar / desktop rail = Home, Expenses, Income, Reports, Settings (+ Add); other areas are reached
from Settings, the dashboard and the account/card pages.

---

## 6. Configuration & environment variables

**Names and purposes only — never commit values.** Public vs secret is stated for each.

### Web (`ui/.env.local`, baked in at build time — see `ui/.env.example`)

| Variable | Required | Purpose |
| --- | --- | --- |
| `VITE_SUPABASE_URL` | yes | Supabase project URL (must be https except localhost). Build fails without it. |
| `VITE_SUPABASE_ANON_KEY` | yes | Public anon/publishable key. The app **refuses** `sb_secret_…` / `service_role` keys (`src/config/env.ts`). |
| `VITE_VAPID_PUBLIC_KEY` | optional | Public half of the Web Push key; without it the notifications section is hidden. |
| `VITE_PUBLIC_APP_URL` | recommended in prod | Deployed origin used in sign-up / password-reset email links; must also be in Supabase → Auth → Redirect URLs. |

On Cloudflare these are **build** variables, not Worker runtime variables.

### Android app (`mobile/.env`, bundled as a Flutter asset; git-ignored)

| Variable | Purpose |
| --- | --- |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | Required. Public values. |
| `PUBLIC_APP_URL` | Optional; where auth email links land. |
| `DEV_EMAIL`, `DEV_PASSWORD` | Optional dev-only account for the auth bypass (see §7). |
| `--dart-define=BYPASS_AUTH=false` | Build-time switch to disable the dev auth bypass. |
| `android/app/google-services.json` | Optional, git-ignored; only for the dormant FCM channel. |

### Edge Function secrets (`supabase secrets set …`; never in an app or git)

| Function | Secret | Purpose |
| --- | --- | --- |
| `ai-chat` | `GEMINI_API_KEY`, `GROQ_API_KEY` | Providers (primary / fallback) |
| `ai-chat` | `GEMINI_MODEL`, `GROQ_MODEL` | Optional model overrides |
| `ai-chat` | `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEYS` (or legacy `SUPABASE_ANON_KEY`) | Injected by the platform |
| `push-notify` | `PUSH_NOTIFY_SECRET` | Shared secret the database presents when calling the function |
| `push-notify` | `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` | Web Push (all three or none) |
| `push-notify` | `FCM_SERVICE_ACCOUNT` | Optional, dormant Android channel |
| `push-notify` | `SUPABASE_SERVICE_ROLE_KEY` / `SUPABASE_SECRET_KEYS` | Injected by the platform; this function uses the service role |
| (database Vault) | `push_notify_url`, `push_notify_secret` | Read by `invoke_push_notify()` |

Template: `mobile/supabase/functions/.env.example` (local `supabase/functions/.env` is git-ignored).

### Setup steps (from the READMEs, condensed)

1. Create a Supabase project. **TODO:** create the base tables (see §4 caveat), then run migrations `001 → 025` in order
   (`mobile/supabase/` then `ui/supabase/`, interleaved by number; 009 lives in `mobile/supabase/`).
2. Enable `pg_cron` and `pg_net`; run 008; generate VAPID keys (`npx web-push generate-vapid-keys`); set the function
   secrets; deploy `push-notify` with `--no-verify-jwt --workdir ui`; create the two Vault secrets
   (full steps: `ui/supabase/functions/push-notify/README.md`).
3. Deploy `ai-chat` (`supabase functions deploy ai-chat`, JWT verification **on**) after setting the provider keys
   (`mobile/supabase/functions/ai-chat/README.md`).
4. Web: `cd ui && npm install && cp .env.example .env.local` → fill values → `npm run dev`. Deploy:
   `npm run build` then `npx wrangler deploy` (Workers static assets; config in `ui/wrangler.jsonc`).
5. Android: put `.env` in `mobile/`, use Flutter 3.22.1, run `bash mobile/build_apk.sh`. After any change to statement
   parsing, classification, duplicate rules or insights in `ui/`, run `npm run build:engine` first, then rebuild the APK.

---

## 7. Known issues, tech debt & incomplete areas

Findings are from reading the code/docs; severity is my judgement. Test status checked on 2026-12-03:
**`npx vitest run` in `ui/` → 58 files, 875 tests, all passing.** Typecheck, lint, the Flutter tests (50 files), the
`ai-chat` Deno tests and a production build were **not run** for this document (**Unknown**).

### Repository & delivery

* **Two git repositories, overlapping content.** The root repo (`origin: balaperformance/expense-tracker`) tracks
  `mobile/` **and also tracks a copy of `ui/`**; `ui/` is additionally its own nested repo
  (`origin: balaperformance/expense-tracker-web`). The nested repo is clean and current; the root repo's copy of `ui/`
  is stale (≈133 modified + ≈111 untracked files, including whole features). Pick one source of truth (submodule, or
  ignore `ui/` in the root repo) before collaborating.
* **Tracked Supabase CLI link state** (`supabase/.temp/*`, `ui/supabase/.temp/*`) despite `.gitignore` rules
  (`cli-latest` shows as modified). Stray folders `supabase/` (root) and `ui/ui/` hold only that state.
* **No automated migration management.** Hand-run SQL, a numbering gap at 013, migrations split across two folders,
  base schema missing, applied state unknown (§4).
* **CI is thin / possibly inert.** The only workflow is `mobile/.github/workflows/ios-build.yml`; GitHub only reads
  `.github/` at a repository root, so it likely never runs from here (**Unknown** whether `mobile/` is pushed as its own
  repo). There is no CI for web tests/lint/build or the Edge Functions.
* **Generated artifact committed:** `mobile/assets/statement_engine/engine.js` must be rebuilt (`npm run build:engine`)
  whenever `ui/src/{domain,engine}` parsing/insights change, or the phone silently runs older rules.
* **Deployment docs disagree:** `ui/README.md` describes Cloudflare **Pages** (`wrangler pages deploy`), while
  `ui/wrangler.jsonc` configures a Workers static-assets deploy (`wrangler deploy`). Confirm which is live.

### Security & release hardening

* **Android release build is signed with the debug key** (`mobile/android/app/build.gradle*`, explicit `TODO`), and the
  `applicationId` is the template `com.example.expense_tracker`. Not Play-Store ready.
* **Dev auth bypass defaults ON for non-release builds** (`AppConfig._bypassAuthDefault = true`,
  `mobile/lib/core/config/app_config.dart`): debug runs auto-sign in (existing session → `DEV_EMAIL`/`DEV_PASSWORD` →
  anonymous) against whatever Supabase project `.env` points to — i.e. the live one. Release builds force it off.
* **`.env` is packaged as an asset in every build** (`pubspec.yaml`). If `DEV_EMAIL`/`DEV_PASSWORD` are present they ship
  inside the APK even though the bypass is disabled in release. (`mobile/.env` contents were not inspected.)
  **TODO:** keep dev credentials out of the bundled file (use `--dart-define` or a separate dev asset).
* The web CSP, key-type guard and `timedFetch` are good; nothing in the code puts service-role keys in either client.
  The anon key and project URL are public by design — security rests entirely on the RLS policies, which cannot be
  reviewed for the six base tables because their DDL is absent.

### Duplicated logic (drift risk)

Business rules exist in up to four places: TypeScript `ui/src/domain`, Dart `mobile/lib/models`, SQL functions
(`claim_principal`, `spending_excluded_expense_ids`, …) and the Deno `push-notify/core` and `ai-chat/tools`
(restated because Deno cannot import the app). Mitigations exist — `src/domain/notifications/parity.test.ts`, the
shared quick-add fixture, and the shared engine bundle — but Dart models and `ai-chat` tools are only convention-synced.

### Hard-coded values / locale assumptions

* Currency defaults to INR; the "₹500" low-balance threshold, 22:00 reminder, and 16th / last-day summary are constants
  in `push-notify/core` (not user-configurable). Only 9 currencies are offered (`ui/src/lib/format.ts`).
* Statement parsers cover **HDFC Bank, Airtel Payments Bank, Paytm UPI** and a generic table reader; SMS/receipt parsers
  and card/UPI wording are India-specific. Scanned (image-only) PDFs are detected but not read (`OCR_EXTRACTOR` slot in
  `services/statementImport/extractors.ts` is unfilled).
* Paging/limits: `PAGE_SIZE = 20`, `MONTHLY_AGGREGATE_LIMIT = 2000` (`ui/src/domain/defaults.ts`), 1000-row page reads
  (`services/db.ts`). Reports on the phone read two years of history into memory once.
* `APP_VERSION = '1.0.0'` is hard-coded in `domain/defaults.ts` and in the Supabase client header; `pubspec.yaml` is
  `1.0.0+1`, and its description is still "A new Flutter project."

### Half-built / dormant

* **Android push (FCM)** is implemented in app and function but unsupported until Firebase is configured.
* **iOS / macOS / Linux / Windows / Flutter-web** runner folders exist from the template; only Android is built and
  tested in practice. On iOS the WebView engine is unavailable, so Reports and statement import fall back or are limited
  (**Unknown** exactly which).
* Several screens are **very large** and hard to change safely: `mobile/lib/screens/cards/card_statement_screen.dart`
  (~1.6k lines), `screens/statement_import/import_statement_screen.dart` (~1.6k), `providers/statement_import_provider.dart`
  (~1.5k), `ui/src/features/statementImport/ImportStatementPage.tsx` (~1.3k), `ui/src/features/creditCards/CardStatementPage.tsx`.

### Tests & docs gaps

* **Web tests are logic-only**: Vitest runs in the Node environment on `*.test.ts`; there are no component, route or
  end-to-end tests for the React UI. The Flutter side has UI/widget tests (`ui_render_test.dart`, etc.).
* **Edge Functions:** `ai-chat` has 8 Deno test files; `push-notify` has no tests of its own (only the parity tests in
  `ui/`).
* **Doc drift:** `ui/README.md` says "240 tests" (now 875) and that only migration 004 was added; its architecture
  tree lists migrations 004–008 only. `ai-chat/README.md` says "exactly twelve tools (nine read, three write)" while
  `tools/read_tools.ts` / `write_tools.ts` declare 10 read + 4 write tools (including `get_tag_spending` and
  `record_card_bill_payment`). `ui/docs/IMPLEMENTATION_PLAN.md` is the original plan ("nothing is added to the database")
  and is historical. `mobile/README.md` ends with Flutter template boilerplate. The AI default model ids named in the
  docs (e.g. `gemini-3.8-flash`) were not verified.
* No `TODO`/`FIXME` markers exist in application code apart from the Android signing note; lint suppressions are
  nearly absent (one file under `ui/src` mentions `eslint-disable`/`@ts-*`). Debt here is structural, not annotated.

### Quick checklist before changing things

1. Which repo does the change belong to — and is `ui/` in the right one? (§7, first bullet)
2. Does it need a migration? Add the next number (028), note it in §4, and extend the capabilities probe in both
   `ui/src/services/capabilities.ts` and `mobile/lib/services/schema_capabilities.dart`.
3. Did you touch parsing, classification, duplicates, EMI/card import or insights? Rebuild the engine bundle and the APK.
4. Did you touch a spending/balance definition? Update the TypeScript, Dart, SQL **and** `push-notify`/`ai-chat` copies, and run the parity tests.
5. Run `npm run validate` in `ui/`; run the Flutter tests with Flutter **3.22.1** (not the newer SDK on `D:/tools/flutter`).
