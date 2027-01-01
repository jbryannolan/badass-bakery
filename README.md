# Badass Bakery 🫏 — Version 5.1 (Email Fix)

Fixed the email CORS issue by using a Vercel serverless function.

---

## ⚠️ IMPORTANT: Update Environment Variable Names

In Vercel, you need to **rename** your environment variables (remove the `VITE_` prefix):

**Old (delete these):**
- `VITE_RESEND_API_KEY`
- `VITE_THERESA_EMAIL`

**New (add these):**
- `RESEND_API_KEY`
- `THERESA_EMAIL`

The serverless function runs on the server side, so it doesn't need the `VITE_` prefix.

---

## Steps

1. Go to **Vercel → Settings → Environment Variables**
2. Delete `VITE_RESEND_API_KEY` and `VITE_THERESA_EMAIL`
3. Add `RESEND_API_KEY` with your Resend API key
4. Add `THERESA_EMAIL` with Theresa's email
5. Upload all files from this zip to GitHub
6. Vercel will auto-redeploy

---

## What Changed

Added an `/api/send-email.js` file — this is a Vercel "serverless function" that runs on the server (not in the browser), so it can call Resend's API without CORS issues.

The frontend now calls `/api/send-email` instead of calling Resend directly.

---

## Database SQL (if not already done)

```sql
ALTER TABLE orders 
ADD COLUMN IF NOT EXISTS is_fulfilled BOOLEAN DEFAULT false,
ADD COLUMN IF NOT EXISTS is_paid BOOLEAN DEFAULT false;
```

---

## Admin Access

Admin is the signed-in user whose email is listed in `settings.admin_emails`. The `profiles` table has no role column. After the RLS lockdown, the database checks that list through `current_user_is_admin()`; the Admin button is no longer based on a public read of `admin_emails`.

## API notification lockdown (do not apply from the browser)

`supabase/migrations/20270101020000_lock_down_order_notifications.sql` adds `orders.notified_at`, a service-role `claim_new_order_notification()` function, and bigint fixes for `place_order()` / `get_my_order()`. Apply that migration **before** deploying the matching API/frontend. This pull request does not apply the migration, merge, or deploy.

New-order email and admin push now accept only `order_id`. The server loads the order, ignores caller-supplied recipients or content, and sends once if the order is less than 15 minutes old. Admin confirmation email and customer push require a Supabase access token and an admin user. Test push requires a signed-in user and sends only to that user's subscriptions. `GET /api/send-notification` still returns the public VAPID key.

## Database lockdown (do not apply from the browser)

This repository now includes `supabase/migrations/20270101010000_lock_down_public_access.sql`. Apply it in the Supabase SQL editor, or with the CLI, **before** deploying the matching frontend. This pull request does not apply the migration, merge, or deploy.

What the migration does:

- Drops the permissive `Allow all access to orders/items/settings` policies
- Lets signed-out visitors read in-stock items and the public settings `is_open`, `menu_text`, and `blocked_dates`
- Restricts item/settings writes and all order reads/updates/deletes to admin
- Accepts new orders only through `place_order()`, a `SECURITY DEFINER` function with input checks and a locked `search_path`
- Lets a signed-in customer read only their own orders through `get_my_orders()` / `get_my_order()`
- Revokes `TRUNCATE` and unused write grants from `anon` and `authenticated`
- Adds `WITH CHECK` to the profiles and item-photos update policies
- Leaves the keepalive table and `increment_keepalive()` service-role path unchanged

After apply, run the read-only checker `supabase/verify_rls.sql`.

### Manual test plan

Use synthetic names and emails only. Do not paste real customer orders into tickets or screenshots.

1. **Anon storefront:** open the site signed out. The menu, open/closed state, headline, and blocked dates should load. Browser devtools should not be able to `select` from `orders`.
2. **Anon order:** place an order as a guest. The confirmation screen should appear. In the network tab the write should be `rpc/place_order`, not `POST /orders`.
3. **Anon cannot list or change orders:** with the anon key, `GET /rest/v1/orders` should fail or return no grant, and `PATCH`/`DELETE` should fail.
4. **Customer history:** sign in as a non-admin customer and open My Account. Only that customer's orders should appear.
5. **Admin catalog:** sign in as an email in `admin_emails`, open Admin, and add/edit/sold-out/delete a test item, including a photo upload.
6. **Admin settings:** toggle open/closed, edit menu text, and block a date. Confirm a signed-out browser sees the change.
7. **Admin orders:** confirm the new test order appears, advance its status, mark paid, and delete the test order.
8. **Keepalive:** confirm the daily `GET /api/keepalive` cron still succeeds after the migration.

Local SQL checks, using a throwaway Postgres database and fake rows only:

```bash
./scripts/test-rls-local.sh
```

---

## Supabase keepalive cron

A daily Vercel Cron job calls `GET /api/keepalive` at 13:00 UTC so the free Supabase project stays active. The handler writes through the Supabase Data API (`POST /rest/v1/rpc/increment_keepalive`) using the existing server-side service role key.

Required Vercel environment variables:

- `CRON_SECRET` — Vercel sends this as `Authorization: Bearer <CRON_SECRET>`
- `SUPABASE_SERVICE_ROLE_KEY` — already used by other server functions
- `VITE_SUPABASE_URL` or `SUPABASE_URL` — same URL lookup as other server functions

The SQL in `supabase/keepalive.sql` records the existing keepalive table and function. Do not re-apply it from this repository.
