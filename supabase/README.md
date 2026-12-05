# PourSTL accounts and cloud sync

Use a PourSTL-owned Supabase project for Auth, Postgres and the account deletion function. Keep the existing Cloudflare site deployment. The iPhone app uses the project URL and publishable key. The backend holds the service key and Apple signing key.

## Configure accounts

1. In **Authentication → Sign In / Providers**, enable email and require email confirmation. Enable new user signup. In the confirmation and reset password templates, include `{{ .Token }}` so users receive the code the iPhone app asks for. Configure and test a transactional SMTP sender before the beta.
2. In Apple Developer, enable Sign in with Apple for the `bar.pourstl.app` App ID. Create a Sign in with Apple key associated with that App ID. Use the Apple Team ID, key ID and downloaded private key for the deletion function. In Supabase Auth, enable the Apple provider and add `bar.pourstl.app` to the allowed client IDs. Follow [Supabase's native Apple sign-in setup](https://supabase.com/docs/guides/auth/social-login/auth-apple#using-native-sign-in).
3. Set `POURSTL_SUPABASE_URL` to the Supabase project URL and `POURSTL_SUPABASE_PUBLISHABLE_KEY` to its `sb_publishable_` key in the Xcode build settings or GitHub Actions repository variables. A direct Xcode build also needs `POURSTL_ACCOUNT_ENTITLEMENTS=PourSTL/PourSTLAccount.entitlements` and provisioning for the enabled capability. The TestFlight upload script sets the entitlement when both public values are configured.

## Deploy

Run the Supabase CLI from the repository root. Verify the displayed project before applying migrations or deploying the function.

```sh
supabase link --project-ref YOUR_PROJECT_REF
supabase db push
supabase secrets set --env-file /secure/path/pourstl-apple.env
supabase functions deploy delete-account
```

The env file should be outside the checkout. Set `APPLE_TEAM_ID`, `APPLE_CLIENT_ID` (`bar.pourstl.app`), `APPLE_KEY_ID`, and `APPLE_PRIVATE_KEY` (the PKCS#8 `.p8`, either with its original line breaks or with `\n` escapes). The Supabase Edge runtime supplies `SUPABASE_URL` and the project keys. Keep those private values out of the iPhone build, GitHub repository variables and operational notes.

The deletion function verifies each caller's access token with Supabase Auth, then reads the linked identities from that verified user. With a fresh native Apple authorization code it checks Apple's signed account identity, revokes its Apple token and hard-deletes the Supabase user. The record foreign key deletes the user's data. If the user cannot get a code, the documented [Apple fallback](https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple) completes deletion and directs them to revoke Apple access manually. The function does not log request bodies, account IDs or tokens.

## Sync contract

`GET /rest/v1/pourstl_sync_records` uses the signed-in user access token and project publishable key. Row Level Security limits reads to that account. Page in ascending `collection,record_id` order. Collections are `recipes`, `favorites`, `inventory`, and `shopping`. Record IDs are ASCII letters, digits, hyphens or underscores.

`POST /rest/v1/rpc/pourstl_write_sync_record` writes one record using `p_collection`, `p_record_id`, `p_payload`, and `p_expected_revision`. The first write expects revision `0`. Each accepted mutation returns its record with a new revision. Send `null` for a deletion and keep the returned tombstone to prevent a stale edit from recreating it. An HTTP `409` means the stored revision differs and the client needs to reconcile before retrying.

Before beta distribution, use two test accounts and two devices to verify first sign-in, confirmation/recovery email delivery, isolation, sync, conflict handling, and account deletion. Test Apple token revocation on a provisioned iPhone and verify a deleted account has no remaining sync records. Review Supabase log and backup settings for the project when finalizing the privacy disclosures.
