# Expensify → Mercury

Migrate your entire Expensify expense history into [Mercury](https://mercury.com) as reimbursements.

Mercury's API can't import arbitrary ledger entries, so each Expensify expense is recreated as a
**Mercury reimbursement**. Expenses that Expensify already paid back are immediately
**marked as paid outside Mercury**, so Mercury keeps the record without ever paying them out a second time.

## How it works

1. **Export from Expensify.** The app uses the [Expensify Integration Server API](https://integrations.expensify.com/Integration-Server/doc/)
   to export every report, in every state, from your chosen start date (default: 2008) to today. Expensify only allows
   one year per export, so the app runs one export per year and stays within Expensify's rate limits
   (5 requests per 10 seconds, 20 per minute).
2. **Store locally.** Expenses are deduplicated by Expensify transaction ID, so re-running only picks up new or changed expenses.
3. **Create in Mercury.** For each expense:

   | Expensify state | What happens in Mercury |
   | --- | --- |
   | Report **Reimbursed** or **Closed** | Reimbursement created, then marked *paid outside Mercury* |
   | Non-reimbursable (company card) | Created and marked *paid outside Mercury* (or skipped if you choose) |
   | Report Open / Processing / Approved | **Skipped** by default. Optionally sent as an *open* reimbursement Mercury can approve and pay |
   | Zero or negative amount (refund) | Skipped (Mercury reimbursements must be positive) |

   Each reimbursement's notes hold the Expensify comment, category, receipt link, report ID/status and transaction ID.
   Expensify categories map to Mercury custom categories with the same name.

### Safety

- The Mercury client never calls `POST /account/{id}/transactions` (which sends money). It only uses
  reimbursement endpoints plus read-only lookups.
- Reimbursement creation uses idempotency keys, so retries never create duplicates.
- If a reimbursement can't be marked paid, the app **cancels it right away** so it can't be approved and paid by
  mistake. If cancelling also fails, the expense is flagged **ACTION NEEDED** on the dashboard.
- API credentials are encrypted at rest (Active Record Encryption) and never rendered back into forms.
- Only the first account can sign up unless `ALLOW_SIGNUPS=true`.

### Known limitations

- Mercury's API doesn't document a way to attach files to a reimbursement, so **receipts are linked** (an Expensify
  receipt URL in the notes) rather than uploaded.
- Expensify filters exports by report date (submitted/created), not expense date.
- Mercury reimbursements may only accept your organization's reimbursement currency. Foreign-currency expenses use
  Expensify's converted amount in the report currency.

## Credentials you'll need

**Expensify:** generate a `partnerUserID` / `partnerUserSecret` pair at
[expensify.com/tools/integrations](https://www.expensify.com/tools/integrations/).

**Mercury:** in Mercury go to **Settings → API Tokens** and create a **Read and Write** token (or a custom token with
reimbursement scopes). Reimbursements are submitted as the token's user, and marking them paid needs reimbursement
approval permission. Write tokens **require an IP whitelist**: add your server's outbound IP addresses. On Render,
find them on the service's **Connect → Outbound** tab. To try things out first, sign up at
[sandbox.mercury.com](https://sandbox.mercury.com), create a sandbox token, and tick *Use the Mercury sandbox* in Settings.

## Deploy to Render

The repo includes a [Render Blueprint](render.yaml) that provisions:

- a Postgres database (also used by Solid Queue for background jobs), and
- a Ruby web service running Puma, with Solid Queue running inside it (`SOLID_QUEUE_IN_PUMA=true`).

Steps:

1. In Render, choose **New → Blueprint** and select this repository. Render generates `SECRET_KEY_BASE` and the three
   `ACTIVE_RECORD_ENCRYPTION_*` keys automatically. **Back up the encryption keys**: without them, saved credentials
   can't be decrypted.
2. Once deployed, open the app and sign up. The first account is always allowed; after that, sign-up is closed
   unless you set `ALLOW_SIGNUPS=true`.
3. Copy the service's outbound IPs (**Connect → Outbound**) into your Mercury token's IP whitelist.
4. In **Settings**, enter your Expensify and Mercury credentials, choose your options, and click **Test Connections**.
5. On the **Dashboard**, click **Migrate from Expensify**. The sync page updates live while it runs. Run it again any
   time to pick up new expenses or retry failures.

The blueprint uses paid plans (`starter` web, `basic-256mb` Postgres): free web instances sleep when idle, which
would interrupt long migrations. Set `APP_HOSTS` if you add a custom domain.

### Environment variables

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | Postgres connection (wired by the blueprint) |
| `SECRET_KEY_BASE` | Rails secret (generated) |
| `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `_DETERMINISTIC_KEY`, `_KEY_DERIVATION_SALT` | Encrypt stored API credentials (generated) |
| `SOLID_QUEUE_IN_PUMA` | Run background jobs inside the web process |
| `ALLOW_SIGNUPS` | `true` to allow sign-ups beyond the first account |
| `APP_HOSTS` | Extra allowed hostnames (custom domains), comma-separated |

## Local development

Requirements: Ruby 3.4.13 and PostgreSQL.

```bash
bin/setup          # installs gems, prepares the database, starts the server
bin/rails test     # unit + integration tests
bin/rails test:system
bin/rubocop
bin/brakeman
```

In development, background jobs run in-process (Active Job `:async`), so syncs work without a separate worker.

## CSV import

If you'd rather not use the Expensify API, **Expenses → Import CSV** accepts Expensify's default website CSV export
(`Timestamp`, `Merchant`, `Amount`, `Category`, `Comment`, `Reimbursable`, `Receipt`, …) or this app's format
(`TransactionID, ReportID, ReportStatus, Merchant, Amount, Currency, Date, Category, Description, Reimbursable, ReceiptURL`).
Then click **Upload Pending** to send the imported expenses to Mercury.
