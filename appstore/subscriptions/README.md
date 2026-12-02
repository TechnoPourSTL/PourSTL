# PourSTL Pro App Store Connect draft

Create these as **draft metadata only**. Do **not** choose prices, introductory offers, or Family Sharing until Andrew explicitly decides them.

## Subscription group

- Reference name: `PourSTL Pro`

## Products

| Product ID | Reference name | Duration | Draft display name | Draft description |
|---|---|---:|---|---|
| `bar.pourstl.app.pro.monthly` | `PourSTL Pro Monthly` | 1 month | `PourSTL Pro Monthly` | `Unlock event planning, menu pricing, par-level tools, ingredient costing, larger batch scaling, and CSV prep sheets.` |
| `bar.pourstl.app.pro.yearly` | `PourSTL Pro Yearly` | 1 year | `PourSTL Pro Yearly` | `Unlock event planning, menu pricing, par-level tools, ingredient costing, larger batch scaling, and CSV prep sheets for a year.` |

The product IDs match `PourSTL/Services/ProProductID.swift` and must not drift from it. Leave **Billing Grace Period** off until Andrew decides it. When it is on, the app keeps Pro through a verified grace period. When it is off, new failed renewals get no grace and Pro ends at expiration, but subscribers already in grace keep Pro until their grace ends, and the sandbox grace check in the release checklists is skipped. To run that check before deciding, App Store Connect can enable grace for Sandbox only. Local StoreKit grace testing ([PERSONAL_TESTING.md](../../docs/PERSONAL_TESTING.md)) works either way.

Paid Apps, tax, and banking agreements must be complete before live purchase testing is meaningful.
