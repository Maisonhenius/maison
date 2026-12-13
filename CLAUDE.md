# Maison Henius

Luxury niche perfume house. FastAPI + Hotwire (Turbo/Stimulus) + Supabase.

> **Companion docs** (read on demand — NOT auto-loaded):
> - `docs/DEPLOY.md` — Railway redeploy recipe, custom-domain DNS, broken-CLI workaround
> - `docs/MEDIA.md` — scroll-cinematic architecture, image size targets, cwebp/ffmpeg recipes
> - `docs/NANO-BANANA.md` — image-editing workflow + AI-edited asset inventory

## Project

- FastAPI backend with Jinja2 templates, Hotwire (Turbo Drive + Stimulus)
- Supabase for auth (customer email/password + admin magic link), database, and realtime
- Serve locally: `cd server && uvicorn app:app --reload --port 3000`
- Install deps: `cd server && pip install -r requirements.txt`
- Stripe local testing: `stripe listen --forward-to localhost:3000/api/stripe/webhook` (separate terminal)
- Env vars in `.env.local` (gitignored) - Supabase URL, keys, DB password, Stripe keys + webhook secret, RESEND_API_KEY
- Brand bible lives in `BRAND.md` - read it before writing any copy
- Canva reference site has richer fragrance content: https://maisonhenius.my.canva.site/fragrances

## Architecture

```
server/
  app.py                  <- FastAPI app, all routes + API endpoints
  email_service.py        <- Resend SDK: branded transactional emails (auth + order status notifications)
  requirements.txt        <- gitignored (local dev with test deps); deploy uses root requirements.txt
  tests/                  <- gitignored, local only
    conftest.py           <- Shared fixtures (async client). Lazy-imports app inside fixture.
    test_email.py / test_routes.py / test_stripe.py
  templates/
    layout.html           <- base template (nav, footer, Hotwire importmap, CDN scripts)
    index.html            <- landing page (extends layout)
    products/detail.html  <- single product template (data from route param, serves all 5)
    story.html            <- Our Story / Universe page (centered text + image sections)
    terms.html / privacy.html  <- legal pages (extend layout, `.legal-*` CSS)
    cart.html             <- Cart page (MaisonCart localStorage)
    checkout.html         <- Checkout (requires login, creates Stripe Checkout Session)
    checkout-success.html <- Order confirmation after Stripe payment
    profile.html          <- User profile (fetches from /api/profile)
    login.html / signup.html / forgot-password.html / reset-password.html  <- customer auth (standalone, no layout)
    admin/
      layout.html         <- Admin base (sidebar nav, auth guard via JS)
      login.html          <- Admin magic link auth (standalone)
      auth-callback.html  <- Magic link redirect handler (extracts token, stores, redirects)
      dashboard.html      <- Stats + recent orders (from /api/admin/stats)
      orders.html         <- Orders list: search, date filter, expandable rows, status update + email
      products.html       <- DB-backed products list: thumbnails, hide/show toggle, edit/delete
      product_form.html   <- Create + edit (mode=create|edit); image+video upload widgets
      content.html / content_edit.html  <- CMS overview + per-page PAGE_CONTENT_SCHEMA editor
      messages.html       <- Messages list + read/unread (from /api/admin/messages)
    shop.html             <- /shop e-commerce grid (dark theme, sort dropdown; no family filter)
  migrations/             <- Schema + seed scripts (run via `python migrations/run_migration.py <file.sql>`)

# Root-level files (outside server/)
requirements.txt          <- Production deps (committed). Used by Railway/Docker build
Procfile                  <- Start command for Railpack/Procfile builder
.env.local                <- SUPABASE_URL/ANON_KEY/SERVICE_ROLE_KEY, DATABASE_URL, STRIPE_* keys + webhook secret, RESEND_API_KEY
js/application.js         <- Turbo + Stimulus init, GSAP/Lenis lifecycle on turbo events
js/cart.js                <- MaisonCart module (localStorage + Supabase sync when logged in)
css/style.css             <- Shared public styles (nav, footer, typography, reset, mobile nav)
admin/admin.css           <- Shared admin styles (sidebar, layout, responsive)
BRAND.md                  <- Brand strategy, tone, visual identity, collection details
assets/
  images/logo-crest-gold.webp / logotype-gold.webp  <- Gold logos (#E9DB90), public pages; logo.svg/logotype.webp = admin only
  videos/web/             <- Web-optimized videos: brand-film-silent.{mp4,webm} + brand-film-audio.m4a (hero) + scroll-cinematic.mp4
  pictures/               <- Product photography, landscapes, olfactory pyramids
  pictures/ingredients/   <- 32 ingredient WebP photos (800px, ~170KB each). 4K PNG originals gitignored
```

## Async DB Helpers (MUST USE for all DB code)

`supabase-py` is **synchronous**. Calling `.execute()` directly in an `async def` route blocks
the asyncio event loop for the whole round-trip (~100–400ms), starving every other request.
Every Supabase call in `app.py` is wrapped in one of two thread-offload helpers:

```python
async def _db(query):                                # for builder chains
    return await asyncio.to_thread(query.execute)

async def _to_thread(callable_, *args, **kwargs):    # for auth / stripe / email / ad-hoc
    return await asyncio.to_thread(callable_, *args, **kwargs)
```

Patterns:
```python
result = await _db(supabase.table("orders").select("*").eq("id", x))        # NOT .execute() directly
user   = await _to_thread(supabase.auth.get_user, token)                    # auth/stripe/resend
await _db(supabase.table("order_items").insert(rows))                       # batch list insert, NOT a loop
profile, addresses, orders = await asyncio.gather(...)                      # parallelize independent reads
```

- **Batch inserts over loops** — `supabase-py` accepts a list to `.insert()`. Avoid N+1 round-trips.
- **Parallelize independent reads** with `asyncio.gather` (done in `/api/profile`, `/api/admin/stats`).
- **Both `get_authenticated_user()` and `get_admin_user()` are `async`** — callers must `await` them.

## Auth System

