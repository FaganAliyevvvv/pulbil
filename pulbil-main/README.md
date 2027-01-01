# Pul-Bil

Static app (`public/`) + Cloudflare Worker (`src/`) + Supabase (`supabase/`).

## Supabase
New project only: run migrations 001, 002, 003 in order in the SQL Editor. An existing database needs no change.
Turn off public sign-ups, add your user, then:
`update profiles set role='super_admin' where id=(select id from auth.users where email='YOU@EXAMPLE.COM');`
Under Authentication > URL Configuration, set Site URL to the Worker address.

## Local
    npm install
    cp .env.example .dev.vars   # fill in
    npm test && npm run check && npm run dev

## Deploy
    npx wrangler login
    npm run deploy
    npx wrangler secret put SUPABASE_URL
    npx wrangler secret put SUPABASE_ANON_KEY
    npx wrangler secret put SUPABASE_SERVICE_ROLE_KEY

Preview: `npm run deploy:preview`, then the same three commands with `--env preview`, using a test Supabase project.

## GitHub
Commit `package-lock.json`. In Cloudflare: Workers & Pages > pulbil > Settings > Builds > connect the repository.
Production branch `main`, deploy command `npx wrangler deploy`. Turn off non-production branch builds, so test branches never use production secrets.

## Billing rules
- Oldest debt is paid first; overpayment is rejected; one future cycle can be prepaid.
- When nothing is left unpaid, the next due date becomes payment date + 1 month.
- Only the newest payment of a student can be reversed.