- **Customer**: email/password via Supabase Auth (`/login`, `/signup`). API `POST /api/auth/login|signup`. Token in `localStorage['maison_auth']`.
- **Admin**: magic link (`/admin/login`), restricted to `husein.aldarawish@gmail.com` only (the second owner address was removed 2026-11-27 at the owner's request — do not re-add it). API `POST /api/admin/auth/send-link`. Token in `localStorage['maison_admin_auth']`. All `/api/admin/*` check it via `get_admin_user()`.
- Nav profile icon → `/profile` when logged in, `/login` when not.
- **Magic-link redirect allowlist (silent-fail trap)**: `send-link` / forgot-password build `redirect_to` from the live `host` header, so EVERY auth-serving domain (canonical `www.maisonhenius.com`) must have its callback paths on the Supabase Redirect URLs allowlist (Auth > URL Configuration). A `redirect_to` not on the list does NOT error — Supabase silently falls back to the Site URL, dumping the user on the home page instead of `/admin/auth/callback`. Fixed with wildcards `https://www.maisonhenius.com/**` + `https://maisonhenius.com/**`; Site URL = `https://www.maisonhenius.com/`.
- **Accounts are confirmed automatically; email is verified separately (owner decision 2026-11-28).** Sign-up = `admin.create_user(email_confirm=True)` + immediate sign-in (signup.html stores the token and goes on). Old never-confirmed accounts are unlocked on sign-in (`_auto_confirm`) or when someone tries to sign up with that email. **Verification** is our own signed link `/verify-email?u=<uid>&k=<HMAC>` (`_verify_key`, `verify-email.html`) → sets `user_metadata.email_verified_at`. The "Verify Your Email" email (`send_verify_email`) goes out at sign-up and again on every sign-in at most once per `VERIFY_REMINDER_HOURS` (24) until verified (`verify_sent_at` in user_metadata); the profile shows a banner + "Send the email again" (`POST /api/auth/resend-verification`, 1/min). `/api/profile` returns `email_verified`. Banned (locked) accounts get "This account is locked…" (403 `code: locked`). **TRAP: never look a user up with `generate_link` — `magiclink` CREATES the account for any email, and `recovery` CANCELS any reset link the person is waiting for. `_find_auth_user` looks up via `profiles.email` → `get_user_by_id`, falling back to `list_users`** (regression tests `test_lookups_never_create_accounts`, `test_lookup_does_not_cancel_a_pending_reset_link`). **Password reset is scanner-proof (2026-11-28):** the email links to `/reset-password?t=<hashed_token>` (from `generate_link(recovery).properties.hashed_token`); opening the page uses nothing up (email security scanners open every link); the token is verified with `verify_otp(token_hash, type=recovery)` only when the form is submitted, then `admin.update_user_by_id(password)`. Old `#access_token` links still work. Min password 8 everywhere. A LOCKED (banned / revoked) account can't verify the code: the reset API returns 403 `code: locked` and the page says the account is locked — it is NOT an expiry. Measured 2026-11-28: reset codes stay valid well over 5 min (Supabase default 1 h). Customer login uses a per-request `_anon_client()`. Show/hide password eye = `templates/_password_toggle.html`. Tests: `server/tests/test_auth.py`. Full customer journey was tested end to end on 2026-11-28 (real Supabase + Resend + Stripe test mode) and the test data removed.
- **Checkout requires login**: `/checkout` → `/login?redirect=/checkout` if not authed. Login/signup pass `?redirect=` between each other.
- **Stripe Checkout**: Checkout → Stripe Checkout Session → hosted page → webhook creates order on success → `/checkout/success`.

## API Routes

| Route | Method | Auth | Purpose |
|-------|--------|------|---------|
| `/terms`, `/privacy` | GET | None | Legal pages |
| `/api/auth/login` | POST | None | Customer login |
| `/api/auth/signup` | POST | None | Customer registration + profile creation |
| `/api/auth/forgot-password` | POST | None | Send password reset email |
| `/api/auth/reset-password` | POST | None | Update password (requires reset token) |
| `/api/checkout/create-session` | POST | Bearer | Create Stripe Checkout Session — validates items server-side, returns redirect URL |
| `/api/stripe/webhook` | POST | Stripe Sig | Handle events (checkout.session.completed → create order, clear cart) |
| `/checkout/success` | GET | None | Order confirmation after Stripe payment (self-healing) |
| `/api/messages` | POST | None | Submit contact form message |
| `/api/profile` | GET/PATCH | Bearer | Profile + addresses + orders / update full_name, phone |
| `/api/admin/auth/send-link` | POST | None | Send admin magic link (whitelist check) |
| `/admin/auth/callback` | GET | None | Handle magic link redirect (extracts token client-side) |
| `/api/admin/stats` | GET | Admin | Dashboard stats (order count, revenue, messages) |
| `/api/admin/orders` | GET | Admin | List most-recent 500 orders (capped) |
| `/api/admin/orders/{id}` | PATCH | Admin | Update status + send customer email (shipped/delivered/cancelled) |
| `/api/admin/messages` | GET | Admin | List most-recent 500 messages (capped) |
| `/api/admin/messages/{id}/read` | PATCH | Admin | Mark message as read |
| `/api/admin/messages?folder=` | GET | Admin | inbox/spam/archived + counts (old spam >30 days deleted on read) |
| `/api/admin/messages/unread-count` | GET | Admin | Menu badge (unread Inbox only) |
| `/api/admin/messages/{id}` | PATCH/DELETE | Admin | `{read?, status?}` / delete |
| `/api/admin/messages/mark-all-read`, `/{id}/spam`, `/{id}/not-spam` | POST | Admin | Spam = move + block sender (opt. `domain`); not-spam = back to Inbox + unblock |
| `/api/admin/blocked-senders[/{id}]` | GET/POST/DELETE | Admin | Blocked addresses / `@domain`s |
| `/api/checkout/quote` (with `code`) | POST | Bearer for codes | Applies a discount code → `discount`, `code_error` |
| `/api/admin/discounts[/{id}]` | GET/POST/PATCH/DELETE | Admin | List (+uses/sales) / create one or a batch / disable / delete unused |
| `/api/admin/discounts/{id}/send`, `/api/admin/discounts/export?batch=` | POST / GET | Admin | Email a code / CSV |
| `/api/profile/addresses` | POST | Bearer | Create address |
| `/api/profile/addresses/{id}` | PATCH/DELETE | Bearer | Update / delete address |
| `/api/profile/addresses/{id}/default` | PATCH | Bearer | Set default address |
| `/api/cart` | GET/POST | Bearer | Get cart / add item |
| `/api/cart/{id}` | PATCH/DELETE | Bearer | Update quantity / remove item |
| `/api/cart/sync` | POST | Bearer | Merge localStorage cart with server on login |

## Supabase Database

Tables: `profiles`, `addresses`, `orders`, `order_items`, `messages`, `cart_items`. All RLS-enabled.
- **profiles**: id (uuid), full_name, email, phone, created_at, updated_at
- **addresses**: id, user_id, full_name, phone, line1, line2, city, state, postal_code, country, is_default, created_at
- **orders**: id (text MH-*), user_id, customer_name/email/phone, shipping_address (jsonb), items (jsonb), subtotal, shipping, total, status, stripe_session_id, created_at
- **order_items**: id, order_id (FK→orders), product_id, product_name, product_family, price, quantity, line_total (generated), created_at — for analytics (best sellers, revenue/product)
- **cart_items**: id, user_id, product_id, product_name, product_family, product_price, product_image, quantity, created_at

## Hotwire Integration

- **Turbo Drive**: SPA-like nav (intercepts links, swaps body). **Stimulus**: JS controllers w/ `connect()`/`disconnect()`. **Import maps**: CDN Turbo + Stimulus (no bundler).
- **GSAP/Lenis lifecycle**: killed on `turbo:before-render`, reinited on `turbo:load`. Inline listeners use the guard IIFE pattern (see Gotchas).
- **Lenis ticker cleanup**: `turbo:before-render` must remove the GSAP ticker callback BEFORE destroying Lenis, or `null.raf()` crashes the page.
- `layout.html` is the single source of truth for nav + footer on all public pages.

## Brand Rules

- **Read `BRAND.md` before any copy, color, or design decision.**
- Colors: Black `#0a0a08`, Ivory `#faf9f6`, Gold `#e9db90`/`#b8a44e`, White `#fff`
- Fonts: Cormorant Garamond (headings, weight 300, italic), Montserrat (body, weight 300)
- Tone: Narrative, poetic, confidently minimal. Never religious, trendy, or mass-market.
- Footer copyright: "Maison Henius" (brand name). Legal entity "Marisal Goods wholesalers -FZE" is used ONLY in legal docs, never in visible UI.

## Design Context

Before any frontend/design work, read these root files (generated via `/impeccable teach`; the `/impeccable` skill auto-loads them):
- **`PRODUCT.md`** — strategic source of truth. Register `brand` (design IS the product; cinematic storytelling leads, commerce serves). Users, purpose, brand personality, anti-references (no mass-market retail / hype-drop culture / baroque heavy-luxury), 5 design principles.
- **`DESIGN.md`** + **`DESIGN.json`** — visual system (Google Stitch format). North Star **"The Amber Hour."** Palette (Desert Ink `#0a0a08`, Imperial Gold `#e9db90`, Antique Gold `#b8a44e`, Atelier Ivory `#faf9f6`, Warm Sand `#f5f0e8`, Canyon Ochre `#d4614b`), type scale, two button languages (solid-gold commerce CTA + ghost-to-fill editorial), borderless-line inputs, gold divider, named rules (Glow, No-Pure-Black, Wide-Tracking, Warm-Shadow).

`BRAND.md` is the prose brand bible; PRODUCT.md/DESIGN.md are the machine-readable contract derived from it.

## Mobile / Responsive

Mobile-first. Tested viewports: 320×568 (iPhone SE worst case), 375×812, 768 (iPad portrait) — verify with Playwright before claiming a mobile fix done.
- **iOS auto-zoom prevention**: global `@media (max-width: 768px) { input, select, textarea { font-size: 16px !important } }` in `style.css`. iOS Safari force-zooms 1.5x on inputs < 16px — the `!important` is intentional, do NOT remove. The 4 standalone auth pages inline their own copy on `.auth__input` (they don't load `style.css`) — keep all in sync.
- **iOS `100dvh` pattern**: every `100vh` is paired with a `100dvh` override on the next line (`height: 100vh; height: 100dvh;`). iOS Safari's `100vh` is the LARGE viewport (toolbar collapsed) so content gets cut off; `100dvh` adjusts in real-time. Applied across index/story/cart/checkout/auth/admin. ALWAYS use this for new full-height containers.
- **Touch targets ≥ 44×44 px** (WCAG 2.5.5 + Apple HIG): nav icons, hamburger, cart qty buttons, auth submit (`min-height: 48px`), profile address actions (negative-margin trick), product hero CTA (full-width mobile).
- **Never `100vw` for full-bleed** — it includes scrollbar width and overflows. Use `width: 100%`. `body { overflow-x: hidden }` is the global safety net. Never add `user-scalable=no`.
- **Global `img { border-radius: 12px }`**: full-bleed images (`.product-mood__img`, `.story-hero__img`, `.product-hero__media`) need explicit `border-radius: 0` to override. Check when adding any edge-to-edge image.
- **Hamburger nav < 768px**: nav switches flex → CSS grid (`grid-template-columns: 1fr auto 1fr`) to center logo regardless of side widths (hamburger `justify-self: start`, logo `center`, icons `end`).
- **Product hero CTA stacks vertically < 480px** (`.product-hero__bar` → column). Don't fit side-by-side at 320px.
- **Scroll-to-top FAB on all viewports** (44×44px). Watch for overlap with `/story` pillar text at narrow widths — add a selective per-page hide, not a global one.

## Animation Stack

- **GSAP 3.12 + ScrollTrigger** + **Lenis 1.1** (all CDN). Lenis connected to GSAP ticker.
- **No SplitText** — paid plugin, NOT on public CDN, crashes the script. Use clipPath mask reveals.
- **Hash anchors**: `application.js` intercepts `<a href="#...">` for Lenis smooth scroll. Must `ScrollTrigger.refresh()` before `lenis.scrollTo()` (pin spacer heights). Cross-page hash links handled in `turbo:load` with a 300ms delay.
- **Lenis cleanup is defensive** — `lenis.destroy()` / `gsap.ticker.remove()` / `ScrollTrigger.kill()` all try/catch-wrapped in `application.js`, run on `turbo:before-render` AND start of `turbo:load` (idempotent).
- **Global error logger** (`application.js`): `window.error` + `unhandledrejection` log as `[maison] uncaught error: ...`. Check console for these tags first when a page freezes.
- **Scroll cinematic = `<video>` + `currentTime` scrub, NOT canvas + frames** (see Gotchas + `docs/MEDIA.md`).

## Testing

**Tests are gitignored** (`server/tests/`, `server/requirements.txt`, `server/pytest.ini`, `server/TESTING.md`) — local-only to keep the deploy repo lean. Fresh clones don't have them; re-add via `git rm --cached`.
- Run: `cd server && python3 -m pytest tests/ -v`. Framework: pytest + pytest-asyncio + httpx.
- 100% coverage goal — write tests for new functions, bug fixes, conditionals.
- **Harness skips startup events**: httpx `ASGITransport` doesn't run FastAPI lifespan, so `_PRODUCTS_CACHE` is empty and product routes 404. The `client` fixture populates it via `await app.reload_products_cache()` before yielding. Required for product-dependent tests.

## Browser Testing

- **Always use Playwright** MCP tools, never Chrome MCP. Delegate Playwright to a subagent via the Agent tool — never run it directly in the main session.
- **Quick visual checks**: don't spawn agents. Ensure the dev server is running and tell the user which URL to check in their own browser. Playwright only for comprehensive automated testing or when explicitly requested.

## Gotchas

### Dev / data
- **Dev server**: `cd server && uvicorn app:app --reload --port 3000`. NOT `npx serve` / `python3 -m http.server`. `.env.local` must exist at project root (loaded via python-dotenv).
- **`--reload` only watches Python files** — DB-only changes (seeded row, data migration) don't reload `_PRODUCTS_CACHE`. Touch `app.py`, restart, or trigger an admin mutation that calls `reload_products_cache()`.
- **`psql` is NOT installed locally**. Schema migrations: `cd server && python migrations/run_migration.py <name.sql>` (psycopg2 + `DATABASE_URL`). Data migrations are standalone Python scripts using `supabase-py` + service role key (see `002_seed_products.py`, `008_*.py`). **The Supabase MCP server is NOT connected to Maison** (linked account only exposes unrelated `halulu` projects) — for ad-hoc DB reads/writes use a `psycopg2` + `DATABASE_URL` one-liner, never the `mcp__*Supabase*` tools.
- **`DATABASE_URL` direct host is IPv6-only and times out from local (~75s)** — `db.rmliognhrimbcwbyjikf.supabase.co` has no IPv4 A record. `run_migration.py` will hang. For local migrations + ad-hoc psycopg2 use the **session pooler**: host `aws-1-ap-south-1.pooler.supabase.com`, port `5432`, user `postgres.rmliognhrimbcwbyjikf` (tenant.user format, NOT plain `postgres`), `sslmode=require`. Production is unaffected (Railway reaches IPv6 fine).
- **Next migration number = `ls server/migrations/ | tail -1` + 1** — numbers are NOT contiguous (e.g. `010_add_product_hero_image.sql` was followed by `011_drop_product_hero_image.sql` that undid it). Don't pick by counting files.
- **Product data** lives in Supabase `products`, loaded into `_PRODUCTS_CACHE` at startup. Use `get_product(id)` / `get_products_dict()` / `await reload_products_cache()` — never read the cache directly. Every admin mutation auto-invalidates it.
- **Server-side price validation**: all purchase paths validate via `get_product(id)` (rejects hidden products). Pass `include_hidden=True` ONLY when reconstructing a paid order in the Stripe webhook fallback.
- **"PRODUCTS dict" is gone** — any stale doc/commit saying so refers to pre-migration-001 code. It's now a DB row mapped by `_row_to_product()` to the same shape.
- **Product image filenames** `Velvet Waterfall .png` and `Oud Passion .png` have trailing spaces — URL-encode as `%20`.
- **Static files** mounted as 4 separate dirs (`/static/{css,js,assets,admin}`) — never exposes project root. Root files (favicon) via whitelist route.

### Admin auth
- **`localStorage["maison_admin_auth"]` is JSON-stringified, NOT a raw token** (trap: silent 401s). Auth-callback stores `JSON.stringify({access_token,...})`. Every admin page MUST `JSON.parse(auth).access_token` before sending it as a Bearer header. Working pattern in `admin/dashboard.html`; mirror it on every new admin page.
- **Admin pages must auto-redirect to `/admin/login` on 401** — Supabase JWTs expire ~1h. Detect `r.status === 401`, clear the localStorage key, `window.location.href = '/admin/login'`. Otherwise the page sits on "Failed to load (status 401)" forever.
- **Admin auth guard**: `admin/layout.html` JS checks `maison_admin_auth` and redirects before render.
- **Headless admin auth for tests**: mint a one-shot magic link via `supabase.auth.admin.generate_link({"type":"magiclink","email":"husein.aldarawish@gmail.com","options":{"redirect_to":".../admin/auth/callback"}})`, navigate to it (stores token in localStorage). Single-use, ~1h TTL; `error=otp_expired` → regenerate.

### Turbo / JS lifecycle
- **`turbo:load` listeners need TWO guards** (trap: real bugs, not just warnings):
  1. **IIFE guard** (per JS load): `(function(){ if(window._pageInitBound) return; window._pageInitBound=true; document.addEventListener('turbo:load', ...); })()` — registers once, no accumulation.
  2. **Page-presence guard** (per fire): `if (!document.querySelector('.unique-page-element')) return;` as FIRST line. Without it the listener fires on EVERY navigation (e.g. `profile.html` was force-redirecting logged-out users to `/login` on every nav). Sentinels: landing `.hero__video`, story `.story-hero`, profile `#addressList`, product `.product-hero`, cart `#cartItems`, checkout `#checkoutForm`. Animation pages also need `requestAnimationFrame` wrapping + `ScrollTrigger.refresh()` at end.
- **Standalone pages + Turbo** (login, signup, forgot/reset-password, admin/login, admin/auth-callback don't extend `layout.html`): links to them MUST have `data-turbo="false"` — else Turbo SPA-navigates, corrupts GSAP state, back-nav shows blank. They also don't load `style.css`, so global mobile rules (iOS-zoom, touch targets) must be DUPLICATED into each one's inline `<style>` — keep in sync.
- **Mobile nav double-init**: `initMobileNav()` runs immediately AND on `turbo:load`; the `dataset.mobileNavInit` guard prevents duplicate listeners. Do NOT remove it.
- **Landing nav lives in THREE places** — `index.html` overrides `{% block nav %}` with its own hero header. Nav changes must mirror: `layout.html` nav, `index.html` hero nav, AND the `#mobileNav` overlay in `layout.html`.
- **`application.js` cache-busting**: bump the `?v=N` in `layout.html` after editing (browser caches the ES module hard). `style.css` cache-bust is at **`?v=8`** — bump when editing it.
- **`cart.js` is global** (loaded in `layout.html`); `MaisonCart` is on every page.
- **ScrollTrigger pin vs CSS sticky**: scroll-video uses `position: relative` — ScrollTrigger handles pinning.

### Scroll cinematic (full architecture in `docs/MEDIA.md`)
- **Uses native `<video>` + `currentTime` scrub, NOT canvas + ImageBitmap. DON'T revert.** The old canvas approach preloaded 121 WebP frames as ImageBitmaps (~1 GB RGBA) and OOM-crashed every iOS Safari tab. The video pipeline caps at ~30 MB. If smoothness regresses, debug the `requestAnimationFrame` coalescing in `applyScrub` — don't swap back to frames.
- **ScrollTrigger MUST be created synchronously**, not gated on `loadedmetadata` (a starved video means the section never pins). **Prime the video** via `play().then(()=>{pause(); currentTime=0.001})` through an IntersectionObserver — iOS won't render `currentTime` on a paused video that never played. **Don't add high-priority `<link rel=preload as=video>` for both hero AND scroll-cinematic** — the preload scanner starves one.

### Video / images
- **Homepage hero film = 4 versions, picked by screen shape (2026-11-19, owner's "MH Brand Film – Wide version", 1920×1080 62 s).** Admin → Content → Hero fields: `video` (wide 1080p, computers + screens held sideways), `video_mobile` (wide 720p, small sideways screens ≤1400 device px), `video_tablet` (3:4 810×1080, upright tablets, aspect 0.62–1), `video_phone` (9:16 720×1280, upright phones, aspect <0.62), plus `poster` / `poster_tablet` / `poster_phone` stills. Files in Supabase `page-media/hero/`. The inline script after `<video class="hero__video">` (index.html) picks the version, swaps on rotation keeping currentTime, and falls back on error. Every screen is `object-fit: cover` (no bands — owner rejected the blurred-band layout). Upright cuts were reframed scene by scene with ffmpeg crop keyframes (focus per scene). Non-video admin values (e.g. a Vimeo page link) are ignored via `is_video_url` and the built-in defaults play. Each admin media field now has help text, Upload, **Download**, and a link box with a "not a video file" warning. Sound = `assets/videos/web/mh-brand-film-audio.m4a`. **Plays ONCE (no `loop`, owner request 2026-11-20)**: on `ended` the film rests on its last frame, the sound pauses, and a round icon-only ↻ Replay button (`#heroReplay`, same look as the sound button, just left of it) fades in; Replay (or turning sound on after the end) restarts film + sound from 0. `data-ended` on the video blocks every auto-play path (version-swap `loadedmetadata`, `tryHeroPlay`), so rotating after the end doesn't restart it. On ≤600px the centre scroll line hides while Replay shows. The audio has no `loop` either. **Rollback point → `docs/ROLLBACK.md`** (branch `backup/before-new-hero-film-2026-11-19`).
- **Hero video is SILENT + separate `<audio>` toggle. Don't merge audio back into the video.** macOS Safari blocks autoplay of any video with an audio track (even `muted`). `brand-film-silent.{mp4,webm}` (autoplays) + `brand-film-audio.m4a` (toggle). MP4 source FIRST so Safari grabs H.264. Full reasoning + the `.m4a` MIME registration in `docs/MEDIA.md`.
- **Always check image dimensions before encoding** — `cwebp` doesn't auto-resize; forget `-resize WIDTH 0` and you ship a 4K image at 600px (~1 MB wasted/file). Recipes + size targets in `docs/MEDIA.md`.
- **Square images — NEVER use `aspect-ratio`** (breaks in flex/inline-block/with HTML w/h attrs; has failed repeatedly). Use explicit equal `width`+`height` on container + `overflow:hidden`, then `width:100%;height:100%;object-fit:cover` on `<img>` (remove HTML w/h attrs). In CSS grid use the padding-bottom trick: `padding-bottom:100%;position:relative;overflow:hidden` on wrapper + `position:absolute;inset:0;...object-fit:cover` on img (what `.product-explore__card-img` uses).
- **Three product image sections are INDEPENDENT — always ask which before swapping**: (1) landing collection cards `card_image`, (2) product Explore More `card_image`, (3) product Mood section `mood_image`. Changing one ≠ changing the others.
- **Ingredient changes touch THREE assets**: ingredient image in `ingredients/`, bottle hero `bottle-{slug}.webp`, AND card `card-{slug}.webp`. Miss one → old ingredient still visible.
- **Shared ingredient images need copies, not renames**: `rose.webp` etc. are reused across products. To rename the display for ONE product, copy `rose.webp` → `moldavian-rose.webp` and update only that product's `images` array. Template renders display names from filenames via `{{ img | replace('-',' ') | title }}`.
- **`.product-bottle__img` uses `box-shadow` + `border-radius`, NOT `filter: drop-shadow`** — bottle heroes are full-frame photos with their own cream backdrop. If you swap back to cutout PNGs, revert to `filter: drop-shadow(...)` (box-shadow on a cutout renders a rectangular halo). Width `clamp(280px,42vw,480px)`.
- **Product explore cards**: name is a separate `<span>` below the `.product-explore__card-img` wrapper, NOT overlaid. Don't add gradient overlays.
- **GSAP `fromTo` + lazy images flicker**: don't `gsap.fromTo(img,{opacity:0},{opacity:1})` on `loading="lazy"`/`decoding="async"` images (browser shows it, GSAP hides then re-animates → flicker). Set `opacity:0` in CSS, remove `loading="lazy"`, use `gsap.to()`. Applied on `.product-bottle__img`.
- **Hard refresh after in-place image swaps** — assets have 30-day `Cache-Control`. Warn the user to Cmd+Shift+R / use incognito.
- **Recovering overwritten images from git**: `git show COMMIT:'assets/.../file.webp' > new-name.webp` (find commit via `git log --oneline --follow -- path`). Save with a DISTINCT name — never overwrite before confirming.
- **Product hero is ONE media field** — `products.video` holds EITHER image OR video URL. `products/detail.html` renders `<video>` (ext `.mp4/.webm/.mov/.m4v`) or `<img>` via the `is_video_url()` Jinja global; empty → black bg. Hero class `.product-hero__media` (carries `border-radius:0`).

### Stripe / orders / cart
- **Webhook raw body**: `/api/stripe/webhook` must read `await request.body()` (raw bytes) for signature verification — parsed JSON breaks the check.
- **StripeObject metadata**: `Webhook.construct_event()` returns `StripeObject`; `session.metadata` has no `.get()` — `.to_dict()` first.
- **Metadata value cap = 500 chars**: `items_json` stores only `id` + `quantity` per item (name/family/price re-validated from the products cache in the fallback). 5 products at full verbosity hit 522 chars and broke checkout.
- **Jinja2 `order.items` collision**: `order.items` resolves to `dict.items()`, not the `"items"` key. Use `order['items']` bracket notation.
- **Order status flow**: `create-session` pre-creates `status="pending"` (abandoned-checkout: full customer info, payment incomplete). On payment, `_create_order_from_stripe_session()` → `_confirm_order()` transitions `pending → confirmed`, inserts `order_items`, clears server cart. Statuses: `pending, confirmed, shipped, delivered, cancelled`. shipped/delivered/cancelled auto-send a branded email; pending/confirmed don't.
- **`pending` excluded from revenue/total_orders stats** — `/api/admin/stats` uses `PAID_STATUSES={confirmed,shipped,delivered}`, exposes a separate `pending_orders` count. Cancelled also excluded from revenue.
- **Don't insert `order_items` or clear `cart_items` on pre-create** — only on `pending → confirmed` (in `_confirm_order`). Else abandoned checkouts pollute analytics / the user can't retry.
- **`/checkout/success` is self-healing** — verifies the Stripe session via API then calls `_create_order_from_stripe_session()` (same helper as the webhook), idempotent via existing-order check. Change the HELPER, not the webhook handler — both flow through it.
- **First checkout auto-saves to profile** — `create-session` inserts the typed address (`is_default=true`) if the user has zero saved addresses. Try/except so a save failure doesn't block payment. Trigger: `address.line1 AND address.city` present.
- **Postal code conditionally required**: `checkout.html` `REQUIRES_POSTAL = {US,GB,FR,DE}` only (Gulf countries optional). `syncPostalRequired()` toggles `required` + the `(optional)` hint. Adding a country → decide if it belongs in the set.
- **Cart sync is server-authoritative for logged-in users** — `loadFromServer()` always overwrites localStorage (empty included). DON'T add merge logic here (caused the "stale cart after checkout" bug); guest→login merge lives in `sync()`, called from `login.html`.
- **`loadFromServer()` skips on `/checkout/success`** (guard at top) — removing it re-introduces a race where the in-flight fetch repopulates localStorage after the page clears it.
- **`cart.js` evicts stale tokens on 401** — removes `maison_auth` from localStorage. Don't replace with a retry loop; the token is dead.
- **`cart.js` items include `serverId`** (not just product `id`) — lets logged-in mutations go in 1 round-trip instead of 2. Legacy items without it fall back via `_findServerItemId()`. Don't strip it.

### Server / middleware / email
- **Don't change middleware order in `app.py`** — `CacheControlMiddleware` added BEFORE `GZipMiddleware`. Starlette runs `add_middleware()` in reverse on responses, so GZip wraps CacheControl and `Vary: Accept-Encoding` lands after the cache headers.
- **`CacheControlMiddleware` MUST skip 4xx/5xx** — it sets `max-age=2592000` on static assets by PATH; without the status guard (`app.py:~100`, `if not 200 <= status < 300: return response`) it caches a 404 for 30 days, poisoning the client cache even after you add the asset. 2xx (incl. 206 range responses) still cached.
- **Email header = full gold logo** (`LOGO_URL` in `email_service.py` → `assets/images/logotype-gold-email.png`, 320w PNG ~35 KB, shown at 160px; alt text styled gold italic for when images are blocked). Every email uses `_base_html`, so it appears in all of them (2026-11-29). The gift email's code is white on the black background. The gift email (only) also shows the collection picture `assets/images/email-collection.jpg` (800w, from the owner's AI image: label typo 'GUT GF CONTROL' fixed to 'OUT OF CONTROL' by copying the label's own O, then 2x EDSR upscale; links to /shop) via `_base_html(image_url=...)` / `COLLECTION_IMAGE_URL`.
- **Deliverability (2026-11-29):** every email goes through `_send()` in `email_service.py` (never call `resend.Emails.send` directly): adds a plain-text version (`_plain_text()`), `reply_to` = `support@maisonhenius.com` unless set (new-message alerts keep the sender), and `List-Unsubscribe` on promotional mail (gift email, `promotional=True`). No Google Fonts `@import` in emails. Resend: DKIM + SPF verified, open/click tracking OFF (keep off). Owner to add DMARC TXT `_dmarc` = `v=DMARC1; p=none; rua=mailto:support@maisonhenius.com; adkim=r; aspf=r` in Cloudflare (this machine can't read public DNS to confirm).
- **Resend emails**: signup confirm / password reset / admin login sent via Resend from `noreply@maisonhenius.com`. Routes use `supabase.auth.admin.generate_link()` (service role) for verification URLs, then `email_service.py` delivers branded HTML. Exception: reset-password creates its own anon client (isolated `set_session()`). Module is `email_service.py` (not `email.py`) to dodge the stdlib conflict.

### CSS / layout
- **Footer has three rows**: `.footer__social` (Instagram/TikTok) → `.footer__links` (Terms/Privacy) → `.footer__legal` (copyright). New footer links go in `.footer__links`.
- **Terms & Privacy are editable in Admin > Content (2026-11-29).** `ALLOWED_CONTENT_PAGES` includes `terms` + `privacy`; each has `page.title`, `page.updated` (date line) and `page.body` (longtext, `rows: 40`) in `PAGE_CONTENT_SCHEMA`. Default text lives in `server/legal_content.py` (owner-approved rewrite: seller = Marisal Goods wholesalers -FZE, contact support@maisonhenius.com, pay in full at checkout, prices incl. taxes+duties (owner 2026-11-29: any HIGHER duty/tax an authority charges on delivery is the customer's, no claim against us), delivery separate, 14-day return of unopened sealed bottles refunding the product price only (delivery fee NOT refunded; opened/used/damaged = refund may be refused), no returns once opened, damage within 48 h, UAE law / Dubai courts only (owner removed the EU/UK-rights, 'legal rights not affected', 'long delay → cancel' and 'contact us first' clauses — flagged for the lawyer); privacy names Stripe, Supabase, Railway, Cloudflare, Resend, Microsoft 365, Weglot, CDNs, warehouse). Both routes render `templates/legal_page.html` via `_legal_page()`; the body uses `journal.render_body()` (escapes first; `##`, `###`, `- `, `1. `, `**bold**`, links incl. mailto). Old `terms.html`/`privacy.html` were removed. Admin editor title comes from `page_name` in the route. Tests: `server/tests/test_legal.py`. Owner should still have a UAE lawyer review them. `signup.html` `.auth__agree` links to `/terms` + `/privacy`.
- **Our Story "The Craft" (≥769px): picture spans the full height of the text column** (owner chose "Option A"). `.story-craft__inner` stretches, `.story-craft__img` is `position:absolute; inset:0` inside its frame (so the image never sets the row height) with `object-fit: cover`; top aligns with the label, bottom with the last paragraph whatever the text length. Phones keep the stacked layout. Note: `position: sticky` does NOT work on this site — `html`/`body` `overflow-x: hidden` makes body a scroll container; use ScrollTrigger pinning instead.
- **Pseudo-element overflow on mobile**: `.story-craft__image::before` (`inset:-10% -5%` gold halo) bleeds past the viewport; `.story-craft` gets `overflow:hidden` < 768px. Check decorative `::before`/`::after` with negative inset.
- **Cart badge offset on mobile**: `.nav__cart` mobile `padding:13px` shifts the absolute `.cart-badge`; the mobile breakpoint overrides it to `top:2px; right:0px`. Recalc if you change the padding.

## Assets (images & video)

Repo images are WebP (PNG/JPG originals gitignored). Size targets + cwebp/ffmpeg recipes + the full tracked-vs-gitignored lists live in `docs/MEDIA.md`.

- **`products` table has 4 image fields**: `card_image` (square 1200², landing collection + product Explore More), `mood_image` (landscape 1920×1072, product Mood section only), `bottle_image` (portrait 1200×1490, product "The Bottle" section), `explore_image` (legacy square variants, not currently referenced).
- **Fields hold EITHER a full URL OR a legacy bare filename. NEVER prepend a `/static/` path manually in a template — always resolve via the Jinja filter** (passes URLs through, prefixes only bare names):
  - `{{ p.card_image | product_image }}` → `/static/assets/pictures/Collection & Fragrances/`
  - `{{ slug | ingredient_image }}` → `/static/assets/pictures/ingredients/{slug}.webp`
  - `{{ p.video | product_video }}` → `/static/assets/videos/web/`
  - `{{ value | page_media }}` → `/static/assets/` (CMS images/videos)

  Migration 008 moved existing product media to Supabase Storage URLs; new admin uploads write there too.
- **Logos (2026-11-19, owner's new artwork recoloured to the site gold #E9DB90):** public pages use `assets/images/logo-crest-gold.webp` (crest, 320², nav + mobile menu + forgot/reset pages), `assets/images/logotype-gold.webp` (crest + "Maison Henius" between two dots, 420w; footer + login/signup), and `logo-crest-gold.png` (256², tab icon + JSON-LD logo). Root `favicon.ico` / `favicon-32x32.png` / `apple-touch-icon.png` regenerated from the same crest. NEW file names on purpose: `/static/assets/*` is cached 30 days, so swapping a file in place would show the old logo to returning visitors. The old gold `logo.svg` / `logotype.webp` are kept and still used by the **admin pages only** (owner's choice). The new logotype has no "Collection Eaux de Parfums" subtitle.

## Performance

Three layers near the top of `server/app.py`:
1. **`mimetypes.add_type("image/webp", ".webp")`** (and `.m4a` → `audio/mp4`) at import, before any `StaticFiles` mount — the default Linux registry served WebP as `text/plain`.
2. **`CacheControlMiddleware`** by path: `/static/{css,js,admin}/*` → `max-age=31536000, immutable` (cache-busted via `?v=N`); `/static/assets/*` → `max-age=2592000` (30d); `/static/*` root → `max-age=86400` (1d). HTML + API get NO cache header.
3. **`GZipMiddleware(minimum_size=500)`** — ~70-80% on HTML/CSS/JS/JSON.

- **All Supabase/Stripe/Resend calls offloaded to worker threads** (`_db`/`_to_thread`); independent reads parallelized with `asyncio.gather` (`/api/profile`, `/api/admin/stats`). Admin lists capped at 500 rows.
- **Railway edge (Fastly) is passthrough, NOT a cache** — every response is `x-cache: MISS`. Don't try to "fix" it via headers; it's platform-level. Wins come from BROWSER caching (returning visitors / within-session nav hit local cache). Real multi-user edge caching needs **Cloudflare in front of Railway** (also flattens the apex CNAME).
- **Lighthouse baseline (2026-04-14)**: A11y / Best Practices / SEO = 100, LCP ~1.1s, CLS 0.00. Only remaining lever is TTFB via Cloudflare CDN.

## Admin CMS + Supabase Storage

- **Content CMS** edits `page_content` (one row per (page, section, field)). Schema = `PAGE_CONTENT_SCHEMA` dict in `app.py`. Add an editable block: append a schema entry, reference it in the template via `{{ content('section','field','fallback') }}` — the editor picks it up next load.
- **`content()` helper** is injected into `/` and `/story` contexts ONLY. Returns saved value, falls back to the inline string. Filter chain works: `{{ content('hero','image','...') | page_media }}`.
- **Every-page content uses a Jinja GLOBAL, not `content()`** (footer/nav render everywhere but `content()` is only on `/` + `/story`). Footer social via `templates.env.globals["footer_social"]` ← `_FOOTER_SOCIAL` cache (`reload_footer_social()` merges saved rows over schema defaults; refreshed at startup + every `PUT /api/admin/content/main`). Edited at `/admin/content/main` section `footer`; `layout.html` renders a link only when visible AND has a URL.
- **Field types**: `text`, `longtext`, `image`, `video`, `toggle` (checkbox storing `"true"`/`"false"`). `content_edit.html renderField` handles each; save collector reads `checkbox.checked` for toggles. Editor prefills from schema `default` (`b.value || b.default`) so new entries show without a seed row.
- **Single source of truth**: page_content rows ARE the content (no default-vs-saved UI). Migrations 006/007 seeded + backfilled. Schema `default` strings still back template fallbacks.
- **Required fields**: schema `"required": True` renders a red `*` + HTML `required`/`aria-required`. Every text/longtext is required; image/video stay optional.
- **Two Storage buckets** (migration 003, public-read RLS): `product-images` (10 MB, image/webp+jpeg+png, path `products/{slug}/{filename}`); `page-media` (50 MB, images + video/mp4+webm, path `defaults/{name}` or `{stem}-{uuid8}{ext}`).
- **Storage upload signature** (supabase-py 2.x): `c.storage.from_(bucket).upload(path, bytes, {"content-type":"image/webp","cache-control":"..."})` — third arg is a positional `file_options` dict, keys **kebab-case** (`content-type`, NOT `contentType`). Wrap in `await _to_thread(...)`.
- **PostgREST upsert only writes columns in the payload** — the Content save handler omits `display_order` so rows keep seeded ordering; re-adding it causes silent drift on every save (fixed in `9373160`).
- **Landing "The Collection" shows `LANDING_PRODUCT_COUNT` (= 6) visible products** (`home()` in `app.py`): single fragrances first, newest first by `created_at`; then sets/coffrets LAST. Owner request: the Discovery Collection must be the last card. Any product beyond the count appears on `/shop` only. Hiding a product in admin removes its card.
- **"Set" = `is_product_set(p)` in `app.py`** (family `"Collection"`, case-insensitive; also a Jinja global). Used by the homepage AND the shop — change the rule in one place.
- **`/shop` has NO family filter row** (removed at the owner's request — don't re-add). Only the Sort dropdown remains. Sets stay LAST in Featured (default; server renders display_order with sets moved last), A–Z and Z–A; ONLY "Newest first" sorts them purely by `created_at` (so the Discovery Collection comes first there). Client sort reads `data-set` on each `.shop-card`.
- **Coming Soon products = `COMING_SOON_SLUGS` in `app.py`** (currently `{"discovery-collection"}`). `_row_to_product` sets `coming_soon=True` and forces `in_stock=False` (never purchasable, whatever the stock). Every badge/button that would say "Out of Stock" says "Coming Soon" instead (homepage card, shop badge + button, product page hero + bottle buttons, Explore More). Remove the slug + redeploy at launch.
- **Hidden-price products = `NO_PRICE_SLUGS` in `app.py`** (currently `{"discovery-collection"}`, owner request). `show_price=False` → no price on the shop card or product page (bottle CTA drops the "- $X"). Admin edit form: Price not required for these (`price_optional` context var); an empty Price is omitted from the PATCH, so the stored price is kept. All other products still require a price.
- **"Our World" lead labels** (homepage `story.col1` / `story.col2`): a paragraph starting with a short label between dashes (`- The House - …`, `- The Founder - …`) renders the label in the section-heading typeface (Cormorant Garamond italic, ivory) via the `lead_label` Jinja filter (`app.py`) + `.story__col .lead-label` (`index.html`). Owner edits the text in admin as before; the filter escapes the text, and paragraphs without a label render unchanged.
- **Product page top line = `{family} · {bottle_size}`** (no longer a hard-coded "Eau de Parfum · 100ml"). Fragrances keep `bottle_size` = "Eau de Parfum · 100ml"; the Discovery Collection's is just "Eau de Parfum" (owner: no sizes until finalised).
- **Sets' "The Composition" lists the fragrances** (`products/detail.html`): for `is_product_set(product)`, instead of top/heart/base notes it lists every visible non-set product (family, name, first sentence of `character`, link). Discovery Collection copy (owner-approved 2026-11-19) avoids sizes, dates and box/packaging details — the design isn't final.
- **Admin menu (owner request 2026-11-29):** Products and Journal are NOT in the left menu any more; they are the first two cards on **Admin > Content** ("Products" → /admin/products, "Journal Stories" → /admin/journal). In `admin/layout.html` the Content item carries the `nav_products` + `nav_journal` blocks, so those pages highlight Content.
- **Products CRUD**: `/admin/products` (list), `/new`, `/{id}/edit`. Hide via `PATCH /api/admin/products/{id}/visibility`. Delete is blocked when the product has `order_items` rows — use Hide. Cache invalidates on every mutation.
- **Per-fragrance editable copy on `products` row** (migration 012, "Page Labels & Copy" section in the edit form): `essence_label`, `essence_tagline` (longtext, paragraphs split on `\n\n`), `wearer_label`, `composition_label`, `composition_subtitle`, `bottle_label`, `bottle_size`, `bottle_description`. All NOT NULL with DB-level DEFAULTs matching the original hardcoded strings; `_row_to_product` also has Python fallbacks so a missing column never breaks render.
- **Adding a new CMS field needs NO migration** — `page_content` is generic `(page, section, field, value)`; appending to `PAGE_CONTENT_SCHEMA` + a `{{ content(...) }}` in the template is enough. `admin_get_content` merges schema+saved and uses `default` as the pre-fill, so the row gets created on first save.

## Journal (blog) — full notes in `docs/JOURNAL.md`

- Table `blog_posts` (migration 013, must be run once in Supabase). Until then the public Journal falls back to the 6 launch articles in `server/journal_seed.py` and admin saves return a 503 "not set up" message.
- Public: `/journal`, `/journal/{slug}`, `/journal/feed.xml`; live articles are added to `/sitemap.xml`. Admin: `/admin/journal` (+ `/new`, `/{id}/edit`), API `/api/admin/journal*`. Unlimited articles.
- Live = `status == "published"` AND `published_at <= now` (future date = scheduled). Logic in `journal.is_live()` — use it, don't re-implement.
- Article bodies are simple marks (`## `, `**`, `[text](url)`, `![alt](url "caption")`…) rendered by `journal.render_body()`, which escapes everything first. Never render `post.body` with `| safe`.
- Journal nav link lives in all three nav places (layout nav, index hero nav, `#mobileNav`) + footer links.
- Tests: `server/tests/test_journal.py` (pure helpers, no DB).
- **Owner rule (2026-12-13): never name the founder in Journal stories — write "The Founder".** Story photos live in `assets/pictures/Journal/` (WebP). Pictures inside stories are shown whole (`width:auto; max-height:620px`), never cropped. **Header layout per story** (`blog_posts.hero_layout`, migration 021, 2026-12-14): `""` = full-width picture (needs ≥2400 px wide), `"split"` = picture shown whole in a gold-edged frame beside the title (`.article-hero--split` in post.html; for small/upright pictures). Editor: "Header layout" select. The Petra cap story uses split with the owner's own cap upload. 2026-12-13: 3 Notes Dubai stories added from the owner's press releases (Notes Dubai 21–23 Jan 2027, Stand 1-H14B); the press-release lineup photo had a "GUT OF CONTROL" label typo, fixed in `beyond-borders-notes-dubai.webp`.

## Warehouse / Fulfilment portal + Team access (step 1, 2026-11-26, migration 014)

- **Roles** (`_resolve_staff()` in `app.py`): `owner` = `ALLOWED_EMAILS` (hard-coded safety net, magic link), `fulfilment` = warehouse (rows in `staff_accounts`), `admin` reserved. **Deny by default:** `get_admin_user()` returns a user only for owner/admin, so EVERY `/api/admin/*` endpoint refuses warehouse accounts (and logs `denied` in `staff_activity`). Staff must be `status='active'` AND have a 2-step JWT (`aal` = `aal2`) on every request, so suspend/revoke is immediate. Test `test_warehouse_refused_on_every_admin_endpoint` enumerates all `/api/admin` routes — keep it passing when adding routes.
- **Warehouse sign-in** = password + mandatory TOTP (Supabase MFA), done SERVER-side with a per-request anon client (`_anon_client()`; anon key never sent to the browser): `/api/staff/login` → `step: verify|enroll` → `/api/staff/mfa/verify`. Invite/new set-up link → `/admin/fulfilment/welcome` (hash tokens) → `/api/staff/accept` (password) → enrol → verify → status `active`. On that first activation the server emails **"Your Access Is Ready"** (`send_staff_ready`) with the sign-in link `/admin/fulfilment/login` (once only, not on later sign-ins). `/api/staff/refresh` renews sessions (owners too). Pages: `/admin/fulfilment/login`, `/admin/fulfilment/welcome` (standalone).
- **Team access** `/admin/team` (owner only): invite (Supabase `generate_link` type `invite` + branded `send_staff_invite` email), suspend / revoke (= Supabase ban, `ban_duration 876000h`), reactivate/restore, resend invitation, "Send new set-up link" (deletes MFA factors → status `invited`). An email that already has a customer account cannot be invited (use a work email).
- **Fulfilment pages** `/admin/fulfilment` (list) + `/admin/fulfilment/orders/{id}` (shared by owner and warehouse; owner sees more). API `/api/fulfilment/orders[/{id}]` returns ONLY `_order_view()` fields; warehouse gets paid orders only (`confirmed/shipped/delivered`). **Money (owner decision): warehouse sees ONE amount, `charges.declared_value` (product subtotal, for customs)** — no prices, fees or totals. Customer contact + street address hidden from the warehouse 60 days after delivery (`PERSONAL_DATA_DAYS`).
- **Workflow** `fulfilment_status`: new → received → preparing → packed (Ready for dispatch) → dispatched → delivered. Warehouse moves forward only (owner can move back). Dispatch requires courier + tracking + dispatch date, sets order `status=shipped` and emails the customer with courier/tracking. Delivered sets `status=delivered`. **Shipment details lock for the warehouse once dispatched** (owner can still edit). Issues (5 types) + comments. Every change → `order_events` (append-only, DB trigger). Orders page status changes sync `fulfilment_status` + history. Warehouse cannot cancel/refund or change prices, fees, items, customer data (server ignores those fields).
- **Stock history** `stock_movements` + `/admin/stock` (owner + warehouse): every change recorded — `sale` (order id), `cancel_return`, `adjustment` (owner, reason required; product-page edits recorded as "Set on the product page"), `opening`. Warehouse sees levels read-only and can only REQUEST `received` / `damaged` (pending) → owners emailed (`send_stock_request_notice`) → owner Approve/Reject on `/admin/stock` (stock changes only on approve; can't go below 0; decided once — DB trigger). Products have a `sku` field (product form).
- **Admin layout** is role-aware (`maison_staff_role` in localStorage; cosmetic only) and exposes `MH.fetch()` (adds the token, renews once on 401, else signs out). Warehouse menu: Orders to fulfil, Stock, My account.
- **Migration 014 (`014_staff_and_fulfilment.sql`, applied 2026-11-27) is run in the Supabase SQL editor** (Railway has no `DATABASE_URL`). Tests: `server/tests/test_fulfilment.py` + `tests/fakesb.py` (in-memory Supabase stand-in, gitignored). Rollback: branch `backup/before-fulfilment-portal-2026-11-26`.
- **Step 2 — automatic emails (2026-11-27, migration 015, run in the SQL editor):** on payment confirmation (`_confirm_order` + the Stripe fallback) a background task calls `notify_warehouse_new_order()` → `send_warehouse_new_order` to the recipients worked out by `_order_email_plan()` (2026-11-28, owner request): per warehouse COMPANY (case/space-insensitive), the FIRST person added who is `active` receives them automatically; if suspended/revoked the next active person of that company takes over. Per-person override on Team access (Automatic / Always / Never) = `notification_recipients` rows keyed by the person's email (`active` true = always, false = never). No separate address list any more; Company is required on invite. Once per order: atomic claim on `orders.warehouse_notified_at` (`.is_(..., "null")`), so webhook + thank-you page can't double-send. One retry on failure; every attempt in `notification_log` (sent/failed/skipped). Email content = owner's choice: products, SKU, qty, name + city + country, declared value — NO phone/email/street (those stay in the portal). Owners see an "Emails" card on the order page + `POST /api/admin/orders/{id}/notify-warehouse` (Resend, always sends). Warehouse raising an issue → `send_owner_issue_alert` to `ALLOWED_EMAILS` (not when an owner raises one). **Supabase SQL editor rejects `ADD COLUMN IF NOT EXISTS`** — use a `DO $$ ... EXCEPTION WHEN duplicate_column` block.
- **Pricing = prices INCLUDE taxes + duties; delivery on top; invoice (2026-11-28, migration 017 — replaces the step-3 zones of 016, whose tables stay unused).** ONE function `_checkout_quote(country, subtotal, region)` (app.py) prices the checkout page (`POST /api/checkout/quote`), `create-session`, the stored order and the invoice. Tables: `sale_countries` (country PK, enabled, delivery_fee) and `country_charges` (country, region ('' or a US state code), name, kind tax|duty|fee, method percent|fixed, value, compound = % on net + charges above it, on_delivery = also inside the delivery fee, source_url, checked_on, note, sort). `_split_inclusive()` works the charges BACKWARDS out of the website price (and out of the delivery fee for on_delivery rules); every part is rounded to the cent and the net takes the remainder, so parts always add up exactly (tested on 2000 random cases). Stripe = products at website price + `shipping_options` "Delivery" fixed amount (no tax lines). Orders store `product_net, tax_amount, tax_label, duty_amount, other_fees_amount, delivery_net, price_breakdown` (+ `shipping` = delivery fee); `q` JSON metadata lets the Stripe fallback rebuild them. **Invoice** = `/invoice/{id}?k=<HMAC>` (`invoice_url()`, `_invoice_key()`; paid orders only, noindex): Product price / Taxes / Customs duties / (Other fees) / Delivery / Total; brand logo large, legal name "Marisal Goods wholesalers -FZE" small in the footer; owner: NO "not VAT-registered" note (registration pending). Linked from the customer's profile, the "Order Confirmed" email (CTA "View Your Invoice"), the thank-you page, admin Orders + the order page. Warehouse `declared_value` = `product_net`. Admin page `/admin/pricing` ("Countries & taxes", owner only; `/admin/shipping` 301s there): any of the 255 countries in `server/countries.py`, unlimited charges, per-US-state rules, copy-from-country, live example. Checkout country list = enabled `sale_countries`; US shows a state `<select>` (`#stateUS`). Defaults (official government sources, 2026-11-28): GCC 5% duty (general GCC tariff) + VAT (AE 5, SA 15, BH 10, OM 5; KW/QA no VAT), JO 16 / LB 11 (owner), EG 8% table tax + 14% VAT (owner), GB 20 / FR 20 / DE 19 with 0% duty, US 0% duty + 47 state sales-tax rows (state rate only, local taxes NOT included; AK/DE/MT/NH/OR none). If 017 isn't run: flat $25 delivery, no breakdown. Tests: `server/tests/test_pricing.py`.

## Messages (contact form) — migration 018, 2026-11-29

- `messages.status` inbox|spam|archived, `spam_reason`, `sender_ip`; table `blocked_senders` (value = `name@x.com` or `@x.com`). 018 applied 2026-11-29. Code still works without it (all Inbox; suspected spam dropped).
- Contact form (`index.html`): hidden honeypot `website` + `t` (time shown); filled honeypot or <3 s = silent success, nothing saved. Rate limit 3 per 10 min per IP and per email (in-memory `_CONTACT_HITS`) → 429. `_spam_reason()` (≥3 links, link in name, only a link, `SPAM_PHRASES` whole words) or a blocked sender → saved as `spam`, sender still sees success, no alert. Genuine → Inbox + `send_new_message_alert` to `SUPPORT_EMAIL` (reply_to = sender).
- Admin `/admin/messages`: tabs Inbox / Spam / Archived / Blocked senders; opening marks read; menu badge via `window.MHRefreshUnread()` (admin/layout.html); dashboard tile = unread Inbox. Whole-domain blocks refused for `COMMON_EMAIL_DOMAINS` (gmail etc.). Spam auto-deleted after `SPAM_KEEP_DAYS` (30). Tests: `server/tests/test_messages.py`.

## Subscribers, newsletter, social posting — migration 020, 2026-11-30

- Tables `subscribers` (email UNIQUE lowercase, status pending|subscribed|unsubscribed, source journal|signup|checkout|admin, consent_text/ip, confirmed_at, unsubscribed_at), `newsletter_sends` (one `kind='all'` per post, unique index), `social_accounts` (row id=1, Page token, RLS no policies = server only), `social_posts`; `blog_posts.social_captions` (JSON text). 020 applied 2026-11-30. Helpers in `server/subscribers.py` (HMAC links, `plan()`, CSV) and `server/social.py` (Meta Graph v25.0).
- **Double opt-in everywhere**: Journal box (`POST /api/subscribe`, honeypot `website` + `t`), unticked boxes on signup + checkout (`newsletter: true` → `_subscribe_quietly`). Confirm email → `/subscribe/confirm?e=&k=`; the page does NOTHING until the button is pressed (email scanners). Unsubscribe page same; plus RFC 8058 one-click `POST /api/unsubscribe/one-click` via `List-Unsubscribe` + `List-Unsubscribe-Post` headers (`email_service._send(unsubscribe_url=)`). Owner can't force-subscribe anyone (invite = confirmation email).
- Admin: `/admin/subscribers` (counts, search, CSV, invite, unsubscribe, delete) and `/admin/social` (paste a token → `social.connect` finds the Page + linked Instagram; token never returned to the browser). Journal editor: Social kit (canvas pictures per platform + captions, `admin/journal-share.js`) and "Share this story": test email to owner, "Send to N subscribers" once per story (background, `send_batch` 100/call, personal unsubscribe links), "Post now" to Instagram (JPEG card uploaded to Storage) + Facebook (link post, utm). Only live stories can be sent/posted.
- Privacy policy has the two Newsletter lines (DB row + `legal_content.py`, 2026-11-30). Tests: `server/tests/test_share.py`.

## Discount codes — migration 019, 2026-11-29

- Tables `discount_codes` (code UPPERCASE, kind percent|fixed, value, applies_delivery, starts_at/ends_at, max_uses NULL=unlimited, once_per_customer, customer_email ''=anyone, min_order, product_ids [] = all, note, batch, active) + `discount_redemptions` (reserved|used|released, stripe_session_id, order_id, discount_amount, order_total). Orders: `discount_amount` (016), `discount_code`, `discount_label`, `discount_delivery`; `order_items.discount_amount` = line's share. 019 applied 2026-11-29.
- Flow: checkout "Have a code?" → `/api/checkout/quote` with `code` (signed-in only; 8 wrong codes/10 min) → `_check_discount()` gives the reason in plain words. `_checkout_quote(..., disc)` takes the discount off FIRST (`_discount_amounts`: % or fixed; fixed spills onto delivery only if `applies_delivery`), then splits taxes/duties from the PAID amounts. `create-session` re-checks, expires the customer's older Stripe sessions for that code, then HOLDS it via SQL `reserve_discount()` (row lock; 35 min; returns ok:/used_up/already_used). Stripe: one-off coupon (`amount_off` = product discount, max_redemptions 1) + delivery shipping rate at the discounted fee; session `expires_at` 31 min. Payment (`_confirm_order` + fallback, via `q` metadata dc/dl/dp/dd) → `_mark_discount_used()`. Orders under $0.50 refused (Stripe can't take $0).
- Invoice/thank-you/email/admin Orders show Items total, Discount, Delivery, Delivery discount (`_discount_rows`, Jinja global), then the made-up-of breakdown. Revenue = total paid; dashboard "Discounts Given" = sum of paid orders' `discount_amount`. Warehouse declared value = discounted `product_net`.
- Admin `/admin/discounts` (menu "Discount codes"): personal code (+ branded `send_discount_code` email) or anyone/batch (≤500, CSV), list with status Active/Scheduled/Used/Expired/Disabled, uses, sales, redemptions; delete only if never used. Tests: `server/tests/test_discounts.py`.

## Stock / Inventory

- `products.stock` (int, NOT NULL, CHECK >= 0). **Never shown to customers** — templates use the derived `in_stock` boolean; cart API returns only `at_max`/`in_stock`, never the number.
- **Decrement on payment** via `_decrement_stock_for_items()` from `_confirm_order()` + the Stripe fallback. Never on pre-create. Idempotent via the status guard.
- **Atomic SQL** (migration 009): `decrement_stock(id,qty)` = `UPDATE ... SET stock=stock-qty WHERE stock>=qty RETURNING stock` (NULL if insufficient); `restock(id,qty)` adds back. Single-statement = concurrent buyers can't both take the last unit.
- **Oversell** (paid but raced to 0): never reject — clamp to 0, log `⚠ OVERSELL`. Payment always wins.
- **Restock on cancel**: `update_order_status` reads prior status first; restocks only when cancelling FROM confirmed/shipped/delivered (skips pending + already-cancelled → no double-restock).
- **Four anti-oversell gates**: product Add-to-Cart, cart `+` stepper (`at_max` disables), `/api/cart` add/update clamp, `create-session` hard-reject (409, no number in the message).
- Out-of-stock products STAY VISIBLE with an "Out of Stock" badge + disabled CTA. `_row_to_product` exposes `stock`+`in_stock`; product form has a required Stock field; `/admin/products` shows a Stock column (amber ≤5, red 0). `cart.js` carries `at_max`/`in_stock` into localStorage + fires `maison:cart-synced` so the cart re-renders on a server clamp.

## Languages (Weglot)

- **Weglot does the translating; `js/language.js` + `css/language.css` do the UI.** Weglot loads in `layout.html` ONLY when the `WEGLOT_API_KEY` env var is set (Jinja global `weglot_api_key`). No key → no Weglot → menus stay `hidden`, no banner.
- **Languages: English (original) + French.** `LANGS` / `BANNER` / `TZ_LANG` in `language.js` must match the languages enabled in the Weglot dashboard. Menus and banner only offer languages that are BOTH in `LANGS` and enabled in Weglot (`Weglot.getAvailableLanguages()`); with only English available the menus hide. A visitor stuck in a language no longer in `LANGS` is switched back to English. Weglot's own switcher is hidden (`hide_switcher: true`), auto-redirect off (`auto_switch: false`).
- **Suggestion banner**: once per device, suggests French from the device time zone (`TZ_LANG`: France, Monaco, Luxembourg, Quebec, French overseas), falling back to browser language. Choice stored in `localStorage['maison_lang_choice']`. Banner copy is hand-written and marked `data-wg-notranslate`.
- **Dropdown menus** render into every `[data-lang-menu]`: header nav (`compact`, tablet/desktop only — in BOTH `layout.html` nav and the `index.html` hero nav), the `#mobileNav` overlay (phones), and the footer. Hidden < 768px in the header because it pushes the logo off-centre.
- **Weglot does NOT re-translate after a Turbo `<body>` swap** (tested on prod: neither `Weglot.addNodes` nor re-`switchTo` works). So while a translated language is active, `turbo:before-visit` is cancelled and the link does a full page load. English keeps Turbo navigation.
- Arabic/RTL support was built then removed (owner chose French only) — see git history of `language.js`/`language.css` (`0debe91`) if RTL is ever needed again.

## Stripe (current state)

- **PAYMENTS ARE OPEN (owner "open payments", 2026-11-29): `CHECKOUT_COMING_SOON = False`, LIVE Stripe keys.** Live account `acct_1TEWYYBwvLhdrWLI` (Maison Henius, AE; charges + payouts enabled; descriptor MAISON HENIUS; support email support@maisonhenius.com). Live webhook `we_1UhEnVBwvLhdrWLIvyC9knIr` → `https://www.maisonhenius.com/api/stripe/webhook` (`checkout.session.completed`); its secret is in Railway `STRIPE_WEBHOOK_SECRET` (set via `--set-from-stdin`, never printed). Setting it back to `True` closes checkout again.
- **Pre-launch checkout gate**: `CHECKOUT_COMING_SOON` constant in `app.py` (single source of truth). While `True`, `/checkout`'s "Continue to Payment" opens an "Arriving Soon" modal (gated by `{% if coming_soon %}` + `var COMING_SOON`) instead of redirecting to Stripe, AND `create_checkout_session` short-circuits with `{"coming_soon": true}` so a direct API hit can't pay. Flip to `False` + redeploy to enable real checkout. (Checkout requires login → registered users are the launch notify-list.)
- `/checkout/success` stays self-healing (works even if a webhook is missed).
- **Order safety net (2026-11-29):** `_insert_order()` first calls `_ensure_profile()` (creates a missing `profiles` row: orders/addresses have a FK to profiles), also called in `create-session` before the address auto-save. If the account link still fails, the order is saved with `user_id=None` and logged `⚠ OWNER CHECK` — a paid order is never lost. Tests: `server/tests/test_order_safety.py` (fakesb `enforce_profiles` / `auth_ids`).
- **Local testing**: `stripe listen --forward-to localhost:3000/api/stripe/webhook`. Local secret in `.env.local`.

## Deployment (Railway) — full recipe in `docs/DEPLOY.md`

- **LIVE = branch `release/live` (since 2026-11-27), NOT `main`.** The Dockerfile clones `-b release/live`, and a dashboard redeploy rebuilds that same upload. The owner approved the Journal on 2026-11-27 and it was released by merging `main` into `release/live` (migration 013 applied the same day). To release something: put it on `release/live` (merge or cherry-pick), test, then set the Railway service variable `CACHEBUST` to a new value (this triggers the rebuild; see `docs/DEPLOY.md`).
- **Live**: canonical `https://www.maisonhenius.com` (also `web-production-cc74a0.up.railway.app`).
- **Repo**: https://github.com/Maisonhenius/maison (public, lean ~46MB). **Builder**: Dockerfile (clones from GitHub on Railway servers).
- **Railway**: project `maison-henius` (`f45a16f9-e777-4cce-abd1-dcd08c2ccb56`), service `web` (`d363d941-07c4-4383-b0a2-c12ebd5a8cbd`), env `production` (`b99a4d18-a9fc-4742-b874-c0b4d38e5ade`). Owner account: **husein.aldarawish@gmail.com** (for `railway login`).
- **Redeploy + the critical `ARG CACHEBUST` bump, custom-domain DNS, and the broken `railway domain` CLI workaround → `docs/DEPLOY.md`.**
- Social-share tags, canonical link and `/sitemap.xml` (dynamic, in `app.py`) use `SITE_URL` = `https://www.maisonhenius.com`. `/robots.txt` is served at the root.

### Still needed
- Owner to add DMARC (`_dmarc` TXT) in Cloudflare; optional Stripe custom email domain.

## Future

- **Turbo Frames**: cart badge, admin stats as independent frames. **Turbo Streams**: real-time admin via SSE. **Stimulus**: migrate inline scripts to controllers.
- **Re-enable CI** — `.github/workflows/test.yml` was removed (ran pytest from `server/`, but `server/tests/` + `server/requirements.txt` are gitignored). Re-adding needs either un-ignoring those or a workflow that hits the live URL post-deploy.
